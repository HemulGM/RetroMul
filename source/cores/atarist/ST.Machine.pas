unit ST.Machine;

interface

uses
  System.SysUtils, System.UITypes, HW.M68k, HW.Sound.YM2149, ST.Disk;

type
  TSTMachine = class
  private
    FCPU: TM68kState;
    FBus: TM68kReadWriteCallbacks;
    FRAM, FROM: TBytes;
    FROMBase, FPrefetchAddress: Cardinal;
    FPrefetchWord, FPrefetchTail: Word;
    FMonoMonitor: Boolean;
    FDisk: TSTDisk; // Drive A borrows the mounted image.
    FSTE, FVBL, FHBL, FFdcIRQ: Boolean;
    FRegs: array[0..$7FFF] of Byte;
    FPalette, FLinePalette: array[0..15] of Word;
    FPaletteWrites: array[0..127] of record
      X, Index: Integer;
      Colour: Word;
    end;
    FPaletteCount, FVideoOffset, FBusWait: Integer;
    FYM: TYM2149F;
    FYMIndex, FPortA, FTrack, FSector, FData, FStatus, FCommand: Byte;
    FMode: Word;
    FTransfer: TBytes;
    FTransferPos, FDMABytes, FFIFOCount: Integer;
    FFIFO: array[0..15] of Byte;
    FTransferStatus: Byte;
    FWriting: Boolean;
    FDMA, FBase: Cardinal;
    FSectorCount, FCylinder, FStep, FDelay, FRotation, FLine, FCycleDebt: Integer;
    FSpindle, FMotorRevolutions, FDiskClocks: Integer;
    FLineCycles, FVisibleLines, FVBlankLine, FAudioClock: Integer;
    FFrameRate: Double;
    FLastKey: Byte;
    FTypeIStatus: Boolean;
    function FDCStatus: Byte;
    procedure ClockSpindle;
  private
    FTimerPhase: array[0..3] of Integer;
    FTimerCount: array[0..3] of Integer;
    FPending, FService: Word;
    FIRQ, FSource: Integer;
    FKeys: array[0..255] of Byte;
    FKeyIn, FKeyOut, FIKCommand, FIKRemaining: Integer;
    FMouseButtons, FJoy, FMouseTransitions, FMouseAction: Byte;
    FAbsoluteMouse, FMouseBottomOrigin: Boolean;
    FMouseX, FMouseY, FMouseMaxX, FMouseMaxY: Integer;
    FMouseScaleX, FMouseScaleY, FMouseRemainderX, FMouseRemainderY: Integer;
    FIKArgs: array[0..5] of Byte;
    FMouseEnabled, FJoystickEvents, FJoystickDisabled: Boolean;
    FThresholdX, FThresholdY: Byte;
    FSoundPosition, FSoundPhase, FSoundEnd: Cardinal;
    FBlitX, FBlitWidth, FBlitY: Integer;
    FBlitBuffer: Cardinal;
    FTraceDisk: Boolean;
    FReadCount, FDiskInstructions, FFrame: Cardinal;
    FDMARanges: array[0..127] of record
      Start, Limit: Cardinal;
    end;
    FRangeCount: Integer;
    procedure SoundEdge(Playing: Boolean);
    procedure StartSoundFrame;
    function SoundEndAddress: Cardinal;
    function VideoPitch: Integer;
    procedure ResetMouse;
    procedure SendMousePosition;
    function ReadByte(A: Cardinal; var Fault: Byte; Cycle: Cardinal): Byte;
    procedure WriteByte(A: Cardinal; V: Byte; var Fault: Byte);
    procedure Command(V: Byte);
    procedure ScheduleSector;
    procedure CompleteFDC;
    procedure TransferDMA;
    procedure EndCommand(Status: Byte);
    procedure RaiseMFP(Source: Integer);
    function TimerMode(I: Integer): Integer;
    procedure UpdateTimers;
    procedure Interrupts;
    procedure Queue(V: Byte);
    procedure IKCommand(V: Byte);
    procedure IKReport(Command: Byte);
    function MFPWord(Offset: Integer): Word;
    function ScreenAddress: Cardinal;
    procedure RenderLine(Y: Integer; var Pixels: TArray<TAlphaColor>; Width: Integer);
    procedure Blit;
    procedure SoundSample(out L, R: SmallInt);
  public
    constructor Create(const Firmware: TBytes; RamKiB: Integer; Enhanced: Boolean; MonoMonitor: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure Mount(Disk: TSTDisk);
    procedure Key(Scan: Byte; Down: Boolean);
    procedure Mouse(DX, DY: Integer; Buttons: Byte);
    procedure Joystick(Value: Byte);
    procedure RunFrame(var Pixels: TArray<TAlphaColor>; out Width, Height: Integer; var Audio: TArray<SmallInt>; Render: Boolean = True);
    procedure TransferState(const Field: TYM2149StateField; Loading: Boolean; Version: Cardinal = 2);
    property TraceDiskExecution: Boolean read FTraceDisk write FTraceDisk;
    property CPU: TM68kState read FCPU;
    property RAM: TBytes read FRAM;
    property FrameRate: Double read FFrameRate;
    property FrameNumber: Cardinal read FFrame;
    property Reads: Cardinal read FReadCount;
    property DiskExecutionSamples: Cardinal read FDiskInstructions;
  end;

implementation

uses
  System.Math, System.Classes;

function BusRead(User: Pointer; Addr: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Fault: Byte): Cardinal;
begin
  var M := TSTMachine(User);
  var A := Addr shl 1;
  if ((A < $800) or (A >= $FF8000)) and (M.FCPU.StatusRegister and $2000 = 0) then
  begin
    Fault := M68kBusError;
    Exit(0);
  end;
  // GLUE shadows the first four ROM words throughout execution.
  if A < 8 then
    Exit(Word(M.FROM[A]) shl 8 or M.FROM[A + 1]);
  if A + 1 < Cardinal(Length(M.FRAM)) then
    Exit(Word(M.FRAM[A]) shl 8 or M.FRAM[A + 1]);
  if (A >= M.FROMBase) and (A + 1 < M.FROMBase + Cardinal(Length(M.FROM))) then
    Exit(Word(M.FROM[A - M.FROMBase]) shl 8 or M.FROM[A + 1 - M.FROMBase]);
  Result := 0;
  if Hi <> 0 then
    Result := Word(M.ReadByte(A, Fault, Cycle)) shl 8;
  if Lo <> 0 then
    Result := Result or M.ReadByte(A + 1, Fault, Cycle);
end;

procedure FlushPrefetch(User: Pointer);
begin
  TSTMachine(User).FPrefetchAddress := $FFFFFFFF;
end;

// Keep two sequential words. BusWrite handles MOVE prefetches deferred until after the store.
function ProgramRead(User: Pointer; Addr: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Fault: Byte): Cardinal;
begin
  var M := TSTMachine(User);
  var Next := (Addr + 1) shl 1;
  var Sequential := (M.FPrefetchAddress = Addr) and
    ((Addr >= $400) or (M.FCPU.StatusRegister and $2000 <> 0));
  if Sequential then
    Result := M.FPrefetchWord
  else
    Result := BusRead(User, Addr, Hi, Lo, Cycle, Fault);
  M.FPrefetchAddress := $FFFFFFFF;
  if (Next >= 8) and (Next + 3 < Cardinal(Length(M.FRAM))) then
  begin
    if Sequential then
      M.FPrefetchWord := M.FPrefetchTail
    else
      M.FPrefetchWord := Word(M.FRAM[Next]) shl 8 or M.FRAM[Next + 1];
    M.FPrefetchTail := Word(M.FRAM[Next + 2]) shl 8 or M.FRAM[Next + 3];
    M.FPrefetchAddress := Addr + 1;
  end;
end;

procedure BusWrite(User: Pointer; Addr: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Fault: Byte; Value: Cardinal);
begin
  var M := TSTMachine(User);
  var A := Addr shl 1;
  if (A < 8) or (((A < $800) or (A >= $FF8000)) and (M.FCPU.StatusRegister and $2000 = 0)) then
  begin
    Fault := M68kBusError;
    Exit;
  end;
  if A + 1 < Cardinal(Length(M.FRAM)) then
  begin
    if Hi <> 0 then
      M.FRAM[A] := Byte(Value shr 8);
    if Lo <> 0 then
      M.FRAM[A + 1] := Byte(Value);
    if (Addr >= M.FPrefetchAddress) and (Addr - M.FPrefetchAddress < 2) then
    begin
      // MOVE to -(An) prefetches both words before writing. Other MOVE
      // destinations defer one fetch, or both for memory to absolute long.
      var Op := M.FCPU.InstructionRegister;
      if (Op shr 12 in [1..3]) and (Op and $1C0 <> $100) then
      begin
        if (Op and $1FC0 = $3C0) and (Op and $38 >= $10) and (Op and $3F <> $3C) then
          FlushPrefetch(User)
        else if Addr <> M.FPrefetchAddress then
          M.FPrefetchTail := Word(M.FRAM[A]) shl 8 or M.FRAM[A + 1];
      end;
    end;
    Exit;
  end;
  var Clock := Integer(Cycle) + M.FCycleDebt;
  if (Hi <> 0) and (M.FLine < 200) and (M.FLineCycles = 512) then
  begin
    // GLUE samples sync and resolution during the scanline. A short
    // mode switch can change the number of words fetched by the MMU.
    var Strobe := Clock + 12;
    if (A = $FF820A) and (Value and $200 = 0) and (M.FRegs[$20A] and 2 <> 0) and
      (Strobe >= 358) and (Strobe < 374) then
      Dec(M.FVideoOffset, 2);
    if (A = $FF8260) and (Value and $300 = $200) and (M.FRegs[$260] and 3 = 0) then
    begin
      if (Strobe >= 500) or (Strobe < 16) then
        Inc(M.FVideoOffset, 26);
      if (Strobe >= 146) and (Strobe < 162) then
        Dec(M.FVideoOffset, 106);
    end;
  end;
  if Hi <> 0 then
    M.WriteByte(A, Byte(Value shr 8), Fault);
  // The PSG decodes A1, not A0. In a word write the upper lane wins.
  if (A >= $FF8800) and (A < $FF8900) then
  begin
    if (Hi = 0) and (Lo <> 0) then
      M.WriteByte(A, Byte(Value), Fault);
  end
  else if Lo <> 0 then
    M.WriteByte(A + 1, Byte(Value), Fault);
  // Re-arbitrate before a later instruction lowers the interrupt mask.
  if (A >= $FFFA06) and (A <= $FFFA16) and (M.FCPU.PendingInterrupt = 6) and
    (M.FPending and M.MFPWord($7A13) and (1 shl M.FSource) = 0) then
    Fault := 1;
  if (A >= $FF8240) and (A < $FF8260) then
  begin
    // Palette accesses synchronize with the four-clock ST bus.
    if Clock and 2 <> 0 then
    begin
      M.FBusWait := 2;
      Fault := 1;
    end;
    if (M.FLine < M.FVisibleLines) and (M.FPaletteCount < Length(M.FPaletteWrites)) then
    begin
      var Index := Integer((A - $FF8240) shr 1);
      M.FPaletteWrites[M.FPaletteCount].X := Clock + M.FBusWait - 72;
      M.FPaletteWrites[M.FPaletteCount].Colour := M.FPalette[Index];
      M.FPaletteWrites[M.FPaletteCount].Index := Index;
      Inc(M.FPaletteCount);
    end;
  end;
end;

procedure Acknowledge(User: Pointer);
begin
  var M := TSTMachine(User);
  case M.FIRQ of
    2:
      M.FHBL := False;
    4:
      M.FVBL := False;
    6:
      begin
        M.FPending := M.FPending and not (1 shl M.FSource);
        if M.FRegs[$7A17] and 8 <> 0 then
          M.FService := M.FService or (1 shl M.FSource);
      end;
  end;
  M.FCPU.PendingInterrupt := 0;
end;

constructor TSTMachine.Create(const Firmware: TBytes; RamKiB: Integer; Enhanced: Boolean; MonoMonitor: Boolean);
begin
  inherited Create;
  if ((Length(Firmware) <> $30000) and (Length(Firmware) <> $40000)) or not ((RamKiB = 512) or (RamKiB = 1024)
    or (RamKiB = 2048) or (RamKiB = 4096)) then
    raise EArgumentException.Create('Invalid Atari ST machine configuration');
  FROM := Firmware;
  FROMBase := Cardinal(FROM[8]) shl 24 or Cardinal(FROM[9]) shl 16 or Word(FROM[10]) shl 8 or FROM[11];
  if (FROMBase <> $E00000) and (FROMBase <> $FC0000) then
    raise EArgumentException.Create('Invalid TOS ROM base address');
  FMonoMonitor := MonoMonitor;
  FSTE := Enhanced;
  SetLength(FRAM, RamKiB * 1024);
  FYM := TYM2149F.Create(2000000, 44100);
  FBus.ReadCallback := BusRead;
  FBus.WriteCallback := BusWrite;
  FBus.InterruptAcknowledgeCallback := Acknowledge;
  FBus.UserData := Self;
  Reset;
end;

destructor TSTMachine.Destroy;
begin
  FYM.Free;
  inherited;
end;

// Called between frames. The bus callbacks, ROM and drive are bound by
// the constructor and Mount. RunFrame rebuilds the scanline scratch data.
procedure TSTMachine.TransferState(const Field: TYM2149StateField; Loading: Boolean; Version: Cardinal);
begin
  Field(FRAM[0], Length(FRAM));
  Field(FCPU, SizeOf(FCPU));
  Field(FPrefetchAddress, SizeOf(FPrefetchAddress));
  Field(FPrefetchWord, SizeOf(FPrefetchWord));
  Field(FPrefetchTail, SizeOf(FPrefetchTail));
  Field(FVBL, SizeOf(FVBL));
  Field(FHBL, SizeOf(FHBL));
  Field(FFdcIRQ, SizeOf(FFdcIRQ));
  Field(FRegs, SizeOf(FRegs));
  Field(FPalette, SizeOf(FPalette));

  FYM.SerializeState(Field);
  FYM.SerializeEnvelopePulse(Field);
  Field(FYMIndex, SizeOf(FYMIndex));
  Field(FPortA, SizeOf(FPortA));
  Field(FAudioClock, SizeOf(FAudioClock));
  Field(FSoundPosition, SizeOf(FSoundPosition));
  Field(FSoundPhase, SizeOf(FSoundPhase));
  if Version >= 2 then
    Field(FSoundEnd, SizeOf(FSoundEnd))
  else if Loading then
    FSoundEnd := SoundEndAddress;

  var Count := Integer(Length(FTransfer));
  Field(Count, SizeOf(Count));
  if (Count < 0) or (Count > 1024 * 1024) then
    raise EReadError.Create('Invalid Atari ST DMA buffer');
  if Loading then
    SetLength(FTransfer, Count);
  if Count > 0 then
    Field(FTransfer[0], Count);
  Field(FTrack, SizeOf(FTrack));
  Field(FSector, SizeOf(FSector));
  Field(FData, SizeOf(FData));
  Field(FStatus, SizeOf(FStatus));
  Field(FCommand, SizeOf(FCommand));
  Field(FMode, SizeOf(FMode));
  Field(FTransferPos, SizeOf(FTransferPos));
  Field(FDMABytes, SizeOf(FDMABytes));
  Field(FFIFOCount, SizeOf(FFIFOCount));
  Field(FFIFO, SizeOf(FFIFO));
  Field(FTransferStatus, SizeOf(FTransferStatus));
  Field(FWriting, SizeOf(FWriting));
  Field(FDMA, SizeOf(FDMA));
  Field(FSectorCount, SizeOf(FSectorCount));
  Field(FCylinder, SizeOf(FCylinder));
  Field(FStep, SizeOf(FStep));
  Field(FDelay, SizeOf(FDelay));
  Field(FRotation, SizeOf(FRotation));
  Field(FSpindle, SizeOf(FSpindle));
  Field(FMotorRevolutions, SizeOf(FMotorRevolutions));
  Field(FDiskClocks, SizeOf(FDiskClocks));
  Field(FTypeIStatus, SizeOf(FTypeIStatus));
  Field(FReadCount, SizeOf(FReadCount));

  Field(FTimerPhase, SizeOf(FTimerPhase));
  if Loading and (Version = 1) then
    for var I := 0 to 3 do
      FTimerPhase[I] := Int64(FTimerPhase[I]) * 2673749 div 8021;
  Field(FTimerCount, SizeOf(FTimerCount));
  Field(FPending, SizeOf(FPending));
  Field(FService, SizeOf(FService));
  Field(FIRQ, SizeOf(FIRQ));
  Field(FSource, SizeOf(FSource));
  Field(FCycleDebt, SizeOf(FCycleDebt));
  Field(FBlitX, SizeOf(FBlitX));
  Field(FBlitWidth, SizeOf(FBlitWidth));
  Field(FBlitY, SizeOf(FBlitY));
  Field(FBlitBuffer, SizeOf(FBlitBuffer));

  Field(FKeys, SizeOf(FKeys));
  Field(FKeyIn, SizeOf(FKeyIn));
  Field(FKeyOut, SizeOf(FKeyOut));
  Field(FLastKey, SizeOf(FLastKey));
  Field(FIKCommand, SizeOf(FIKCommand));
  Field(FIKRemaining, SizeOf(FIKRemaining));
  Field(FIKArgs, SizeOf(FIKArgs));
  Field(FMouseButtons, SizeOf(FMouseButtons));
  Field(FJoy, SizeOf(FJoy));
  Field(FMouseTransitions, SizeOf(FMouseTransitions));
  Field(FMouseAction, SizeOf(FMouseAction));
  Field(FAbsoluteMouse, SizeOf(FAbsoluteMouse));
  Field(FMouseBottomOrigin, SizeOf(FMouseBottomOrigin));
  Field(FMouseX, SizeOf(FMouseX));
  Field(FMouseY, SizeOf(FMouseY));
  Field(FMouseMaxX, SizeOf(FMouseMaxX));
  Field(FMouseMaxY, SizeOf(FMouseMaxY));
  Field(FMouseScaleX, SizeOf(FMouseScaleX));
  Field(FMouseScaleY, SizeOf(FMouseScaleY));
  Field(FMouseRemainderX, SizeOf(FMouseRemainderX));
  Field(FMouseRemainderY, SizeOf(FMouseRemainderY));
  Field(FMouseEnabled, SizeOf(FMouseEnabled));
  Field(FJoystickEvents, SizeOf(FJoystickEvents));
  if Version >= 2 then
  begin
    Field(FJoystickDisabled, SizeOf(FJoystickDisabled));
    Field(FThresholdX, SizeOf(FThresholdX));
    Field(FThresholdY, SizeOf(FThresholdY));
  end;
  Field(FFrameRate, SizeOf(FFrameRate));
  Field(FFrame, SizeOf(FFrame));

  if Loading then
    for var I := 0 to 3 do
      if (FTimerPhase[I] < 0) or (FTimerPhase[I] >= 2673749 * 200) or
        (FTimerCount[I] < 0) or (FTimerCount[I] > 256) then
        raise EReadError.Create('Invalid Atari ST MFP state');
  if Loading and ((FSoundPhase >= 44100) or (FSoundPosition > $FFFFFF) or
    (FSoundEnd > $FFFFFF) or (FKeyIn < 0) or (FKeyIn > High(FKeys)) or (FKeyOut < 0) or
    (FKeyOut > High(FKeys)) or (FIKRemaining < 0) or (FIKRemaining > Length(FIKArgs)) or
    (FMouseScaleX <= 0) or (FMouseScaleY <= 0) or (FFIFOCount < 0) or
    (FFIFOCount >= Length(FFIFO)) or (FDMABytes < 0) or (FDMABytes >= 512) or
    (FDMABytes mod 16 <> 0) or (FCylinder < 0) or (FCylinder > 85) or
    (FAudioClock < 0) or (FAudioClock >= 8021247) or (FTransferPos < 0) or
    ((Count > 0) and ((FTransferPos >= Count) or (FDisk = nil)))) then
    raise EReadError.Create('Invalid Atari ST device state');
end;

procedure TSTMachine.Reset;
begin
  FillChar(FRAM[0], Length(FRAM), 0);
  FillChar(FRegs, SizeOf(FRegs), 0);
  FillChar(FPalette, SizeOf(FPalette), 0);
  FillChar(FTimerPhase, SizeOf(FTimerPhase), 0);
  FillChar(FTimerCount, SizeOf(FTimerCount), 0);
  FCPU := Default(TM68kState);
  FYM.Reset;
  Clown68000Reset(FCPU, FBus);
  FPrefetchAddress := $FFFFFFFF;
  FRegs[$201] := 0;
  FPortA := $FF;
  FPending := 0;
  FService := 0;
  FKeyIn := 0;
  FKeyOut := 0;
  FIKRemaining := 0;
  ResetMouse;
  FJoystickEvents := True;
  FJoystickDisabled := False;
  FMouseButtons := 0;
  FJoy := 0;
  FTransfer := nil;
  FDMABytes := 0;
  FFIFOCount := 0;
  FYMIndex := 0;
  FCommand := 0;
  FData := 0;
  FSectorCount := 0;
  FTransferPos := 0;
  FTransferStatus := 0;
  FWriting := False;
  FDiskClocks := 0;
  FAudioClock := 0;
  FLastKey := 0;
  FTypeIStatus := True;
  FSpindle := 0;
  FMotorRevolutions := 0;
  FRotation := 0;
  FLine := 0;
  FIRQ := 0;
  FSource := 0;
  FBlitX := 0;
  FBlitWidth := 0;
  FBlitY := 0;
  FBlitBuffer := 0;
  FDelay := 0;
  FBase := 0;
  FDMA := 0;
  FMode := 0;
  FStatus := 0;
  FTrack := 0;
  FSector := 1;
  FCylinder := 0;
  FStep := 1;
  FFdcIRQ := False;
  FVBL := False;
  FHBL := False;
  FFrame := 0;
  FReadCount := 0;
  FDiskInstructions := 0;
  FRangeCount := 0;
  FCycleDebt := 0;
  FSoundPhase := 0;
  FSoundPosition := 0;
  FSoundEnd := 0;
end;

procedure TSTMachine.Mount(Disk: TSTDisk);
begin
  FDisk := Disk;
  FTransfer := nil;
  FDelay := 0;
  FStatus := 0;
  FFdcIRQ := False;
end;

function TSTMachine.MFPWord(Offset: Integer): Word;
begin
  Result := Word(FRegs[Offset]) shl 8 or FRegs[Offset + 2];
end;

procedure TSTMachine.RaiseMFP(Source: Integer);
begin
  FPending := FPending or (MFPWord($7A07) and (1 shl Source));
end;

procedure TSTMachine.Queue(V: Byte);
begin
  var Next := (FKeyIn + 1) and 255;
  if Next = FKeyOut then
    Exit;
  FKeys[FKeyIn] := V;
  FKeyIn := Next;
  if FRegs[$7C00] and $80 <> 0 then
    RaiseMFP(6);
end;

procedure TSTMachine.Key(Scan: Byte; Down: Boolean);
begin
  if Scan = 0 then
    Exit;
  if not Down then
    Scan := Scan or $80;
  Queue(Scan);
end;

procedure TSTMachine.ResetMouse;
begin
  FMouseEnabled := True;
  FAbsoluteMouse := False;
  FMouseBottomOrigin := False;
  FMouseX := 0;
  FMouseY := 0;
  FMouseMaxX := 0;
  FMouseMaxY := 0;
  FThresholdX := 1;
  FThresholdY := 1;
  FMouseScaleX := 1;
  FMouseScaleY := 1;
  FMouseRemainderX := 0;
  FMouseRemainderY := 0;
  FMouseTransitions := 0;
  FMouseAction := 0;
end;

procedure TSTMachine.SendMousePosition;
begin
  Queue($F7);
  Queue(FMouseTransitions);
  Queue(Byte(FMouseX shr 8));
  Queue(Byte(FMouseX));
  Queue(Byte(FMouseY shr 8));
  Queue(Byte(FMouseY));
  FMouseTransitions := 0;
end;

procedure TSTMachine.Mouse(DX, DY: Integer; Buttons: Byte);

  procedure MoveAxis(Delta, Scale, Limit: Integer; var Position, Remainder: Integer);
  begin
    Inc(Remainder, Delta);
    Position := EnsureRange(Position + Remainder div Scale, 0, Limit);
    Remainder := Remainder mod Scale;
  end;

begin
  var Changed := FMouseButtons xor Buttons;
  if FMouseEnabled and ((DX <> 0) or (DY <> 0) or (Changed <> 0)) then
  begin
    if FMouseAction and 4 <> 0 then
    begin
      if Changed and 1 <> 0 then
        Key($74, Buttons and 1 <> 0);
      if Changed and 2 <> 0 then
        Key($75, Buttons and 2 <> 0);
    end;
    if FMouseBottomOrigin then
      DY := -DY;
    if FAbsoluteMouse then
    begin
      MoveAxis(DX, FMouseScaleX, FMouseMaxX, FMouseX, FMouseRemainderX);
      MoveAxis(DY, FMouseScaleY, FMouseMaxY, FMouseY, FMouseRemainderY);
      var Down := Changed and Buttons;
      var Up := Changed and FMouseButtons;
      FMouseTransitions := FMouseTransitions or ((Down and 1) shl 2) or ((Down and 2) shr 1)
        or ((Up and 1) shl 3) or (Up and 2);
      if ((Down <> 0) and (FMouseAction and 1 <> 0)) or ((Up <> 0) and (FMouseAction and 2 <> 0)) then
        SendMousePosition;
    end
    else
    begin
      // Each relative packet has signed byte deltas. Keep sub-threshold
      // movement until a button or axis triggers the next packet.
      DX := EnsureRange(Int64(DX) + FMouseRemainderX, -32768, 32767);
      DY := EnsureRange(Int64(DY) + FMouseRemainderY, -32768, 32767);
      while (Changed <> 0) or ((DX <> 0) and (Abs(DX) >= FThresholdX)) or
        ((DY <> 0) and (Abs(DY) >= FThresholdY)) do
      begin
        if ((FKeyOut - FKeyIn - 1) and 255) < 3 then
          Break;
        var X := EnsureRange(DX, -128, 127);
        var Y := EnsureRange(DY, -128, 127);
        Queue($F8 or ((Buttons and 1) shl 1) or ((Buttons shr 1) and 1));
        Queue(Byte(X));
        Queue(Byte(Y));
        Dec(DX, X);
        Dec(DY, Y);
        Changed := 0;
      end;
      FMouseRemainderX := DX;
      FMouseRemainderY := DY;
    end;
  end;
  FMouseButtons := Buttons;
end;

procedure TSTMachine.Joystick(Value: Byte);
begin
  if FJoystickEvents and (FJoy <> Value) then
  begin
    Queue($FF);
    Queue(Value);
  end;
  FJoy := Value;
end;

procedure TSTMachine.IKReport(Command: Byte);
begin
  if ((FKeyOut - FKeyIn - 1) and 255) < 8 then
    Exit;
  var Packet: array[0..7] of Byte;
  FillChar(Packet, SizeOf(Packet), 0);
  Packet[0] := $F6;
  case Command of
    $87:
      begin
        Packet[1] := $07;
        Packet[2] := FMouseAction;
      end;
    $88..$8A:
      if FAbsoluteMouse then
      begin
        Packet[1] := $09;
        Packet[2] := Byte(FMouseMaxX shr 8);
        Packet[3] := Byte(FMouseMaxX);
        Packet[4] := Byte(FMouseMaxY shr 8);
        Packet[5] := Byte(FMouseMaxY);
      end
      else
        Packet[1] := $08;
    $8B:
      begin
        Packet[1] := $0B;
        Packet[2] := FThresholdX;
        Packet[3] := FThresholdY;
      end;
    $8C:
      begin
        Packet[1] := $0C;
        Packet[2] := Byte(FMouseScaleX);
        Packet[3] := Byte(FMouseScaleY);
      end;
    $8F, $90:
      if FMouseBottomOrigin then
        Packet[1] := $0F
      else
        Packet[1] := $10;
    $92:
      if not FMouseEnabled then
        Packet[1] := $12;
    $94, $95, $99:
      if FJoystickEvents then
        Packet[1] := $14
      else
        Packet[1] := $15;
    $9A:
      if FJoystickDisabled then
        Packet[1] := $1A;
  end;
  for var B in Packet do
    Queue(B);
end;

procedure TSTMachine.IKCommand(V: Byte);
begin
  if FIKRemaining > 0 then
  begin
    Dec(FIKRemaining);
    FIKArgs[FIKRemaining] := V;
    if FIKRemaining = 0 then
      case FIKCommand of
        $07:
          FMouseAction := V;
        $09:
          begin
            FMouseEnabled := True;
            FAbsoluteMouse := True;
            FMouseMaxX := Word(FIKArgs[3]) shl 8 or FIKArgs[2];
            FMouseMaxY := Word(FIKArgs[1]) shl 8 or FIKArgs[0];
            FMouseX := 0;
            FMouseY := 0;
            FMouseRemainderX := 0;
            FMouseRemainderY := 0;
            FMouseTransitions := 0;
          end;
        $0B:
          begin
            FThresholdX := FIKArgs[1];
            FThresholdY := FIKArgs[0];
          end;
        $0C:
          begin
            FMouseScaleX := Max(1, Integer(FIKArgs[1]));
            FMouseScaleY := Max(1, Integer(FIKArgs[0]));
            FMouseRemainderX := 0;
            FMouseRemainderY := 0;
          end;
        $0E:
          begin
            FMouseX := Min(Integer(Word(FIKArgs[3]) shl 8 or FIKArgs[2]), FMouseMaxX);
            FMouseY := Min(Integer(Word(FIKArgs[1]) shl 8 or FIKArgs[0]), FMouseMaxY);
            FMouseRemainderX := 0;
            FMouseRemainderY := 0;
          end;
        $80:
          if V = 1 then
          begin
            ResetMouse;
            FJoystickEvents := True;
            FJoystickDisabled := False;
            Queue($F1);
          end;
      end;
    Exit;
  end;
  FIKCommand := V;
  case V of
    $07, $17, $80:
      FIKRemaining := 1;
    $08:
      begin
        FMouseEnabled := True;
        FAbsoluteMouse := False;
        FMouseRemainderX := 0;
        FMouseRemainderY := 0;
      end;
    $09:
      FIKRemaining := 4;
    $0A..$0C:
      FIKRemaining := 2;
    $0D:
      if FMouseEnabled and FAbsoluteMouse then
        SendMousePosition;
    $0E:
      FIKRemaining := 5;
    $0F:
      FMouseBottomOrigin := True;
    $10:
      FMouseBottomOrigin := False;
    $12:
      FMouseEnabled := False;
    $14, $15, $1A:
      begin
        FJoystickEvents := V = $14;
        FJoystickDisabled := V = $1A;
      end;
    $87..$8C, $8F, $90, $92, $94, $95, $99, $9A:
      IKReport(V);
    $16:
      begin
        Queue($FD);
        Queue(0);
        Queue(FJoy);
      end;
    $19, $1B:
      FIKRemaining := 6;
    $1C:
      begin
        Queue($FC);
        for var I := 1 to 6 do
          Queue(1);
      end;
  end;
end;

const
  RevolutionLines = 3130; // 300 RPM at the PAL scanline rate.

function TSTMachine.FDCStatus: Byte;
begin
  Result := FStatus;
  if FMotorRevolutions > 0 then
    Result := Result or $80;
  if not FTypeIStatus then
    Exit;
  Result := Result and not $66;
  if (FPortA and 2 = 0) and (FCylinder = 0) then
    Result := Result or 4;
  if (FDisk = nil) or (FPortA and 2 <> 0) or FDisk.WriteProtected then
    Result := Result or $40;
  if (FDisk <> nil) and (FPortA and 2 = 0) and (FMotorRevolutions > 0) then
  begin
    Result := Result or $20;
    if FSpindle < 48 then
      Result := Result or 2;
  end;
end;

procedure TSTMachine.ClockSpindle;
begin
  if FMotorRevolutions = 0 then
    Exit;
  Inc(FSpindle);
  if FSpindle < RevolutionLines then
    Exit;
  FSpindle := 0;
  if (FCommand = $D4) and (FDisk <> nil) and (FPortA and 2 = 0) and not FFdcIRQ then
  begin
    FFdcIRQ := True;
    RaiseMFP(7);
  end;
  if (FStatus and 1 = 0) and (FCommand <> $D4) then
    Dec(FMotorRevolutions);
end;

procedure TSTMachine.ScheduleSector;
begin
  var Op := FCommand shr 4;
  if not (Op in [8..12]) then
    Exit;
  FRotation := -1;
  var Delay := RevolutionLines * 5;
  if (FDisk <> nil) and (FPortA and 2 = 0) then
  begin
    var List := FDisk.Sectors(FCylinder, (not FPortA) and 1);
    var Phase := (FSpindle + FDelay) mod RevolutionLines;
    for var I := 0 to High(List) do
      if (Op = 12) or ((List[I].C = FTrack) and (List[I].R = FSector)) then
      begin
        var Distance := (Integer(List[I].Rotation) * RevolutionLines div 65536 - Phase + RevolutionLines) mod RevolutionLines;
        if Distance < Delay then
        begin
          FRotation := I;
          Delay := Distance;
        end;
      end;
  end;
  Inc(FDelay, Delay);
end;

procedure TSTMachine.Command(V: Byte);
const
  StepTicks: array[0..3] of Integer = (94, 188, 31, 47); // 6, 12, 2 and 3 ms.
begin
  if (FStatus and 1 <> 0) and (V and $F0 <> $D0) then
    Exit;
  FTransfer := nil;
  FCommand := V;
  // An interrupted transfer retains its status layout until the next command.
  if (V shr 4 <> $D) or (FStatus and 1 = 0) then
    FTypeIStatus := (V < $80) or (V shr 4 = $D);
  FFdcIRQ := False;
  if V and $F0 = $D0 then
  begin
    if FStatus and 1 = 0 then
      FStatus := 0
    else
      FStatus := FStatus and $FE;
    FDelay := 0;
    if V and 8 <> 0 then
    begin
      FFdcIRQ := True;
      RaiseMFP(7);
    end;
    Exit;
  end;
  FStatus := 1;
  FDelay := 1;
  if V and $80 = 0 then
  begin
    var Steps := 1;
    // With no drive selected (or absent B) TR00 never asserts. A WD1772
    // RESTORE exhausts all 255 step pulses before reporting seek error.
    if (V shr 4 = 0) and (FPortA and 2 <> 0) then
      Steps := 255
    else if V shr 4 = 0 then
      Steps := Max(1, FCylinder)
    else if V shr 4 = 1 then
      Steps := Max(1, Abs(Integer(FData) - FTrack));
    FDelay := Steps * StepTicks[V and 3];
  end;
  if V and 4 <> 0 then
    Inc(FDelay, 235);
  if V shr 4 = $E then
  begin
    // READ TRACK waits for the selected drive's index pulse.
    if (FDisk = nil) or (FPortA and 2 <> 0) then
      FDelay := 0
    else
      FDelay := RevolutionLines - FSpindle;
  end;
  if (FMotorRevolutions = 0) and (V and 8 = 0) and (FPortA and 2 = 0) and (FDisk <> nil) then
    Inc(FDelay, 6 * RevolutionLines);
  FMotorRevolutions := 9;
  ScheduleSector;
end;

procedure TSTMachine.CompleteFDC;
begin
  FStatus := 0;
  var Op := FCommand shr 4;
  if Op < 8 then
  begin
    if FPortA and 2 <> 0 then
    begin
      EndCommand($10);
      Exit;
    end;
    case Op of
      0:
        begin
          FTrack := 0;
          FCylinder := 0;
        end;
      1:
        begin
          FCylinder := EnsureRange(FCylinder + Integer(FData) - FTrack, 0, 85);
          FTrack := FData;
        end;
      2..7:
        begin
          if Op in [4, 5] then
            FStep := 1
          else if Op in [6, 7] then
            FStep := -1;
          FCylinder := EnsureRange(FCylinder + FStep, 0, 85);
          if Odd(Op) then
            FTrack := Byte(FTrack + FStep);
        end;
    end;
    if FCylinder = 0 then
      FStatus := 4;
    if (FDisk <> nil) and FDisk.WriteProtected then
      FStatus := FStatus or $40;
  end
  else if (FDisk = nil) or (FPortA and 2 <> 0) then
    FStatus := $10
  else if Op in [8, 9, 10, 11, 12, 14] then
  begin
    var Side := (not FPortA) and 1;
    var Sector: TSTSector;
    FWriting := Op in [10, 11];
    if FWriting and FDisk.WriteProtected then
      FStatus := $40
    else if Op = 14 then
      FTransfer := FDisk.TrackBytes(FCylinder, Side, True)
    else if (FRotation >= 0) and (FRotation < Length(FDisk.Sectors(FCylinder, Side))) then
    begin
      Sector := FDisk.Sectors(FCylinder, Side)[FRotation];
      if Op = 12 then
      begin
        FTransfer := [Sector.C, Sector.H, Sector.R, Sector.N, Byte(Sector.IDCRC shr 8), Byte(Sector.IDCRC)];
        FSector := Sector.C;
      end
      else
      begin
        if FWriting then
          SetLength(FTransfer, Length(Sector.Data))
        else
          FTransfer := Sector.Data;
        if not FWriting then
          FStatus := Sector.Status;
      end;
    end;
    if Length(FTransfer) > 0 then
    begin
      FTransferPos := 0;
      FTransferStatus := FStatus;
      FStatus := 1;
      Exit;
    end;
    if FStatus = 0 then
      FStatus := $10;
  end
  else
    FStatus := $40;
  EndCommand(FStatus);
end;

procedure TSTMachine.EndCommand(Status: Byte);
begin
  FStatus := Status;
  FFdcIRQ := True;
  RaiseMFP(7);
end;

procedure TSTMachine.TransferDMA;

  procedure AdvanceDMA;
  begin
    FDMA := (FDMA + SizeOf(FFIFO)) and $3FFFFE;
    Inc(FDMABytes, SizeOf(FFIFO));
    if FDMABytes = 512 then
    begin
      FDMABytes := 0;
      Dec(FSectorCount);
    end;
  end;

begin
  // Two bytes arrive in 64 us. Only a complete 16-byte FIFO reaches the RAM bus.
  var Count := Min(2, Length(FTransfer) - FTransferPos);
  for var I := 1 to Count do
  begin
    if FWriting then
    begin
      if (FMode and $180 = $180) and (FFIFOCount = 0) and (FSectorCount > 0) and
        (FDMA + SizeOf(FFIFO) <= Cardinal(Length(FRAM))) then
      begin
        Move(FRAM[FDMA], FFIFO[0], SizeOf(FFIFO));
        FFIFOCount := SizeOf(FFIFO);
        AdvanceDMA;
      end;
      if (FMode and $180 = $180) and (FFIFOCount > 0) then
      begin
        FData := FFIFO[SizeOf(FFIFO) - FFIFOCount];
        Dec(FFIFOCount);
      end
      else
      begin
        FData := 0;
        FTransferStatus := FTransferStatus or 4;
      end;
      FTransfer[FTransferPos] := FData;
    end
    else
    begin
      FData := FTransfer[FTransferPos];
      if (FMode and $180 = $80) and (FSectorCount > 0) then
      begin
        FFIFO[FFIFOCount] := FData;
        Inc(FFIFOCount);
        if FFIFOCount = SizeOf(FFIFO) then
        begin
          if FDMA + SizeOf(FFIFO) <= Cardinal(Length(FRAM)) then
            Move(FFIFO[0], FRAM[FDMA], SizeOf(FFIFO));
          FFIFOCount := 0;
          AdvanceDMA;
        end;
      end;
    end;
    Inc(FTransferPos);
  end;
  if FTransferPos < Length(FTransfer) then
    Exit;
  if FWriting then
  begin
    if not FDisk.WriteSector(FCylinder, (not FPortA) and 1, FSector, FTransfer) then
      FTransferStatus := FTransferStatus or $10;
  end
  else
  begin
    Inc(FReadCount);
    if FTraceDisk and (FDMA >= Cardinal(FTransferPos)) then
    begin
      var Slot := FRangeCount mod Length(FDMARanges);
      FDMARanges[Slot].Start := FDMA - Cardinal(FTransferPos);
      FDMARanges[Slot].Limit := FDMA;
      Inc(FRangeCount);
    end;
  end;
  FTransfer := nil;
  if (FCommand shr 4 in [9, 11]) and (FTransferStatus = 0) then
  begin
    Inc(FSector);
    FDelay := 1;
    ScheduleSector;
  end
  else
    EndCommand(FTransferStatus);
end;

function TSTMachine.ScreenAddress: Cardinal;
begin
  Result := Cardinal(FRegs[$201]) shl 16 or Word(FRegs[$203]) shl 8 or FRegs[$20D];
end;

function TSTMachine.VideoPitch: Integer;
begin
  var Planes := 4;
  case FRegs[$260] and 3 of
    1:
      Planes := 2;
    2:
      Planes := 1;
  end;
  if Planes = 1 then
    Result := 80
  else
    Result := 160;
  Inc(Result, 2 * FRegs[$20F]);
  if FRegs[$265] and 15 <> 0 then
    Inc(Result, 2 * Planes);
end;

function TSTMachine.ReadByte(A: Cardinal; var Fault: Byte; Cycle: Cardinal): Byte;
begin
  Result := $FF;
  if A < Cardinal(Length(FRAM)) then
    Exit(FRAM[A]);
  if A < $400000 then
    Exit;
  if (A >= $FA0000) and (A < $FC0000) then
    Exit;
  if A < $FF8000 then
  begin
    Fault := M68kBusError;
    Exit;
  end;
  var P := A - $FF8000;
  if (P >= $7A00) and (P <= $7A2E) and not Odd(P) then
    Exit($FF);
  if (P >= $800) and (P < $900) then
    P := $800 or (P and 3);
  case P of
    0, 1, $200..$204, $206, $208, $20A..$20E, $240..$25F, $260, $261:
      Result := FRegs[P];
    $205, $207, $209:
      begin
        var BytesPerLine := 160;
        if FVisibleLines = 400 then
          BytesPerLine := 80;
        var Pitch := VideoPitch;
        var Horizontal := 0;
        if FLine < FVisibleLines then
          Horizontal := 2 * EnsureRange((Integer(Cycle) - FLineCycles div 8) div 4, 0, BytesPerLine div 2);
      // The MMU reloads its address at vertical blank, before the next
      // visible scanline. A VBL handler can already read the new base.
        var Pos := FBase;
        if FLine < FVBlankLine then
          Inc(Pos, Min(FVisibleLines, FLine) * Pitch + Horizontal + FVideoOffset);
        Result := Byte(Pos shr (($209 - P) * 4));
      end;
    $604:
      Result := 0;
    $605:
      if FMode and $10 <> 0 then
        Result := FSectorCount
      else if FMode and 8 <> 0 then
        Result := $FF
      else
        case (FMode shr 1) and 3 of
          0:
            begin
              Result := FDCStatus;
              FFdcIRQ := False;
            end;
          1:
            Result := FTrack;
          2:
            Result := FSector;
          3:
            Result := FData;
        end;
    $606:
      Result := 0;
    $607:
      Result := 1 or (Ord(FSectorCount <> 0) shl 1);
    $609, $60B, $60D:
      Result := Byte(FDMA shr (($60D - P) * 4));
    $800:
      if FYMIndex = 14 then
        Result := FPortA
      else
        Result := FYM.ReadData;
    $801..$803:
      Result := $FF;
    $7A01:
      begin
        Result := $FF;
        if FFdcIRQ then
          Result := Result and $DF;
        if (FKeyIn <> FKeyOut) and (FRegs[$7C00] and $80 <> 0) then
          Result := Result and $EF;
        if FMonoMonitor xor (FRegs[$901] and 1 <> 0) then
          Result := Result and $7F;
        if FSTE and (FRegs[$A3C] and $80 = 0) then
          Result := Result and $F7;
        var Outputs := FRegs[$7A05];
        Result := (Result and not Outputs) or (FRegs[P] and Outputs);
      end;
    $7A0B:
      Result := Byte(FPending shr 8);
    $7A0D:
      Result := Byte(FPending);
    $7A0F:
      Result := Byte(FService shr 8);
    $7A11:
      Result := Byte(FService);
    $7A2D:
      Result := FRegs[P] or $80; // USART transmit buffer empty.
      $7A1F, $7A21, $7A23, $7A25:
      Result := Byte(FTimerCount[(P - $7A1F) div 2]);
    $7A03..$7A0A, $7A12..$7A1E, $7A27..$7A2C, $7A2E, $7A2F:
      Result := FRegs[P];
    $7C00:
      Result := 2 or Ord(FKeyIn <> FKeyOut) or
        (Ord((FKeyIn <> FKeyOut) and (FRegs[P] and $80 <> 0)) shl 7);
    $7C02:
      begin
        if FKeyIn <> FKeyOut then
        begin
          FLastKey := FKeys[FKeyOut];
          FKeyOut := (FKeyOut + 1) and 255;
          if FKeyIn <> FKeyOut then
            RaiseMFP(6);
        end;
        Result := FLastKey;
      end;
    // The shifter decodes the complete $FF8240..$FF827F window.
      $262..$264, $266..$27F:
      Result := $FF;
    $20F, $265:
      if FSTE then
        Result := FRegs[P]
      else
        Result := $FF;
    // The Mega ST clock probe must see an open bus on machines without RTC.
        $7C20..$7C3F:
      Result := $FF;
    $7C04:
      Result := 2;
    $7C01, $7C03, $7C05..$7C07:
      Result := $FF;
    $A00..$A3D:
      if FSTE then
        Result := FRegs[P]
      else
        Fault := M68kBusError;
    $608, $60A, $60C, $60E, $60F, $902, $904, $906, $908, $90A, $90C, $90E, $910, $912, $914..$91F:
      if not FSTE then
        Fault := M68kBusError;
    $900, $901, $903, $905, $907, $90F, $911, $913, $920..$925:
      if FSTE then
        Result := FRegs[P]
      else
        Fault := M68kBusError;
    $909, $90B, $90D:
      if FSTE then
        Result := Byte(FSoundPosition shr (($90D - P) * 4))
      else
        Fault := M68kBusError;
  else
    Fault := M68kBusError;
  end;
end;

procedure TSTMachine.WriteByte(A: Cardinal; V: Byte; var Fault: Byte);
begin
  if A < $400000 then
    Exit;
  if A < $FF8000 then
  begin
    Fault := M68kBusError;
    Exit;
  end;
  var P := A - $FF8000;
  if (P >= $7A00) and (P <= $7A2E) and not Odd(P) then
    Exit;
  if (P >= $800) and (P < $900) then
    P := $800 or (P and 3);
  case P of
    0, 1, $20A, $260:
      FRegs[P] := V;
    $201, $203:
      begin
        if P = $201 then
          V := V and $3F;
        FRegs[P] := V;
        FRegs[$20D] := 0;
      end;
    $200, $202, $204..$209, $20B, $20C, $20E, $261..$264, $266..$27F:
      ;
    $20F:
      if FSTE then
        FRegs[P] := V;
    $265:
      if FSTE then
        FRegs[P] := V and 15;
    $20D:
      if FSTE then
        FRegs[P] := V and $FE;
    $240..$25F:
      begin
        if not FSTE then
          V := V and $77;
        if not Odd(P) then
          V := V and $0F;
        FRegs[P] := V;
        FPalette[(P - $240) div 2] := Word(FRegs[P and $FFFE]) shl 8 or FRegs[P or 1];
      end;
    $604:
      ;
    $605:
      if FMode and $10 <> 0 then
      begin
        FSectorCount := V;
        FDMABytes := 0;
      end
      else if FMode and 8 <> 0 then
      begin
        FFdcIRQ := False;
      end
      else
        case (FMode shr 1) and 3 of
          0:
            Command(V);
          1:
            FTrack := V;
          2:
            FSector := V;
          3:
            FData := V;
        end;
    $606:
      begin
        if (FMode shr 8 xor V) and 1 <> 0 then
        begin
          FSectorCount := 0;
          FDMABytes := 0;
          FFIFOCount := 0;
        end;
        FMode := Word(V) shl 8 or (FMode and $FF);
      end;
    $607:
      FMode := (FMode and $FF00) or V;
    $609, $60B, $60D:
      begin
        if P = $60D then
          V := V and $FE;
        var Shift := ($60D - P) * 4;
        var Address := (FDMA and not (Cardinal($FF) shl Shift)) or (Cardinal(V) shl Shift);
      // On the original ST a falling top bit clocks the next byte counter.
        if not FSTE then
          if (FDMA and not Address and $80) <> 0 then
            Inc(Address, $100)
          else if (FDMA and not Address and $8000) <> 0 then
            Inc(Address, $10000);
        FDMA := Address and $3FFFFE;
      end;
    $800:
      begin
        FYMIndex := V;
        FYM.WriteAddress(V);
      end;
    $802:
      begin
        FYM.WriteData(V);
        if FYMIndex = 14 then
          FPortA := V;
      end;
    $801, $803:
      ;
    $7A07, $7A09:
      begin
        FRegs[P] := V;
        FPending := FPending and MFPWord($7A07);
      end;
    $7A0B:
      FPending := FPending and ((Word(V) shl 8) or $FF);
    $7A0D:
      FPending := FPending and ($FF00 or V);
    $7A0F:
      FService := FService and ((Word(V) shl 8) or $FF);
    $7A11:
      FService := FService and ($FF00 or V);
    $7A1F, $7A21, $7A23, $7A25:
      begin
        FRegs[P] := V;
        var I := (P - $7A1F) div 2;
      // While counting, only the reload latch changes (MC68901 TDR).
        if TimerMode(I) = 0 then
          if V = 0 then
            FTimerCount[I] := 256
          else
            FTimerCount[I] := V;
      end;
    $7A17:
      begin
        if V and 8 = 0 then
          FService := 0;
        FRegs[P] := V;
      end;
    $7A01..$7A06, $7A13..$7A16, $7A18..$7A1E, $7A27..$7A2F:
      FRegs[P] := V;
    $7C00:
      FRegs[P] := V;
    $7C02:
      IKCommand(V);
    $7C01, $7C03..$7C07, $7C20..$7C3F:
      ;
    $A00..$A3D:
      if FSTE then
      begin
        if ((P = $A21) or (P = $A23) or (P = $A27) or (P = $A2F) or (P = $A31) or (P = $A35)) then
          V := V and $FE;
        if P = $A3A then
          V := V and 3;
        if P = $A3B then
          V := V and 15;
        if P = $A3D then
          V := V and $CF;
        FRegs[P] := V;
        if (P = $A3C) and (V and $80 <> 0) then
        begin
          if (FRegs[$7A05] and 8 = 0) and (FRegs[$7A03] and 8 <> 0) then
            RaiseMFP(3);
          FBlitWidth := Word(FRegs[$A36]) shl 8 or FRegs[$A37];
          if FBlitWidth = 0 then
            FBlitWidth := 65536;
          FBlitX := FBlitWidth;
          FBlitY := Word(FRegs[$A38]) shl 8 or FRegs[$A39];
          if FBlitY = 0 then
            FBlitY := 65536;
          FBlitBuffer := 0;
        end;
      end
      else
        Fault := M68kBusError;
    $608, $60A, $60C, $60E, $60F, $902, $904, $906, $908..$90E, $910, $912, $914..$91F:
      if not FSTE then
        Fault := M68kBusError;
    $900, $903, $905, $907, $90F, $911, $913, $920..$925:
      if FSTE then
      begin
        if P = $921 then
          V := V and $8F;
        if (P = $903) or (P = $90F) then
          V := V and $3F;
        if (P = $907) or (P = $913) then
          V := V and $FE;
        FRegs[P] := V;
      end
      else
        Fault := M68kBusError;
    $901:
      if FSTE then
      begin
        var Change := (FRegs[P] xor V) and 1;
        FRegs[P] := V and 3;
        if Change <> 0 then
          if V and 1 <> 0 then
          begin
            FSoundPhase := 0;
            StartSoundFrame;
          end
          else
            SoundEdge(False);
      end
      else
        Fault := M68kBusError;
  else
    Fault := M68kBusError;
  end;
end;

function TSTMachine.TimerMode(I: Integer): Integer;
begin
  case I of
    0:
      Result := FRegs[$7A19] and 15;
    1:
      Result := FRegs[$7A1B] and 15;
    2:
      Result := (FRegs[$7A1D] shr 4) and 7;
  else
    Result := FRegs[$7A1D] and 7;
  end;
end;

procedure TSTMachine.UpdateTimers;
const
  Divisors: array[0..7] of Integer = (0, 4, 10, 16, 50, 64, 100, 200);
  Sources: array[0..3] of Integer = (13, 8, 5, 4);
begin
  for var I := 0 to 3 do
  begin
    var Mode := TimerMode(I);
    if Mode = 0 then
      Continue;
    var Ticks := 0;
    if (Mode = 8) and (I = 0) then
      Continue; // TAI is clocked by XSINT.
    if Mode = 8 then
      Ticks := Ord((I = 1) and (FLine < FVisibleLines))
    else if (Mode and 7) <> 0 then
    begin
      // Exact ratio of 2.457600 MHz MFP to the 8.021247 MHz PAL CPU.
      var Period := 2673749 * Divisors[Mode and 7];
      Inc(FTimerPhase[I], FLineCycles * 819200);
      Ticks := FTimerPhase[I] div Period;
      FTimerPhase[I] := FTimerPhase[I] mod Period;
    end;
    Dec(FTimerCount[I], Ticks);
    while FTimerCount[I] <= 0 do
    begin
      var Reload := Integer(FRegs[$7A1F + I * 2]);
      if Reload = 0 then
        Reload := 256;
      Inc(FTimerCount[I], Reload);
      RaiseMFP(Sources[I]);
    end;
  end;
end;

procedure TSTMachine.Interrupts;
begin
  FIRQ := 0;
  if FHBL then
    FIRQ := 2;
  if FVBL then
    FIRQ := 4;
  var Requests := FPending and MFPWord($7A13);
  for var I := 15 downto 0 do
  begin
    if FService and (1 shl I) <> 0 then
      Break;
    if Requests and (1 shl I) <> 0 then
    begin
      FIRQ := 6;
      FSource := I;
      Break;
    end;
  end;
  Clown68000Interrupt(FCPU, FIRQ);
end;

procedure TSTMachine.RenderLine(Y: Integer; var Pixels: TArray<TAlphaColor>; Width: Integer);

  function Channel(V: Word): Cardinal;
  begin
    V := V and 15;
    if FSTE then
      Result := ((V and 7) * 2 + (V shr 3)) * 17
    else
      Result := (V and 7) * 255 div 7;
  end;

begin
  var Planes := 4;
  if Width = 640 then
    Planes := 2;
  if (FRegs[$260] and 3) = 2 then
    Planes := 1;
  var Scroll := FRegs[$265] and 15;
  var Address := FBase + Cardinal(Y * VideoPitch);
  var Colours: array[0..15] of Cardinal;
  for var I := 0 to 15 do
  begin
    var P := FLinePalette[I];
    Colours[I] := $FF000000 or Channel(P shr 8) shl 16 or Channel(P shr 4) shl 8 or Channel(P);
  end;
  if Planes = 1 then
  begin
    Colours[0] := $FF000000;
    Colours[1] := $FFFFFFFF;
    if FPalette[0] and 1 <> 0 then
    begin
      Colours[0] := $FFFFFFFF;
      Colours[1] := $FF000000;
    end;
  end;
  // Spectrum 512 streams three successive palettes with MOVE.L. The
  // last bank of the previous row supplies the left edge. Odd entries
  // latch one bus access later than the even entries of the same word pair.
  if (Width = 320) and (FPaletteCount = 48) and
    (FPaletteWrites[16].X - FPaletteWrites[0].X = 160) and
    (FPaletteWrites[32].X - FPaletteWrites[16].X = 160) then
    for var I := 0 to FPaletteCount - 1 do
      FPaletteWrites[I].X := (I div 2) * 20 + 1 + 4 * (I and 1);
  var Change := 0;
  for var Group := 0 to Width div 16 - 1 + Ord(Scroll <> 0) do
  begin
    var Bits: array[0..3] of Word;
    for var Plane := 0 to Planes - 1 do
    begin
      Bits[Plane] := 0;
      if Address + 1 < Cardinal(Length(FRAM)) then
        Bits[Plane] := Word(FRAM[Address]) shl 8 or FRAM[Address + 1];
      Inc(Address, 2);
    end;
    for var X := 0 to 15 do
    begin
      var Index := 0;
      for var Plane := 0 to Planes - 1 do
        Index := Index or (((Bits[Plane] shr (15 - X)) and 1) shl Plane);
      var Col := Group * 16 + X - Integer(Scroll);
      while (Change < FPaletteCount) and (FPaletteWrites[Change].X * Width <= Col * 320) do
      begin
        var P := FPaletteWrites[Change].Colour;
        if Planes <> 1 then
          Colours[FPaletteWrites[Change].Index] := $FF000000 or Channel(P shr 8) shl 16 or Channel(P shr 4) shl 8 or Channel(P);
        Inc(Change);
      end;
      if (Col >= 0) and (Col < Width) then
        Pixels[Y * Width + Col] := Colours[Index];
    end;
  end;
end;

procedure TSTMachine.Blit;

  function Reg(P: Integer): Word;
  begin
    Result := Word(FRegs[P]) shl 8 or FRegs[P + 1];
  end;

  function Addr(P: Integer): Cardinal;
  begin
    Result := (Cardinal(FRegs[P + 1]) shl 16 or Reg(P + 2)) and $FFFFFE;
  end;

  procedure SetAddr(P: Integer; Value: Cardinal);
  begin
    FRegs[P + 1] := Byte(Value shr 16);
    FRegs[P + 2] := Byte(Value shr 8);
    FRegs[P + 3] := Byte(Value and $FE);
  end;

  function RAMWord(A: Cardinal): Word;
  begin
    A := A and $FFFFFE;
    if A + 1 < Cardinal(Length(FRAM)) then
      Result := Word(FRAM[A]) shl 8 or FRAM[A + 1]
    else
      Result := $FFFF;
  end;

  procedure Fetch(A: Cardinal; ForwardCopy: Boolean);
  begin
    if ForwardCopy then
      FBlitBuffer := (FBlitBuffer shl 16) or RAMWord(A)
    else
      FBlitBuffer := (FBlitBuffer shr 16) or (Cardinal(RAMWord(A)) shl 16);
  end;

begin
  var Source := Addr($A24);
  var Dest := Addr($A32);
  var SX := SmallInt(Reg($A20) and $FFFE);
  var SY := SmallInt(Reg($A22) and $FFFE);
  var DX := SmallInt(Reg($A2E) and $FFFE);
  var DY := SmallInt(Reg($A30) and $FFFE);
  var Shift := FRegs[$A3D] and 15;
  var Op := FRegs[$A3B] and 15;
  var HOP := FRegs[$A3A] and 3;
  var UsesSource := ((HOP >= 2) or ((HOP = 1) and (FRegs[$A3C] and $20 <> 0))) and not (Op in [0, 5, 10, 15]);
  // Bound the bus grant so even a 65536-by-65536 transfer yields to the scheduler.
  for var Grant := 1 to 64 do
  begin
    var First := FBlitX = FBlitWidth;
    var Last := FBlitX = 1;
    var Mask := Reg($A2A);
    if First then
      Mask := Reg($A28)
    else if Last then
      Mask := Reg($A2C);
    if UsesSource then
    begin
      if First and (FRegs[$A3D] and $80 <> 0) then
      begin
        Fetch(Source, SX >= 0);
        Source := Cardinal(Int64(Source) + SX) and $FFFFFE;
      end;
      if not (Last and (FRegs[$A3D] and $40 <> 0)) then
        Fetch(Source, SX >= 0)
      else if SX >= 0 then
        FBlitBuffer := FBlitBuffer shl 16
      else
        FBlitBuffer := FBlitBuffer shr 16;
    end;
    var S := Word(FBlitBuffer shr Shift);
    var Line := FRegs[$A3C] and 15;
    if FRegs[$A3C] and $20 <> 0 then
      Line := S and 15;
    case HOP of
      0:
        S := $FFFF;
      1:
        S := Reg($A00 + 2 * Line);
      3:
        S := S and Reg($A00 + 2 * Line);
    end;
    var D := RAMWord(Dest);
    var Bits: Word := 0;
    if Op and 1 <> 0 then
      Bits := S and D;
    if Op and 2 <> 0 then
      Bits := Bits or (S and not D);
    if Op and 4 <> 0 then
      Bits := Bits or (not S and D);
    if Op and 8 <> 0 then
      Bits := Bits or (not S and not D);
    Bits := (Bits and Mask) or (D and not Mask);
    if Dest + 1 < Cardinal(Length(FRAM)) then
    begin
      FRAM[Dest] := Byte(Bits shr 8);
      FRAM[Dest + 1] := Byte(Bits);
    end;
    if Last then
    begin
      if UsesSource then
        Source := Cardinal(Int64(Source) + SY) and $FFFFFE;
      Dest := Cardinal(Int64(Dest) + DY) and $FFFFFE;
      FRegs[$A3C] := (FRegs[$A3C] and $F0) or ((FRegs[$A3C] + 1 - 2 * Ord(DY < 0)) and 15);
      FBlitX := FBlitWidth;
      Dec(FBlitY);
      if FBlitY = 0 then
      begin
        FRegs[$A3C] := FRegs[$A3C] and $7F;
        if (FRegs[$7A05] and 8 = 0) and (FRegs[$7A03] and 8 = 0) then
          RaiseMFP(3);
        Break;
      end;
    end
    else
    begin
      if UsesSource and not ((FBlitX = 2) and (FRegs[$A3D] and $40 <> 0)) then
        Source := Cardinal(Int64(Source) + SX) and $FFFFFE;
      Dest := Cardinal(Int64(Dest) + DX) and $FFFFFE;
      Dec(FBlitX);
    end;
  end;
  SetAddr($A24, Source);
  SetAddr($A32, Dest);
  FRegs[$A36] := Byte(FBlitX shr 8);
  FRegs[$A37] := Byte(FBlitX);
  FRegs[$A38] := Byte(FBlitY shr 8);
  FRegs[$A39] := Byte(FBlitY);
end;

function TSTMachine.SoundEndAddress: Cardinal;
begin
  Result := Cardinal(FRegs[$90F]) shl 16 or Word(FRegs[$911]) shl 8 or FRegs[$913];
end;

procedure TSTMachine.SoundEdge(Playing: Boolean);
begin
  // XSINT clocks Timer A directly and is XORed with monitor detect on GPIP7.
  var Level := not (FMonoMonitor xor Playing);
  if (FRegs[$7A05] and $80 = 0) and (Level = (FRegs[$7A03] and $80 <> 0)) then
    RaiseMFP(15);
  if (TimerMode(0) <> 8) or (Playing <> (FRegs[$7A03] and $10 <> 0)) then
    Exit;
  if FTimerCount[0] = 0 then
    FTimerCount[0] := 256;
  Dec(FTimerCount[0]);
  if FTimerCount[0] = 0 then
  begin
    FTimerCount[0] := FRegs[$7A1F];
    if FTimerCount[0] = 0 then
      FTimerCount[0] := 256;
    RaiseMFP(13);
  end;
end;

procedure TSTMachine.StartSoundFrame;
begin
  // The CPU can prepare the next loop while the current buffer is playing.
  FSoundPosition := Cardinal(FRegs[$903]) shl 16 or Word(FRegs[$905]) shl 8 or FRegs[$907];
  FSoundEnd := SoundEndAddress;
  if (FSoundPosition = FSoundEnd) and (FRegs[$901] and 2 = 0) then
    FRegs[$901] := 0
  else
    SoundEdge(True);
end;

procedure TSTMachine.SoundSample(out L, R: SmallInt);
const
  Rates: array[0..3] of Integer = (6258, 12517, 25033, 50066);
begin
  FYM.Sample(L, R);
  if FRegs[$901] and 1 = 0 then
    Exit;
  var Mono := FRegs[$921] and $80 <> 0;
  if FSoundPosition + Cardinal(Ord(not Mono)) < Cardinal(Length(FRAM)) then
  begin
    L := EnsureRange(Integer(L) + ShortInt(FRAM[FSoundPosition]) * 128, -32768, 32767);
    R := EnsureRange(Integer(R) + ShortInt(FRAM[FSoundPosition + Cardinal(Ord(not Mono))]) * 128, -32768, 32767);
  end;
  Inc(FSoundPhase, Rates[FRegs[$921] and 3]);
  while FSoundPhase >= 44100 do
  begin
    Dec(FSoundPhase, 44100);
    Inc(FSoundPosition, 1 + Ord(not Mono));
    FSoundPosition := FSoundPosition and $3FFFFF;
    if FSoundPosition = FSoundEnd then
    begin
      SoundEdge(False);
      if FRegs[$901] and 2 <> 0 then
        StartSoundFrame
      else
      begin
        FRegs[$901] := 0;
        Break;
      end;
    end;
  end;
end;

procedure TSTMachine.RunFrame(var Pixels: TArray<TAlphaColor>; out Width, Height: Integer; var Audio: TArray<SmallInt>; Render: Boolean);
begin
  Width := 320;
  if FRegs[$260] and 3 = 1 then
    Width := 640;
  Height := 200;
  if FRegs[$260] and 3 = 2 then
  begin
    Width := 640;
    Height := 400;
  end;
  FVisibleLines := Height;
  var Lines := 313;
  FLineCycles := 512;
  if Height = 400 then
  begin
    Lines := 501;
    FLineCycles := 224;
  end
  else if FRegs[$20A] and 2 = 0 then
  begin
    Lines := 263;
    FLineCycles := 508;
  end;
  const CPUClock = 8021247;
  var FrameCycles := Lines * FLineCycles;
  FFrameRate := CPUClock / FrameCycles;
  var AudioTicks := Int64(FAudioClock) + Int64(FrameCycles) * 44100;
  var SampleCount := Integer(AudioTicks div CPUClock);
  FAudioClock := AudioTicks mod CPUClock;
  if Render then
  begin
    SetLength(Pixels, Width * Height);
    SetLength(Audio, 2 * SampleCount);
  end;
  FVBlankLine := FVisibleLines;
  if FLineCycles = 512 then
    FVBlankLine := Lines - 63
  else if FLineCycles = 508 then
    FVBlankLine := Lines - 34;
  FBase := ScreenAddress;
  FVideoOffset := 0;
  var Sample := 0;
  for var Line := 0 to Lines - 1 do
  begin
    FLine := Line;
    FHBL := True;
    // Lines are numbered from the first displayed row. The lower border
    // separates the end of display enable from the vertical interrupt.
    if Line = FVBlankLine then
    begin
      FBase := ScreenAddress;
      FVBL := True;
    end;
    // A microwire word has shifted out before the next scan line.
    FRegs[$922] := 0;
    FRegs[$923] := 0;
    Inc(FDiskClocks, FLineCycles);
    if FDiskClocks >= 512 then
    begin
      Dec(FDiskClocks, 512);
      ClockSpindle;
      if FTransfer <> nil then
        TransferDMA;
      if (FCommand shr 4 = $E) and (FStatus and 1 <> 0) and (FTransfer = nil) then
      begin
        if FDelay > 0 then
          Dec(FDelay);
        if (FDelay = 0) and (FSpindle = 0) and (FDisk <> nil) and (FPortA and 2 = 0) then
          CompleteFDC;
      end
      else if FDelay > 0 then
      begin
        Dec(FDelay);
        if FDelay = 0 then
          CompleteFDC;
      end;
    end;
    if FRegs[$A3C] and $80 <> 0 then
      Blit;
    UpdateTimers;
    FPaletteCount := 0;
    FLinePalette := FPalette;
    while FCycleDebt < FLineCycles do
    begin
      Interrupts;
      var Vector := -1;
      if FIRQ = 6 then
        Vector := (FRegs[$7A17] and $F0) + FSource;
      FBusWait := 0;
      // A fast MFP timer can request level 6 on every line. Recheck
      // the lower level as soon as the timer interrupt is accepted.
      var Budget := FLineCycles - FCycleDebt;
      if (FIRQ = 6) and FVBL and (FCPU.StatusRegister and $700 < $600) then
        Budget := 1;
      var Used := Clown68000DoCycles(FCPU, FBus, Cardinal(Budget), Vector, ProgramRead, FlushPrefetch);
      Inc(FCycleDebt, Integer(Used) + FBusWait);
    end;
    Dec(FCycleDebt, FLineCycles);
    if FTraceDisk and (FCPU.ProgramCounter < Cardinal(Length(FRAM))) then
      for var I := 0 to Min(FRangeCount, Length(FDMARanges)) - 1 do
        if (FCPU.ProgramCounter >= FDMARanges[I].Start) and (FCPU.ProgramCounter < FDMARanges[I].Limit) then
        begin
          Inc(FDiskInstructions);
          Break;
        end;
    if Render or (FRegs[$901] and 1 <> 0) then
    begin
      if Render and (Line < Height) then
        RenderLine(Line, Pixels, Width);
      while Sample < (Line + 1) * SampleCount div Lines do
      begin
        var L, R: SmallInt;
        SoundSample(L, R);
        if Render then
        begin
          Audio[Sample * 2] := L;
          Audio[Sample * 2 + 1] := R;
        end;
        Inc(Sample);
      end;
    end;
  end;
  Inc(FFrame);
end;

end.

