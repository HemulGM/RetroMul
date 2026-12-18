unit ST.Disk;

interface

uses
  System.SysUtils, System.Classes, HW.Floppy.IPF;

type
  TSTSector = record
    C, H, R, N: Byte;
    Data: TBytes;
    Status: Byte;
    IDCRC, Rotation: Word;
    StreamOffset: Integer;
    Modified: Boolean;
  end;

  TSTDisk = class
  private
    type
      TTrack = record
        IPF: TIPFTrack;
        Decoded: Boolean;
        Stream, ReadStream: TBytes;
        Sectors: TArray<TSTSector>;
      end;
  private
    FImage: TBytes;
    FDirty, FWriteProtected: Boolean;
    FTracks: array[0..85, 0..1] of TTrack;
    FRawHeads, FRawSectors: Integer;
    FIPF: TIPFImage;
    procedure ExpandMSA;
    procedure DecodeTrack(var Track: TTrack);
    function WritableIPFSector(Cylinder, Head, ID: Integer): Integer;
  public
    constructor Create(const Image: TBytes; const Extension: string);
    function Sectors(Cylinder, Head: Integer): TArray<TSTSector>;
    function TrackBytes(Cylinder, Head: Integer; ReadTrack: Boolean = False): TBytes;
    function WriteSector(Cylinder, Head, ID: Integer; const Data: TBytes): Boolean;
    function SavedImage: TBytes;
    procedure LoadSavedImage(const Raw: TBytes; Modified: Boolean = False);
    property WriteProtected: Boolean read FWriteProtected write FWriteProtected;
    property Dirty: Boolean read FDirty;
    property RawImage: TBytes read FImage;
    function ReadSector(Cylinder, Head, TrackID, SectorID: Integer; out Sector: TSTSector): Boolean;
  end;

implementation

procedure Invalid;
begin
  raise EReadError.Create('Invalid Atari ST floppy image');
end;

constructor TSTDisk.Create(const Image: TBytes; const Extension: string);
begin
  inherited Create;
  FImage := Image;
  if SameText(Extension, '.ipf') then
  begin
    FWriteProtected := True;
    FIPF.Load(Image);
    for var C := Low(FTracks) to High(FTracks) do
      for var H := 0 to 1 do
        FTracks[C, H].IPF := FIPF.Tracks[C, H];
  end
  else if SameText(Extension, '.msa') then
    ExpandMSA
  else
  begin
    if not SameText(Extension, '.st') then
      Invalid;
    if (Length(Image) < 512) or (Length(Image) mod 512 <> 0) then
      Invalid;
    FRawHeads := Image[26] or (Image[27] shl 8);
    FRawSectors := Image[24] or (Image[25] shl 8);
    if not ((FRawHeads in [1, 2]) and (FRawSectors in [8..36]) and
      (Length(Image) mod (512 * FRawHeads * FRawSectors) = 0)) then
    begin
      FRawSectors := 0;
      for var Heads := 1 to 2 do
        for var Count := 8 to 12 do
          if Length(Image) = 80 * Heads * Count * 512 then
          begin
            FRawHeads := Heads;
            FRawSectors := Count;
          end;
    end;
    if (FRawSectors = 0) or (Length(Image) div (512 * FRawSectors * FRawHeads) > 86) then
      Invalid;
  end;
end;

procedure TSTDisk.ExpandMSA;
var
  P: Integer;

  function NextWord: Integer;
  begin
    if P > Length(FImage) - 2 then
      Invalid;
    Result := Word(FImage[P]) shl 8 or FImage[P + 1];
    Inc(P, 2);
  end;

begin
  P := 0;
  if NextWord <> $0E0F then
    Invalid;
  FRawSectors := NextWord;
  FRawHeads := NextWord + 1;
  var First := NextWord;
  var Last := NextWord;
  if not (FRawSectors in [1..36]) or not (FRawHeads in [1, 2]) or (Last > 85) or (First > Last) then
    Invalid;
  var TrackSize := 512 * FRawSectors;
  var Raw: TBytes;
  SetLength(Raw, (Last + 1) * FRawHeads * TrackSize);
  var OutPos := First * FRawHeads * TrackSize;
  while OutPos < Length(Raw) do
  begin
    var PackedSize := NextWord;
    if (PackedSize = 0) or (PackedSize > Length(FImage) - P) then
      Invalid;
    var Limit := P + PackedSize;
    var TrackEnd := OutPos + TrackSize;
    if PackedSize = TrackSize then
    begin
      Move(FImage[P], Raw[OutPos], TrackSize);
      P := Limit;
      OutPos := TrackEnd;
    end
    else
      while P < Limit do
      begin
        var Value := FImage[P];
        Inc(P);
        var Count := 1;
        if Value = $E5 then
        begin
          if P > Limit - 3 then
            Invalid;
          Value := FImage[P];
          Inc(P);
          Count := NextWord;
        end;
        if (Count = 0) or (Count > TrackEnd - OutPos) then
          Invalid;
        FillChar(Raw[OutPos], Count, Value);
        Inc(OutPos, Count);
      end;
    if OutPos <> TrackEnd then
      Invalid;
  end;
  if P <> Length(FImage) then
    Invalid;
  FImage := Raw;
end;

function DiskCRC(const Data: TBytes; P, Count: Integer): Word;
begin
  Result := $CDB4; // CRC-CCITT after three missing-clock A1 sync bytes.
  for var I := P to P + Count - 1 do
  begin
    Result := Result xor (Word(Data[I]) shl 8);
    for var Bit := 1 to 8 do
      if Result and $8000 <> 0 then
        Result := Word(Result shl 1) xor $1021
      else
        Result := Word(Result shl 1);
  end;
end;

procedure TSTDisk.DecodeTrack(var Track: TTrack);
var
  Cells: TBytes;

  function DecodeByte(Start: Integer): Byte;
  begin
    Result := 0;
    for var I := 0 to 7 do
      Result := Result shl 1 or Cells[Start + 2 * I + 1];
  end;

begin
  Track.Decoded := False;
  Track.Sectors := nil;
  Track.Stream := nil;
  Cells := FIPF.Decode(Track.IPF);
  var Cursor := Length(Cells);
  if Cursor < 64 then
  begin
    Track.Decoded := True;
    Exit;
  end;
  // Duplicate the beginning so a sector, its checksum or its sync may cross index.
  var Revolution := Cursor;
  SetLength(Cells, Revolution + 16 * 8200);
  for var I := Revolution to High(Cells) do
    Cells[I] := Cells[I - Revolution];
  var Shift: Word := 0;
  var NextByte := (Revolution - Integer(Track.IPF.StartBit mod Cardinal(Revolution))) mod Revolution;
  SetLength(Track.Stream, (Revolution + 15) div 16 + 8);
  var StreamCount := 0;
  var ByteAtBit: TArray<Integer>;
  SetLength(ByteAtBit, Revolution);
  // Track reads start at index, with the data separator re-aligning on missing clocks.
  var FirstBit := NextByte;
  // READ TRACK keeps the WD1772 separator active even in data fields.
  // C2 can occur across a clock/data boundary. Sector searches and overlay
  // offsets use the unshifted stream and must not inherit these false syncs.
  var Boundary := FirstBit;
  var LastSync := FirstBit - 16;
  var ReadCount := 0;
  SetLength(Track.ReadStream, Length(Track.Stream));
  for var I := FirstBit to FirstBit + Revolution - 1 do
  begin
    var Bit := I mod Revolution;
    Shift := Word(Shift shl 1) or Cells[Bit];
    if (I >= FirstBit + 15) and ((Shift = $4489) or (Shift = $5224)) then
    begin
      var Span := I + 1 - Boundary;
      // A sync overlapping the previous mark or arriving within three
      // cells of the byte strobe changes phase without a second DMA byte.
      // An odd phase samples the clock bits of the mark instead of data.
      if (Span >= 4) and (I - LastSync >= 16) then
      begin
        var Data := DecodeByte((I - 15 + Revolution - (Span and 1)) mod Revolution);
        if ReadCount >= Length(Track.ReadStream) then
          SetLength(Track.ReadStream, ReadCount + 64);
        Track.ReadStream[ReadCount] := Byte(Data);
        Inc(ReadCount);
      end
      else if (Span = 1) and (ReadCount > 0) then
        Track.ReadStream[ReadCount - 1] := Track.ReadStream[ReadCount - 1] or Byte(Shift and 1);
      LastSync := I;
      Boundary := I + 1;
    end
    else if I = Boundary + 15 then
    begin
      if ReadCount >= Length(Track.ReadStream) then
        SetLength(Track.ReadStream, ReadCount + 64);
      Track.ReadStream[ReadCount] := DecodeByte(Boundary mod Revolution);
      Inc(ReadCount);
      Inc(Boundary, 16);
    end;
    if (Shift = $4489) and (I >= FirstBit + 15) then
      NextByte := I - 15;
    if I = NextByte + 15 then
    begin
      if StreamCount >= Length(Track.Stream) then
        SetLength(Track.Stream, StreamCount + 64);
      ByteAtBit[NextByte mod Revolution] := StreamCount + 1;
      Track.Stream[StreamCount] := DecodeByte(NextByte mod Revolution);
      Inc(StreamCount);
      Inc(NextByte, 16);
    end;
  end;
  SetLength(Track.Stream, StreamCount);
  SetLength(Track.ReadStream, ReadCount);
  Shift := 0;
  for var I := 0 to Revolution + 14 do
  begin
    Shift := Word(Shift shl 1) or Cells[I];
    if (Shift <> $4489) or (I < 15) then
      Continue;
    var P := I + 1;
    var Tag := DecodeByte(P);
    if Tag = $FE then
    begin
      var N := DecodeByte(P + 64);
      var Current := Length(Track.Sectors);
      if Current >= 256 then
        Invalid;
      SetLength(Track.Sectors, Current + 1);
      var ID: TBytes;
      SetLength(ID, 7);
      for var J := 0 to 6 do
        ID[J] := DecodeByte(P + 16 * J);
      with Track.Sectors[Current] do
      begin
        C := ID[1];
        H := ID[2];
        R := ID[3];
        Rotation := Int64((P + Revolution - FirstBit) mod Revolution) * 65536 div Revolution;
        IDCRC := Word(ID[5]) shl 8 or ID[6];
        Status := $10;
        if DiskCRC(ID, 0, 7) <> 0 then
          Status := $18;
      end;
      Track.Sectors[Current].N := N;
      // A matched ID starts its own DAM search. Two IDs may lead to one data field.
      var HeaderEnd := P + 7 * 16;
      var Sync: Word := 0;
      var DataMark := -1;
      for var K := HeaderEnd to HeaderEnd + 43 * 16 - 1 do
      begin
        Sync := Word(Sync shl 1) or Cells[K];
        if Sync <> $4489 then
          Continue;
        Tag := DecodeByte(K + 1);
        if Tag in [$F8, $F9, $FA, $FB] then
        begin
          DataMark := K + 1;
          Break;
        end;
      end;
      if DataMark < 0 then
        Continue;
      P := DataMark;
      var Bytes := 128 shl (Track.Sectors[Current].N and 3);
      var Field: TBytes;
      SetLength(Field, Bytes + 3);
      for var J := 0 to High(Field) do
        Field[J] := DecodeByte(P + 16 * J);
      with Track.Sectors[Current] do
      begin
        StreamOffset := ByteAtBit[P mod Revolution] - 1;
        Data := Copy(Field, 1, Bytes);
        Status := Status and 8;
        if Tag and 2 = 0 then
          Status := Status or $20;
        if DiskCRC(Field, 0, Length(Field)) <> 0 then
          Status := Status or 8;
      end;
    end;
  end;
  Track.Decoded := True;
end;

function TSTDisk.Sectors(Cylinder, Head: Integer): TArray<TSTSector>;
begin
  Result := nil;
  if (Cylinder < 0) or (Cylinder > High(FTracks)) or not (Head in [0, 1]) then
    Exit;
  var Track: ^TTrack := @FTracks[Cylinder, Head];
  if not Track.Decoded then
    if FRawHeads = 0 then
      DecodeTrack(Track^)
    else
    begin
      var P := (Cylinder * FRawHeads + Head) * FRawSectors * 512;
      if (Head < FRawHeads) and (P <= Length(FImage) - FRawSectors * 512) then
      begin
        SetLength(Track.Sectors, FRawSectors);
        for var I := 0 to FRawSectors - 1 do
          with Track.Sectors[I] do
          begin
            C := Cylinder;
            H := Head;
            R := I + 1;
            N := 2;
            var ID: TBytes := [$FE, C, H, R, N];
            IDCRC := DiskCRC(ID, 0, Length(ID));
            Rotation := I * 65536 div FRawSectors;
            Data := Copy(FImage, P + I * 512, 512);
          end;
      end;
      Track.Decoded := True;
    end;
  Result := Track.Sectors;
end;

function TSTDisk.SavedImage: TBytes;
begin
  if FRawHeads <> 0 then
    Exit(FImage);
  var Stream := TBytesStream.Create;
  try
    var Header: TBytes := [$53, $54, $4F, 1]; // Sector overlay, version 1.
    Stream.WriteBuffer(Header[0], Length(Header));
    for var C := Low(FTracks) to High(FTracks) do
      for var H := 0 to 1 do
        for var Sector in FTracks[C, H].Sectors do
          if Sector.Modified then
          begin
            var ID: TBytes := [Byte(C), Byte(H), Sector.R];
            Stream.WriteBuffer(ID[0], Length(ID));
            Stream.WriteBuffer(Sector.Data[0], 512);
          end;
    Result := Copy(Stream.Bytes, 0, Stream.Size);
  finally
    Stream.Free;
  end;
end;

function TSTDisk.WritableIPFSector(Cylinder, Head, ID: Integer): Integer;
begin
  Result := -1;
  var List := Sectors(Cylinder, Head);
  for var I := 0 to High(List) do
    if (List[I].C = Cylinder) and (List[I].R = ID) then
    begin
      if (List[I].Status <> 0) or (Length(List[I].Data) <> 512) or (List[I].StreamOffset < 0) then
        Exit;
      var Size := Length(FTracks[Cylinder, Head].Stream);
      if Size = 0 then
        Exit;
      for var J := 0 to High(List) do
        if J <> I then
        begin
          if (List[J].C = Cylinder) and (List[J].R = ID) then
            Exit;
          if (List[J].StreamOffset < 0) or (Length(List[J].Data) = 0) then
            Continue;
          var Distance := (List[J].StreamOffset - List[I].StreamOffset + Size) mod Size;
          // A sector overlay can only represent independent data fields.
          if (Distance < 515) or (Size - Distance < Length(List[J].Data) + 3) then
            Exit;
        end;
      Exit(I);
    end;
end;

procedure TSTDisk.LoadSavedImage(const Raw: TBytes; Modified: Boolean);
begin
  if FRawHeads = 0 then
  begin
    if (Length(Raw) < 4) or (Raw[0] <> $53) or (Raw[1] <> $54) or (Raw[2] <> $4F) or
      (Raw[3] <> 1) or ((Length(Raw) - 4) mod 515 <> 0) then
      Invalid;
    for var RecordNo := 0 to (Length(Raw) - 4) div 515 - 1 do
    begin
      var P := 4 + 515 * RecordNo;
      if WritableIPFSector(Raw[P], Raw[P + 1], Raw[P + 2]) < 0 then
        Invalid;
    end;
    var ProtectedBefore := FWriteProtected;
    FWriteProtected := False;
    try
      for var RecordNo := 0 to (Length(Raw) - 4) div 515 - 1 do
      begin
        var P := 4 + 515 * RecordNo;
        if not WriteSector(Raw[P], Raw[P + 1], Raw[P + 2], Copy(Raw, P + 3, 512)) then
          Invalid;
      end;
    finally
      FWriteProtected := ProtectedBefore;
    end;
    FDirty := Modified;
    Exit;
  end;
  if Length(Raw) <> Length(FImage) then
    Invalid;
  FImage := Raw;
  FDirty := Modified;
  for var Cylinder := Low(FTracks) to High(FTracks) do
    for var Head := 0 to 1 do
      FTracks[Cylinder, Head] := Default(TTrack);
end;

function TSTDisk.WriteSector(Cylinder, Head, ID: Integer; const Data: TBytes): Boolean;
begin
  Result := False;
  if FWriteProtected or (Length(Data) <> 512) then
    Exit;
  var List := Sectors(Cylinder, Head);
  if FRawHeads = 0 then
  begin
    var I := WritableIPFSector(Cylinder, Head, ID);
    if I < 0 then
      Exit;
    var Encoded: TBytes := [$FB];
    Encoded := Encoded + Data;
    var CRC := DiskCRC(Encoded, 0, Length(Encoded));
    Encoded := Encoded + [Byte(CRC shr 8), Byte(CRC)];
    // A rewritten sector invalidates the original index-to-index bit stream.
    FTracks[Cylinder, Head].ReadStream := nil;
    var Track := FTracks[Cylinder, Head].Stream;
    for var J := 0 to High(Encoded) do
      Track[(List[I].StreamOffset + J) mod Length(Track)] := Encoded[J];
    List[I].Data := Copy(Data);
    List[I].Modified := True;
    FDirty := True;
    Exit(True);
  end;
  if (ID < 1) or (ID > FRawSectors) then
    Exit;
  if Length(List) < ID then
    Exit;
  if not FDirty then
    FImage := Copy(FImage);
  var Offset := ((Cylinder * FRawHeads + Head) * FRawSectors + ID - 1) * 512;
  Move(Data[0], FImage[Offset], 512);
  List[ID - 1].Data := Copy(Data);
  FDirty := True;
  Result := True;
end;

function TSTDisk.TrackBytes(Cylinder, Head: Integer; ReadTrack: Boolean): TBytes;
begin
  var List := Sectors(Cylinder, Head);
  if (Cylinder < 0) or (Cylinder > High(FTracks)) or not (Head in [0, 1]) then
    Exit(nil);
  if FRawHeads = 0 then
  begin
    if ReadTrack and (FTracks[Cylinder, Head].ReadStream <> nil) then
      Exit(FTracks[Cylinder, Head].ReadStream);
    Exit(FTracks[Cylinder, Head].Stream);
  end;
  Result := nil;
  for var S in List do
  begin
    var ID: TBytes := [$FE, S.C, S.H, S.R, S.N];
    var CRC := S.IDCRC;
    var Payload: TBytes := [$FB];
    Payload := Payload + S.Data;
    var DataCRC := DiskCRC(Payload, 0, Length(Payload));
    Result := Result + [$A1, $A1, $A1] + ID + [Byte(CRC shr 8), Byte(CRC), $4E, $4E, 0, 0, $A1, $A1, $A1] + Payload +
      [Byte(DataCRC shr 8), Byte(DataCRC), $4E, $4E];
  end;
end;

function TSTDisk.ReadSector(Cylinder, Head, TrackID, SectorID: Integer; out Sector: TSTSector): Boolean;
begin
  for var S in Sectors(Cylinder, Head) do
    if (S.C = TrackID) and (S.R = SectorID) then
    begin
      Sector := S;
      Exit(True);
    end;
  Result := False;
end;

end.

