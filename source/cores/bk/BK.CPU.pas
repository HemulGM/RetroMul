unit BK.CPU;

interface

uses
  System.SysUtils;

type
  EBKBusTimeout = class(Exception);

  TBKBus = class abstract
  public
    function Read(Address: Word; ByteAccess: Boolean): Word; virtual; abstract;
    procedure Write(Address, Value: Word; ByteAccess: Boolean); virtual; abstract;
    procedure ResetDevices; virtual; abstract;
    function TapeRequest(Address: Word): Boolean; virtual;
    function TakeInterrupt(Maskable: Boolean): Word; virtual; abstract;
  end;

  TBKCPUState = packed record
    Registers: array[0..7] of Word;
    PSW: Word;
    Waiting, Stopped, TraceDeferred, BranchCarryCleared: Boolean;
  end;

  TBKCPU = class
  private
    type
      TOperand = record
        Address: Word;
        RegisterIndex: Integer;
      end;
  private
    FBus: TBKBus;
    FState: TBKCPUState;
    function Fetch: Word;
    function Pop: Word;
    procedure Push(Value: Word);
    procedure Trap(Vector: Word);
    function Resolve(Specifier: Word; ByteAccess: Boolean): TOperand;
    function ReadOperand(const Operand: TOperand; ByteAccess: Boolean): Word;
    procedure WriteOperand(const Operand: TOperand; Value: Word; ByteAccess: Boolean; ExtendSign: Boolean = False);
    procedure SetFlag(Flag: Word; Enabled: Boolean);
    procedure SetNZ(Value, Sign: Integer);
    function Branch(Opcode: Word; out Taken: Boolean): Boolean;
    function DoubleOperand(Opcode: Word): Integer;
    function SingleOperand(Opcode: Word): Integer;
    function Execute(Opcode: Word): Integer;
  public
    constructor Create(Bus: TBKBus);
    procedure Reset(Entry: Word);
    procedure StartProgram(Entry: Word);
    function Step: Integer;
    property State: TBKCPUState read FState write FState;
  end;

implementation

const
  CarryFlag = $01;
  OverflowFlag = $02;
  ZeroFlag = $04;
  NegativeFlag = $08;
  TraceFlag = $10;
  SP = 6;
  PC = 7;
  SourceCycles: array[0..7] of Integer = (0, 12, 12, 24, 16, 20, 20, 28);
  DestinationCycles: array[0..7] of Integer = (0, 20, 20, 32, 24, 36, 32, 40);
  BothMemoryCycles: array[0..7] of Integer = (4, 16, 20, 24, 16, 24, 24, 36);

function TBKBus.TapeRequest(Address: Word): Boolean;
begin
  Result := False;
end;

constructor TBKCPU.Create(Bus: TBKBus);
begin
  inherited Create;
  FBus := Bus;
end;

procedure TBKCPU.Reset(Entry: Word);
begin
  FState := Default(TBKCPUState);
  FState.Registers[PC] := Entry;
  FState.PSW := $E0;
end;

procedure TBKCPU.StartProgram(Entry: Word);
begin
  FState.Registers[PC] := Entry;
  FState.PSW := 0;
  FState.Waiting := False;
  FState.Stopped := False;
  FState.TraceDeferred := False;
  FState.BranchCarryCleared := False;
end;

function TBKCPU.Fetch: Word;
begin
  var Address := FState.Registers[PC];
  Result := FBus.Read(Address, False);
  FState.Registers[PC] := (Integer(Address) + 2) and $FFFF;
end;

procedure TBKCPU.Push(Value: Word);
begin
  FState.Registers[SP] := (Integer(FState.Registers[SP]) - 2) and $FFFF;
  FBus.Write(FState.Registers[SP], Value, False);
end;

function TBKCPU.Pop: Word;
begin
  Result := FBus.Read(FState.Registers[SP], False);
  FState.Registers[SP] := (Integer(FState.Registers[SP]) + 2) and $FFFF;
end;

procedure TBKCPU.Trap(Vector: Word);
begin
  FState.Waiting := False;
  FState.BranchCarryCleared := False;
  Push(FState.PSW);
  Push(FState.Registers[PC]);
  FState.Registers[PC] := FBus.Read(Vector, False);
  FState.PSW := FBus.Read(Vector + 2, False) and $FF;
end;

function TBKCPU.Resolve(Specifier: Word; ByteAccess: Boolean): TOperand;
begin
  var RegisterIndex := Specifier and 7;
  var Mode := (Specifier shr 3) and 7;
  Result.Address := FState.Registers[RegisterIndex];
  Result.RegisterIndex := -1;
  var Stride := 2;
  if ByteAccess and (RegisterIndex < SP) and ((Mode and 1) = 0) then
    Stride := 1;
  case Mode of
    0:
      Result.RegisterIndex := RegisterIndex;
    2, 3:
      FState.Registers[RegisterIndex] := (Integer(Result.Address) + Stride) and $FFFF;
    4, 5:
      begin
        Result.Address := (Integer(Result.Address) - Stride) and $FFFF;
        FState.Registers[RegisterIndex] := Result.Address;
      end;
    6, 7:
      begin
        var Displacement := Fetch;
        Result.Address := (Integer(FState.Registers[RegisterIndex]) + Displacement) and $FFFF;
      end;
  end;
  if Mode in [3, 5, 7] then
    Result.Address := FBus.Read(Result.Address, False);
end;

function TBKCPU.ReadOperand(const Operand: TOperand; ByteAccess: Boolean): Word;
begin
  if Operand.RegisterIndex < 0 then
    Exit(FBus.Read(Operand.Address, ByteAccess));
  Result := FState.Registers[Operand.RegisterIndex];
  if ByteAccess then
    Result := Result and $FF;
end;

procedure TBKCPU.WriteOperand(const Operand: TOperand; Value: Word; ByteAccess, ExtendSign: Boolean);
begin
  if Operand.RegisterIndex < 0 then
  begin
    FBus.Write(Operand.Address, Value, ByteAccess);
    Exit;
  end;
  if ByteAccess then
  begin
    Value := Value and $FF;
    if not ExtendSign then
      Value := Value or (FState.Registers[Operand.RegisterIndex] and $FF00)
    else if (Value and $80) <> 0 then
      Value := Value or $FF00;
  end;
  FState.Registers[Operand.RegisterIndex] := Value;
end;

procedure TBKCPU.SetFlag(Flag: Word; Enabled: Boolean);
begin
  if Enabled then
    FState.PSW := FState.PSW or Flag
  else
    FState.PSW := FState.PSW and not Flag;
end;

procedure TBKCPU.SetNZ(Value, Sign: Integer);
begin
  SetFlag(NegativeFlag, (Value and Sign) <> 0);
  SetFlag(ZeroFlag, Value = 0);
end;

function TBKCPU.Branch(Opcode: Word; out Taken: Boolean): Boolean;
begin
  var N := (FState.PSW and NegativeFlag) <> 0;
  var Z := (FState.PSW and ZeroFlag) <> 0;
  var V := (FState.PSW and OverflowFlag) <> 0;
  var C := ((FState.PSW and CarryFlag) <> 0) and not FState.BranchCarryCleared;
  Result := True;
  case Opcode and $FF00 of
    $0100:
      Taken := True; // BR
      $0200:
      Taken := not Z;
    $0300:
      Taken := Z;
    $0400:
      Taken := N = V;
    $0500:
      Taken := N <> V;
    $0600:
      Taken := not Z and (N = V);
    $0700:
      Taken := Z or (N <> V);
    $8000:
      Taken := not N;
    $8100:
      Taken := N;
    $8200:
      Taken := not C and not Z;
    $8300:
      Taken := C or Z;
    $8400:
      Taken := not V;
    $8500:
      Taken := V;
    $8600:
      Taken := not C;
    $8700:
      Taken := C;
  else
    Taken := False;
    Result := False;
  end;
end;

function TBKCPU.DoubleOperand(Opcode: Word): Integer;
begin
  FState.BranchCarryCleared := False;
  var Operation := Opcode shr 12;
  var ByteAccess := Operation in [9..13];
  var Mask := $FFFF;
  if ByteAccess then
    Mask := $FF;
  var Sign := (Mask + 1) shr 1;
  var Source := Resolve(Opcode shr 6, ByteAccess);
  var S: Integer := ReadOperand(Source, ByteAccess);
  var Destination := Resolve(Opcode, ByteAccess);
  var D: Integer := 0;
  if Operation in [9, 2..6, 10..14] then
    D := ReadOperand(Destination, ByteAccess);

  var Value: Integer;
  var Carry := False;
  var Overflow := False;
  case Operation of
    1, 9:
      Value := S; // MOV, MOVB
      2, 10: // CMP, CMPB
      begin
        Value := S - D;
        Carry := S < D;
        Overflow := ((S xor D) and (S xor Value) and Sign) <> 0;
      end;
    3, 11:
      Value := D and S; // BIT
      4, 12:
      Value := D and not S; // BIC
      5, 13:
      Value := D or S; // BIS
      6: // ADD
      begin
        Value := D + S;
        Carry := Value > Mask;
        Overflow := ((D xor Value) and (S xor Value) and Sign) <> 0;
      end;
  else // SUB
    Value := D - S;
    Carry := D < S;
    Overflow := ((D xor S) and (D xor Value) and Sign) <> 0;
  end;
  Value := Value and Mask;
  if not (Operation in [2, 3, 10, 11]) then
    WriteOperand(Destination, Value, ByteAccess, Operation = 9);
  SetNZ(Value, Sign);
  SetFlag(OverflowFlag, Overflow);
  FState.BranchCarryCleared := (Operation = 9) and (Destination.RegisterIndex >= 0);
  if Operation in [2, 6, 10, 14] then
    SetFlag(CarryFlag, Carry);

  var SourceMode := (Opcode shr 9) and 7;
  var DestinationMode := (Opcode shr 3) and 7;
  Result := 12 + SourceCycles[SourceMode];
  if SourceMode <> 0 then
    Inc(Result, BothMemoryCycles[DestinationMode])
  else
    Inc(Result, DestinationCycles[DestinationMode]);
end;

function TBKCPU.SingleOperand(Opcode: Word): Integer;
begin
  var Operation := (Opcode and $7FC0) shr 6;
  var ByteAccess := (Opcode and $8000) <> 0;
  var Mask := $FFFF;
  if ByteAccess then
    Mask := $FF;
  var Sign := (Mask + 1) shr 1;
  var Destination := Resolve(Opcode, ByteAccess);
  var D: Integer := 0;
  if (Operation <> $37) or (Destination.RegisterIndex < 0) then
    D := ReadOperand(Destination, ByteAccess);
  if ByteAccess and (Operation = $34) then // MTPS
  begin
    FState.PSW := (FState.PSW and not $EF) or (D and $EF);
    Exit(12 + DestinationCycles[(Opcode shr 3) and 7]);
  end;

  var CarryIn := FState.PSW and CarryFlag;
  var Carry := CarryIn <> 0;
  var Overflow := False;
  var Value: Integer := 0;
  case Operation of
    $03: // SWAB
      begin
        Value := ((D and $FF) shl 8) or (D shr 8);
        WriteOperand(Destination, Value, False);
        SetNZ(Value and $FF, $80);
        SetFlag(OverflowFlag, False);
        SetFlag(CarryFlag, False);
        Exit(12 + DestinationCycles[(Opcode shr 3) and 7]);
      end;
    $28:
      Carry := False; // CLR
      $29: // COM
      begin
        Value := not D;
        Carry := True;
      end;
    $2A: // INC
      begin
        Value := D + 1;
        Overflow := D = Sign - 1;
      end;
    $2B: // DEC
      begin
        Value := D - 1;
        Overflow := D = Sign;
      end;
    $2C: // NEG
      begin
        Value := -D;
        Carry := D <> 0;
        Overflow := D = Sign;
      end;
    $2D: // ADC
      begin
        Value := D + CarryIn;
        Carry := Value > Mask;
        Overflow := (CarryIn <> 0) and (D = Sign - 1);
      end;
    $2E: // SBC
      begin
        Value := D - CarryIn;
        Carry := Value < 0;
        Overflow := (CarryIn <> 0) and (D = Sign);
      end;
    $2F: // TST
      begin
        Value := D;
        Carry := False;
      end;
    $30..$33: // ROR, ROL, ASR, ASL
      begin
        if Operation in [$30, $32] then
        begin
          Value := D shr 1;
          if Operation = $30 then
            Value := Value or (CarryIn * Sign)
          else
            Value := Value or (D and Sign);
          Carry := (D and 1) <> 0;
        end
        else
        begin
          Value := D shl 1;
          if Operation = $31 then
            Value := Value or CarryIn;
          Carry := (D and Sign) <> 0;
        end;
        Overflow := ((Value and Sign) <> 0) <> Carry;
      end;
    $37: // SXT, MFPS
      if ByteAccess then
        Value := FState.PSW and $FF
      else if (FState.PSW and NegativeFlag) <> 0 then
        Value := Mask;
  end;
  Value := Value and Mask;
  if Operation <> $2F then
    WriteOperand(Destination, Value, ByteAccess, Operation = $37);
  SetNZ(Value, Sign);
  SetFlag(OverflowFlag, Overflow);
  SetFlag(CarryFlag, Carry);
  FState.BranchCarryCleared := ByteAccess and (Operation = $37) and (Destination.RegisterIndex >= 0);
  Result := 12 + DestinationCycles[(Opcode shr 3) and 7];
end;

function TBKCPU.Execute(Opcode: Word): Integer;
begin
  if (Opcode shr 12) in [1..6, 9..14] then
    Exit(DoubleOperand(Opcode));
  var Taken: Boolean;
  if Branch(Opcode, Taken) then
  begin
    FState.BranchCarryCleared := False;
    if Taken then
      FState.Registers[PC] := (Integer(FState.Registers[PC]) +
        ShortInt(Opcode and $FF) * 2) and $FFFF;
    Exit(16);
  end;

  FState.BranchCarryCleared := False;
  case Opcode of
    $0000, $0008..$000F, $0040..$0047:
      begin
        Trap(4);
        Exit(68);
      end;
    $0001:
      begin
        FState.Waiting := True;
        Exit(12);
      end;
    $0002, $0006:
      begin
        FState.Registers[PC] := Pop;
        FState.PSW := Pop and $FF;
        FState.TraceDeferred := Opcode = $0006;
        Exit(40);
      end;
    $0003, $0004:
      begin
        Trap($0C + (Opcode - 3) * 4);
        Exit(68);
      end;
    $0005:
      begin
        FBus.ResetDevices;
        Exit(1140);
      end;
    $0080..$0087: // RTS
      begin
        var RegisterIndex := Opcode and 7;
        FState.Registers[PC] := FState.Registers[RegisterIndex];
        FState.Registers[RegisterIndex] := Pop;
        Exit(32);
      end;
    $00A0..$00AF:
      begin
        FState.PSW := FState.PSW and not (Opcode and $F);
        Exit(12);
      end;
    $00B0..$00BF:
      begin
        FState.PSW := FState.PSW or (Opcode and $F);
        Exit(12);
      end;
    $00C0..$00FF, $0A00..$0CFF, $0DC0..$0DFF, $8A00..$8D3F, $8DC0..$8DFF:
      Exit(SingleOperand(Opcode));
    $0D00..$0D3F: // MARK
      begin
        FState.Registers[SP] := (Integer(FState.Registers[PC]) + (Opcode and $3F) * 2) and $FFFF;
        FState.Registers[PC] := FState.Registers[5];
        FState.Registers[5] := Pop;
        Exit(36);
      end;
    $0048..$007F, $0800..$09FF: // JMP, JSR
      if (Opcode and $38) <> 0 then
      begin
        var Destination := Resolve(Opcode, False);
        if Opcode >= $0800 then
        begin
          var RegisterIndex := (Opcode shr 6) and 7;
          Push(FState.Registers[RegisterIndex]);
          FState.Registers[RegisterIndex] := FState.Registers[PC];
        end;
        FState.Registers[PC] := Destination.Address;
        Exit(16 + DestinationCycles[(Opcode shr 3) and 7]);
      end
      else
      begin
        Trap(4);
        Exit(68);
      end;
    $7800..$79FF: // XOR
      begin
        var Destination := Resolve(Opcode, False);
        var Value := ReadOperand(Destination, False) xor FState.Registers[(Opcode shr 6) and 7];
        WriteOperand(Destination, Value, False);
        SetNZ(Value, $8000);
        SetFlag(OverflowFlag, False);
        Exit(12 + DestinationCycles[(Opcode shr 3) and 7]);
      end;
    $7E00..$7FFF: // SOB
      begin
        var RegisterIndex := (Opcode shr 6) and 7;
        FState.Registers[RegisterIndex] := (Integer(FState.Registers[RegisterIndex]) - 1) and $FFFF;
        if FState.Registers[RegisterIndex] <> 0 then
          FState.Registers[PC] := (Integer(FState.Registers[PC]) - 2 * (Opcode and $3F)) and $FFFF;
        Exit(20);
      end;
    $8800..$89FF:
      begin
        if (Opcode <> $881E) or not FBus.TapeRequest(FState.Registers[1]) then
          Trap($18 + ((Opcode shr 8) and 1) * 4);
        Exit(68);
      end;
  end;
  Trap(8);
  Result := 144;
end;

function TBKCPU.Step: Integer;
begin
  if FState.Stopped then
    Exit(4);
  try
    var Vector := FBus.TakeInterrupt((FState.PSW and $80) = 0);
    if Vector <> 0 then
    begin
      Trap(Vector);
      Exit(68);
    end;
    if FState.Waiting then
      Exit(4);
    FState.TraceDeferred := False;
    Result := Execute(Fetch);
    if ((FState.PSW and TraceFlag) <> 0) and not FState.TraceDeferred and not FState.Waiting then
    begin
      Trap($0C);
      Inc(Result, 68);
    end;
  except
    on EBKBusTimeout do
    begin
      try
        Trap(4);
      except
        on EBKBusTimeout do
          FState.Stopped := True;
      end;
      Result := 68;
    end;
  end;
end;

end.

