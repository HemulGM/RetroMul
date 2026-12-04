unit SNES.Console;

interface

{$IF Defined(ANDROID) or Defined(IOS)}
  {$DEFINE SNES_PARALLEL_WORKERS}
{$ENDIF}

uses
  System.SysUtils, System.Classes, System.UITypes, Core.Snapshots,
  Core.InputConfig, SNES.Cartridge, HW.W65C816, SNES.PPU, SNES.SPC
  {$IFDEF SNES_PARALLEL_WORKERS}, System.SyncObjs{$ENDIF};

{$SCOPEDENUMS ON}

type
  TSnesButton = (Up, Down, Left, Right, A, B, Select, Start, X, Y, L, R);

  TSnesButtons = set of TSnesButton;

  TSnesPads = array[0..7] of TSnesButtons;

  TSnesCoreMode = (CycleAccurate, Fast);

  TSnesSystemState = packed record
    RAM: array[0..$1FFFF] of Byte;
    IO: array[0..$1F] of Byte;
    DMA: array[0..7, 0..15] of Byte;
    HDMAAddress, HDMAIndirect: array[0..7] of Word;
    HDMALines: array[0..7] of Byte;
    HDMAActive, HDMATransfer: array[0..7] of Boolean;
    Clock: Int64;
    Line, HClock, RefreshPosition, CPUSpeed: Integer;
    FrameNumber: UInt64;
    WRAMAddress: Cardinal;
    OpenBus, NMITIMEN, PendingDMA, HDMAEnable: Byte;
    NMIFlag, IRQFlag, JoyStrobe, HBlank, HDMAPending: Boolean;
    Joy, JoyShift: array[0..7] of Word;
    JoyIndex: array[0..7] of Integer;
    MultiplyResult, DivideResult, Remainder: Word;
    AluShift: Cardinal;
    AluCycle: UInt64;
    MultCounter, DivCounter: Byte;
    AutoJoyNext: Int64;
    AutoJoyStep: Integer;
    AutoJoyActive, AutoJoyDisabled, AutoJoyStrobe: Boolean;
    AutoJoyBit: array[0..1] of Byte;
    NMICounter: Byte;
    IRQHCounter, IRQVCounter: Word;
    IRQLevel, IRQSignal, HDMAInitPending, DMAStartDelay: Boolean;
    IRQDelay: Byte;
    HDMAInitPosition: Integer;
  end;

  {$IFDEF SNES_PARALLEL_WORKERS}
  TSnesAudioWorker = class(TThread)
  private
    FSPC: TSnesSPC;
    FInitialize: TProc;
    FReady, FDone: TEvent;
    FTarget: Int64;
    FRunning, FFailed: Boolean;
    function WaitForWork(Timeout: Cardinal): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(SPC: TSnesSPC; const Initialize: TProc = nil);
    destructor Destroy; override;
    procedure CatchUp(Target: Int64);
    procedure Schedule(Target: Int64);
    procedure Finish;
  end;
  {$ENDIF}

  TSnesConsole = class
  private
    FCartridge: TSnesCartridge;
    FCPU: TW65C816;
    FPPU: TSnesPPU;
    FSPC: TSnesSPC;
    FClockedCartridge, FHasSA1, FCacheCoprocessorClock: Boolean;
    FMasterRate: Integer;
    {$IFDEF SNES_PARALLEL_WORKERS}
    FAudioWorker: TSnesAudioWorker;
    FAudioWorkerChecked, FAudioParallel: Boolean;
    {$ENDIF}
    FFastMode: Boolean;
    FQuietUntil, FCoprocessorClock: Int64;
    FState: TSnesSystemState;
    FInDMA: Boolean;
    FDisconnectedPads: array[0..7] of Boolean;
    FMultitap: array[0..1] of Boolean;
    FDMAClocks: Integer;
    {$IFDEF SNES_PARALLEL_WORKERS}
    procedure StartParallelAudio;
    {$ENDIF}
    procedure LatchJoy;
    function ReadJoyPort(Port: Integer): Byte;
    function MasterRate: Integer; inline;
    function LineCount: Integer;
    function LineClocks: Integer;
    function BusSpeed(Address: Cardinal): Integer; inline;
    function CPURead(Address: Cardinal): Byte;
    procedure CPUWrite(Address: Cardinal; Value: Byte);
    procedure CPUClock(Clocks: Integer);
    procedure PollNMI; inline;
    procedure UpdateIRQLevel;
    procedure ProcessIRQCounters;
    procedure ProcessDMA;
    procedure ProcessHDMADuringDMA(var Mask: Byte);
    procedure DMAClock(Clocks: Integer);
    function ReadHDMA(Address: Cardinal): Byte;
    procedure UpdateHDMARegisters(Channel: Integer);
    procedure Advance(Clocks: Integer);
    procedure CacheQuietClockLimit;
    function SPCClock: Int64; inline;
    procedure SyncSPC;
    procedure RunALU(IsRead: Boolean);
    procedure WriteALU(Address: Word; Value: Byte);
    procedure ProcessAutoJoy;
    procedure BeginHDMA;
    procedure RunHDMA;
    procedure RunDMA;
    procedure Transfer(Channel, Index: Integer; AAddress: Cardinal);
    function IsWorkRAM(Address: Cardinal): Boolean;
    function InvalidDMAAddress(Address: Cardinal): Boolean;
    function GetPixels: TArray<TAlphaColor>;
    function GetSamples: TArray<SmallInt>;
    function GetSampleFrames: Integer;
    function GetWidth: Integer;
    function GetHeight: Integer;
    function GetFrameNumber: UInt64;
    function GetBatteryDirty: Boolean;
  public
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
    constructor Create(const Data: TBytes; const Extension: string = ''; const Firmware: TBytes = nil; const SufamiSlotA: TBytes = nil);
    destructor Destroy; override;
    procedure Reset;
    procedure RunFrame;
    procedure ConfigureCoreMode(Mode: TSnesCoreMode);
    function ReadByte(Address: Cardinal): Byte;
    procedure WriteByte(Address: Cardinal; Value: Byte);
    procedure ConfigureInputPorts(const Ports: TCoreInputPorts);
    procedure SetInput(const Buttons: TSnesButtons; const Buttons2: TSnesButtons = []);
    procedure SetInputs(const Pads: TSnesPads);
    procedure LoadBattery(const Data: TBytes);
    procedure MarkBatteryDirty;
    function BatteryData: TBytes;
    function FramesPerSecond: Double;
    procedure SerializeState(State: TStateArchive);
    property Pixels: TArray<TAlphaColor> read GetPixels;
    property Samples: TArray<SmallInt> read GetSamples;
    property SampleFrames: Integer read GetSampleFrames;
    property Width: Integer read GetWidth;
    property Height: Integer read GetHeight;
    property FrameNumber: UInt64 read GetFrameNumber;
    property BatteryDirty: Boolean read GetBatteryDirty;
    property CPU: TW65C816 read FCPU;
    property PPU: TSnesPPU read FPPU;
    property SPC: TSnesSPC read FSPC;
    property State: TSnesSystemState read FState;
  end;

const
  SNES_CORE_MODE_KEYS: array[TSnesCoreMode] of string = ('CycleAccurate', 'Fast');
{$IF Defined(ANDROID) or Defined(IOS) or Defined(ISMOBILE)}
  SNES_DEFAULT_CORE_MODE = TSnesCoreMode.Fast;
{$ELSE}
  SNES_DEFAULT_CORE_MODE = TSnesCoreMode.CycleAccurate;
{$ENDIF}

implementation

uses
  Core.Emulation.Types, SNES.SA1, SNES.CX4, SNES.GSU
  {$IFDEF ANDROID}, Core.PerformanceHints{$ENDIF};

const
  DMALength: array[0..7] of Integer = (1, 2, 2, 4, 4, 4, 2, 4);
  DMAOffset: array[0..7, 0..3] of Byte = (
    (0, 0, 0, 0),
    (0, 1, 0, 1),
    (0, 0, 0, 0),
    (0, 0, 1, 1),
    (0, 1, 2, 3),
    (0, 1, 0, 1),
    (0, 0, 0, 0),
    (0, 0, 1, 1));

{$IFDEF SNES_PARALLEL_WORKERS}
constructor TSnesAudioWorker.Create(SPC: TSnesSPC; const Initialize: TProc);
begin
  inherited Create(False);
  FSPC := SPC;
  FInitialize := Initialize;
  FReady := TEvent.Create(nil, False, False, '');
  FDone := TEvent.Create(nil, False, False, '');
end;

destructor TSnesAudioWorker.Destroy;
begin
  Terminate;
  if Assigned(FReady) then
    FReady.SetEvent;
  inherited;
  FDone.Free;
  FReady.Free;
end;

procedure TSnesAudioWorker.Execute;
begin
  if Assigned(FInitialize) then
  begin
    FInitialize;
    FInitialize := nil;
  end;
  while not Terminated do
  begin
    FReady.WaitFor(INFINITE);
    if Terminated then
      Exit;
    try
      FSPC.RunUntil(FTarget);
    except
      FFailed := True;
    end;
    FDone.SetEvent;
  end;
end;

function TSnesAudioWorker.WaitForWork(Timeout: Cardinal): Boolean;
begin
  if FRunning then
  begin
    if FDone.WaitFor(Timeout) <> wrSignaled then
      Exit(False);
    FRunning := False;
    if FFailed then
      raise EInvalidOperation.Create('SNES audio worker failed');
  end;
  Result := True;
end;

procedure TSnesAudioWorker.Finish;
begin
  WaitForWork(INFINITE);
end;

procedure TSnesAudioWorker.CatchUp(Target: Int64);
begin
  Finish;
  FSPC.RunUntil(Target);
end;

procedure TSnesAudioWorker.Schedule(Target: Int64);
begin
  if not WaitForWork(0) then
    Exit;
  FTarget := Target;
  FRunning := True;
  FReady.SetEvent;
end;

procedure TSnesConsole.StartParallelAudio;
begin
  if not FFastMode then
    Exit;
  if not FAudioWorkerChecked then
  begin
    FAudioWorkerChecked := True;
    {$IFDEF ANDROID}
    var Primary: Integer;
    var Helpers: TEmulationCpuMask;
    if TEmulationPerformanceHints.TryGetParallelCpuAffinity(Primary, Helpers) then
    begin
      // Share the helper mask with the renderer only when it contains at
      // least two CPUs, leaving the primary worker on a separate core.
      var Count := 0;
      for var Slot in Helpers do
      begin
        var Mask := Slot;
        while Mask <> 0 do
        begin
          Inc(Count);
          Mask := Mask and (Mask - 1);
        end;
      end;
      if Count >= 2 then
        FAudioWorker := TSnesAudioWorker.Create(FSPC,
          procedure
          begin
            TEmulationPerformanceHints.ApplyCurrentThreadMask(Helpers);
          end);
    end;
    {$ELSE}
    FAudioWorker := TSnesAudioWorker.Create(FSPC);
    {$ENDIF}
  end;
  FAudioParallel := Assigned(FAudioWorker);
end;
{$ENDIF}

constructor TSnesConsole.Create(const Data: TBytes; const Extension: string; const Firmware, SufamiSlotA: TBytes);
begin
  inherited Create;
  FCartridge := TSnesCartridge.Create(Data, Firmware, SufamiSlotA);
  FClockedCartridge := FCartridge.ClockedCoprocessor;
  FHasSA1 := FCartridge.HasSA1;
  FCacheCoprocessorClock := FHasSA1 or FCartridge.HasGSU;
  if FCartridge.Header.PAL then
    FMasterRate := 21281370
  else
    FMasterRate := 21477272;
  FPPU := TSnesPPU.Create;
  FSPC := TSnesSPC.Create;
  FCPU := TW65C816.Create(CPURead, CPUWrite, CPUClock);
  Reset;
end;

destructor TSnesConsole.Destroy;
begin
  {$IFDEF SNES_PARALLEL_WORKERS}
  FAudioWorker.Free;
  {$ENDIF}
  FCPU.Free;
  FSPC.Free;
  FPPU.Free;
  FCartridge.Free;
  inherited;
end;

function TSnesConsole.MasterRate: Integer;
begin
  Result := FMasterRate;
end;

function TSnesConsole.LineCount: Integer;
begin
  if FCartridge.Header.PAL then
    Result := 312
  else
    Result := 262;
  if ((FPPU.State.Regs[$33] and 1) <> 0) and ((FState.FrameNumber and 1) = 0) then
    Inc(Result);
end;

function TSnesConsole.FramesPerSecond: Double;
begin
  var Lines := 262;
  if FCartridge.Header.PAL then
    Lines := 312;
  if (FPPU.State.Regs[$33] and 1) <> 0 then
    Result := MasterRate / (1364.0 * (Lines + 0.5))
  else
    Result := MasterRate / (1364.0 * Lines - 2);
end;

function TSnesConsole.LineClocks: Integer;
begin
  Result := 1364;
  if (FState.Line = 240) and ((FState.FrameNumber and 1) <> 0) and ((FPPU.State.Regs[$33] and 1) = 0) then
    Result := 1360;
end;

procedure TSnesConsole.Reset;
begin
  FQuietUntil := 0;
  FCoprocessorClock := -1;
  FState := Default(TSnesSystemState);
  FState.IO[1] := $FF;
  FState.IO[2] := $FF;
  FState.IO[4] := $FF;
  FState.IO[5] := $FF;
  FState.AutoJoyDisabled := True;
  FState.RefreshPosition := 538;
  FState.CPUSpeed := 6;
  FState.HDMAInitPosition := 12;
  FCartridge.Reset;
  FPPU.Reset;
  FSPC.Reset;
  FCPU.Reset;
  FInDMA := False;
end;

function TSnesConsole.SPCClock: Int64;
begin
  var Clock := FState.Clock;
  if UInt64(Clock) <= UInt64(High(Int64) div 1024000) then
    Result := Clock * 1024000 div FMasterRate
  else
    Result := (Clock div FMasterRate) * 1024000 + (Clock mod FMasterRate) * 1024000 div FMasterRate;
end;

procedure TSnesConsole.SyncSPC;
begin
  // Audio never runs past an observed main CPU clock. A port access
  // completes any outstanding audio work before reading or writing it.
  {$IFDEF SNES_PARALLEL_WORKERS}
  if FAudioParallel then
    FAudioWorker.CatchUp(SPCClock)
  else
  {$ENDIF}
    FSPC.RunUntil(SPCClock);
end;

procedure TSnesConsole.RunALU(IsRead: Boolean);
begin
  var Cycle := FCPU.State.Cycles;
  if IsRead and (Cycle > 0) then
    Dec(Cycle);
  if Cycle < FState.AluCycle then
    Exit;

  var Count := Cycle - FState.AluCycle;
  while (Count > 0) and ((FState.MultCounter > 0) or (FState.DivCounter > 0)) do
  begin
    Dec(Count);
    if FState.MultCounter > 0 then
    begin
      Dec(FState.MultCounter);
      if (FState.DivideResult and 1) <> 0 then
        FState.Remainder := Word(FState.Remainder + FState.AluShift);
      FState.AluShift := FState.AluShift shl 1;
      FState.DivideResult := FState.DivideResult shr 1;
    end;
    if FState.DivCounter > 0 then
    begin
      Dec(FState.DivCounter);
      FState.AluShift := FState.AluShift shr 1;
      FState.DivideResult := Word(FState.DivideResult shl 1);
      if FState.Remainder >= FState.AluShift then
      begin
        FState.Remainder := Word(FState.Remainder - FState.AluShift);
        FState.DivideResult := FState.DivideResult or 1;
      end;
    end;
  end;
  FState.AluCycle := Cycle;
end;

procedure TSnesConsole.WriteALU(Address: Word; Value: Byte);
begin
  RunALU(True);
  var Busy := (FState.MultCounter > 0) or (FState.DivCounter > 0);
  RunALU(False);
  case Address of
    $4203:
      begin
        FState.Remainder := 0;
        if not Busy then
        begin
          FState.MultCounter := 8;
          FState.AluShift := Value;
          FState.DivideResult := (Word(Value) shl 8) or FState.IO[2];
        end
        else if (FState.MultCounter = 0) and (FState.DivCounter = 0) then
          FState.DivideResult := (Word(Value) shl 8) or FState.IO[2];
      end;
    $4206:
      begin
        FState.Remainder := FState.IO[4] or (Word(FState.IO[5]) shl 8);
        if not Busy then
        begin
          FState.DivCounter := 16;
          FState.AluShift := Cardinal(Value) shl 16;
        end;
      end;
  end;
end;

procedure TSnesConsole.ProcessAutoJoy;
begin
  if FState.AutoJoyDisabled then
  begin
    if FState.AutoJoyStrobe and (FState.Clock >= FState.AutoJoyNext) then
      FState.AutoJoyStrobe := False;
    Exit;
  end;
  if FState.Clock < FState.AutoJoyNext then
    Exit;

  var Step := FState.AutoJoyStep;
  Inc(FState.AutoJoyStep);
  Inc(FState.AutoJoyNext, 128);
  case Step of
    0:
      begin
        FState.AutoJoyStrobe := (FState.NMITIMEN and 1) <> 0;
        if FState.AutoJoyStrobe then
          LatchJoy;
      end;
    1:
      begin
        FState.AutoJoyActive := (FState.NMITIMEN and 1) <> 0;
        FState.AutoJoyDisabled := not FState.AutoJoyActive;
        if FState.AutoJoyActive then
          FillChar(FState.IO[$18], 8, 0);
      end;
    2:
      FState.AutoJoyStrobe := False;
  else
    if (FState.NMITIMEN and 1) = 0 then
      Step := 34
    else
      for var Pad := 0 to 1 do
        if (Step and 1) <> 0 then
        begin
          FState.AutoJoyBit[Pad] := ReadJoyPort(Pad);
        end
        else
          for var Lane := 0 to 1 do
          begin
            var Offset := $18 + Pad * 2 + Lane * 4;
            var V := Word((FState.IO[Offset] or (Word(FState.IO[Offset + 1]) shl 8)) shl 1) or
              ((FState.AutoJoyBit[Pad] shr Lane) and 1);
            FState.IO[Offset] := Byte(V);
            FState.IO[Offset + 1] := V shr 8;
          end;
  end;
  if Step >= 34 then
  begin
    FState.AutoJoyDisabled := True;
    FState.AutoJoyActive := False;
    FState.AutoJoyStrobe := False;
  end;
end;

function TSnesConsole.BusSpeed(Address: Cardinal): Integer;
begin
  Result := 8;
  if (Address and $408000) <> 0 then
  begin
    if (Address >= $800000) and ((FState.IO[$0D] and 1) <> 0) then
      Result := 6;
  end
  else if (Address and $FFFF) < $2000 then
    Result := 8
  else if (Address and $FFFF) < $4000 then
    Result := 6
  else if (Address and $FFFF) < $4200 then
    Result := 12
  else if (Address and $FFFF) < $6000 then
    Result := 6;
end;

function TSnesConsole.CPURead(Address: Cardinal): Byte;
begin
  FState.CPUSpeed := BusSpeed(Address);
  ProcessDMA;
  PollNMI;
  Advance(FState.CPUSpeed);
  Result := ReadByte(Address);
end;

procedure TSnesConsole.CPUWrite(Address: Cardinal; Value: Byte);
begin
  FState.CPUSpeed := BusSpeed(Address);
  ProcessDMA;
  PollNMI;
  Advance(FState.CPUSpeed);
  WriteByte(Address, Value);
end;

procedure TSnesConsole.CPUClock(Clocks: Integer);
begin
  FState.CPUSpeed := Clocks;
  ProcessDMA;
  PollNMI;
  Advance(Clocks);
end;

procedure TSnesConsole.PollNMI;
begin
  // Mesen's edge detector samples at CPU cycle boundaries, including idle cycles.
  // DMA master clocks do not advance this counter.
  if FState.NMICounter > 0 then
  begin
    Dec(FState.NMICounter);
    if FState.NMICounter = 0 then
      FCPU.State.NMI := True;
  end;
end;

procedure TSnesConsole.UpdateIRQLevel;
begin
  var Mode := (FState.NMITIMEN shr 4) and 3;
  if Mode = 0 then
  begin
    FState.IRQLevel := False;
    Exit;
  end;

  var H := FState.IO[7] or ((FState.IO[8] and 1) shl 8);
  var V := FState.IO[9] or ((FState.IO[10] and 1) shl 8);
  var Level := (((Mode and 1) = 0) or (H = FState.IRQHCounter)) and
    (((Mode and 2) = 0) or (V = FState.IRQVCounter));
  if Level and not FState.IRQLevel then
    if ((Mode and 1) <> 0) and (FState.HClock = 6) then
      FState.IRQDelay := 3
    else
      FState.IRQDelay := 2;
  FState.IRQLevel := Level;
end;

procedure TSnesConsole.ProcessIRQCounters;
begin
  // The S-CPU comparator circuit ticks at H=2,6,..., independently of PPU dots.
  if FState.IRQDelay > 0 then
  begin
    Dec(FState.IRQDelay);
    if FState.IRQDelay = 1 then
      FState.IRQFlag := (FState.NMITIMEN and $30) <> 0
    else if FState.IRQDelay = 0 then
      FState.IRQSignal := FState.IRQFlag;
  end;
  if FState.HClock > 10 then
    Inc(FState.IRQHCounter)
  else if FState.HClock = 10 then
    FState.IRQHCounter := 0
  else if FState.HClock = 6 then
  begin
    FState.IRQHCounter := 0;
    if FState.Line > 0 then
      Inc(FState.IRQVCounter);
    if (FState.Line = FPPU.Height + 1) and ((FState.NMITIMEN and $80) <> 0) then
      FState.NMICounter := 1;
  end
  else if FState.HClock = 2 then
  begin
    Inc(FState.IRQHCounter);
    if FState.Line = FPPU.Height + 1 then
      FState.NMIFlag := True
    else if FState.Line = 0 then
    begin
      FState.NMIFlag := False;
      FState.IRQVCounter := 0;
    end;
  end;
  UpdateIRQLevel;
  FCPU.State.IRQ := FState.IRQSignal or FCartridge.CoprocessorIRQ;
end;

procedure TSnesConsole.ProcessDMA;
begin
  if FInDMA then
    Exit;

  if FState.DMAStartDelay then
  begin
    FState.DMAStartDelay := False;
    Exit;
  end;

  if FState.HDMAPending then
    RunHDMA
  else if FState.HDMAInitPending then
    BeginHDMA
  else if FState.PendingDMA <> 0 then
    RunDMA;
end;

procedure TSnesConsole.ProcessHDMADuringDMA(var Mask: Byte);
begin
  if FState.DMAStartDelay then
  begin
    FState.DMAStartDelay := False;
    Exit;
  end;

  if not FState.HDMAPending and not FState.HDMAInitPending then
    Exit;

  var ActiveMask: Byte := 0;
  for var H := 0 to 7 do
    if ((FState.HDMAEnable and (1 shl H)) <> 0) and (FState.HDMAInitPending or FState.HDMAActive[H]) then
      ActiveMask := ActiveMask or (1 shl H);
  if FState.HDMAPending then
    RunHDMA
  else
    BeginHDMA;
  Mask := Mask and not ActiveMask;
end;

procedure TSnesConsole.DMAClock(Clocks: Integer);
begin
  Inc(FDMAClocks, Clocks);
  Advance(Clocks);
end;

function TSnesConsole.ReadHDMA(Address: Cardinal): Byte;
begin
  DMAClock(4);
  if InvalidDMAAddress(Address) then
    Result := FState.OpenBus
  else
    Result := ReadByte(Address);
  DMAClock(4);
end;

procedure TSnesConsole.UpdateHDMARegisters(Channel: Integer);
begin
  FState.DMA[Channel, 8] := Byte(FState.HDMAAddress[Channel]);
  FState.DMA[Channel, 9] := Byte(FState.HDMAAddress[Channel] shr 8);
  FState.DMA[Channel, 10] := FState.HDMALines[Channel];
  if (FState.DMA[Channel, 0] and $40) <> 0 then
  begin
    FState.DMA[Channel, 5] := Byte(FState.HDMAIndirect[Channel]);
    FState.DMA[Channel, 6] := Byte(FState.HDMAIndirect[Channel] shr 8);
  end;
end;

procedure TSnesConsole.CacheQuietClockLimit;
begin
  // Reuse this limit between bus cycles on the same line. A timer write,
  // reset, snapshot load, or the event itself invalidates the interval.
  var HClock := FState.HClock;
  var Limit := 1096;
  if (HClock < FState.RefreshPosition) and (FState.RefreshPosition < Limit) then
    Limit := FState.RefreshPosition;
  if (FState.Line = 0) and (HClock < FState.HDMAInitPosition) and (FState.HDMAInitPosition < Limit) then
    Limit := FState.HDMAInitPosition;
  var Mode := FState.NMITIMEN and $30;
  if (Mode and $10 <> 0) and
    ((Mode and $20 = 0) or (FState.IRQVCounter = (FState.IO[9] or ((FState.IO[10] and 1) shl 8)))) then
  begin
    var Match := (FState.IO[7] or ((FState.IO[8] and 1) shl 8)) - Integer(FState.IRQHCounter);
    if Match > 0 then
    begin
      var Edge := HClock + ((1 - HClock) and 3) + 1 + (Match - 1) * 4;
      if Edge < Limit then
        Limit := Edge;
    end;
  end;
  FQuietUntil := FState.Clock + (Limit - HClock);
  if (not FState.AutoJoyDisabled or FState.AutoJoyStrobe) and (FState.AutoJoyNext < FQuietUntil) then
    FQuietUntil := FState.AutoJoyNext;
end;

procedure TSnesConsole.Advance(Clocks: Integer);
begin
  // A slice without a line, joypad or IRQ edge can update the counters once.
  // CPU accesses and coprocessor synchronization remain outside this slice.
  var StartH := FState.HClock;
  var EndClock := StartH + Clocks;
  if FFastMode then
  begin
    if (Clocks > 0) and (FQuietUntil > FState.Clock) and (Clocks < FQuietUntil - FState.Clock) then
    begin
      var Edges := ((EndClock + 2) shr 2) - ((StartH + 2) shr 2);
      if Edges <= High(Word) - FState.IRQHCounter then
      begin
        Inc(FState.Clock, Clocks);
        FState.HClock := EndClock;
        if Edges > 0 then
        begin
          Inc(FState.IRQHCounter, Edges);
          FCPU.State.IRQ := FState.IRQSignal or FCartridge.CoprocessorIRQ;
        end;
        Exit;
      end;
    end;
    FQuietUntil := 0;
  end;
  if (Clocks > 0) and (StartH >= 10) and (EndClock < 1096) and
    ((StartH >= FState.RefreshPosition) or (EndClock < FState.RefreshPosition)) and
    ((FState.Line <> 0) or (StartH >= FState.HDMAInitPosition) or
    (EndClock < FState.HDMAInitPosition)) and
    (FState.IRQDelay = 0) and
    ((FState.AutoJoyDisabled and not FState.AutoJoyStrobe) or
    (FState.Clock + Clocks < FState.AutoJoyNext)) then
  begin
    var Edges := ((EndClock + 2) shr 2) - ((StartH + 2) shr 2);
    var EndCounter := Integer(FState.IRQHCounter) + Edges;
    var CanBatch := EndCounter <= High(Word);
    var IRQLevel := False;
    var Mode := FState.NMITIMEN and $30;
    if CanBatch and (Edges > 0) and (Mode <> 0) then
    begin
      var VMatch := (Mode and $20 = 0) or
        (FState.IRQVCounter = (FState.IO[9] or ((FState.IO[10] and 1) shl 8)));
      if VMatch then
        if Mode and $10 <> 0 then
        begin
          var H := FState.IO[7] or ((FState.IO[8] and 1) shl 8);
          // A hit anywhere in this slice needs the original IRQ pipeline.
          CanBatch := (H <= FState.IRQHCounter) or (H > EndCounter);
        end
        else
        begin
          IRQLevel := True;
          CanBatch := FState.IRQLevel;
        end;
    end;
    if CanBatch then
    begin
      Inc(FState.Clock, Clocks);
      FState.HClock := EndClock;
      if Edges > 0 then
      begin
        FState.IRQHCounter := EndCounter;
        FState.IRQLevel := IRQLevel;
        FCPU.State.IRQ := FState.IRQSignal or FCartridge.CoprocessorIRQ;
        if FFastMode and (FState.Clock >= 0) and (FState.Clock < High(Int64) - 1364) then
          CacheQuietClockLimit;
      end;
      Exit;
    end;
  end;
  var Remaining := Clocks;
  var LineLimit := LineClocks;
  while Remaining > 0 do
  begin
    // Stop at every observable clock edge. Between them only the two master
    // counters change; CPU bus accesses and coprocessor synchronization remain
    // outside this routine, in their original order.
    var EndH := FState.HClock + Remaining;
    var IRQEdge := FState.HClock + ((1 - FState.HClock) and 3) + 1;
    if EndH > IRQEdge then
      EndH := IRQEdge;
    if (FState.HClock < FState.RefreshPosition) and (EndH > FState.RefreshPosition) then
      EndH := FState.RefreshPosition;
    if (FState.HClock < 1096) and (EndH > 1096) then
      EndH := 1096;
    if (FState.HClock < 1104) and (EndH > 1104) then
      EndH := 1104;
    if (FState.Line = 0) and (FState.HClock < FState.HDMAInitPosition) and
      (EndH > FState.HDMAInitPosition) then
      EndH := FState.HDMAInitPosition;
    if EndH > LineLimit then
      EndH := LineLimit;
    var N := EndH - FState.HClock;
    // SETINI can shorten line 240 after its new endpoint has already passed.
    // The scalar scheduler handled that boundary on the next master clock.
    if N < 1 then
      N := 1;
    if not FState.AutoJoyDisabled or FState.AutoJoyStrobe then
    begin
      var UntilJoy := FState.AutoJoyNext - FState.Clock;
      if UntilJoy < 1 then
        UntilJoy := 1;
      if UntilJoy < N then
        N := Integer(UntilJoy);
    end;
    Dec(Remaining, N);
    Inc(FState.Clock, N);
    Inc(FState.HClock, N);
    if FState.HClock = FState.RefreshPosition then
      Inc(Remaining, 40);
    if FState.HClock = 1096 then
    begin
      FState.HBlank := True;
      FPPU.RenderUntil(FState.HClock, FState.Line, (FState.FrameNumber and 1) <> 0);
      {$IFDEF SNES_PARALLEL_WORKERS}
      if FAudioParallel and (FState.Line and 15 = 15) then
        FAudioWorker.Schedule(SPCClock);
      {$ENDIF}
    end;

    // HDMA also runs on the pre-render line0, preparing registers for visible line1.
    if (FState.HClock = 1104) and (FState.Line <= FPPU.Height) then
    begin
      for var C := 0 to 7 do
        if FState.HDMAActive[C] and ((FState.HDMAEnable and (1 shl C)) <> 0) then
        begin
          FState.HDMAPending := True;
          FState.DMAStartDelay := True;
          Break;
        end;
    end;

    if (FState.Line = 0) and (FState.HClock = FState.HDMAInitPosition) then
    begin
      FState.HDMAInitPending := True;
      FState.DMAStartDelay := True;
    end;
    if FState.HClock >= LineLimit then
    begin
      FPPU.EndScanline(FState.Line, (FState.FrameNumber and 1) <> 0);
      FState.HClock := 0;
      FState.HBlank := False;
      Inc(FState.Line);
      FState.RefreshPosition := 538 - (FState.Clock and 7);
      if FState.Line = FPPU.Height + 1 then
      begin
        // Forced blank permits OAM DMA across the start of vblank without a reset.
        if (FPPU.State.Regs[0] and $80) = 0 then
          FPPU.State.OAMAddress := FPPU.State.OAMReload;
        var Start := FState.Clock + 130;
        FState.AutoJoyNext := ((Start + 255) and not Int64(255)) - 128;
        FState.AutoJoyStep := 0;
        FState.AutoJoyDisabled := False;
      end;
      if FState.Line >= LineCount then
      begin
        FState.Line := 0;
        Inc(FState.FrameNumber);
        FPPU.State.Status := 0;
        FPPU.BeginFrame;
        FState.HDMAInitPosition := 12 + (FState.Clock and 7);
      end;
      LineLimit := LineClocks;
    end;
    ProcessAutoJoy;
    if (FState.HClock and 3) = 2 then
      ProcessIRQCounters;
  end;
end;

function TSnesConsole.ReadByte(Address: Cardinal): Byte;
begin
  if FHasSA1 then
    FCartridge.HostAccess(Address, BusSpeed(Address) = 6);
  if FClockedCartridge then
  begin
    FCoprocessorClock := FState.Clock;
    FCartridge.SyncDSP(FCoprocessorClock, FMasterRate);
  end;
  Address := Address and $FFFFFF;
  var Bank := Address shr 16;
  var A := Address and $FFFF;

  if FCartridge.ActionReplay and (Address >= $100000) and (Address <= $10003F) then
  begin
    FState.OpenBus := FCartridge.Read(Address, FState.OpenBus);
    Exit(FState.OpenBus);
  end;

  if Bank in [$7E, $7F] then
    Result := FState.RAM[Address and $1FFFF]
  else if (Bank and $7F) < $40 then
  begin
    if A < $2000 then
      Result := FState.RAM[A]
    else
      case A of
        $2100..$213F:
          Result := FPPU.Read(Word(A), FState.OpenBus, FState.HClock, FState.Line, FCartridge.Header.PAL,
            (FState.FrameNumber and 1) <> 0, (FState.IO[1] and $80) <> 0);
        $2140..$217F:
          begin
            SyncSPC;
            Result := FSPC.State.PortsOut[A and 3];
          end;
        $2180:
          begin
            Result := FState.RAM[FState.WRAMAddress and $1FFFF];
            FState.WRAMAddress := (FState.WRAMAddress + 1) and $1FFFF;
          end;
        $4016, $4017:
          begin
            Result := ReadJoyPort(A and 1) or (FState.OpenBus and $FC);
          end;
        $4210:
          begin
            Result := 2 or (Ord(FState.NMIFlag) shl 7) or (FState.OpenBus and $70);
            if (FState.Line <> FPPU.Height + 1) or (FState.HClock >= 6) then
              FState.NMIFlag := False;
          end;
        $4211:
          begin
            Result := (Ord(FState.IRQFlag) shl 7) or (FState.OpenBus and $7F);
            if FState.IRQDelay = 0 then
            begin
              FState.IRQFlag := False;
              FState.IRQSignal := False;
              FCPU.State.IRQ := FCartridge.CoprocessorIRQ;
            end;
          end;
        $4212:
          begin
            Result := Ord(FState.Line > FPPU.Height) shl 7 or (Ord(FState.HBlank) shl 6) or (FState.OpenBus and $3E);
            if FState.AutoJoyActive then
              Result := Result or 1;
          end;
        $4213:
          Result := FState.IO[1];
        $4214..$4217:
          begin
            RunALU(True);
            if A < $4216 then
              Result := Byte(FState.DivideResult shr ((A and 1) * 8))
            else
              Result := Byte(FState.Remainder shr ((A and 1) * 8));
          end;
        $4218..$421F:
          Result := FState.IO[A - $4200];
        $4300..$437F:
          Result := FState.DMA[(A shr 4) and 7, A and 15];
      else
        Result := FCartridge.Read(Address, FState.OpenBus);
      end;
  end
  else
    Result := FCartridge.Read(Address, FState.OpenBus);
  FState.OpenBus := Result;
end;

procedure TSnesConsole.WriteByte(Address: Cardinal; Value: Byte);
begin
  if FHasSA1 then
    FCartridge.HostAccess(Address, BusSpeed(Address) = 6);
  if FClockedCartridge then
  begin
    FCoprocessorClock := FState.Clock;
    FCartridge.SyncDSP(FCoprocessorClock, FMasterRate);
  end;
  Address := Address and $FFFFFF;
  FState.OpenBus := Value;

  if FCartridge.ActionReplay and (Address >= $100000) and (Address <= $10003F) then
  begin
    FCartridge.Write(Address, Value);
    Exit;
  end;

  var Bank := Address shr 16;
  var A := Address and $FFFF;
  if Bank in [$7E, $7F] then
    FState.RAM[Address and $1FFFF] := Value
  else if (Bank and $7F) < $40 then
  begin
    if A < $2000 then
      FState.RAM[A] := Value
    else
      case A of
        $2100..$2133:
          begin
            FPPU.RenderUntil(FState.HClock, FState.Line, (FState.FrameNumber and 1) <> 0);

            // An INIDISP write on the first vblank line resets OAM if blank was active.
            if (A = $2100) and (FState.Line = FPPU.Height + 1) and ((FPPU.State.Regs[0] and $80) <> 0) then
              FPPU.State.OAMAddress := FPPU.State.OAMReload;
            FPPU.Write(Word(A), Value, FState.Line, FState.HClock);
          end;
        $2140..$217F:
          begin
            SyncSPC;
            FSPC.State.PortsIn[A and 3] := Value;
          end;
        $2180:
          begin
            FState.RAM[FState.WRAMAddress and $1FFFF] := Value;
            FState.WRAMAddress := (FState.WRAMAddress + 1) and $1FFFF;
          end;
        $2181:
          FState.WRAMAddress := (FState.WRAMAddress and $1FF00) or Value;
        $2182:
          FState.WRAMAddress := (FState.WRAMAddress and $100FF) or (Cardinal(Value) shl 8);
        $2183:
          FState.WRAMAddress := (FState.WRAMAddress and $FFFF) or (Cardinal(Value and 1) shl 16);
        $4016:
          begin
            var Strobe := (Value and 1) <> 0;
            if FState.JoyStrobe or Strobe then
              LatchJoy;
            FState.JoyStrobe := Strobe;
          end;
        $4200..$420D:
          begin
            var OldIO := FState.IO[1];
            FState.IO[A - $4200] := Value;
            case A of
              $4200:
                begin
                  FQuietUntil := 0;
                  if ((FState.NMITIMEN and $80) = 0) and ((Value and $80) <> 0) and FState.NMIFlag then
                    FState.NMICounter := 2;
                  FState.NMITIMEN := Value;
                  if (Value and $30) = 0 then
                  begin
                    FState.IRQFlag := False;
                    FState.IRQSignal := False;
                    FCPU.State.IRQ := FCartridge.CoprocessorIRQ;
                  end;
                end;
              $4201:
                if ((OldIO and $80) <> 0) and ((Value and $80) = 0) then
                  FPPU.LatchCounters(FState.HClock, FState.Line);
              $4202..$4206:
                WriteALU(Word(A), Value);
              $420B:
                if not FInDMA then
                begin
                  FState.PendingDMA := Value;
                  FState.DMAStartDelay := Value <> 0;
                end;
              $420C:
                FState.HDMAEnable := Value;
              $4207..$420A:
                begin
                  FQuietUntil := 0;
                  UpdateIRQLevel;
                end;
            end;
          end;
        $4300..$437F:
          begin
            FState.DMA[(A shr 4) and 7, A and 15] := Value;
            var C := (A shr 4) and 7;
            case A and 15 of
              5, 6:
                FState.HDMAIndirect[C] := FState.DMA[C, 5] or (Word(FState.DMA[C, 6]) shl 8);
              8, 9:
                FState.HDMAAddress[C] := FState.DMA[C, 8] or (Word(FState.DMA[C, 9]) shl 8);
              10:
                FState.HDMALines[C] := Value;
            end;
            FCartridge.Write(Address, Value);
          end;
      else
        FCartridge.Write(Address, Value);
      end;
  end
  else
    FCartridge.Write(Address, Value);
end;

procedure TSnesConsole.Transfer(Channel, Index: Integer; AAddress: Cardinal);
begin
  var Mode := FState.DMA[Channel, 0];
  var BAddress := $2100 or Byte(FState.DMA[Channel, 1] + DMAOffset[Mode and 7, Index and 3]);
  if (BAddress = $2180) and IsWorkRAM(AAddress) then
  begin
    if (Mode and $80) <> 0 then
    begin
      Advance(4);
      Advance(4);
      WriteByte(AAddress, $FF);
    end
    else
      Advance(8);
    Exit;
  end;

  Advance(4);
  var Data: Byte;
  if (Mode and $80) = 0 then
  begin
    if InvalidDMAAddress(AAddress) then
      Data := FState.OpenBus
    else
      Data := ReadByte(AAddress);
    Advance(4);
    WriteByte(BAddress, Data);
  end
  else
  begin
    Data := ReadByte(BAddress);
    Advance(4);
    if not InvalidDMAAddress(AAddress) then
      WriteByte(AAddress, Data)
    else
      FState.OpenBus := Data;
  end;
end;

function TSnesConsole.IsWorkRAM(Address: Cardinal): Boolean;
begin
  Result := ((Address shr 16) in [$7E, $7F]) or (((Address shr 16 and $7F) < $40) and ((Address and $FFFF) < $2000));
end;

function TSnesConsole.InvalidDMAAddress(Address: Cardinal): Boolean;
begin
  var A := Address and $FFFF;
  Result := ((Address shr 16 and $7F) < $40) and (((A and $FF00) = $2100) or (A = $420B) or (A = $420C) or ((A >= $4300) and (A <= $437F)));
end;

procedure TSnesConsole.RunDMA;
begin
  var Mask := FState.PendingDMA;
  FState.PendingDMA := 0;
  FInDMA := True;
  FDMAClocks := 0;
  try
    DMAClock(8 - Integer(FState.Clock and 7));
    DMAClock(8);
    ProcessHDMADuringDMA(Mask);
    for var Channel := 0 to 7 do
      if (Mask and (1 shl Channel)) <> 0 then
      begin
        DMAClock(8);
        ProcessHDMADuringDMA(Mask);
        if (Mask and (1 shl Channel)) = 0 then
          Continue;

        var Index := 0;
        var Count: Integer;
        repeat
          var Address := FState.DMA[Channel, 2] or (Word(FState.DMA[Channel, 3]) shl 8);
          var Bank := Cardinal(FState.DMA[Channel, 4]) shl 16;
          Transfer(Channel, Index, Bank or Address);
          Inc(FDMAClocks, 8);
          Inc(Index);
          if (FState.DMA[Channel, 0] and 8) = 0 then
            if (FState.DMA[Channel, 0] and $10) = 0 then
              Address := (Address + 1) and $FFFF
            else
              Address := (Address - 1) and $FFFF;
          FState.DMA[Channel, 2] := Byte(Address);
          FState.DMA[Channel, 3] := Byte(Address shr 8);
          Count := (Integer(FState.DMA[Channel, 5]) or (Integer(FState.DMA[Channel, 6]) shl 8)) - 1;
          FState.DMA[Channel, 5] := Byte(Count and $FF);
          FState.DMA[Channel, 6] := Byte((Count and $FFFF) shr 8);
          ProcessHDMADuringDMA(Mask);
        until ((Count and $FFFF) = 0) or ((Mask and (1 shl Channel)) = 0);
      end;
    DMAClock(FState.CPUSpeed - (FDMAClocks mod FState.CPUSpeed));
  finally
    FInDMA := False;
  end;
end;

procedure TSnesConsole.BeginHDMA;
begin
  FState.HDMAInitPending := False;
  for var C := 0 to 7 do
  begin
    FState.HDMAActive[C] := True;
    FState.HDMATransfer[C] := FState.HDMAEnable <> 0;
  end;
  if FState.HDMAEnable = 0 then
    Exit;

  var WasInDMA := FInDMA;
  FInDMA := True;
  if not WasInDMA then
    FDMAClocks := 0;
  try
    if not WasInDMA then
      DMAClock(8 - Integer(FState.Clock and 7));
    DMAClock(8);
    for var C := 0 to 7 do
      if (FState.HDMAEnable and (1 shl C)) <> 0 then
      begin
        FState.HDMAAddress[C] := FState.DMA[C, 2] or (Word(FState.DMA[C, 3]) shl 8);
        var Bank := Cardinal(FState.DMA[C, 4]) shl 16;
        FState.HDMALines[C] := ReadHDMA(Bank or FState.HDMAAddress[C]);
        FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
        FState.HDMAActive[C] := FState.HDMALines[C] <> 0;
        if (FState.DMA[C, 0] and $40) <> 0 then
        begin
          var Low := ReadHDMA(Bank or FState.HDMAAddress[C]);
          FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
          if FState.HDMAActive[C] then
          begin
            var High := ReadHDMA(Bank or FState.HDMAAddress[C]);
            FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
            FState.HDMAIndirect[C] := Low or (Word(High) shl 8);
          end
          else
            FState.HDMAIndirect[C] := Word(Low) shl 8;
        end;
        UpdateHDMARegisters(C);
      end;
    if not WasInDMA then
      DMAClock(FState.CPUSpeed - (FDMAClocks mod FState.CPUSpeed));
  finally
    FInDMA := WasInDMA;
  end;
end;

procedure TSnesConsole.RunHDMA;
begin
  FState.HDMAPending := False;
  var Mask: Byte := 0;
  for var C := 0 to 7 do
    if FState.HDMAActive[C] and ((FState.HDMAEnable and (1 shl C)) <> 0) then
      Mask := Mask or (1 shl C);
  if Mask = 0 then
    Exit;

  var WasInDMA := FInDMA;
  FInDMA := True;
  if not WasInDMA then
    FDMAClocks := 0;
  try
    if not WasInDMA then
      DMAClock(8 - Integer(FState.Clock and 7));
    DMAClock(8);

    // All channels transfer before any channel reads the next table entry.
    for var C := 0 to 7 do
      if ((Mask and (1 shl C)) <> 0) and FState.HDMATransfer[C] then
        for var J := 0 to DMALength[FState.DMA[C, 0] and 7] - 1 do
        begin
          if (FState.DMA[C, 0] and $40) <> 0 then
          begin
            Transfer(C, J, (Cardinal(FState.DMA[C, 7]) shl 16) or FState.HDMAIndirect[C]);
            FState.HDMAIndirect[C] := Word((Integer(FState.HDMAIndirect[C]) + 1) and $FFFF);
          end
          else
          begin
            Transfer(C, J, (Cardinal(FState.DMA[C, 4]) shl 16) or FState.HDMAAddress[C]);
            FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
          end;
          Inc(FDMAClocks, 8);
        end;

    for var C := 0 to 7 do
      if (Mask and (1 shl C)) <> 0 then
      begin
        FState.HDMALines[C] := Byte((Integer(FState.HDMALines[C]) - 1) and $FF);
        FState.HDMATransfer[C] := (FState.HDMALines[C] and $80) <> 0;
        var Bank := Cardinal(FState.DMA[C, 4]) shl 16;

        // This read occurs even when the counter is nonzero; its bus side effects matter.
        var Counter := ReadHDMA(Bank or FState.HDMAAddress[C]);
        if (FState.HDMALines[C] and $7F) = 0 then
        begin
          FState.HDMALines[C] := Counter;
          FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
          if (FState.DMA[C, 0] and $40) <> 0 then
          begin
            var Low := ReadHDMA(Bank or FState.HDMAAddress[C]);
            FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
            if (Counter = 0) and ((Integer(Mask) shr (C + 1)) = 0) then
              FState.HDMAIndirect[C] := Word(Low) shl 8
            else
            begin
              var High := ReadHDMA(Bank or FState.HDMAAddress[C]);
              FState.HDMAAddress[C] := Word((Integer(FState.HDMAAddress[C]) + 1) and $FFFF);
              FState.HDMAIndirect[C] := Low or (Word(High) shl 8);
            end;
          end;
          FState.HDMAActive[C] := Counter <> 0;
          FState.HDMATransfer[C] := True;
        end;
        UpdateHDMARegisters(C);
      end;
    if not WasInDMA then
      DMAClock(FState.CPUSpeed - (FDMAClocks mod FState.CPUSpeed));
  finally
    FInDMA := WasInDMA;
  end;
end;

procedure TSnesConsole.ConfigureCoreMode(Mode: TSnesCoreMode);
begin
  var Fast := Mode = TSnesCoreMode.Fast;
  if FFastMode = Fast then
    Exit;
  FQuietUntil := 0;
  FCoprocessorClock := -1;
  FFastMode := Fast;
  FPPU.FastRendering := Fast;
end;

procedure TSnesConsole.RunFrame;
begin
  var Frame := FState.FrameNumber;
  FSPC.BeginFrame;
  {$IFDEF SNES_PARALLEL_WORKERS}
  FPPU.StartParallelRender;
  try
    StartParallelAudio;
  {$ENDIF}
    repeat
      if FClockedCartridge and
        (not FFastMode or not FCacheCoprocessorClock or (FCoprocessorClock <> FState.Clock)) then
      begin
        // The previous bus access already synchronized chips at this timestamp.
        FCoprocessorClock := FState.Clock;
        FCartridge.SyncDSP(FCoprocessorClock, FMasterRate);
      end;
      FCPU.State.IRQ := FState.IRQSignal or FCartridge.CoprocessorIRQ;
      FCPU.Step;
    until FState.FrameNumber <> Frame;
    SyncSPC;
    if FClockedCartridge then
    begin
      FCoprocessorClock := FState.Clock;
      FCartridge.SyncDSP(FCoprocessorClock, FMasterRate, True);
    end;
  {$IFDEF SNES_PARALLEL_WORKERS}
  finally
    try
      if FAudioParallel then
      begin
        FAudioParallel := False;
        FAudioWorker.Finish;
      end;
    finally
      FPPU.FinishParallelRender;
    end;
  end;
  {$ENDIF}
end;

procedure TSnesConsole.LatchJoy;
begin
  for var Pad := 0 to 7 do
  begin
    FState.JoyShift[Pad] := FState.Joy[Pad];
    FState.JoyIndex[Pad] := 0;
  end;
end;

function TSnesConsole.ReadJoyPort(Port: Integer): Byte;
const
  // Keep players 1 and 2 on their original ports in every configuration.
  Players: array[0..1, 0..3] of Integer = ((0, 5, 6, 7), (1, 2, 3, 4));
begin
  var Strobe := FState.JoyStrobe or FState.AutoJoyStrobe;
  if Strobe then
    LatchJoy;
  if FMultitap[Port] and Strobe then
    Exit(2); // Multitap identification: D1 high, D0 low.

  Result := 0;
  var First := 0;
  var Lanes := 1;
  if FMultitap[Port] then
  begin
    Lanes := 2;
    if (FState.IO[1] and ($40 shl Port)) = 0 then
      First := 2;
  end;
  for var Lane := 0 to Lanes - 1 do
  begin
    var Pad := Players[Port, First + Lane];
    var BitValue: Byte := 0;
    if not FDisconnectedPads[Pad] then
      if FState.JoyIndex[Pad] >= 16 then
        BitValue := 1
      else
        BitValue := (FState.JoyShift[Pad] shr (15 - FState.JoyIndex[Pad])) and 1;
    Result := Result or (BitValue shl Lane);
    if not Strobe and (FState.JoyIndex[Pad] < 16) then
      Inc(FState.JoyIndex[Pad]);
  end;
end;

procedure TSnesConsole.ConfigureInputPorts(const Ports: TCoreInputPorts);
begin
  for var i := 0 to 7 do
    FDisconnectedPads[i] := Ports.Devices[i] = 'none';
  for var i := 0 to 1 do
    FMultitap[i] := Ports.Multitap[i];
end;

procedure TSnesConsole.SetInput(const Buttons, Buttons2: TSnesButtons);
begin
  var Pads := Default(TSnesPads);
  Pads[0] := Buttons;
  Pads[1] := Buttons2;
  SetInputs(Pads);
end;

procedure TSnesConsole.SetInputs(const Pads: TSnesPads);
const
  Bits: array[TSnesButton] of Word = ($0800, $0400, $0200, $0100, $0080, $8000, $2000, $1000, $0040, $4000, $0020, $0010);
begin
  for var Pad := 0 to 7 do
  begin
    FState.Joy[Pad] := 0;
    for var B := Low(TSnesButton) to High(TSnesButton) do
      if B in Pads[Pad] then
        FState.Joy[Pad] := FState.Joy[Pad] or Bits[B];
  end;
end;

function TSnesConsole.GetPixels: TArray<TAlphaColor>;
begin
  Result := FPPU.Pixels;
end;

function TSnesConsole.GetSamples: TArray<SmallInt>;
begin
  Result := FSPC.Samples;
end;

function TSnesConsole.GetSampleFrames: Integer;
begin
  Result := FSPC.SampleFrames;
end;

function TSnesConsole.GetWidth: Integer;
begin
  Result := FPPU.Width;
end;

function TSnesConsole.GetHeight: Integer;
begin
  Result := FPPU.OutputHeight;
end;

function TSnesConsole.GetFrameNumber: UInt64;
begin
  Result := FState.FrameNumber;
end;

function TSnesConsole.GetBatteryDirty: Boolean;
begin
  Result := FCartridge.BatteryDirty;
end;

procedure TSnesConsole.LoadBattery(const Data: TBytes);
begin
  FCartridge.LoadBattery(Data);
end;

procedure TSnesConsole.MarkBatteryDirty;
begin
  FCartridge.MarkBatteryDirty;
end;

function TSnesConsole.BatteryData: TBytes;
begin
  Result := FCartridge.BatteryData;
end;

procedure TSnesConsole.SerializeState(State: TStateArchive);
begin
  if State.Loading then
  begin
    FQuietUntil := 0;
    FCoprocessorClock := -1;
  end;
  State.Field(FState, SizeOf(FState));
  FCPU.SerializeState(State);
  FPPU.SerializeState(State);
  FSPC.SerializeState(State);
  FCartridge.SerializeState(State);
  if State.Loading then
  begin
    if (FState.Line < 0) or (FState.Line >= LineCount) or (FState.HClock < 0) or (FState.HClock >= 1364) then
      raise EReadError.Create('Invalid SNES snapshot timing');

    if (FState.IRQDelay > 3) or (FState.CPUSpeed <= 0) or (FState.CPUSpeed > 12) or
      (FState.HDMAInitPosition < 12) or (FState.HDMAInitPosition > 19) then
      raise EReadError.Create('Invalid SNES snapshot bus state');

    FInDMA := False;
    MarkBatteryDirty;
  end;
end;

function TSnesConsole.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  if Address < $20000 then
    Exit(ReadAchievementMemoryBlock(Address, Buffer, Count, @FState.RAM, SizeOf(FState.RAM)));
  Result := FCartridge.ReadAchievementRAM(Address - $20000, Buffer, Count);
end;

end.

