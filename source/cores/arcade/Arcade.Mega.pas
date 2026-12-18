unit Arcade.Mega;

interface

uses
  System.SysUtils, Core.Snapshots, HW.SegaArcade.Cartridge, HW.Sega8.Console,
  HW.Sega8.VDP, HW.CXD1095, HW.Z80, HW.Sound.SN76489, Arcade.MD;

type
  TMegaBoard = class(TMDBaseBoard)
  private
    FTech: Boolean;
    FSMS: TSGConsole;
    FBios, FROM: TBytes;
    FVDP: TSMSVDP;
    FPSG: TSN76489;
    FCPU: TZ80State;
    FCallbacks: TZ80ReadAndWriteCallbacks;
    FIO: array[0..1] of TCXD1095;
    FControl: record
      Address: Cardinal;
      Bank, Slot, Width, Exp, Mode, Reset, Control, Pad, Serial, Select: Byte;
      BootROM, Disabled: Boolean;
      Line, Cycles, Phase: Integer;
    end;
    function Memory(Address: Word): Byte;
    procedure Store(Address: Word; Data: Byte);
    function ReadIO(Chip, Port: Byte): Byte;
    procedure WriteIO(Chip, Port, Data: Byte);
    function Joy(Port: Integer): Byte;
    procedure MenuLine(Y: Integer);
    procedure MenuFrame;
  private
    FOverlay: TArray<Cardinal>;
    FAudio: TArray<SmallInt>;
    FCount: Integer;
  protected
    function BusRead(Address: Cardinal; Time: Int64; out Data: Word): Boolean; override;
    function BusWrite(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean; override;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    function ScreenHeight: Integer; override;
    procedure Reset; override;
    procedure RunFrame; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  System.Math, System.Classes, Core.Emulation.Types, MD.Console;

function ReadMem(User: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TMegaBoard(User).Memory(Word(Address));
end;

procedure WriteMem(User: Pointer; Address, Data: Cardinal);
begin
  TMegaBoard(User).Store(Word(Address), Byte(Data));
end;

function ReadPort(User: Pointer; Address: Cardinal): Cardinal;
begin
  var B := TMegaBoard(User);
  case Byte(Address) of
    $40..$7F:
      if Odd(Address) then
        Exit(B.FVDP.HCounter(B.FControl.Cycles))
      else
        Exit(B.FVDP.VCounter(B.FControl.Line, False));
    $80..$BF:
      if Odd(Address) then
        Exit(B.FVDP.ReadStatus)
      else
        Exit(B.FVDP.ReadData);
    $DC, $DD:
      if B.FTech then
      begin
        var A := B.Joy(0);
        var D := B.Joy(1);
        if B.FControl.Pad = $55 then
          Exit($EB or ((A and $40) shr 2) or ((D and $40) shr 4));
        if Odd(Address) then
          Exit($F0 or ((D and $3C) shr 2));
        Exit((A and $3F) or ((D and 3) shl 6));
      end;
  end;
  Result := $FF;
end;

procedure WritePort(User: Pointer; Address, Data: Cardinal);
begin
  var B := TMegaBoard(User);
  case Byte(Address) of
    $3F:
      B.FControl.Pad := Byte(Data);
    $7F:
      B.FPSG.Write(Byte(Data));
    $80..$BF:
      if Odd(Address) then
        B.FVDP.WriteControl(Byte(Data))
      else
        B.FVDP.WriteData(Byte(Data));
  end;
end;

constructor TMegaBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  FTech := Cart.RomSet.Board = 5;
  FBios := Cart['bios'];
  FROM := Copy(Cart['maincpu']);
  var Size := Cart.RomSet.Files[0].Size;
  case Cart.RomSet.Crypto of
    1:
      for var I := 0 to Size div 2 - 1 do
      begin
        var V := FROM[2 * I];
        FROM[2 * I] := FROM[2 * I + 1];
        FROM[2 * I + 1] := V;
      end;
    2:
      FSMS := TSGConsole.CreateModel(Copy(FROM, 0, Size), TSGModel.MasterSystem);
  end;
  if not FTech then
  begin
    var Info := Cart['instructions'];
    for var I := 0 to High(Info) do
    begin
      FROM[$300000 + 2 * I] := Info[I];
      FROM[$300001 + 2 * I] := Info[I];
    end;
  end;
  SetLength(FRAM, $10000);
  FCallbacks.UserData := Self;
  FCallbacks.ReadCallback := ReadMem;
  FCallbacks.WriteCallback := WriteMem;
  FCallbacks.PortReadCallback := ReadPort;
  FCallbacks.PortWriteCallback := WritePort;
  FVDP := TSMSVDP.Create;
  FPSG := TSN76489.Create(SN76489Sega);
  Attach(FROM);
  if not FTech then
  begin
    SetLength(FBus.SoundRAM, $6000);
    FBus.OnScanline := MenuLine;
  end;
  SetLength(FOverlay, Length(FPixels));
  SetLength(FAudio, 1500);
  Reset;
end;

destructor TMegaBoard.Destroy;
begin
  FPSG.Free;
  FVDP.Free;
  FSMS.Free;
  inherited;
end;

procedure TMegaBoard.Reset;
begin
  FFrameNumber := 0;
  FillChar(FCoins, SizeOf(FCoins), 0);
  FillChar(FControl, SizeOf(FControl), 0);
  FControl.BootROM := True;
  FCPU := Default(TZ80State);
  Z80StateInitialise(FCPU);
  Z80Reset(FCPU);
  for var I := 0 to 1 do
    FIO[I].Reset;
  FVDP.Reset;
  FPSG.Reset(True);
  FSystem.Reset;
  if FSMS <> nil then
    FSMS.Reset;
end;

function TMegaBoard.ScreenHeight: Integer;
begin
  Result := 224 + 224 * Ord(FTech);
end;

function TMegaBoard.Joy(Port: Integer): Byte;
begin
  Result := $FF;
  var K := FInput.PortButtons(Port);
  for var B := TEmulatorButton.Up to TEmulatorButton.Right do
    if B in K then
      Result := Result xor (1 shl Ord(B));
  if TEmulatorButton.B in K then
    Result := Result xor $10;
  if TEmulatorButton.C in K then
    Result := Result xor $20;
  if TEmulatorButton.A in K then
    Result := Result xor $40;
end;

function TMegaBoard.ReadIO(Chip, Port: Byte): Byte;
begin
  var Pins: Byte := 0;
  if Chip = 0 then
    case Port of
      0, 1:
        Pins := DIP[Port];
      4:
        Pins := FControl.Exp;
    end
  else
    case Port of
      0:
        begin
          Pins := IfThen(FTech, $FF, $B1);
          if TEmulatorButton.X in FInput.Buttons then
            Pins := Pins xor 1;
          if TEmulatorButton.Mode in FInput.Buttons2 then
            Pins := Pins xor $80;
        end;
      1:
        begin
          Pins := IfThen(FTech, $FF, $F3) xor Coins;
          if TEmulatorButton.Mode in FInput.Buttons then
            Pins := Pins xor $10;
          if TEmulatorButton.Y in FInput.Buttons then
            Pins := Pins xor $20;
          if TEmulatorButton.Start in FInput.Buttons then
            Pins := Pins xor $40;
          if TEmulatorButton.Start in FInput.Buttons2 then
            Pins := Pins xor $80;
        end;
      2:
        Pins := FControl.Exp;
      4:
        Pins := (FControl.Mode shr 4) and 1;
    end;
  Result := FIO[Chip].Read(Port, Pins);
end;

procedure TMegaBoard.WriteIO(Chip, Port, Data: Byte);
begin
  var V := FIO[Chip].Write(Port, Data);
  if FTech then
  begin
    if (Chip = 0) and (Port = 4) then
    begin
      FControl.Slot := V and 7;
      if FControl.Slot = 0 then
        if FSMS <> nil then
          FSMS.Reset
        else
          FSystem.Reset;
    end;
    // CXD1095 #2 D2 gates both game ports. E1 drives the flash circuit.
    if (Chip = 1) and (Port = 3) then
      FControl.Disabled := V and 4 <> 0;
    Exit;
  end;
  if Chip = 0 then
    case Port of
      3:
        begin
          FControl.Bank := V;
          FControl.BootROM := True;
        end;
      4:
        begin
          FControl.Width := V;
          FControl.Exp := (FControl.Exp and 7) or (V and $F8);
        end;
    end
  else
    case Port of
      2:
        FControl.Exp := (FControl.Exp and 7) or ((V and $70) shr 1);
      3:
        begin
          FControl.Mode := V;
          FControl.BootROM := V and $10 <> 0;
        end;
      4:
        begin
          if (V and 12 = 12) and (FControl.Reset and 12 = 0) then
            FSystem.ResetMainCPU;
          FControl.Reset := V;
        end;
    end;
end;

function TMegaBoard.Memory(Address: Word): Byte;
begin
  if FTech then
    case Address of
      $0000..$2FFF, $7000..$77FF:
        Exit(FBios[Address]);
      $3000..$3FFF:
        Exit(FRAM[$8000 + FControl.Slot * $1000 + (Address and $FFF)]);
      $6400..$6407:
        Exit(ReadIO(0, Address and 7));
      $6800..$6807:
        Exit(ReadIO(1, Address and 7));
      $8000..$9FFF:
        begin
          if FControl.Slot <> 0 then
            Exit($FF);
          var A := FControl.Address + (Address and $1FFF);
          if A < $400000 then
            Exit(FROM[A]);
          Exit(FSystem.ReadByte(A));
        end;
    end
  else
    case Address of
      $0000..$3FFF:
        Exit(FBios[Address]);
      $6200..$6207:
        Exit(ReadIO(0, Address and 7));
      $6400..$6407:
        Exit(ReadIO(1, Address and 7));
      $6600:
        Exit(FControl.Control);
      $6800..$77FF:
        Exit(FRAM[Address]);
      $8000..$FFFF:
        begin
          var Offset := Address and $7FFF;
          var A := FControl.Address + Cardinal(Offset);
          if A < $400000 then
          begin
            if FControl.BootROM then
              Exit(FBios[(FControl.Bank shr 6) * $8000 + Offset]);
            if FControl.Width and 8 <> 0 then
            begin
              if Offset >= $2000 then
                Exit(FBus.SoundRAM[Offset - $2000]);
              Exit(FRAM[$8000 + (FControl.Bank and 3) * $2000 + Offset]);
            end;
            Exit(FROM[A]);
          end;
          if A and $FFFFE0 = $A10000 then
            Exit(FSystem.ReadByte(A));
          Exit(0);
        end;
    end;
  if (Address >= $4000) and (Address < $6000) then
    Exit(FRAM[Address]);
  Result := $FF;
end;

procedure TMegaBoard.Store(Address: Word; Data: Byte);
begin
  case Address of
    $4000..$5FFF:
      FRAM[Address] := Data;
    $6000:
      begin
        FControl.Address := ((FControl.Address shr 1) or (Cardinal(Data and 1) shl 23)) and $FF8000;
        FControl.Serial := (FControl.Serial + 1) mod 9;
        if FControl.Serial = 0 then
          FControl.BootROM := False;
      end;
    $6400..$6407:
      WriteIO(Ord(not FTech), Address and 7, Data);
  else
    if FTech then
      case Address of
        $3000..$3FFF:
          FRAM[$8000 + FControl.Slot * $1000 + (Address and $FFF)] := Data;
        $6800..$6807:
          WriteIO(1, Address and 7, Data);
        $8000..$9FFF:
          if FControl.Slot = 0 then
            FSystem.WriteByte(FControl.Address + (Address and $1FFF), Data);
      end
    else
      case Address of
        $6200..$6207:
          WriteIO(0, Address and 7, Data);
        $6600:
          FControl.Control := Data;
        $6800..$77FF:
          FRAM[Address] := Data;
        $8000..$FFFF:
          begin
            var Offset := Address and $7FFF;
            var A := FControl.Address + Cardinal(Offset);
            if (A < $400000) and (FControl.Width and 8 <> 0) then
              if Offset >= $2000 then
                FBus.SoundRAM[Offset - $2000] := Data
              else
                FRAM[$8000 + (FControl.Bank and 3) * $2000 + Offset] := Data
            else if A and $FFFFE0 = $A10000 then
              FSystem.WriteByte(A, Data);
          end;
      end;
  end;
end;

function TMegaBoard.BusRead(Address: Cardinal; Time: Int64; out Data: Word): Boolean;
begin
  Result := True;
  if Address < $400000 then
    Data := (Word(FROM[Address]) shl 8) or FROM[Address + 1]
  else if not FTech and (Address = $A10006) then
    Data := FControl.Exp * $101
  else if not FTech and (Address and $FFE000 = $A02000) then
    Data := (Word(FBus.SoundRAM[Address and $1FFF]) shl 8) or FBus.SoundRAM[(Address and $1FFF) + 1]
  else if Address = $A10000 then
    Data := $A0A0
  else
    Result := False;
end;

function TMegaBoard.BusWrite(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean;
begin
  Result := True;
  if not FTech and (Address = $A10006) then
    FControl.Exp := (FControl.Exp and $F8) or (Data and 7)
  else if not FTech and (Address and $FFE000 = $A02000) then
  begin
    if Hi then
      FBus.SoundRAM[Address and $1FFF] := Data shr 8;
    if Lo then
      FBus.SoundRAM[(Address and $1FFF) + 1] := Byte(Data);
  end
  else
    Result := False;
end;

procedure TMegaBoard.MenuLine(Y: Integer);
begin
  FControl.Line := Y;
  while FControl.Cycles < 228 do
  begin
    Z80Interrupt(FCPU, Ord(FVDP.Interrupt));
    Inc(FControl.Cycles, Z80DoInstruction(FCPU, FCallbacks));
  end;
  Dec(FControl.Cycles, 228);
  var H := FVDP.ScreenHeight;
  if Y < H then
  begin
    FVDP.RenderLine(Y);
    var Row := Y + (224 - H) div 2 + Ord(FTech) * 224;
    if (Row >= 0) and (Row < ScreenHeight) then
      for var X := 0 to 319 do
      begin
        var SX := X * 4 div 5;
        if FTech or FVDP.Opaque(SX) then
          FOverlay[Row * 320 + X] := FVDP.Pixels[Y * 256 + SX];
      end;
  end;
  if Y = H + 1 then
    FVDP.VBlank;
  FVDP.EndLine(Y, 262);
  var Ticks := 228;
  while Ticks > 0 do
  begin
    var Step := Min(Ticks, (3579545 - FControl.Phase + 44099) div 44100);
    FPSG.Advance(Step);
    Dec(Ticks, Step);
    Inc(FControl.Phase, Step * 44100);
    if FControl.Phase >= 3579545 then
    begin
      Dec(FControl.Phase, 3579545);
      for var C := 0 to 1 do
        if FCount + C < Length(FAudio) then
          FAudio[FCount + C] := FPSG.Sample div 4;
      Inc(FCount, 2);
    end;
  end;
end;

procedure TMegaBoard.MenuFrame;
begin
  if FTech then
    for var Y := 0 to 261 do
      MenuLine(Y);
  for var I := 0 to High(FPixels) do
    if FOverlay[I] <> 0 then
      FPixels[I] := FOverlay[I];
  for var I := 0 to Min(FCount, Length(FSamples)) - 1 do
    FSamples[I] := EnsureRange(FSamples[I] + FAudio[I], -32768, 32767);
end;

procedure TMegaBoard.RunFrame;

  function SMSPad(Port: Integer): TEmulatorButtons;
  begin
    // TL and TR are wired to B and C on the arcade panel. Start is
    // sampled by the BIOS, not connected to the SMS pause NMI.
    var K := FInput.PortButtons(Port);
    Result := K * [TEmulatorButton.Up..TEmulatorButton.Right];
    if TEmulatorButton.B in K then
      Include(Result, TEmulatorButton.A);
    if TEmulatorButton.C in K then
      Include(Result, TEmulatorButton.B);
  end;

begin
  FCount := 0;
  FillChar(FOverlay[0], Length(FOverlay) * 4, 0);
  if FControl.Slot <> 0 then
  begin
    FillChar(FPixels[0], Length(FPixels) * 4, 0);
    SetLength(FSamples, 1470);
    FillChar(FSamples[0], Length(FSamples) * 2, 0);
  end
  else if FSMS <> nil then
  begin
    var Input := Default(TEmulatorInput);
    if not FControl.Disabled then
    begin
      Input.Buttons := SMSPad(0);
      Input.Buttons2 := SMSPad(1);
    end;
    FSMS.SetInput(Input, Default(TSGHostKeys));
    FSMS.RunFrame;
    for var Y := 0 to 191 do
      for var X := 0 to 319 do
        FPixels[(Y + 16) * 320 + X] := FSMS.VDP.Pixels[Y * 256 + X * 4 div 5];
    FSamples := Copy(FSMS.Samples, 0, FSMS.SampleFrames * 2);
  end
  else
  begin
    var A := Pad(0);
    var B := Pad(1);
    if not FTech then
    begin
      if FControl.Bank and $10 = 0 then
        Include(A, TMDButton.Start)
      else
        Exclude(A, TMDButton.Start);
      if FControl.Bank and $20 = 0 then
        Include(B, TMDButton.Start)
      else
        Exclude(B, TMDButton.Start);
    end;
    if FControl.Disabled then
      FSystem.SetInput([])
    else
      FSystem.SetInput(A, B);
    FSystem.RunFrame;
    CopyVideo;
  end;
  MenuFrame;
  FinishFrame;
end;

procedure TMegaBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FControl, SizeOf(FControl));
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FIO, SizeOf(FIO));
  if (FControl.Slot > 7) or (FControl.Address and $FF007FFF <> 0) or
    (FControl.Phase < 0) or (FControl.Phase >= 3579545) or
    (FControl.Cycles < 0) or (FControl.Cycles > 256) then
    raise EReadError.Create('Mega BIOS');
  if not FTech then
    State.Field(FBus.SoundRAM[0], Length(FBus.SoundRAM));
  FVDP.SerializeState(State);
  FPSG.SerializeState(State);
  if FSMS <> nil then
    FSMS.SerializeState(State);
end;

end.

