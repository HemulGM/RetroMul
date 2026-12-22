unit Amiga.Disk;

interface

uses
  System.SysUtils, HW.Floppy.IPF;

const
  ADFSize = 160 * 11 * 512;
  TrackWords = 6250;
  MaxDriveTracks = 168; // UAE-1ADF and IPF can carry extra cylinders.

type
  TAmigaField = procedure(var Value; Size: Integer) of object;

  TAmigaDisk = class
  private
    FImage: TBytes;
    FIPF: TIPFImage;
    FPreserved: Boolean;
    FCells: TBytes;
    FRates: TArray<Integer>;
    FExtended: Boolean;
    FRaw: array[0..MaxDriveTracks - 1] of TBytes;
    FBits: array[0..MaxDriveTracks - 1] of Integer;
    FOrigin: Integer;
    // HLE logical reads only. Raw preserved tracks are immutable.
    FSectors: array[0..159] of TBytes;
    FSectorMask: array[0..159] of Word;
    FTrack: Integer;
    FWords: array[0..TrackWords - 1] of Word;
    procedure DecodeSectors(Track: Integer);
    procedure LoadExtended(const Data: TBytes);
    procedure Encode(Track: Integer);
  public
    Dirty, WriteProtected: Boolean;
    property Preserved: Boolean read FPreserved;
    constructor Create(const Data: TBytes);
    function ReadWord(Track, Position: Integer): Word;
    function TrackBits(Track: Integer): Integer;
    function CellRate(Position, Cells: Integer): Integer; inline;
    function ReadCell(Track, Position: Integer; SampleTime: Cardinal = 0): Byte;
    function ReadBits(Track, Position: Integer): Word;
    procedure WriteWord(Track, Position: Integer; Value: Word);
    procedure TransferTrack(const Field: TAmigaField; Loading: Boolean);
    function ReadSector(Number: Cardinal; var Buffer): Boolean;
    function BootVirusName: string;
    function SavedImage: TBytes;
    procedure LoadSavedImage(const Raw: TBytes; Modified: Boolean = False);
  end;

implementation

const
  DataMask = $55555555;

constructor TAmigaDisk.Create(const Data: TBytes);
begin
  inherited Create;
  if (Length(Data) >= 12) and CompareMem(@Data[0], PAnsiChar(AnsiString('UAE-1ADF')), 8) then
    LoadExtended(Data)
  else if (Length(Data) >= 88) and CompareMem(@Data[0], PAnsiChar(AnsiString('CAPS')), 4) then
  begin
    FIPF.Load(Data);
    FTrack := -1;
    FPreserved := True;
    WriteProtected := True;
  end
  else
    LoadSavedImage(Data);
end;

// UAE-1ADF, DD, one revolution per track. Preserve raw tracks, encode
// sector tracks with the same MFM encoder as a standard AmigaDOS disk.
procedure TAmigaDisk.LoadExtended(const Data: TBytes);

  function Read24(P: Integer): Integer;
  begin
    Result := (Data[P] shl 16) or (Data[P + 1] shl 8) or Data[P + 2];
  end;

begin
  var Count := (Data[10] shl 8) or Data[11];
  var Offset := 12 + Count * 12;
  if (Count < 160) or (Count > MaxDriveTracks) or (Offset > Length(Data)) then
    raise EArgumentException.Create('Unsupported extended ADF track layout.');
  SetLength(FImage, Count * 11 * 512);
  for var I := 0 to Count - 1 do
  begin
    var P := 12 + 12 * I;
    var Size := Read24(P + 5);
    var Bits := Read24(P + 9);
    if (Data[P + 2] <> 0) or (Data[P + 3] > 1) or (Size > 20000) or (Bits > Size * 8) or
      (Size > Length(Data) - Offset) or ((Data[P + 3] = 0) and (Size <> 11 * 512)) then
      raise EArgumentException.Create('Unsupported extended ADF track layout.');
    if Data[P + 3] = 0 then
      Move(Data[Offset], FImage[I * 11 * 512], Size)
    else
    begin
      FBits[I] := Bits;
      FRaw[I] := Copy(Data, Offset, (Bits + 7) div 8);
      if Bits = 0 then
        FBits[I] := -1;
    end;
    Inc(Offset, Size);
  end;
  FExtended := True;
  FPreserved := True;
  WriteProtected := True;
  FTrack := -1;
end;

procedure TAmigaDisk.LoadSavedImage(const Raw: TBytes; Modified: Boolean);
begin
  if Length(Raw) <> ADFSize then
    raise EArgumentException.Create('Expected an 880 KiB Amiga ADF disk.');
  FImage := Copy(Raw);
  Dirty := Modified;
  FTrack := -1;
end;

// A save can interrupt a write before the final checksum-valid sector exists.
procedure TAmigaDisk.TransferTrack(const Field: TAmigaField; Loading: Boolean);
begin
  if FPreserved then
    Exit;
  Field(FTrack, SizeOf(FTrack));
  if Loading and ((FTrack < -1) or (FTrack >= MaxDriveTracks)) then
    raise EArgumentException.Create('Invalid Amiga state.');
  Field(FWords, SizeOf(FWords));
end;

function TAmigaDisk.SavedImage: TBytes;
begin
  Result := Copy(FImage);
end;

// AmigaDOS trackdisk layout. All offsets are in 32-bit cells before clock insertion.
procedure TAmigaDisk.Encode(Track: Integer);
var
  Cells: array[0..271] of Cardinal;

  procedure SplitCell(Index, Gap: Integer; Value: Cardinal);
  begin
    Cells[Index] := (Value shr 1) and DataMask;
    Cells[Index + Gap] := Value and DataMask;
  end;

begin
  FTrack := Track;
  FillChar(FWords, SizeOf(FWords), $AA);
  if Cardinal(Track) >= Cardinal(Length(FImage) div (11 * 512)) then
    Exit;
  var Pos := 0;
  var Last := Cardinal(0);
  for var Sector := 0 to 10 do
  begin
    FillChar(Cells, SizeOf(Cells), 0);
    Cells[1] := $44894489;
    SplitCell(2, 1, Cardinal($FF000000) or Cardinal((Track shl 16) or (Sector shl 8) or (11 - Sector)));
    SplitCell(12, 1, Cells[2] xor Cells[3]);
    var Check := Cardinal(0);
    for var I := 0 to 127 do
    begin
      var P := (Track * 11 + Sector) * 512 + 4 * I;
      var V := (Cardinal(FImage[P]) shl 24) or (FImage[P + 1] shl 16) or (FImage[P + 2] shl 8) or FImage[P + 3];
      SplitCell(16 + I, 128, V);
      Check := Check xor Cells[16 + I] xor Cells[144 + I];
    end;
    SplitCell(14, 1, Check);
    for var I := 0 to High(Cells) do
    begin
      var V := Cells[I];
      if I <> 1 then
        V := V or (not ((V shr 1) or (V shl 1) or (Last shl 31)) and $AAAAAAAA);
      FWords[Pos] := V shr 16;
      FWords[Pos + 1] := Word(V);
      Inc(Pos, 2);
      Last := V;
    end;
  end;
  if Last and 1 <> 0 then
    FWords[Pos] := $2AAA;
end;

function TAmigaDisk.TrackBits(Track: Integer): Integer;
begin
  if not FPreserved or (FExtended and (FBits[Track] = 0)) then
    Exit(TrackWords * 16);
  if FTrack <> Track then
  begin
    var Start := Cardinal(0);
    if FExtended then
    begin
      if FBits[Track] <= 0 then
        FCells := nil
      else
      begin
        SetLength(FCells, FBits[Track]);
        for var I := 0 to High(FCells) do
          FCells[I] := (FRaw[Track][I shr 3] shr (7 - (I and 7))) and 1;
      end;
    end
    else
    begin
      var Info := FIPF.Tracks[Track shr 1, Track and 1];
      FCells := FIPF.Decode(Info, True);
      Start := Info.StartBit;
      var Periods := FIPF.CellPeriods(Info);
      SetLength(FRates, Length(Periods));
      var Total: Int64 := 0;
      for var Duration in Periods do
        Inc(Total, Duration);
      for var I := 0 to High(Periods) do
        FRates[I] := (Total * 5 + Periods[I] div 2) div Periods[I];
    end;
    FTrack := Track;
    if Length(FCells) >= 16 then
    begin
      var Count := Integer(Length(FCells));
      FOrigin := (Count - Integer(Start mod Cardinal(Count))) mod Count;
    end;
  end;
  if Length(FCells) < 16 then
    Exit(TrackWords * 16);
  Result := Length(FCells);
end;

function TAmigaDisk.CellRate(Position, Cells: Integer): Integer;
begin
  if Length(FRates) = 0 then
    Exit(Cells * 5);
  Result := FRates[(Position + FOrigin) mod Length(FRates)];
end;

// Unstable IPF regions have no reproducible flux pattern. Sample them
// against emulated time, so restoring a snapshot repeats the same read.
function SampleCell(Cell: Byte; Position, SampleTime: Cardinal): Byte; inline;
begin
  if Cell <> IPFWeakCell then
    Exit(Cell);
  var Noise := Cardinal(UInt64(Position + 1) * $9E3779B1) xor SampleTime;
  Noise := Cardinal(UInt64(Noise xor (Noise shr 16)) * $85EBCA6B);
  Result := Ord(Noise shr 30 = 0);
end;

function TAmigaDisk.ReadCell(Track, Position: Integer; SampleTime: Cardinal): Byte;
begin
  if FPreserved and not (FExtended and (FBits[Track] = 0)) then
  begin
    if FTrack <> Track then
      TrackBits(Track);
    if Length(FCells) < 16 then
      Exit(1 - (Position and 1));
    var Index := FOrigin + Position;
    if Index >= Length(FCells) then
      Dec(Index, Length(FCells));
    Exit(SampleCell(FCells[Index], Index, SampleTime));
  end;
  if FTrack <> Track then
    Encode(Track);
  Result := (FWords[Position shr 4] shr (15 - (Position and 15))) and 1;
end;

function TAmigaDisk.ReadWord(Track, Position: Integer): Word;
begin
  Result := ReadBits(Track, Position * 16);
end;

// Position is measured from the index. A word can straddle the index
// on an IPF or extended ADF without dropping the final partial word.
function TAmigaDisk.ReadBits(Track, Position: Integer): Word;
begin
  if FPreserved and not (FExtended and (FBits[Track] = 0)) then
  begin
    var Count := TrackBits(Track);
    if Length(FCells) < 16 then
      Exit($AAAA);
    var P := (FOrigin + Position) mod Count;
    Result := 0;
    for var I := 1 to 16 do
    begin
      Result := (Result shl 1) or SampleCell(FCells[P], P, 0);
      Inc(P);
      if P >= Length(FCells) then
        P := 0;
    end;
    Exit;
  end;
  if FTrack <> Track then
    Encode(Track);
  var Index := Position shr 4;
  Result := FWords[Index];
  var Shift := Position and 15;
  if Shift <> 0 then
    Result := (Result shl Shift) or (FWords[(Index + 1) mod TrackWords] shr (16 - Shift));
end;

// Read a logical DD sector without changing the angular position of DF0.
// IPF and raw ADF tracks may wrap anywhere, including inside the sync pair.
procedure TAmigaDisk.DecodeSectors(Track: Integer);
var
  Origin, Count: Integer;

  function Cell(Index: Integer): Cardinal;
  begin
    var Pos := (Origin + 32 * Index) mod Count;
    Result := ((Cardinal(ReadBits(Track, Pos)) shl 16) or
      ReadBits(Track, (Pos + 16) mod Count)) and DataMask;
  end;

begin
  SetLength(FSectors[Track], 11 * 512);
  Count := TrackBits(Track);
  if Count < 544 * 16 then
    Exit;
  var Window := Cardinal(0);
  for var I := 0 to (Count + 30) div 16 do
  begin
    var Bits := ReadBits(Track, I * 16 mod Count);
    for var Bit := 15 downto 0 do
    begin
      Window := (Window shl 1) or ((Bits shr Bit) and 1);
      if Window <> $44894489 then
        Continue;
      Origin := I * 16 + 16 - Bit;
      var Header := (Cell(0) shl 1) or Cell(1);
      var Sector := Byte(Header shr 8);
      if (Header shr 16 <> Cardinal($FF00 + Track)) or (Sector > 10) or
        (FSectorMask[Track] and (1 shl Sector) <> 0) then
        Continue;
      var Check := (Cell(10) shl 1) or Cell(11);
      for var J := 0 to 9 do
        Check := Check xor Cell(J);
      if Check <> 0 then
        Continue;
      Check := (Cell(12) shl 1) or Cell(13);
      var Data: array[0..511] of Byte;
      for var J := 0 to 127 do
      begin
        var Hi := Cell(14 + J);
        var Lo := Cell(142 + J);
        Check := Check xor Hi xor Lo;
        var Value := (Hi shl 1) or Lo;
        for var K := 0 to 3 do
          Data[J * 4 + K] := Byte(Value shr (24 - K * 8));
      end;
      if Check = 0 then
      begin
        Move(Data, FSectors[Track][Sector * 512], SizeOf(Data));
        FSectorMask[Track] := FSectorMask[Track] or (1 shl Sector);
        if FSectorMask[Track] = $7FF then
          Exit;
      end;
    end;
  end;
end;

function TAmigaDisk.ReadSector(Number: Cardinal; var Buffer): Boolean;
begin
  Result := False;
  if Number >= ADFSize div 512 then
    Exit;
  var Track := Number div 11;
  if not FPreserved or (FExtended and (FBits[Track] = 0)) then
  begin
    Move(FImage[Number * 512], Buffer, 512);
    Exit(True);
  end;
  if FSectors[Track] = nil then
    DecodeSectors(Track);
  var Sector := Number mod 11;
  Result := FSectorMask[Track] and (1 shl Sector) <> 0;
  if Result then
    Move(FSectors[Track][Sector * 512], Buffer, 512);
end;

function TAmigaDisk.BootVirusName: string;
var
  Count, Origin: Integer;

  function Cell(Index: Integer): Cardinal;
  begin
    var Pos := (Origin + 32 * Index) mod Count;
    Result := ((Cardinal(ReadBits(0, Pos)) shl 16) or ReadBits(0, (Pos + 16) mod Count)) and DataMask;
  end;

  function BootLong(Offset: Integer): Cardinal;
  begin
    if not FPreserved or (FExtended and (FBits[0] = 0)) then
      Exit((Cardinal(FImage[Offset]) shl 24) or (FImage[Offset + 1] shl 16) or
        (FImage[Offset + 2] shl 8) or FImage[Offset + 3]);
    // AmigaDOS data starts 14 longwords after the sync pair, odd bits first.
    var Index := 14 + Offset div 4;
    Result := (Cell(Index) shl 1) or Cell(Index + 128);
  end;

  function Identify: string;
  begin
    // Match the boot branch and entry code, independent of the disk name,
    // message, copy count and boot checksum.
    if (BootLong(12) = $6000003E) and (BootLong(76) = $48E77F7F) and
      (BootLong(80) = $2C780004) and (BootLong(84) = $33FC4000) and
      (BootLong(88) = $00DFF09A) and (BootLong(92) = $062E0001) and (BootLong(96) = $0126302E) then
      Exit('Byte Bandit');
    if (BootLong(12) = $41FAFFF2) and (BootLong(16) = $43F90007) and
      (BootLong(20) = $EC00303C) and (BootLong(24) = $010022D8) and
      (BootLong(28) = $51C8FFFC) and (BootLong(32) = $4EB90007) and (BootLong(36) = $EC8843FA) then
      Exit('SCA');
    Result := '';
  end;

begin
  Result := '';
  if not FPreserved or (FExtended and (FBits[0] = 0)) then
    Exit(Identify);

  Count := TrackBits(0);
  if Count < 544 * 16 then
    Exit;
  // IPF and raw extended ADF can start anywhere in a sector, even inside sync.
  var Window := Cardinal(0);
  for var I := 0 to (Count + 30) div 16 do
  begin
    var Bits := ReadBits(0, I * 16 mod Count);
    for var Bit := 15 downto 0 do
    begin
      Window := (Window shl 1) or ((Bits shr Bit) and 1);
      if Window <> $44894489 then
        Continue;
      Origin := I * 16 + 16 - Bit;
      var Header := (Cell(0) shl 1) or Cell(1);
      if Header shr 8 = $FF0000 then
      begin
        Result := Identify;
        if Result <> '' then
          Exit;
      end;
    end;
  end;
end;

procedure TAmigaDisk.WriteWord(Track, Position: Integer; Value: Word);

  function At(Offset: Integer): Word;
  begin
    Result := FWords[(Position + TrackWords - 543 + Offset) mod TrackWords];
  end;

  function Cell(Index: Integer): Cardinal;
  begin
    Result := ((Cardinal(At(2 * Index)) shl 16) or At(2 * Index + 1)) and DataMask;
  end;

  function Decode(Index, Gap: Integer): Cardinal;
  begin
    Result := (Cell(Index) shl 1) or Cell(Index + Gap);
  end;

begin
  if FPreserved or WriteProtected or (Cardinal(Track) >= ADFSize div (11 * 512)) then
    Exit;
  if FTrack <> Track then
    Encode(Track);
  FWords[Position] := Value;
  if (At(2) <> $4489) or (At(3) <> $4489) then
    Exit;
  var Header := Decode(2, 1);
  var Sector := Byte(Header shr 8);
  if (Header shr 16 <> Cardinal($FF00 + Track)) or (Sector > 10) then
    Exit;
  var Check := Decode(12, 1);
  for var I := 2 to 11 do
    Check := Check xor Cell(I);
  if Check <> 0 then
    Exit;
  Check := Decode(14, 1);
  for var I := 16 to 271 do
    Check := Check xor Cell(I);
  if Check <> 0 then
    Exit;
  for var I := 0 to 127 do
  begin
    var V := Decode(16 + I, 128);
    var P := (Track * 11 + Sector) * 512 + I * 4;
    for var J := 0 to 3 do
      FImage[P + J] := Byte(V shr (24 - 8 * J));
  end;
  Dirty := True;
end;

end.

