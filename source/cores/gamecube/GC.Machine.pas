unit GC.Machine;

interface

uses
  System.Classes, System.SysUtils, System.UITypes, GC.Disc, GC.Gekko, GC.Video,
  GC.Interfaces, GC.Audio, GC.EXI, GC.Graphics, Core.Snapshots,
  Core.Storage.Types{$IFDEF MSWINDOWS}, GC.GX.VulkanTextures, RM.Vulkan.Compute
  {$ENDIF};

const
  GC_MEM1_SIZE = 24 * 1024 * 1024;

type
  EGameCubeHardware = class(Exception);

  TGameCubeMachine = class(TGekkoBus)
  private
    FDisc: TGameCubeDisc;
    FCPU: TGekko;
    FMemory: TBytes;
    FRAMBase: PByte;
    {$IFDEF MSWINDOWS}
    FPendingMemoryCopy: TGameCubeRAMRange;
    FRAMVersions: TGameCubeRAMVersions;
    {$ENDIF}
    FLockedCache: array[0..16383] of Byte;
    FVideo: TGameCubeVideo;
    FDrive: TGameCubeDiscInterface;
    FSerial: TGameCubeSerialInterface;
    FDSP: TGameCubeDSP;
    FEXI: TGameCubeEXI;
    FGX: TGameCubeGX;
    FBootEntry, FPIMask, FPICause, FPIReset: Cardinal;
    FVideoMode: TGameCubeVideoMode;
    FMIRanges: array[0..7] of Word;
    FMIProtection, FMIMask, FMICause: Word;
    FMIAddress: Cardinal;
    procedure AccessRAM(Address, Count: Cardinal); inline;
    {$IFDEF MSWINDOWS}
    procedure AccessExternalRAM(Address, Count: Cardinal);
    procedure ResolveScanoutMemory(const Layout: TGameCubeScanout);
    {$ENDIF}
    function IsLockedCache(Address, Count: Cardinal): Boolean;
    procedure CheckRAMProtection(Offset, Count: Cardinal; Writing: Boolean);
    function ReadMI(Offset: Cardinal): Word;
    procedure WriteMI(Offset: Cardinal; Value: Word);
    class function MMIOAddress(Address: Cardinal): Cardinal; static;
    function ProcessorInterrupts: Cardinal;
    class function RamOffset(Address, Count: Cardinal): Cardinal; static;
    class function FindRamOffset(Address, Count: Cardinal; out Offset: Cardinal): Boolean; static; inline;
    function CPURamOffset(Address, Count: Cardinal; Writing: Boolean): Cardinal; inline;
    procedure WriteCrossPage(Address, Value, Count: Cardinal);
    procedure CopyFromDisc(Address, Count: Cardinal; DiscOffset: Int64);
    function CallApploader(Address: Cardinal; const Args: array of Cardinal; const CheckCancelled: TProc): Cardinal;
    procedure InitializeLowMemory;
    function RunBatches(Instructions: Integer; StopAtVideoField: Boolean): Integer;
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Image: TStream; VulkanTextures: Boolean = False; NativeCPU: Boolean = False; const ShaderStorage: IStorage = nil);
    destructor Destroy; override;
    {$IFDEF MSWINDOWS}
    procedure ConfigureDisplay(const Display: IGameCubeDisplayDevice);
    function BuildDisplayFrame(const Layout: TGameCubeScanout; out Fallback: TGameCubeXFBFrame): TVulkanBuffer;
    {$ENDIF}
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    function VulkanEFBTextureHits: UInt64;
    function VulkanGeometryDraws: UInt64;
    function VulkanHardwareDraws: UInt64;
    function VulkanVertexDraws: UInt64;
    function VulkanXFDraws: UInt64;
    procedure Boot(const CheckCancelled: TProc = nil);
    procedure Run(Instructions: Integer);
    function RunToVideoField(MaxInstructions: Integer): Integer;
    procedure UpdatePad(Port: Integer; const State: TGameCubePadState; Device: TGameCubeControllerKind = TGameCubeControllerKind.Pad);
    procedure UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys);
    procedure ResetMotorSample;
    function TakeMotorSample: TGameCubeMotorSample;
    function Scanout(out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
    function ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
    function Read8(Address: Cardinal): Byte; override;
    function Read16(Address: Cardinal): Word; override;
    function Read32(Address: Cardinal): Cardinal; override;
    procedure Write8(Address: Cardinal; Value: Byte); override;
    procedure Write16(Address: Cardinal; Value: Word); override;
    procedure Write32(Address, Value: Cardinal); override;
    procedure ResetWriteGatherPipe; override;
    function IsStableRAMWord(Address: Cardinal): Boolean; override;
    function GetNativeRAM(out Size: Cardinal): PByte; override;
    procedure TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean); override;
    property EXI: TGameCubeEXI read FEXI;
    property DSP: TGameCubeDSP read FDSP;
    property CPU: TGekko read FCPU;
    property Disc: TGameCubeDisc read FDisc;
    property BootEntry: Cardinal read FBootEntry;
    property Video: TGameCubeVideo read FVideo;
    property VideoMode: TGameCubeVideoMode read FVideoMode write FVideoMode;
  end;

implementation

const
  LockedCacheBase = $E0000000;
  CachedRam = $80000000;
  EFBPhysicalBase = $08000000;
  EFBUncachedBase = $C8000000;
  EFBAddressMask = $FF800003;
  CPBase = $CC000000;
  PEBase = $CC001000;
  GXFifo = $CC008000;
  VideoBase = $CC002000;
  PIBase = $CC003000;
  MIBase = $CC004000;
  DSPBase = $CC005000;
  DiscBase = $CC006000;
  SerialBase = $CC006400;
  EXIBase = $CC006800;
  AIBase = $CC006C00;
  PICauseEXI = $10;
  PICauseAI = $20;
  PICauseDSP = $40;
  PICauseMI = $80;
  PICauseVI = $100;
  PICauseDI = $04;
  PICauseSI = $08;
  PICauseResetSwitch = $10000;
  AppFunctions = $80003100;
  AppReport = $81300000;
  AppTransfer = $81300004;
  AppStack = $81566550;
  AppReturn = $FFFFFFFC;
  AppInstructionLimit = 2000000;
  AppTransferLimit = 256;

constructor TGameCubeMachine.Create(Image: TStream; VulkanTextures, NativeCPU: Boolean; const ShaderStorage: IStorage);
begin
  inherited Create;
  FDisc := TGameCubeDisc.Create(Image);
  FCPU := TGekko.Create(Self, NativeCPU and GameCubeNativeCPUSupported);
  FVideo := TGameCubeVideo.Create;
  FSerial := TGameCubeSerialInterface.Create;
  SetLength(FMemory, GC_MEM1_SIZE);
  FRAMBase := @FMemory[0];
  var BeforeRAM: TGameCubeRAMAccess := nil;
  {$IFDEF MSWINDOWS}
  if VulkanTextures then
  begin
    SetLength(FRAMVersions.Pages, GC_MEM1_SIZE shr GameCubeRAMPageShift);
    BeforeRAM := AccessExternalRAM;
  end;
  {$ENDIF}
  FDrive := TGameCubeDiscInterface.Create(FDisc, FMemory, BeforeRAM);
  FDSP := TGameCubeDSP.Create(FMemory, BeforeRAM);
  FDSP.DiscAudio := FDrive.ReadAudio;
  FEXI := TGameCubeEXI.Create(FMemory, BeforeRAM);
  var ShaderTitle := '';
  if VulkanTextures and (ShaderStorage <> nil) then
    ShaderTitle := Format('%s:%d:%d', [FDisc.GameId, FDisc.DiscNumber, FDisc.Revision]);
  FGX := TGameCubeGX.Create(FMemory, VulkanTextures, ShaderStorage, ShaderTitle);
  {$IFDEF MSWINDOWS}
  if VulkanTextures then
  begin
    FCPU.SetNativeRAMBarrier(@FPendingMemoryCopy);
    FCPU.SetNativeRAMVersions(@FRAMVersions.Pages[0]);
    FGX.ConfigureDisplay(nil, @FPendingMemoryCopy, @FRAMVersions);
  end;
  {$ENDIF}
end;

{$IFDEF MSWINDOWS}
procedure TGameCubeMachine.ConfigureDisplay(const Display: IGameCubeDisplayDevice);
begin
  if FRAMVersions.Pages <> nil then
    FGX.ConfigureDisplay(Display, @FPendingMemoryCopy, @FRAMVersions)
  else
    FGX.ConfigureDisplay(Display, @FPendingMemoryCopy);
end;

procedure TGameCubeMachine.ResolveScanoutMemory(const Layout: TGameCubeScanout);
begin
  if FPendingMemoryCopy.Limit = 0 then
    Exit;
  var Offset := (Layout.XOffset and not 1) * 2;
  var RowBytes := (Layout.Width + (Layout.XOffset and 1)) * 2;
  for var Y := 0 to Layout.Height - 1 do
  begin
    AccessRAM(Layout.RowAddress(Y) + Offset, RowBytes);
    if FPendingMemoryCopy.Limit = 0 then
      Break;
  end;
end;

function TGameCubeMachine.BuildDisplayFrame(const Layout: TGameCubeScanout; out Fallback: TGameCubeXFBFrame): TVulkanBuffer;
begin
  Fallback := Default(TGameCubeXFBFrame);
  Result := FGX.BuildDisplayFrame(Layout);
  if Result <> nil then
  begin
    ResolveScanoutMemory(Layout);
    Fallback := TGameCubeXFBFrame.Capture(FMemory, Layout);
  end;
end;
{$ENDIF}

function TGameCubeMachine.VulkanTextureDecodes: UInt64;
begin
  Result := FGX.VulkanTextureDecodes;
end;

function TGameCubeMachine.VulkanEFBTextureHits: UInt64;
begin
  Result := FGX.VulkanEFBTextureHits;
end;

function TGameCubeMachine.VulkanPointDraws: UInt64;
begin
  Result := FGX.VulkanPointDraws;
end;

function TGameCubeMachine.VulkanGeometryDraws: UInt64;
begin
  Result := FGX.VulkanGeometryDraws;
end;

function TGameCubeMachine.VulkanHardwareDraws: UInt64;
begin
  Result := FGX.VulkanHardwareDraws;
end;

function TGameCubeMachine.VulkanVertexDraws: UInt64;
begin
  Result := FGX.VulkanVertexDraws;
end;

function TGameCubeMachine.VulkanXFDraws: UInt64;
begin
  Result := FGX.VulkanXFDraws;
end;

destructor TGameCubeMachine.Destroy;
begin
  FGX.Free;
  FEXI.Free;
  FDSP.Free;
  FSerial.Free;
  FDrive.Free;
  FVideo.Free;
  FCPU.Free;
  FDisc.Free;
  inherited;
end;

class function TGameCubeMachine.RamOffset(Address, Count: Cardinal): Cardinal;
begin
  if not FindRamOffset(Address, Count, Result) then
    raise EGameCubeHardware.CreateFmt('Unmapped GameCube bus access at %.8x (%d bytes)', [Address, Count]);
end;

class function TGameCubeMachine.FindRamOffset(Address, Count: Cardinal; out Offset: Cardinal): Boolean;
begin
  Offset := Address and $3FFFFFFF;
  Result := (Address shr 30 <> 1) and (Offset < GC_MEM1_SIZE) and (Count <= GC_MEM1_SIZE - Offset);
end;

function TGameCubeMachine.CPURamOffset(Address, Count: Cardinal; Writing: Boolean): Cardinal;
begin
  if FindRamOffset(Address, Count, Result) then
    Exit;
  var Physical: Cardinal;
  if (Address and $FFF <= $1000 - Count) and
    FCPU.TryTranslateData(Address, GC_MEM1_SIZE, Writing, Physical) and
    (Physical <= GC_MEM1_SIZE - Count) then
    Exit(Physical);
  raise EGameCubeHardware.CreateFmt('Unmapped GameCube bus access at %.8x (%d bytes)', [Address, Count]);
end;

procedure TGameCubeMachine.WriteCrossPage(Address, Value, Count: Cardinal);
begin
  var FirstCount := $1000 - (Address and $FFF);
  var SecondCount := Count - FirstCount;
  var First := CPURamOffset(Address, FirstCount, True);
  var Second := CPURamOffset(Address + FirstCount, SecondCount, True);
  CheckRAMProtection(First, FirstCount, True);
  CheckRAMProtection(Second, SecondCount, True);
  {$IFDEF MSWINDOWS}
  if FRAMVersions.Pages <> nil then
  begin
    FRAMVersions.MarkRange(First, FirstCount);
    FRAMVersions.MarkRange(Second, SecondCount);
  end;
  {$ENDIF}
  for var Index := 0 to FirstCount - 1 do
    FMemory[First + Index] := Byte(Value shr (8 * (Count - 1 - Index)));
  for var Index := 0 to SecondCount - 1 do
    FMemory[Second + Index] := Byte(Value shr (8 * (SecondCount - 1 - Index)));
end;

class function TGameCubeMachine.MMIOAddress(Address: Cardinal): Cardinal;
begin
  Result := Address;
  if (Address >= $0C000000) and (Address < $0D000000) then
    Result := Address or $C0000000;
end;

function TGameCubeMachine.ProcessorInterrupts: Cardinal;
begin
  Result := FPICause or FGX.Interrupts;
  if FEXI.InterruptPending then
    Result := Result or PICauseEXI;
  if FDSP.StreamInterruptPending then
    Result := Result or PICauseAI;
  if FDSP.InterruptPending then
    Result := Result or PICauseDSP;
  if FMICause and FMIMask <> 0 then
    Result := Result or PICauseMI;
  if FVideo.InterruptPending then
    Result := Result or PICauseVI;
  if FDrive.InterruptPending then
    Result := Result or PICauseDI;
  if FSerial.InterruptPending then
    Result := Result or PICauseSI;
end;

procedure TGameCubeMachine.AccessRAM(Address, Count: Cardinal);
begin
  {$IFDEF MSWINDOWS}
  if FPendingMemoryCopy.Intersects(Address, Count) then
    FGX.AccessRAM(Address, Count);
  {$ENDIF}
end;

{$IFDEF MSWINDOWS}
procedure TGameCubeMachine.AccessExternalRAM(Address, Count: Cardinal);
begin
  if FGX <> nil then
    FGX.SynchronizeFifo;
  AccessRAM(Address, Count);
  FRAMVersions.MarkRange(Address, Count);
end;
{$ENDIF}

procedure TGameCubeMachine.CheckRAMProtection(Offset, Count: Cardinal; Writing: Boolean);
begin
  AccessRAM(Offset, Count);
  if FMIProtection = $FF then
    Exit;
  var FirstPage := Offset shr 10;
  var LastPage := (Offset + Count - 1) shr 10;
  var Permission := 1 shl Ord(Writing);
  for var Region := 0 to 3 do
  begin
    var StartPage := FMIRanges[Region * 2];
    var EndPage := FMIRanges[Region * 2 + 1];
    if (StartPage < EndPage) and (FirstPage < EndPage) and (LastPage >= StartPage) and
      (FMIProtection and (Permission shl (Region * 2)) = 0) then
    begin
      FMICause := FMICause or Word(1 shl Region);
      FMIAddress := Offset and not Cardinal(31);
    end;
  end;
end;

function TGameCubeMachine.ReadMI(Offset: Cardinal): Word;
begin
  case Offset of
    $00..$0E:
      Result := FMIRanges[Offset shr 1];
    $10:
      Result := FMIProtection;
    $1C:
      Result := FMIMask;
    $1E:
      Result := FMICause;
    $20:
      Result := Word(Ord(FMICause <> 0) shl 1);
    $22:
      Result := Word(FMIAddress);
    $24:
      Result := Word(FMIAddress shr 16);
  else
    Result := 0;
  end;
end;

procedure TGameCubeMachine.WriteMI(Offset: Cardinal; Value: Word);
begin
  case Offset of
    $00..$0E:
      FMIRanges[Offset shr 1] := Value and $7FFF;
    $10:
      FMIProtection := Value and $FF;
    $1C:
      FMIMask := Value and $1F;
    $1E:
      FMICause := FMICause and not Value;
    $20:
      if Value = 0 then
        FMICause := 0;
  end;
end;

function TGameCubeMachine.IsLockedCache(Address, Count: Cardinal): Boolean;
begin
  Result := (Address >= LockedCacheBase) and (Address <= LockedCacheBase + SizeOf(FLockedCache) - Count)
    and FCPU.LockedCacheEnabled;
end;

procedure TGameCubeMachine.ResetWriteGatherPipe;
begin
  FGX.ResetWriteGatherPipe;
end;

procedure TGameCubeMachine.TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean);
begin
  FGX.SynchronizeFifo;
  if not IsLockedCache(CacheAddress, Count) then
    Exit;
  var Ram := RamOffset(MemoryAddress, Count);
  AccessRAM(Ram, Count);
  var Cache := CacheAddress - LockedCacheBase;
  if Load then
    Move(FMemory[Ram], FLockedCache[Cache], Count)
  else
  begin
    {$IFDEF MSWINDOWS}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkRange(Ram, Count);
    {$ENDIF}
    Move(FLockedCache[Cache], FMemory[Ram], Count);
  end;
end;

function TGameCubeMachine.IsStableRAMWord(Address: Cardinal): Boolean;
begin
  FGX.SynchronizeFifo;
  Result := (Address and 3 = 0) and (Address and $7FFFFFFF <= GC_MEM1_SIZE - 4) and
    (FMIProtection = $FF);
  {$IFDEF MSWINDOWS}
  Result := Result and not FPendingMemoryCopy.Intersects(Address and $7FFFFFFF, 4);
  {$ENDIF}
end;

function TGameCubeMachine.GetNativeRAM(out Size: Cardinal): PByte;
begin
  // The interpreter can run cached, register-only instructions in parallel.
  // Native blocks require direct ownership of MEM1 for their entire run.
  if (FMIProtection <> $FF) or not FGX.TrySynchronizeFifo(True) then
    Exit(inherited GetNativeRAM(Size));
  Size := GC_MEM1_SIZE;
  Result := FRAMBase;
end;

function TGameCubeMachine.Read8(Address: Cardinal): Byte;
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset < GC_MEM1_SIZE) and (FMIProtection = $FF) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 1);
    AccessRAM(FastOffset, 1);
    Exit((FRAMBase + FastOffset)^);
  end;
  FGX.SynchronizeFifo;
  if IsLockedCache(Address, 1) then
    Exit(FLockedCache[Address - LockedCacheBase]);
  var Offset := CPURamOffset(Address, 1, False);
  CheckRAMProtection(Offset, 1, False);
  Result := FMemory[Offset];
end;

function TGameCubeMachine.Read16(Address: Cardinal): Word;
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 2) and (FMIProtection = $FF) and (Address and 1 = 0) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 2);
    AccessRAM(FastOffset, 2);
    Exit(Swap(PWord(FRAMBase + FastOffset)^));
  end;
  FGX.SynchronizeFifo;
  Address := MMIOAddress(Address);
  if (Address >= CPBase) and (Address < CPBase + $80) then
    Exit(FGX.ReadCP(Address - CPBase));
  if (Address >= PEBase) and (Address < PEBase + $80) then
    Exit(FGX.ReadPE(Address - PEBase));
  if (Address >= VideoBase) and (Address < VideoBase + $80) then
    Exit(FVideo.ReadReg(Address - VideoBase));
  if (Address >= MIBase) and (Address < MIBase + $80) then
    Exit(ReadMI(Address - MIBase));
  if (Address >= DSPBase) and (Address < DSPBase + $40) then
    Exit(FDSP.ReadReg(Address - DSPBase, FCPU.Ticks));
  if IsLockedCache(Address, 2) then
    Exit(inherited Read16(Address));
  if Address and $FFF = $FFF then
    Exit(inherited Read16(Address));
  var Offset := CPURamOffset(Address, 2, False);
  CheckRAMProtection(Offset, 2, False);
  Result := Word(FMemory[Offset]) shl 8 or FMemory[Offset + 1];
end;

function SwapWordBytes(Value: Cardinal): Cardinal; inline;
begin
  Result := (Value shl 24) or ((Value and $0000FF00) shl 8) or
    ((Value and $00FF0000) shr 8) or (Value shr 24);
end;

function TGameCubeMachine.Read32(Address: Cardinal): Cardinal;
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 4) and (FMIProtection = $FF) and (Address and 3 = 0) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 4);
    AccessRAM(FastOffset, 4);
    Exit(SwapWordBytes(PCardinal(FRAMBase + FastOffset)^));
  end;
  FGX.SynchronizeFifo;
  if (Address and EFBAddressMask = EFBPhysicalBase) or (Address and EFBAddressMask = EFBUncachedBase) then
    Exit(FGX.ReadEFB(Address));
  Address := MMIOAddress(Address);
  if (Address >= VideoBase) and (Address <= VideoBase + $7C) then
    Exit(inherited Read32(Address));
  if (Address >= DiscBase) and (Address <= DiscBase + $24) then
    Exit(FDrive.ReadReg(Address - DiscBase));
  if (Address >= SerialBase) and (Address <= SerialBase + $FC) then
    Exit(FSerial.ReadReg(Address - SerialBase));
  if (Address >= EXIBase) and (Address < EXIBase + $3C) then
    Exit(FEXI.ReadReg(Address - EXIBase, FCPU.Ticks));
  if (Address >= AIBase) and (Address <= AIBase + $0C) then
    Exit(FDSP.ReadAI(Address - AIBase, FCPU.Ticks));
  case Address of
    PIBase:
      Exit(ProcessorInterrupts);
    PIBase + $04:
      Exit(FPIMask);
    PIBase + $0C, PIBase + $10, PIBase + $14:
      Exit(FGX.ReadPI((Address - PIBase - $0C) shr 2));
    PIBase + $24:
      Exit(FPIReset);
    PIBase + $2C:
      Exit($20000000);
  end;
  if ((Address >= CPBase) and (Address <= CPBase + $7C)) or
    ((Address >= PEBase) and (Address <= PEBase + $7C)) or
    ((Address >= MIBase) and (Address <= MIBase + $7C)) or
    ((Address >= DSPBase) and (Address <= DSPBase + $3C)) then
    Exit(inherited Read32(Address));
  if IsLockedCache(Address, 4) then
    Exit(inherited Read32(Address));
  if Address and $FFF > $FFC then
    Exit(inherited Read32(Address));
  var Offset := CPURamOffset(Address, 4, False);
  CheckRAMProtection(Offset, 4, False);
  Result := GameCubeBE32(FMemory, Offset);
end;

procedure TGameCubeMachine.Write8(Address: Cardinal; Value: Byte);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset < GC_MEM1_SIZE) and (FMIProtection = $FF) then
  begin
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 1);
    {$IFDEF MSWINDOWS}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    (FRAMBase + FastOffset)^ := Value;
    Exit;
  end;
  if MMIOAddress(Address) and not Cardinal(31) = GXFifo then
  begin
    FGX.WritePipe(Value, 1);
    Exit;
  end;
  FGX.SynchronizeFifo;
  if IsLockedCache(Address, 1) then
  begin
    FLockedCache[Address - LockedCacheBase] := Value;
    Exit;
  end;
  var Offset := CPURamOffset(Address, 1, True);
  CheckRAMProtection(Offset, 1, True);
  {$IFDEF MSWINDOWS}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkPage(Offset);
  {$ENDIF}
  FMemory[Offset] := Value;
end;

procedure TGameCubeMachine.Write16(Address: Cardinal; Value: Word);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 2) and (FMIProtection = $FF) and (Address and 1 = 0) then
  begin
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 2);
    {$IFDEF MSWINDOWS}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    PWord(FRAMBase + FastOffset)^ := Swap(Value);
    Exit;
  end;
  Address := MMIOAddress(Address);
  if Address and not Cardinal(31) = GXFifo then
  begin
    FGX.WritePipe(Value, 2);
    Exit;
  end;
  FGX.SynchronizeFifo;
  if (Address >= CPBase) and (Address < CPBase + $80) then
  begin
    FGX.WriteCP(Address - CPBase, Value);
    Exit;
  end;
  if (Address >= PEBase) and (Address < PEBase + $80) then
  begin
    FGX.WritePE(Address - PEBase, Value);
    Exit;
  end;
  if (Address >= VideoBase) and (Address < VideoBase + $80) then
  begin
    if (Address = VideoBase + 2) and (Value and 3 <> 1) then
      FSerial.CancelPolling;
    FVideo.WriteReg(Address - VideoBase, Value);
    Exit;
  end;
  if (Address >= MIBase) and (Address < MIBase + $80) then
  begin
    WriteMI(Address - MIBase, Value);
    Exit;
  end;
  if (Address >= DSPBase) and (Address < DSPBase + $40) then
  begin
    FDSP.WriteReg(Address - DSPBase, Value, FCPU.Ticks);
    Exit;
  end;
  if IsLockedCache(Address, 2) then
  begin
    inherited Write16(Address, Value);
    Exit;
  end;
  if Address and $FFF = $FFF then
  begin
    WriteCrossPage(Address, Value, 2);
    Exit;
  end;
  var Offset := CPURamOffset(Address, 2, True);
  CheckRAMProtection(Offset, 2, True);
  {$IFDEF MSWINDOWS}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkPage(Offset);
  {$ENDIF}
  FMemory[Offset] := Byte(Value shr 8);
  FMemory[Offset + 1] := Byte(Value);
end;

procedure TGameCubeMachine.Write32(Address, Value: Cardinal);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 4) and (FMIProtection = $FF) and (Address and 3 = 0) then
  begin
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 4);
    {$IFDEF MSWINDOWS}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    PCardinal(FRAMBase + FastOffset)^ := SwapWordBytes(Value);
    Exit;
  end;
  if (Address and EFBAddressMask = EFBPhysicalBase) or (Address and EFBAddressMask = EFBUncachedBase) then
  begin
    FGX.WriteEFB(Address, Value);
    Exit;
  end;
  Address := MMIOAddress(Address);
  if Address and not Cardinal(31) = GXFifo then
  begin
    FGX.WritePipe(Value, 4);
    Exit;
  end;
  FGX.SynchronizeFifo;
  if ((Address >= CPBase) and (Address <= CPBase + $7C)) or
    ((Address >= PEBase) and (Address <= PEBase + $7C)) or
    ((Address >= VideoBase) and (Address <= VideoBase + $7C)) or
    ((Address >= MIBase) and (Address <= MIBase + $7C)) or
    ((Address >= DSPBase) and (Address <= DSPBase + $3C)) then
  begin
    inherited Write32(Address, Value);
    Exit;
  end;
  if (Address >= DiscBase) and (Address <= DiscBase + $24) then
  begin
    FDrive.WriteReg(Address - DiscBase, Value, FCPU.Ticks);
    Exit;
  end;
  if (Address >= SerialBase) and (Address <= SerialBase + $FC) then
  begin
    FSerial.WriteReg(Address - SerialBase, Value, FCPU.Ticks);
    Exit;
  end;
  if (Address >= EXIBase) and (Address < EXIBase + $3C) then
  begin
    FEXI.WriteReg(Address - EXIBase, Value, FCPU.Ticks);
    Exit;
  end;
  if (Address >= AIBase) and (Address <= AIBase + $0C) then
  begin
    FDSP.WriteAI(Address - AIBase, Value, FCPU.Ticks);
    Exit;
  end;
  if IsLockedCache(Address, 4) then
  begin
    inherited Write32(Address, Value);
    Exit;
  end;
  case Address of
    PIBase:
      FPICause := (FPICause and not Value) or PICauseResetSwitch;
    PIBase + $04:
      FPIMask := Value;
    PIBase + $0C, PIBase + $10, PIBase + $14:
      FGX.WritePI((Address - PIBase - $0C) shr 2, Value);
    PIBase + $18:
      if Value and 1 <> 0 then
        FGX.AbortFIFO;
    PIBase + $24:
      begin
        // The DVD reset line is active low while the console stays enabled.
        if (FPIReset and 4 <> 0) and (Value and 5 = 1) then
          FDrive.Reset;
        FPIReset := Value;
      end;
  else
    begin
      if Address and $FFF > $FFC then
      begin
        WriteCrossPage(Address, Value, 4);
        Exit;
      end;
      var Offset := CPURamOffset(Address, 4, True);
      CheckRAMProtection(Offset, 4, True);
      {$IFDEF MSWINDOWS}
      if FRAMVersions.Pages <> nil then
        FRAMVersions.MarkPage(Offset);
      {$ENDIF}
      FMemory[Offset] := Byte(Value shr 24);
      FMemory[Offset + 1] := Byte(Value shr 16);
      FMemory[Offset + 2] := Byte(Value shr 8);
      FMemory[Offset + 3] := Byte(Value);
    end;
  end;
end;

procedure TGameCubeMachine.CopyFromDisc(Address, Count: Cardinal; DiscOffset: Int64);
begin
  var Offset := RamOffset(Address, Count);
  AccessRAM(Offset, Count);
  {$IFDEF MSWINDOWS}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkRange(Offset, Count);
  {$ENDIF}
  FDisc.ReadInto(DiscOffset, FMemory[Offset], Integer(Count));
end;

procedure TGameCubeMachine.InitializeLowMemory;
begin
  CopyFromDisc(CachedRam, $20, 0);
  Write32($80000020, $0D15EA5E);
  Write32($80000024, 1);
  Write32($80000028, GC_MEM1_SIZE);
  Write32($8000002C, 3);
  Write32($80000C00, $4C000064);
  Write32($800000D0, $01000000);
  Write32($800000F0, GC_MEM1_SIZE);
  Write32($800000F8, 162000000);
  Write32($800000FC, 486000000);
  var IsPAL := (FVideoMode = TGameCubeVideoMode.PAL) or
    ((FVideoMode = TGameCubeVideoMode.Automatic) and
    (FDisc.Header[3] in [Ord('P'), Ord('D'), Ord('F'), Ord('I'), Ord('S'), Ord('U'), Ord('X'), Ord('Y')]));
  Write32($800000CC, Ord(IsPAL));
  FVideo.Reset(IsPAL);
end;

function TGameCubeMachine.CallApploader(Address: Cardinal; const Args: array of Cardinal; const CheckCancelled: TProc): Cardinal;
begin
  if (Address = 0) or (Address and 3 <> 0) then
    raise EGameCubeDisc.Create('Invalid GameCube apploader function address');
  for var Arg := 0 to High(Args) do
    FCPU.Registers[3 + Arg] := Args[Arg];
  FCPU.PC := Address;
  FCPU.LR := AppReturn;
  var Instructions := 0;
  while FCPU.PC <> AppReturn do
  begin
    if (Instructions and $7FF = 0) and Assigned(CheckCancelled) then
      CheckCancelled();
    if Instructions = AppInstructionLimit then
      raise EGameCubeDisc.Create('GameCube apploader did not return');
    FCPU.Step;
    Inc(Instructions);
    if Instructions and $7F = 0 then
    begin
      FGX.SynchronizeFifo;
      FDrive.Advance(FCPU.Ticks);
    end;
  end;
  FGX.SynchronizeFifo;
  Result := FCPU.Registers[3];
end;

procedure TGameCubeMachine.Boot(const CheckCancelled: TProc);
begin
  FBootEntry := 0;
  FPIMask := 0;
  FPIReset := 5;
  FPICause := PICauseResetSwitch;
  FGX.Reset;
  FillChar(FMIRanges, SizeOf(FMIRanges), 0);
  FMIProtection := $FF;
  FMIMask := 0;
  FMICause := 0;
  FMIAddress := 0;
  FDrive.Reset;
  FDSP.Reset;
  FEXI.Reset(FCPU.Ticks);
  FSerial.Reset;
  FCPU.Reset;
  // The direct boot runs the apploader in the floating-point environment provided by the IPL.
  FCPU.EnableFloatingPoint;
  FillChar(FLockedCache, SizeOf(FLockedCache), 0);
  {$IFDEF MSWINDOWS}
  Inc(FRAMVersions.Global);
  {$ENDIF}
  FillChar(FMemory[0], Length(FMemory), 0);
  InitializeLowMemory;
  var Entry: Cardinal;
  var Loader := FDisc.ReadApploader(Entry);
  var Offset := RamOffset(GC_APPLOADER_ADDRESS, Length(Loader));
  Move(Loader[0], FMemory[Offset], Length(Loader));

  // The IPL passes a variadic report callback. The bootstrap discards its
  // output, so the callback can return directly.
  Write32(AppReport, $4E800020);
  FCPU.Registers[1] := AppStack;
  CallApploader(Entry, [AppFunctions, AppFunctions + 4, AppFunctions + 8], CheckCancelled);
  var Initialize := Read32(AppFunctions);
  var Transfer := Read32(AppFunctions + 4);
  var Close := Read32(AppFunctions + 8);
  CallApploader(Initialize, [AppReport], CheckCancelled);

  var TransferCount := 0;
  while CallApploader(Transfer, [AppTransfer, AppTransfer + 4, AppTransfer + 8], CheckCancelled) <> 0 do
  begin
    Inc(TransferCount);
    if TransferCount > AppTransferLimit then
      raise EGameCubeDisc.Create('Too many GameCube apploader transfers');
    CopyFromDisc(Read32(AppTransfer), Read32(AppTransfer + 4), Read32(AppTransfer + 8));
  end;

  Entry := CallApploader(Close, [], CheckCancelled);
  if (Entry < CachedRam + $3100) or (Entry >= CachedRam + GC_MEM1_SIZE) or
    (Entry and 3 <> 0) then
    raise EGameCubeDisc.Create('Invalid GameCube executable entry point');
  FBootEntry := Entry;
  FCPU.PC := Entry;
end;

procedure TGameCubeMachine.Run(Instructions: Integer);
begin
  RunBatches(Instructions, False);
end;

function TGameCubeMachine.RunToVideoField(MaxInstructions: Integer): Integer;
begin
  Result := RunBatches(MaxInstructions, True);
end;

function TGameCubeMachine.RunBatches(Instructions: Integer; StopAtVideoField: Boolean): Integer;
begin
  Result := 0;
  while Result < Instructions do
  begin
    var Batch := Instructions - Result;
    if Batch > 128 then
      Batch := 128;
    FCPU.ExternalInterrupt := ProcessorInterrupts and FPIMask <> 0;
    FCPU.RunBatch(Batch);
    FGX.SynchronizeFifo;
    FDrive.Advance(FCPU.Ticks);
    FDSP.Advance(FCPU.Ticks);
    FEXI.Advance(FCPU.Ticks);
    var PreviousFrame := FVideo.FrameNumber;
    FVideo.Advance(Batch);
    var Clock := FCPU.Ticks;
    if FVideo.FrameNumber <> PreviousFrame then
    begin
      var Phase := FVideo.FieldPhase;
      if Phase > Cardinal(Batch) then
        Phase := Cardinal(Batch);
      var FieldStart := Clock - Phase;
      if FSerial.NextPollAt < FieldStart then
        FSerial.PollUntil(FieldStart - 1);
      FSerial.BeginPollField(FieldStart, FVideo.HalfLineClocks);
    end;
    if FSerial.NextPollAt <= Clock then
      FSerial.PollUntil(Clock);
    Inc(Result, Batch);
    if StopAtVideoField and (FVideo.FrameNumber <> PreviousFrame) then
      Exit;
  end;
end;

procedure TGameCubeMachine.UpdatePad(Port: Integer; const State: TGameCubePadState; Device: TGameCubeControllerKind);
begin
  FSerial.UpdatePad(Port, State, FCPU.Ticks, Device);
end;

procedure TGameCubeMachine.UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys);
begin
  FSerial.UpdateKeyboard(Port, Keys, FCPU.Ticks);
end;

procedure TGameCubeMachine.ResetMotorSample;
begin
  FSerial.ResetMotorSample(FCPU.Ticks);
end;

function TGameCubeMachine.TakeMotorSample: TGameCubeMotorSample;
begin
  Result := FSerial.TakeMotorSample(FCPU.Ticks);
end;

function TGameCubeMachine.Scanout(out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
begin
  FGX.SynchronizeFifo;
  {$IFDEF MSWINDOWS}
  var Layout: TGameCubeScanout;
  if (FPendingMemoryCopy.Limit <> 0) and FVideo.DescribeScanout(Length(FMemory), Layout) then
    ResolveScanoutMemory(Layout);
  {$ENDIF}
  Result := FVideo.Scanout(FMemory, Width, Height, Pixels);
end;

function TGameCubeMachine.ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  FGX.SynchronizeFifo;
  if (Buffer = nil) or (Address >= GC_MEM1_SIZE) then
    Exit(0);
  Result := GC_MEM1_SIZE - Address;
  if Count < Result then
    Result := Count;
  if Result <> 0 then
  begin
    AccessRAM(Address, Result);
    Move((FRAMBase + Address)^, Buffer^, Result);
  end;
end;

procedure TGameCubeMachine.SerializeState(State: TStateArchive);
begin
  FGX.SynchronizeFifo;
  {$IFDEF MSWINDOWS}
  FGX.ResolveMemoryCopy;
  {$ENDIF}
  State.Field(FLockedCache, SizeOf(FLockedCache));
  State.Field(FBootEntry, SizeOf(FBootEntry));
  State.Field(FPIMask, SizeOf(FPIMask));
  State.Field(FPICause, SizeOf(FPICause));
  State.Field(FPIReset, SizeOf(FPIReset));
  State.Field(FMIRanges, SizeOf(FMIRanges));
  State.Field(FMIProtection, SizeOf(FMIProtection));
  State.Field(FMIMask, SizeOf(FMIMask));
  State.Field(FMICause, SizeOf(FMICause));
  State.Field(FMIAddress, SizeOf(FMIAddress));
  {$IFDEF MSWINDOWS}
  if State.Loading then
    Inc(FRAMVersions.Global);
  {$ENDIF}
  State.Field(FMemory[0], Length(FMemory));
  FCPU.SerializeState(State);
  FVideo.SerializeState(State);
  FDrive.SerializeState(State);
  FSerial.SerializeState(State);
  if State.Loading then
    ResetMotorSample;
  FDSP.SerializeState(State);
  FEXI.SerializeState(State);
  FGX.SerializeState(State);
end;

end.

