unit HW.MD.ProgramLatch;

interface

uses
  System.SysUtils, Core.Snapshots;

type
  // 68000 daughterboard. During reset D15..8 are wired for the loader.
  // A sequence of word writes from work RAM enables the run-time map.
  TMDProgramLatch = record
  private
    FSequence: TArray<Word>;
    FHigh: array[Byte] of Byte;
    FIndex: Byte;
  public
    procedure Configure(const Lines: array of Integer; const Sequence: array of Word);
    procedure Reset;
    procedure Clock(Value: Word);
    function Locked: Boolean; inline;
    function Fetch(const ROM: TBytes; Address: Cardinal): Word; inline;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

uses
  System.Classes;

procedure TMDProgramLatch.Configure(const Lines: array of Integer; const Sequence: array of Word);
begin
  SetLength(FSequence, Length(Sequence));
  for var I := 0 to High(Sequence) do
    FSequence[I] := Sequence[I];
  for var V := 0 to 255 do
  begin
    var D := 0;
    for var Bit in Lines do
      D := (D shl 1) or ((V shr Bit) and 1);
    FHigh[V] := D;
  end;
  Reset;
end;

procedure TMDProgramLatch.Reset;
begin
  FIndex := 0;
end;

function TMDProgramLatch.Locked: Boolean;
begin
  Result := FIndex < Length(FSequence);
end;

procedure TMDProgramLatch.Clock(Value: Word);
begin
  if not Locked then
    Exit;
  if Value = FSequence[FIndex] then
    Inc(FIndex)
  else
    FIndex := Ord(Value = FSequence[0]);
end;

function TMDProgramLatch.Fetch(const ROM: TBytes; Address: Cardinal): Word;
begin
  Result := (Word(FHigh[ROM[Address]]) shl 8) or ROM[Address + 1];
end;

procedure TMDProgramLatch.SerializeState(State: TStateArchive);
begin
  if Length(FSequence) = 0 then
    Exit;
  State.Field(FIndex, SizeOf(FIndex));
  if FIndex > Length(FSequence) then
    raise EReadError.Create('MD program latch');
end;

end.

