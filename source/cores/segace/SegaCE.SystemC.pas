unit SegaCE.SystemC;

interface

uses
  System.SysUtils, Core.Snapshots, HW.SegaArcade.Cartridge, HW.M68k,
  HW.Video.Sega16VDP, HW.Sound.YM2612, HW.Sound.UPD7759, SegaCE.Board;

type
  TSystemC = class(TSegaCEBoard)
  private
    FCPU: TM68kState;
    FBus: TM68kReadWriteCallbacks;
    FVDP: TVDP;
    FFM: TFM;
    FVoice: TUPD7759;
    FSpeech: TBytes;
    FPalette: array[0..2047] of Word;
    FCameraData: Word;
    FPorts: array[0..15] of Byte;
    FControl, FWrite, FRead, FBase: Byte;
    FVertical, FHorizontal: Boolean;
    FPhase, FVoicePhase: Integer;
    FPCM: array[0..1] of SmallInt;
    function PaletteAddress(Address: Cardinal): Integer;
    function Pixel(Index: Byte): Cardinal;
    function ReadIO(Port: Integer): Byte;
    function ReadWord(Address: Cardinal): Word;
    procedure WriteWord(Address: Cardinal; Value: Word; Hi, Lo: Boolean);
    procedure UpdateIRQ;
  protected
    procedure ClockAudio(Ticks: Integer; out Left, Right: Integer); override;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    procedure Reset; override;
    procedure RunFrame; override;
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal; override;
    procedure SerializeState(State: TStateArchive); override;
    property CPU: TM68kState read FCPU;
  end;

implementation

uses
  System.Classes, System.Math, Core.Emulation.Types;

function BusRead(User: Pointer; Address: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Early: Byte): Cardinal;
begin
  Result := TSystemC(User).ReadWord((Address shl 1) and $FFFFFF);
end;

procedure BusWrite(User: Pointer; Address: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Early: Byte; Value: Cardinal);
begin
  TSystemC(User).WriteWord((Address shl 1) and $FFFFFF, Word(Value), Hi <> 0, Lo <> 0);
end;

procedure Acknowledge(User: Pointer);
begin
  var C := TSystemC(User);
  if C.FVertical then
    C.FVertical := False
  else
    C.FHorizontal := False;
  C.UpdateIRQ;
end;

procedure TSystemC.UpdateIRQ;
begin
  var Level := 0;
  if FFM.State.Status and 3 <> 0 then
    Level := 2;
  if FHorizontal then
    Level := 4;
  if FVertical then
    Level := 6;
  Clown68000Interrupt(FCPU, Level);
end;

function DMARead(User: Pointer; Address, Cycle: Cardinal): Cardinal;
begin
  if Address and $E00000 = $C00000 then
    Exit($FFFF);
  Result := TSystemC(User).ReadWord(Address and $FFFFFE);
end;

procedure BeginDMA(User: Pointer; Reads, Cycle: Cardinal);
begin
  // The host-side DMA transfer is synchronous.
end;

procedure Colour(User: Pointer; Index, Value: Cardinal);
begin
  // Internal CRAM is disconnected on the arcade board.
end;

procedure DebugText(User: Pointer; const Text: array of Byte);
begin
end;

constructor TSystemC.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  SetLength(FRAM, $10000);
  if (Cart.RomSet.Board = 2) and (Cart.RomSet.Name <> 'tfrceacjpb') then
    FSpeech := Cart['upd'];
  FBus.UserData := Self;
  FBus.ReadCallback := BusRead;
  FBus.WriteCallback := BusWrite;
  FBus.InterruptAcknowledgeCallback := Acknowledge;
  Reset;
end;

procedure TSystemC.Reset;
begin
  inherited;
  FillChar(FPorts, SizeOf(FPorts), 0);
  FillChar(FPalette, SizeOf(FPalette), 0);
  FVertical := False;
  FHorizontal := False;
  FCameraData := 0;
  FControl := 6;
  FRead := 0;
  FWrite := 0;
  FBase := 0;
  FillChar(FPCM, SizeOf(FPCM), 0);
  FPhase := 0;
  FVoicePhase := 0;
  FVoice := Default(TUPD7759);
  FFM := Default(TFM);
  FMInitialise(FFM);
  FFM.Configuration.LadderEffectDisabled := 1;
  VDPInitialise(FVDP);
  FCPU := Default(TM68kState);
  Clown68000Reset(FCPU, FBus);
end;

function TSystemC.PaletteAddress(Address: Cardinal): Integer;
begin
  var A := (Address shr 1) and $1FF;
  if FControl and 4 = 0 then
    A := ((A shl 1) and $100) or ((A shl 2) and $80) or
      ((not A shr 2) and $40) or ((A shr 1) and $20) or (A and $1F);
  Result := A + (FPorts[7] and 3) * $200;
end;

function TSystemC.Pixel(Index: Byte): Cardinal;
begin
  if FControl and 1 <> 0 then
    Exit($FF000000);
  var A := Integer(Index and $3F);
  if Index and $C0 = $C0 then
  begin
    Inc(A, $100 + (FBase and 12) * 16);
    if FControl and 4 = 0 then
      A := ((not A shl 2) and $100) or ((A shl 2) and $80) or
        ((not A shr 2) and $40) or ((A shr 2) and $20) or (A and $1F);
  end
  else
  begin
    Inc(A, (FBase and 3) * 64);
    if FControl and 4 = 0 then
      A := ((A shl 1) and $180) or ((not A shr 2) and $40) or (A and $3F);
  end;
  var W := Integer(FPalette[A + (FPorts[7] and 3) * $200]);
  var R := ((W shl 1) and 30) or ((W shr 12) and 1);
  var G := ((W shr 3) and 30) or ((W shr 13) and 1);
  var B := ((W shr 7) and 30) or ((W shr 14) and 1);
  if Index and $C0 in [$40, $80] then
  begin
    var Light := (Index and $80) shr 3;
    R := (R shr 1) + Light;
    G := (G shr 1) + Light;
    B := (B shr 1) + Light;
  end;
  Result := Cardinal($FF000000) or Cardinal((R shl 19) or (G shl 11) or (B shl 3) or
      ((R shr 2) shl 16) or ((G shr 2) shl 8) or (B shr 2));
end;

procedure Scanline(User: Pointer; Line: Cardinal; const Pixels: array of Byte; Offset: Integer; First, Limit, Width, Height: Cardinal);
begin
  var C := TSystemC(User);
  if (Line >= 224) or (Width > 320) then
    Exit;
  var Dest := Integer(Line) * 320 + (320 - Integer(Width)) div 2;
  for var X := Integer(First) to Integer(Limit) - 1 do
    C.FPixels[Dest + X] := C.Pixel(Pixels[Offset + X]);
end;

function TSystemC.ReadIO(Port: Integer): Byte;
begin
  if (Port < 8) and (FPorts[15] and (1 shl Port) <> 0) then
    Exit(FPorts[Port]);
  case Port of
    0, 1:
      begin
        var B := FInput.Buttons;
        if Port = 1 then
          B := FInput.Buttons2;
        Result := $FF xor (Ord(TEmulatorButton.A in B) or
          (Ord(TEmulatorButton.B in B) shl 1) or (Ord(TEmulatorButton.C in B) shl 2) or
          (Ord(TEmulatorButton.Down in B) shl 4) or (Ord(TEmulatorButton.Up in B) shl 5) or
          (Ord(TEmulatorButton.Right in B) shl 6) or (Ord(TEmulatorButton.Left in B) shl 7));
      end;
    2:
      Result := $FF xor (Ord(FVoice.Busy) shl 6);
    4:
      Result := Service(4);
    5, 6:
      Result := DIP[Port - 5];
    8..11:
      Result := Ord('SEGA'[Port - 7]);
    12..15:
      Result := FPorts[Port or 2];
  else
    Result := $FF;
  end;
end;

function TSystemC.ReadWord(Address: Cardinal): Word;
begin
  if ((Address = $880120) or (Address = $880124)) and FCart.RomSet.Inputs.StartsWith('pclub') then
    Exit(FCameraData);
  if (Address = $840108) and (FCart.RomSet.Name = 'ichirjbl') then
    Exit($00F5);
  if Address < $200000 then
    Exit((Word(FProgram[Address]) shl 8) or FProgram[Address + 1]);
  if Address >= $E00000 then
    Exit((Word(FRAM[Address and $FFFF]) shl 8) or FRAM[(Address and $FFFF) + 1]);
  Result := $FFFF;
  case Address and $EC0000 of
    $800000:
      Result := $FFF0 or FRead;
    $840000:
      if Address and $100 = 0 then
        Result := $FF00 or ReadIO((Address shr 1) and 15)
      else
        Result := $FF00 or FFM.State.Status;
    $8C0000:
      Result := FPalette[PaletteAddress(Address)];
    $C00000:
      case Address and $1C of
        0:
          Result := Word(VDPReadData(FVDP));
        4:
          Result := Word(VDPReadControl(FVDP));
        8, 12:
          Result := Word((FLine shl 8) or ((FCycles * 210 div 570) and 255));
      end;
  end;
end;

procedure TSystemC.WriteWord(Address: Cardinal; Value: Word; Hi, Lo: Boolean);
begin
  if Address >= $E00000 then
  begin
    if Hi then
      FRAM[Address and $FFFF] := Value shr 8;
    if Lo then
      FRAM[(Address and $FFFF) + 1] := Byte(Value);
    Exit;
  end;
  // The Print Club interface exposes a readback latch. No camera or printer.
  if (Address = $880124) and FCart.RomSet.Inputs.StartsWith('pclub') then
  begin
    if Hi then
      FCameraData := (FCameraData and $FF) or (Value and $FF00);
    if Lo then
      FCameraData := (FCameraData and $FF00) or (Value and $FF);
    Exit;
  end;
  var D := Byte(Value);
  case Address and $EC0000 of
    $800000:
      if Lo then
        if Address and $200 = 0 then
        begin
          if FCart.RomSet.Name = 'tfrceacb' then
            Exit;
          var Index := (FWrite shl 4) or FRead;
          FRead := ProtectionValue(FCart.RomSet.Crypto, Index, FProgram);
          FWrite := D and 15;
          FBase := FWrite;
        end
        else
        begin
          FControl := D;
          if D and 2 = 0 then
          begin
            FWrite := 0;
            FRead := 0;
          end;
        end;
    $840000:
      if Lo then
        if Address and $100 = 0 then
        begin
          var Port := (Address shr 1) and 15;
          if Port >= 12 then
            Port := Port or 2;
          // Prototype PCB straps the input directions despite the program's DDR.
          if (Port = 15) and (FCart.RomSet.Name = 'tfrceacjpb') then
            D := D and $0F;
          FPorts[Port] := D;
          if (Port = 14) and (D and 2 = 0) then
            FVoice := Default(TUPD7759);
        end
        else if Address and 2 = 0 then
          FMDoAddress(FFM, (Address shr 2) and 1, D)
        else
          FMDoData(FFM, D);
    $880000:
      if Lo and (Address and $100 = 0) then
        FVoice.Start(FSpeech, FPorts[7] shr 2, D);
    $8C0000:
      begin
        var A := PaletteAddress(Address);
        if Hi then
          FPalette[A] := (Value and $FF00) or (FPalette[A] and $FF);
        if Lo then
          FPalette[A] := (FPalette[A] and $FF00) or D;
      end;
    $C00000:
      begin
        if Hi <> Lo then
          Value := IfThen(Hi, Value shr 8, D) * $101;
        case Address and $1C of
          0:
            VDPWriteData(FVDP, Value, Colour, Self);
          4:
            VDPWriteControl(FVDP, Value, Colour, Self, BeginDMA, DMARead, Self, DebugText, Self, 0);
          $10, $14:
            if Lo then
              FPSG.Write(D);
        end;
      end;
  end;
end;

procedure TSystemC.ClockAudio(Ticks: Integer; out Left, Right: Integer);
begin
  Inc(FPhase, Ticks * 15);
  while FPhase >= YM2612_CLOCKS_PER_SAMPLE * 7 do
  begin
    Dec(FPhase, YM2612_CLOCKS_PER_SAMPLE * 7);
    FMAdvanceBusy(FFM, YM2612_CLOCKS_PER_SAMPLE);
    FillChar(FPCM, SizeOf(FPCM), 0);
    FMOutputSamples(FFM, FPCM);
  end;
  Inc(FVoicePhase, Ticks * 640000);
  FVoice.Advance(FSpeech, FPorts[7] shr 2, FVoicePhase div 3579545);
  FVoicePhase := FVoicePhase mod 3579545;
  var Mono := Integer(FPSG.Sample) div 2 + FVoice.Sample * 32;
  Left := Mono + FPCM[0] div 2;
  Right := Mono + FPCM[1] div 2;
end;

procedure TSystemC.RunFrame;
begin
  FCount := 0;
  var Counter := Integer(FVDP.State.HIntInterval);
  for var Y := 0 to 261 do
  begin
    FLine := Y;
    FVDP.State.CurrentlyInVblank := Ord(Y >= 224);
    // IRQ6 is wired to the sound interrupt pin, independent of VINT enable.
    if Y = 224 then
      FVertical := True;
    if Y < 224 then
    begin
      VDPBeginScanline(FVDP);
      if Counter = 0 then
      begin
        FHorizontal := FVDP.State.HIntEnabled <> 0;
        Counter := FVDP.State.HIntInterval;
      end
      else
        Dec(Counter);
    end;
    UpdateIRQ;
    while FCycles < 570 do
    begin
      var Used := Clown68000DoCycles(FCPU, FBus, 32);
      if (Used = 0) or (FCPU.Halted <> 0) then
        raise EInvalidOpException.CreateFmt('68000 halted at %.6x', [FCPU.ProgramCounter]);
      Inc(FCycles, Used);
    end;
    Dec(FCycles, 570);
    if Y < 224 then
      VDPEndScanline(FVDP, Y, Scanline, Self, True);
    AudioLine;
  end;
  FinishFrame;
end;

function TSystemC.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  Result := inherited;
  if (Buffer = nil) or (Result = Count) then
    Exit;
  Inc(Address, Result);
  if Address >= $10000 then
    Inc(Result, ReadAchievementMemoryBlock(Address - $10000, Buffer + Result,
        Count - Result, @FPalette[0], SizeOf(FPalette)));
end;

procedure TSystemC.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FVDP.State, SizeOf(FVDP.State));
  State.Field(FFM, SizeOf(FFM));
  State.Field(FVoice, SizeOf(FVoice));
  State.Field(FPalette, SizeOf(FPalette));
  State.Field(FCameraData, SizeOf(FCameraData));
  State.Field(FPorts, SizeOf(FPorts));
  State.Field(FControl, SizeOf(FControl));
  State.Field(FWrite, SizeOf(FWrite));
  State.Field(FRead, SizeOf(FRead));
  State.Field(FBase, SizeOf(FBase));
  State.Field(FHorizontal, SizeOf(FHorizontal));
  State.Field(FVertical, SizeOf(FVertical));
  State.Field(FPCM, SizeOf(FPCM));
  State.Field(FPhase, SizeOf(FPhase));
  State.Field(FVoicePhase, SizeOf(FVoicePhase));
  if (FVoice.Step < 0) or (FVoice.Step > 15) or (FVoice.Delay < -100) or
    (FVoice.Remaining < 0) or (FVoice.Remaining > 256) or
    ((FVoice.Remaining <> 0) and ((FVoice.Rate <= 0) or (FVoice.Rate > 256))) or
    (FVoicePhase < 0) or (FVoicePhase >= 3579545) or
    (FPhase < 0) or (FPhase >= YM2612_CLOCKS_PER_SAMPLE * 7) then
    raise EReadError.Create('System C');
end;

end.

