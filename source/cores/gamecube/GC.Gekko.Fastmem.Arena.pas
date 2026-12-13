unit GC.Gekko.Fastmem.Arena;

interface

{$IF Defined(MSWINDOWS) and Defined(CPUX64)}
uses
  System.Generics.Collections, Winapi.Windows, HW.JIT;

type
  TGekkoFastmemArena = class
  private type
    TReserve = function(Process: THandle; Base: Pointer; Size: NativeUInt; Allocation, Protect: Cardinal;
      Extended: Pointer; Count: Cardinal): Pointer; stdcall;
    TMap = function(Section, Process: THandle; Base: Pointer; Offset: UInt64; Size: NativeUInt;
      Allocation, Protect: Cardinal; Extended: Pointer; Count: Cardinal): Pointer; stdcall;
    TUnmap = function(Base: Pointer; Flags: Cardinal): LongBool; stdcall;
    TRegion = record
      Offset, Size: UInt64;
      Mapped: Boolean;
    end;
    TFaultSite = record
      Jump, Slow: NativeInt;
    end;
  private
    FReserve: TReserve;
    FMap: TMap;
    FUnmap: TUnmap;
    FSection: THandle;
    FBase: PByte;
    FRegions: TList<TRegion>;
    FHandler, FCodeBase: Pointer;
    FSites: TDictionary<NativeUInt, TFaultSite>;
    FFault: TFaultSite;
    function FindRegion(Offset: UInt64): Integer;
    function Split(Index: Integer; Offset: UInt64): Boolean;
    procedure MergePlaceholders(Index: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Release;
    function Reserve(Section: NativeUInt): Boolean;
    function Map(Effective, Physical: Cardinal; Size: UInt64; ReadOnly: Boolean): Boolean;
    function Unmap(Effective: Cardinal): Boolean;
    function CanRecover: Boolean;
    procedure ClearFaultSites(CodeBase: Pointer);
    procedure AddFaultSite(FaultAddress: Pointer; Jump, Slow: NativeInt);
    function Invoke(Code: TJitAsm; Entry: Pointer; CPU, RAM, Block: NativeUInt): NativeInt;
    property Base: PByte read FBase;
  end;
{$ELSEIF Defined(CPU64BITS) and (Defined(LINUX) or Defined(ANDROID))}
uses
  System.Generics.Collections, HW.JIT;

type
  TGekkoFastmemArena = class
  private type
    TFaultSite = record
      Address: NativeUInt;
      Jump, Slow: NativeInt;
    end;
  private
    FCodeBase: Pointer;
    FSites: TArray<TFaultSite>;
    FSiteCount: Integer;
    FFault: TFaultSite;
    FDescriptor: Integer;
    FMappings: TDictionary<Cardinal, UInt64>;
    FBase: PByte;
    FPageSize: NativeUInt;
  public
    constructor Create;
    destructor Destroy; override;
    function CanRecover: Boolean;
    procedure ClearFaultSites(CodeBase: Pointer);
    procedure AddFaultSite(FaultAddress: Pointer; Jump, Slow: NativeInt);
    function Invoke(Code: TJitAsm; Entry: Pointer; CPU, RAM, Block: NativeUInt): NativeInt;
    procedure Release;
    function Reserve(Section: NativeUInt): Boolean;
    function Map(Effective, Physical: Cardinal; Size: UInt64; ReadOnly: Boolean): Boolean;
    function Unmap(Effective: Cardinal): Boolean;
    property Base: PByte read FBase;
  end;
{$ENDIF}

implementation

{$IF Defined(MSWINDOWS) and Defined(CPUX64)}
const
  ArenaSize = UInt64(1) shl 32;
  ReservePlaceholder = $00040000;
  ReplacePlaceholder = $00004000;
  PreservePlaceholder = $00000002;
  CoalescePlaceholders = $00000001;

type
  PGekkoExceptionPointers = ^TExceptionPointers;
  TFastmemExceptionHandler = function(Info: PGekkoExceptionPointers): LongInt; stdcall;

function AddFastmemExceptionHandler(First: Cardinal; Handler: TFastmemExceptionHandler): Pointer; stdcall;
  external 'kernel32.dll' name 'AddVectoredExceptionHandler';
function RemoveFastmemExceptionHandler(Handle: Pointer): Cardinal; stdcall;
  external 'kernel32.dll' name 'RemoveVectoredExceptionHandler';

threadvar
  ActiveFastmem: TGekkoFastmemArena;

function HandleFastmemException(Info: PGekkoExceptionPointers): LongInt; stdcall;
begin
  Result := 0;
  var Arena := ActiveFastmem;
  if (Arena = nil) or (Info.ExceptionRecord.ExceptionCode <> EXCEPTION_ACCESS_VIOLATION) or
    (Info.ExceptionRecord.NumberParameters < 2) or (Info.ExceptionRecord.ExceptionInformation[0] > 1) then
    Exit;
  var Address := Info.ExceptionRecord.ExceptionInformation[1];
  if (Address < NativeUInt(Arena.FBase)) or (Address - NativeUInt(Arena.FBase) >= ArenaSize) then
    Exit;
  var Site: TGekkoFastmemArena.TFaultSite;
  if not Arena.FSites.TryGetValue(Info.ContextRecord.Rip, Site) then
    Exit;
  Info.ContextRecord.Rip := NativeUInt(Arena.FCodeBase) + NativeUInt(Site.Slow);
  Arena.FFault := Site;
  Result := -1;
end;

constructor TGekkoFastmemArena.Create;
begin
  inherited Create;
  FRegions := TList<TRegion>.Create;
  var Kernel := GetModuleHandle('kernelbase.dll');
  if Kernel <> 0 then
  begin
    FReserve := GetProcAddress(Kernel, 'VirtualAlloc2');
    FMap := GetProcAddress(Kernel, 'MapViewOfFile3');
    FUnmap := GetProcAddress(Kernel, 'UnmapViewOfFileEx');
  end;
  if Assigned(FReserve) and Assigned(FMap) then
  begin
    FSites := TDictionary<NativeUInt, TFaultSite>.Create;
    FHandler := AddFastmemExceptionHandler(1, HandleFastmemException);
  end;
end;

destructor TGekkoFastmemArena.Destroy;
begin
  if FHandler <> nil then
    RemoveFastmemExceptionHandler(FHandler);
  FSites.Free;
  Release;
  FRegions.Free;
  inherited;
end;

function TGekkoFastmemArena.CanRecover: Boolean;
begin
  Result := FHandler <> nil;
end;

procedure TGekkoFastmemArena.ClearFaultSites(CodeBase: Pointer);
begin
  if FSites <> nil then
    FSites.Clear;
  FCodeBase := CodeBase;
end;

procedure TGekkoFastmemArena.AddFaultSite(FaultAddress: Pointer; Jump, Slow: NativeInt);
begin
  var Site: TFaultSite;
  Site.Jump := Jump;
  Site.Slow := Slow;
  FSites.Add(NativeUInt(FaultAddress), Site);
end;

function TGekkoFastmemArena.Invoke(Code: TJitAsm; Entry: Pointer; CPU, RAM, Block: NativeUInt): NativeInt;
begin
  if (FBase = nil) or not CanRecover then
    Exit(Code.Invoke(Entry, CPU, RAM, Block, 0));
  var Previous := ActiveFastmem;
  ActiveFastmem := Self;
  FFault.Jump := -1;
  try
    Result := Code.Invoke(Entry, CPU, RAM, Block, 0);
  finally
    ActiveFastmem := Previous;
  end;
  if FFault.Jump >= 0 then
    Code.Redirect(FFault.Jump, FFault.Slow);
end;

procedure TGekkoFastmemArena.Release;
begin
  if FBase = nil then
    Exit;
  for var Region in FRegions do
    if Region.Mapped then
      UnmapViewOfFile(FBase + Region.Offset)
    else
      VirtualFree(FBase + Region.Offset, 0, MEM_RELEASE);
  FRegions.Clear;
  FBase := nil;
end;

function TGekkoFastmemArena.Reserve(Section: NativeUInt): Boolean;
begin
  Release;
  if (Section = 0) or not Assigned(FReserve) or not Assigned(FMap) or not Assigned(FUnmap) then
    Exit(False);
  FSection := Section;
  FBase := FReserve(GetCurrentProcess, nil, ArenaSize, MEM_RESERVE or ReservePlaceholder, PAGE_NOACCESS, nil, 0);
  Result := FBase <> nil;
  if Result then
  begin
    var Region := Default(TRegion);
    Region.Size := ArenaSize;
    FRegions.Add(Region);
  end;
end;

function TGekkoFastmemArena.FindRegion(Offset: UInt64): Integer;
begin
  var First := 0;
  var Limit := FRegions.Count;
  while First < Limit do
  begin
    var Middle := First + (Limit - First) div 2;
    var Region := FRegions[Middle];
    if Offset < Region.Offset then
      Limit := Middle
    else if Offset >= Region.Offset + Region.Size then
      First := Middle + 1
    else
      Exit(Middle);
  end;
  Result := -1;
end;

function TGekkoFastmemArena.Split(Index: Integer; Offset: UInt64): Boolean;
begin
  var Region := FRegions[Index];
  if Offset = Region.Offset + Region.Size then
    Exit(True);
  var Left := Region;
  Left.Size := Offset - Region.Offset;
  Result := VirtualFree(FBase + Left.Offset, Left.Size, MEM_RELEASE or PreservePlaceholder);
  if not Result then
    Exit;
  FRegions[Index] := Left;
  Region.Offset := Offset;
  Dec(Region.Size, Left.Size);
  FRegions.Insert(Index + 1, Region);
end;

function TGekkoFastmemArena.Map(Effective, Physical: Cardinal; Size: UInt64; ReadOnly: Boolean): Boolean;
begin
  var Index := FindRegion(Effective);
  if Index < 0 then
    Exit(False);
  var Region := FRegions[Index];
  if Region.Mapped or (Size = 0) or (UInt64(Effective) + Size > Region.Offset + Region.Size) then
    Exit(False);
  if Effective <> Region.Offset then
  begin
    if not Split(Index, Effective) then
      Exit(False);
    Inc(Index);
  end;
  if not Split(Index, UInt64(Effective) + Size) then
    Exit(False);
  var Address := FBase + Effective;
  var Access := PAGE_READWRITE;
  if ReadOnly then
    Access := PAGE_READONLY;
  Result := FMap(FSection, GetCurrentProcess, Address, Physical, Size, ReplacePlaceholder, Access, nil, 0) = Address;
  if Result then
  begin
    Region := FRegions[Index];
    Region.Mapped := True;
    FRegions[Index] := Region;
  end
  else
    MergePlaceholders(Index);
end;

procedure TGekkoFastmemArena.MergePlaceholders(Index: Integer);
begin
  var First := Index;
  var Last := Index;
  while (First > 0) and not FRegions[First - 1].Mapped do
    Dec(First);
  while (Last + 1 < FRegions.Count) and not FRegions[Last + 1].Mapped do
    Inc(Last);
  if First = Last then
    Exit;
  var Region := FRegions[First];
  var Tail := FRegions[Last];
  Region.Size := Tail.Offset + Tail.Size - Region.Offset;
  if VirtualFree(FBase + Region.Offset, Region.Size, MEM_RELEASE or CoalescePlaceholders) then
  begin
    FRegions[First] := Region;
    FRegions.DeleteRange(First + 1, Last - First);
  end;
end;

function TGekkoFastmemArena.Unmap(Effective: Cardinal): Boolean;
begin
  var Index := FindRegion(Effective);
  if Index < 0 then
    Exit(False);
  var Region := FRegions[Index];
  if (Region.Offset <> Effective) or not Region.Mapped or
    not FUnmap(FBase + Effective, PreservePlaceholder) then
    Exit(False);
  Region.Mapped := False;
  FRegions[Index] := Region;
  MergePlaceholders(Index);
  Result := True;
end;
{$ELSEIF Defined(CPU64BITS) and (Defined(LINUX) or Defined(ANDROID))}
uses
  System.SysUtils, Posix.Signal, Posix.SysMman, Posix.Unistd;

const
  ArenaSize = UInt64(1) shl 32;
  {$WARN SYMBOL_PLATFORM OFF}
  ArenaReserveFlags = MAP_PRIVATE or MAP_ANONYMOUS;
  {$WARN SYMBOL_PLATFORM ON}

var
  FastmemSignalLock: TObject;
  PreviousFaultHandler: sigaction_t;
  FastmemSignalInstalled: Boolean;

threadvar
  ActiveFastmem: TGekkoFastmemArena;

procedure HandleFastmemSignal(Signal: Integer; Info: Psiginfo_t; Context: Pointer); cdecl;
begin
  var Arena := ActiveFastmem;
  if (Arena <> nil) and (Info <> nil) and (Context <> nil) and (Info^.si_code > 0) then
  begin
    var Address := NativeUInt(Info^._sifields._sigfault.si_addr);
    if (Address >= NativeUInt(Arena.FBase)) and (Address - NativeUInt(Arena.FBase) < ArenaSize) then
    begin
      {$IFDEF ANDROID}
      var PC := PUInt64(@Pucontext_t(Context)^.uc_mcontext.arm_pc);
      {$ELSE}
      var PC := PUInt64(@Pucontext_t(Context)^.uc_mcontext.gregs[REG_RIP]);
      {$ENDIF}
      // The active CPU owns this published table. Signal recovery never allocates.
      var First := 0;
      var Last := Arena.FSiteCount;
      while First < Last do
      begin
        var Middle := First + (Last - First) div 2;
        var Site := Arena.FSites[Middle];
        if PC^ < Site.Address then
          Last := Middle
        else if PC^ > Site.Address then
          First := Middle + 1
        else
        begin
          PC^ := NativeUInt(Arena.FCodeBase) + NativeUInt(Site.Slow);
          Arena.FFault := Site;
          Exit;
        end;
      end;
    end;
  end;

  var Handler := NativeUInt(@PreviousFaultHandler._u.sa_handler);
  if Handler = SIG_DFL then
  begin
    sigaction(Signal, @PreviousFaultHandler, nil);
    __raise(Signal);
  end
  else if Handler <> SIG_IGN then
  begin
    if PreviousFaultHandler.sa_flags and SA_SIGINFO <> 0 then
      PreviousFaultHandler._u.sa_sigaction(Signal, Info, Context)
    else
      PreviousFaultHandler._u.sa_handler(Signal);
  end;
end;

function TGekkoFastmemArena.CanRecover: Boolean;
begin
  TMonitor.Enter(FastmemSignalLock);
  try
    if not FastmemSignalInstalled and (sigaction(SIGSEGV, nil, @PreviousFaultHandler) = 0) then
    begin
      var Action := PreviousFaultHandler;
      Action.sa_flags := (Action.sa_flags and not Int32(SA_RESETHAND or SA_NODEFER)) or SA_SIGINFO;
      Action._u.sa_sigaction := HandleFastmemSignal;
      FastmemSignalInstalled := sigaction(SIGSEGV, @Action, nil) = 0;
    end;
    Result := FastmemSignalInstalled;
  finally
    TMonitor.Exit(FastmemSignalLock);
  end;
end;

procedure TGekkoFastmemArena.ClearFaultSites(CodeBase: Pointer);
begin
  FCodeBase := CodeBase;
  FSiteCount := 0;
end;

procedure TGekkoFastmemArena.AddFaultSite(FaultAddress: Pointer; Jump, Slow: NativeInt);
begin
  if FSiteCount = Length(FSites) then
    SetLength(FSites, FSiteCount * 2 + 64);
  Assert((FSiteCount = 0) or (NativeUInt(FaultAddress) > FSites[FSiteCount - 1].Address));
  FSites[FSiteCount].Address := NativeUInt(FaultAddress);
  FSites[FSiteCount].Jump := Jump;
  FSites[FSiteCount].Slow := Slow;
  Inc(FSiteCount);
end;

function TGekkoFastmemArena.Invoke(Code: TJitAsm; Entry: Pointer; CPU, RAM, Block: NativeUInt): NativeInt;
begin
  if (FBase = nil) or not FastmemSignalInstalled then
    Exit(Code.Invoke(Entry, CPU, RAM, Block, 0));
  var Previous := ActiveFastmem;
  ActiveFastmem := Self;
  FFault.Jump := -1;
  try
    Result := Code.Invoke(Entry, CPU, RAM, Block, 0);
  finally
    ActiveFastmem := Previous;
  end;
  if FFault.Jump >= 0 then
    Code.Redirect(FFault.Jump, FFault.Slow);
end;

constructor TGekkoFastmemArena.Create;
begin
  inherited Create;
  FMappings := TDictionary<Cardinal, UInt64>.Create;
end;

destructor TGekkoFastmemArena.Destroy;
begin
  Release;
  FMappings.Free;
  inherited;
end;

procedure TGekkoFastmemArena.Release;
begin
  if FBase <> nil then
  begin
    munmap(FBase, ArenaSize);
    FBase := nil;
    FMappings.Clear;
  end;
end;

function TGekkoFastmemArena.Reserve(Section: NativeUInt): Boolean;
begin
  Release;
  if Section = 0 then
    Exit(False);
  var PageSize := sysconf(_SC_PAGESIZE);
  if PageSize <= 0 then
    Exit(False);
  FDescriptor := Integer(Section - 1);
  FPageSize := PageSize;
  FBase := mmap(nil, ArenaSize, PROT_NONE, ArenaReserveFlags, -1, 0);
  if FBase = MAP_FAILED then
    FBase := nil;
  Result := FBase <> nil;
end;

function TGekkoFastmemArena.Map(Effective, Physical: Cardinal; Size: UInt64; ReadOnly: Boolean): Boolean;
begin
  if (FBase = nil) or (Size = 0) or (UInt64(Effective) + Size > ArenaSize) or
    (Effective mod FPageSize <> 0) or (Physical mod FPageSize <> 0) or (Size mod FPageSize <> 0) then
    Exit(False);
  for var Mapping in FMappings do
    if (UInt64(Effective) < UInt64(Mapping.Key) + Mapping.Value) and (UInt64(Mapping.Key) < UInt64(Effective) + Size) then
      Exit(False);
  var Protection := PROT_READ;
  if not ReadOnly then
    Protection := Protection or PROT_WRITE;
  var Address := FBase + Effective;
  // MAP_FIXED only replaces a subrange of our already reserved arena.
  Result := mmap(Address, Size, Protection, MAP_SHARED or MAP_FIXED, FDescriptor, Physical) = Address;
  if Result then
    FMappings.Add(Effective, Size);
end;

function TGekkoFastmemArena.Unmap(Effective: Cardinal): Boolean;
begin
  var Size: UInt64;
  if (FBase = nil) or not FMappings.TryGetValue(Effective, Size) then
    Exit(False);
  var Address := FBase + Effective;
  Result := mmap(Address, Size, PROT_NONE, ArenaReserveFlags or MAP_FIXED, -1, 0) = Address;
  if Result then
    FMappings.Remove(Effective);
end;

initialization
  FastmemSignalLock := TObject.Create;

finalization
  if FastmemSignalInstalled then
  begin
    var Action: sigaction_t;
    if (sigaction(SIGSEGV, nil, @Action) = 0) and
      (@Action._u.sa_sigaction = @HandleFastmemSignal) then
      sigaction(SIGSEGV, @PreviousFaultHandler, nil);
  end;
  FastmemSignalLock.Free;
{$ENDIF}

end.
