unit C64.Machine;

interface

uses
  System.SysUtils, System.UITypes, Core.Input.Keyboard, Core.Snapshots, HW.MOS6510,
  C64.CIA, C64.Media, C64.Drive1541, HW.Sound.SID;

const
  C64Width = 384;
  C64SampleRate = 44100;

type
  TC64Machine = class
  private
    type
      TMachineState = packed record
        RAM: array[0..65535] of Byte;
        ColorRAM: array[0..1023] of Byte;
        VIC: array[0..63] of Byte;
        CIA1, CIA2: TC64CIA;
        Raster, Cycle, AudioPhase, TODPhase, Bank, TapeOffset, TapeCycles: Integer;
        AutoIndex, AutoStage: Integer;
        LoadReturn: Word;
        LoadReturnSP: Byte;
        Frame: UInt64;
        NMILine, DEN, CartridgeDisabled, CartridgeLocked, TapePlaying: Boolean;
      end;
  private
    FState: TMachineState;
    FCPU: TCPU6510;
    FSound: TSID;
    FDrive: TDrive1541;
    FFirmware: TC64Firmware;
    FMedia: TC64Media;
    FPixels: TArray<TAlphaColor>;
    FKeys: array[0..7] of Byte;
    FJoy1, FJoy2: Byte;
    FRestore, FAutoStart, FNTSC, FTapeButton: Boolean;
    FClock, FCyclesPerLine, FLines, FTop, FHeight, FTODFrequency: Integer;
    function Port: Byte;
    function KernalVisible: Boolean;
    function ReadMemory(Address: Word): Byte;
    procedure WriteMemory(Address: Word; Value: Byte);
    function ReadIO(Address: Word): Byte;
    procedure WriteIO(Address: Word; Value: Byte);
    function VICRead(Bank, Address: Integer): Byte;
    function VideoIRQ: Boolean;
    procedure RasterIRQ;
    procedure RenderLine;
    procedure ClockTape;
    procedure UpdateInterrupts;
    procedure AutoStart;
    procedure KernalLoad;
  public
    constructor Create(const Firmware: TC64Firmware; Media: TC64Media; NTSC: Boolean; SIDModel: TSIDModel; AutoRun: Boolean; const DriveROM: TBytes = nil; const DiskOverlay: TBytes = nil; DriveWriteProtected: Boolean = False);
    destructor Destroy; override;
    procedure TransportPlay(Playing: Boolean);
    procedure Reset;
    procedure SetInput(const Keys: THostKeyboardKeys; Joy1, Joy2: Byte);
    procedure RunFrame(out Samples: TArray<SmallInt>);
    procedure TransferState(State: TStateArchive);
    function FrameRate: Double;
    function FrameNumber: UInt64;
    function Pixels: TArray<TAlphaColor>;
    function ChangedDiskImage: TBytes;
    property Height: Integer read FHeight;
  end;

implementation

uses
  System.Classes, System.Math, HW.MOS6502;

const
  Palette: array[0..15] of TAlphaColor = (
    $FF000000, $FFFFFFFF, $FF813338, $FF75CEC8, $FF8E3C97, $FF56AC4D, $FF2E2C9B, $FFEDF171,
    $FF8E5029, $FF553800, $FFC46C71, $FF4A4A4A, $FF7B7B7B, $FFA9FF9F, $FF706DEB, $FFB2B2B2);
  Matrix: array[0..7, 0..7] of Byte = (
    (vkBack, vkReturn, vkRight, vkF7, vkF1, vkF3, vkF5, vkDown),
    (Ord('3'), Ord('W'), Ord('A'), Ord('4'), Ord('Z'), Ord('S'), Ord('E'), vkShift),
    (Ord('5'), Ord('R'), Ord('D'), Ord('6'), Ord('C'), Ord('F'), Ord('T'), Ord('X')),
    (Ord('7'), Ord('Y'), Ord('G'), Ord('8'), Ord('B'), Ord('H'), Ord('U'), Ord('V')),
    (Ord('9'), Ord('I'), Ord('J'), Ord('0'), Ord('M'), Ord('K'), Ord('O'), Ord('N')),
    (vkAdd, Ord('P'), Ord('L'), vkMinus, vkPeriod, vkQuote, vkLeftBracket, vkComma),
    (vkBackslash, vkMultiply, vkSemicolon, vkHome, vkShift, vkEqual, vkRightBracket, vkSlash),
    (Ord('1'), vkTilde, vkControl, Ord('2'), vkSpace, vkMenu, Ord('Q'), vkEscape));

constructor TC64Machine.Create(const Firmware: TC64Firmware; Media: TC64Media; NTSC: Boolean; SIDModel: TSIDModel; AutoRun: Boolean; const DriveROM, DiskOverlay: TBytes; DriveWriteProtected: Boolean);
begin
  inherited Create;
  for var Index := Low(Firmware) to High(Firmware) do
    if Length(Firmware[Index]) <> C64FirmwareSizes[Index] then
      raise EArgumentException.Create('Invalid C64 firmware size.');
  FFirmware := Firmware;
  FMedia := Media;
  FAutoStart := AutoRun;
  FNTSC := NTSC;
  if NTSC then
  begin
    FClock := 1022727;
    FCyclesPerLine := 65;
    FLines := 263;
    FTop := 23;
    FHeight := 240;
    FTODFrequency := 60;
  end
  else
  begin
    FClock := 985248;
    FCyclesPerLine := 63;
    FLines := 312;
    FTop := 15;
    FHeight := 272;
    FTODFrequency := 50;
  end;
  SetLength(FPixels, C64Width * FHeight);
  FCPU := TCPU6510.Create;
  FCPU.Connect(ReadMemory, WriteMemory);
  FSound := TSID.Create(SIDModel, FClock, C64SampleRate);
  if DriveROM <> nil then
    FDrive := TDrive1541.Create(DriveROM, FMedia.DiskImage, DiskOverlay,
      FMedia.Kind = TC64MediaKind.DiskGCR, DriveWriteProtected);
  Reset;
end;

destructor TC64Machine.Destroy;
begin
  FDrive.Free;
  FSound.Free;
  FCPU.Free;
  inherited;
end;

procedure TC64Machine.Reset;
begin
  FState := Default(TMachineState);
  for var Address := 0 to High(FState.RAM) do
    FState.RAM[Address] := Byte((Address shr 6) and 1) * $FF;
  FState.RAM[0] := $2F;
  FState.RAM[1] := $37;
  FState.CIA1.Reset;
  FState.CIA2.Reset;
  if not FNTSC then
    FState.CIA1.WriteRegister(14, $80);
  FState.TapePlaying := FAutoStart and (FMedia.Kind = TC64MediaKind.TapePulses);
  FState.AutoStage := Ord(FAutoStart and (FMedia.InitialCommand <> ''));
  FillChar(FKeys, SizeOf(FKeys), 0);
  FJoy1 := 0;
  FJoy2 := 0;
  FRestore := False;
  FTapeButton := False;
  for var Index := 0 to High(FPixels) do
    FPixels[Index] := Palette[0];
  FSound.Reset;
  if FDrive <> nil then
    FDrive.Reset;
  FCPU.Reset;
end;

function TC64Machine.Port: Byte;
begin
  Result := (FState.RAM[1] and FState.RAM[0]) or ($FF xor FState.RAM[0]);
  if FState.TapePlaying and (FState.RAM[0] and $10 = 0) then
    Result := Result and $EF;
end;

function TC64Machine.KernalVisible: Boolean;
begin
  Result := (Port and 2 <> 0) and
    (FState.CartridgeDisabled or FMedia.Game or not FMedia.Exrom);
end;

function TC64Machine.ReadMemory(Address: Word): Byte;
begin
  if Address = 1 then
    Exit(Port);
  var Pins := Port;
  var Game := FMedia.Game or FState.CartridgeDisabled;
  var Exrom := FMedia.Exrom or FState.CartridgeDisabled;
  var Ultimax := not Game and Exrom;
  case Address of
    $1000..$7FFF, $C000..$CFFF:
      if Ultimax then
        Exit($FF);
    $8000..$9FFF:
      if Ultimax or (not Exrom and (Pins and 3 = 3)) then
        Exit(FMedia.CartridgeRead(False, FState.Bank, Address and $1FFF));
    $A000..$BFFF:
      begin
        if Ultimax then
          Exit($FF);
        if not Game and not Exrom and (Pins and 2 <> 0) then
          Exit(FMedia.CartridgeRead(True, FState.Bank, Address and $1FFF));
        if Game and (Pins and 3 = 3) then
          Exit(FFirmware[0][Address and $1FFF]);
      end;
    $D000..$DFFF:
      if Ultimax or (Pins and 3 <> 0) then
      begin
        if Ultimax or (Pins and 4 <> 0) then
          Exit(ReadIO(Address));
        Exit(FFirmware[2][Address and $FFF]);
      end;
    $E000..$FFFF:
      begin
        if Ultimax then
          Exit(FMedia.CartridgeRead(True, FState.Bank, Address and $1FFF));
        if Pins and 2 <> 0 then
          Exit(FFirmware[1][Address and $1FFF]);
      end;
  end;
  Result := FState.RAM[Address];
end;

procedure TC64Machine.WriteMemory(Address: Word; Value: Byte);
begin
  var Ultimax := not FState.CartridgeDisabled and not FMedia.Game and FMedia.Exrom;
  if (Address >= $D000) and (Address < $E000) then
  begin
    var Pins := Port;
    if Ultimax or ((Pins and 3 <> 0) and (Pins and 4 <> 0)) then
    begin
      WriteIO(Address, Value);
      Exit;
    end;
  end;
  if not Ultimax or (Address < $1000) then
    FState.RAM[Address] := Value;
end;

function TC64Machine.VideoIRQ: Boolean;
begin
  Result := FState.VIC[$19] and FState.VIC[$1A] and 15 <> 0;
end;

function TC64Machine.ReadIO(Address: Word): Byte;
begin
  case Address of
    $D000..$D3FF:
      begin
        var Reg := Address and 63;
        case Reg of
          $11:
            Exit((FState.VIC[$11] and $7F) or ((FState.Raster shr 1) and $80));
          $12:
            Exit(Byte(FState.Raster));
          $16:
            Exit(FState.VIC[Reg] or $C0);
          $18:
            Exit(FState.VIC[Reg] or 1);
          $19:
            Exit(FState.VIC[Reg] or $70 or (Ord(VideoIRQ) shl 7));
          $1A:
            Exit(FState.VIC[Reg] or $F0);
          $1E, $1F:
            begin
              Result := FState.VIC[Reg];
              FState.VIC[Reg] := 0;
              Exit;
            end;
          $20..$2E:
            Exit(FState.VIC[Reg] or $F0);
          $2F..$3F:
            Exit($FF);
        end;
        Exit(FState.VIC[Reg]);
      end;
    $D400..$D7FF:
      Exit(FSound.ReadRegister(Address and 31));
    $D800..$DBFF:
      Exit(FState.ColorRAM[Address and $3FF] or $F0);
    $DC00..$DCFF:
      begin
        var A := FState.CIA1.Pins(0) and not FJoy2;
        var B := FState.CIA1.Pins(1) and not FJoy1;
        var LastA, LastB: Byte;
        if Address and 15 <= 1 then
          repeat
            LastA := A;
            LastB := B;
            for var Row := 0 to 7 do
            begin
              if A and (1 shl Row) = 0 then
                B := B and not FKeys[Row];
              if FKeys[Row] and not B <> 0 then
                A := A and not (1 shl Row);
            end;
          until (LastA = A) and (LastB = B);
        Exit(FState.CIA1.ReadRegister(Address and 15, A, B));
      end;
    $DD00..$DDFF:
      begin
        var A := FState.CIA2.Pins(0);
        // Bits 6 and 7 sense the common open-collector IEC wires.
        if FDrive <> nil then
          A := (A and $3F) or FDrive.IECInputs
        else
          A := (A and $3F) or ((not FState.CIA2.DrivenHigh(0) and $10) shl 2) or
            ((not FState.CIA2.DrivenHigh(0) and $20) shl 2);
        Exit(FState.CIA2.ReadRegister(Address and 15, A, FState.CIA2.Pins(1)));
      end;
  end;
  Result := $FF;
end;

procedure TC64Machine.WriteIO(Address: Word; Value: Byte);
begin
  case Address of
    $D000..$D3FF:
      begin
        var Reg := Address and 63;
        case Reg of
          $13, $14, $1E, $1F, $2F..$3F:
            Exit;
          $19:
            Value := FState.VIC[$19] and not (Value and 15);
          $20..$2E:
            Value := Value and 15;
        end;
        FState.VIC[Reg] := Value;
        if (Reg = $11) and (FState.Raster = $30) and (Value and $10 <> 0) then
          FState.DEN := True;
      end;
    $D400..$D7FF:
      FSound.WriteRegister(Address and 31, Value);
    $D800..$DBFF:
      FState.ColorRAM[Address and $3FF] := Value and 15;
    $DC00..$DCFF:
      FState.CIA1.WriteRegister(Address and 15, Value);
    $DD00..$DDFF:
      begin
        FState.CIA2.WriteRegister(Address and 15, Value);
        if (FDrive <> nil) and (Address and 15 in [0, 2]) then
          FDrive.SetHostOutputs(FState.CIA2.DrivenHigh(0));
      end;
    $DE00..$DEFF:
      case FMedia.CartridgeType of
        5:
          FState.Bank := Value and $3F;
        19:
          begin
            FState.Bank := Value and $3F;
            FState.CartridgeDisabled := Value and $80 <> 0;
          end;
      end;
    $DF00..$DFFF:
      if (Address = $DF00) and (FMedia.CartridgeType = 8) and not FState.CartridgeLocked then
      begin
        FState.Bank := Value and 3;
        FState.CartridgeDisabled := Value and 4 <> 0;
        FState.CartridgeLocked := Value and 8 <> 0;
      end;
  end;
end;

function TC64Machine.VICRead(Bank, Address: Integer): Byte;
begin
  Address := Address and $3FFF;
  if not FState.CartridgeDisabled and not FMedia.Game and FMedia.Exrom and (Address >= $3000) then
    Exit(FMedia.CartridgeRead(True, FState.Bank, Address and $1FFF));
  if (Bank and 1 = 0) and (Address and $3000 = $1000) then
    Exit(FFirmware[2][Address and $FFF]);
  Result := FState.RAM[(Bank shl 14) or Address];
end;

procedure TC64Machine.RasterIRQ;
begin
  var Compare := Integer(FState.VIC[$12]) or ((FState.VIC[$11] and $80) shl 1);
  if Compare = FState.Raster then
    FState.VIC[$19] := FState.VIC[$19] or 1;
end;

procedure TC64Machine.RenderLine;
var
  Foreground: array[0..C64Width - 1] of Boolean;
  SpritePixels: array[0..C64Width - 1] of Byte;
  BackgroundPixels: array[0..C64Width - 1] of TAlphaColor;
begin
  var Line := FState.Raster - FTop;
  if (Line < 0) or (Line >= FHeight) then
    Exit;
  var Offset := Line * C64Width;
  var Border := Palette[FState.VIC[$20]];
  for var X := 0 to C64Width - 1 do
    FPixels[Offset + X] := Border;
  var DisplayY := FState.Raster - $30 - (FState.VIC[$11] and 7);
  var Tall := FState.VIC[$11] and 8 <> 0;
  var Top := $33 + 4 * Ord(not Tall);
  var Bottom := $FB - 4 * Ord(not Tall);
  if (FState.VIC[$11] and $10 = 0) or (FState.Raster < Top) or (FState.Raster >= Bottom) then
    Exit;
  var Wide := FState.VIC[$16] and 8 <> 0;
  var FirstX := 32 + 8 * Ord(not Wide);
  var LastX := 352 - 8 * Ord(not Wide);
  var Bank := FState.CIA2.Pins(0) xor 3;
  Bank := Bank and 3;
  var Screen := (FState.VIC[$18] and $F0) shl 6;
  var Character := (FState.VIC[$18] and $0E) shl 10;
  var Bitmap := FState.VIC[$11] and $20 <> 0;
  var Extended := FState.VIC[$11] and $40 <> 0;
  var Multi := FState.VIC[$16] and $10 <> 0;
  var ShiftX := 32 + (FState.VIC[$16] and 7);
  FillChar(Foreground, SizeOf(Foreground), 0);
  for var X := FirstX to LastX - 1 do
    FPixels[Offset + X] := Palette[FState.VIC[$21]];
  if (DisplayY >= 0) and (DisplayY < 200) then
    for var Column := 0 to 39 do
    begin
      var Cell := DisplayY div 8 * 40 + Column;
      var Code := VICRead(Bank, Screen + Cell);
      var Color := FState.ColorRAM[Cell];
      var Bits: Byte;
      if Bitmap then
        Bits := VICRead(Bank, (Character and $2000) + Cell * 8 + (DisplayY and 7))
      else
        Bits := VICRead(Bank, (Character + (Code and ($FF shr (2 * Ord(Extended)))) * 8) + (DisplayY and 7));
      var MultiCell := Multi and (Bitmap or (Color and 8 <> 0));
      for var Dot := 0 to 7 do
      begin
        var X := ShiftX + Column * 8 + Dot;
        if (X < FirstX) or (X >= LastX) then
          Continue;
        var Ink := FState.VIC[$21];
        if Extended and not Bitmap then
          Ink := FState.VIC[$21 + (Code shr 6)];
        if Extended and (Multi or Bitmap) then
          Ink := 0
        else if MultiCell then
        begin
          var Pair := (Bits shr ((7 - Dot) and 6)) and 3;
          Foreground[X] := Pair >= 2;
          if Bitmap then
            case Pair of
              1:
                Ink := Code shr 4;
              2:
                Ink := Code and 15;
              3:
                Ink := Color;
            end
          else
            case Pair of
              1, 2:
                Ink := FState.VIC[$21 + Pair];
              3:
                Ink := Color and 7;
            end;
        end
        else
        begin
          Foreground[X] := Bits and ($80 shr Dot) <> 0;
          if Bitmap then
          begin
            if Foreground[X] then
              Ink := Code shr 4
            else
              Ink := Code and 15;
          end
          else if Foreground[X] then
            Ink := Color;
        end;
        FPixels[Offset + X] := Palette[Ink];
      end;
    end;
  if FState.VIC[$15] = 0 then
    Exit;
  Move(FPixels[Offset], BackgroundPixels[0], SizeOf(BackgroundPixels));
  FillChar(SpritePixels, SizeOf(SpritePixels), 0);
  for var Sprite := 7 downto 0 do
  begin
    var Mask := 1 shl Sprite;
    if FState.VIC[$15] and Mask = 0 then
      Continue;
    var Row := FState.Raster - Integer(FState.VIC[Sprite * 2 + 1]);
    if FState.VIC[$17] and Mask <> 0 then
      Row := Row div 2 - Ord(Row = -1);
    if (Row < 0) or (Row >= 21) then
      Continue;
    var SX := Integer(FState.VIC[Sprite * 2]) + 8 + 256 * Ord(FState.VIC[$10] and Mask <> 0);
    var Ptr := VICRead(Bank, Screen + 1016 + Sprite) * 64 + Row * 3;
    var Pattern := (Integer(VICRead(Bank, Ptr)) shl 16) or
      (Integer(VICRead(Bank, Ptr + 1)) shl 8) or VICRead(Bank, Ptr + 2);
    var Scale := 1 + Ord(FState.VIC[$1D] and Mask <> 0);
    for var Dot := 0 to 24 * Scale - 1 do
    begin
      var X := SX + Dot;
      if (X < FirstX) or (X >= LastX) then
        Continue;
      var BitIndex := 23 - Dot div Scale;
      var Ink := FState.VIC[$27 + Sprite];
      if FState.VIC[$1C] and Mask <> 0 then
        case (Pattern shr (BitIndex and $FE)) and 3 of
          0:
            Continue;
          1:
            Ink := FState.VIC[$25];
          3:
            Ink := FState.VIC[$26];
        end
      else if Pattern and (1 shl BitIndex) = 0 then
        Continue;
      if SpritePixels[X] <> 0 then
      begin
        if FState.VIC[$1E] = 0 then
          FState.VIC[$19] := FState.VIC[$19] or 4;
        FState.VIC[$1E] := FState.VIC[$1E] or SpritePixels[X] or Mask;
      end;
      SpritePixels[X] := SpritePixels[X] or Mask;
      if Foreground[X] then
      begin
        if FState.VIC[$1F] = 0 then
          FState.VIC[$19] := FState.VIC[$19] or 2;
        FState.VIC[$1F] := FState.VIC[$1F] or Mask;
        if FState.VIC[$1B] and Mask <> 0 then
        begin
          FPixels[Offset + X] := BackgroundPixels[X];
          Continue;
        end;
      end;
      FPixels[Offset + X] := Palette[Ink];
    end;
  end;
end;

procedure TC64Machine.TransportPlay(Playing: Boolean);
begin
  if FMedia.Kind = TC64MediaKind.TapePulses then
    FState.TapePlaying := Playing;
end;

procedure TC64Machine.ClockTape;
begin
  if not FState.TapePlaying or (Port and $20 <> 0) then
    Exit;
  if FState.TapeCycles > 0 then
  begin
    Dec(FState.TapeCycles);
    if FState.TapeCycles = 0 then
      FState.CIA1.Flag;
  end;
  if (FState.TapeCycles = 0) and (FState.TapeOffset < Length(FMedia.TapeData)) then
    FState.TapeCycles := FMedia.NextTapePulse(FState.TapeOffset);
end;

procedure TC64Machine.SetInput(const Keys: THostKeyboardKeys; Joy1, Joy2: Byte);
begin
  for var Row := 0 to 7 do
  begin
    FKeys[Row] := 0;
    for var Column := 0 to 7 do
      if Keys[Matrix[Row, Column]] and ((Row <> 6) or (Column <> 4)) then
        FKeys[Row] := FKeys[Row] or (1 shl Column);
  end;
  if Keys[vkPause] then
    FKeys[7] := FKeys[7] or $80;
  if Keys[vkLeft] then
    FKeys[0] := FKeys[0] or 4;
  if Keys[vkUp] then
    FKeys[0] := FKeys[0] or $80;
  if Keys[vkF2] then
    FKeys[0] := FKeys[0] or $10;
  if Keys[vkF4] then
    FKeys[0] := FKeys[0] or $20;
  if Keys[vkF6] then
    FKeys[0] := FKeys[0] or $40;
  if Keys[vkF8] then
    FKeys[0] := FKeys[0] or 8;
  if Keys[vkLeft] or Keys[vkUp] or Keys[vkF2] or Keys[vkF4] or Keys[vkF6] or Keys[vkF8] or Keys[vkDelete] then
    FKeys[1] := FKeys[1] or $80;
  if Keys[vkDelete] then
    FKeys[0] := FKeys[0] or 1;
  FJoy1 := Joy1;
  FJoy2 := Joy2;
  FRestore := Keys[vkPrior];
  if Keys[vkScroll] and not FTapeButton then
    TransportPlay(not FState.TapePlaying);
  FTapeButton := Keys[vkScroll];
end;

procedure TC64Machine.UpdateInterrupts;
begin
  var NMI := FState.CIA2.IRQ or FRestore;
  if NMI and not FState.NMILine then
    FCPU.TriggerNmi;
  FState.NMILine := NMI;
  FCPU.SetIrqLine(FState.CIA1.IRQ or VideoIRQ);
end;

procedure TC64Machine.KernalLoad;
begin
  var Name: AnsiString;
  SetLength(Name, FState.RAM[$B7]);
  var NameAddress := FState.RAM[$BB] or (Word(FState.RAM[$BC]) shl 8);
  for var Index := 1 to Length(Name) do
    Name[Index] := AnsiChar(ReadMemory(Word(NameAddress + Index - 1)));
  var FileImage: TC64File;
  var Status := 4;
  var Requested := Word(FCPU.X) or (Word(FCPU.Y) shl 8);
  var Directory := (Length(Name) <> 0) and (Name[1] = '$');
  if (Directory and FMedia.DiskDirectory(Requested, FileImage)) or
    (not Directory and FMedia.FindFile(Name, FileImage)) then
  begin
    var Destination := FileImage.Address;
    if FState.RAM[$B9] = 0 then
      Destination := Requested;
    var EndAddress := Integer(Destination) + Length(FileImage.Data);
    if EndAddress <= $10000 then
    begin
      Status := 0;
      if FCPU.A = 0 then
        Move(FileImage.Data[0], FState.RAM[Destination], Length(FileImage.Data))
      else if not CompareMem(@FileImage.Data[0], @FState.RAM[Destination], Length(FileImage.Data)) then
        Status := 28;
      FCPU.X := Byte(EndAddress);
      FCPU.Y := Byte(EndAddress shr 8);
      FState.RAM[$AE] := FCPU.X;
      FState.RAM[$AF] := FCPU.Y;
    end;
  end;
  FState.RAM[$90] := 0;
  FCPU.A := Status;
  FCPU.P := (FCPU.P and not FLAG_CARRY) or Ord(Status <> 0);
  var ReturnLow := FState.RAM[$100 + Byte(FCPU.Sp + 1)];
  var ReturnHigh := FState.RAM[$100 + Byte(FCPU.Sp + 2)];
  FCPU.Sp := Byte(FCPU.Sp + 2);
  FCPU.Pc := Word((Word(ReturnHigh) shl 8) + ReturnLow + 1);
end;

procedure TC64Machine.AutoStart;
begin
  if not (FState.AutoStage in [1, 2]) or (FState.Frame < 100) or (FState.RAM[$C6] <> 0) then
    Exit;
  var Command := FMedia.InitialCommand;
  if (FState.AutoStage = 2) and (FMedia.Kind = TC64MediaKind.TapePulses) then
    Command := 'RUN';
  if (FState.AutoStage = 1) and (FMedia.Kind <> TC64MediaKind.TapePulses) then
  begin
    if (Command = 'RUN') and (FMedia.Kind <> TC64MediaKind.DiskGCR) then
      Command := 'LOAD"*",8'
    else
      Command := 'LOAD"*",8,1';
  end;
  Command := Command + #13;
  var Count := Min(10, Length(Command) - FState.AutoIndex);
  Move(Command[FState.AutoIndex + 1], FState.RAM[$277], Count);
  FState.RAM[$C6] := Count;
  Inc(FState.AutoIndex, Count);
  if FState.AutoIndex = Length(Command) then
  begin
    FState.AutoIndex := 0;
    if FState.AutoStage = 1 then
    begin
      if (FDrive <> nil) or (FMedia.Kind = TC64MediaKind.TapePulses) then
        FState.AutoStage := 3
      else
        FState.AutoStage := 2;
    end
    else
      FState.AutoStage := 0;
  end;
end;

procedure TC64Machine.RunFrame(out Samples: TArray<SmallInt>);
begin
  SetLength(Samples, (FCyclesPerLine * FLines * C64SampleRate) div FClock + 1);
  var Count := 0;
  var FastLoad := (FDrive = nil) and
    (FMedia.Kind in [TC64MediaKind.Disk, TC64MediaKind.Disk1581, TC64MediaKind.ProgramFile, TC64MediaKind.TapeFiles]);
  var AutoloadDevice := 1;
  if FDrive <> nil then
    AutoloadDevice := 8;
  repeat
    if FState.Cycle = 0 then
    begin
      RasterIRQ;
      if FState.Raster = $30 then
        FState.DEN := FState.VIC[$11] and $10 <> 0;
    end;
    var BadLine := FState.DEN and (FState.Raster >= $30) and (FState.Raster <= $F7) and
      ((FState.Raster xor FState.VIC[$11]) and 7 = 0) and
      (FState.Cycle >= 14) and (FState.Cycle <= 53);
    FState.CIA1.Clock;
    FState.CIA2.Clock;
    if FDrive <> nil then
      FDrive.ClockHost(FClock);
    ClockTape;
    UpdateInterrupts;
    if not BadLine or FCPU.NextCycleIsWrite then
    begin
      if (FCPU.CyclesRemaining = 0) and ((FCPU.Pc = $FFD5) or (FState.AutoStage = 4)) then
      begin
        if (FCPU.Pc = $FFD5) and KernalVisible then
        begin
          if FastLoad and (FState.RAM[$BA] = 8) then
            KernalLoad
          else if (FState.AutoStage = 3) and (FState.RAM[$BA] = AutoloadDevice) then
          begin
            var ReturnLow := FState.RAM[$100 + Byte(FCPU.Sp + 1)];
            var ReturnHigh := FState.RAM[$100 + Byte(FCPU.Sp + 2)];
            FState.LoadReturn := Word((Word(ReturnHigh) shl 8) + ReturnLow + 1);
            FState.LoadReturnSP := Byte(FCPU.Sp + 2);
            FState.AutoStage := 4;
          end;
        end
        else if (FState.AutoStage = 4) and (FCPU.Pc = FState.LoadReturn) and
          (FCPU.Sp = FState.LoadReturnSP) then
          FState.AutoStage := 2 * Ord(FCPU.P and FLAG_CARRY = 0);
      end;
      FCPU.Clock(True);
      UpdateInterrupts;
      FCPU.PollInterrupts;
    end;
    FSound.Clock;
    Inc(FState.AudioPhase, C64SampleRate);
    if FState.AudioPhase >= FClock then
    begin
      Dec(FState.AudioPhase, FClock);
      Samples[Count] := FSound.Sample;
      Inc(Count);
    end;
    Inc(FState.TODPhase, FTODFrequency);
    if FState.TODPhase >= FClock then
    begin
      Dec(FState.TODPhase, FClock);
      FState.CIA1.TODPulse;
      FState.CIA2.TODPulse;
    end;
    Inc(FState.Cycle);
    if FState.Cycle = FCyclesPerLine then
    begin
      RenderLine;
      FState.Cycle := 0;
      Inc(FState.Raster);
      if FState.Raster = FLines then
      begin
        FState.Raster := 0;
        Inc(FState.Frame);
        Break;
      end;
    end;
  until False;
  AutoStart;
  SetLength(Samples, Count);
end;

procedure TC64Machine.TransferState(State: TStateArchive);
begin
  State.Field(FState, SizeOf(FState));
  FCPU.SerializeStateFields(State.Field, State.Loading, 10);
  FSound.SerializeState(State.Field, State.Loading);
  State.Field(FPixels[0], Length(FPixels) * SizeOf(TAlphaColor));
  if State.Loading and ((FState.Raster < 0) or (FState.Raster >= FLines) or
    (FState.Cycle < 0) or (FState.Cycle >= FCyclesPerLine) or
    (FState.Bank < 0) or (FState.Bank > 63) or (FState.AutoStage < 0) or (FState.AutoStage > 4) or
    (FState.AutoIndex < 0) or (FState.AutoIndex >= 12) or
    (FState.AudioPhase < 0) or (FState.AudioPhase >= FClock) or
    (FState.TODPhase < 0) or (FState.TODPhase >= FClock) or (FState.TapeOffset < 0) or
    (FState.TapeOffset > Length(FMedia.TapeData)) or (FState.TapeCycles < 0)) then
    raise EReadError.Create('Invalid C64 snapshot.');
  if FDrive <> nil then
    FDrive.TransferState(State, FClock);
end;

function TC64Machine.ChangedDiskImage: TBytes;
begin
  Result := nil;
  if FDrive <> nil then
    Result := FDrive.ChangedImage;
end;

function TC64Machine.FrameRate: Double;
begin
  Result := FClock / (FCyclesPerLine * FLines);
end;

function TC64Machine.FrameNumber: UInt64;
begin
  Result := FState.Frame;
end;

function TC64Machine.Pixels: TArray<TAlphaColor>;
begin
  Result := Copy(FPixels);
end;

end.

