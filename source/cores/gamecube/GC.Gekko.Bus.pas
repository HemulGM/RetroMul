unit GC.Gekko.Bus;

interface

type
  TGekkoBusCacheLine = array[0..7] of Cardinal;

  TGekkoBus = class abstract
  public
    function PhysicalRAMSize: Cardinal; virtual;
    function Read8(Address: Cardinal): Byte; virtual; abstract;
    function Read16(Address: Cardinal): Word; virtual;
    function Read32(Address: Cardinal): Cardinal; virtual;
    procedure Write8(Address: Cardinal; Value: Byte); virtual; abstract;
    procedure Write16(Address: Cardinal; Value: Word); virtual;
    procedure Write32(Address, Value: Cardinal); virtual;
    procedure ReadCacheLine(Address: Cardinal; out Data: TGekkoBusCacheLine); virtual;
    procedure WriteCacheLine(Address: Cardinal; const Data: TGekkoBusCacheLine); virtual;
    procedure ResetWriteGatherPipe; virtual;
    function NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal): Boolean; virtual;
    procedure CommitNativeGatherPipe; virtual;
    // This read has no side effects and its value is fixed for the duration of a CPU-only batch.
    function IsStableRAMWord(Address: Cardinal): Boolean; virtual;
    // Direct MEM1 backing remains mapped for the CPU batch.
    function GetNativeRAM(out Size: Cardinal): PByte; virtual;
    function GetExecutionRAM(out Size: Cardinal; out Direct: Boolean): PByte; virtual;
    procedure TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean); virtual; abstract;
  end;

function SwapGekkoWord(Value: Cardinal): Cardinal; inline;

implementation

function SwapGekkoWord(Value: Cardinal): Cardinal;
begin
  Result := (Value shl 24) or ((Value and $FF00) shl 8) or ((Value shr 8) and $FF00) or (Value shr 24);
end;

function TGekkoBus.PhysicalRAMSize: Cardinal;
begin
  Result := $01800000;
end;

function TGekkoBus.Read16(Address: Cardinal): Word;
begin
  Result := Word(Read8(Address)) shl 8;
  Result := Result or Read8(Address + 1);
end;

function TGekkoBus.Read32(Address: Cardinal): Cardinal;
begin
  Result := Cardinal(Read16(Address)) shl 16;
  Result := Result or Read16(Address + 2);
end;

procedure TGekkoBus.Write16(Address: Cardinal; Value: Word);
begin
  Write8(Address, Byte(Value shr 8));
  Write8(Address + 1, Byte(Value));
end;

procedure TGekkoBus.Write32(Address, Value: Cardinal);
begin
  Write16(Address, Word(Value shr 16));
  Write16(Address + 2, Word(Value));
end;

procedure TGekkoBus.ReadCacheLine(Address: Cardinal; out Data: TGekkoBusCacheLine);
begin
  // Keep the bus byte order so a RAM-backed implementation can copy the line.
  for var Index := 0 to High(Data) do
    Data[Index] := SwapGekkoWord(Read32(Address + Cardinal(Index * SizeOf(Cardinal))));
end;

procedure TGekkoBus.WriteCacheLine(Address: Cardinal; const Data: TGekkoBusCacheLine);
begin
  for var Index := 0 to High(Data) do
    Write32(Address + Cardinal(Index * SizeOf(Cardinal)), SwapGekkoWord(Data[Index]));
end;

procedure TGekkoBus.ResetWriteGatherPipe;
begin
end;

function TGekkoBus.NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal): Boolean;
begin
  Buffer := nil;
  Count := nil;
  Capacity := 0;
  Result := False;
end;

procedure TGekkoBus.CommitNativeGatherPipe;
begin
end;

function TGekkoBus.IsStableRAMWord(Address: Cardinal): Boolean;
begin
  Result := False;
end;

function TGekkoBus.GetNativeRAM(out Size: Cardinal): PByte;
begin
  Size := 0;
  Result := nil;
end;

function TGekkoBus.GetExecutionRAM(out Size: Cardinal; out Direct: Boolean): PByte;
begin
  Result := GetNativeRAM(Size);
  Direct := Result <> nil;
end;

end.
