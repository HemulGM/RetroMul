unit Amiga.BootFiles;

interface

uses
  System.SysUtils, Amiga.Disk;

// Read-only AmigaDOS DD volume. Never resolve a guest path on the host.
function AmigaBootFile(Disk: TAmigaDisk; const Path: string; out Data: TBytes): Boolean;

function AmigaBootInfo(Disk: TAmigaDisk; const Path: string; out Size: Cardinal; out Directory: Boolean): Boolean;

function AmigaLoadHunks(const Data: TBytes; var Memory: TBytes; var Next: Cardinal; Limit: Cardinal = 0): Cardinal;

implementation

type
  TSector = array[0..511] of Byte;

function BE(const Bytes: array of Byte; P: Integer): Cardinal;
begin
  Result := (Cardinal(Bytes[P]) shl 24) or (Bytes[P + 1] shl 16) or
    (Bytes[P + 2] shl 8) or Bytes[P + 3];
end;

function ReadObject(Disk: TAmigaDisk; const Path: string; out Data: TBytes; out Size: Cardinal; out Directory: Boolean; Metadata: Boolean): Boolean;
var
  Block, Payload: TSector;

  function Fetch(Number: Cardinal; Kind: Cardinal): Boolean;
  begin
    if (Number < 2) or not Disk.ReadSector(Number, Block) or (BE(Block, 0) <> Kind) then
      Exit(False);
    var Sum := UInt64(0);
    for var I := 0 to 127 do
      Inc(Sum, BE(Block, I * 4));
    Result := Cardinal(Sum) = 0;
  end;

begin
  Result := False;
  Data := nil;
  Size := 0;
  Directory := False;
  if (Disk = nil) or not Disk.ReadSector(0, Payload) or (BE(Payload, 0) shr 8 <> $444F53) then
    Exit;
  var FFS := Odd(Payload[3]);
  if not Fetch(880, 2) then
    Exit;
  var Name := Path.Substring(Path.IndexOf(':') + 1);
  if Name.IsEmpty then
  begin
    Directory := True;
    Exit(Metadata);
  end;
  if Name.Length > 255 then
    Exit;
  var Budget := 256;
  for var Part in Name.Split(['/']) do
  begin
    if Part.IsEmpty or (Part.Length > 30) or not (BE(Block, 508) in [1, 2]) then
      Exit;
    var Hash := Part.Length;
    for var C in Part do
      Hash := (Hash * 13 + Ord(UpCase(C))) and $7FF;
    var Link := BE(Block, 24 + 4 * (Hash mod 72));
    repeat
      Dec(Budget);
      if (Budget < 0) or not Fetch(Link, 2) or (Block[432] > 30) then
        Exit;
      var Entry: AnsiString;
      SetString(Entry, PAnsiChar(@Block[433]), Block[432]);
      if SameText(string(Entry), Part) then
        Break;
      Link := BE(Block, 496);
    until False;
  end;
  Directory := BE(Block, 508) in [1, 2];
  if Directory then
    Exit(Metadata);
  if BE(Block, 508) <> $FFFFFFFD then
    Exit;
  Size := BE(Block, 324);
  if Size > ADFSize then
    Exit;
  if Metadata then
    Exit(True);
  SetLength(Data, Size);
  var Pos := Cardinal(0);
  while Pos < Size do
  begin
    var Blocks := BE(Block, 8);
    if (Blocks = 0) or (Blocks > 72) then
      Exit;
    for var I := 0 to Integer(Blocks) - 1 do
    begin
      if not Disk.ReadSector(BE(Block, 308 - I * 4), Payload) then
        Exit;
      var Start := 0;
      if not FFS then
      begin
        if (BE(Payload, 0) <> 8) or (BE(Payload, 12) > 488) then
          Exit;
        Start := 24;
      end;
      var N := Cardinal(512 - Start);
      if N > Size - Pos then
        N := Size - Pos;
      Move(Payload[Start], Data[Pos], N);
      Inc(Pos, N);
      if Pos = Size then
        Exit(True);
    end;
    if not Fetch(BE(Block, 504), 16) then
      Exit;
  end;
  Result := True;
end;

function AmigaBootFile(Disk: TAmigaDisk; const Path: string; out Data: TBytes): Boolean;
begin
  var Size: Cardinal;
  var Directory: Boolean;
  Result := ReadObject(Disk, Path, Data, Size, Directory, False);
end;

function AmigaBootInfo(Disk: TAmigaDisk; const Path: string; out Size: Cardinal; out Directory: Boolean): Boolean;
begin
  var Data: TBytes;
  Result := ReadObject(Disk, Path, Data, Size, Directory, True);
end;

// LoadSeg subset: contiguous CODE/DATA/BSS hunks and 32-bit relocations.
// Keep the allocation cursor unchanged if any record fails validation.
function AmigaLoadHunks(const Data: TBytes; var Memory: TBytes; var Next: Cardinal; Limit: Cardinal): Cardinal;
var
  Pos: Integer;

  function ReadLong: Cardinal;
  begin
    if Pos > Length(Data) - 4 then
      Exit($FFFFFFFF);
    Result := BE(Data, Pos);
    Inc(Pos, 4);
  end;

  procedure Put(A, Value: Cardinal);
  begin
    for var K := 0 to 3 do
      Memory[A + Cardinal(K)] := Byte(Value shr (24 - 8 * K));
  end;

begin
  Result := 0;
  Pos := 0;
  if (ReadLong <> 1011) or (ReadLong <> 0) then
    Exit;
  var Count := ReadLong;
  if (Count = 0) or (Count > 256) or (ReadLong <> 0) or (ReadLong <> Count - 1) then
    Exit;
  var Base, Size: array[0..255] of Cardinal;
  if (Limit = 0) or (Limit > Cardinal(Length(Memory))) then
    Limit := Length(Memory);
  var Top := Next;
  if (Top < $8000) or (Top >= Cardinal(Length(Memory))) then
    Exit;
  for var I := 0 to Integer(Count) - 1 do
  begin
    var Words := ReadLong and $3FFFFFFF;
    if (Words > Cardinal(Length(Memory)) div 4) or (Top + 8 + Words * 4 > Limit) then
      Exit;
    Base[I] := Top + 8;
    Size[I] := Words * 4;
    Inc(Top, Size[I] + 8);
  end;
  if Size[0] = 0 then
    Exit;
  FillChar(Memory[Next], Top - Next, 0);
  for var I := 0 to Integer(Count) - 1 do
  begin
    Put(Base[I] - 8, Size[I] + 8);
    if I + 1 < Integer(Count) then
      Put(Base[I] - 4, (Base[I + 1] - 4) shr 2);
    var Kind := ReadLong and $3FFFFFFF;
    if (Kind < 1001) or (Kind > 1003) then
      Exit;
    var Words := ReadLong;
    if Words > Size[I] div 4 then
      Exit;
    if (Kind <> 1003) and (Words > 0) then
    begin
      if Pos + Integer(Words * 4) > Length(Data) then
        Exit;
      Move(Data[Pos], Memory[Base[I]], Words * 4);
      Inc(Pos, Words * 4);
    end;
    repeat
      case ReadLong of
        1004:
          repeat
            Words := ReadLong;
            if Words = 0 then
              Break;
            var Target := ReadLong;
            if (Target >= Count) or (Words > Size[I] div 4) then
              Exit;
            for var J := 1 to Integer(Words) do
            begin
              var Offset := ReadLong;
              if Offset > Size[I] - 4 then
                Exit;
              var A := Base[I] + Offset;
              Put(A, Cardinal(UInt64(BE(Memory, A)) + Base[Target]));
            end;
          until False;
        1009, 1010:
          begin
            if BE(Data, Pos - 4) = 1010 then
              Break;
            Words := ReadLong;
            if Words > Cardinal(Length(Data) - Pos) div 4 then
              Exit;
            Inc(Pos, Words * 4);
          end;
      else
        Exit;
      end;
    until False;
  end;
  Next := Top;
  Result := Base[0];
end;

end.

