unit PS1.Arcade.NamcoSound;

interface

uses
  System.SysUtils, System.Classes, Core.Snapshots, HW.Namco.C352, HW.W65C816,
  HW.H8_300H;

type
  TNamcoInputs = array[0..3] of Byte;

  TNamcoAnalog = array[0..7] of Word;

  TNamcoSound = class
  private
    FC76: TW65C816;
    FH8: TH8CPU;
    FChip: TC352;
    FProgram, FBIOS: TBytes;
    FShared: PByte;
    FInternal: array[0..$FFF] of Byte;
    FSecondaryRAM: array[0..$FFFF] of Byte;
    FExternalIRQ: Boolean;
    FTimerClock: Int64;
    FC76TimerDue, FC76TimerPeriod: array[0..7] of Int64;
    FC76NextTimer: Int64;
    FC76Pending: Word;
    FNativeCabinet: Boolean;
    FPorts: TNamcoInputs;
    FAnalog: TNamcoAnalog;
    FDIPInputs: Byte;
    FConversionDue: Int64;
    FClock: Integer;
    FMainOrigin, FNextIRQ, FNextSample: Int64;
    FSampleCount: Integer;
    FSamples: TArray<SmallInt>;
    FPrevious: TC352Frame;
    FNextFrontSample: Boolean;
    FKeyMask: Byte;
    procedure WriteChip(Address: Cardinal; Value: Byte);
    function C76Read(Address: Cardinal): Byte;
    procedure C76Write(Address: Cardinal; Value: Byte);
    procedure ConfigureC76Timers(Enabled: Byte);
    procedure UpdateC76Timers(Now: Int64);
    procedure UpdateC76ADC(Now: Int64);
    function ServiceC76Interrupt: Boolean;
    function H8Read(Address: Cardinal; Size: Integer): Cardinal;
    function H8ReadByte(Address: Cardinal): Byte;
    procedure H8Write(Address, Value: Cardinal; Size: Integer);
    procedure UpdateH8Timers;
    procedure RunH8(Target: Int64);
    procedure CPUIdle(Clocks: Integer);
    procedure Sample;
  public
    constructor Create(const ProgramROM, Waves, BIOS: TBytes; Shared: PByte; MainClock: Integer; NativeCabinet: Boolean = False);
    destructor Destroy; override;
    procedure Reset(MainCycles: Int64 = 0);
    procedure SetInputs(const Ports: TNamcoInputs; const Analog: TNamcoAnalog; DIP: Byte);
    procedure BeginFrame;
    procedure RunTo(MainCycles: Int64);
    function EndFrame: TArray<SmallInt>;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

const
  MCUClock = 16934400;
  SamplePeriod = MCUClock div 88200;
  VBlankPeriod = MCUClock div 60;

constructor TNamcoSound.Create(const ProgramROM, Waves, BIOS: TBytes; Shared: PByte; MainClock: Integer; NativeCabinet: Boolean);
begin
  inherited Create;
  if (Length(BIOS) <> 0) and (Length(BIOS) <> $4000) then
    raise EReadError.Create('Missing Namco C76 firmware');
  FProgram := ProgramROM;
  FBIOS := BIOS;
  FShared := Shared;
  FClock := MainClock;
  FNativeCabinet := NativeCabinet;
  if Length(BIOS) > 0 then
    FC76 := TW65C816.Create(C76Read, C76Write, CPUIdle, nil, nil, True)
  else
    FH8 := TH8CPU.Create(H8Read, H8Write);
  FChip := TC352.Create(Waves);
  Reset;
end;

destructor TNamcoSound.Destroy;
begin
  FC76.Free;
  FH8.Free;
  FChip.Free;
  inherited;
end;

procedure TNamcoSound.Reset(MainCycles: Int64);
begin
  FillChar(FInternal, SizeOf(FInternal), 0);
  FillChar(FSecondaryRAM, SizeOf(FSecondaryRAM), 0);
  FChip.Reset;
  if FC76 <> nil then
    FC76.Reset
  else
    FH8.Reset;
  FMainOrigin := MainCycles;
  FNextIRQ := VBlankPeriod;
  FNextSample := SamplePeriod;
  FSampleCount := 0;
  FPrevious := Default(TC352Frame);
  FNextFrontSample := False;
  FKeyMask := 0;
  FExternalIRQ := False;
  FTimerClock := 0;
  FillChar(FC76TimerDue, SizeOf(FC76TimerDue), 0);
  FillChar(FC76TimerPeriod, SizeOf(FC76TimerPeriod), 0);
  FC76NextTimer := High(Int64);
  FC76Pending := 0;
  FConversionDue := 0;
  FillChar(FPorts, SizeOf(FPorts), $FF);
  FillChar(FAnalog, SizeOf(FAnalog), 0);
  FDIPInputs := $FF;
end;

procedure TNamcoSound.SetInputs(const Ports: TNamcoInputs; const Analog: TNamcoAnalog; DIP: Byte);
begin
  FPorts := Ports;
  FAnalog := Analog;
  FDIPInputs := DIP;
end;

procedure TNamcoSound.CPUIdle(Clocks: Integer);
begin
end;

function TNamcoSound.C76Read(Address: Cardinal): Byte;
begin
  case Address of
    0..$27F:
      Result := FInternal[Address];
    $1000..$1007:
      if not FNativeCabinet then
        Result := $FF
      else if Odd(Address) then
        Result := 0
      else
        Result := FPorts[(Address - $1000) shr 1];
    $2000..$2FFF:
      Result := Byte(FChip.Read((Address - $2000) shr 1) shr ((Address and 1) * 8));
    $4000..$BFFF:
      Result := FShared[Address - $4000];
    $C000..$FFFF:
      Result := FBIOS[Address - $C000];
    $080000..$0FFFFF, $200000..$27FFFF:
      Result := FProgram[Address and $7FFFF];
  else
    Result := $FF;
  end;
end;

procedure TNamcoSound.WriteChip(Address: Cardinal; Value: Byte);
begin
  var Index := Address shr 1;
  var Shift := (Address and 1) * 8;
  if Index = $202 then
  begin
    FKeyMask := FKeyMask or (1 shl (Address and 1));
    if FKeyMask = 3 then
    begin
      FChip.Write(Index, Value);
      FKeyMask := 0;
    end;
  end
  else
  begin
    FKeyMask := 0;
    FChip.Write(Index, Word(Value) shl Shift, Word($FF) shl Shift);
  end;
end;

procedure TNamcoSound.C76Write(Address: Cardinal; Value: Byte);
begin
  case Address of
    $1E:
      begin
        if FNativeCabinet then
        begin
          if (Value and $40 <> 0) and (FInternal[$1E] and $40 = 0) then
          begin
            FConversionDue := Int64(FC76.State.Cycles) + (456 shr (Value shr 7));
            if Value and $10 <> 0 then
              Value := Value and $F8;
          end
          else if Value and $40 = 0 then
            FConversionDue := 0;
        end;
        FInternal[Address] := Value;
      end;
    $40:
      begin
        ConfigureC76Timers(Value);
        FInternal[Address] := Value;
      end;
    0..$1D, $1F..$3F, $41..$27F:
      FInternal[Address] := Value;
    $2000..$2FFF:
      WriteChip(Address - $2000, Value);
    $4000..$BFFF:
      FShared[Address - $4000] := Value;
  end;
end;

procedure TNamcoSound.ConfigureC76Timers(Enabled: Byte);
const
  Divisors: array[0..3] of Integer = (2, 16, 64, 512);
begin
  for var I := 0 to High(FC76TimerDue) do
  begin
    var Bit := 1 shl I;
    if Enabled and Bit = 0 then
    begin
      FC76TimerDue[I] := 0;
      Continue;
    end;
    if FInternal[$40] and Bit <> 0 then
      Continue;
    var Mode := FInternal[$56 + I];
    if Mode and 3 <> 0 then
      Continue;
    var Reload := Integer(FInternal[$46 + I * 2]) or (Integer(FInternal[$47 + I * 2]) shl 8);
    FC76TimerPeriod[I] := (Reload + 1) * Divisors[Mode shr 6];
    FC76TimerDue[I] := Int64(FC76.State.Cycles) + FC76TimerPeriod[I];
  end;
  UpdateC76Timers(FC76.State.Cycles);
end;

procedure TNamcoSound.UpdateC76Timers(Now: Int64);
begin
  FC76NextTimer := High(Int64);
  for var I := 0 to High(FC76TimerDue) do
  begin
    if FC76TimerDue[I] = 0 then
      Continue;
    if FC76TimerDue[I] <= Now then
    begin
      FC76Pending := FC76Pending or (1 shl I);
      FInternal[$75 + I] := FInternal[$75 + I] or 8;
      var Period := FC76TimerPeriod[I];
      Inc(FC76TimerDue[I], ((Now - FC76TimerDue[I]) div Period + 1) * Period);
    end;
    if FC76TimerDue[I] < FC76NextTimer then
      FC76NextTimer := FC76TimerDue[I];
  end;
end;

function TNamcoSound.ServiceC76Interrupt: Boolean;
const
  Vectors: array[0..11] of Word = ($FFEE, $FFEC, $FFEA, $FFE8, $FFE6, $FFE4, $FFE2, $FFE0, $FFF4, $FFF2, $FFF0, $FFD6);
begin
  var Selected := 0;
  var Priority := 0;
  for var I := Low(Vectors) to High(Vectors) do
  begin
    var Address := $75 + I;
    if I = High(Vectors) then
      Address := $70;
    var Level := FInternal[Address] and 7;
    if (FC76Pending and (1 shl I) <> 0) and (Level > Priority) then
    begin
      Selected := I;
      Priority := Level;
    end;
  end;
  Result := (Priority > 0) and FC76.RequestM377Interrupt(Vectors[Selected], Priority);
  if Result then
  begin
    FC76Pending := FC76Pending and not Word(1 shl Selected);
    var Address := $75 + Selected;
    if Selected = High(Vectors) then
      Address := $70;
    FInternal[Address] := FInternal[Address] and not Byte(8);
  end;
end;

procedure TNamcoSound.UpdateC76ADC(Now: Int64);
begin
  var Mode := FInternal[$1E];
  var Channel := Mode and 7;
  FInternal[$20 + Channel * 2] := Byte(FAnalog[Channel]);
  FInternal[$21 + Channel * 2] := Byte(FAnalog[Channel] shr 8);
  if Mode and $10 <> 0 then
    FInternal[$1E] := (Mode and $F8) or ((Channel + 1) and 7);
  if (Mode and 8 <> 0) or ((Mode and $10 <> 0) and (Channel <> ((FInternal[$1F] and 3) * 2 + 1))) then
    Inc(FConversionDue, 456 shr (Mode shr 7))
  else
  begin
    FConversionDue := 0;
    FInternal[$1E] := FInternal[$1E] and $BF;
    FC76Pending := FC76Pending or $800;
    FInternal[$70] := FInternal[$70] or 8;
  end;
end;

function TNamcoSound.H8ReadByte(Address: Cardinal): Byte;
begin
  case Address of
    0..$7FFFF:
      Result := FProgram[Address];
    $080000..$083FFF:
      Result := FShared[(Address and $3FFF) xor 1];
    $084000..$08FFFF:
      Result := FSecondaryRAM[Address and $FFFF];
    $280000..$287FFF:
      Result := Byte(FChip.Read((Address - $280000) shr 1) shr ((1 - (Address and 1)) * 8));
    $300000..$300003:
      Result := FPorts[Address and 3];
    $FFFFB4, $FFFFBC:
      Result := FInternal[Address and $FFF] or $84;
    $FFFFCB:
      Result := $FF;
    $FFFFCE:
      Result := FDIPInputs;
    $FFFFCF:
      Result := $EF;
    $FFFFD6:
      if FNativeCabinet then
        Result := $7F or (Ord(FH8.Cycles mod VBlankPeriod < MCUClock div 1000) shl 7)
      else
        Result := FInternal[$FD6] or $7F;
    $FFFFE0..$FFFFE7:
      if FNativeCabinet then
        Result := Byte((FAnalog[((Address and 7) shr 1) + (FInternal[$FE8] and 4)] shl 6) shr
          ((1 - (Address and 1)) * 8))
      else
        Result := FInternal[Address and $FFF];
    $FFFFE8:
      Result := FInternal[$FE8] or $80;
  else
    if Address >= $FFFD10 then
      Result := FInternal[Address and $FFF]
    else
      Result := $FF;
  end;
end;

function TNamcoSound.H8Read(Address: Cardinal; Size: Integer): Cardinal;
begin
  if (Address >= $FFFF60) and (Address <= $FFFF99) then
    UpdateH8Timers;
  Result := 0;
  for var I := 0 to Size - 1 do
    Result := (Result shl 8) or H8ReadByte(Address + Cardinal(I));
end;

procedure TNamcoSound.H8Write(Address, Value: Cardinal; Size: Integer);
begin
  if (Address >= $FFFF60) and (Address <= $FFFF99) then
    UpdateH8Timers;
  if (Size = 2) and (Address >= $280000) and (Address < $288000) then
  begin
    FChip.Write((Address - $280000) shr 1, Word(Value));
    Exit;
  end;
  for var I := 0 to Size - 1 do
  begin
    var At := Address + Cardinal(I);
    var Part := Byte(Value shr ((Size - 1 - I) * 8));
    case At of
      $080000..$083FFF:
        begin
          // The cabinet bridge supplies these controller and coin fields.
          if not FNativeCabinet then
            case At of
              $083140..$083143, $083180..$083183, $0832C0..$0832C3, $083380..$083381, $083900..$083903:
                Continue;
            end;
          FShared[(At and $3FFF) xor 1] := Part;
        end;
      $084000..$08FFFF:
        FSecondaryRAM[At and $FFFF] := Part;
      $280000..$287FFF:
        WriteChip((At - $280000) xor 1, Part);
      $FFFD10..$FFFFFF:
        FInternal[At and $FFF] := Part;
    end;
  end;
end;

procedure TNamcoSound.UpdateH8Timers;
begin
  var Now := FH8.Cycles;
  if Now = FTimerClock then
    Exit;
  for var Channel := 0 to 3 do
  begin
    var Base := $F64 + Channel * 10;
    var ClockSelect := FInternal[Base] and 7;
    if (FInternal[$F60] and (1 shl Channel) = 0) or (ClockSelect >= 4) then
      Continue;
    var Ticks := (Now shr ClockSelect) - (FTimerClock shr ClockSelect);
    var Count := ((Integer(FInternal[Base + 4]) shl 8) or FInternal[Base + 5]) + Ticks;
    if Count > $FFFF then
      FInternal[Base + 3] := FInternal[Base + 3] or 4;
    FInternal[Base + 4] := Byte((Count shr 8) and $FF);
    FInternal[Base + 5] := Byte(Count and $FF);
  end;
  FTimerClock := Now;
end;

procedure TNamcoSound.RunH8(Target: Int64);
begin
  while FH8.Cycles < Target do
  begin
    var Now := FH8.Cycles;
    if FNextSample <= Now then
    begin
      UpdateH8Timers;
      var TimerIRQ := False;
      for var Channel := 0 to 3 do
      begin
        var Base := $F64 + Channel * 10;
        if (FInternal[Base + 2] and FInternal[Base + 3] and 4 <> 0) and
          FH8.RequestInterrupt(26 + Channel * 4) then
        begin
          TimerIRQ := True;
          Break;
        end;
      end;
      if TimerIRQ then
        Continue;
    end;
    while FNextSample <= Now do
    begin
      Sample;
      Inc(FNextSample, SamplePeriod);
    end;
    if Now >= FNextIRQ then
    begin
      FExternalIRQ := True;
      Inc(FNextIRQ, VBlankPeriod);
    end;
    if FExternalIRQ and (FInternal[$FF5] and 2 <> 0) and FH8.RequestInterrupt(13) then
      FExternalIRQ := False
    else
      FH8.Step;
  end;
end;

procedure TNamcoSound.Sample;
begin
  var Current := FChip.Sample;
  if FNextFrontSample then
  begin
    if FSampleCount + 2 > Length(FSamples) then
      SetLength(FSamples, FSampleCount + 2048);
    FSamples[FSampleCount] := (Integer(FPrevious[0]) + Current[0]) div 2;
    FSamples[FSampleCount + 1] := (Integer(FPrevious[1]) + Current[1]) div 2;
    Inc(FSampleCount, 2);
  end
  else
    FPrevious := Current;
  FNextFrontSample := not FNextFrontSample;
end;

procedure TNamcoSound.BeginFrame;
begin
  FSampleCount := 0;
end;

procedure TNamcoSound.RunTo(MainCycles: Int64);
begin
  Dec(MainCycles, FMainOrigin);
  var Target := (MainCycles div FClock) * MCUClock + (MainCycles mod FClock) * MCUClock div FClock;
  if FH8 <> nil then
  begin
    RunH8(Target);
    Exit;
  end;
  while Int64(FC76.State.Cycles) < Target do
  begin
    var Now := Int64(FC76.State.Cycles);
    while FNextSample <= Now do
    begin
      Sample;
      Inc(FNextSample, SamplePeriod);
    end;
    if Now >= FNextIRQ then
    begin
      FC76Pending := FC76Pending or $500;
      FInternal[$7D] := FInternal[$7D] or 8;
      FInternal[$7F] := FInternal[$7F] or 8;
      Inc(FNextIRQ, VBlankPeriod);
    end;
    if Now >= FC76NextTimer then
      UpdateC76Timers(Now);
    if (FConversionDue <> 0) and (Now >= FConversionDue) then
      UpdateC76ADC(Now);
    if (FC76Pending = 0) or not ServiceC76Interrupt then
      FC76.Step;
  end;
end;

function TNamcoSound.EndFrame: TArray<SmallInt>;
begin
  Result := Copy(FSamples, 0, FSampleCount);
end;

procedure TNamcoSound.SerializeState(State: TStateArchive);
begin
  if FC76 <> nil then
  begin
    FC76.SerializeState(State);
    State.Field(FC76TimerDue, SizeOf(FC76TimerDue));
    State.Field(FC76TimerPeriod, SizeOf(FC76TimerPeriod));
    State.Field(FC76NextTimer, SizeOf(FC76NextTimer));
    State.Field(FC76Pending, SizeOf(FC76Pending));
  end
  else
  begin
    FH8.SerializeState(State);
    State.Field(FSecondaryRAM, SizeOf(FSecondaryRAM));
    State.Field(FExternalIRQ, SizeOf(FExternalIRQ));
    State.Field(FTimerClock, SizeOf(FTimerClock));
  end;
  FChip.SerializeState(State);
  State.Field(FInternal, SizeOf(FInternal));
  State.Field(FMainOrigin, SizeOf(FMainOrigin));
  State.Field(FNextIRQ, SizeOf(FNextIRQ));
  State.Field(FNextSample, SizeOf(FNextSample));
  State.Field(FPrevious, SizeOf(FPrevious));
  State.Field(FNextFrontSample, SizeOf(FNextFrontSample));
  State.Field(FKeyMask, SizeOf(FKeyMask));
  if FNativeCabinet then
  begin
    State.Field(FPorts, SizeOf(FPorts));
    State.Field(FAnalog, SizeOf(FAnalog));
    State.Field(FDIPInputs, SizeOf(FDIPInputs));
    State.Field(FConversionDue, SizeOf(FConversionDue));
  end;
end;

end.

