unit ST.Disk;

interface

uses
  System.SysUtils, System.Classes;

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
        Blocks, Offset, Size: Integer;
        StartBit: Cardinal;
        Decoded: Boolean;
        Stream, ReadStream: TBytes;
        Sectors: TArray<TSTSector>;
      end;
  private
    FImage: TBytes;
    FDirty, FWriteProtected: Boolean;
    FTracks: array[0..85, 0..1] of TTrack;
    FRawHeads, FRawSectors, FEncoder: Integer;
    function BE32(P: Integer): Cardinal;
    procedure IndexIPF;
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

uses
  System.ZLib;

procedure Invalid;
begin
  raise EReadError.Create('Invalid Atari ST floppy image');
end;

function TSTDisk.BE32(P: Integer): Cardinal;
begin
  if (P < 0) or (P > Length(FImage) - 4) then
    Invalid;
  Result := Cardinal(FImage[P]) shl 24 or Cardinal(FImage[P + 1]) shl 16 or
    Cardinal(FImage[P + 2]) shl 8 or FImage[P + 3];
end;

constructor TSTDisk.Create(const Image: TBytes; const Extension: string);
begin
  inherited Create;
  FImage := Image;
  if SameText(Extension, '.ipf') then
  begin
    FWriteProtected := True;
    IndexIPF;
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

procedure TSTDisk.IndexIPF;
type
  TIndex = record
    C, H: Integer;
    Known, Found: Boolean;
  end;
var
  Tracks: array[0..511] of TIndex;
  Zero: Cardinal;
begin
  if (BE32(0) <> $43415053) or (BE32(4) <> 12) then
    Invalid;
  FillChar(Tracks, SizeOf(Tracks), 0);
  Zero := 0;
  var P := 0;
  while P < Length(FImage) do
  begin
    var Kind := BE32(P);
    var Len := BE32(P + 4);
    if (Len < 12) or (Len > Cardinal(Length(FImage) - P)) then
      Invalid;
    var CRC := crc32(0, @FImage[P], 8);
    CRC := crc32(CRC, @Zero, 4);
    if Len > 12 then
      CRC := crc32(CRC, @FImage[P + 12], Len - 12);
    if CRC <> BE32(P + 8) then
      Invalid;
    var Payload := P + 12;
    Inc(P, Integer(Len));
    case Kind of
      $494E464F:
        begin // INFO
          if Len < 64 then
            Invalid;
          FEncoder := BE32(Payload + 4);
          if not (FEncoder in [1, 2]) then
            Invalid;
        end;
      $494D4745:
        begin // IMGE
          if Len < 80 then
            Invalid;
          var C := BE32(Payload);
          var H := BE32(Payload + 4);
          var ID := BE32(Payload + 52);
          var Count := BE32(Payload + 40);
          if (C > High(FTracks)) or (H > 1) or (ID > High(Tracks)) or
            Tracks[ID].Known or (Count > 256) then
            Invalid;
          Tracks[ID].Known := True;
          Tracks[ID].C := C;
          Tracks[ID].H := H;
          FTracks[C, H].Blocks := Count;
          FTracks[C, H].StartBit := BE32(Payload + 24);
        end;
      $44415441:
        begin // DATA
          if Len <> 28 then
            Invalid;
          var Size := BE32(Payload);
          var ID := BE32(Payload + 12);
          if (ID > High(Tracks)) or not Tracks[ID].Known or Tracks[ID].Found or
            (Size > Cardinal(Length(FImage) - P)) then
            Invalid;
          Tracks[ID].Found := True;
          var Track: ^TTrack := @FTracks[Tracks[ID].C, Tracks[ID].H];
          if Size < Cardinal(Track.Blocks * 32) then
            Invalid;
          if (Size > 0) and (crc32(0, @FImage[P], Size) <> BE32(Payload + 8)) then
            Invalid;
          Track.Offset := P;
          Track.Size := Size;
          Inc(P, Integer(Size));
        end;
    end;
  end;
  if (FEncoder = 0) or (FTracks[0, 0].Size = 0) then
    Invalid;
  for var Entry in Tracks do
    if Entry.Known and not Entry.Found then
      Invalid;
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
const
  MaxCells = 1024 * 1024;
type
  TGapSample = record
    Offset, Bits, Span: Integer;
  end;

  TGapList = TArray<TGapSample>;
var
  Cells: TBytes;
  Cursor, Limit, LastData: Integer;

  function ElementSize(var P: Integer; Tag: Byte): Integer;
  begin
    var Width := Tag shr 5;
    if (Width = 0) or (Width > 4) or (P > Limit - Width) then
      Invalid;
    Result := 0;
    for var I := 1 to Width do
    begin
      if Result > MaxCells then
        Invalid;
      Result := Result * 256 + FImage[P];
      Inc(P);
    end;
    if Result > MaxCells then
      Invalid;
  end;

  function ImageBit(Base, BitIndex: Integer): Byte;
  begin
    Result := (FImage[Base + BitIndex div 8] shr (7 - (BitIndex and 7))) and 1;
  end;

  procedure PutCell(Bit: Byte);
  begin
    if Cursor >= Length(Cells) then
      Invalid;
    Cells[Cursor] := Bit;
    Inc(Cursor);
  end;

  procedure PutData(Bit: Byte);
  begin
    PutCell(1 xor (LastData or Bit));
    PutCell(Bit);
    LastData := Bit;
  end;

  procedure ReadGapList(var P: Integer; out Samples: TGapList; out Fixed: Integer);
  begin
    Samples := nil;
    Fixed := 0;
    var Span := 0;
    while P < Limit do
    begin
      var Tag := FImage[P];
      Inc(P);
      if Tag = 0 then
        Exit;
      var N := ElementSize(P, Tag);
      case Tag and 31 of
        1:
          Span := N * 2; // The stored length counts data bits, before MFM encoding.
          2:
          begin
            if (N = 0) or (P > Limit - (N + 7) div 8) or (Length(Samples) >= 1024) then
              Invalid;
            var J := Length(Samples);
            SetLength(Samples, J + 1);
            Samples[J].Offset := P;
            Samples[J].Bits := N;
            Samples[J].Span := Span;
            Inc(Fixed, Span);
            if Fixed > MaxCells then
              Invalid;
            Span := 0;
            Inc(P, (N + 7) div 8);
          end;
      else
        Invalid;
      end;
    end;
    Invalid;
  end;

  procedure GapPattern(const Sample: TGapSample; Count: Integer; FromEnd: Boolean);
  begin
    var Phase := 0;
    if FromEnd then
      Phase := (Sample.Bits - (Count div 2 mod Sample.Bits)) mod Sample.Bits;
    for var I := 1 to Count div 2 do
    begin
      PutData(ImageBit(Sample.Offset, Phase));
      Inc(Phase);
      if Phase = Sample.Bits then
        Phase := 0;
    end;
    if Odd(Count) then
      PutCell(0);
  end;

  procedure Gap(Header, Count, Flags: Integer);
  begin
    if Count = 0 then
      Exit;
    var P: Integer;
    var ForwardList, BackwardList: TGapList;
    var F, B: Integer;
    F := 0;
    B := 0;
    if (FEncoder = 2) and (Flags and 3 <> 0) then
    begin
      var Offset := BE32(Header + 8);
      if (Offset < Cardinal(Track.Blocks * 32)) or (Offset >= Cardinal(Track.Size)) then
        Invalid;
      P := Track.Offset + Integer(Offset);
      if Odd(Flags) then
        ReadGapList(P, ForwardList, F);
      if Flags and 2 <> 0 then
        ReadGapList(P, BackwardList, B);
    end;
    var Extra := Count - F - B;
    if Extra < 0 then
      Invalid;
    var Left := Extra;
    if Length(BackwardList) > 0 then
    begin
      // Only a list with an open span can absorb the variable part of the gap.
      // Splitting it across a fixed suffix shifts the MFM phase inside the
      // repeated pattern when a sector extends past the last block.
      if Length(ForwardList) = 0 then
        Left := 0
      else if BackwardList[0].Span = 0 then
        if ForwardList[High(ForwardList)].Span = 0 then
          Left := Extra div 2
        else
          Left := 0;
    end;
    for var I := 0 to High(ForwardList) do
      GapPattern(ForwardList[I], ForwardList[I].Span + Ord(I = High(ForwardList)) * Left, False);
    if (Length(ForwardList) = 0) and (Length(BackwardList) = 0) then
    begin
      var DefaultSample: TGapSample;
      DefaultSample.Offset := Header + 27;
      DefaultSample.Bits := 8;
      GapPattern(DefaultSample, Extra, False);
    end;
    for var I := 0 to High(BackwardList) do
      GapPattern(BackwardList[I], BackwardList[I].Span + Ord(I = 0) * (Extra - Left), True);
  end;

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
  Limit := Track.Offset + Track.Size;
  Cursor := 0;
  LastData := 0;
  var Total: Int64 := 0;
  for var Block := 0 to Track.Blocks - 1 do
  begin
    var Header := Track.Offset + Block * 32;
    Inc(Total, Int64(BE32(Header)) + BE32(Header + 4));
    if Total > MaxCells then
      Invalid;
  end;
  SetLength(Cells, Total);
  for var Block := 0 to Track.Blocks - 1 do
  begin
    var Header := Track.Offset + Block * 32;
    var EndData := Cursor + Integer(BE32(Header));
    var Flags := BE32(Header + 20);
    if EndData > Cursor then
    begin
      var Offset := BE32(Header + 28);
      if (Offset >= Cardinal(Track.Size)) or (Offset < Cardinal(Track.Blocks * 32)) then
        Invalid;
      var P := Track.Offset + Integer(Offset);
      while P < Limit do
      begin
        var Tag := FImage[P];
        Inc(P);
        if Tag = 0 then
          Break;
        var N := ElementSize(P, Tag);
        if (FEncoder <> 2) or (Flags and 4 = 0) then
          N := N * 8;
        var Kind := Tag and 31;
        if not (Kind in [1..5]) then
          Invalid;
        if (Kind <> 5) and (P > Limit - (N + 7) div 8) then
          Invalid;
        for var I := 0 to N - 1 do
          case Kind of
            1, 4:
              begin
                LastData := ImageBit(P, I);
                PutCell(LastData);
              end;
            2, 3:
              PutData(ImageBit(P, I));
            5:
              PutData(0);
          end;
        if Kind <> 5 then
          Inc(P, (N + 7) div 8);
      end;
      if Cursor <> EndData then
        Invalid;
    end;
    Gap(Header, BE32(Header + 4), Flags);
  end;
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
  var NextByte := (Revolution - Integer(Track.StartBit mod Cardinal(Revolution))) mod Revolution;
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

