unit GC.Disc;

interface

uses
  System.Classes, System.SysUtils;

const
  GC_DISC_MAGIC = $C2339F3D;
  GC_DISC_SIZE = 1459978240;
  GC_APPLOADER_OFFSET = $2440;
  GC_APPLOADER_ADDRESS = $81200000;

type
  EGameCubeDisc = class(EReadError);

  TGameCubeDisc = class
  private
    FImage, FBlockStream: TStream;
    FHeader: TBytes;
    FDolOffset, FFstOffset, FFstSize, FFstMaxSize: Cardinal;
    procedure CheckRange(Offset, Count: Int64);
  public
    constructor Create(Image: TStream);
    destructor Destroy; override;
    class function RecognizeGCZ(const Header: TBytes): Boolean; static;
    // The returned stream borrows the compressed source.
    class function OpenGCZ(Source: TStream): TStream; static;
    class function RecognizeHeader(const Header: TBytes): Boolean; static;
    function ReadAt(Offset: Int64; Count: Integer): TBytes;
    procedure ReadInto(Offset: Int64; var Buffer; Count: Integer);
    function Contains(Offset, Count: Int64): Boolean;
    function ReadApploader(out Entry: Cardinal): TBytes;
    function GameId: string;
    function DiscNumber: Byte;
    function Revision: Byte;
    property Header: TBytes read FHeader;
    // The logical disc data, borrowed for hashing on the emulation thread.
    property DataStream: TStream read FImage;
    property DolOffset: Cardinal read FDolOffset;
    property FstOffset: Cardinal read FFstOffset;
    property FstSize: Cardinal read FFstSize;
    property FstMaxSize: Cardinal read FFstMaxSize;
  end;

function GameCubeBE32(const Data: TBytes; Offset: Integer): Cardinal;

implementation

uses
  System.Math, System.ZLib;

const
  GCZMagic = $B10BC001;
  GCZRawBlock = UInt64(1) shl 63;
  GCZOffsetMask = GCZRawBlock - 1;
  GCZInvalid = 'Invalid GameCube GCZ image.';

type
  TGCZHeader = packed record
    Magic, Subtype: Cardinal;
    StoredBytes, DiscBytes: UInt64;
    BlockBytes, Blocks: Cardinal;
  end;

  TGCZStream = class(TStream)
  private
    type
      TCacheEntry = record
        Block: Integer;
        Data: TBytes;
      end;
  private
    FSource: TStream;
    FPosition, FSize, FDataStart: Int64;
    FBlockBytes: Integer;
    FOffsets: TArray<UInt64>;
    FChecksums: TArray<Cardinal>;
    FCache: array[0..3] of TCacheEntry;
    FNextSlot: Integer;
    FCompressed: TBytes;
    function BlockData(Index: Integer): PByte;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(Source: TStream);
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

constructor TGCZStream.Create(Source: TStream);
var
  Header: TGCZHeader;
begin
  inherited Create;
  FSource := Source;
  Source.Position := 0;
  var FileSize := Source.Size;
  if FileSize < SizeOf(Header) then
    raise EGameCubeDisc.Create(GCZInvalid);
  Source.ReadBuffer(Header, SizeOf(Header));
  // GCZ stores its header and tables in little-endian order, as used by the target CPUs.
  if (Header.Magic <> GCZMagic) or (Header.DiscBytes = 0) or (Header.DiscBytes > GC_DISC_SIZE) or
    (Header.BlockBytes < 512) or (Header.BlockBytes > 16 * 1024 * 1024) or
    (Header.Blocks <> (Header.DiscBytes + Header.BlockBytes - 1) div Header.BlockBytes) then
    raise EGameCubeDisc.Create(GCZInvalid);
  FDataStart := SizeOf(Header) + Int64(Header.Blocks) * (SizeOf(UInt64) + SizeOf(Cardinal));
  if (FDataStart >= FileSize) or (Header.StoredBytes > UInt64(FileSize - FDataStart)) then
    raise EGameCubeDisc.Create(GCZInvalid);
  FSize := Int64(Header.DiscBytes);
  FBlockBytes := Integer(Header.BlockBytes);
  SetLength(FOffsets, Integer(Header.Blocks) + 1);
  SetLength(FChecksums, Integer(Header.Blocks));
  Source.ReadBuffer(FOffsets[0], Length(FChecksums) * SizeOf(UInt64));
  Source.ReadBuffer(FChecksums[0], Length(FChecksums) * SizeOf(Cardinal));
  FOffsets[High(FOffsets)] := Header.StoredBytes;
  for var Index := 0 to High(FChecksums) do
  begin
    var Start := FOffsets[Index] and GCZOffsetMask;
    var Finish := FOffsets[Index + 1] and GCZOffsetMask;
    if (Finish <= Start) or (Finish > Header.StoredBytes) then
      raise EGameCubeDisc.Create(GCZInvalid);
    var Stored := Finish - Start;
    if (Stored > Header.BlockBytes + 64) or
      ((FOffsets[Index] and GCZRawBlock <> 0) and (Stored <> Header.BlockBytes)) then
      raise EGameCubeDisc.Create(GCZInvalid);
  end;
  for var Slot := Low(FCache) to High(FCache) do
    FCache[Slot].Block := -1;
end;

function TGCZStream.GetSize: Int64;
begin
  Result := FSize;
end;

function TGCZStream.BlockData(Index: Integer): PByte;
begin
  for var Slot := Low(FCache) to High(FCache) do
    if FCache[Slot].Block = Index then
      Exit(@FCache[Slot].Data[0]);

  var Entry: ^TCacheEntry := @FCache[FNextSlot];
  Entry.Block := -1;
  var Start := FOffsets[Index] and GCZOffsetMask;
  var Stored := Cardinal((FOffsets[Index + 1] and GCZOffsetMask) - Start);
  if Length(Entry.Data) = 0 then
    SetLength(Entry.Data, FBlockBytes);
  var Uncompressed := FOffsets[Index] and GCZRawBlock <> 0;
  var Input: PByte;
  if Uncompressed then
    Input := @Entry.Data[0]
  else
  begin
    if Length(FCompressed) < Integer(Stored) then
      SetLength(FCompressed, Stored);
    Input := @FCompressed[0];
  end;
  FSource.Position := FDataStart + Int64(Start);
  FSource.ReadBuffer(Input^, Stored);
  if adler32(1, Input, Stored) <> FChecksums[Index] then
    raise EGameCubeDisc.Create(GCZInvalid);
  if not Uncompressed then
  begin
    var OutputBytes := LongWord(FBlockBytes);
    if (uncompress(@Entry.Data[0], OutputBytes, Input, Stored) <> Z_OK) or
      (OutputBytes <> LongWord(FBlockBytes)) then
      raise EGameCubeDisc.Create(GCZInvalid);
  end;
  Entry.Block := Index;
  FNextSlot := (FNextSlot + 1) mod Length(FCache);
  Result := @Entry.Data[0];
end;

function TGCZStream.Read(var Buffer; Count: Longint): Longint;
begin
  var Available := Integer(Min(Int64(Count), FSize - FPosition));
  Result := 0;
  while Result < Available do
  begin
    var Index := Integer(FPosition div FBlockBytes);
    var Offset := Integer(FPosition mod FBlockBytes);
    var Part := Min(Available - Result, FBlockBytes - Offset);
    Move((BlockData(Index) + Offset)^, (PByte(@Buffer) + Result)^, Part);
    Inc(Result, Part);
    Inc(FPosition, Part);
  end;
end;

function TGCZStream.Write(const Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('GameCube disc images are read-only.');
end;

function TGCZStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  var Base: Int64 := 0;
  case Origin of
    soCurrent:
      Base := FPosition;
    soEnd:
      Base := FSize;
  end;
  if (Offset < -Base) or (Offset > FSize - Base) then
    raise EGameCubeDisc.Create('GameCube disc read exceeds image bounds');
  FPosition := Base + Offset;
  Result := FPosition;
end;

function GameCubeBE32(const Data: TBytes; Offset: Integer): Cardinal;
begin
  Result := (Cardinal(Data[Offset]) shl 24) or (Cardinal(Data[Offset + 1]) shl 16) or
    (Cardinal(Data[Offset + 2]) shl 8) or Data[Offset + 3];
end;

class function TGameCubeDisc.RecognizeGCZ(const Header: TBytes): Boolean;
begin
  Result := (Length(Header) >= 4) and (GameCubeBE32(Header, 0) = $01C00BB1);
end;

class function TGameCubeDisc.OpenGCZ(Source: TStream): TStream;
begin
  Result := TGCZStream.Create(Source);
end;

class function TGameCubeDisc.RecognizeHeader(const Header: TBytes): Boolean;
begin
  Result := (Length(Header) >= $20) and (GameCubeBE32(Header, $1C) = GC_DISC_MAGIC) and
    (GameCubeBE32(Header, $18) <> $5D1C9EA3);
end;

constructor TGameCubeDisc.Create(Image: TStream);
begin
  inherited Create;
  if Image = nil then
    raise EArgumentNilException.Create('Image');
  FImage := Image;
  if FImage.Size >= 4 then
  begin
    var Prefix := ReadAt(0, 4);
    if RecognizeGCZ(Prefix) then
    begin
      FBlockStream := OpenGCZ(Image);
      FImage := FBlockStream;
    end;
  end;
  FHeader := ReadAt(0, $440);
  if not RecognizeHeader(FHeader) then
    raise EGameCubeDisc.Create('Invalid GameCube disc header');
  FDolOffset := GameCubeBE32(FHeader, $420);
  FFstOffset := GameCubeBE32(FHeader, $424);
  FFstSize := GameCubeBE32(FHeader, $428);
  FFstMaxSize := GameCubeBE32(FHeader, $42C);
  if (FDolOffset < GC_APPLOADER_OFFSET + $20) or
    (FFstOffset < GC_APPLOADER_OFFSET + $20) or (FFstSize < 12) or
    (FFstMaxSize < FFstSize) then
    raise EGameCubeDisc.Create('Invalid GameCube disc layout');
  CheckRange(FDolOffset, $100);
  CheckRange(FFstOffset, FFstSize);
end;

destructor TGameCubeDisc.Destroy;
begin
  FBlockStream.Free;
  inherited;
end;

procedure TGameCubeDisc.CheckRange(Offset, Count: Int64);
begin
  if not Contains(Offset, Count) then
    raise EGameCubeDisc.Create('GameCube disc read exceeds image bounds');
end;

function TGameCubeDisc.Contains(Offset, Count: Int64): Boolean;
begin
  var Size := FImage.Size;
  if Size > GC_DISC_SIZE then
    Size := GC_DISC_SIZE;
  Result := (Offset >= 0) and (Count >= 0) and (Offset <= Size) and (Count <= Size - Offset);
end;

procedure TGameCubeDisc.ReadInto(Offset: Int64; var Buffer; Count: Integer);
begin
  CheckRange(Offset, Count);
  if Count = 0 then
    Exit;
  FImage.Position := Offset;
  FImage.ReadBuffer(Buffer, Count);
end;

function TGameCubeDisc.ReadAt(Offset: Int64; Count: Integer): TBytes;
begin
  CheckRange(Offset, Count);
  SetLength(Result, Count);
  if Count <> 0 then
    ReadInto(Offset, Result[0], Count);
end;

function TGameCubeDisc.ReadApploader(out Entry: Cardinal): TBytes;
begin
  var LoaderHeader := ReadAt(GC_APPLOADER_OFFSET, $20);
  var CodeSize := GameCubeBE32(LoaderHeader, $14);
  var TrailerSize := GameCubeBE32(LoaderHeader, $18);
  Entry := GameCubeBE32(LoaderHeader, $10);
  var TotalSize := UInt64(CodeSize) + TrailerSize;
  if (CodeSize = 0) or (TotalSize > $600000) or (Entry and 3 <> 0) or
    (Entry < GC_APPLOADER_ADDRESS) or (Entry - GC_APPLOADER_ADDRESS >= CodeSize) or
    (GC_APPLOADER_OFFSET + $20 + TotalSize > FDolOffset) then
    raise EGameCubeDisc.Create('Invalid GameCube apploader');
  Result := ReadAt(GC_APPLOADER_OFFSET + $20, Integer(TotalSize));
end;

function TGameCubeDisc.GameId: string;
begin
  Result := TEncoding.ASCII.GetString(FHeader, 0, 6);
end;

function TGameCubeDisc.DiscNumber: Byte;
begin
  Result := FHeader[6];
end;

function TGameCubeDisc.Revision: Byte;
begin
  Result := FHeader[7];
end;

end.

