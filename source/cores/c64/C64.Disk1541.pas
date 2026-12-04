unit C64.Disk1541;

interface

uses
  System.SysUtils;

const
  Disk1541HalfTracks = 84;
  Disk1541MaxImage = 1300000;

type
  TDisk1541Track = record
    Data, SpeedMap: TBytes;
    Zone: Byte;
  end;

  TDisk1541 = class
  private
    FTracks: array[0..Disk1541HalfTracks - 1] of TDisk1541Track;
    FDirty: Boolean;
    procedure DecodeD64(const Image: TBytes);
    procedure DecodeG64(const Image: TBytes);
  public
    constructor Create(const Image: TBytes; GCR: Boolean);
    function EncodeG64: TBytes;
    procedure RestoreG64(const Image: TBytes; Changed: Boolean);
    function TrackBits(HalfTrack: Integer): Integer;
    function CellTicks(HalfTrack, Index: Integer): Integer;
    function ReadBit(HalfTrack, Index: Integer): Byte;
    procedure WriteBit(HalfTrack, Index: Integer; Value: Byte);
    procedure FormatTrack(HalfTrack, Zone: Integer);
    property Dirty: Boolean read FDirty;
  end;

implementation

uses
  System.Classes, C64.Media;

const
  G64Magic: AnsiString = 'GCR-1541';
  MaxTrackBytes = 12000;
  ZoneBytes: array[0..3] of Integer = (6250, 6666, 7142, 7692);
  GCRCodes: array[0..15] of Byte = (
    $0A, $0B, $12, $13, $0E, $0F, $16, $17, $09, $19, $1A, $1B, $0D, $1D, $1E, $15);

function ReadWord(const Data: TBytes; Offset: Integer): Word;
begin
  Result := Data[Offset] or (Word(Data[Offset + 1]) shl 8);
end;

function ReadDWord(const Data: TBytes; Offset: Integer): Cardinal;
begin
  Result := ReadWord(Data, Offset) or (Cardinal(ReadWord(Data, Offset + 2)) shl 16);
end;

procedure WriteWord(var Data: TBytes; Offset: Integer; Value: Word);
begin
  Data[Offset] := Byte(Value);
  Data[Offset + 1] := Byte(Value shr 8);
end;

procedure WriteDWord(var Data: TBytes; Offset: Integer; Value: Cardinal);
begin
  WriteWord(Data, Offset, Word(Value));
  WriteWord(Data, Offset + 2, Word(Value shr 16));
end;

function TrackZone(Track: Integer): Integer;
begin
  case Track of
    1..17:
      Result := 3;
    18..24:
      Result := 2;
    25..30:
      Result := 1;
  else
    Result := 0;
  end;
end;

procedure GCREncode(var Encoded: TBytes; Offset: Integer; const Data: array of Byte);
begin
  var Window: UInt64 := 0;
  var Bits := 0;
  for var Value in Data do
  begin
    Window := (Window shl 10) or (UInt64(GCRCodes[Value shr 4]) shl 5) or GCRCodes[Value and $0F];
    Inc(Bits, 10);
    while Bits >= 8 do
    begin
      Dec(Bits, 8);
      Encoded[Offset] := Byte(Window shr Bits);
      Inc(Offset);
    end;
  end;
end;

constructor TDisk1541.Create(const Image: TBytes; GCR: Boolean);
begin
  inherited Create;
  if GCR then
    DecodeG64(Image)
  else
    DecodeD64(Image);
end;

procedure TDisk1541.DecodeD64(const Image: TBytes);
const
  Sectors: array[0..3] of Integer = (17, 18, 19, 21);
  EncodedSectorLength = 354;
var
  Header: array[0..7] of Byte;
  SectorData: array[0..259] of Byte;
begin
  var Count := C64DiskSectors(Length(Image));
  if Count = 0 then
    raise EReadError.Create('Invalid C64 disk size.');
  var TrackCount := 35 + (Count - 683) div 17;
  var DiskID1 := Image[(17 * 21) * 256 + $A2];
  var DiskID2 := Image[(17 * 21) * 256 + $A3];
  var SectorIndex := 0;
  for var Track := 1 to TrackCount do
  begin
    var HalfTrack := (Track - 1) * 2;
    var Zone := TrackZone(Track);
    var Bytes := ZoneBytes[Zone];
    FTracks[HalfTrack].Zone := Zone;
    var Data: TBytes;
    SetLength(Data, Bytes);
    FillChar(Data[0], Bytes, $55);
    for var Sector := 0 to Sectors[Zone] - 1 do
    begin
      var Offset := (Bytes * Sector) div Sectors[Zone];
      Assert((Offset >= 0) and (Offset + EncodedSectorLength <= Bytes));
      var Error := 1;
      if Length(Image) > Count * 256 then
        Error := Image[Count * 256 + SectorIndex];
      Header[0] := $08;
      if Error = 2 then
        Header[0] := $00;
      Header[2] := Sector;
      Header[3] := Track;
      Header[4] := DiskID2;
      Header[5] := DiskID1;
      if Error = 11 then
        Header[4] := Header[4] xor $FF;
      Header[1] := Header[2] xor Header[3] xor Header[4] xor Header[5];
      if Error = 9 then
        Header[1] := Header[1] xor $FF;
      Header[6] := $0F;
      Header[7] := $0F;
      if Error <> 3 then
        FillChar(Data[Offset], 5, $FF);
      GCREncode(Data, Offset + 5, Header);
      SectorData[0] := $07;
      if Error = 4 then
        SectorData[0] := $00;
      Move(Image[SectorIndex * 256], SectorData[1], 256);
      SectorData[257] := 0;
      for var Index := 1 to 256 do
        SectorData[257] := SectorData[257] xor SectorData[Index];
      if Error = 5 then
        SectorData[257] := SectorData[257] xor $FF;
      SectorData[258] := 0;
      SectorData[259] := 0;
      if Error <> 3 then
        FillChar(Data[Offset + 24], 5, $FF);
      GCREncode(Data, Offset + 29, SectorData);
      Inc(SectorIndex);
    end;
    FTracks[HalfTrack].Data := Data;
    Data := nil;
  end;
end;

procedure TDisk1541.DecodeG64(const Image: TBytes);
begin
  if (Length(Image) < 12) or (Length(Image) > Disk1541MaxImage) or
    not CompareMem(@Image[0], PAnsiChar(G64Magic), Length(G64Magic)) or (Image[8] <> 0) then
    raise EReadError.Create('Invalid C64 G64 image.');
  var Tracks := Image[9];
  var MaxLength := ReadWord(Image, 10);
  var TableEnd := 12 + Tracks * 8;
  if (Tracks = 0) or (Tracks > Disk1541HalfTracks) or (TableEnd > Length(Image)) or
    (MaxLength = 0) or (MaxLength > MaxTrackBytes) then
    raise EReadError.Create('Invalid C64 G64 image.');
  for var Track := 0 to Tracks - 1 do
  begin
    var Offset := ReadDWord(Image, 12 + Track * 4);
    if Offset = 0 then
      Continue;
    if (Offset < Cardinal(TableEnd)) or (Offset > Cardinal(Length(Image) - 2)) then
      raise EReadError.Create('Invalid C64 G64 track.');
    var Count := ReadWord(Image, Offset);
    if (Count = 0) or (Count > MaxLength) or (Count > Length(Image) - Integer(Offset) - 2) then
      raise EReadError.Create('Invalid C64 G64 track.');
    FTracks[Track].Data := Copy(Image, Offset + 2, Count);
    var Speed := ReadDWord(Image, 12 + (Tracks + Track) * 4);
    if Speed <= 3 then
      FTracks[Track].Zone := Speed
    else
    begin
      var SpeedCount := (Count + 3) div 4;
      if (Speed < Cardinal(TableEnd)) or (Speed > Cardinal(Length(Image) - SpeedCount)) then
        raise EReadError.Create('Invalid C64 G64 track.');
      FTracks[Track].SpeedMap := Copy(Image, Speed, SpeedCount);
      FTracks[Track].Zone := TrackZone(Track div 2 + 1);
    end;
  end;
end;

function TDisk1541.EncodeG64: TBytes;
begin
  const TableSize = 12 + Disk1541HalfTracks * 8;
  var Size := TableSize;
  var MaxLength := 1;
  for var Track in FTracks do
    if Track.Data <> nil then
    begin
      Inc(Size, Length(Track.Data) + 2 + Length(Track.SpeedMap));
      if Length(Track.Data) > MaxLength then
        MaxLength := Length(Track.Data);
    end;
  SetLength(Result, Size);
  Move(G64Magic[1], Result[0], Length(G64Magic));
  Result[9] := Disk1541HalfTracks;
  WriteWord(Result, 10, MaxLength);
  var Offset := TableSize;
  for var Index := 0 to High(FTracks) do
  begin
    var Track := FTracks[Index];
    if Track.Data = nil then
      Continue;
    WriteDWord(Result, 12 + Index * 4, Offset);
    WriteWord(Result, Offset, Length(Track.Data));
    Move(Track.Data[0], Result[Offset + 2], Length(Track.Data));
    Inc(Offset, Length(Track.Data) + 2);
    var Speed := Cardinal(Track.Zone);
    if Track.SpeedMap <> nil then
    begin
      Speed := Offset;
      Move(Track.SpeedMap[0], Result[Offset], Length(Track.SpeedMap));
      Inc(Offset, Length(Track.SpeedMap));
    end;
    WriteDWord(Result, 12 + (Disk1541HalfTracks + Index) * 4, Speed);
  end;
end;

procedure TDisk1541.RestoreG64(const Image: TBytes; Changed: Boolean);
begin
  var Disk := TDisk1541.Create(Image, True);
  try
    FTracks := Disk.FTracks;
    FDirty := Changed;
  finally
    Disk.Free;
  end;
end;

function TDisk1541.TrackBits(HalfTrack: Integer): Integer;
begin
  Result := Length(FTracks[HalfTrack].Data) * 8;
end;

function TDisk1541.CellTicks(HalfTrack, Index: Integer): Integer;
begin
  var Zone := FTracks[HalfTrack].Zone;
  // A speed-map byte stores four 2-bit zones in most-significant-first order.
  if FTracks[HalfTrack].SpeedMap <> nil then
    Zone := (FTracks[HalfTrack].SpeedMap[Index shr 5] shr (6 - ((Index shr 2) and 6))) and 3;
  Result := 16 - Zone;
end;

function TDisk1541.ReadBit(HalfTrack, Index: Integer): Byte;
begin
  Result := (FTracks[HalfTrack].Data[Index shr 3] shr (7 - (Index and 7))) and 1;
end;

procedure TDisk1541.WriteBit(HalfTrack, Index: Integer; Value: Byte);
begin
  var Offset := Index shr 3;
  var Mask := Byte($80 shr (Index and 7));
  var Current := FTracks[HalfTrack].Data[Offset];
  var Updated := (Current and not Mask) or (Value * Mask);
  if Updated <> Current then
  begin
    FTracks[HalfTrack].Data[Offset] := Updated;
    FDirty := True;
  end;
end;

procedure TDisk1541.FormatTrack(HalfTrack, Zone: Integer);
begin
  FTracks[HalfTrack].Zone := Zone;
  FTracks[HalfTrack].SpeedMap := nil;
  SetLength(FTracks[HalfTrack].Data, ZoneBytes[Zone]);
  FillChar(FTracks[HalfTrack].Data[0], ZoneBytes[Zone], $55);
  FDirty := True;
end;

end.

