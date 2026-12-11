unit GC.DSP.Recompiler;

interface

uses
  HW.JIT;

const
  DSPDataPortRead = $10000;

type
  TGameCubeDSPStartLoop = function(NextPC, Last: Word; Operand: Cardinal): Word of object;

  TGameCubeDSPFetch = function(Address: Word): Word of object;

  TGameCubeDSPExecute = function(Address, Opcode: Word): NativeUInt of object;

  TGameCubeDSPDataPort = function(Address, NextPC: Word; Value: Cardinal; FirstAccess: Boolean): Word of object;

  TGameCubeDSPRecompiler = class
  private
    type
      TNativeBlock = record
        Code: Pointer;
        Callout: Pointer;
        LastWord: Cardinal;
        Count, Flags: Byte;
        Analyzed: Boolean;
      end;

      PNativeBlock = ^TNativeBlock;

      TNativeBlocks = array[0..8191] of TNativeBlock;

      TNativeLink = record
        Entry: Pointer;
        JumpSite: NativeInt;
      end;

      TNativeLinks = array[0..8191] of TNativeLink;

      TDispatchState = record
        Budget, Retired: UInt64;
        Status: Cardinal;
        LoopEnd, LastWord: Integer;
        CurrentLastWord: Cardinal;
        CurrentCount, CurrentFlags, Stop: Byte;
      end;

      TParallelState = record
        Values: array[0..3] of Word;
        MainWrites: Cardinal;
        StatusHigh: Byte;
      end;
  private
    FNative: TJitAsm;
    FNativeBlocks: ^TNativeBlocks;
    FNativeLinks: ^TNativeLinks;
    FDispatch: TDispatchState;
    FDispatchEntry: Pointer;
    FDispatchFinish, FDispatchLeave: NativeInt;
    FRegisters, FDataRAM, FStack, FInstructionRAM, FInstructionROM: PWord;
    FStackIndex: PByte;
    FFetch: TGameCubeDSPFetch;
    FExecute: TGameCubeDSPExecute;
    FDataPort: TGameCubeDSPDataPort;
    FStartLoop: TGameCubeDSPStartLoop;
    FExecutionError: TObject;
    FParallel: TParallelState;
    FDataPortStarted: Boolean;
    FLastNativeWord: Integer;
    class function ExecuteCallout(Recompiler: TGameCubeDSPRecompiler; Address, Opcode: NativeUInt): NativeUInt; static;
    class function AccessDataPort(Recompiler: TGameCubeDSPRecompiler; Address, Value, NextPC: NativeUInt): NativeUInt; static;
    class function StartLoop(Recompiler: TGameCubeDSPRecompiler; NextPC, Last, Operand: NativeUInt): NativeUInt; static;
    function DispatchField(Address: Pointer): TJitOp; inline;
    procedure EmitDispatchAdmission(Direct: Boolean; Done: TJitLabel; out JumpSite: NativeInt);
    procedure ResetNativeCode;
    function PrepareLink(PC: Integer): Pointer;
    procedure EmitCallout(Address, Opcode: Word);
    function Invoke(Code: Pointer): NativeUInt;
    procedure CompileCallout(StartPC: Word; Block: PNativeBlock);
    procedure Compile(StartPC: Word; Block: PNativeBlock; LoopEnd: Integer);
  public
    constructor Create(Registers, DataRAM: PWord; const Fetch: TGameCubeDSPFetch; const Execute: TGameCubeDSPExecute = nil; const DataPort: TGameCubeDSPDataPort = nil; const BeginLoop: TGameCubeDSPStartLoop = nil; Stack: PWord = nil; StackIndex: PByte = nil; InstructionRAM: PWord = nil; InstructionROM: PWord = nil);
    destructor Destroy; override;
    procedure InvalidateIRAM;
    function Run(StartPC: Word; Instructions: UInt64; out NextPC: Word; out Halted: Boolean; LoopEnd: Integer = -1): UInt64;
    property LastNativeWord: Integer read FLastNativeWord;
  end;

implementation

uses
  System.SysUtils, GC.DSP.Opcodes;

{$R-}
{$Q-}

const
  DSPNativeHalt = $10000;
  DSPNativeNotExecuted = $20000;
  DSPDispatchHardware = 1;
  DSPDispatchLoop = 2;

function DSPBlockIndex(PC: Word): Integer; inline;
begin
  Result := PC and $FFF or (PC shr 3 and $1000);
end;

constructor TGameCubeDSPRecompiler.Create(Registers, DataRAM: PWord; const Fetch: TGameCubeDSPFetch; const Execute: TGameCubeDSPExecute; const DataPort: TGameCubeDSPDataPort; const BeginLoop: TGameCubeDSPStartLoop; Stack: PWord; StackIndex: PByte; InstructionRAM, InstructionROM: PWord);
begin
  inherited Create;
  FRegisters := Registers;
  FDataRAM := DataRAM;
  FFetch := Fetch;
  FExecute := Execute;
  FDataPort := DataPort;
  FStartLoop := BeginLoop;
  FStack := Stack;
  FStackIndex := StackIndex;
  FInstructionRAM := InstructionRAM;
  FInstructionROM := InstructionROM;
  FNative := CreateJitAsm(1024 * 1024);
  if FNative <> nil then
  begin
    New(FNativeBlocks);
    New(FNativeLinks);
    ResetNativeCode;
  end;
end;

destructor TGameCubeDSPRecompiler.Destroy;
begin
  if FNativeBlocks <> nil then
    Dispose(FNativeBlocks);
  if FNativeLinks <> nil then
    Dispose(FNativeLinks);
  FNative.Free;
  inherited;
end;

procedure TGameCubeDSPRecompiler.InvalidateIRAM;
begin
  if FNativeBlocks <> nil then
    FillChar(FNativeBlocks^[0], 4096 * SizeOf(TNativeBlock), 0);
end;

class function TGameCubeDSPRecompiler.ExecuteCallout(Recompiler: TGameCubeDSPRecompiler; Address, Opcode: NativeUInt): NativeUInt;
begin
  try
    Result := Recompiler.FExecute(Word(Address), Word(Opcode));
  except
    // Keep exception propagation outside the generated stack frame.
    Recompiler.FExecutionError := AcquireExceptionObject;
    Result := 0;
  end;
end;

class function TGameCubeDSPRecompiler.AccessDataPort(Recompiler: TGameCubeDSPRecompiler; Address, Value, NextPC: NativeUInt): NativeUInt;
begin
  try
    var FirstAccess := not Recompiler.FDataPortStarted;
    Recompiler.FDataPortStarted := True;
    Result := Recompiler.FDataPort(Word(Address), Word(NextPC), Cardinal(Value), FirstAccess);
  except
    Recompiler.FExecutionError := AcquireExceptionObject;
    Result := DSPNativeNotExecuted;
  end;
end;

class function TGameCubeDSPRecompiler.StartLoop(Recompiler: TGameCubeDSPRecompiler; NextPC, Last, Operand: NativeUInt): NativeUInt;
begin
  try
    Result := Recompiler.FStartLoop(Word(NextPC), Word(Last), Cardinal(Operand));
  except
    Recompiler.FExecutionError := AcquireExceptionObject;
    Result := DSPNativeNotExecuted;
  end;
end;

function TGameCubeDSPRecompiler.DispatchField(Address: Pointer): TJitOp;
begin
  Result := JMem(jrT5, NativeInt(Address) - NativeInt(@FDispatch));
end;

procedure TGameCubeDSPRecompiler.EmitDispatchAdmission(Direct: Boolean; Done: TJitLabel; out JumpSite: NativeInt);
begin
  // JT0 is the next PC and JT2 points to its cache entry. Copy retirement
  // metadata before entering code that can overwrite IRAM and clear the entry.
  var ShapeOK := FNative.NewLabel;
  var Code := JMem(jrT2, NativeInt(@FNativeBlocks^[0].Code) - NativeInt(FNativeBlocks));
  FNative.Branch(jcEq, jw64, Code, JImm(0), Done);
  FNative.Move(jw8, JT1, JMem(jrT2, NativeInt(@FNativeBlocks^[0].Flags) - NativeInt(FNativeBlocks)));
  FNative.BranchTest(jcEq, jw32, JT1, JImm(DSPDispatchHardware), ShapeOK);
  FNative.Branch(jcNe, jw64, DispatchField(@FDispatch.Retired), JImm(0), Done);
  FNative.Bind(ShapeOK);
  FNative.Move(jw8, DispatchField(@FDispatch.CurrentFlags), JT1);
  FNative.Move(jw32, JT1, DispatchField(@FDispatch.LoopEnd));
  var LastWord := JMem(jrT2, NativeInt(@FNativeBlocks^[0].LastWord) - NativeInt(FNativeBlocks));
  var LoopOK := FNative.NewLabel;
  FNative.Branch(jcLt, jw32, JT1, JT0, LoopOK);
  FNative.Branch(jcLt, jw32, JT1, LastWord, Done);
  FNative.Bind(LoopOK);
  FNative.Move(jw32, JT1, LastWord);
  FNative.Move(jw32, DispatchField(@FDispatch.CurrentLastWord), JT1);
  FNative.Move(jw8, JT1, JMem(jrT2, NativeInt(@FNativeBlocks^[0].Count) - NativeInt(FNativeBlocks)));
  FNative.Branch(jcAbove, jw64, JT1, DispatchField(@FDispatch.Budget), Done);
  FNative.Move(jw8, DispatchField(@FDispatch.CurrentCount), JT1);
  if Direct then
    JumpSite := FNative.JumpSite(FDispatchLeave)
  else
    FNative.JumpIndirect(Code);
end;

procedure TGameCubeDSPRecompiler.ResetNativeCode;
begin
  FNative.Reset;
  FillChar(FNativeBlocks^, SizeOf(TNativeBlocks), 0);
  FillChar(FNativeLinks^, SizeOf(TNativeLinks), 0);
  FNative.ForgetLabels;
  var Lookup := FNative.NewLabel;
  var Done := FNative.NewLabel;
  var Stop := FNative.NewLabel;
  var NoLoop := FNative.NewLabel;

  FDispatchEntry := FNative.Here;
  FNative.Enter;
  FNative.Move(jw64, JT5, JImm(NativeInt(@FDispatch)));
  FNative.Move(jw32, JT0, DispatchField(@FDispatch.Status));
  FNative.Jump(Lookup);

  FDispatchFinish := FNative.Offset;
  FNative.Move(jw64, JT5, JImm(NativeInt(@FDispatch)));
  FNative.Branch(jcEq, jw32, JT0, JImm(DSPNativeNotExecuted), Stop);
  FNative.Move(jw32, DispatchField(@FDispatch.Status), JT0);
  FNative.Move(jw8, JT1, DispatchField(@FDispatch.CurrentCount));
  FNative.Alu(jaAdd, jw64, DispatchField(@FDispatch.Retired), JT1);
  FNative.Alu(jaSub, jw64, DispatchField(@FDispatch.Budget), JT1);
  FNative.Move(jw32, JT1, DispatchField(@FDispatch.CurrentLastWord));
  FNative.Move(jw32, DispatchField(@FDispatch.LastWord), JT1);
  FNative.BranchTest(jcEq, jw8, DispatchField(@FDispatch.CurrentFlags), JImm(DSPDispatchLoop), NoLoop);
  FNative.Move(jw32, DispatchField(@FDispatch.LastWord), JImm(-1));
  FNative.Jump(Stop);

  FNative.Bind(NoLoop);
  FNative.BranchTest(jcNe, jw8, DispatchField(@FDispatch.CurrentFlags), JImm(DSPDispatchHardware), Stop);
  FNative.Branch(jcEq, jw32, JT1, DispatchField(@FDispatch.LoopEnd), Stop);
  FNative.BranchTest(jcNe, jw32, JT0, JImm(DSPNativeHalt), Stop);
  FNative.Branch(jcEq, jw64, DispatchField(@FDispatch.Budget), JImm(0), Done);
  FNative.Branch(jcEq, jw64, JT4, JImm(0), Lookup);
  FNative.JumpIndirect(JT4);

  FNative.Bind(Lookup);
  FNative.BranchTest(jcNe, jw32, JT0, JImm($7000), Stop);
  FNative.Move(jw32, JT2, JT0);
  FNative.Alu(jaAnd, jw32, JT2, JImm($FFF));
  FNative.Move(jw32, JT1, JT0);
  FNative.Shift(jsShr, jw32, jrT1, 3);
  FNative.Alu(jaAnd, jw32, JT1, JImm($1000));
  FNative.Alu(jaOr, jw32, JT2, JT1);
  FNative.Move(jw32, JT1, JImm(SizeOf(TNativeBlock)));
  FNative.Multiply32(jrT2, jrT1);
  FNative.Move(jw64, JT1, JImm(NativeInt(FNativeBlocks)));
  FNative.Alu(jaAdd, jw64, JT2, JT1);
  var Unused: NativeInt;
  EmitDispatchAdmission(False, Done, Unused);
  FNative.Bind(Stop);
  FNative.Move(jw8, DispatchField(@FDispatch.Stop), JImm(1));
  FNative.Bind(Done);
  FDispatchLeave := FNative.Offset;
  FNative.Leave(JImm(0));
  FNative.Flush;
end;

function TGameCubeDSPRecompiler.PrepareLink(PC: Integer): Pointer;
begin
  if (PC < 0) or (PC and $7000 <> 0) then
    Exit(nil);
  var Index := DSPBlockIndex(Word(PC));
  var Link: ^TNativeLink := @FNativeLinks^[Index];
  if Link^.Entry = nil then
  begin
    FNative.ForgetLabels;
    Link^.Entry := FNative.Here;
    FNative.Move(jw64, JT2, JImm(NativeInt(@FNativeBlocks^[Index])));
    var Done := FNative.NewLabel;
    EmitDispatchAdmission(True, Done, Link^.JumpSite);
    if FNativeBlocks^[Index].Code <> nil then
      FNative.Redirect(Link^.JumpSite, NativeInt(FNativeBlocks^[Index].Code) - NativeInt(FNative.Base));
    FNative.Bind(Done);
    FNative.JumpTo(FDispatchLeave);
  end;
  Result := Link^.Entry;
end;

procedure TGameCubeDSPRecompiler.EmitCallout(Address, Opcode: Word);
begin
  FNative.Call(@ExecuteCallout, [JImm(NativeInt(Self)), JImm(Address), JImm(Opcode)]);
  FNative.Leave(JT0);
end;

function TGameCubeDSPRecompiler.Invoke(Code: Pointer): NativeUInt;
begin
  FDataPortStarted := False;
  Result := FNative.Invoke(Code, NativeUInt(FRegisters), NativeUInt(FDataRAM), 0, 0);
  if FExecutionError <> nil then
  begin
    var Error := FExecutionError;
    FExecutionError := nil;
    raise Error;
  end;
end;

procedure TGameCubeDSPRecompiler.CompileCallout(StartPC: Word; Block: PNativeBlock);
begin
  if not FNative.Room(512) then
    ResetNativeCode;
  var Op := FFetch(StartPC);
  Block^.Callout := FNative.Here;
  FNative.ForgetLabels;
  FNative.Enter;
  EmitCallout(StartPC, Op);
  FNative.Flush;
end;

procedure TGameCubeDSPRecompiler.Compile(StartPC: Word; Block: PNativeBlock; LoopEnd: Integer);
type
  TOperationKind = (Nop, LoadImmediate, MoveRegister, LoadRAM, StoreRAM, StoreImmediate, SetStatus,
    ClearStatus, ClearAccumulator, TestAccumulator, AddImmediate, CompareImmediate, LogicImmediate,
    ShiftAccumulator, ShiftRegister, Multiply, AdjustAddress, ArithmeticRegister, LogicRegister, TestBits,
    IndirectMemory, AbsolutePort, LoadInstruction, Jump, Call, RegisterBranch, Return, LoopSetup, Halt);

  TOperation = record
    Kind: TOperationKind;
    Target, Source, Value: Integer;
    Extension, Size: Byte;
  end;
var
  FallThroughLink, TakenLink: Pointer;
  Operations: array[0..15] of TOperation;
  TrackParallelWrites: Boolean;
  ParallelExit: TJitLabel;

  procedure FinishBlock(const Status: TJitOp; Link: Pointer = nil);
  begin
    FNative.Move(jw32, JT0, Status);
    FNative.Move(jw64, JT4, JImm(NativeInt(Link)));
    FNative.JumpTo(FDispatchFinish);
  end;

  function Decode(Address: Word; out Operation: TOperation; out Width: Integer): Boolean;
  begin
    var Op := FFetch(Address);
    Width := DSPInstructionLength(Op);
    if (Width = 2) and (Address and $FFF = $FFF) then
      Exit(False);
    Operation := Default(TOperation);
    Operation.Size := Width;
    if Op >= $3000 then
    begin
      var ExtensionMask := $FF;
      if Op shr 12 = 3 then
        ExtensionMask := $7F;
      Operation.Extension := Op and ExtensionMask;
      Op := Op and not ExtensionMask;
    end;
    var Reg := Op and 31;
    var HasStack := (FStack <> nil) and (FStackIndex <> nil);
    if (Op and $FFFC = 0) or (Op and $F700 = $8000) then
      Operation.Kind := TOperationKind.Nop
    else if (Op >= 4) and (Op <= $1F) then
    begin
      Operation.Kind := TOperationKind.AdjustAddress;
      Operation.Target := Op and 3;
      Operation.Source := -1;
      case Op shr 2 of
        1:
          Operation.Value := -1;
        2:
          Operation.Value := 1;
        3:
          begin
            Operation.Source := 4 + Operation.Target;
            Operation.Value := -1;
          end;
      else
        Operation.Source := 4 + (Op shr 2 and 3);
        Operation.Value := 1;
      end;
    end
    else if (Op and $FFE0 in [$40, $60]) or (Op shr 8 in [$10, $11]) then
    begin
      if not Assigned(FStartLoop) then
        Exit(False);
      Operation.Kind := TOperationKind.LoopSetup;
      if Op >= $1000 then
        Operation.Value := Byte(Op)
      else
        Operation.Value := $10000 or Reg;
      if Width = 2 then
        Operation.Target := FFetch(Word(Address + 1))
      else if Address and $FFF <> $FFF then
        Operation.Target := Word(Address + DSPInstructionLength(FFetch(Word(Address + 1))))
      else
        Exit(False);
    end
    else if (Op and $FFE0 = $0080) and (not (Reg in [12..15]) or HasStack) then
    begin
      Operation.Kind := TOperationKind.LoadImmediate;
      Operation.Target := Reg;
      Operation.Value := FFetch(Address + 1);
    end
    else if (Op and $FEF0 = $0210) and Assigned(FInstructionRAM) and Assigned(FInstructionROM) then
    begin
      Operation.Kind := TOperationKind.LoadInstruction;
      Operation.Target := 30 + (Op shr 8 and 1);
      Operation.Source := Op and 3;
      Operation.Value := Op shr 2 and 3;
    end
    else if Op and $F800 = $0800 then
    begin
      Operation.Kind := TOperationKind.LoadImmediate;
      Operation.Target := 24 + (Op shr 8 and 7);
      Operation.Value := Word(ShortInt(Byte(Op)));
    end
    else if (Op and $FC00 = $1C00) and
      (HasStack or (not (Reg in [12..15]) and not (Op shr 5 and 31 in [12..15]))) then
    begin
      Operation.Kind := TOperationKind.MoveRegister;
      Operation.Target := Op shr 5 and 31;
      Operation.Source := Reg;
    end
    else if (Op and $FFE0 in [$00C0, $00E0]) and (HasStack or not (Reg in [12..15])) then
    begin
      Operation.Value := FFetch(Address + 1);
      if Operation.Value >= $1000 then
      begin
        if not Assigned(FDataPort) then
          Exit(False);
        Operation.Kind := TOperationKind.AbsolutePort;
        Operation.Target := Reg;
        Operation.Source := Ord(Op and $20 <> 0);
        Exit(True);
      end;
      if Op and $20 = 0 then
      begin
        Operation.Kind := TOperationKind.LoadRAM;
        Operation.Target := Reg;
      end
      else
      begin
        Operation.Kind := TOperationKind.StoreRAM;
        Operation.Source := Reg;
      end;
    end
    else if Op and $FF00 = $1600 then
    begin
      if Op and $80 = 0 then
      begin
        Operation.Kind := TOperationKind.StoreImmediate;
        Operation.Target := Byte(Op);
      end
      else
      begin
        if not Assigned(FDataPort) then
          Exit(False);
        Operation.Kind := TOperationKind.AbsolutePort;
        Operation.Target := -1;
        Operation.Source := Word(ShortInt(Byte(Op)));
      end;
      Operation.Value := FFetch(Address + 1);
    end
    else if (Assigned(FDataPort) or Assigned(FExecute)) and
      (((Op and $FC00 = $1800) and (HasStack or not (Reg in [12..15]))) or
      (Op and $F800 = $2000) or (Op and $FE00 = $2800) or (Op and $FC00 = $2C00)) then
    begin
      Operation.Kind := TOperationKind.IndirectMemory;
      Operation.Value := Op;
    end
    else if (Op shr 8 in [$12, $13]) or ((Op shr 8 in [$8A..$8F]) and (Op and $FF = 0)) then
    begin
      if Op shr 8 and 1 <> 0 then
        Operation.Kind := TOperationKind.SetStatus
      else
        Operation.Kind := TOperationKind.ClearStatus;
      case Op shr 9 of
        $45:
          Operation.Value := $2000;
        $46:
          Operation.Value := $8000;
        $47:
          Operation.Value := StatusWide;
      else
        Operation.Value := 1 shl ((Op and 7) + 6);
      end;
    end
    else if Op and $F7FF = $8100 then
    begin
      Operation.Kind := TOperationKind.ClearAccumulator;
      Operation.Target := Op shr 11 and 1;
    end
    else if (Op and $F700 = $B100) and (Op and $FF = 0) then
    begin
      Operation.Kind := TOperationKind.TestAccumulator;
      Operation.Target := Op shr 11 and 1;
    end
    else if (Op and $FEFF = $0200) or (Op and $FEFF = $0280) or (Op and $FC00 = $0400) then
    begin
      Operation.Kind := TOperationKind.AddImmediate;
      Operation.Target := Op shr 8 and 1;
      if Op and $FC00 = $0400 then
      begin
        if Op and $0200 <> 0 then
          Operation.Kind := TOperationKind.CompareImmediate;
        Operation.Value := Integer(ShortInt(Byte(Op))) * $10000;
      end
      else
      begin
        if Op and $80 <> 0 then
          Operation.Kind := TOperationKind.CompareImmediate;
        Operation.Value := Integer(SmallInt(FFetch(Address + 1))) * $10000;
      end;
    end
    else if (Op and $FEFF = $0220) or (Op and $FEFF = $0240) or (Op and $FEFF = $0260) then
    begin
      Operation.Kind := TOperationKind.LogicImmediate;
      Operation.Target := Op shr 8 and 1;
      Operation.Source := Op and $60;
      Operation.Value := FFetch(Address + 1);
    end
    else if (Op and $FEFF = $02A0) or (Op and $FEFF = $02C0) then
    begin
      Operation.Kind := TOperationKind.TestBits;
      Operation.Target := Op shr 8 and 1;
      Operation.Source := Op and $60;
      Operation.Value := FFetch(Address + 1);
    end
    else if (Op and $FE00 = $1400) or (Op and $F7FF = $9100) or
      (Op and $FEFF = $F000) or (Op and $FEFF = $F400) then
    begin
      Operation.Kind := TOperationKind.ShiftAccumulator;
      Operation.Target := Op shr 8 and 1;
      if Op and $F000 = $9000 then
        Operation.Target := Op shr 11 and 1;
      Operation.Value := Op;
    end
    else if (Op and $FC80 = $3480) or (Op and $FC80 = $3880) or (Op and $FC80 = $3C80) or
      (Op and $FFFE = $02CA) then
    begin
      Operation.Kind := TOperationKind.ShiftRegister;
      Operation.Value := Op;
    end
    else if Op shr 12 = 3 then
    begin
      Operation.Kind := TOperationKind.LogicRegister;
      Operation.Value := Op;
    end
    else if (Op and $FF = 0) and
      ((Op = $8300) or (Op shr 12 = 14) or (Op and $FA00 = $F200) or
      ((Op shr 12 in [9..13]) and ((Op and $0600 <> 0) or (Op and $0100 = 0)))) then
    begin
      Operation.Kind := TOperationKind.Multiply;
      Operation.Value := Op;
    end
    else if (Op = $8200) or (Op and $FC00 = $7000) or
      (Op shr 11 in [8, 10, 12]) or (Op and $FE00 = $8600) or
      (Op and $F700 = $A100) or (Op and $E700 = $C100) or
      (Op shr 9 in [$24..$27, $2C..$2F, $34..$37, $3A..$3F, $42, $7C..$7F]) then
    begin
      Operation.Kind := TOperationKind.ArithmeticRegister;
      Operation.Value := Op;
    end
    else if Op and $FFF0 = $0290 then
    begin
      Operation.Kind := TOperationKind.Jump;
      Operation.Source := Op and 15;
      Operation.Target := FFetch(Address + 1);
    end
    else if (FStack <> nil) and (FStackIndex <> nil) and (Op and $FFF0 = $02B0) then
    begin
      Operation.Kind := TOperationKind.Call;
      Operation.Source := Op and 15;
      Operation.Target := FFetch(Address + 1);
    end
    else if (Op and $FF00 = $1700) and ((Op and 16 = 0) or ((FStack <> nil) and (FStackIndex <> nil))) then
    begin
      Operation.Kind := TOperationKind.RegisterBranch;
      Operation.Source := Op and 15;
      Operation.Target := Op shr 5 and 7;
      Operation.Value := Ord(Op and 16 <> 0);
    end
    else if (FStack <> nil) and (FStackIndex <> nil) and (Op and $FFD0 = $02D0) then
    begin
      Operation.Kind := TOperationKind.Return;
      Operation.Source := Op and 15;
      Operation.Value := Ord(Op and $20 <> 0);
    end
    else if (Op and $FFF0 = $0270) and (Address and $FFF <> $FFF) then
    begin
      Operation.Kind := TOperationKind.Jump;
      Operation.Source := Op and 15;
      Operation.Target := Word(Address + 1);
      Inc(Width, DSPInstructionLength(FFetch(Address + 1)));
    end
    else if Op = $0021 then
      Operation.Kind := TOperationKind.Halt
    else
      Exit(False);
    Result := True;
  end;

  procedure CopyWord(DstBase: TJitReg; DstWord: Integer; SrcBase: TJitReg; SrcWord: Integer);
  begin
    for var ByteIndex := 0 to 1 do
    begin
      FNative.Move(jw8, JT0, JMem(SrcBase, SrcWord * 2 + ByteIndex));
      FNative.Move(jw8, JMem(DstBase, DstWord * 2 + ByteIndex), JT0);
    end;
  end;

  procedure StoreWord(Base: TJitReg; Index, Value: Integer);
  begin
    FNative.Move(jw8, JMem(Base, Index * 2), JImm(Byte(Value)));
    FNative.Move(jw8, JMem(Base, Index * 2 + 1), JImm(Byte(Value shr 8)));
  end;

  function ParallelMainWrites: TJitOp;
  begin
    Result := JMem(jrS2, NativeInt(@FParallel.MainWrites) - NativeInt(@FParallel));
  end;

  function ParallelStatus: TJitOp;
  begin
    Result := JMem(jrS2, NativeInt(@FParallel.StatusHigh) - NativeInt(@FParallel));
  end;

  procedure MarkMainWrite(Index: Integer);
  begin
    if TrackParallelWrites then
      FNative.Alu(jaOr, jw32, ParallelMainWrites, JImm(Integer(Cardinal(1) shl Index)));
  end;

  procedure StoreWordFromT0(Base: TJitReg; Index: Integer);
  begin
    FNative.Move(jw8, JMem(Base, Index * 2), JT0);
    FNative.Shift(jsShr, jw32, jrT0, 8);
    FNative.Move(jw8, JMem(Base, Index * 2 + 1), JT0);
  end;

  procedure StoreRegisterW(Index: Integer);
  begin
    MarkMainWrite(Index);
    StoreWordFromT0(jrSelf, Index);
  end;

  procedure LoadWord(Dest, Base: TJitReg; Index: Integer);
  begin
    FNative.Move(jw8, JReg(Dest), JMem(Base, Index * 2 + 1));
    FNative.Shift(jsShl, jw32, Dest, 8);
    FNative.Move(jw8, JT3, JMem(Base, Index * 2));
    FNative.Alu(jaOr, jw32, JReg(Dest), JT3);
  end;

  procedure LoadRegisterW(Dest: TJitReg; Index: Integer);
  begin
    LoadWord(Dest, jrSelf, Index);
  end;

  procedure LoadAccumulator(Accumulator: Integer);
  begin
    FNative.Move(jw8, JT0, JMem(jrSelf, (16 + Accumulator) * 2));
    FNative.Shift(jsShl, jw64, jrT0, 56);
    FNative.Shift(jsSar, jw64, jrT0, 24);
    LoadRegisterW(jrT1, 30 + Accumulator);
    FNative.Shift(jsShl, jw32, jrT1, 16);
    FNative.Alu(jaOr, jw64, JT0, JT1);
    LoadRegisterW(jrT1, 28 + Accumulator);
    FNative.Alu(jaOr, jw64, JT0, JT1);
  end;

  procedure StoreAccumulator(Accumulator: Integer);
  begin
    MarkMainWrite(16 + Accumulator);
    MarkMainWrite(28 + Accumulator);
    MarkMainWrite(30 + Accumulator);
    FNative.Move(jw64, JT1, JT0);
    FNative.Move(jw8, JMem(jrSelf, (28 + Accumulator) * 2), JT1);
    FNative.Shift(jsShr, jw64, jrT1, 8);
    FNative.Move(jw8, JMem(jrSelf, (28 + Accumulator) * 2 + 1), JT1);
    FNative.Shift(jsShr, jw64, jrT1, 8);
    FNative.Move(jw8, JMem(jrSelf, (30 + Accumulator) * 2), JT1);
    FNative.Shift(jsSar, jw64, jrT1, 8);
    FNative.Move(jw8, JMem(jrSelf, (30 + Accumulator) * 2 + 1), JT1);
    FNative.Shift(jsSar, jw64, jrT1, 8);
    FNative.Move(jw8, JMem(jrSelf, (16 + Accumulator) * 2), JT1);
    FNative.Shift(jsSar, jw64, jrT1, 8);
    FNative.Move(jw8, JMem(jrSelf, (16 + Accumulator) * 2 + 1), JT1);
  end;

  procedure EmitAddressChange(Target, Source, Delta: Integer);
  begin
    LoadRegisterW(jrT0, Target);
    LoadRegisterW(jrT1, 8 + Target);
    if Source < 0 then
      FNative.Move(jw32, JT2, JImm(Delta))
    else
    begin
      LoadRegisterW(jrT2, Source);
      FNative.Shift(jsShl, jw32, jrT2, 16);
      FNative.Shift(jsSar, jw32, jrT2, 16);
      if Delta < 0 then
      begin
        FNative.Move(jw32, JT3, JImm(0));
        FNative.Alu(jaSub, jw32, JT3, JT2);
        FNative.Move(jw32, JT2, JT3);
      end;
    end;
    FNative.Move(jw32, JT4, JT0);
    FNative.Alu(jaAdd, jw32, JT4, JT2);
    FNative.Move(jw32, JT3, JT1);
    FNative.Alu(jaAdd, jw32, JT3, JImm(1));
    var Irregular := FNative.NewLabel;
    var Increment := FNative.NewLabel;
    var UseSum := FNative.NewLabel;
    var Done := FNative.NewLabel;
    FNative.BranchTest(jcNe, jw32, JT3, JT1, Irregular);
    FNative.Move(jw32, JT3, JT1);
    FNative.Alu(jaXor, jw32, JT3, JImm(-1));
    FNative.Alu(jaAnd, jw32, JT0, JT3);
    FNative.Alu(jaAnd, jw32, JT4, JT1);
    FNative.Alu(jaOr, jw32, JT0, JT4);
    FNative.Jump(Done);
    FNative.Bind(Irregular);
    FNative.Move(jw32, JT3, JT0);
    FNative.Alu(jaAnd, jw32, JT3, JT1);
    FNative.Branch(jcEq, jw32, JT2, JImm(1), Increment);
    FNative.Branch(jcNe, jw32, JT2, JImm(-1), UseSum);
    FNative.Branch(jcNe, jw32, JT3, JImm(0), UseSum);
    FNative.Alu(jaOr, jw32, JT0, JT1);
    FNative.Jump(Done);
    FNative.Bind(Increment);
    FNative.Branch(jcNe, jw32, JT3, JT1, UseSum);
    FNative.Alu(jaXor, jw32, JT1, JImm(-1));
    FNative.Alu(jaAnd, jw32, JT0, JT1);
    FNative.Jump(Done);
    FNative.Bind(UseSum);
    FNative.Move(jw32, JT0, JT4);
    FNative.Bind(Done);
  end;

  procedure EmitPortAccess(NextPC: Word; const Value: TJitOp; Failure: TJitLabel);
  begin
    FNative.Call(@AccessDataPort, [JImm(NativeInt(Self)), JT5, Value, JImm(NextPC)]);
    FNative.Branch(jcEq, jw32, JT0, JImm(DSPNativeNotExecuted), Failure);
  end;

  procedure EmitRegisterRead(Index: Integer); forward;

  procedure EmitRegisterWrite(Index: Integer); forward;

  procedure EmitAbsolutePort(const Operation: TOperation; NextPC: Word);
  begin
    var Failure := FNative.NewLabel;
    if Operation.Target < 0 then
    begin
      FNative.Move(jw32, JT5, JImm(Operation.Source));
      EmitPortAccess(NextPC, JImm(Operation.Value), Failure);
    end
    else
    begin
      if Operation.Source <> 0 then
        EmitRegisterRead(Operation.Target);
      FNative.Move(jw32, JT5, JImm(Operation.Value));
      if Operation.Source <> 0 then
        EmitPortAccess(NextPC, JT0, Failure)
      else
      begin
        EmitPortAccess(NextPC, JImm(DSPDataPortRead), Failure);
        EmitRegisterWrite(Operation.Target);
      end;
    end;
    FinishBlock(JImm(NextPC));
    FNative.Bind(Failure);
    FinishBlock(JImm(DSPNativeNotExecuted));
  end;

  procedure EmitIndirectMemory(Op, Address, NextPC: Word);
  begin
    var IndexRegister := Op shr 5 and 3;
    var DataRegister := Op and 31;
    var AddressUpdate := 0;
    var Store := Op and $200 <> 0;
    if Op and $FC00 = $1800 then
    begin
      AddressUpdate := Op shr 7 and 3;
      LoadRegisterW(jrT5, IndexRegister);
    end
    else
    begin
      FNative.Move(jw8, JT5, JMem(jrSelf, DSPCR * 2));
      FNative.Shift(jsShl, jw32, jrT5, 8);
      FNative.Alu(jaOr, jw32, JT5, JImm(Byte(Op)));
      Store := Op and $0800 <> 0;
      if not Store then
        DataRegister := 24 + (Op shr 8 and 7)
      else if Op and $0400 = 0 then
        DataRegister := 16 + (Op shr 8 and 1)
      else
        DataRegister := 28 + (Op shr 8 and 3);
    end;
    var Hardware := FNative.NewLabel;
    FNative.Branch(jcAboveEq, jw32, JT5, JImm($1000), Hardware);
    FNative.Shift(jsShl, jw32, jrT5, 1);
    FNative.Alu(jaAdd, jw64, JT5, JCtx);
    if Store then
    begin
      FNative.Move(jw64, JS1, JT5);
      EmitRegisterRead(DataRegister);
      StoreWordFromT0(jrS1, 0);
    end
    else
    begin
      LoadWord(jrT0, jrT5, 0);
      EmitRegisterWrite(DataRegister);
    end;
    var Complete := FNative.NewLabel;
    FNative.Jump(Complete);
    FNative.Bind(Hardware);
    var Failure := FNative.NewLabel;
    if Assigned(FDataPort) then
    begin
      if Store then
      begin
        FNative.Move(jw32, JS1, JT5);
        EmitRegisterRead(DataRegister);
        FNative.Move(jw32, JT5, JS1);
        EmitPortAccess(NextPC, JT0, Failure);
      end
      else
      begin
        EmitPortAccess(NextPC, JImm(DSPDataPortRead), Failure);
        EmitRegisterWrite(DataRegister);
      end;
    end
    else
      FinishBlock(JImm(DSPNativeNotExecuted));
    FNative.Bind(Complete);
    if AddressUpdate <> 0 then
    begin
      case AddressUpdate of
        1:
          EmitAddressChange(IndexRegister, -1, -1);
        2:
          EmitAddressChange(IndexRegister, -1, 1);
        3:
          EmitAddressChange(IndexRegister, IndexRegister + 4, 1);
      end;
      StoreRegisterW(IndexRegister);
    end;
    FinishBlock(JImm(NextPC));
    FNative.Bind(Failure);
    FinishBlock(JImm(DSPNativeNotExecuted));
  end;

  procedure ReadAccumulatorRegister(Index: Integer);
  begin
    LoadRegisterW(jrT0, Index);
    if Index < 30 then
      Exit;
    var Done := FNative.NewLabel;
    FNative.BranchTest(jcEq, jw8, JMem(jrSelf, DSPSR * 2 + 1), JImm(StatusWide shr 8), Done);
    FNative.Move(jw32, JT4, JT0);
    LoadAccumulator(Index - 30);
    var HighCheck := FNative.NewLabel;
    var UseWord := FNative.NewLabel;
    FNative.Branch(jcGe, jw64, JT0, JImm(Low(Integer)), HighCheck);
    FNative.Move(jw32, JT0, JImm($8000));
    FNative.Jump(Done);
    FNative.Bind(HighCheck);
    FNative.Branch(jcLe, jw64, JT0, JImm(High(Integer)), UseWord);
    FNative.Move(jw32, JT0, JImm($7FFF));
    FNative.Jump(Done);
    FNative.Bind(UseWord);
    FNative.Move(jw32, JT0, JT4);
    FNative.Bind(Done);
  end;

  function ReadRegisterExtension(Extension: Byte): Integer;
  begin
    Result := Extension and 3;
    case Extension and $FC of
      4:
        EmitAddressChange(Result, -1, -1);
      8:
        EmitAddressChange(Result, -1, 1);
      12:
        EmitAddressChange(Result, 4 + Result, 1);
    else
      var Source := 28 + Result;
      Result := 24 + (Extension shr 2 and 3);
      ReadAccumulatorRegister(Source);
    end;
    FNative.Move(jw32, JS2, JT0);
  end;

  procedure AccessParallelPort(NextPC: Word; Writing: Boolean);
  begin
    var Device := FNative.NewLabel;
    var Done := FNative.NewLabel;
    FNative.Branch(jcAboveEq, jw32, JT5, JImm($1000), Device);
    FNative.Shift(jsShl, jw32, jrT5, 1);
    FNative.Alu(jaAdd, jw64, JT5, JCtx);
    if Writing then
      StoreWordFromT0(jrT5, 0)
    else
      LoadWord(jrT0, jrT5, 0);
    FNative.Jump(Done);
    FNative.Bind(Device);
    if Assigned(FDataPort) then
    begin
      var Value := JImm(DSPDataPortRead);
      if Writing then
        Value := JT0;
      EmitPortAccess(NextPC, Value, ParallelExit);
    end
    else
      FNative.Jump(ParallelExit);
    FNative.Bind(Done);
  end;

  procedure StageMemoryExtension(const Memory: TDSPMemoryExtension; NextPC: Word);

    procedure StageAddress(Slot, RegisterIndex: Integer; Indexed: Boolean);
    begin
      var Source := -1;
      if Indexed then
        Source := 4 + RegisterIndex;
      EmitAddressChange(RegisterIndex, Source, 1);
      StoreWordFromT0(jrS2, Slot);
    end;

    procedure RequireDRAM(RegisterIndex: Integer);
    begin
      if RegisterIndex < 0 then
        Exit;
      LoadRegisterW(jrT5, RegisterIndex);
      FNative.Branch(jcAboveEq, jw32, JT5, JImm($1000), ParallelExit);
    end;

  begin
    FNative.Move(jw64, JS2, JImm(NativeInt(@FParallel)));
    if Memory.LoadDestination >= 30 then
    begin
      FNative.Move(jw8, JT0, JMem(jrSelf, DSPSR * 2 + 1));
      FNative.Move(jw8, ParallelStatus, JT0);
      FNative.Move(jw32, ParallelMainWrites, JImm(0));
    end;
    if not Assigned(FDataPort) then
    begin
      RequireDRAM(Memory.LoadAR);
      RequireDRAM(Memory.StoreAR);
      if Memory.SecondLoadDestination >= 0 then
        RequireDRAM(3);
    end;
    if Memory.LoadAR >= 0 then
    begin
      LoadRegisterW(jrT5, Memory.LoadAR);
      AccessParallelPort(NextPC, False);
      StoreWordFromT0(jrS2, 0);
      if Memory.SecondLoadDestination >= 0 then
      begin
        var DifferentArea := FNative.NewLabel;
        var SecondReady := FNative.NewLabel;
        LoadRegisterW(jrT4, Memory.LoadAR);
        LoadRegisterW(jrT5, 3);
        FNative.Alu(jaXor, jw32, JT4, JT5);
        FNative.BranchTest(jcNe, jw32, JT4, JImm(DSPMemoryAreaMask), DifferentArea);
        CopyWord(jrS2, 1, jrS2, 0);
        FNative.Jump(SecondReady);
        FNative.Bind(DifferentArea);
        AccessParallelPort(NextPC, False);
        StoreWordFromT0(jrS2, 1);
        FNative.Bind(SecondReady);
      end;
    end;
    if Memory.StoreAR >= 0 then
    begin
      LoadRegisterW(jrT5, Memory.StoreAR);
      ReadAccumulatorRegister(Memory.StoreSource);
      AccessParallelPort(NextPC, True);
    end;
    StageAddress(2, Memory.UpdateAR, Memory.Indexed);
    if Memory.UpdateAR3 then
      StageAddress(3, 3, Memory.IndexedAR3);
  end;

  procedure CommitMemoryExtension(const Memory: TDSPMemoryExtension);

    procedure CommitAccumulatorWord(Index: Integer);
    begin
      var ReplaceWord := FNative.NewLabel;
      FNative.BranchTest(jcEq, jw32, ParallelMainWrites, JImm(Integer(Cardinal(1) shl Index)), ReplaceWord);
      LoadRegisterW(jrT1, Index);
      FNative.Alu(jaOr, jw32, JT0, JT1);
      FNative.Bind(ReplaceWord);
      StoreRegisterW(Index);
    end;

  begin
    if Memory.LoadDestination >= 30 then
    begin
      LoadWord(jrT0, jrS2, 0);
      CommitAccumulatorWord(Memory.LoadDestination);
      var Narrow := FNative.NewLabel;
      FNative.BranchTest(jcEq, jw8, ParallelStatus, JImm(StatusWide shr 8), Narrow);
      // Widen the original loaded word, before any writeback OR.
      FNative.Move(jw8, JT0, JMem(jrS2, 1));
      FNative.Shift(jsShl, jw32, jrT0, 24);
      FNative.Shift(jsSar, jw32, jrT0, 31);
      CommitAccumulatorWord(Memory.LoadDestination - 14);
      FNative.Move(jw32, JT0, JImm(0));
      CommitAccumulatorWord(Memory.LoadDestination - 2);
      FNative.Bind(Narrow);
    end
    else if Memory.LoadDestination >= 0 then
      CopyWord(jrSelf, Memory.LoadDestination, jrS2, 0);
    if Memory.SecondLoadDestination >= 0 then
      CopyWord(jrSelf, Memory.SecondLoadDestination, jrS2, 1);
    CopyWord(jrSelf, Memory.UpdateAR, jrS2, 2);
    if Memory.UpdateAR3 then
      CopyWord(jrSelf, 3, jrS2, 3);
  end;

  procedure Normalize40(Reg: TJitReg);
  begin
    FNative.Shift(jsShl, jw64, Reg, 24);
    FNative.Shift(jsSar, jw64, Reg, 24);
  end;

  procedure LoadProduct(Dest: TJitReg);
  begin
    LoadRegisterW(Dest, 21);
    LoadRegisterW(jrT1, 23);
    FNative.Alu(jaAdd, jw32, JReg(Dest), JT1);
    FNative.Shift(jsShl, jw64, Dest, 16);
    LoadRegisterW(jrT1, 20);
    FNative.Alu(jaAdd, jw64, JReg(Dest), JT1);
    FNative.Move(jw8, JT1, JMem(jrSelf, 22 * 2));
    FNative.Shift(jsShl, jw64, jrT1, 32);
    FNative.Alu(jaAdd, jw64, JReg(Dest), JT1);
    Normalize40(Dest);
  end;

  procedure StoreProduct;
  begin
    for var Index := 0 to 4 do
    begin
      FNative.Move(jw8, JMem(jrSelf, 20 * 2 + Index), JT0);
      if Index < 4 then
        FNative.Shift(jsShr, jw64, jrT0, 8);
    end;
    FNative.Move(jw8, JMem(jrSelf, 22 * 2 + 1), JImm(0));
    StoreWord(jrSelf, 23, 0);
  end;

  procedure RoundAccumulatorValue;
  begin
    FNative.Move(jw64, JT1, JT0);
    FNative.Shift(jsShr, jw64, jrT1, 16);
    FNative.Alu(jaAnd, jw32, JT1, JImm(1));
    FNative.Alu(jaAdd, jw64, JT0, JImm($7FFF));
    FNative.Alu(jaAdd, jw64, JT0, JT1);
    FNative.Alu(jaAnd, jw64, JT0, JImm(-$10000));
    Normalize40(jrT0);
  end;

  procedure BeginArithmeticFlags;
  begin
    FNative.Move(jw8, JT2, JMem(jrSelf, DSPSR * 2));
    FNative.Alu(jaAnd, jw32, JT2, JImm($C0));
  end;

  procedure EmitValueFlags;
  begin
    var Positive := FNative.NewLabel;
    var NonZero := FNative.NewLabel;
    FNative.Branch(jcNe, jw64, JT0, JImm(0), NonZero);
    FNative.Alu(jaOr, jw32, JT2, JImm(StatusZ));
    FNative.Jump(Positive);
    FNative.Bind(NonZero);
    FNative.Branch(jcGe, jw64, JT0, JImm(0), Positive);
    FNative.Alu(jaOr, jw32, JT2, JImm(StatusS));
    FNative.Bind(Positive);
    FNative.Move(jw64, JT1, JT0);
    FNative.Shift(jsShl, jw64, jrT1, 32);
    FNative.Shift(jsSar, jw64, jrT1, 32);
    var Fits32 := FNative.NewLabel;
    FNative.Branch(jcEq, jw64, JT1, JT0, Fits32);
    FNative.Alu(jaOr, jw32, JT2, JImm(StatusAS));
    FNative.Bind(Fits32);
    FNative.Move(jw64, JT1, JT0);
    FNative.Shift(jsShr, jw64, jrT1, 30);
    FNative.Shift(jsShr, jw64, jrT0, 31);
    FNative.Alu(jaXor, jw32, JT1, JT0);
    var HighBitsDiffer := FNative.NewLabel;
    FNative.BranchTest(jcNe, jw32, JT1, JImm(1), HighBitsDiffer);
    FNative.Alu(jaOr, jw32, JT2, JImm(StatusTB));
    FNative.Bind(HighBitsDiffer);
    FNative.Move(jw8, JMem(jrSelf, DSPSR * 2), JT2);
  end;

  procedure EmitAccumulatorArithmetic(Target: Integer; Subtract, WriteResult: Boolean);
  const
    Mask40 = Int64($FFFFFFFFFF);
  begin
    LoadAccumulator(Target);
    BeginArithmeticFlags;
    FNative.Move(jw64, JT1, JT0);
    FNative.Move(jw64, JT4, JImm(Mask40));
    FNative.Alu(jaAnd, jw64, JT1, JT4);
    FNative.Move(jw64, JT5, JS0);
    FNative.Alu(jaAnd, jw64, JT5, JT4);
    var NoCarry := FNative.NewLabel;
    if Subtract then
    begin
      FNative.Branch(jcBelow, jw64, JT1, JT5, NoCarry);
      FNative.Alu(jaOr, jw32, JT2, JImm(StatusC));
      FNative.Bind(NoCarry);
      FNative.Alu(jaSub, jw64, JT0, JS0);
    end
    else
    begin
      FNative.Alu(jaAdd, jw64, JT1, JT5);
      FNative.Branch(jcBelowEq, jw64, JT1, JT4, NoCarry);
      FNative.Alu(jaOr, jw32, JT2, JImm(StatusC));
      FNative.Bind(NoCarry);
      FNative.Alu(jaAdd, jw64, JT0, JS0);
    end;
    FNative.Move(jw64, JT1, JT0);
    Normalize40(jrT0);
    var NoOverflow := FNative.NewLabel;
    FNative.Branch(jcEq, jw64, JT1, JT0, NoOverflow);
    FNative.Alu(jaOr, jw32, JT2, JImm(StatusV or StatusStickyV));
    FNative.Bind(NoOverflow);
    if WriteResult then
      StoreAccumulator(Target);
    EmitValueFlags;
  end;

  procedure EmitShift(const Operation: TOperation);
  begin
    var Shift := 16;
    var Kind := jsShl;
    var Op := Operation.Value;
    case Op shr 12 of
      1:
        begin
          Shift := Op and $3F;
          if Op and $40 <> 0 then
          begin
            Shift := (64 - Shift) and 63;
            if Op and $80 <> 0 then
              Kind := jsSar
            else
              Kind := jsShr;
          end;
        end;
      9:
        Kind := jsSar;
      15:
        if Op and $0400 <> 0 then
          Kind := jsShr;
    end;
    LoadAccumulator(Operation.Target);
    if (Kind = jsShr) and (Shift <> 0) then
    begin
      FNative.Shift(jsShl, jw64, jrT0, 24);
      FNative.Shift(jsShr, jw64, jrT0, 24);
    end;
    if Shift <> 0 then
      FNative.Shift(Kind, jw64, jrT0, Shift);
    Normalize40(jrT0);
    StoreAccumulator(Operation.Target);
    BeginArithmeticFlags;
    EmitValueFlags;
  end;

  procedure EmitMultiply(Op: Word);
  begin
    var Family := Op shr 12;
    var Dest := Op shr 8 and 1;
    var Left, Right: Integer;
    var Accumulate := (Family = 14) or (Op and $FA00 = $F200);
    var MixedSign := Family in [10, 11];
    if Accumulate then
    begin
      var Source := Op shr 9 and 1;
      if Family = 15 then
      begin
        Left := 24 + Dest;
        Right := 26 + Dest;
      end
      else if Op and $0800 = 0 then
      begin
        Left := 24 + Source * 2;
        Right := 25 + Dest * 2;
      end
      else
      begin
        Left := 30 + Source;
        Right := 26 + Dest;
      end;
    end
    else
      case Family of
        8:
          begin
            Left := 26;
            Right := 26;
          end;
        9:
          begin
            Left := 24 + (Op shr 11 and 1);
            Right := Left + 2;
          end;
        10, 11:
          begin
            Left := 24 + (Op shr 12 and 1) * 2;
            Right := 25 + (Op shr 11 and 1) * 2;
          end;
      else
        Left := 30 + (Op shr 12 and 1);
        Right := 26 + (Op shr 11 and 1);
      end;
    // Sample the operands before the instruction can replace an accumulator.
    LoadRegisterW(jrT0, Left);
    LoadRegisterW(jrT1, Right);
    var ProductReady := FNative.NewLabel;
    if MixedSign and ((Left < 26) or (Right < 26)) then
    begin
      var Signed := FNative.NewLabel;
      FNative.BranchTest(jcEq, jw8, JMem(jrSelf, DSPSR * 2 + 1), JImm($80), Signed);
      if Left >= 26 then
      begin
        FNative.Shift(jsShl, jw32, jrT0, 16);
        FNative.Shift(jsSar, jw32, jrT0, 16);
      end;
      if Right >= 26 then
      begin
        FNative.Shift(jsShl, jw32, jrT1, 16);
        FNative.Shift(jsSar, jw32, jrT1, 16);
      end;
      FNative.Multiply32(jrT0, jrT1);
      if (Left >= 26) or (Right >= 26) then
        FNative.SignExtend(jw32, jrT0);
      FNative.Jump(ProductReady);
      FNative.Bind(Signed);
    end;
    FNative.Shift(jsShl, jw32, jrT0, 16);
    FNative.Shift(jsSar, jw32, jrT0, 16);
    FNative.Shift(jsShl, jw32, jrT1, 16);
    FNative.Shift(jsSar, jw32, jrT1, 16);
    FNative.Multiply32(jrT0, jrT1);
    FNative.SignExtend(jw32, jrT0);
    FNative.Bind(ProductReady);
    var Scaled := FNative.NewLabel;
    FNative.BranchTest(jcNe, jw8, JMem(jrSelf, DSPSR * 2 + 1), JImm($20), Scaled);
    FNative.Shift(jsShl, jw64, jrT0, 1);
    FNative.Bind(Scaled);
    if Accumulate then
    begin
      LoadProduct(jrT2);
      if Op and $0400 <> 0 then
        FNative.Alu(jaSub, jw64, JT2, JT0)
      else
        FNative.Alu(jaAdd, jw64, JT2, JT0);
      FNative.Move(jw64, JT0, JT2);
    end
    else if Family <> 8 then
    begin
      FNative.Move(jw64, JS1, JT0);
      case Op shr 9 and 3 of
        1, 3:
          begin
            LoadProduct(jrT0);
            if Op and $0400 = 0 then
              RoundAccumulatorValue;
            StoreAccumulator(Dest);
            BeginArithmeticFlags;
            EmitValueFlags;
          end;
        2:
          begin
            LoadProduct(jrS0);
            EmitAccumulatorArithmetic(Dest, False, True);
          end;
      end;
      FNative.Move(jw64, JT0, JS1);
    end;
    StoreProduct;
  end;

  procedure EmitRegisterShift(Op: Word);

    procedure ShiftByRegister(Kind: TJitShift);
    begin
      for var Bit := 0 to 5 do
      begin
        var Step := 1 shl Bit;
        var Next := FNative.NewLabel;
        FNative.BranchTest(jcEq, jw32, JT4, JImm(Step), Next);
        FNative.Shift(Kind, jw64, jrT0, Step);
        FNative.Bind(Next);
      end;
    end;

  begin
    var Dest := Op shr 8 and 1;
    var Source: Integer;
    var RightShiftKind := jsShr;
    if Op shr 12 = 0 then
    begin
      Dest := 0;
      Source := 31;
      if Op and 1 <> 0 then
        RightShiftKind := jsSar;
    end
    else if Op and $0C00 = $0C00 then
    begin
      Source := 31 - Dest;
      if Op and $0200 <> 0 then
        RightShiftKind := jsSar;
    end
    else
    begin
      Source := 26 + (Op shr 9 and 1);
      if Op and $0800 <> 0 then
        RightShiftKind := jsSar;
    end;
    LoadRegisterW(jrT4, Source);
    FNative.Move(jw32, JT5, JT4);
    FNative.Alu(jaAnd, jw32, JT4, JImm($3F));
    LoadAccumulator(Dest);
    var LeftShift := FNative.NewLabel;
    var RightShift := FNative.NewLabel;
    var Shifted := FNative.NewLabel;
    FNative.Branch(jcEq, jw32, JT4, JImm(0), Shifted);
    if Op shr 12 = 0 then
      FNative.BranchTest(jcEq, jw32, JT5, JImm($40), RightShift)
    else
      FNative.BranchTest(jcEq, jw32, JT5, JImm($40), LeftShift);
    // When the encoded count is negative, its magnitude is 64 minus the low six bits.
    FNative.Move(jw32, JT1, JImm(64));
    FNative.Alu(jaSub, jw32, JT1, JT4);
    FNative.Move(jw32, JT4, JT1);
    if Op shr 12 = 0 then
      FNative.Jump(LeftShift);
    FNative.Bind(RightShift);
    if RightShiftKind = jsShr then
    begin
      FNative.Shift(jsShl, jw64, jrT0, 24);
      FNative.Shift(jsShr, jw64, jrT0, 24);
    end;
    ShiftByRegister(RightShiftKind);
    FNative.Jump(Shifted);
    FNative.Bind(LeftShift);
    ShiftByRegister(jsShl);
    FNative.Bind(Shifted);
    Normalize40(jrT0);
    StoreAccumulator(Dest);
    BeginArithmeticFlags;
    EmitValueFlags;
  end;

  procedure EmitRegisterLogic(Op: Word);
  begin
    var Dest := Op shr 8 and 1;
    var Source := 26 + (Op shr 9 and 1);
    var Logic: TJitAlu;
    case Op and $FC80 of
      $3000:
        Logic := jaXor;
      $3400:
        Logic := jaAnd;
      $3800:
        Logic := jaOr;
    else
      Source := 31 - Dest;
      case Op and $FE80 of
        $3080, $3280:
          Logic := jaXor;
        $3C00:
          Logic := jaAnd;
      else
        Logic := jaOr;
      end;
    end;
    LoadRegisterW(jrT0, 30 + Dest);
    if Op and $FE80 = $3280 then
      FNative.Alu(jaXor, jw32, JT0, JImm($FFFF))
    else
    begin
      LoadRegisterW(jrT1, Source);
      FNative.Alu(Logic, jw32, JT0, JT1);
    end;
    StoreRegisterW(30 + Dest);
    LoadAccumulator(Dest);
    BeginArithmeticFlags;
    EmitValueFlags;
  end;

  procedure EmitRegisterArithmetic(Op: Word);
  const
    Sign40 = Int64($8000000000);

    procedure LoadSignedMiddle(Index: Integer);
    begin
      LoadRegisterW(jrT0, Index);
      FNative.Shift(jsShl, jw32, jrT0, 16);
      FNative.SignExtend(jw32, jrT0);
    end;

    procedure LoadSource;
    begin
      case Op and $0600 of
        $0000, $0200:
          begin
            var Axis := Op shr 9 and 1;
            LoadRegisterW(jrT0, 26 + Axis);
            FNative.Shift(jsShl, jw32, jrT0, 16);
            LoadRegisterW(jrT1, 24 + Axis);
            FNative.Alu(jaOr, jw32, JT0, JT1);
            FNative.SignExtend(jw32, jrT0);
          end;
        $0400:
          LoadAccumulator(1 - (Op shr 8 and 1));
        $0600:
          LoadProduct(jrT0);
      end;
    end;

    procedure ApplyArithmetic(Dest: Integer; Subtract, WriteResult: Boolean);
    begin
      FNative.Move(jw64, JS0, JT0);
      EmitAccumulatorArithmetic(Dest, Subtract, WriteResult);
    end;

    procedure WriteValue(Dest: Integer);
    begin
      Normalize40(jrT0);
      StoreAccumulator(Dest);
      BeginArithmeticFlags;
      EmitValueFlags;
    end;

  begin
    var Dest := Op shr 8 and 1;
    if Op = $8200 then
    begin
      LoadAccumulator(1);
      ApplyArithmetic(0, True, False);
    end
    else if Op and $FE00 = $8600 then
    begin
      LoadSignedMiddle(26 + Dest);
      BeginArithmeticFlags;
      EmitValueFlags;
    end
    else if Op and $F700 = $A100 then
    begin
      Dest := Op shr 11 and 1;
      LoadAccumulator(Dest);
      BeginArithmeticFlags;
      var NonNegative := FNative.NewLabel;
      var InRange := FNative.NewLabel;
      FNative.Branch(jcGe, jw64, JT0, JImm(0), NonNegative);
      FNative.Move(jw64, JT1, JImm(-Sign40));
      FNative.Branch(jcNe, jw64, JT0, JT1, InRange);
      FNative.Alu(jaOr, jw32, JT2, JImm(StatusV or StatusStickyV));
      StoreAccumulator(Dest);
      FNative.Jump(NonNegative);
      FNative.Bind(InRange);
      FNative.Move(jw64, JT1, JImm(0));
      FNative.Alu(jaSub, jw64, JT1, JT0);
      FNative.Move(jw64, JT0, JT1);
      StoreAccumulator(Dest);
      FNative.Bind(NonNegative);
      EmitValueFlags;
    end
    else if Op and $E700 = $C100 then
    begin
      LoadSignedMiddle(26 + (Op shr 12 and 1));
      ApplyArithmetic(Op shr 11 and 1, True, False);
    end
    else if Op shr 11 in [8, 10, 12] then
    begin
      LoadSignedMiddle(24 + (Op shr 9 and 3));
      if Op shr 12 = 6 then
        WriteValue(Dest)
      else
        ApplyArithmetic(Dest, Op shr 12 = 5, True);
    end
    else
      case Op shr 9 of
        $24..$27, $2C..$2F:
          begin
            LoadSource;
            ApplyArithmetic(Dest, Op and $1000 <> 0, True);
          end;
        $34..$37:
          begin
            LoadSource;
            WriteValue(Dest);
          end;
        $38, $39:
          begin
            LoadRegisterW(jrT0, 24 + (Op shr 9 and 1));
            ApplyArithmetic(Dest, False, True);
          end;
        $3A..$3D:
          begin
            var Amount := 1;
            if Op and $0200 = 0 then
              Amount := $10000;
            FNative.Move(jw64, JT0, JImm(Amount));
            ApplyArithmetic(Dest, Op and $0800 <> 0, True);
          end;
        $3E, $3F:
          begin
            if Op and $0200 = 0 then
              LoadAccumulator(Dest)
            else
              LoadProduct(jrT0);
            FNative.Move(jw64, JT1, JImm(0));
            FNative.Alu(jaSub, jw64, JT1, JT0);
            FNative.Move(jw64, JT0, JT1);
            WriteValue(Dest);
          end;
        $42:
          if Op = $8400 then
          begin
            StoreWord(jrSelf, 20, 0);
            StoreWord(jrSelf, 21, $FFF0);
            StoreWord(jrSelf, 22, $00FF);
            StoreWord(jrSelf, 23, $0010);
          end
          else
          begin
            LoadProduct(jrT0);
            BeginArithmeticFlags;
            EmitValueFlags;
          end;
        $7C, $7D, $7F:
          begin
            LoadProduct(jrT0);
            FNative.Move(jw64, JS0, JT0);
            RoundAccumulatorValue;
            BeginArithmeticFlags;
            if Op and $FC00 = $F800 then
            begin
              FNative.Move(jw64, JS1, JT0);
              LoadSignedMiddle(26 + (Op shr 9 and 1));
              FNative.Alu(jaAdd, jw64, JT0, JS1);
              Normalize40(jrT0);
              FNative.Move(jw64, JT4, JImm(Int64($FFFFFFFFFF)));
              FNative.Move(jw64, JT1, JS0);
              FNative.Alu(jaAnd, jw64, JT1, JT4);
              FNative.Move(jw64, JT3, JT0);
              FNative.Alu(jaAnd, jw64, JT3, JT4);
              var NoCarry := FNative.NewLabel;
              FNative.Branch(jcAboveEq, jw64, JT3, JT1, NoCarry);
              FNative.Alu(jaOr, jw32, JT2, JImm(StatusC));
              FNative.Bind(NoCarry);
            end;
            StoreAccumulator(Dest);
            EmitValueFlags;
          end;
        $7E:
          begin
            LoadAccumulator(Dest);
            RoundAccumulatorValue;
            StoreAccumulator(Dest);
            BeginArithmeticFlags;
            EmitValueFlags;
          end;
      end;
  end;

  procedure EmitStackPush(Stack: Integer; const Value: TJitOp);
  begin
    FNative.Move(jw32, JT6, Value);
    FNative.Move(jw64, JT4, JImm(NativeInt(FStackIndex + Stack)));
    FNative.Move(jw8, JT2, JMem(jrT4, 0));
    FNative.Alu(jaAdd, jw32, JT2, JImm(1));
    FNative.Alu(jaAnd, jw32, JT2, JImm(31));
    FNative.Move(jw8, JMem(jrT4, 0), JT2);
    FNative.Shift(jsShl, jw32, jrT2, 1);
    FNative.Move(jw64, JT5, JImm((NativeInt(FStack) + Stack * 32 * SizeOf(Word))));
    FNative.Alu(jaAdd, jw64, JT5, JT2);
    CopyWord(jrT5, 0, jrSelf, 12 + Stack);
    FNative.Move(jw32, JT0, JT6);
    StoreRegisterW(12 + Stack);
  end;

  procedure EmitStackPop(Stack: Integer);
  begin
    LoadRegisterW(jrT6, 12 + Stack);
    FNative.Move(jw64, JT4, JImm(NativeInt(FStackIndex + Stack)));
    FNative.Move(jw8, JT2, JMem(jrT4, 0));
    FNative.Move(jw32, JT1, JT2);
    FNative.Alu(jaSub, jw32, JT1, JImm(1));
    FNative.Alu(jaAnd, jw32, JT1, JImm(31));
    FNative.Move(jw8, JMem(jrT4, 0), JT1);
    FNative.Shift(jsShl, jw32, jrT2, 1);
    FNative.Move(jw64, JT5, JImm((NativeInt(FStack) + Stack * 32 * SizeOf(Word))));
    FNative.Alu(jaAdd, jw64, JT5, JT2);
    CopyWord(jrSelf, 12 + Stack, jrT5, 0);
  end;

  procedure EmitRegisterRead(Index: Integer);
  begin
    if Index in [12..15] then
    begin
      EmitStackPop(Index - 12);
      FNative.Move(jw32, JT0, JT6);
    end
    else
      ReadAccumulatorRegister(Index);
  end;

  procedure EmitRegisterWrite(Index: Integer);
  begin
    case Index of
      12..15:
        EmitStackPush(Index - 12, JT0);
      16, 17:
        begin
          FNative.Shift(jsShl, jw32, jrT0, 24);
          FNative.Shift(jsSar, jw32, jrT0, 24);
          StoreRegisterW(Index);
        end;
      DSPCR:
        begin
          FNative.Alu(jaAnd, jw32, JT0, JImm($FF));
          StoreRegisterW(Index);
        end;
      DSPSR:
        begin
          FNative.Alu(jaAnd, jw32, JT0, JImm($FEFF));
          StoreRegisterW(Index);
        end;
      30, 31:
        begin
          var Narrow := FNative.NewLabel;
          var Done := FNative.NewLabel;
          FNative.BranchTest(jcEq, jw8, JMem(jrSelf, DSPSR * 2 + 1), JImm(StatusWide shr 8), Narrow);
          FNative.Shift(jsShl, jw32, jrT0, 16);
          FNative.Shift(jsShl, jw64, jrT0, 32);
          FNative.Shift(jsSar, jw64, jrT0, 32);
          StoreAccumulator(Index - 30);
          FNative.Jump(Done);
          FNative.Bind(Narrow);
          StoreRegisterW(Index);
          FNative.Bind(Done);
        end;
    else
      StoreRegisterW(Index);
    end;
  end;

  procedure EmitInstructionLoad(const Operation: TOperation; NextPC: Word);
  begin
    LoadRegisterW(jrT2, Operation.Source);
    var RAM := FNative.NewLabel;
    var ReadWord := FNative.NewLabel;
    var InvalidAddress := FNative.NewLabel;
    FNative.Branch(jcBelow, jw32, JT2, JImm($1000), RAM);
    FNative.Move(jw32, JT5, JT2);
    FNative.Alu(jaAnd, jw32, JT5, JImm($F000));
    FNative.Branch(jcNe, jw32, JT5, JImm($8000), InvalidAddress);
    FNative.Alu(jaAnd, jw32, JT2, JImm($FFF));
    FNative.Move(jw64, JT5, JImm(NativeInt(FInstructionROM)));
    FNative.Jump(ReadWord);
    FNative.Bind(RAM);
    FNative.Move(jw64, JT5, JImm(NativeInt(FInstructionRAM)));
    FNative.Bind(ReadWord);
    FNative.Shift(jsShl, jw32, jrT2, 1);
    FNative.Alu(jaAdd, jw64, JT5, JT2);
    LoadWord(jrT0, jrT5, 0);
    EmitRegisterWrite(Operation.Target);
    if Operation.Value <> 0 then
    begin
      case Operation.Value of
        1:
          EmitAddressChange(Operation.Source, -1, -1);
        2:
          EmitAddressChange(Operation.Source, -1, 1);
        3:
          EmitAddressChange(Operation.Source, Operation.Source + 4, 1);
      end;
      StoreRegisterW(Operation.Source);
    end;
    FinishBlock(JImm(NextPC));
    FNative.Bind(InvalidAddress);
    FinishBlock(JImm(DSPNativeNotExecuted));
  end;

  procedure EmitBranch(const Operation: TOperation; FallThrough: Integer);
  const
    Masks: array[4..14] of Byte = (StatusZ, StatusZ, StatusC, StatusC, StatusAS, StatusAS,
      StatusAS or StatusTB, StatusAS or StatusTB, StatusLZ, StatusLZ, StatusV);
  begin
    var Condition := Operation.Source;
    var Taken := FNative.NewLabel;
    var NotTaken := FNative.NewLabel;
    FNative.Move(jw8, JT0, JMem(jrSelf, DSPSR * 2));
    if Condition = 15 then
      FNative.Jump(Taken)
    else if Condition < 4 then
    begin
      FNative.Move(jw32, JT1, JT0);
      FNative.Shift(jsShr, jw32, jrT1, 2);
      FNative.Alu(jaXor, jw32, JT1, JT0);
      FNative.Alu(jaAnd, jw32, JT1, JImm(StatusV));
      if Condition >= 2 then
      begin
        FNative.Alu(jaAnd, jw32, JT0, JImm(StatusZ));
        FNative.Alu(jaOr, jw32, JT1, JT0);
      end;
      if Odd(Condition) then
        FNative.BranchTest(jcNe, jw32, JT1, JImm(StatusV or StatusZ), Taken)
      else
        FNative.BranchTest(jcEq, jw32, JT1, JImm(StatusV or StatusZ), Taken);
    end
    else if Condition = 10 then
    begin
      FNative.BranchTest(jcEq, jw32, JT0, JImm(Masks[Condition]), NotTaken);
      FNative.BranchTest(jcEq, jw32, JT0, JImm(StatusZ), Taken);
    end
    else if Condition = 11 then
    begin
      FNative.BranchTest(jcEq, jw32, JT0, JImm(Masks[Condition]), Taken);
      FNative.BranchTest(jcNe, jw32, JT0, JImm(StatusZ), Taken);
    end
    else if Odd(Condition) or (Condition = 14) then
      FNative.BranchTest(jcNe, jw32, JT0, JImm(Masks[Condition]), Taken)
    else
      FNative.BranchTest(jcEq, jw32, JT0, JImm(Masks[Condition]), Taken);
    FNative.Bind(NotTaken);
    FinishBlock(JImm(FallThrough), FallThroughLink);
    FNative.Bind(Taken);
    case Operation.Kind of
      TOperationKind.Call:
        begin
          EmitStackPush(0, JImm(FallThrough));
          FinishBlock(JImm(Operation.Target), TakenLink);
        end;
      TOperationKind.RegisterBranch:
        begin
          if Operation.Value <> 0 then
            EmitStackPush(0, JImm(FallThrough));
          LoadRegisterW(jrT0, Operation.Target);
          FinishBlock(JT0);
        end;
      TOperationKind.Return:
        begin
          if Operation.Value <> 0 then
          begin
            EmitStackPop(1);
            FNative.Move(jw32, JT0, JT6);
            StoreRegisterW(DSPSR);
          end;
          EmitStackPop(0);
          FinishBlock(JT6);
        end;
    else
      FinishBlock(JImm(Operation.Target), TakenLink);
    end;
  end;

begin
  TrackParallelWrites := False;
  var Count := 0;
  var PC := StartPC;
  var LastWord := StartPC;
  while (Count < Length(Operations)) and (PC and $7000 = 0) do
  begin
    var Width: Integer;
    if not Decode(PC, Operations[Count], Width) then
      Break;
    // An I/O port can signal an interrupt or replace IRAM. Finish this
    // instruction before allowing the dispatcher to enter another block.
    var Isolated := (Operations[Count].Kind in [TOperationKind.IndirectMemory, TOperationKind.AbsolutePort,
        TOperationKind.LoadInstruction]) or
      (Operations[Count].Extension >= $20);
    if (Count <> 0) and Isolated then
      Break;
    LastWord := Word(PC + Operations[Count].Size - 1);
    Inc(PC, Width);
    Inc(Count);
    if (LastWord = LoopEnd) or Isolated or
      (Operations[Count - 1].Kind in [TOperationKind.Halt, TOperationKind.Jump, TOperationKind.Call,
        TOperationKind.RegisterBranch, TOperationKind.Return, TOperationKind.LoopSetup]) then
      Break;
  end;
  if (Count <> 0) and not FNative.Room(16384) then
    ResetNativeCode;
  Block^ := Default(TNativeBlock);
  Block^.Analyzed := True;
  if Count = 0 then
    Exit;
  var Last := Operations[Count - 1];
  Block^.Count := Count;
  var ParallelMemory := Operations[0].Extension >= $20;
  Block^.LastWord := LastWord;
  if Last.Kind = TOperationKind.LoopSetup then
    Block^.Flags := DSPDispatchLoop;
  if ParallelMemory or (Operations[0].Kind in [TOperationKind.IndirectMemory, TOperationKind.AbsolutePort]) then
    Block^.Flags := Block^.Flags or DSPDispatchHardware;
  FallThroughLink := nil;
  TakenLink := nil;
  if (Block^.Flags = 0) and not (Last.Kind in [TOperationKind.Halt, TOperationKind.LoadInstruction]) then
  begin
    FallThroughLink := PrepareLink(PC);
    if Last.Kind in [TOperationKind.Jump, TOperationKind.Call] then
      TakenLink := PrepareLink(Last.Target);
  end;
  Block^.Code := FNative.Here;
  var EntryLink := FNativeLinks^[DSPBlockIndex(StartPC)];
  FNative.ForgetLabels;
  if ParallelMemory then
    ParallelExit := FNative.NewLabel;
  for var Index := 0 to Count - 1 do
  begin
    var Operation := Operations[Index];
    var ExtensionTarget := -1;
    var Memory: TDSPMemoryExtension;
    if ParallelMemory then
    begin
      Memory := DSPDecodeMemoryExtension(Operation.Extension);
      StageMemoryExtension(Memory, PC);
      TrackParallelWrites := Memory.LoadDestination >= 30;
    end
    else if Operation.Extension >= 4 then
      ExtensionTarget := ReadRegisterExtension(Operation.Extension);
    case Operation.Kind of
      TOperationKind.LoadImmediate:
        begin
          FNative.Move(jw32, JT0, JImm(Operation.Value));
          EmitRegisterWrite(Operation.Target);
        end;
      TOperationKind.MoveRegister:
        begin
          EmitRegisterRead(Operation.Source);
          EmitRegisterWrite(Operation.Target);
        end;
      TOperationKind.LoadInstruction:
        EmitInstructionLoad(Operation, PC);
      TOperationKind.LoadRAM:
        begin
          LoadWord(jrT0, jrCtx, Operation.Value);
          EmitRegisterWrite(Operation.Target);
        end;
      TOperationKind.StoreRAM:
        begin
          EmitRegisterRead(Operation.Source);
          StoreWordFromT0(jrCtx, Operation.Value);
        end;
      TOperationKind.StoreImmediate:
        StoreWord(jrCtx, Operation.Target, Operation.Value);
      TOperationKind.SetStatus, TOperationKind.ClearStatus:
        for var ByteIndex := 0 to 1 do
        begin
          var Mask := Byte(Operation.Value shr (ByteIndex * 8));
          if Mask = 0 then
            Continue;
          var Status := JMem(jrSelf, DSPSR * 2 + ByteIndex);
          if Operation.Kind = TOperationKind.SetStatus then
            FNative.Alu(jaOr, jw8, Status, JImm(Mask))
          else
            FNative.Alu(jaAnd, jw8, Status, JImm(not Mask));
        end;
      TOperationKind.ClearAccumulator:
        begin
          FNative.Move(jw64, JT0, JImm(0));
          StoreAccumulator(Operation.Target);
          var Status := JMem(jrSelf, DSPSR * 2);
          FNative.Alu(jaAnd, jw8, Status, JImm($C0));
          FNative.Alu(jaOr, jw8, Status, JImm(StatusZ or StatusTB));
        end;
      TOperationKind.TestAccumulator:
        begin
          LoadAccumulator(Operation.Target);
          BeginArithmeticFlags;
          EmitValueFlags;
        end;
      TOperationKind.AddImmediate, TOperationKind.CompareImmediate:
        begin
          FNative.Move(jw64, JS0, JImm(Operation.Value));
          var Subtract := Operation.Kind = TOperationKind.CompareImmediate;
          EmitAccumulatorArithmetic(Operation.Target, Subtract, not Subtract);
        end;
      TOperationKind.ShiftAccumulator:
        EmitShift(Operation);
      TOperationKind.ShiftRegister:
        EmitRegisterShift(Operation.Value);
      TOperationKind.LogicRegister:
        EmitRegisterLogic(Operation.Value);
      TOperationKind.Multiply:
        EmitMultiply(Operation.Value);
      TOperationKind.ArithmeticRegister:
        EmitRegisterArithmetic(Operation.Value);
      TOperationKind.IndirectMemory:
        EmitIndirectMemory(Operation.Value, StartPC, PC);
      TOperationKind.AbsolutePort:
        EmitAbsolutePort(Operation, PC);
      TOperationKind.TestBits:
        begin
          LoadRegisterW(jrT0, 30 + Operation.Target);
          FNative.Alu(jaAnd, jw32, JT0, JImm(Operation.Value));
          var Expected := 0;
          if Operation.Source = $40 then
            Expected := Operation.Value;
          var Status := JMem(jrSelf, DSPSR * 2);
          FNative.Alu(jaAnd, jw8, Status, JImm(Byte(not StatusLZ)));
          var Done := FNative.NewLabel;
          FNative.Branch(jcNe, jw32, JT0, JImm(Expected), Done);
          FNative.Alu(jaOr, jw8, Status, JImm(StatusLZ));
          FNative.Bind(Done);
        end;
      TOperationKind.AdjustAddress:
        begin
          EmitAddressChange(Operation.Target, Operation.Source, Operation.Value);
          StoreRegisterW(Operation.Target);
        end;
      TOperationKind.LogicImmediate:
        begin
          var Logic: TJitAlu;
          case Operation.Source of
            $20:
              Logic := jaXor;
            $40:
              Logic := jaAnd;
          else
            Logic := jaOr;
          end;
          var IndexByte := (30 + Operation.Target) * 2;
          FNative.Alu(Logic, jw8, JMem(jrSelf, IndexByte), JImm(Byte(Operation.Value)));
          FNative.Alu(Logic, jw8, JMem(jrSelf, IndexByte + 1), JImm(Byte(Operation.Value shr 8)));
          LoadAccumulator(Operation.Target);
          BeginArithmeticFlags;
          EmitValueFlags;
        end;
    end;
    TrackParallelWrites := False;
    if ParallelMemory then
      CommitMemoryExtension(Memory)
    else if ExtensionTarget >= 0 then
    begin
      FNative.Move(jw32, JT0, JS2);
      StoreRegisterW(ExtensionTarget);
    end;
  end;
  case Last.Kind of
    TOperationKind.Jump, TOperationKind.Call, TOperationKind.RegisterBranch, TOperationKind.Return:
      EmitBranch(Last, PC);
    TOperationKind.Halt:
      FinishBlock(JImm(PC or DSPNativeHalt));
    TOperationKind.LoopSetup:
      begin
        FNative.Call(@StartLoop, [JImm(NativeInt(Self)), JImm(PC), JImm(Last.Target), JImm(Last.Value)]);
        FinishBlock(JT0);
      end;
    TOperationKind.IndirectMemory, TOperationKind.AbsolutePort, TOperationKind.LoadInstruction:
      ; // Exits emitted above.
  else
    FinishBlock(JImm(PC), FallThroughLink);
  end;
  if ParallelMemory then
  begin
    FNative.Bind(ParallelExit);
    FinishBlock(JImm(DSPNativeNotExecuted));
  end;
  FNative.Flush;
  if EntryLink.Entry <> nil then
    FNative.Redirect(EntryLink.JumpSite, NativeInt(Block^.Code) - NativeInt(FNative.Base));
end;

function TGameCubeDSPRecompiler.Run(StartPC: Word; Instructions: UInt64; out NextPC: Word; out Halted: Boolean; LoopEnd: Integer): UInt64;
begin
  Result := 0;
  NextPC := StartPC;
  Halted := False;
  FLastNativeWord := -1;
  if FNative = nil then
    Exit;
  FDispatch := Default(TDispatchState);
  FDispatch.Status := StartPC;
  FDispatch.LoopEnd := LoopEnd;
  FDispatch.LastWord := -1;
  FDispatch.Budget := Instructions;
  while (FDispatch.Budget <> 0) and (NextPC and $7000 = 0) do
  begin
    var Block: PNativeBlock := @FNativeBlocks^[DSPBlockIndex(NextPC)];
    if not Block^.Analyzed or ((Block^.Code <> nil) and
      (LoopEnd >= NextPC) and (LoopEnd < Integer(Block^.LastWord))) then
      Compile(NextPC, Block, LoopEnd);
    if Block^.Code = nil then
    begin
      // The callout owns the instruction's clock, including hardware effects.
      if (FDispatch.Retired <> 0) or not Assigned(FExecute) then
        Break;
      if Block^.Callout = nil then
        CompileCallout(NextPC, Block);
      var CalloutState := Invoke(Block^.Callout);
      NextPC := Word(CalloutState);
      Halted := CalloutState and DSPNativeHalt <> 0;
      Exit(1);
    end;
    var Before := FDispatch.Retired;
    Invoke(FDispatchEntry);
    NextPC := Word(FDispatch.Status);
    Halted := FDispatch.Status and DSPNativeHalt <> 0;
    if (FDispatch.Stop <> 0) or (FDispatch.Retired = Before) then
      Break;
  end;
  Result := FDispatch.Retired;
  FLastNativeWord := FDispatch.LastWord;
end;

end.

