unit PS1.Arcade;

interface

uses
  System.SysUtils, Core.Emulation.Types, Core.Snapshots, PS1.Bus, PS1.Console,
  PS1.DMA, PS1.Arcade.ROMs, PS1.Arcade.ZNSound, PS1.Arcade.NamcoSound,
  HW.H8_300H;

type
  TPSArcade = class;

  TPSArcadeROMDMA = class(TPS1DMADevice)
  private
    FBoard: TPSArcade;
  public
    constructor Create(Board: TPSArcade);
    function DMAReadWords(Channel: Integer; Data: PCardinal; Count: Integer): Integer; override;
  end;

  TPSArcade = class(TPS1IOHandler)
  private
    type
      TZNKey = record
        Matrix: array[0..7, 0..7] of Byte;
        Latch: Byte;
        procedure Initialize(const Key: TBytes);
        function Exchange(Value: Byte): Byte;
      end;
  private
    FConsole: TPS1Console;
    FBoard: TPSArcadeBoard;
    FGame: TPSArcadeGame;
    FROM: TPSArcadeRegions;
    FClock: Integer;
    FDIP: Byte;
    FShared: array[0..$BFFF] of Byte;
    FEEPROM: array[0..$7FF] of Byte;
    FKeycus: array[0..15] of Word;
    FLinkRAM: TBytes;
    FLinkRegisters: array[0..$27] of Byte;
    FLinkCPU: TH8CPU;
    FLinkWorkRAM: TBytes;
    FLinkPeripheralRAM: array[0..$5FF] of Byte;
    FLinkOrigin: Int64;
    FLinkRunning: Boolean;
    FGun: array[0..1, 0..1] of Word;
    FDataBanks: array[0..7] of Byte;
    FBank: Word;
    FDMAOffset: Cardinal;
    FProgramDMA: TPSArcadeROMDMA;
    FZNSound: TZNQSoundBoard;
    FNamcoSound: TNamcoSound;
    FKeys: array[0..1] of TZNKey;
    FSelect, FMCUByte, FCoinControl: Byte;
    FPlayer, FKick: array[0..1] of Byte;
    FSystem, FService: Byte;
    FCoins: array[0..1] of Boolean;
    FSystem12IOReady: Boolean;
    function EEPROMBase: Cardinal;
    function ReadByte(Address: Cardinal): Byte;
    procedure WriteByte(Address: Cardinal; Value: Byte);
    function ExchangeSerial(Value: Byte; out Response: Byte; out Ack: Boolean): Boolean;
    procedure UpdateControls(const Input: TEmulatorInput; Coin1, Coin2: Boolean);
    procedure SynchronizeNamcoIO(Address: Cardinal);
    procedure SynchronizeLinkCPU;
    procedure StartLinkCPU;
    function LinkCPURead(Address: Cardinal; Size: Integer): Cardinal;
    procedure LinkCPUWrite(Address, Value: Cardinal; Size: Integer);
    function LinkPeripheralOffset(Address: Cardinal): Integer;
    function ReadKeycus(RegisterIndex: Integer): Word;
    procedure UpdateNamcoCabinet(const Input: TEmulatorInput; Coin1, Coin2: Boolean);
  public
    constructor Create(Board: TPSArcadeBoard; const ROM: TPSArcadeRegions; DIP: Byte; Game: TPSArcadeGame = TPSArcadeGame.Unspecified);
    destructor Destroy; override;
    procedure Reset;
    function RunFrame(const Input: TEmulatorInput; Coin1, Coin2: Boolean): TArray<SmallInt>;
    function ReadIO(Address: Cardinal; Size: Integer; out Value: Cardinal): Boolean; override;
    function WriteIO(Address, Value: Cardinal; Size: Integer): Boolean; override;
    procedure LoadEEPROM(const Data: TBytes);
    procedure SetGunPointer(X, Y: Integer; Valid: Boolean);
    function EEPROM: TBytes;
    procedure SerializeState(State: TStateArchive);
    property Console: TPS1Console read FConsole;
  end;

implementation

uses
  PS1.Types;

const
  MiB = 1024 * 1024;
  StateMagic = $31415350; // PSA1

function ROMByte(const Data: TBytes; Address: Cardinal): Byte; inline;
begin
  if Address >= Cardinal(Length(Data)) then
    Exit($FF);
  Result := Data[Address];
end;

// CAT702 linear transforms are described by smf in MAME's cat702.cpp.
function ApplyMatrix(Value: Byte; const Matrix: array of Byte): Byte;
begin
  Result := 0;
  for var Bit := 0 to 7 do
    if Value and (1 shl Bit) <> 0 then
      Result := Result xor Matrix[Bit];
end;

procedure TPSArcade.TZNKey.Initialize(const Key: TBytes);
begin
  for var Bit := 0 to 7 do
    Matrix[0, Bit] := Key[Bit];
  for var Row := 1 to 7 do
  begin
    for var Bit := 0 to 7 do
    begin
      var Last := Matrix[Row - 1, (Bit + 7) and 7];
      Matrix[Row, Bit] := ((Last and $7F) shl 1) or (((Last shr 7) xor (Last shr 6)) and 1);
    end;
    Matrix[Row, 7] := Matrix[Row, 7] xor Matrix[Row, 0];
  end;
end;

function TPSArcade.TZNKey.Exchange(Value: Byte): Byte;
const
  Initial: array[0..7] of Byte = ($FF, $FE, $FC, $F8, $F0, $E0, $C0, $7F);
begin
  Latch := ApplyMatrix(Latch, Initial);
  Result := 0;
  for var Bit := 0 to 7 do
  begin
    var Mask := 1 shl Bit;
    Result := Result or (Latch and Mask);
    if (Value and Mask) = 0 then
      Latch := ApplyMatrix(Latch, Matrix[Bit]);
  end;
end;

constructor TPSArcadeROMDMA.Create(Board: TPSArcade);
begin
  inherited Create;
  FBoard := Board;
end;

function TPSArcadeROMDMA.DMAReadWords(Channel: Integer; Data: PCardinal; Count: Integer): Integer;
begin
  var Offset := FBoard.FDMAOffset and $7FFFFFFF;
  var Region := TPSArcadeRegion.DataROM;
  if (FBoard.FDMAOffset and $80000000 <> 0) or
    (FBoard.Console.Bus.MemControl[0] = $1F300000) then
  begin
    Region := TPSArcadeRegion.ProgramROM;
    Offset := Offset and $FFFFFF;
  end
  else if FBoard.FGame = TPSArcadeGame.KaiunQuiz then
    Inc(Offset, Cardinal(FBoard.FBank) * 2 * MiB);
  var ROM := FBoard.FROM[Region];
  if Offset >= Cardinal(Length(ROM)) then
    Exit(0);
  Result := (Length(ROM) - Integer(Offset)) div 4;
  if Result > Count then
    Result := Count;
  for var I := 0 to Result - 1 do
  begin
    Data^ := PCardinal(@ROM[Offset])^;
    Inc(Offset, 4);
    Inc(Data);
  end;
end;

constructor TPSArcade.Create(Board: TPSArcadeBoard; const ROM: TPSArcadeRegions; DIP: Byte; Game: TPSArcadeGame);
const
  DefaultGames: array[TPSArcadeBoard] of TPSArcadeGame = (TPSArcadeGame.Tekken,
    TPSArcadeGame.Tekken3, TPSArcadeGame.StreetFighterEX, TPSArcadeGame.StreetFighterEX2);
begin
  inherited Create;
  FBoard := Board;
  if Game = TPSArcadeGame.Unspecified then
    Game := DefaultGames[Board];
  FGame := Game;
  FROM := ROM;
  if FGame = TPSArcadeGame.KartDuel then
  begin
    SetLength(FLinkRAM, $10000);
    SetLength(FLinkWorkRAM, $10000);
    FLinkCPU := TH8CPU.Create(LinkCPURead, LinkCPUWrite);
  end;
  if (FGame = TPSArcadeGame.PointBlank2) and (Length(FROM[TPSArcadeRegion.ProgramROM]) >= $331C8) and
    (PCardinal(@FROM[TPSArcadeRegion.ProgramROM][$331C4])^ = $1040FFFB) then
  begin
    // This revision waits for a DMA completion signal from the external board.
    // Use the documented standalone startup workaround for that known loop.
    FROM[TPSArcadeRegion.ProgramROM] := Copy(FROM[TPSArcadeRegion.ProgramROM]);
    PCardinal(@FROM[TPSArcadeRegion.ProgramROM][$331C4])^ := 0;
  end;
  FDIP := DIP and $F;
  FClock := PS1CPUClock;
  if Board in [TPSArcadeBoard.System12, TPSArcadeBoard.ZN2] then
    FClock := 50000000;
  FConsole := TPS1Console.Create(FROM[TPSArcadeRegion.ProgramROM], False, False, nil, 4 * MiB, FClock,
    1024, FGame = TPSArcadeGame.Tekken);
  FConsole.Bus.Expansion := Self;
  for var Port := 0 to 1 do
    FConsole.SetPad(Port, 0, False);
  FillChar(FEEPROM, SizeOf(FEEPROM), $FF);
  LoadEEPROM(ROM[TPSArcadeRegion.DefaultEEPROM]);
  case Board of
    TPSArcadeBoard.System11:
      if (Length(ROM[TPSArcadeRegion.SoundProgram]) = $80000) and
        (Length(ROM[TPSArcadeRegion.SoundBIOS]) = $4000) then
        FNamcoSound := TNamcoSound.Create(ROM[TPSArcadeRegion.SoundProgram],
          ROM[TPSArcadeRegion.Samples], ROM[TPSArcadeRegion.SoundBIOS], @FShared[0], FClock,
          FGame <> TPSArcadeGame.Tekken);
    TPSArcadeBoard.System12:
      begin
        FProgramDMA := TPSArcadeROMDMA.Create(Self);
        FConsole.DMA.Devices[5] := FProgramDMA;
        if Length(ROM[TPSArcadeRegion.SoundProgram]) = $80000 then
          FNamcoSound := TNamcoSound.Create(ROM[TPSArcadeRegion.SoundProgram],
            ROM[TPSArcadeRegion.Samples], nil, @FShared[0], FClock,
            FGame <> TPSArcadeGame.Tekken3);
      end;
    TPSArcadeBoard.ZN1, TPSArcadeBoard.ZN2:
      begin
        FKeys[0].Initialize(ROM[TPSArcadeRegion.MainKey]);
        FKeys[1].Initialize(ROM[TPSArcadeRegion.GameKey]);
        FConsole.SIO0.OnExchange := ExchangeSerial;
        FZNSound := TZNQSoundBoard.Create(ROM[TPSArcadeRegion.SoundProgram], ROM[TPSArcadeRegion.Samples], FClock);
      end;
  end;
  Reset;
end;

destructor TPSArcade.Destroy;
begin
  FConsole.Free;
  FLinkCPU.Free;
  FProgramDMA.Free;
  FZNSound.Free;
  FNamcoSound.Free;
  inherited;
end;

procedure TPSArcade.Reset;
begin
  FConsole.Reset;
  // The COH-700B startup expects the ROM boot descriptor in work RAM.
  if FGame in [TPSArcadeGame.KartDuel, TPSArcadeGame.MrDriller, TPSArcadeGame.PacaPacaPassion,
      TPSArcadeGame.PacaPacaPassion2, TPSArcadeGame.PacaPacaPassionSpecial, TPSArcadeGame.PointBlank2] then
    Move(FROM[TPSArcadeRegion.ProgramROM][$20280], FConsole.Bus.RAM[$10000], 12);
  FillChar(FShared, SizeOf(FShared), 0);
  FillChar(FCoins, SizeOf(FCoins), 0);
  FillChar(FKeycus, SizeOf(FKeycus), 0);
  if Length(FLinkRAM) <> 0 then
    FillChar(FLinkRAM[0], Length(FLinkRAM), 0);
  FillChar(FLinkRegisters, SizeOf(FLinkRegisters), 0);
  if FLinkCPU <> nil then
  begin
    FillChar(FLinkWorkRAM[0], Length(FLinkWorkRAM), 0);
    FillChar(FLinkPeripheralRAM, SizeOf(FLinkPeripheralRAM), 0);
    FLinkRunning := False;
    FLinkOrigin := 0;
    FLinkCPU.Reset;
  end;
  for var Player := 0 to 1 do
  begin
    FGun[Player, 0] := $231;
    FGun[Player, 1] := $A1;
  end;
  for var Bank := 0 to High(FDataBanks) do
    FDataBanks[Bank] := Bank;
  FBank := 0;
  FDMAOffset := 0;
  FSelect := $FF;
  FMCUByte := 0;
  FCoinControl := 0;
  FSystem12IOReady := False;
  FKeys[0].Latch := $FC;
  FKeys[1].Latch := $FC;
  if FZNSound <> nil then
    FZNSound.Reset;
  if FNamcoSound <> nil then
    FNamcoSound.Reset;
  UpdateControls(Default(TEmulatorInput), False, False);
end;

function TPSArcade.ExchangeSerial(Value: Byte; out Response: Byte; out Ack: Boolean): Boolean;
begin
  Response := $FF;
  Ack := False;
  Result := (FSelect and $8C) <> $8C;
  if FSelect and $04 = 0 then
    Response := Response and FKeys[0].Exchange(Value);
  if FSelect and $08 = 0 then
    Response := Response and FKeys[1].Exchange(Value);
  if FSelect and $80 = 0 then
  begin
    // Digital cabinets only send the DIP byte followed by a zero byte.
    if FMCUByte = 0 then
      Response := Response and ($10 or FDIP)
    else
      Response := 0;
    FMCUByte := 1;
    Ack := True;
  end;
end;

function TPSArcade.EEPROMBase: Cardinal;
begin
  case FBoard of
    TPSArcadeBoard.System11:
      Result := $1FA30000;
    TPSArcadeBoard.System12:
      Result := $1F140000;
  else
    Result := $1FAF0000;
  end;
end;

function TPSArcade.ReadByte(Address: Cardinal): Byte;
begin
  Result := $FF;
  case FBoard of
    TPSArcadeBoard.System11:
      case Address of
        $1F000000..$1F7FFFFF:
          Exit(ROMByte(FROM[TPSArcadeRegion.DataROM],
              Cardinal(FDataBanks[(Address shr 20) and 7]) * MiB + (Address and (MiB - 1))));
        $1FA04000..$1FA0FFFF:
          Exit(FShared[Address - $1FA04000]);
        $1FA20000..$1FA2001F:
          Exit(Byte(ReadKeycus((Address and $1F) shr 1) shr ((Address and 1) * 8)));
      end;
    TPSArcadeBoard.System12:
      case Address of
        $1F080000..$1F083FFF:
          Exit(FShared[Address - $1F080000]);
        $1F780000..$1F78FFFF:
          if FGame = TPSArcadeGame.KartDuel then
            Exit(FLinkRAM[Address and $FFFF])
          else if (FGame = TPSArcadeGame.PointBlank2) and (Address and $FFFF < 16) then
          begin
            var Index := (Address and $F) shr 2;
            Exit(Byte(FGun[Index shr 1, Index and 1] shr ((Address and 1) * 8)));
          end;
        $1F796000..$1F796023:
          if FGame = TPSArcadeGame.KartDuel then
            Exit(FLinkRegisters[Address and $3F]);
        $1F797000..$1F797003:
          if FGame = TPSArcadeGame.KartDuel then
            Exit(FLinkRegisters[$24 + (Address and 3)]);
        $1FA00000..$1FBFFFFF:
          Exit(ROMByte(FROM[TPSArcadeRegion.DataROM],
              Cardinal(FBank) * 2 * MiB + Address - $1FA00000));
      end;
  else
    case Address of
      $1F000000..$1F3FFFFF:
        Exit(ROMByte(FROM[TPSArcadeRegion.DataROM], Address - $1F000000));
      $1F400000..$1F7FFFFF:
        Exit(ROMByte(FROM[TPSArcadeRegion.DataROM], Cardinal(FBank) * 4 * MiB + Address - $1F000000));
      $1FA00000:
        Exit(FPlayer[0]);
      $1FA00100:
        Exit(FPlayer[1]);
      $1FA00200:
        Exit(FService);
      $1FA00300:
        Exit(FSystem);
      $1FA10200:
        Exit($69);
      $1FA10300:
        Exit(FSelect);
      $1FA20000:
        Exit(FCoinControl);
      $1FB40010:
        Exit(FKick[0]);
      $1FB40020:
        Exit(FKick[1]);
      $1FB80000..$1FBFFFFF:
        Exit(ROMByte(FROM[TPSArcadeRegion.CountryROM], Address - $1FB80000));
    end;
  end;
  var Base := EEPROMBase;
  if Address < Base then
    Exit;
  var Offset := Address - Base;
  if FBoard in [TPSArcadeBoard.System11, TPSArcadeBoard.System12] then
  begin
    if Odd(Offset) then
      Exit;
    Offset := Offset shr 1;
  end;
  if Offset < SizeOf(FEEPROM) then
    Result := FEEPROM[Offset];
end;

procedure TPSArcade.WriteByte(Address: Cardinal; Value: Byte);
begin
  case FBoard of
    TPSArcadeBoard.System11:
      case Address of
        $1F080000..$1F080003:
          if (FGame = TPSArcadeGame.MyAngel3) and not Odd(Address) then
            FBank := (Address and 2) shl 3;
        $1FA04000..$1FA0FFFF:
          FShared[Address - $1FA04000] := Value;
        $1FA20000..$1FA2001F:
          begin
            var RegisterIndex := (Address and $1F) shr 1;
            var Shift := (Address and 1) * 8;
            FKeycus[RegisterIndex] := (FKeycus[RegisterIndex] and not Word($FF shl Shift)) or
              (Word(Value) shl Shift);
          end;
        $1FA10020..$1FA1002F:
          if not Odd(Address) then
          begin
            var Bank := (Address - $1FA10020) shr 1;
            if FGame = TPSArcadeGame.MyAngel3 then
              FDataBanks[Bank] := (((Value and $C0) shr 3) or (Value and 7)) xor FBank
            else
              FDataBanks[Bank] := ((Value and $C0) shr 4) or (Value and 3);
          end;
      end;
    TPSArcadeBoard.System12:
      case Address of
        $1F000000:
          if FGame = TPSArcadeGame.KaiunQuiz then
          begin
            if Value and 8 <> 0 then
              FBank := (Value - 8) shl 2
            else
              FBank := (FBank and not Word(7)) or (Value and 7);
          end
          else
            FBank := (FBank and $FF00) or Value;
        $1F000001:
          if FGame <> TPSArcadeGame.KaiunQuiz then
            FBank := (FBank and $FF) or (Word(Value) shl 8);
        $1F080000..$1F083FFF:
          begin
            FShared[Address - $1F080000] := Value;
            if (Address and not Cardinal(1) = $1F083078) and
              (PWord(@FShared[$3078])^ = $3167) then
              FSystem12IOReady := True;
          end;
        $1F700000..$1F70FFFF:
          begin
            var Shift := 16 + (Address and 1) * 8;
            FDMAOffset := (FDMAOffset and ($FFFF0000 and not (Cardinal($FF) shl Shift))) or
              (Cardinal(Value) shl Shift) or (Address and $FFFE);
          end;
        $1F780000..$1F78FFFF:
          if FGame = TPSArcadeGame.KartDuel then
            FLinkRAM[Address and $FFFF] := Value;
        $1F796000..$1F796023:
          if FGame = TPSArcadeGame.KartDuel then
          begin
            FLinkRegisters[Address and $3F] := Value;
            case Address of
              $1F796000:
                FLinkRunning := False;
              $1F796002:
                if not FLinkRunning then
                  StartLinkCPU;
            end;
          end;
        $1F797000..$1F797003:
          if FGame = TPSArcadeGame.KartDuel then
            FLinkRegisters[$24 + (Address and 3)] := Value;
      end;
  else
    case Address of
      $1FA10300:
        begin
          if (FSelect and not Value) and $04 <> 0 then
            FKeys[0].Latch := $FC;
          if (FSelect and not Value) and $08 <> 0 then
            FKeys[1].Latch := $FC;
          if (FSelect and not Value) and $80 <> 0 then
            FMCUByte := 0;
          FSelect := Value;
        end;
      $1FA20000:
        FCoinControl := Value;
      $1FB00000:
        FBank := Value and $F;
      $1FB60000:
        FZNSound.Command(Value, FConsole.Scheduler.Now);
    end;
  end;
  var Base := EEPROMBase;
  if Address < Base then
    Exit;
  var Offset := Address - Base;
  if FBoard in [TPSArcadeBoard.System11, TPSArcadeBoard.System12] then
  begin
    if Odd(Offset) then
      Exit;
    Offset := Offset shr 1;
  end;
  if Offset < SizeOf(FEEPROM) then
    FEEPROM[Offset] := Value;
end;

function TPSArcade.ReadKeycus(RegisterIndex: Integer): Word;
var
  Value, Digits: Integer;
begin
  Result := $FFFF;
  case FGame of
    TPSArcadeGame.MyAngel3:
      if FKeycus[0] = $20 then
      begin
        if (RegisterIndex = 0) and ((FKeycus[1] = 0) or ((FKeycus[1] = $FFE0) or (FKeycus[1] = $FFFF))) then
          Exit($20);
        if RegisterIndex = 1 then
        begin
          if FKeycus[1] = $FFDF then
            Exit(0);
          if (FKeycus[1] = $FFE0) or (FKeycus[1] = $FFFF) then
            Exit($C443);
        end;
      end;
    TPSArcadeGame.PrimeGoalEX:
      if FKeycus[8] = 0 then
      begin
        if FKeycus[2] = $7256 then
          Value := FKeycus[10]
        else if ((FKeycus[2] = 0) or (FKeycus[2] = $100)) and (FKeycus[10] = $FF7F) then
          Value := 411
        else
          Exit;
        case RegisterIndex of
          0:
            Digits := Value;
          2:
            Digits := Value div 100;
          8:
            Digits := Value div 10000;
        else
          Exit;
        end;
        Result := (Digits mod 10) or ((Digits div 10 mod 10) shl 8);
      end;
    TPSArcadeGame.PocketRacer:
      if FKeycus[0] = 0 then
      begin
        if FKeycus[6] = $2F15 then
          Value := FKeycus[2]
        else if ((FKeycus[6] = 0) or (FKeycus[6] = $DC)) and (FKeycus[2] = $EFFF) then
          Value := 432
        else
          Exit;
        case RegisterIndex of
          2:
            Digits := Value;
          4:
            Digits := Value div 100;
          6:
            Digits := Value div 10000;
        else
          Exit;
        end;
        Result := (Digits mod 10) or ((Digits div 10 mod 10) shl 8);
      end;
  end;
end;

procedure TPSArcade.SynchronizeNamcoIO(Address: Cardinal);
begin
  if (FLinkCPU <> nil) and (Address >= $1F780000) and (Address <= $1F797003) then
    SynchronizeLinkCPU;
  if (FNamcoSound <> nil) and
    (((FBoard = TPSArcadeBoard.System11) and (Address >= $1FA04000) and (Address <= $1FA0FFFF)) or
    ((FBoard = TPSArcadeBoard.System12) and (Address >= $1F080000) and (Address <= $1F083FFF))) then
    FNamcoSound.RunTo(FConsole.Scheduler.Now);
end;

function TPSArcade.LinkPeripheralOffset(Address: Cardinal): Integer;
begin
  // Kart Duel uploads the H8 program to dual-port RAM. The standalone
  // controller still runs when the cabinet has no network peers.
  case Address of
    $200000..$2001FF:
      Result := Address - $200000;
    $400000..$400007:
      Result := $200 + Address - $400000;
    $410000..$41000F:
      Result := $208 + Address - $410000;
    $418002..$418007:
      Result := $218 + Address - $418002;
    $FFFD10..$FFFFFF:
      Result := $300 + Address - $FFFD10;
  else
    Result := -1;
  end;
end;

function TPSArcade.LinkCPURead(Address: Cardinal; Size: Integer): Cardinal;
begin
  Result := 0;
  for var I := 0 to Size - 1 do
  begin
    var At := (Address + Cardinal(I)) and $FFFFFF;
    var Value: Byte;
    case At of
      0..$FFFF:
        Value := FLinkRAM[At xor 1];
      $10000..$1FFFF:
        Value := FLinkWorkRAM[At and $FFFF];
    else
      var Offset := LinkPeripheralOffset(At);
      if Offset < 0 then
        Value := $FF
      else
        Value := FLinkPeripheralRAM[Offset];
    end;
    Result := (Result shl 8) or Value;
  end;
end;

procedure TPSArcade.LinkCPUWrite(Address, Value: Cardinal; Size: Integer);
begin
  for var I := 0 to Size - 1 do
  begin
    var At := (Address + Cardinal(I)) and $FFFFFF;
    var Part := Byte(Value shr ((Size - 1 - I) * 8));
    case At of
      0..$FFFF:
        FLinkRAM[At xor 1] := Part;
      $10000..$1FFFF:
        FLinkWorkRAM[At and $FFFF] := Part;
    else
      var Offset := LinkPeripheralOffset(At);
      if Offset >= 0 then
        FLinkPeripheralRAM[Offset] := Part;
    end;
  end;
end;

procedure TPSArcade.StartLinkCPU;
begin
  FLinkCPU.Reset;
  FLinkOrigin := FConsole.Scheduler.Now;
  FLinkRunning := True;
end;

procedure TPSArcade.SynchronizeLinkCPU;
const
  LinkClock = 14745600;
begin
  if not FLinkRunning then
    Exit;
  var MainCycles := FConsole.Scheduler.Now - FLinkOrigin;
  var Target := MainCycles div FClock * LinkClock + MainCycles mod FClock * LinkClock div FClock;
  while FLinkCPU.Cycles < Target do
    FLinkCPU.Step;
end;

function TPSArcade.ReadIO(Address: Cardinal; Size: Integer; out Value: Cardinal): Boolean;
begin
  SynchronizeNamcoIO(Address);
  Value := 0;
  for var I := 0 to Size - 1 do
    Value := Value or (Cardinal(ReadByte(Address + Cardinal(I))) shl (I * 8));
  Result := True;
end;

function TPSArcade.WriteIO(Address, Value: Cardinal; Size: Integer): Boolean;
begin
  SynchronizeNamcoIO(Address);
  for var I := 0 to Size - 1 do
    WriteByte(Address + Cardinal(I), Byte(Value shr (I * 8)));
  Result := True;
end;

function Contact(const Buttons: TEmulatorButtons; Button: TEmulatorButton; Bit: Integer): Word; inline;
begin
  Result := Ord(Button in Buttons) shl Bit;
end;

procedure TPSArcade.UpdateNamcoCabinet(const Input: TEmulatorInput; Coin1, Coin2: Boolean);
var
  Digital: array[0..1] of Byte;
  Ports: TNamcoInputs;
  Analog: TNamcoAnalog;
begin
  for var Player := 0 to 1 do
  begin
    var Buttons := Input.PortButtons(Player);
    Digital[Player] := Contact(Buttons, TEmulatorButton.Right, 0) or
      Contact(Buttons, TEmulatorButton.Left, 1) or Contact(Buttons, TEmulatorButton.Down, 2) or
      Contact(Buttons, TEmulatorButton.Up, 3) or Contact(Buttons, TEmulatorButton.A, 4) or
      Contact(Buttons, TEmulatorButton.B, 5) or Contact(Buttons, TEmulatorButton.C, 6) or
      Contact(Buttons, TEmulatorButton.Start, 7);
    if FGame in [TPSArcadeGame.MyAngel3, TPSArcadeGame.KaiunQuiz, TPSArcadeGame.PacaPacaPassion,
        TPSArcadeGame.PacaPacaPassion2, TPSArcadeGame.PacaPacaPassionSpecial] then
      Digital[Player] := (Digital[Player] and $8F) or Contact(Buttons, TEmulatorButton.A, 3) or
        Contact(Buttons, TEmulatorButton.B, 2) or Contact(Buttons, TEmulatorButton.C, 1) or
        Contact(Buttons, TEmulatorButton.X, 0)
    else if FGame = TPSArcadeGame.PrimeGoalEX then
      Digital[Player] := Digital[Player] and not Byte($40);
  end;
  var Service := TEmulatorButton.Mode in (Input.Buttons + Input.Buttons2);
  var Switches := (Ord(Service) shl 6) or (Ord(Coin1 or (TEmulatorButton.Select in Input.Buttons)) shl 5) or
    (Ord(Coin2 or (TEmulatorButton.Select in Input.Buttons2)) shl 4);
  var Wheel := 0;
  if Input.Analog[0].Valid then
    Wheel := Input.Analog[0].X;
  if TEmulatorButton.Left in Input.Buttons then
    Wheel := -32768;
  if TEmulatorButton.Right in Input.Buttons then
    Wheel := 32767;
  var Gas := Input.ButtonAmount(0, TEmulatorButton.A);
  var Brake := Input.ButtonAmount(0, TEmulatorButton.B);
  if Input.Analog[0].Valid then
  begin
    if Input.Analog[0].RightTrigger <> 0 then
      Gas := Input.Analog[0].RightTrigger / 255;
    if Input.Analog[0].LeftTrigger <> 0 then
      Brake := Input.Analog[0].LeftTrigger / 255;
  end;

  if FBoard = TPSArcadeBoard.System11 then
  begin
    for var Channel := Low(Analog) to High(Analog) do
      Analog[Channel] := $FF;
    Ports[0] := $FF;
    Ports[1] := $FF xor (Switches or (FDIP and 3));
    Ports[2] := not Digital[0];
    Ports[3] := not Digital[1];
    if FGame = TPSArcadeGame.PocketRacer then
    begin
      Ports[0] := $FF xor Contact(Input.Buttons, TEmulatorButton.B, 3);
      Ports[2] := $FF;
      Ports[3] := $FF;
      Analog[0] := $80 - Wheel * $48 div 32768;
      // The released pedal reads high, and pressing it lowers the ADC value.
      Analog[1] := $7F - Round(Gas * $7F);
    end
    else if FGame = TPSArcadeGame.PrimeGoalEX then
    begin
      Ports[0] := $FF xor (Contact(Input.Buttons2, TEmulatorButton.C, 4) or
        Contact(Input.Buttons2, TEmulatorButton.X, 5));
      Analog[1] := $FF - Contact(Input.Buttons, TEmulatorButton.X, 0) * $FF;
      Analog[2] := $FF - Contact(Input.Buttons, TEmulatorButton.C, 0) * $FF;
    end;
  end
  else
  begin
    Analog := Default(TNamcoAnalog);
    Ports[0] := not Digital[1];
    Ports[1] := not Digital[0];
    Ports[2] := $FF xor Switches;
    Ports[3] := $FF xor (Contact(Input.Buttons, TEmulatorButton.X, 1) or
      Contact(Input.Buttons, TEmulatorButton.Y, 2) or Contact(Input.Buttons, TEmulatorButton.Z, 3) or
      Contact(Input.Buttons2, TEmulatorButton.X, 5) or
      Contact(Input.Buttons2, TEmulatorButton.Y, 6) or Contact(Input.Buttons2, TEmulatorButton.Z, 7));
    if FGame = TPSArcadeGame.KartDuel then
    begin
      Analog[0] := Round(Brake * $15A);
      Analog[1] := Round(Gas * $15A);
      Analog[2] := $200 + Wheel * $120 div 32768;
    end
    else if FGame = TPSArcadeGame.PointBlank2 then
    begin
      if (FGun[0, 0] = 0) and Input.Analog[0].Valid then
      begin
        FGun[0, 0] := $DC + (Integer(Input.Analog[0].X) + 32768) * ($387 - $DC) div 65535;
        FGun[0, 1] := $28 + (Integer(Input.Analog[0].Y) + 32768) * ($11B - $28) div 65535;
      end;
      if Input.Analog[1].Valid then
      begin
        FGun[1, 0] := $DC + (Integer(Input.Analog[1].X) + 32768) * ($387 - $DC) div 65535;
        FGun[1, 1] := $28 + (Integer(Input.Analog[1].Y) + 32768) * ($11B - $28) div 65535;
      end;
    end;
  end;
  FNamcoSound.SetInputs(Ports, Analog, $FF xor (FDIP shl 4));
end;

procedure TPSArcade.UpdateControls(const Input: TEmulatorInput; Coin1, Coin2: Boolean);
const
  MatchButtons: array[0..5] of TEmulatorButton = (TEmulatorButton.A, TEmulatorButton.B,
    TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z);
  System11Coin: array[0..1] of Integer = ($7D1E, $7D20);
  System12Acknowledge: array[0..6] of Integer = ($30F0, $305E, $306A, $3078, $307A, $3240, $3940);
begin
  if (FNamcoSound <> nil) and
    not (FGame in [TPSArcadeGame.Tekken, TPSArcadeGame.Tekken3]) then
  begin
    UpdateNamcoCabinet(Input, Coin1, Coin2);
    Exit;
  end;
  var Service := TEmulatorButton.Mode in (Input.Buttons + Input.Buttons2);
  FSystem := $FF;
  if Service then
    FService := $FE
  else
    FService := $FF;
  var NewCoins: array[0..1] of Boolean;
  NewCoins[0] := Coin1 or (TEmulatorButton.Select in Input.Buttons);
  NewCoins[1] := Coin2 or (TEmulatorButton.Select in Input.Buttons2);
  if FBoard = TPSArcadeBoard.System12 then
  begin
    // The boot program holds the cabinet interface in setup until the
    // MCU accepts its initialization command.
    FSystem12IOReady := FSystem12IOReady or (PWord(@FShared[$3078])^ = $3167);
    if not FSystem12IOReady then
    begin
      NewCoins[0] := False;
      NewCoins[1] := False;
    end;
  end;
  for var Port := 0 to 1 do
  begin
    var Buttons := Input.PortButtons(Port);
    var Start := TEmulatorButton.Start in Buttons;
    var Directions := Contact(Buttons, TEmulatorButton.Up, 0) or
      Contact(Buttons, TEmulatorButton.Down, 1) or Contact(Buttons, TEmulatorButton.Left, 2) or
      Contact(Buttons, TEmulatorButton.Right, 3);
    var NamcoDirections := Contact(Buttons, TEmulatorButton.Right, 0) or
      Contact(Buttons, TEmulatorButton.Left, 1) or Contact(Buttons, TEmulatorButton.Down, 2) or
      Contact(Buttons, TEmulatorButton.Up, 3);
    var Actions: Word := 0;
    for var I := 0 to High(MatchButtons) do
      Actions := Actions or Contact(Buttons, MatchButtons[I], I);

    case FBoard of
      TPSArcadeBoard.System11:
        begin
          var Base := $7D00 + Port * 2 + 2;
          var Pad := (NamcoDirections shl 8) or ((Actions and 3) shl 12) or (Ord(Start) shl 15);
          PWord(@FShared[Base])^ := Pad or ((Pad and not PWord(@FShared[Base])^) shr 8);
          Base := $7D06 + Port * 2;
          var Extra := (Actions and $C) shl 10;
          PWord(@FShared[Base])^ := Extra or ((Extra and not PWord(@FShared[Base])^) shr 8);
          if NewCoins[Port] and not FCoins[Port] then
            PWord(@FShared[System11Coin[Port]])^ := (PWord(@FShared[System11Coin[Port]])^ + 1) and $FFFF;
        end;
      TPSArcadeBoard.System12:
        begin
          var Base := $3140 + Port * 2;
          PWord(@FShared[$3180 + Port * 2])^ := PWord(@FShared[Base])^;
          var Pad := $F or (Ord(Start) shl 15) or (NamcoDirections shl 10);
          for var I := 0 to High(MatchButtons) do
            Pad := Pad or Integer(((Actions shr I) and 1) shl (9 - I));
          PWord(@FShared[Base])^ := Pad;
          Base := $32C0 + Port * 2;
          if NewCoins[Port] and not FCoins[Port] then
            PWord(@FShared[Base])^ := (PWord(@FShared[Base])^ + 1) and $FFFF;
          PWord(@FShared[$3900 + Port * 2])^ := PWord(@FShared[Base])^;
        end;
    else
      FPlayer[Port] := $FF xor (Directions or ((Actions and 7) shl 4));
      FKick[Port] := $FF xor (Actions shr 3);
      FSystem := FSystem xor ((Ord(Start) or (Ord(NewCoins[Port]) shl 4)) shl Port);
    end;
    FCoins[Port] := NewCoins[Port];
  end;
  if FBoard = TPSArcadeBoard.System11 then
    FShared[$7D00] := (FDIP and 3) or (Ord(Service) shl 2)
  else if FBoard = TPSArcadeBoard.System12 then
  begin
    // At vblank the cabinet MCU publishes its status and acknowledges the
    // main CPU's cabinet and audio requests through the shared RAM.
    for var Address in System12Acknowledge do
      PWord(@FShared[Address])^ := 0;
    PWord(@FShared[$3002])^ := $7601;
    PWord(@FShared[$3380])^ := $7F1F or ((FDIP and 3) shl 5) or (Ord(Service) shl 15);
  end;
end;

function TPSArcade.RunFrame(const Input: TEmulatorInput; Coin1, Coin2: Boolean): TArray<SmallInt>;
begin
  UpdateControls(Input, Coin1, Coin2);
  if FZNSound <> nil then
    FZNSound.BeginFrame;
  if FNamcoSound <> nil then
    FNamcoSound.BeginFrame;
  FConsole.RunFrame;
  if FLinkCPU <> nil then
    SynchronizeLinkCPU;
  FConsole.SPU.TakeSamples;
  Result := nil;
  if FZNSound <> nil then
  begin
    FZNSound.RunTo(FConsole.Scheduler.Now);
    // The ZN sound board supplies the game mix at the host audio rate.
    Result := FZNSound.EndFrame;
  end;
  if FNamcoSound <> nil then
  begin
    FNamcoSound.RunTo(FConsole.Scheduler.Now);
    Result := FNamcoSound.EndFrame;
  end;
end;

procedure TPSArcade.LoadEEPROM(const Data: TBytes);
begin
  if Length(Data) = SizeOf(FEEPROM) then
    Move(Data[0], FEEPROM, SizeOf(FEEPROM));
end;

procedure TPSArcade.SetGunPointer(X, Y: Integer; Valid: Boolean);
begin
  if not Valid then
  begin
    FGun[0, 0] := 0;
    FGun[0, 1] := 0;
    Exit;
  end;
  var MaxX := FConsole.FrameWidth - 1;
  var MaxY := FConsole.FrameHeight - 1;
  if (MaxX < 1) or (MaxY < 1) then
    Exit;
  if X < 0 then
    X := 0
  else if X > MaxX then
    X := MaxX;
  if Y < 0 then
    Y := 0
  else if Y > MaxY then
    Y := MaxY;
  FGun[0, 0] := $DC + X * ($387 - $DC) div MaxX;
  FGun[0, 1] := $28 + Y * ($11B - $28) div MaxY;
end;

function TPSArcade.EEPROM: TBytes;
begin
  SetLength(Result, SizeOf(FEEPROM));
  Move(FEEPROM, Result[0], SizeOf(FEEPROM));
end;

procedure TPSArcade.SerializeState(State: TStateArchive);
begin
  var Magic := StateMagic;
  var Board := Ord(FBoard);
  State.Field(Magic, SizeOf(Magic));
  State.Field(Board, SizeOf(Board));
  if (Magic <> StateMagic) or (Board <> Ord(FBoard)) then
    raise EPS1Error.Create('Incorrect PS1 arcade board state');
  FConsole.SerializeState(State);
  State.Field(FShared, SizeOf(FShared));
  State.Field(FEEPROM, SizeOf(FEEPROM));
  State.Field(FDataBanks, SizeOf(FDataBanks));
  State.Field(FBank, SizeOf(FBank));
  State.Field(FDMAOffset, SizeOf(FDMAOffset));
  State.Field(FSelect, SizeOf(FSelect));
  State.Field(FMCUByte, SizeOf(FMCUByte));
  State.Field(FCoinControl, SizeOf(FCoinControl));
  State.Field(FCoins, SizeOf(FCoins));
  State.Field(FSystem12IOReady, SizeOf(FSystem12IOReady));
  for var Key := 0 to 1 do
    State.Field(FKeys[Key].Latch, SizeOf(Byte));
  if FGame in [TPSArcadeGame.MyAngel3, TPSArcadeGame.PocketRacer, TPSArcadeGame.PrimeGoalEX] then
    State.Field(FKeycus, SizeOf(FKeycus));
  if FGame = TPSArcadeGame.KartDuel then
  begin
    State.Field(FLinkRAM[0], Length(FLinkRAM));
    State.Field(FLinkRegisters, SizeOf(FLinkRegisters));
    if (State.Version = 0) or (State.Version >= 3) then
    begin
      FLinkCPU.SerializeState(State);
      State.Field(FLinkWorkRAM[0], Length(FLinkWorkRAM));
      State.Field(FLinkPeripheralRAM, SizeOf(FLinkPeripheralRAM));
      State.Field(FLinkOrigin, SizeOf(FLinkOrigin));
      State.Field(FLinkRunning, SizeOf(FLinkRunning));
    end
    else if State.Loading then
    begin
      // Older states already contain the uploaded firmware and mailboxes.
      FillChar(FLinkWorkRAM[0], Length(FLinkWorkRAM), 0);
      FillChar(FLinkPeripheralRAM, SizeOf(FLinkPeripheralRAM), 0);
      var ResetVector := LinkCPURead(0, 4);
      if (ResetVector >= $100) and (ResetVector < $10000) and not Odd(ResetVector) then
        StartLinkCPU
      else
        FLinkRunning := False;
    end;
  end
  else if FGame = TPSArcadeGame.PointBlank2 then
    State.Field(FGun, SizeOf(FGun));
  if FZNSound <> nil then
    FZNSound.SerializeState(State);
  if FNamcoSound <> nil then
    if State.Loading and (State.Version = 1) then
      FNamcoSound.Reset(FConsole.Scheduler.Now)
    else
      FNamcoSound.SerializeState(State);
end;

end.

