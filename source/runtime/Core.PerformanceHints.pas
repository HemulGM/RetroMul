unit Core.PerformanceHints;

interface

uses
  System.SyncObjs;

type
  {$IFDEF ANDROID}
  TEmulationCpuMask = array[0..15] of UInt64;
  {$ENDIF}
  // Create, use and destroy on the worker. Own the Windows timer resolution here.

  TEmulationPerformanceHints = class
  private
    {$IFDEF ANDROID}
    FManager, FSession: IInterface;
    FStart, FWorkTicks: Int64;
    FWorking: Boolean;
    FPreferredCpu: Integer;
    FOriginalCpuMask, FFastCpuMask: TEmulationCpuMask;
    FAffinityPrepared, FAffinityAttempted, FAffinityApplied: Boolean;
    FSlowSince: Int64;
    {$IFDEF RETROMUL_PERF_TRACE}
    FTraceStart, FTraceWork: Int64;
    FTraceFrames: Integer;
    {$ENDIF}
    {$ENDIF}
    {$IFDEF MSWINDOWS}
    FTimer: NativeUInt;
    FTimerPeriodActive: Boolean;
    FPreferFastCore, FFastCorePrepared, FFastCoreAvailable, FFastCoreApplied: Boolean;
    FPreviousIdeal, FFastIdeal: array[0..3] of Byte;
    FFastCoreSlot: Integer;
    FPrioritizeWorker, FWorkerPriorityRaised: Boolean;
    FFastCoreMask, FPreviousMask: NativeUInt;
    {$ENDIF}
    FName: string;
    FTargetNanos: Int64;
    {$IFDEF MSWINDOWS}
    procedure PrepareFastCore;
    procedure ApplyFastCore;
    procedure RestoreFastCore;
    {$ENDIF}
    {$IFDEF ANDROID}
    procedure Log(const Message: string);
    procedure Disable(const Reason: string);
    procedure PrepareCpuAffinity;
    procedure ObserveWork(WorkNanos: Int64);
    {$ENDIF}
    procedure SetTargetDurationNanos(Value: Int64);
  public
    // Pair a successful begin with end using the same period. No-op outside Windows.
    class function BeginTimerPeriod(Period: Cardinal = 1): Boolean; static;
    class procedure EndTimerPeriod(Period: Cardinal = 1); static;
    constructor Create(TargetNanos: Int64; const Name: string; PreferFastCore: Boolean = False; FastCoreSlot: Integer = 0);
    destructor Destroy; override;
    {$IFDEF ANDROID}
    class function TryGetParallelCpuAffinity(out Primary: Integer; out Helpers: TEmulationCpuMask): Boolean; static;
    class function ApplyCurrentThreadMask(const Mask: TEmulationCpuMask): Boolean; static;
    class function PinCurrentThread(Cpu: Integer): Boolean; static;
    // Set before BeginWork. Pause restores the thread's original affinity.
    property PreferredCpu: Integer read FPreferredCpu write FPreferredCpu;
    {$ENDIF}
    // True means a command/stop woke the worker before the deadline.
    function WaitUntil(Wake: TEvent; Deadline: Int64): Boolean;
    {$IFDEF MSWINDOWS}
    // Set before BeginWork for a latency-sensitive worker. Pause restores the
    // normal thread priority and the previous selection of processor cores.
    property PrioritizeWorker: Boolean read FPrioritizeWorker write FPrioritizeWorker;
    {$ENDIF}
    procedure BeginWork;
    // False accumulates a segment; True reports all segments since the last report.
    // End every segment before sleeping; this excludes limiter/paused time.
    procedure EndWork(CompletePeriod: Boolean = True);
    // Closes the session and discards unfinished work. BeginWork recreates it.
    procedure Pause;
    property TargetDurationNanos: Int64 read FTargetNanos write SetTargetDurationNanos;
  end;

implementation

uses
  System.SysUtils, System.Diagnostics,
  {$IFDEF MSWINDOWS}
  Winapi.Windows, Winapi.MMSystem,
  {$ENDIF}
  {$IFDEF ANDROID}
  System.IOUtils, System.Classes, Androidapi.Helpers, Androidapi.JNIBridge,
  Androidapi.JNI.JavaTypes, Androidapi.JNI.Os, Androidapi.Log,
  {$ENDIF}
  System.Math;

{$IFDEF ANDROID}
type
  [JavaSignature('android/os/PerformanceHintManager$Session')]
  JEmulationHintSession = interface(JObject)
    ['{3FDDC238-C7FA-423C-BDAA-650E68791F85}']
    procedure reportActualWorkDuration(actualDurationNanos: Int64); cdecl;
    procedure updateTargetWorkDuration(targetDurationNanos: Int64); cdecl;
    procedure close; cdecl;
  end;

  JEmulationHintManagerClass = interface(JObjectClass)
    ['{22FC8E24-BA27-4AE5-A350-A4DB0B4F7A53}']
  end;

  [JavaSignature('android/os/PerformanceHintManager')]
  JEmulationHintManager = interface(JObject)
    ['{DD96F349-F4DD-4710-BF21-54D1A1A17C61}']
    function createHintSession(tids: TJavaArray<Integer>; initialTargetWorkDurationNanos: Int64): JEmulationHintSession; cdecl;
  end;

  TJEmulationHintManager = class(TJavaGenericImport<JEmulationHintManagerClass, JEmulationHintManager>);

  JEmulationProcessClass = interface(JObjectClass)
    ['{932F55BF-E2E8-40E5-9DAE-0B66840CDBA9}']
    function myTid: Integer; cdecl;
  end;

  [JavaSignature('android/os/Process')]
  JEmulationProcess = interface(JObject)
    ['{C315F8A1-388B-44C2-B6A2-12ED8FD1531F}']
  end;

  TJEmulationProcess = class(TJavaGenericImport<JEmulationProcessClass, JEmulationProcess>);

function AndroidProcessId: Integer; cdecl; external 'libc.so' name 'getpid';

function AndroidGetAffinity(tid: Integer; size: NativeUInt; mask: Pointer): Integer; cdecl; external 'libc.so' name 'sched_getaffinity';

function AndroidSetAffinity(tid: Integer; size: NativeUInt; mask: Pointer): Integer; cdecl; external 'libc.so' name 'sched_setaffinity';
{$ENDIF}

class function TEmulationPerformanceHints.BeginTimerPeriod(Period: Cardinal): Boolean;
begin
  {$IFDEF MSWINDOWS}
  Result := timeBeginPeriod(Period) = TIMERR_NOERROR;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

class procedure TEmulationPerformanceHints.EndTimerPeriod(Period: Cardinal);
begin
  {$IFDEF MSWINDOWS}
  timeEndPeriod(Period);
  {$ENDIF}
end;

{$IFDEF MSWINDOWS}
// Use the pointer ABI explicitly: some Delphi Windows headers declare the
// new ideal processor by value, whereas the native API accepts a pointer.
function SetIdealProcessor(Thread: THandle; Ideal, Previous: Pointer): BOOL; stdcall; external 'kernel32.dll' name 'SetThreadIdealProcessorEx';

procedure TEmulationPerformanceHints.PrepareFastCore;
begin
  FFastCorePrepared := True;
  var Affinity: TGroupAffinity;
  if not GetThreadGroupAffinity(GetCurrentThread, Affinity) then
    Exit;
  var Bytes: DWORD := 0;
  GetLogicalProcessorInformationEx(RelationProcessorCore, nil, Bytes);
  if (Bytes < 48) or (Bytes > 1024 * 1024) then
    Exit;
  var Data: TBytes;
  SetLength(Data, Bytes);
  if not GetLogicalProcessorInformationEx(RelationProcessorCore,
    PSYSTEM_LOGICAL_PROCESSOR_INFORMATION(@Data[0]), Bytes) then
    Exit;
  var Lowest := 255;
  var Highest := 0;
  var FastMask: NativeUInt := 0;
  var Offset: Cardinal := 0;
  while Offset + 32 <= Bytes do
  begin
    var Size := PCardinal(@Data[Offset + 4])^;
    if (Size < 32) or (Size > Bytes - Offset) then
      Exit;
    var GroupCount := PWord(@Data[Offset + 30])^;
    if Size < 32 + Cardinal(GroupCount) * SizeOf(TGroupAffinity) then
      Exit;
    // PROCESSOR_RELATIONSHIP.EfficiencyClass is byte 1 after the header.
    // Higher classes denote greater performance on heterogeneous CPUs.
    var Efficiency := Integer(Data[Offset + 9]);
    for var G := 0 to Integer(GroupCount) - 1 do
    begin
      var Group := PGroupAffinity(@Data[Offset + 32 + Cardinal(G * SizeOf(TGroupAffinity))]);
      if Group.Group <> Affinity.Group then
        Continue;
      var Mask := Group.Mask and Affinity.Mask;
      if Mask = 0 then
        Continue;
      Lowest := Min(Lowest, Efficiency);
      if Efficiency > Highest then
      begin
        Highest := Efficiency;
        FastMask := 0;
      end;
      if Efficiency = Highest then
        FastMask := FastMask or Mask;
    end;
    Inc(Offset, Size);
  end;
  if (Lowest >= Highest) or (FastMask = 0) then
    Exit;
  var Ideal: TProcessorNumber;
  var Count := 0;
  for var N := 0 to SizeOf(NativeUInt) * 8 - 1 do
    if FastMask and (NativeUInt(1) shl N) <> 0 then
      Inc(Count);
  var Slot := FFastCoreSlot mod Count;
  for var N := 0 to SizeOf(NativeUInt) * 8 - 1 do
    if FastMask and (NativeUInt(1) shl N) <> 0 then
    begin
      if Slot = 0 then
      begin
        Ideal.Group := Affinity.Group;
        Ideal.Number := N;
        Ideal.Reserved := 0;
        Break;
      end;
      Dec(Slot);
    end;
  FFastCoreMask := FastMask;
  Move(Ideal, FFastIdeal, SizeOf(Ideal));
  FFastCoreAvailable := True;
end;

procedure TEmulationPerformanceHints.ApplyFastCore;
begin
  if FFastCoreApplied then
    Exit;
  if not FFastCorePrepared then
    PrepareFastCore;
  if not FFastCoreAvailable then
    Exit;
  if FPrioritizeWorker and (FPreviousMask = 0) then
    FPreviousMask := SetThreadAffinityMask(GetCurrentThread, FFastCoreMask);
  var Previous: TProcessorNumber;
  if not GetThreadIdealProcessorEx(GetCurrentThread, Previous) then
    Exit;
  if SetIdealProcessor(GetCurrentThread, @FFastIdeal, nil) then
  begin
    Move(Previous, FPreviousIdeal, SizeOf(Previous));
    FFastCoreApplied := True;
  end;
end;

procedure TEmulationPerformanceHints.RestoreFastCore;
begin
  if (FPreviousMask <> 0) and (SetThreadAffinityMask(GetCurrentThread, FPreviousMask) <> 0) then
    FPreviousMask := 0;
  if FFastCoreApplied and SetIdealProcessor(GetCurrentThread, @FPreviousIdeal, nil) then
    FFastCoreApplied := False;
end;
{$ENDIF}

constructor TEmulationPerformanceHints.Create(TargetNanos: Int64; const Name: string; PreferFastCore: Boolean; FastCoreSlot: Integer);
begin
  inherited Create;
  FName := Name;
  SetTargetDurationNanos(TargetNanos);
  {$IFDEF MSWINDOWS}
  FPreferFastCore := PreferFastCore;
  FFastCoreSlot := Max(0, FastCoreSlot);
  // High-resolution waitable timers do not rely on message processing or the
  // system clock tick. The flag is supported since Windows 10 version 1803.
  FTimer := CreateWaitableTimerEx(nil, nil,
    $00000002 { HIGH_RESOLUTION },
    $00100002 { SYNCHRONIZE or TIMER_MODIFY_STATE });
  if FTimer = 0 then
    FTimerPeriodActive := BeginTimerPeriod(1);
  {$ENDIF}
  {$IFDEF ANDROID}
  FPreferredCpu := -1;
  try
    if TJBuild_VERSION.JavaClass.SDK_INT < 31 then
      Exit;
    var Service := TAndroidHelper.Context.getSystemService(StringToJString('performance_hint'));
    if Service <> nil then
      FManager := TJEmulationHintManager.Wrap((Service as ILocalObject).GetObjectID)
    else
      Log('performance_hint service unavailable');
  except
    on E: Exception do
      Disable('initialization failed: ' + E.Message);
  end;
  {$ENDIF}
end;

destructor TEmulationPerformanceHints.Destroy;
begin
  Pause;
  {$IFDEF MSWINDOWS}
  if FTimer <> 0 then
    CloseHandle(FTimer);
  if FTimerPeriodActive then
    EndTimerPeriod(1);
  {$ENDIF}
  inherited;
end;

function TEmulationPerformanceHints.WaitUntil(Wake: TEvent; Deadline: Int64): Boolean;
begin
  Result := False;
  repeat
    var Remaining := Deadline - TStopwatch.GetTimeStamp;
    if Remaining <= 0 then
      Exit;
    {$IFDEF MSWINDOWS}
    if FTimer <> 0 then
    begin
      var Due: TLargeInteger := -Max(Int64(1), Ceil(Remaining * (10000000.0 / TStopwatch.Frequency)));
      if not SetWaitableTimer(FTimer, Due, 0, nil, nil, False) then
        RaiseLastOSError;
      var Handles: array[0..1] of THandle;
      Handles[0] := Wake.Handle;
      Handles[1] := FTimer;
      case WaitForMultipleObjects(2, @Handles[0], False, INFINITE) of
        WAIT_OBJECT_0:
          Exit(True);
        WAIT_OBJECT_0 + 1:
          Continue;
      else
        RaiseLastOSError;
      end;
    end;
    {$ENDIF}
    // Round up and recheck: frames must never start early. Commands still wake
    // the worker immediately; neither sleeping nor pacing depends on UI messages.
    var WaitMS := Cardinal(Max(Int64(1), Ceil(Remaining * (1000.0 / TStopwatch.Frequency))));
    case Wake.WaitFor(WaitMS) of
      wrSignaled:
        Exit(True);
      wrError:
        raise EOSError.Create('Frame pacing wait failed');
    end;
  until False;
end;

{$IFDEF ANDROID}
procedure TEmulationPerformanceHints.Log(const Message: string);
begin
  var Text := UTF8String(FName + ': ' + Message);
  __android_log_write(android_LogPriority.ANDROID_LOG_INFO,
    'RetroMul.Hints', MarshaledAString(Text));
  {$IFDEF RETROMUL_PERF_TRACE}
  // Persist opt-in diagnostics for offline comparisons without a logcat stream.
  try
    TFile.AppendAllText(TPath.Combine(TPath.GetDocumentsPath, 'retromul-performance.log'),
      FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + FName + ': ' + Message + sLineBreak,
      TEncoding.UTF8);
  except
    // Diagnostic output must never stop emulation.
  end;
  {$ENDIF}
end;

procedure TEmulationPerformanceHints.Disable(const Reason: string);
begin
  Log(Reason);
  Pause;
  FManager := nil; // Do not retry unsupported/failed APIs on every frame.
end;

function ReadCpuCapacity(Cpu: Integer): Integer;
begin
  Result := 0;
  var Path := Format('/sys/devices/system/cpu/cpu%d/cpu_capacity', [Cpu]);
  if not TFile.Exists(Path) then
    Exit;
  // sysfs advertises a page-sized file, but returns only one short line.
  var Reader := TStreamReader.Create(Path);
  try
    TryStrToInt(Reader.ReadLine.Trim, Result);
  finally
    Reader.Free;
  end;
end;

class function TEmulationPerformanceHints.TryGetParallelCpuAffinity(out Primary: Integer; out Helpers: TEmulationCpuMask): Boolean;
begin
  Primary := -1;
  FillChar(Helpers, SizeOf(Helpers), 0);
  var Allowed: TEmulationCpuMask;
  // A new worker can inherit a smaller mask from the thread that loaded
  // the game. Use the foreground process mask when it is available.
  if (AndroidGetAffinity(AndroidProcessId, SizeOf(Allowed), @Allowed) <> 0) and
    (AndroidGetAffinity(0, SizeOf(Allowed), @Allowed) <> 0) then
    Exit(False);
  var Capacity: array[0..SizeOf(TEmulationCpuMask) * 8 - 1] of Integer;
  FillChar(Capacity, SizeOf(Capacity), 0);
  var Best := 0;
  try
    for var Cpu := High(Capacity) downto 0 do
    begin
      if (Allowed[Cpu div 64] and (UInt64(1) shl (Cpu and 63))) = 0 then
        Continue;
      Capacity[Cpu] := ReadCpuCapacity(Cpu);
      if Capacity[Cpu] > Best then
      begin
        Best := Capacity[Cpu];
        Primary := Cpu;
      end;
    end;
  except
    on E: Exception do
      Exit(False);
  end;
  if Primary < 0 then
    Exit(False);
  // Keep the helper on the other comparably fast CPUs. Android can move it
  // away from a busy audio or presentation thread within this set.
  Result := False;
  for var Cpu := 0 to High(Capacity) do
    if (Cpu <> Primary) and (Int64(Capacity[Cpu]) * 10 >= Int64(Best) * 9) then
    begin
      Helpers[Cpu div 64] := Helpers[Cpu div 64] or (UInt64(1) shl (Cpu and 63));
      Result := True;
    end;
end;

class function TEmulationPerformanceHints.ApplyCurrentThreadMask(const Mask: TEmulationCpuMask): Boolean;
begin
  Result := AndroidSetAffinity(0, SizeOf(Mask), @Mask) = 0;
end;

class function TEmulationPerformanceHints.PinCurrentThread(Cpu: Integer): Boolean;
begin
  var Mask: TEmulationCpuMask;
  if (Cpu < 0) or (Cpu > High(Mask) * 64 + 63) then
    Exit(False);
  FillChar(Mask, SizeOf(Mask), 0);
  Mask[Cpu div 64] := UInt64(1) shl (Cpu and 63);
  Result := ApplyCurrentThreadMask(Mask);
end;

procedure TEmulationPerformanceHints.PrepareCpuAffinity;
begin
  FAffinityPrepared := True;
  FAffinityAttempted := True; // Unsupported discovery must not repeat per frame.
  FillChar(FFastCpuMask, SizeOf(FFastCpuMask), 0);
  if AndroidGetAffinity(0, SizeOf(FOriginalCpuMask), @FOriginalCpuMask) <> 0 then
    Exit;
  if (FPreferredCpu >= 0) and PinCurrentThread(FPreferredCpu) then
  begin
    FAffinityApplied := True;
    Log(Format('emulation thread selected CPU %d', [FPreferredCpu]));
    Exit;
  end;
  try
    var BestCapacity := 0;
    for var Cpu := 0 to High(FOriginalCpuMask) * 64 + 63 do
    begin
      var Bit := UInt64(1) shl (Cpu and 63);
      if (FOriginalCpuMask[Cpu div 64] and Bit) = 0 then
        Continue;
      var Capacity := ReadCpuCapacity(Cpu);
      if Capacity <= 0 then
        Continue;
      if Capacity > BestCapacity then
      begin
        BestCapacity := Capacity;
        FillChar(FFastCpuMask, SizeOf(FFastCpuMask), 0);
      end;
      if Capacity = BestCapacity then
        FFastCpuMask[Cpu div 64] := FFastCpuMask[Cpu div 64] or Bit;
    end;
    // Homogeneous/unknown CPUs keep the scheduler's original placement.
    FAffinityAttempted := (BestCapacity = 0) or
      CompareMem(@FFastCpuMask, @FOriginalCpuMask, SizeOf(FFastCpuMask));
  except
    on E: Exception do
      Log('CPU capacity unavailable: ' + E.Message);
  end;
end;

procedure TEmulationPerformanceHints.ObserveWork(WorkNanos: Int64);
begin
  if FAffinityAttempted then
    Exit;
  // First let ADPF react. Ignore short startup spikes and normal frame jitter.
  if WorkNanos <= FTargetNanos * 1.05 then
  begin
    FSlowSince := 0;
    Exit;
  end;
  var Now := TStopwatch.GetTimeStamp;
  if FSlowSince = 0 then
    FSlowSince := Now;
  if Now - FSlowSince < TStopwatch.Frequency div 2 then
    Exit;
  FAffinityAttempted := True;
  FAffinityApplied := AndroidSetAffinity(0, SizeOf(FFastCpuMask), @FFastCpuMask) = 0;
  if FAffinityApplied then
    Log('frame budget missed: selected highest-capacity allowed CPUs')
  else
    Log('CPU affinity unavailable; retaining system placement');
end;
{$ENDIF}

procedure TEmulationPerformanceHints.SetTargetDurationNanos(Value: Int64);
begin
  if Value <= 0 then
    raise EArgumentOutOfRangeException.Create('Performance hint target must be positive');
  if FTargetNanos = Value then
    Exit;
  FTargetNanos := Value;
  {$IFDEF ANDROID}
  if FSession <> nil then
  try
    (FSession as JEmulationHintSession).updateTargetWorkDuration(Value);
  except
    on E: Exception do
      Disable('target update failed: ' + E.Message);
  end;
  {$ENDIF}
end;

procedure TEmulationPerformanceHints.Pause;
begin
  {$IFDEF MSWINDOWS}
  if FWorkerPriorityRaised then
  begin
    var Priority := GetThreadPriority(GetCurrentThread);
    if (Priority <> THREAD_PRIORITY_ERROR_RETURN) and
      ((Priority <> THREAD_PRIORITY_ABOVE_NORMAL) or SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_NORMAL)) then
      FWorkerPriorityRaised := False;
  end;
  RestoreFastCore;
  {$ENDIF}
  {$IFDEF ANDROID}
  FWorking := False;
  FWorkTicks := 0;
  {$IFDEF RETROMUL_PERF_TRACE}
  FTraceStart := 0;
  FTraceWork := 0;
  FTraceFrames := 0;
  {$ENDIF}
  FSlowSince := 0;
  if FAffinityApplied then
  begin
    if AndroidSetAffinity(0, SizeOf(FOriginalCpuMask), @FOriginalCpuMask) = 0 then
      FAffinityApplied := False
    else
      Log('could not restore CPU affinity');
  end;
  // Keep the saved mask if restoring failed; do not overwrite it on resume.
  if not FAffinityApplied then
    FAffinityPrepared := False;
  if FSession <> nil then
  try
    (FSession as JEmulationHintSession).close;
    Log('session closed');
  except
    on E: Exception do
    begin
      Log('session close failed: ' + E.Message);
      FManager := nil;
    end;
  end;
  FSession := nil;
  {$ENDIF}
end;

procedure TEmulationPerformanceHints.BeginWork;
begin
  {$IFDEF MSWINDOWS}
  if FPrioritizeWorker and not FWorkerPriorityRaised and
    (GetThreadPriority(GetCurrentThread) = THREAD_PRIORITY_NORMAL) then
    FWorkerPriorityRaised := SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_ABOVE_NORMAL);
  if FPreferFastCore then
    ApplyFastCore;
  {$ENDIF}
  {$IFDEF ANDROID}
  if FWorking then
    Exit;
  if not FAffinityPrepared then
    PrepareCpuAffinity;
  if (FManager <> nil) and (FSession = nil) then
  try
    var Tids := TJavaArray<Integer>.Create(1);
    try
      // Android requires the Linux TID, not Delphi's pthread ThreadID.
      Tids[0] := TJEmulationProcess.JavaClass.myTid;
      FSession := (FManager as JEmulationHintManager).createHintSession(Tids, FTargetNanos);
      if FSession = nil then
      begin
        Disable('session unsupported');
        Exit;
      end;
      Log(Format('session created, tid=%d, target=%d ns', [Tids[0], FTargetNanos]));
    finally
      Tids.Free;
    end;
  except
    on E: Exception do
    begin
      Disable('session creation failed: ' + E.Message);
      Exit;
    end;
  end;
  FStart := TStopwatch.GetTimeStamp;
  FWorking := True;
  {$ENDIF}
end;

procedure TEmulationPerformanceHints.EndWork(CompletePeriod: Boolean);
begin
  {$IFDEF ANDROID}
  if not FWorking then
    Exit;
  Inc(FWorkTicks, TStopwatch.GetTimeStamp - FStart);
  FWorking := False;
  if not CompletePeriod then
    Exit;
  var WorkNanos := Max(Int64(1), Round(FWorkTicks * (1000000000.0 / TStopwatch.Frequency)));
  FWorkTicks := 0;
  if FSession <> nil then
  try
    (FSession as JEmulationHintSession).reportActualWorkDuration(WorkNanos);
  except
    on E: Exception do
      Disable('work report failed: ' + E.Message);
  end;
  {$IFDEF RETROMUL_PERF_TRACE}
  // Opt-in Android diagnostics: real throughput and active work, excluding waits.
  var TraceNow := TStopwatch.GetTimeStamp;
  if FTraceStart = 0 then
    FTraceStart := FStart;
  Inc(FTraceWork, WorkNanos);
  Inc(FTraceFrames);
  if TraceNow - FTraceStart >= TStopwatch.Frequency * 2 then
  begin
    Log(Format('perf frames=%d fps=%.2f work_ms=%.3f target_ms=%.3f',
        [FTraceFrames, FTraceFrames * (TStopwatch.Frequency / Double(TraceNow - FTraceStart)),
          FTraceWork / (FTraceFrames * 1000000.0), FTargetNanos / 1000000.0]));
    FTraceStart := TraceNow;
    FTraceWork := 0;
    FTraceFrames := 0;
  end;
  {$ENDIF}
  ObserveWork(WorkNanos);
  {$ENDIF}
end;

end.

