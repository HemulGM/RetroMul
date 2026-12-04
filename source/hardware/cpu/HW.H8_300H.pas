unit HW.H8_300H;

interface

uses
  System.SysUtils, Core.Snapshots;

type
  TH8Read = function(Address: Cardinal; Size: Integer): Cardinal of object;

  TH8Write = procedure(Address, Value: Cardinal; Size: Integer) of object;

  TH8CPU = class
  private
    FRead: TH8Read;
    FWrite: TH8Write;
    FReg: array[0..7] of Cardinal;
    FPC: Cardinal;
    FCCR: Byte;
    FSleep: Boolean;
    FCycles: Int64;
    function Fetch(Size: Integer): Cardinal;
    function GetReg(Index, Size: Integer): Cardinal;
    procedure SetReg(Index, Size: Integer; Value: Cardinal);
    procedure SetFlag(Bit: Byte; Value: Boolean);
    procedure NZ(Value: Cardinal; Size: Integer);
    function Condition(Code: Integer): Boolean;
    procedure StackPush(Value: Cardinal);
    function StackPop: Cardinal;
    procedure Vector(Number: Byte);
    procedure ALU(Operation, Index, Size: Integer; Source: Cardinal);
    function EffectiveAddress(Op: Word; Size: Integer): Cardinal;
    procedure MoveMemory(Op: Word; Size: Integer);
    procedure BitOperation(Op: Word; Memory: Boolean; Address: Cardinal);
    procedure Extended(Op: Word);
  public
    constructor Create(Read: TH8Read; Write: TH8Write);
    procedure Reset;
    procedure Step;
    function RequestInterrupt(Number: Byte): Boolean;
    procedure SerializeState(State: TStateArchive);
    property PC: Cardinal read FPC;
    property Cycles: Int64 read FCycles write FCycles;
  end;

implementation

const
  C = 1;
  V = 2;
  Z = 4;
  N = 8;
  H = $20;
  IFlag = $80;
  Mask24 = $FFFFFF;
  WidthMask: array[1..4] of Cardinal = ($FF, $FFFF, 0, $FFFFFFFF);
  SignMask: array[1..4] of Cardinal = ($80, $8000, 0, $80000000);

constructor TH8CPU.Create(Read: TH8Read; Write: TH8Write);
begin
  inherited Create;
  FRead := Read;
  FWrite := Write;
  Reset;
end;

procedure TH8CPU.Reset;
begin
  FillChar(FReg, SizeOf(FReg), 0);
  FCCR := IFlag;
  FPC := FRead(0, 4) and Mask24;
  FSleep := False;
  FCycles := 0;
end;

function TH8CPU.Fetch(Size: Integer): Cardinal;
begin
  Result := FRead(FPC, Size);
  FPC := (FPC + Cardinal(Size)) and Mask24;
  Inc(FCycles, Size);
end;

function TH8CPU.GetReg(Index, Size: Integer): Cardinal;
begin
  Result := FReg[Index and 7];
  if Size = 1 then
    Result := (Result shr ((1 - (Index shr 3)) * 8)) and $FF
  else if Size = 2 then
    Result := (Result shr ((Index shr 3) * 16)) and $FFFF;
end;

procedure TH8CPU.SetReg(Index, Size: Integer; Value: Cardinal);
begin
  var Shift := 0;
  if Size = 1 then
    Shift := (1 - (Index shr 3)) * 8
  else if Size = 2 then
    Shift := (Index shr 3) * 16;
  var Mask := WidthMask[Size];
  FReg[Index and 7] := (FReg[Index and 7] and not (Mask shl Shift)) or ((Value and Mask) shl Shift);
end;

procedure TH8CPU.SetFlag(Bit: Byte; Value: Boolean);
begin
  if Value then
    FCCR := FCCR or Bit
  else
    FCCR := FCCR and not Bit;
end;

procedure TH8CPU.NZ(Value: Cardinal; Size: Integer);
begin
  SetFlag(Z, Value and WidthMask[Size] = 0);
  SetFlag(N, Value and SignMask[Size] <> 0);
end;

function TH8CPU.Condition(Code: Integer): Boolean;
begin
  var Negative := FCCR and N <> 0;
  var Overflow := FCCR and V <> 0;
  case Code shr 1 of
    0:
      Result := True;
    1:
      Result := FCCR and (C or Z) = 0;
    2:
      Result := FCCR and C = 0;
    3:
      Result := FCCR and Z = 0;
    4:
      Result := not Overflow;
    5:
      Result := not Negative;
    6:
      Result := Negative = Overflow;
  else
    Result := (Negative = Overflow) and (FCCR and Z = 0);
  end;
  if Odd(Code) then
    Result := not Result;
end;

procedure TH8CPU.StackPush(Value: Cardinal);
begin
  FReg[7] := Cardinal((Int64(FReg[7]) - 4) and $FFFFFFFF);
  FWrite(FReg[7] and Mask24, Value, 4);
  Inc(FCycles, 4);
end;

function TH8CPU.StackPop: Cardinal;
begin
  Result := FRead(FReg[7] and Mask24, 4);
  FReg[7] := Cardinal((Int64(FReg[7]) + 4) and $FFFFFFFF);
  Inc(FCycles, 4);
end;

procedure TH8CPU.Vector(Number: Byte);
begin
  StackPush((Cardinal(FCCR) shl 24) or FPC);
  FPC := FRead(Cardinal(Number) * 4, 4) and Mask24;
  FCCR := FCCR or IFlag;
  FSleep := False;
end;

function TH8CPU.RequestInterrupt(Number: Byte): Boolean;
begin
  Result := FCCR and IFlag = 0;
  if Result then
    Vector(Number);
end;

procedure TH8CPU.ALU(Operation, Index, Size: Integer; Source: Cardinal);
begin
  var Mask := WidthMask[Size];
  var Sign := SignMask[Size];
  var Half := Sign shr 3;
  var Dest := GetReg(Index, Size);
  var Data := Source;
  var Carry := 0;
  if Operation in [7, 8] then
    Carry := FCCR and C;
  case Operation of
    1, 7:
      begin
        var Sum := UInt64(Dest) + Source + UInt64(Carry);
        Data := Cardinal(Sum and Mask);
        SetFlag(C, Sum > Mask);
        SetFlag(H, UInt64(Dest and (Half - 1)) + (Source and (Half - 1)) + UInt64(Carry) >= Half);
        SetFlag(V, ((Dest xor Data) and (Source xor Data) and Sign) <> 0);
      end;
    2, 3, 8:
      begin
        var Difference := Int64(Dest) - Source - Carry;
        Data := Cardinal(Difference and Int64(Mask));
        SetFlag(C, Difference < 0);
        SetFlag(H, Integer(Dest and (Half - 1)) - Integer(Source and (Half - 1)) < Carry);
        SetFlag(V, ((Dest xor Source) and (Dest xor Data) and Sign) <> 0);
      end;
  else
    case Operation of
      4:
        Data := Dest or Source;
      5:
        Data := Dest xor Source;
      6:
        Data := Dest and Source;
    end;
    SetFlag(V, False);
  end;
  var HadZero := FCCR and Z <> 0;
  NZ(Data, Size);
  if (Operation in [7, 8]) and not HadZero then
    SetFlag(Z, False);
  if Operation <> 2 then
    SetReg(Index, Size, Data);
end;

function TH8CPU.EffectiveAddress(Op: Word; Size: Integer): Cardinal;
begin
  var Reg := (Op shr 4) and 7;
  var Store := Op and $80 <> 0;
  case Op shr 8 of
    $68, $69:
      Result := FReg[Reg];
    $6A, $6B:
      if Op and $20 <> 0 then
        Result := Fetch(4)
      else
        Result := Cardinal(Integer(SmallInt(Fetch(2))));
    $6C, $6D:
      begin
        if Store then
          FReg[Reg] := Cardinal((Int64(FReg[Reg]) - Size) and $FFFFFFFF);
        Result := FReg[Reg];
        if not Store then
          FReg[Reg] := Cardinal((Int64(FReg[Reg]) + Size) and $FFFFFFFF);
      end;
    $6E, $6F:
      Result := Cardinal((Int64(FReg[Reg]) + SmallInt(Fetch(2))) and Mask24);
  else
    raise EInvalidOpException.CreateFmt('Invalid H8 address operand %.4x', [Op]);
  end;
  Result := Result and Mask24;
end;

procedure TH8CPU.MoveMemory(Op: Word; Size: Integer);
begin
  var Reg := Op and $F;
  var Address := EffectiveAddress(Op, Size);
  if Op and $80 <> 0 then
  begin
    var Value := GetReg(Reg, Size);
    FWrite(Address, Value, Size);
    NZ(Value, Size);
    SetFlag(V, False);
  end
  else
    ALU(0, Reg, Size, FRead(Address, Size));
  Inc(FCycles, Size);
end;

procedure TH8CPU.BitOperation(Op: Word; Memory: Boolean; Address: Cardinal);
begin
  var Bit := (Op shr 4) and 7;
  var Reg := Op and $F;
  var FunctionCode := Op shr 8;
  if FunctionCode in [$60..$63] then
  begin
    Bit := GetReg((Op shr 4) and $F, 1) and 7;
    Inc(FunctionCode, $10);
  end;
  var Mask := Cardinal(1) shl Bit;
  var Data: Cardinal;
  if Memory then
    Data := FRead(Address and Mask24, 1)
  else
    Data := GetReg(Reg, 1);
  var IsSet := (Data and Mask <> 0) xor (Op and $80 <> 0);
  var Carry := FCCR and C <> 0;
  case FunctionCode of
    $70:
      Data := Data or Mask;
    $71:
      Data := Data xor Mask;
    $72:
      Data := Data and not Mask;
    $73:
      begin
        SetFlag(Z, Data and Mask = 0);
        Exit;
      end;
    $74:
      begin
        SetFlag(C, Carry or IsSet);
        Exit;
      end;
    $75:
      begin
        SetFlag(C, Carry xor IsSet);
        Exit;
      end;
    $76:
      begin
        SetFlag(C, Carry and IsSet);
        Exit;
      end;
    $77:
      begin
        SetFlag(C, IsSet);
        Exit;
      end;
    $67:
      if Carry xor (Op and $80 <> 0) then
        Data := Data or Mask
      else
        Data := Data and not Mask;
  else
    raise EInvalidOpException.CreateFmt('Invalid H8 bit instruction %.4x', [Op]);
  end;
  if Memory then
    FWrite(Address and Mask24, Data, 1)
  else
    SetReg(Reg, 1, Data);
end;

procedure TH8CPU.Extended(Op: Word);
begin
  var Next := Word(Fetch(2));
  case Op of
    $0100:
      if Next shr 8 in [$69, $6B, $6D, $6F] then
      begin
        MoveMemory(Next, 4);
        Exit;
      end;
    $0140:
      if Next shr 8 in [$69, $6B, $6D, $6F] then
      begin
        var Address := EffectiveAddress(Next, 2);
        if Next and $80 <> 0 then
          FWrite(Address, Word(FCCR) * $101, 2)
        else
          FCCR := Byte(FRead(Address, 2) shr 8);
        Exit;
      end;
    $01C0, $01D0:
      if Next shr 8 in [$50..$53] then
      begin
        var Source := (Next shr 4) and $F;
        var Dest := Next and $F;
        var Size := 1 + Ord(Next and $0200 <> 0);
        var Factor, Value: Int64;
        if Size = 1 then
          Factor := ShortInt(GetReg(Source, 1))
        else
          Factor := SmallInt(GetReg(Source, 2));
        if Op = $01C0 then
        begin
          if Size = 1 then
            Value := ShortInt(GetReg(Dest, 1))
          else
            Value := SmallInt(GetReg(Dest, 2));
          Value := Value * Factor;
          SetReg(Dest, Size * 2, Cardinal(Value and $FFFFFFFF));
          NZ(Cardinal(Value and $FFFFFFFF), Size * 2);
        end
        else
        begin
          if Size = 1 then
            Value := SmallInt(GetReg(Dest, 2))
          else
            Value := Integer(GetReg(Dest, 4));
          SetFlag(Z, Factor = 0);
          if Factor <> 0 then
          begin
            var Mask := Int64(WidthMask[Size]);
            var Quotient := Value div Factor;
            var Remainder := Value mod Factor;
            SetReg(Dest, Size * 2, Cardinal(((Remainder and Mask) shl (8 * Size)) or (Quotient and Mask)));
            SetFlag(N, Quotient < 0);
          end;
        end;
        Inc(FCycles, 10 + Size * 2);
        Exit;
      end;
    $01F0:
      if Next shr 8 in [$64..$66] then
      begin
        ALU((Next shr 8) - $60, Next and 7, 4, GetReg((Next shr 4) and 7, 4));
        Exit;
      end;
  end;
  raise EInvalidOpException.CreateFmt('Unsupported H8 instruction %.4x %.4x at %.6x', [Op, Next, (FPC - 4) and Mask24]);
end;

procedure TH8CPU.Step;
begin
  if FSleep then
  begin
    Inc(FCycles, 16);
    Exit;
  end;
  var PCBefore := FPC;
  var Op := Word(Fetch(2));
  var Code := Op shr 8;
  var Dest := Op and $F;
  var Source := (Op shr 4) and $F;
  var Size := 1;
  var Operation := 0;
  var Data: Cardinal;
  case Code of
    0:
      if Op = 0 then
        Exit;
    1:
      begin
        if Op = $0180 then
          FSleep := True
        else
          Extended(Op);
        Exit;
      end;
    2:
      begin
        SetReg(Dest, 1, FCCR);
        Exit;
      end;
    3:
      begin
        FCCR := Byte(GetReg(Dest, 1));
        Exit;
      end;
    4:
      begin
        FCCR := FCCR or Byte(Op);
        Exit;
      end;
    5:
      begin
        FCCR := FCCR xor Byte(Op);
        Exit;
      end;
    6:
      begin
        FCCR := FCCR and Byte(Op);
        Exit;
      end;
    7:
      begin
        FCCR := Byte(Op);
        Exit;
      end;
    $08, $09, $0A, $0C, $0D, $0E, $0F, $14..$16, $18, $19, $1A, $1C..$1F, $64..$66:
      begin
        case Code of
          $08..$0A:
            Operation := 1;
          $0E:
            Operation := 7;
          $14..$16:
            Operation := Code - $10;
          $18..$1A:
            Operation := 3;
          $1C, $1D, $1F:
            Operation := 2;
          $1E:
            Operation := 8;
          $64..$66:
            Operation := Code - $60;
        end;
        if Code in [$09, $0D, $19, $1D, $64..$66] then
          Size := 2
        else if Code in [$0A, $0F, $1A, $1F] then
        begin
          if Op and $80 = 0 then
          begin
            if Code in [$0A, $1A] then
            begin
              Data := GetReg(Dest, 1);
              SetFlag(V, (Data = $7F) and (Code = $0A) or (Data = $80) and (Code = $1A));
              if Code = $0A then
                Inc(Data)
              else
                Data := (Data + $FF) and $FF;
              SetReg(Dest, 1, Data);
              NZ(Data, 1);
              Exit;
            end;
            raise EInvalidOpException.CreateFmt('Unsupported H8 decimal instruction %.4x', [Op]);
          end;
          Size := 4;
          Source := Source and 7;
        end;
        ALU(Operation, Dest, Size, GetReg(Source, Size));
        Exit;
      end;
    $0B, $1B:
      begin
        var Delta := 1 + Ord(Source and 8 <> 0);
        if Source in [0, 8, 9] then
        begin
          if Source = 9 then
            Delta := 4;
          Size := 4;
        end
        else if Source and 7 = 5 then
          Size := 2
        else
          Size := 4;
        if Code = $1B then
          Delta := -Delta;
        Data := GetReg(Dest, Size);
        var NewValue := Cardinal((Int64(Data) + Delta) and WidthMask[Size]);
        SetReg(Dest, Size, NewValue);
        if not (Source in [0, 8, 9]) then
        begin
          NZ(NewValue, Size);
          SetFlag(V, (Data xor NewValue) and SignMask[Size] <> 0);
        end;
        Exit;
      end;
    $10..$13:
      begin
        if Source and 3 = 1 then
          Size := 2
        else if Source and 3 = 3 then
          Size := 4;
        Data := GetReg(Dest, Size);
        var Sign := SignMask[Size];
        var Carry := FCCR and C;
        if Odd(Code) then
        begin
          SetFlag(C, Odd(Data));
          var Top := Cardinal(0);
          if ((Code = $11) and (Source and 8 <> 0) and (Data and Sign <> 0)) or
            ((Code = $13) and (((Source and 8 = 0) and (Carry <> 0)) or ((Source and 8 <> 0) and Odd(Data)))) then
            Top := Sign;
          Data := (Data shr 1) or Top;
        end
        else
        begin
          SetFlag(C, Data and Sign <> 0);
          if Code = $10 then
            Carry := 0
          else if Source and 8 <> 0 then
            Carry := Ord(FCCR and C <> 0);
          Data := (Data shl 1) or Cardinal(Carry);
        end;
        SetReg(Dest, Size, Data);
        NZ(Data, Size);
        SetFlag(V, (Code = $10) and (Source and 8 <> 0) and ((FCCR and C <> 0) xor (FCCR and N <> 0)));
        Exit;
      end;
    $17:
      begin
        if Source and 3 = 1 then
          Size := 2
        else if Source and 3 = 3 then
          Size := 4;
        Data := GetReg(Dest, Size);
        if Source and 4 <> 0 then
        begin
          if Size = 2 then
            if Source and 8 <> 0 then
              Data := Word(SmallInt(ShortInt(Data)))
            else
              Data := Byte(Data)
          else if Source and 8 <> 0 then
            Data := Cardinal(Integer(SmallInt(Data)))
          else
            Data := Word(Data);
        end
        else if Source and 8 <> 0 then
        begin
          SetFlag(C, Data <> 0);
          SetFlag(V, Data = SignMask[Size]);
          Data := Cardinal(-Int64(Data) and WidthMask[Size]);
          SetReg(Dest, Size, Data);
          NZ(Data, Size);
          Exit;
        end
        else
          Data := not Data;
        ALU(0, Dest, Size, Data);
        Exit;
      end;
    $20..$2F:
      begin
        ALU(0, Code and $F, 1, FRead($FFFF00 or Byte(Op), 1));
        Exit;
      end;
    $30..$3F:
      begin
        Data := GetReg(Code and $F, 1);
        FWrite($FFFF00 or Byte(Op), Data, 1);
        NZ(Data, 1);
        SetFlag(V, False);
        Exit;
      end;
    $40..$4F:
      begin
        if Condition(Code and $F) then
          FPC := Cardinal((Int64(FPC) + ShortInt(Op)) and Mask24);
        Exit;
      end;
    $50, $52:
      begin
        if Code = $52 then
          Size := 2;
        SetReg(Dest, Size * 2, GetReg(Dest, Size) * GetReg(Source, Size));
        Inc(FCycles, 12);
        Exit;
      end;
    $51, $53:
      begin
        if Code = $53 then
          Size := 2;
        var Divisor := GetReg(Source, Size);
        var Dividend := GetReg(Dest, Size * 2);
        NZ(Divisor, Size);
        if Divisor <> 0 then
          SetReg(Dest, Size * 2, ((Dividend mod Divisor) shl (Size * 8)) or ((Dividend div Divisor) and WidthMask[Size]));
        Inc(FCycles, 12);
        Exit;
      end;
    $54:
      begin
        FPC := StackPop and Mask24;
        Exit;
      end;
    $55:
      begin
        StackPush(FPC);
        FPC := Cardinal((Int64(FPC) + ShortInt(Op)) and Mask24);
        Exit;
      end;
    $56:
      begin
        Data := StackPop;
        FCCR := Byte(Data shr 24);
        FPC := Data and Mask24;
        Exit;
      end;
    $57:
      begin
        Vector(8 + (Source and 3));
        Exit;
      end;
    $58, $5C:
      begin
        var Displacement := SmallInt(Fetch(2));
        if Code = $5C then
          StackPush(FPC);
        if (Code = $5C) or Condition(Source) then
          FPC := Cardinal((Int64(FPC) + Displacement) and Mask24);
        Exit;
      end;
    $59, $5A, $5B, $5D, $5E, $5F:
      begin
        case Code and 3 of
          1:
            Data := FReg[Source and 7];
          2:
            Data := (Cardinal(Byte(Op)) shl 16) or Fetch(2);
        else
          Data := FRead(Byte(Op), 4);
        end;
        if Code >= $5D then
          StackPush(FPC);
        FPC := Data and Mask24;
        Exit;
      end;
    $60..$63, $67, $70..$77:
      begin
        BitOperation(Op, False, 0);
        Exit;
      end;
    $68..$6F:
      begin
        MoveMemory(Op, 1 + Ord(Odd(Code)));
        Exit;
      end;
    $78:
      begin
        var Opcode := Word(Fetch(2));
        var Address := Cardinal((Int64(FReg[Source and 7]) + Fetch(4)) and Mask24);
        Size := 1 + Ord(Odd(Opcode shr 8));
        if Opcode and $80 <> 0 then
        begin
          Data := GetReg(Opcode and $F, Size);
          FWrite(Address, Data, Size);
          NZ(Data, Size);
          SetFlag(V, False);
        end
        else
          ALU(0, Opcode and $F, Size, FRead(Address, Size));
        Exit;
      end;
    $79, $7A:
      begin
        Size := 2;
        if Code = $7A then
          Size := 4;
        ALU(Source, Dest, Size, Fetch(Size));
        Exit;
      end;
    $7C, $7D, $7E, $7F:
      begin
        var Address := $FFFF00 or Byte(Op);
        if Code < $7E then
          Address := FReg[Source and 7] and Mask24;
        BitOperation(Fetch(2), True, Address);
        Exit;
      end;
    $80..$FF:
      begin
        case Code shr 4 of
          $8:
            Operation := 1;
          $9:
            Operation := 7;
          $A:
            Operation := 2;
          $B:
            Operation := 8;
          $C:
            Operation := 4;
          $D:
            Operation := 5;
          $E:
            Operation := 6;
        end;
        ALU(Operation, Code and $F, 1, Byte(Op));
        Exit;
      end;
  end;
  raise EInvalidOpException.CreateFmt('Unsupported H8 instruction %.4x at %.6x', [Op, PCBefore]);
end;

procedure TH8CPU.SerializeState(State: TStateArchive);
begin
  State.Field(FReg, SizeOf(FReg));
  State.Field(FPC, SizeOf(FPC));
  State.Field(FCCR, SizeOf(FCCR));
  State.Field(FSleep, SizeOf(FSleep));
  State.Field(FCycles, SizeOf(FCycles));
end;

end.

