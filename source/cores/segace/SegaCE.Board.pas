unit SegaCE.Board;

interface

uses
  System.SysUtils, System.UITypes, Core.Snapshots, Core.Emulation.Types,
  HW.SegaArcade.Console, HW.SegaArcade.Cartridge, HW.SegaArcade.RomSets,
  Core.Archive.Container, HW.Sound.SN76489;

type
  TSegaCEBoard = class abstract(TSegaArcadeMachine)
  protected
    FProgram, FRAM: TBytes;
    FPixels: TArray<TAlphaColor>;
    FSamples: TArray<SmallInt>;
    FPSG: TSN76489;
    FLine, FCycles, FSamplePhase, FCount: Integer;
    function Service(StartBit: Integer): Byte;
    procedure ClockAudio(Ticks: Integer; out Left, Right: Integer); virtual; abstract;
    procedure AudioLine;
    procedure FinishFrame;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure Reset; override;
    function ScreenPixels: TArray<TAlphaColor>; override;
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal; override;
    function AudioSamples: TArray<SmallInt>; override;
    function FrameRate: Double; override;
    function Battery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure SerializeState(State: TStateArchive); override;
  end;

function FindSegaCE(const Name: string; out RomSet: TSegaArcadeRomSet): Boolean;

function IdentifySegaCE(const Archive: IArchiveContainer; const Hint: string; out RomSet: TSegaArcadeRomSet): Boolean;

function ProtectionValue(Index, Input: Integer; const ProgramROM: TBytes): Byte;

implementation

uses
  System.Math, System.Classes;

{$I SegaCE.Data.inc}

function ProtectionValue(Index, Input: Integer; const ProgramROM: TBytes): Byte;
begin
  // Print Club Vol. 3's self-test at $440 indexes the expected responses
  // in the second ROM pair. Vols. 4 and 5 independently confirm the layout.
  if Index = 19 then
    Exit(ProgramROM[$100014 + (Input and 255)] and 15);
  Result := Pos(Protection[Index][1 + (Input and 255)], '0123456789ABCDEF') - 1;
end;

function FindSegaCE(const Name: string; out RomSet: TSegaArcadeRomSet): Boolean;
begin
  Result := TSegaArcadeRomSet.FindIn(Catalog, Name, RomSet);
end;

function IdentifySegaCE(const Archive: IArchiveContainer; const Hint: string; out RomSet: TSegaArcadeRomSet): Boolean;
begin
  Result := TSegaArcadeRomSet.IdentifyIn(Catalog, Archive, Hint, RomSet);
end;

constructor TSegaCEBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  FProgram := Cart['maincpu'];
  SetLength(FSamples, 1500);
  SetLength(FPixels, ScreenWidth * ScreenHeight);
  FPSG := TSN76489.Create(SN76489Sega);
end;

destructor TSegaCEBoard.Destroy;
begin
  FPSG.Free;
  inherited;
end;

procedure TSegaCEBoard.Reset;
begin
  FFrameNumber := 0;
  FCycles := 0;
  FSamplePhase := 0;
  FillChar(FCoins, SizeOf(FCoins), 0);
  FillChar(FPixels[0], Length(FPixels) * 4, 0);
  FPSG.Reset(True);
end;

function TSegaCEBoard.Service(StartBit: Integer): Byte;
begin
  Result := $FF xor (Ord((FCoins[0] > 0) or (TEmulatorButton.Select in FInput.Buttons)) or (Ord((FCoins[1] > 0) or (TEmulatorButton.Select in FInput.Buttons2)) shl 1) or
    (Ord(TEmulatorButton.Mode in FInput.Buttons) shl 2) or
    (Ord(TEmulatorButton.Start in FInput.Buttons) shl StartBit) or
    (Ord(TEmulatorButton.Start in FInput.Buttons2) shl (StartBit + 1)));
end;

procedure TSegaCEBoard.AudioLine;
const
  PSGClock = 3579545;
begin
  // Both boards supply 228 PSG clocks per line. Keep fractional sample
  // positions across scanlines and frames, including snapshot restores.
  var Ticks := 228;
  while Ticks > 0 do
  begin
    var Step := Min(Ticks, (PSGClock - FSamplePhase + 44099) div 44100);
    Dec(Ticks, Step);
    Inc(FSamplePhase, Step * 44100);
    FPSG.Advance(Step);
    var Left, Right: Integer;
    ClockAudio(Step, Left, Right);
    if FSamplePhase >= PSGClock then
    begin
      Dec(FSamplePhase, PSGClock);
      FSamples[FCount] := EnsureRange(Left, -32768, 32767);
      FSamples[FCount + 1] := EnsureRange(Right, -32768, 32767);
      Inc(FCount, 2);
    end;
  end;
end;

procedure TSegaCEBoard.FinishFrame;
begin
  Inc(FFrameNumber);
  for var I := 0 to 1 do
    if FCoins[I] > 0 then
      Dec(FCoins[I]);
end;

function TSegaCEBoard.ScreenPixels: TArray<TAlphaColor>;
begin
  Result := FPixels;
end;

function TSegaCEBoard.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  // The FBNeo memory map stores 68000 words in host order.
  Result := ReadAchievementMemoryBlock(Address, Buffer, Count, @FRAM[0],
    Length(FRAM), Ord(FCart.RomSet.Board <> 0));
end;

function TSegaCEBoard.AudioSamples: TArray<SmallInt>;
begin
  Result := Copy(FSamples, 0, FCount);
end;

function TSegaCEBoard.FrameRate: Double;
begin
  Result := 53693175 / (3420 * 262);
end;

function TSegaCEBoard.Battery: TBytes;
begin
  Result := nil;
  if FCart.RomSet.Board <> 0 then
    Result := Copy(FRAM);
end;

procedure TSegaCEBoard.LoadBattery(const Data: TBytes);
begin
  if (FCart.RomSet.Board <> 0) and (Length(Data) = Length(FRAM)) then
    FRAM := Copy(Data);
end;

procedure TSegaCEBoard.SerializeState(State: TStateArchive);
begin
  State.Field(FFrameNumber, SizeOf(FFrameNumber));
  State.Field(FCycles, SizeOf(FCycles));
  State.Field(FSamplePhase, SizeOf(FSamplePhase));
  State.Field(FCoins, SizeOf(FCoins));
  State.Field(DIP, SizeOf(DIP));
  State.Field(FRAM[0], Length(FRAM));
  State.Field(FPixels[0], Length(FPixels) * 4);
  FPSG.SerializeState(State);
  if (FSamplePhase < 0) or (FSamplePhase >= 3579545) or
    (FCycles < 0) or (FCycles > 65536) then
    raise EReadError.Create('Sega arcade timing');
end;

end.

