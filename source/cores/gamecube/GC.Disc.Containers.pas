unit GC.Disc.Containers;

interface

uses
  System.Classes;

function OpenGameCubeBlockImage(Source: TStream; Magic: Cardinal): TStream;

implementation

uses
  System.SysUtils, System.Math, System.Hash, GC.Disc, CHD.Zstd, GW.BZip2,
  Z7.Archive.Lzma;

const
  CISO = $4349534F;
  WIA = $57494101;
  RVZ = $52565A01;
  SectorSize = $8000;
  HeaderSize = $48;
  DiscMetadataSize = $DC;
  MaxChunkSize = 64 * 1024 * 1024;
  MaxGroups = ( GC_DISC_SIZE + SectorSize - 1) div SectorSize;

type
  TBlockImage = class(TStream)
  protected
    FSource: TStream;
    FPosition, FSize: Int64;
    function GetSize: Int64; override;
    function FileBytes(Offset: UInt64; Count: Cardinal): TBytes;
  public
    constructor Create(Source: TStream);
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

  TCISOImage = class(TBlockImage)
  private
    FBlockSize: Cardinal;
    FOffsets: TArray<Int64>;
  public
    constructor Create(Source: TStream);
    function Read(var Buffer; Count: Longint): Longint; override;
  end;

  TDiscExtent = record
    Start, Finish: Int64;
    FirstGroup: Integer;
  end;

  TDiscGroup = record
    Offset: Int64;
    Stored, PackedSize: Cardinal;
    Compression: Cardinal;
  end;

  TWIARVZImage = class(TBlockImage)
  private
    FExtents: TArray<TDiscExtent>;
    FGroups: TArray<TDiscGroup>;
    FProperties, FHeader, FCachedData: TBytes;
    FChunkSize, FCompression: Cardinal;
    FCachedGroup: Integer;
    function Decode(const Data: TBytes; Expected: Integer; Codec: Cardinal): TBytes;
    function ReadGroup(Index, Expected: Integer; DiscOffset: Int64): TBytes;
  public
    constructor Create(Source: TStream; IsRVZ: Boolean);
    function Read(var Buffer; Count: Longint): Longint; override;
  end;

procedure InvalidImage;
begin
  raise EGameCubeDisc.Create('Invalid GameCube compressed image.');
end;

function BE64(const Data: TBytes; Offset: Integer): UInt64;
begin
  Result := (UInt64(GameCubeBE32(Data, Offset)) shl 32) or GameCubeBE32(Data, Offset + 4);
end;

function LE32(const Data: TBytes; Offset: Integer): Cardinal;
begin
  Result := Cardinal(Data[Offset]) or (Cardinal(Data[Offset + 1]) shl 8) or
    (Cardinal(Data[Offset + 2]) shl 16) or (Cardinal(Data[Offset + 3]) shl 24);
end;

procedure VerifySHA1(const Data, Digest: TBytes; Count, DigestOffset: Integer);
begin
  var Hash := THashSHA1.Create;
  Hash.Update(Data[0], Count);
  var Actual := Hash.HashAsBytes;
  if not CompareMem(@Actual[0], @Digest[DigestOffset], Length(Actual)) then
    InvalidImage;
end;

constructor TBlockImage.Create(Source: TStream);
begin
  inherited Create;
  FSource := Source;
end;

function TBlockImage.GetSize: Int64;
begin
  Result := FSize;
end;

function TBlockImage.FileBytes(Offset: UInt64; Count: Cardinal): TBytes;
begin
  if (Offset > UInt64(FSource.Size)) or (Count > UInt64(FSource.Size) - Offset) or
    (Count > MaxChunkSize * 2) then
    InvalidImage;
  SetLength(Result, Count);
  if Count <> 0 then
  begin
    FSource.Position := Int64(Offset);
    FSource.ReadBuffer(Result[0], Count);
  end;
end;

function TBlockImage.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  var Base: Int64 := 0;
  case Origin of
    soCurrent:
      Base := FPosition;
    soEnd:
      Base := FSize;
  end;
  if (Offset < -Base) or (Offset > FSize - Base) then
    InvalidImage;
  FPosition := Base + Offset;
  Result := FPosition;
end;

function TBlockImage.Write(const Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('GameCube disc images are read-only.');
end;

constructor TCISOImage.Create(Source: TStream);
begin
  inherited Create(Source);
  var Header := FileBytes(0, SectorSize);
  FBlockSize := LE32(Header, 4);
  if (FBlockSize = 0) or (FBlockSize > MaxChunkSize) then
    InvalidImage;
  SetLength(FOffsets, SectorSize - 8);
  var EndOfData: Int64 := SectorSize;
  for var Index := 0 to High(FOffsets) do
  begin
    FOffsets[Index] := -1;
    case Header[Index + 8] of
      0:
        ;
      1:
        begin
          FOffsets[Index] := EndOfData;
          Inc(EndOfData, FBlockSize);
        end;
    else
      InvalidImage;
    end;
  end;
  if EndOfData > Source.Size then
    InvalidImage;
  FSize := Min(Int64(GC_DISC_SIZE), Int64(Length(FOffsets)) * FBlockSize);
end;

function TCISOImage.Read(var Buffer; Count: Longint): Longint;
begin
  var Available := Integer(Min(Int64(Count), FSize - FPosition));
  Result := 0;
  var Dest := PByte(@Buffer);
  while Result < Available do
  begin
    var Index := FPosition div FBlockSize;
    var Offset := Integer(FPosition mod FBlockSize);
    var Part := Min(Available - Result, Integer(FBlockSize) - Offset);
    if FOffsets[Index] < 0 then
      FillChar(Dest^, Part, 0)
    else
    begin
      FSource.Position := FOffsets[Index] + Offset;
      FSource.ReadBuffer(Dest^, Part);
    end;
    Inc(Dest, Part);
    Inc(Result, Part);
    Inc(FPosition, Part);
  end;
end;

function DecodePurge(const Data: TBytes; Expected: Integer): TBytes;
begin
  var Limit := Length(Data) - 20;
  if Limit < 0 then
    InvalidImage;
  VerifySHA1(Data, Data, Limit, Limit);
  SetLength(Result, Expected);
  var Position := 0;
  var PreviousEnd: Cardinal := 0;
  while Position < Limit do
  begin
    if Limit - Position < 8 then
      InvalidImage;
    var Offset := GameCubeBE32(Data, Position);
    var Count := GameCubeBE32(Data, Position + 4);
    Inc(Position, 8);
    if (Offset < PreviousEnd) or (Offset > Cardinal(Expected)) or
      (Count > Cardinal(Expected) - Offset) or (Count > Cardinal(Limit - Position)) then
      InvalidImage;
    if Count <> 0 then
      Move(Data[Position], Result[Offset], Count);
    Inc(Position, Count);
    PreviousEnd := Offset + Count;
  end;
end;

function TWIARVZImage.Decode(const Data: TBytes; Expected: Integer; Codec: Cardinal): TBytes;
begin
  try
    case Codec of
      0:
        Result := Data;
      1:
        Result := DecodePurge(Data, Expected);
      2:
        Result := DecodeGWBZip2(Data, Expected);
      3, 4:
        begin
          var Input := TBytesStream.Create(Data);
          try
            var Output := TBytesStream.Create;
            try
              DecodeLzma(Input, Output, Length(Data), Expected, FProperties, Codec = 4, nil);
              Result := Copy(Output.Bytes, 0, Output.Size);
            finally
              Output.Free;
            end;
          finally
            Input.Free;
          end;
        end;
      5:
        Result := CHDZstd(Data, Expected);
    else
      InvalidImage;
    end;
  except
    on E: EGameCubeDisc do
      raise;
    on E: EOutOfMemory do
      raise;
    on E: Exception do
      raise EGameCubeDisc.CreateFmt('Invalid GameCube compressed image: %s', [E.Message]);
  end;
  if Length(Result) <> Expected then
    InvalidImage;
end;

constructor TWIARVZImage.Create(Source: TStream; IsRVZ: Boolean);
begin
  inherited Create(Source);
  var Header := FileBytes(0, HeaderSize);
  var DiscSize := GameCubeBE32(Header, $C);
  var ImageSize := BE64(Header, $24);
  if (DiscSize < $D5) or (DiscSize > DiscMetadataSize) or
    (ImageSize < $440) or (ImageSize > GC_DISC_SIZE) or (BE64(Header, $2C) <> UInt64(Source.Size)) or
    (GameCubeBE32(Header, 8) > $01000000) then
    InvalidImage;
  FSize := Int64(ImageSize);
  VerifySHA1(Header, Header, $34, $34);
  var Disc := FileBytes(HeaderSize, DiscSize);
  VerifySHA1(Disc, Header, Integer(DiscSize), $10);
  if (GameCubeBE32(Disc, 0) <> 1) or (GameCubeBE32(Disc, $90) <> 0) then
    InvalidImage;
  FHeader := Copy(Disc, $10, $80);
  FCompression := GameCubeBE32(Disc, 4);
  FChunkSize := GameCubeBE32(Disc, $C);
  if (FCompression > 5) or (IsRVZ and (FCompression = 1)) or
    (not IsRVZ and (FCompression = 5)) or (FChunkSize < SectorSize) or (FChunkSize > MaxChunkSize) then
    InvalidImage;
  if IsRVZ and (FChunkSize < 2 * 1024 * 1024) then
  begin
    if FChunkSize and (FChunkSize - 1) <> 0 then
      InvalidImage;
  end
  else if FChunkSize mod (2 * 1024 * 1024) <> 0 then
    InvalidImage;
  var PropertyCount := Disc[$D4];
  if (PropertyCount > 7) or ($D5 + Cardinal(PropertyCount) > DiscSize) or
    ((FCompression = 3) and (PropertyCount <> 5)) or ((FCompression = 4) and (PropertyCount <> 1)) then
    InvalidImage;
  FProperties := Copy(Disc, $D5, PropertyCount);
  // Keep the dictionary within the supported in-memory decoder range.
  if ((FCompression = 3) and (LE32(FProperties, 1) > MaxChunkSize)) or
    ((FCompression = 4) and (FProperties[0] > 32)) then
    InvalidImage;

  var ExtentCount := GameCubeBE32(Disc, $B4);
  var GroupCount := GameCubeBE32(Disc, $C4);
  if (ExtentCount = 0) or (ExtentCount > MaxGroups) or (GroupCount = 0) or (GroupCount > MaxGroups) then
    InvalidImage;
  var Extents := Decode(FileBytes(BE64(Disc, $B8), GameCubeBE32(Disc, $C0)), Integer(ExtentCount * 24), FCompression);
  var GroupSize := 8;
  if IsRVZ then
    GroupSize := 12;
  var Groups := Decode(FileBytes(BE64(Disc, $C8), GameCubeBE32(Disc, $D0)), Integer(GroupCount) * GroupSize, FCompression);
  SetLength(FExtents, ExtentCount);
  SetLength(FGroups, GroupCount);

  var PreviousEnd: Int64 := $80;
  for var Index := 0 to High(FExtents) do
  begin
    var Offset := BE64(Extents, Index * 24);
    var Count := BE64(Extents, Index * 24 + 8);
    var FirstGroup := GameCubeBE32(Extents, Index * 24 + 16);
    var GroupSpan := GameCubeBE32(Extents, Index * 24 + 20);
    if (Offset > ImageSize) or (Count > ImageSize - Offset) or (Count = 0) or
      (FirstGroup >= GroupCount) or (GroupSpan > GroupCount - FirstGroup) then
      InvalidImage;
    var Aligned := Offset and not UInt64(SectorSize - 1);
    var Finish := Offset + Count;
    if (Max(Int64(Offset), Int64($80)) <> PreviousEnd) or
      (GroupSpan <> (Finish - Aligned + FChunkSize - 1) div FChunkSize) then
      InvalidImage;
    FExtents[Index].Start := Int64(Aligned);
    FExtents[Index].Finish := Int64(Finish);
    FExtents[Index].FirstGroup := Integer(FirstGroup);
    PreviousEnd := Int64(Finish);
  end;
  if PreviousEnd <> FSize then
    InvalidImage;
  for var Index := 0 to High(FGroups) do
  begin
    var Entry: ^TDiscGroup := @FGroups[Index];
    var Position := Index * GroupSize;
    Entry^.Offset := Int64(GameCubeBE32(Groups, Position)) * 4;
    Entry^.Stored := GameCubeBE32(Groups, Position + 4);
    Entry^.Compression := FCompression;
    if IsRVZ then
    begin
      if Entry^.Stored and $80000000 = 0 then
        Entry^.Compression := 0;
      Entry^.Stored := Entry^.Stored and $7FFFFFFF;
      Entry^.PackedSize := GameCubeBE32(Groups, Position + 8);
    end;
    if (Entry^.Stored <> 0) and ((Entry^.Offset > Source.Size) or
      (Entry^.Stored > Source.Size - Entry^.Offset) or (Entry^.Stored > MaxChunkSize * 2) or
      (Entry^.PackedSize > MaxChunkSize * 2)) then
      InvalidImage;
  end;
  FCachedGroup := -1;
end;

// Disc padding is generated from a 521-word lagged Fibonacci state.
procedure ReadPadding(const Data: TBytes; SeedOffset: Integer; Offset: Int64; Dest: PByte; Count: Integer);
const
  Shifts: array[0..3] of Byte = (24, 18, 8, 0);
var
  Words: array[0..520] of Cardinal;

  procedure Advance;
  begin
    for var Index := 0 to 31 do
      Words[Index] := Words[Index] xor Words[Index + Length(Words) - 32];
    for var Index := 32 to High(Words) do
      Words[Index] := Words[Index] xor Words[Index - 32];
  end;

begin
  for var Index := 0 to 16 do
    Words[Index] := GameCubeBE32(Data, SeedOffset + Index * 4);
  for var Index := 17 to High(Words) do
    Words[Index] := (Words[Index - 17] shl 23) xor (Words[Index - 16] shr 9) xor Words[Index - 1];
  for var Index := 1 to 4 do
    Advance;
  var Skip := Integer(Offset mod SectorSize);
  var Period := Length(Words) * 4;
  while Skip >= Period do
  begin
    Advance;
    Dec(Skip, Period);
  end;
  for var Index := 0 to Count - 1 do
  begin
    if Skip = Period then
    begin
      Advance;
      Skip := 0;
    end;
    Dest[Index] := Byte(Words[Skip div 4] shr Shifts[Skip mod 4]);
    Inc(Skip);
  end;
end;

function UnpackRVZ(const Data: TBytes; Expected: Integer; Offset: Int64): TBytes;
begin
  SetLength(Result, Expected);
  var Position := 0;
  var Output := 0;
  while Position < Length(Data) do
  begin
    if Length(Data) - Position < 4 then
      InvalidImage;
    var Size := GameCubeBE32(Data, Position);
    Inc(Position, 4);
    var Count := Integer(Size and $7FFFFFFF);
    if (Count = 0) or (Count > Expected - Output) then
      InvalidImage;
    if Size and $80000000 <> 0 then
    begin
      if Length(Data) - Position < 68 then
        InvalidImage;
      ReadPadding(Data, Position, Offset + Output, @Result[Output], Count);
      Inc(Position, 68);
    end
    else
    begin
      if Count > Length(Data) - Position then
        InvalidImage;
      Move(Data[Position], Result[Output], Count);
      Inc(Position, Count);
    end;
    Inc(Output, Count);
  end;
  if Output <> Expected then
    InvalidImage;
end;

function TWIARVZImage.ReadGroup(Index, Expected: Integer; DiscOffset: Int64): TBytes;
begin
  if FCachedGroup = Index then
    Exit(FCachedData);
  var Group := FGroups[Index];
  if Group.Stored = 0 then
    SetLength(Result, Expected)
  else
  begin
    var Stored := FileBytes(Group.Offset, Group.Stored);
    if Group.PackedSize <> 0 then
      Result := UnpackRVZ(Decode(Stored, Group.PackedSize, Group.Compression), Expected, DiscOffset)
    else
      Result := Decode(Stored, Expected, Group.Compression);
  end;
  FCachedData := Result;
  FCachedGroup := Index;
end;

function TWIARVZImage.Read(var Buffer; Count: Longint): Longint;
begin
  var Available := Integer(Min(Int64(Count), FSize - FPosition));
  Result := 0;
  var Dest := PByte(@Buffer);
  while Result < Available do
  begin
    var Part: Integer;
    if FPosition < Length(FHeader) then
    begin
      Part := Min(Available - Result, Length(FHeader) - Integer(FPosition));
      Move(FHeader[FPosition], Dest^, Part);
    end
    else
    begin
      var Low := 0;
      var High := System.High(FExtents);
      while Low < High do
      begin
        var Middle := (Low + High) div 2;
        if FPosition < FExtents[Middle].Finish then
          High := Middle
        else
          Low := Middle + 1;
      end;
      var Extent := FExtents[Low];
      var Relative := FPosition - Extent.Start;
      var Group := Integer(Relative div FChunkSize);
      var Offset := Integer(Relative mod FChunkSize);
      var GroupStart := FPosition - Offset;
      var Decoded := ReadGroup(Extent.FirstGroup + Group,
        Integer(Min(Int64(FChunkSize), Extent.Finish - GroupStart)), GroupStart);
      Part := Min(Available - Result, Length(Decoded) - Offset);
      Move(Decoded[Offset], Dest^, Part);
    end;
    Inc(Dest, Part);
    Inc(FPosition, Part);
    Inc(Result, Part);
  end;
end;

function OpenGameCubeBlockImage(Source: TStream; Magic: Cardinal): TStream;
begin
  case Magic of
    CISO:
      Result := TCISOImage.Create(Source);
    WIA, RVZ:
      Result := TWIARVZImage.Create(Source, Magic = RVZ);
  else
    Result := nil;
  end;
end;

end.

