unit HW.Sound.AICA.DSP;

interface

{$IF Defined(CPUARM64) and Defined(ANDROID)}
{$DEFINE DSP_ARM64}
{$ENDIF}

uses
  {$IFDEF DSP_ARM64}
  HW.JIT,
  {$ENDIF}
  Core.Snapshots;

type
  TDSPRead = function(Address: Cardinal): Byte of object;

  TDSPWrite = procedure(Address: Cardinal; Value: Byte) of object;

  {$IFDEF DSP_ARM64}
  TDSPProgram = procedure(Context: Pointer; Wave: PByte; Mask: Cardinal; Delay, RingMask, Base: Integer); cdecl;
  {$ENDIF}

  TAICADSP = class
  private
    {$IFDEF DSP_ARM64}
    FCode: TJitAsm;
    FNative: TDSPProgram;
    FWave: PByte;
    FWaveMask: Cardinal;
    {$ENDIF}
    FRead: TDSPRead;
    FWrite: TDSPWrite;
    FRegisters: array[0..4095] of Byte;
    FTemp: array[0..127] of Integer;
    FMemory: array[0..31] of Integer;
    FMix: array[0..15] of Integer;
    FEffects: array[0..15] of SmallInt;
    FDelay: Integer;
    FExternal: array[0..1] of Integer;
    // Program words per step, decoded from MPRO, and the last step that is
    // not all zero (-1: none). An all-zero step changes only the step-local
    // accumulator, so steps after the last one have no effect.
    FProgram: array[0..127, 0..3] of Integer;
    FLastStep: Integer;
    FProgramDirty: Boolean;
    function WordAt(Index: Integer): Integer; inline;
    procedure DecodeProgram;
    {$IFDEF DSP_ARM64}
    procedure CompileProgram;
    {$ENDIF}
  public
    RingBase, RingLength: Integer;
    constructor Create(Read: TDSPRead; Write: TDSPWrite);
    {$IFDEF DSP_ARM64}
    destructor Destroy; override;
    // Only for byte callbacks backed by a plain, mirrored wave RAM.
    procedure SetDirectRAM(Data: PByte; Mask: Cardinal);
    {$ENDIF}
    procedure Reset;
    procedure WriteRegister(Address: Integer; Value: Byte);
    function ReadRegister(Address: Integer): Byte;
    procedure Mix(Channel, Sample: Integer);
    procedure Step;
    // EXTS0/1 inputs (16-bit) for the next steps.
    procedure SetExternal(Left, Right: Integer);
    function Effect(Channel: Integer): Integer;
    procedure SerializeState(Archive: TStateArchive);
  end;

implementation

// Arithmetic shift right (rounds toward minus infinity). Without branches:
// the signs of DSP values do not follow a pattern a predictor could learn.
function Sar(Value: Int64; Count: Integer): Integer; inline;
begin
  var Sign := -(Value shr 63);
  Result := ((Value xor Sign) shr Count) xor Sign;
end;

// The low Bits (up to 31) bits of Value, sign-extended.
function SignedBits(Value: Int64; Bits: Integer): Integer; inline;
begin
  var Sign := 1 shl (Bits - 1);
  Result := ((Integer(Value) and (Sign * 2 - 1)) xor Sign) - Sign;
end;

// Value saturated to 24 bits.
function Saturate24(Value: Integer): Integer; inline;
begin
  Result := Value;
  if Result > $7FFFFF then
    Result := $7FFFFF
  else if Result < -$800000 then
    Result := -$800000;
end;

function Pack(Value: Integer): Word;
begin
  var Sign := (Value shr 23) and 1;
  var V := Value and $FFFFFF;
  var Test := (V xor (V shl 1)) and $FFFFFF;
  var Exponent := 0;
  while (Exponent < 12) and (Test and $800000 = 0) do
  begin
    Test := Test shl 1;
    Inc(Exponent);
  end;
  var Mantissa: Integer;
  if Exponent < 12 then
    Mantissa := Integer((UInt64(V) shl Exponent) and $3FFFFF) shr 11
  else
    Mantissa := V;
  Result := (Mantissa and $7FF) or (Exponent shl 11) or (Sign shl 15);
end;

function Unpack(Value: Word): Integer;
begin
  var Sign := (Value shr 15) and 1;
  var Exponent := (Value shr 11) and 15;
  var V := Integer(Value and $7FF) shl 11;
  if Exponent > 11 then
  begin
    Exponent := 11;
    V := V or (Sign shl 22);
  end
  else
    V := V or ((Sign xor 1) shl 22);
  V := V or (Sign shl 23);
  Result := Sar(SignedBits(V, 24), Exponent);
end;

constructor TAICADSP.Create(Read: TDSPRead; Write: TDSPWrite);
begin
  inherited Create;
  FRead := Read;
  FWrite := Write;
  Reset;
end;

procedure TAICADSP.Reset;
begin
  FillChar(FRegisters, SizeOf(FRegisters), 0);
  FillChar(FTemp, SizeOf(FTemp), 0);
  FillChar(FMemory, SizeOf(FMemory), 0);
  FillChar(FMix, SizeOf(FMix), 0);
  FillChar(FEffects, SizeOf(FEffects), 0);
  FDelay := 0;
  RingBase := 0;
  RingLength := 8192;
  FProgramDirty := True;
end;

{$IFDEF DSP_ARM64}
type
  TEmitter = class(TJitAsm);

destructor TAICADSP.Destroy;
begin
  FCode.Free;
  inherited;
end;

procedure TAICADSP.SetDirectRAM(Data: PByte; Mask: Cardinal);
begin
  FNative := nil;
  FWave := nil;
  if (Mask and 1) <> 0 then
    FWave := Data;
  FWaveMask := Mask and $7FFFFF;
  FProgramDirty := True;
end;

// ABI: x0 self, x1 wave RAM, w2 byte mask, w3 delay, w4 ring mask,
// w5 ring byte base. x6 addresses TEMP. w7..w11 are the accumulator,
// memory value, signed fraction, Y and address registers. w12..w17
// are scratch. Compile only the control bits. Read coefficients,
// address registers and delay from live state on every sample.
procedure TAICADSP.CompileProgram;
var
  A: TEmitter;

  procedure WordLoad(Op: Cardinal; Offset: Integer);
  begin
    A.D(Op or (Cardinal(Offset div 2) shl 10));
  end;

  procedure LongAccess(Op: Cardinal; Offset: Integer);
  begin
    A.D(Op or (Cardinal(Offset div 4) shl 10));
  end;

begin
  FNative := nil;
  if (FLastStep < 0) or (FWave = nil) then
    Exit;
  if FCode = nil then
  begin
    FCode := CreateJitLeafAsm(65536);
    if FCode = nil then
      Exit;
  end;
  A := TEmitter(FCode);
  A.Reset;
  var Entry := A.Here;
  var RegBase := NativeInt(@TAICADSP(nil).FRegisters[0]);
  var Temp := NativeInt(@TAICADSP(nil).FTemp[0]);
  var Mem := NativeInt(@TAICADSP(nil).FMemory[0]);
  var MixBase := NativeInt(@TAICADSP(nil).FMix[0]);
  var Effects := NativeInt(@TAICADSP(nil).FEffects[0]);
  var Ext := NativeInt(@TAICADSP(nil).FExternal[0]);
  A.D($91400406); // add x6,x0,#1,lsl #12
  A.D($910000C6 or (Cardinal((Temp - 4096) shl 10))); // add x6,x6,#0
  A.D($2A1F03E7); // mov w7,wzr
  A.D($2A1F03E8); // mov w8,wzr
  A.D($2A1F03E9); // mov w9,wzr
  A.D($2A1F03EA); // mov w10,wzr
  A.D($2A1F03EB); // mov w11,wzr
  for var Index := 0 to FLastStep do
  begin
    var I0 := FProgram[Index, 0];
    var I1 := FProgram[Index, 1];
    var I2 := FProgram[Index, 2];
    var I3 := FProgram[Index, 3];
    // An input register written in this instruction is read back
    // immediately, before X, Y and address selection.
    if (I1 and $40) <> 0 then
    begin
      LongAccess($B9000008, Mem + ((I1 shr 1) and 31) * 4); // str w8,[x0]
    end;
    var Shift := (I2 shr 4) and 3;
    if ((I1 and $8000) <> 0) or ((I2 and 8) <> 0) or (((I2 and $80) <> 0) and (Shift <> 3)) then
    begin
      var Input := (I1 shr 7) and 63;
      case Input of
        0..31:
          begin
            LongAccess($B9400010, Mem + Input * 4); // ldr w16,[x0]
          end;
        32..47:
          begin
            LongAccess($B9400010, MixBase + (Input - 32) * 4); // ldr w16,[x0]
            A.D($531C6E10); // lsl w16,w16,#4
            A.D($13005E10); // sbfx w16,w16,#0,#24
          end;
        48..49:
          begin
            LongAccess($B9400010, Ext + (Input - 48) * 4); // ldr w16,[x0]
            A.D($53185E10); // lsl w16,w16,#8
          end;
      else
        A.D($2A1F03F0); // mov w16,wzr
      end;
    end;
    // Shift reads the previous accumulator and is unused on steps
    // without a TEMP, fraction, address, memory or effect output.
    if ((I0 and $100) <> 0) or ((I2 and $50C0) <> 0) then
    begin
      if Shift in [1, 2] then
      begin
        A.D($531F78EF); // lsl w15,w7,#1
      end
      else
      begin
        A.D($2A0703EF); // mov w15,w7
      end;
      if Shift < 2 then
      begin
        A.D($12BFF00E); // mov w14,#0x7fffff
        A.D($6B0E01FF); // cmp w15,w14
        A.D($1A8FC1CF); // csel w15,w14,w15,gt
        A.D($2A2E03EE); // mvn w14,w14
        A.D($6B0E01FF); // cmp w15,w14
        A.D($1A8FB1CF); // csel w15,w14,w15,lt
      end
      else
      begin
        A.D($13005DEF); // sbfx w15,w15,#0,#24
      end;
    end;
    if ((I1 and $8000) = 0) or ((I2 and 3) = 0) then
    begin
      A.D($11000071 or (Cardinal(((I0 shr 9) and 127) shl 10))); // add w17,w3,#0
      A.D($12001A31); // and w17,w17,#127
      A.D($B87158CC); // ldr w12,[x6,w17,uxtw #2]
    end;
    if (I2 and 2) = 0 then
    begin
      if (I2 and 1) <> 0 then
      begin
        A.D($2A0703EE); // mov w14,w7
      end
      else
      begin
        A.D($2A0C03EE); // mov w14,w12
      end;
    end;
    if (I1 and $8000) <> 0 then
    begin
      A.D($2A1003EC); // mov w12,w16
    end;
    case (I1 shr 13) and 3 of
      0:
        begin
          A.D($2A0903ED); // mov w13,w9
        end;
      1:
        begin
          WordLoad($79C0000D, RegBase + Index * 4); // ldrsh w13,[x0]
          A.D($13037DAD); // asr w13,w13,#3
        end;
      2:
        begin
          A.D($130B5D4D); // sbfx w13,w10,#11,#13
        end;
      3:
        begin
          A.D($53043D4D); // ubfx w13,w10,#4,#12
        end;
    end;
    if (I2 and 8) <> 0 then
    begin
      A.D($2A1003EA); // mov w10,w16
    end;
    A.D($9B2D7D87); // smull x7,w12,w13
    A.D($934CFCE7); // asr x7,x7,#12
    if (I2 and 2) = 0 then
    begin
      if (I2 and 4) = 0 then
      begin
        A.D($0B0E00E7); // add w7,w7,w14
      end
      else
      begin
        A.D($4B0E00E7); // sub w7,w7,w14
      end;
    end;
    A.D($130064E7); // sbfx w7,w7,#0,#26
    if (I0 and $100) <> 0 then
    begin
      A.D($11000071 or (Cardinal(((I0 shr 1) and 127) shl 10))); // add w17,w3,#0
      A.D($12001A31); // and w17,w17,#127
      A.D($B83158CF); // str w15,[x6,w17,uxtw #2]
    end;
    if (I2 and $40) <> 0 then
    begin
      if Shift = 3 then
      begin
        A.D($12002DE9); // and w9,w15,#0xfff
      end
      else
      begin
        A.D($130B5DE9); // sbfx w9,w15,#11,#13
      end;
    end;
    if Odd(Index) and ((I2 and $6000) <> 0) then
    begin
      WordLoad($79400011, RegBase + $200 + ((I3 shr 9) and 31) * 4); // ldrh w17,[x0]
      if (I2 and $8000) = 0 then
      begin
        A.D($0B030231); // add w17,w17,w3
      end;
      if (I3 and $100) <> 0 then
      begin
        A.D($0B0B0231); // add w17,w17,w11
      end;
      if (I3 and $80) <> 0 then
      begin
        A.D($11000631); // add w17,w17,#1
      end;
      if (I2 and $8000) = 0 then
      begin
        A.D($0A040231); // and w17,w17,w4
      end
      else
      begin
        A.D($12003E31); // and w17,w17,#0xffff
      end;
      A.D($0B1104B1); // add w17,w5,w17,lsl #1
      A.D($0A020231); // and w17,w17,w2
      // An even address and odd wave mask keep both bytes contiguous.
      if (I2 and $2000) <> 0 then
      begin
        if (I3 and $8000) <> 0 then
        begin
          A.D($78F14828); // ldrsh w8,[x1,w17,uxtw]
          A.D($53185D08); // lsl w8,w8,#8
        end
        else
        begin
          // Unpack: extend sign above the 11 mantissa bits, invert
          // the implicit bit only for exponents below 12.
          A.D($78714828); // ldrh w8,[x1,w17,uxtw]
          A.D($530B390C); // ubfx w12,w8,#11,#4
          A.D($130F3D0D); // sbfx w13,w8,#15,#1
          A.D($12002908); // and w8,w8,#0x7ff
          A.D($2A0D2D08); // orr w8,w8,w13,lsl #11
          A.D($5215010D); // eor w13,w8,#0x800
          A.D($7100319F); // cmp w12,#12
          A.D($1A88B1A8); // csel w8,w13,w8,lt
          A.D($5280016D); // mov w13,#11
          A.D($1A8DB18C); // csel w12,w12,w13,lt
          A.D($53155108); // lsl w8,w8,#11
          A.D($1ACC2908); // asr w8,w8,w12
        end;
      end;
      if (I2 and $4000) <> 0 then
      begin
        if (I3 and $8000) <> 0 then
        begin
          A.D($13087DEC); // asr w12,w15,#8
        end
        else
        begin
          // Pack: leading equal sign bits in a 24-bit sample.
          A.D($4A0F05ED); // eor w13,w15,w15,lsl #1
          A.D($53185DAD); // lsl w13,w13,#8
          A.D($5AC011AD); // clz w13,w13
          A.D($5280018E); // mov w14,#12
          A.D($6B0E01BF); // cmp w13,w14
          A.D($1A8EB1AD); // csel w13,w13,w14,lt
          A.D($1ACD21EC); // lsl w12,w15,w13
          A.D($530B7D8C); // lsr w12,w12,#11
          A.D($1A8FB18C); // csel w12,w12,w15,lt
          A.D($1200298C); // and w12,w12,#0x7ff
          A.D($2A0D2D8C); // orr w12,w12,w13,lsl #11
          A.D($120901EE); // and w14,w15,#0x800000
          A.D($2A4E218C); // orr w12,w12,w14,lsr #8
        end;
        A.D($7831482C); // strh w12,[x1,w17,uxtw]
      end;
    end;
    if (I2 and $80) <> 0 then
    begin
      if Shift = 3 then
      begin
        A.D($530C5DEB); // ubfx w11,w15,#12,#12
      end
      else
      begin
        A.D($53106E0B); // ubfx w11,w16,#16,#12
      end;
    end;
    if (I2 and $1000) <> 0 then
    begin
      var E := Effects + ((I2 shr 8) and 15) * 2;
      WordLoad($7940000C, E); // ldrh w12,[x0]
      A.D($0B8F218C); // add w12,w12,w15,asr #8
      WordLoad($7900000C, E); // strh w12,[x0]
    end;
  end;
  A.D($D65F03C0); // ret
  A.Flush;
  FNative := TDSPProgram(Pointer(Entry));
end;
{$ENDIF}

procedure TAICADSP.DecodeProgram;
begin
  FLastStep := -1;
  for var Index := 0 to 127 do
  begin
    var P := $400 + Index * 16;
    FProgram[Index, 0] := WordAt(P);
    FProgram[Index, 1] := WordAt(P + 4);
    FProgram[Index, 2] := WordAt(P + 8);
    FProgram[Index, 3] := WordAt(P + 12);
    if (FProgram[Index, 0] or FProgram[Index, 1] or FProgram[Index, 2] or FProgram[Index, 3]) <> 0 then
      FLastStep := Index;
  end;
  {$IFDEF DSP_ARM64}
  CompileProgram;
  {$ENDIF}
  FProgramDirty := False;
end;

function TAICADSP.WordAt(Index: Integer): Integer;
begin
  Index := Index and $FFE;
  Result := Integer(FRegisters[Index]) + Integer(FRegisters[Index + 1]) * 256;
end;

procedure TAICADSP.WriteRegister(Address: Integer; Value: Byte);
begin
  if (Address >= $3000) and (Address < $4000) then
  begin
    if (Address >= $3400) and (Address < $3C00) and (FRegisters[Address - $3000] <> Value) then
      FProgramDirty := True;
    FRegisters[Address - $3000] := Value;
  end;
end;

function TAICADSP.ReadRegister(Address: Integer): Byte;
begin
  Result := 0;
  if (Address >= $3000) and (Address < $4000) then
    Exit(FRegisters[Address - $3000]);

  var Value := 0;
  var Offset := Address and 7;
  if (Address >= $4000) and (Address < $4400) then
    Value := FTemp[(Address - $4000) div 8]
  else if (Address >= $4400) and (Address < $4500) then
    Value := FMemory[(Address - $4400) div 8]
  else if (Address >= $4500) and (Address < $4580) then
    Value := FMix[(Address - $4500) div 8]
  else if (Address >= $4580) and (Address < $45C0) then
  begin
    Value := FEffects[(Address - $4580) div 4];
    Offset := (Address and 3) + 4;
  end;
  if Offset in [0, 1] then
    Result := (Value shr (16 + Offset * 8)) and 255
  else if Offset in [4, 5] then
    Result := (Value shr ((Offset - 4) * 8)) and 255;
end;

procedure TAICADSP.Mix(Channel, Sample: Integer);
begin
  FMix[Channel and 15] := SignedBits(Int64(FMix[Channel and 15]) + Sample, 20);
end;

procedure TAICADSP.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(FRegisters, SizeOf(FRegisters));
  Archive.Field(FTemp, SizeOf(FTemp));
  Archive.Field(FMemory, SizeOf(FMemory));
  Archive.Field(FMix, SizeOf(FMix));
  Archive.Field(FEffects, SizeOf(FEffects));
  Archive.Field(FDelay, SizeOf(FDelay));
  Archive.Field(RingBase, SizeOf(RingBase));
  Archive.Field(RingLength, SizeOf(RingLength));
  if Archive.Loading then
  begin
    FDelay := FDelay and $FFFF;
    RingBase := RingBase and $FFF;
    if (RingLength <> 8192) and (RingLength <> 16384) and (RingLength <> 32768) and (RingLength <> 65536) then
      RingLength := 8192;
    FProgramDirty := True;
  end;
end;

function TAICADSP.Effect(Channel: Integer): Integer;
begin
  Result := FEffects[Channel and 15];
end;

procedure TAICADSP.SetExternal(Left, Right: Integer);
begin
  FExternal[0] := Left;
  FExternal[1] := Right;
end;

procedure TAICADSP.Step;
begin
  FillChar(FEffects, SizeOf(FEffects), 0);
  var Acc := 0;
  var MemoryValue := 0;
  var Fraction := 0;
  var YReg := 0;
  var AddressReg := 0;
  if FProgramDirty then
    DecodeProgram;
  {$IFDEF DSP_ARM64}
  if Assigned(FNative) then
  begin
    FNative(Self, FWave, FWaveMask, FDelay, RingLength - 1, RingBase shl 11);
    FDelay := (FDelay - 1) and $FFFF;
    FillChar(FMix, SizeOf(FMix), 0);
    Exit;
  end;
  {$ENDIF}
  for var Index := 0 to FLastStep do
  begin
    var I0 := FProgram[Index, 0];
    var I1 := FProgram[Index, 1];
    var I2 := FProgram[Index, 2];
    var I3 := FProgram[Index, 3];
    var ReadTemp := (I0 shr 9) and 127;
    var WriteTemp := (I0 shr 1) and 127;
    var InputIndex := (I1 shr 7) and 63;
    var Input := 0;
    if InputIndex < 32 then
      Input := FMemory[InputIndex]
    else if InputIndex < 48 then
      Input := SignedBits(Int64(FMix[InputIndex - 32]) * 16, 24)
    else if InputIndex < 50 then
      Input := FExternal[InputIndex - 48] * 256;
    if I1 and $40 <> 0 then
    begin
      var IW := (I1 shr 1) and 31;
      FMemory[IW] := MemoryValue;
      if InputIndex = IW then
        Input := MemoryValue;
    end;
    var B := 0;
    if I2 and 2 = 0 then
    begin
      if I2 and 1 <> 0 then
        B := Acc
      else
        B := FTemp[(ReadTemp + FDelay) and 127];
      if I2 and 4 <> 0 then
        B := -B;
    end;
    var X := Input;
    if I1 and $8000 = 0 then
      X := FTemp[(ReadTemp + FDelay) and 127];
    var Y := 0;
    case (I1 shr 13) and 3 of
      0:
        Y := Fraction;
      1:
        Y := Sar(SignedBits(WordAt(Index * 4), 16), 3);
      2:
        Y := (YReg shr 11) and $1FFF;
      3:
        Y := (YReg shr 4) and $FFF;
    end;
    Y := SignedBits(Y, 13);
    if I2 and 8 <> 0 then
      YReg := Input;
    var Shift := (I2 shr 4) and 3;
    var Shifted := 0;
    case Shift of
      0:
        Shifted := Saturate24(Acc);
      1:
        Shifted := Saturate24(Acc * 2);
      2:
        Shifted := SignedBits(Acc * 2, 24);
      3:
        Shifted := SignedBits(Acc, 24);
    end;
    Acc := SignedBits(Int64(Sar(Int64(X) * Y, 12)) + B, 26);
    if I0 and $100 <> 0 then
      FTemp[(WriteTemp + FDelay) and 127] := Shifted;
    if I2 and $40 <> 0 then
      if Shift = 3 then
        Fraction := Shifted and $FFF
      else
        Fraction := (Shifted shr 11) and $1FFF;
    if I2 and $6000 <> 0 then
    begin
      var Address := WordAt($200 + ((I3 shr 9) and 31) * 4);
      if I2 and $8000 = 0 then
        Inc(Address, FDelay);
      if I3 and $100 <> 0 then
        Inc(Address, AddressReg and $FFF);
      if I3 and $80 <> 0 then
        Inc(Address);
      if I2 and $8000 = 0 then
        Address := Address and (RingLength - 1)
      else
        Address := Address and $FFFF;
      Address := (Address * 2 + RingBase * 2048) and $7FFFFF;
      if Index and 1 <> 0 then
      begin
        if I2 and $2000 <> 0 then
        begin
          var V := Integer(FRead(Address)) + Integer(FRead((Address + 1) and $7FFFFF)) * 256;
          if I3 and $8000 <> 0 then
            MemoryValue := SignedBits(V, 16) * 256
          else
            MemoryValue := Unpack(V);
        end;
        if I2 and $4000 <> 0 then
        begin
          var V: Word;
          if I3 and $8000 <> 0 then
            V := Sar(Shifted, 8) and $FFFF
          else
            V := Pack(Shifted);
          FWrite(Address, V and 255);
          FWrite((Address + 1) and $7FFFFF, (V shr 8) and 255);
        end;
      end;
    end;
    if I2 and $80 <> 0 then
      if Shift = 3 then
        AddressReg := (Shifted shr 12) and $FFF
      else
        AddressReg := Sar(Input, 16);
    if I2 and $1000 <> 0 then
    begin
      var E := (I2 shr 8) and 15;
      FEffects[E] := SignedBits(Integer(FEffects[E]) + Sar(Shifted, 8), 16);
    end;
  end;
  FDelay := (FDelay - 1) and $FFFF;
  FillChar(FMix, SizeOf(FMix), 0);
end;

end.

