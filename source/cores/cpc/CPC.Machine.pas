unit CPC.Machine;

interface

uses
  System.SysUtils, System.Classes, System.UITypes, Core.Snapshots,
  Core.Input.Keyboard, HW.Z80, HW.Sound.YM2149, Media.Tape.TZX, CPC.Disk;

const
  CPCWidth = 768;
  CPCScanlines = 288;
  CPCHeight = CPCScanlines * 2;
  CPCCapsLock = $14;
  CPCSampleBufferFrames = 2048;
  CPCFrameRate = 4000000 / (64 * 312 * 4);
  CPCSampleRate = 44100;
  CPCMaxMediaSize = $800000;

type
  TCPCModel = (CPC464, CPC664, CPC6128);

  TCPCMediaKind = (Boot, Disk, Tape, Snapshot);

  TCPCMonitor = (Colour, Green, Grey);

  TCPCMedia = record
    Kind: TCPCMediaKind;
    Data: TBytes;
  end;

const
  CPCModelNames: array[TCPCModel] of string = ('CPC 464', 'CPC 664', 'CPC 6128');
  CPCFirmwareNames: array[TCPCModel] of string = ('cpc464.rom', 'cpc664.rom', 'cpc6128.rom');
  CPCDiskFirmware = 'amsdos.rom';
  CPCExtensions: array[0..3] of string = ('.cpc', '.dsk', '.cdt', '.sna');

type
  TCPCMachine = class
  private
    type
      TBoard = packed record
        RAM: array[0..$1FFFF] of Byte;
        CRTC: array[0..17] of Byte;
        Pens: array[0..16] of Byte;
        Horiz, Row, Raster, Scanline, Adjust, VSync, IRQCount, SyncIRQ: Integer;
        RowAddress: Word;
        CRTCIndex, SelectedPen, GateMode, Mode, RAMMap, UpperROM: Byte;
        PortA, PortC, PPIControl: Byte;
        FrameNumber: Int64;
        TapePhase, AudioPhase, BusPhase, AutoFrame: Integer;
        TapePlay: Boolean;
      end;
  private
    FBoard: TBoard;
    FCPU: TZ80State;
    FCallbacks: TZ80ReadAndWriteCallbacks;
    FPSG: TYM2149F;
    FDisk: TCPCDisk;
    FTape: TTZXTape;
    FModel: TCPCModel;
    FMedia: TCPCMedia;
    FSystemROM, FDiskROM: TBytes;
    FAutoRun: Boolean;
    FAutoCommand, FDiskTitle: string;
    FTapeKeyDown: Boolean;
    FMatrix, FHostMatrix: array[0..9] of Byte;
    FVideo, FCompleted: TArray<TAlphaColor>;
    FPalette: array[0..31] of Cardinal;
    FSamples: TArray<SmallInt>;
    FSampleCount: Integer;
    function RAMAddress(Address: Word): Integer;
    function ReadMemory(Address: Word): Byte;
    procedure WriteMemory(Address: Word; Value: Byte);
    function ReadPort(Address: Word): Byte;
    procedure WritePort(Address: Word; Value: Byte);
    procedure GateWrite(Value: Byte);
    procedure UpdatePSG;
    function ReadPSGPort(Port: Integer): Byte;
    procedure DrawCharacter;
    procedure ClockCharacter;
    procedure EndScanline;
    procedure NextFrame;
    procedure Tick(Kind: TZ80BusCycle; Count: Integer);
    procedure UpdateAutoKeys;
    procedure LoadSNA;
    procedure LoadSNARAM(const Data: TBytes);
    procedure BuildAutoCommand;
    class function MemoryRead(UserData: Pointer; Address: Cardinal): Cardinal; static;
    class procedure MemoryWrite(UserData: Pointer; Address, Value: Cardinal); static;
    class function PortRead(UserData: Pointer; Address: Cardinal): Cardinal; static;
    class procedure PortWrite(UserData: Pointer; Address, Value: Cardinal); static;
    class procedure BusCycle(UserData: Pointer; Kind: TZ80BusCycle; Address, Count: Cardinal); static;
    function GetFrameNumber: Int64;
  public
    constructor Create(Model: TCPCModel; const SystemROM, DiskROM: TBytes; const Media: TCPCMedia; AutoRun, WriteProtected: Boolean; const Overlay: TBytes = nil; const Title: string = '');
    destructor Destroy; override;
    procedure Reset;
    procedure SetInput(const Keys: THostKeyboardKeys; Joy1, Joy2: Byte);
    procedure ReplaceDisk(Disk: TCPCDisk; const Title: string);
    procedure SetMonitor(Monitor: TCPCMonitor);
    procedure RunFrame(out Samples: TArray<SmallInt>);
    function ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
    function Render: TArray<TAlphaColor>;
    function ChangedDiskImage: TBytes;
    procedure TransferState(State: TStateArchive);
    property FrameNumber: Int64 read GetFrameNumber;
  end;

function CPCMediaKind(const Extension: string; const Header: TBytes; out Kind: TCPCMediaKind): Boolean;

function CPCParseModel(const Text: string; DefaultModel: TCPCModel): TCPCModel;

implementation

uses
  System.Math;

const
  Keyboard: array[0..9, 0..7] of Word = (
    (vkUp, vkRight, vkDown, vkF9, vkF6, vkF3, vkF12, vkDecimal),
    (vkLeft, vkInsert, vkF7, vkF8, vkF5, vkF1, vkF2, vkF10),
    (vkDelete, vkRightBracket, vkReturn, vkF11, vkF4, vkShift, vkBackslash, vkControl),
    (vkEqual, vkMinus, vkLeftBracket, vkP, vkSemicolon, vkQuote, vkSlash, vkPeriod),
    (vk0, vk9, vkO, vkI, vkL, vkK, vkM, vkComma),
    (vk8, vk7, vkU, vkY, vkH, vkJ, vkN, vkSpace),
    (vk6, vk5, vkR, vkT, vkG, vkF, vkB, vkV),
    (vk4, vk3, vkE, vkW, vkS, vkD, vkC, vkX),
    (vk1, vk2, vkEscape, vkQ, vkTab, vkA, CPCCapsLock, vkZ),
    (0, 0, 0, 0, 0, 0, 0, vkBack));
  BankMap: array[0..7, 0..3] of Byte = (
    (0, 1, 2, 3), (0, 1, 2, 7), (4, 5, 6, 7), (0, 3, 2, 7),
    (0, 4, 2, 3), (0, 5, 2, 3), (0, 6, 2, 3), (0, 7, 2, 3));
  HardwareColours: array[0..31] of Cardinal = (
    $808080, $808080, $00FF80, $FFFF80, $000080, $FF0080, $008080, $FF8080,
    $FF0080, $FFFF80, $FFFF00, $FFFFFF, $FF0000, $FF00FF, $FF8000, $FF80FF,
    $000080, $00FF80, $00FF00, $00FFFF, $000000, $0000FF, $008000, $0080FF,
    $800080, $80FF80, $80FF00, $80FFFF, $800000, $8000FF, $808000, $8080FF);
  DefaultCRTC: array[0..17] of Byte = (63, 40, 46, $8E, 38, 0, 25, 30, 0, 7, 0, 0, $30, 0, 0, 0, 0, 0);
  CRTCMasks: array[0..15] of Byte = ($FF, $FF, $FF, $FF, $7F, $1F, $7F, $7F, $F3, $1F, $7F, $1F, $3F, $FF, $3F, $FF);

function CPCMediaKind(const Extension: string; const Header: TBytes; out Kind: TCPCMediaKind): Boolean;
begin
  if SameText(Extension, '.cpc') then
    Kind := TCPCMediaKind.Boot
  else if SameText(Extension, '.dsk') and CPCDiskHeader(Header) then
    Kind := TCPCMediaKind.Disk
  else if SameText(Extension, '.cdt') and (Length(Header) >= 10) and
    (TEncoding.ASCII.GetString(Header, 0, 8) = 'ZXTape!'#$1A) then
    Kind := TCPCMediaKind.Tape
  else if SameText(Extension, '.sna') and (Length(Header) >= 8) and
    (TEncoding.ASCII.GetString(Header, 0, 8) = 'MV - SNA') then
    Kind := TCPCMediaKind.Snapshot
  else
    Exit(False);
  Result := True;
end;

function CPCParseModel(const Text: string; DefaultModel: TCPCModel): TCPCModel;
begin
  var Normalized := Text.Trim.Replace(' ', '');
  for var Model := Low(TCPCModel) to High(TCPCModel) do
    if SameText(Normalized, CPCModelNames[Model].Replace(' ', '')) then
      Exit(Model);
  Result := DefaultModel;
end;

constructor TCPCMachine.Create(Model: TCPCModel; const SystemROM, DiskROM: TBytes; const Media: TCPCMedia; AutoRun, WriteProtected: Boolean; const Overlay: TBytes; const Title: string);
begin
  inherited Create;
  if (Length(SystemROM) <> $8000) or (Length(DiskROM) <> $4000) then
    raise EReadError.Create('Invalid Amstrad CPC firmware size.');
  FModel := Model;
  FAutoRun := AutoRun;
  FDiskTitle := Title;
  FMedia := Media;
  FSystemROM := SystemROM;
  FDiskROM := DiskROM;
  FPSG := TYM2149F.Create(1000000, CPCSampleRate);
  FPSG.AYModel := True;
  FPSG.OnPortRead := ReadPSGPort;
  FCallbacks.ReadCallback := MemoryRead;
  FCallbacks.WriteCallback := MemoryWrite;
  FCallbacks.PortReadCallback := PortRead;
  FCallbacks.PortWriteCallback := PortWrite;
  FCallbacks.CycleCallback := BusCycle;
  FCallbacks.InternalMachineCallback := BusCycle;
  FCallbacks.UserData := Self;
  if Media.Kind = TCPCMediaKind.Disk then
  begin
    if Overlay <> nil then
      FDisk := TCPCDisk.Create(Overlay, WriteProtected)
    else
      FDisk := TCPCDisk.Create(Media.Data, WriteProtected);
  end
  else
    FDisk := TCPCDisk.Create(nil, WriteProtected);
  if Media.Kind = TCPCMediaKind.Tape then
  begin
    FTape := TTZXTape.Create;
    FTape.Load(Media.Data, True, True);
  end;
  BuildAutoCommand;
  SetLength(FVideo, CPCWidth * CPCScanlines);
  SetLength(FCompleted, CPCWidth * CPCScanlines);
  SetMonitor(TCPCMonitor.Colour);
  Reset;
end;

destructor TCPCMachine.Destroy;
begin
  FTape.Free;
  FDisk.Free;
  FPSG.Free;
  inherited;
end;

procedure TCPCMachine.BuildAutoCommand;
begin
  FAutoCommand := '';
  if not FAutoRun then
    Exit;
  if FMedia.Kind = TCPCMediaKind.Tape then
  begin
    if FModel <> TCPCModel.CPC464 then
      FAutoCommand := '|TAPE'#13;
    FAutoCommand := FAutoCommand + 'RUN"'#13'    ';
  end
  else
  begin
    FAutoCommand := FDisk.AutoCommand(FDiskTitle);
    if FAutoCommand <> '' then
      FAutoCommand := FAutoCommand + #13;
  end;
end;

procedure TCPCMachine.ReplaceDisk(Disk: TCPCDisk; const Title: string);
begin
  Disk.ReplaceInDrive(FDisk);
  FDisk.Free;
  FDisk := Disk;
  FDiskTitle := Title;
  BuildAutoCommand;
  FBoard.AutoFrame := 120 + Length(FAutoCommand) * 8;
end;

procedure TCPCMachine.Reset;
begin
  FBoard := Default(TBoard);
  FBoard.PPIControl := $9B;
  FBoard.TapePlay := True;
  FBoard.Pens[16] := 20;
  Move(DefaultCRTC, FBoard.CRTC, SizeOf(DefaultCRTC));
  FBoard.RowAddress := $3000;
  Z80StateInitialise(FCPU);
  FPSG.Reset;
  FDisk.Reset;
  if FTape <> nil then
    FTape.Rewind;
  FillChar(FHostMatrix, SizeOf(FHostMatrix), $FF);
  FillChar(FMatrix, SizeOf(FMatrix), $FF);
  for var Index := 0 to High(FCompleted) do
  begin
    FCompleted[Index] := $FF000000;
    FVideo[Index] := $FF000000;
  end;
  if FMedia.Kind = TCPCMediaKind.Snapshot then
    LoadSNA;
end;

function TCPCMachine.RAMAddress(Address: Word): Integer;
begin
  Result := (Integer(BankMap[FBoard.RAMMap, Address shr 14]) shl 14) or (Address and $3FFF);
end;

function TCPCMachine.ReadMemory(Address: Word): Byte;
begin
  if (Address < $4000) and (FBoard.GateMode and 4 = 0) then
    Exit(FSystemROM[Address]);
  if (Address >= $C000) and (FBoard.GateMode and 8 = 0) then
  begin
    if (FBoard.UpperROM = 7) and ((FModel <> TCPCModel.CPC464) or
      (FMedia.Kind = TCPCMediaKind.Disk)) then
      Exit(FDiskROM[Address and $3FFF]);
    Exit(FSystemROM[$4000 or (Address and $3FFF)]);
  end;
  Result := FBoard.RAM[RAMAddress(Address)];
end;

procedure TCPCMachine.WriteMemory(Address: Word; Value: Byte);
begin
  FBoard.RAM[RAMAddress(Address)] := Value;
end;

function TCPCMachine.ReadPort(Address: Word): Byte;
begin
  Result := $FF;
  if (Address and $0480 = 0) and ((Address shr 8) and 7 = 3) then
  begin
    if Address and 1 = 0 then
      Exit(FDisk.Status);
    Exit(FDisk.ReadByte);
  end;
  if Address and $0800 = 0 then
    case (Address shr 8) and 3 of
      0:
        if FBoard.PPIControl and $10 = 0 then
          Result := FBoard.PortA
        else if FBoard.PortC shr 6 = 1 then
          Result := FPSG.ReadData;
      1:
        Result := $1E or Ord(FBoard.VSync > 0) or
          (Ord((FTape <> nil) and FTape.Level and (FBoard.PortC and $10 <> 0) and FBoard.TapePlay) shl 7);
      2:
        Result := (FBoard.PortC and $F0 * Ord(FBoard.PPIControl and 8 = 0)) or
          (FBoard.PortC and $0F * Ord(FBoard.PPIControl and 1 = 0));
    end;
  if (Address and $4000 = 0) and ((Address shr 8) and 3 = 3) then
  begin
    if FBoard.CRTCIndex in [12..17] then
      Result := FBoard.CRTC[FBoard.CRTCIndex]
    else
      Result := 0;
  end;
end;

procedure TCPCMachine.GateWrite(Value: Byte);
begin
  case Value shr 6 of
    0:
      if Value and $10 <> 0 then
        FBoard.SelectedPen := 16
      else
        FBoard.SelectedPen := Value and 15;
    1:
      FBoard.Pens[FBoard.SelectedPen] := Value and 31;
    2:
      begin
        FBoard.GateMode := Value and 15;
        if Value and $10 <> 0 then
        begin
          FBoard.IRQCount := 0;
          Z80Interrupt(FCPU, 0);
        end;
      end;
  end;
end;

procedure TCPCMachine.UpdatePSG;
begin
  if (FBoard.PPIControl and $18) <> 0 then
    Exit;
  case FBoard.PortC shr 6 of
    2:
      FPSG.WriteData(FBoard.PortA);
    3:
      FPSG.WriteAddress(FBoard.PortA);
  end;
end;

procedure TCPCMachine.WritePort(Address: Word; Value: Byte);
begin
  if Address and $C000 = $4000 then
    GateWrite(Value);
  if (Address and $8000 = 0) and (Value and $C0 = $C0) and (FModel = TCPCModel.CPC6128) then
    FBoard.RAMMap := Value and 7;
  if Address and $4000 = 0 then
    case (Address shr 8) and 3 of
      0:
        FBoard.CRTCIndex := Value and 31;
      1:
        if FBoard.CRTCIndex <= High(CRTCMasks) then
          FBoard.CRTC[FBoard.CRTCIndex] := Value and CRTCMasks[FBoard.CRTCIndex];
    end;
  if Address and $2000 = 0 then
    FBoard.UpperROM := Value;
  if Address and $0800 = 0 then
    case (Address shr 8) and 3 of
      0:
        begin
          FBoard.PortA := Value;
          UpdatePSG;
        end;
      2:
        begin
          FBoard.PortC := Value;
          UpdatePSG;
        end;
      3:
        if Value and $80 <> 0 then
        begin
          FBoard.PPIControl := Value;
          FBoard.PortA := 0;
          FBoard.PortC := 0;
        end
        else
        begin
          var Mask := 1 shl ((Value shr 1) and 7);
          FBoard.PortC := (FBoard.PortC and not Mask) or (Mask * (Value and 1));
          UpdatePSG;
        end;
    end;
  if (Address and $0480 = 0) and ((Address shr 8) and 7 in [2, 3]) then
    if (Address shr 8) and 7 = 2 then
      FDisk.SetMotor(Value and 1 <> 0)
    else if Address and 1 <> 0 then
      FDisk.WriteByte(Value);
end;

function TCPCMachine.ReadPSGPort(Port: Integer): Byte;
begin
  var Line := FBoard.PortC and 15;
  if (Port = 0) and (Line <= High(FMatrix)) then
    Result := FMatrix[Line]
  else
    Result := $FF;
end;

procedure TCPCMachine.SetMonitor(Monitor: TCPCMonitor);
begin
  for var Index := 0 to High(FPalette) do
  begin
    var RGB := HardwareColours[Index];
    var Luma := (((RGB shr 16) and $FF) * 30 + ((RGB shr 8) and $FF) * 59 + (RGB and $FF) * 11) div 100;
    case Monitor of
      TCPCMonitor.Green:
        RGB := (Luma div 7 shl 16) or (Luma shl 8) or (Luma div 5);
      TCPCMonitor.Grey:
        RGB := Cardinal(Luma) * $010101;
    end;
    FPalette[Index] := $FF000000 or RGB;
  end;
end;

procedure TCPCMachine.DrawCharacter;
begin
  var X := FBoard.Horiz + 4;
  if FBoard.Horiz > Integer(FBoard.CRTC[2]) + 6 then
    Dec(X, Integer(FBoard.CRTC[0]) + 1);
  var Y := FBoard.Scanline + 44;
  if (FBoard.Row > Integer(FBoard.CRTC[7])) and (FBoard.Scanline >= CPCScanlines - 44) then
    Dec(Y, (Integer(FBoard.CRTC[4]) + 1) * (Integer(FBoard.CRTC[9]) + 1) + FBoard.CRTC[5]);
  if (Cardinal(X) >= CPCWidth div 16) or (Cardinal(Y) >= CPCScanlines) then
    Exit;
  var Pixel: PAlphaColor := @FVideo[Y * CPCWidth + X * 16];
  if (FBoard.Horiz >= FBoard.CRTC[1]) or (FBoard.Row >= FBoard.CRTC[6]) or
    (FBoard.Adjust <> 0) or (FBoard.CRTC[8] and $30 = $30) then
  begin
    var Colour := FPalette[FBoard.Pens[16]];
    for var I := 0 to 15 do
    begin
      Pixel^ := Colour;
      Inc(Pixel);
    end;
    Exit;
  end;
  var MA := (Integer(FBoard.RowAddress) + FBoard.Horiz) and $3FFF;
  var Address := ((MA and $3000) shl 2) or ((FBoard.Raster and 7) shl 11) or ((MA and $3FF) shl 1);
  for var I := 0 to 1 do
  begin
    var Bits := Cardinal(FBoard.RAM[Address + I]);
    case FBoard.Mode of
      0, 3:
        for var P := 0 to 1 do
        begin
          var Pen := ((Bits shr 7) and 1) or ((Bits shr 2) and 2) or
            ((Bits shr 3) and 4) or ((Bits shl 2) and 8);
          if FBoard.Mode = 3 then
            Pen := Pen and 3;
          var Colour := FPalette[FBoard.Pens[Pen]];
          for var RepeatPixel := 0 to 3 do
          begin
            Pixel^ := Colour;
            Inc(Pixel);
          end;
          Bits := Bits shl 1;
        end;
      1:
        for var P := 0 to 3 do
        begin
          var Pen := ((Bits shr 7) and 1) or ((Bits shr 2) and 2);
          var Colour := FPalette[FBoard.Pens[Pen]];
          Pixel^ := Colour;
          Inc(Pixel);
          Pixel^ := Colour;
          Inc(Pixel);
          Bits := Bits shl 1;
        end;
      2:
        for var P := 0 to 7 do
        begin
          Pixel^ := FPalette[FBoard.Pens[(Bits shr 7) and 1]];
          Inc(Pixel);
          Bits := Bits shl 1;
        end;
    end;
  end;
end;

procedure TCPCMachine.NextFrame;
begin
  FBoard.Row := 0;
  FBoard.Raster := 0;
  FBoard.Scanline := 0;
  FBoard.Adjust := 0;
  FBoard.RowAddress := (Word(FBoard.CRTC[12]) shl 8) or FBoard.CRTC[13];
  var Buffer := FCompleted;
  FCompleted := FVideo;
  FVideo := Buffer;
  Inc(FBoard.FrameNumber);
end;

procedure TCPCMachine.EndScanline;
begin
  Inc(FBoard.IRQCount);
  if FBoard.IRQCount = 52 then
  begin
    FBoard.IRQCount := 0;
    Z80Interrupt(FCPU, 1);
  end;
  if FBoard.SyncIRQ > 0 then
  begin
    Dec(FBoard.SyncIRQ);
    if FBoard.SyncIRQ = 0 then
    begin
      if FBoard.IRQCount >= 32 then
        Z80Interrupt(FCPU, 1);
      FBoard.IRQCount := 0;
    end;
  end;
  if FBoard.VSync > 0 then
    Dec(FBoard.VSync);
  Inc(FBoard.Scanline);
  if FBoard.Adjust > 0 then
  begin
    Dec(FBoard.Adjust);
    if FBoard.Adjust = 0 then
      NextFrame;
    Exit;
  end;
  Inc(FBoard.Raster);
  if FBoard.Raster <= FBoard.CRTC[9] then
    Exit;
  FBoard.Raster := 0;
  Inc(FBoard.Row);
  FBoard.RowAddress := (FBoard.RowAddress + FBoard.CRTC[1]) and $3FFF;
  if FBoard.Row = FBoard.CRTC[7] then
  begin
    FBoard.VSync := FBoard.CRTC[3] shr 4;
    if FBoard.VSync = 0 then
      FBoard.VSync := 16;
    FBoard.SyncIRQ := 2;
  end;
  if FBoard.Row > FBoard.CRTC[4] then
  begin
    FBoard.Adjust := FBoard.CRTC[5];
    if FBoard.Adjust = 0 then
      NextFrame;
  end;
end;

procedure TCPCMachine.ClockCharacter;
begin
  if FBoard.Horiz = FBoard.CRTC[2] then
    FBoard.Mode := FBoard.GateMode and 3;
  DrawCharacter;
  Inc(FBoard.Horiz);
  if FBoard.Horiz > FBoard.CRTC[0] then
  begin
    FBoard.Horiz := 0;
    EndScanline;
  end;
  Inc(FBoard.AudioPhase, CPCSampleRate);
  if FBoard.AudioPhase >= 1000000 then
  begin
    Dec(FBoard.AudioPhase, 1000000);
    if FSampleCount + 2 > Length(FSamples) then
      SetLength(FSamples, Length(FSamples) + 2048);
    FPSG.Sample(FSamples[FSampleCount], FSamples[FSampleCount + 1]);
    Inc(FSampleCount, 2);
  end;
  if (FTape <> nil) and FBoard.TapePlay and (FBoard.PortC and $10 <> 0) then
  begin
    Inc(FBoard.TapePhase, 7);
    while FBoard.TapePhase >= 2 do
    begin
      Dec(FBoard.TapePhase, 2);
      FTape.Tick;
    end;
  end;
end;

procedure TCPCMachine.Tick(Kind: TZ80BusCycle; Count: Integer);
begin
  if Kind = zbcAcknowledge then
  begin
    FBoard.IRQCount := FBoard.IRQCount and 31;
    Z80Interrupt(FCPU, 0);
  end;
  if Kind in [zbcOpcode, zbcMemory, zbcIO, zbcInternalMachine, zbcAcknowledge] then
    Count := Count + ((4 - FBoard.BusPhase) and 3);
  Inc(FBoard.BusPhase, Count);
  while FBoard.BusPhase >= 4 do
  begin
    Dec(FBoard.BusPhase, 4);
    ClockCharacter;
  end;
end;

class function TCPCMachine.MemoryRead(UserData: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TCPCMachine(UserData).ReadMemory(Word(Address));
end;

class procedure TCPCMachine.MemoryWrite(UserData: Pointer; Address, Value: Cardinal);
begin
  TCPCMachine(UserData).WriteMemory(Word(Address), Byte(Value));
end;

class function TCPCMachine.PortRead(UserData: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TCPCMachine(UserData).ReadPort(Word(Address));
end;

class procedure TCPCMachine.PortWrite(UserData: Pointer; Address, Value: Cardinal);
begin
  TCPCMachine(UserData).WritePort(Word(Address), Byte(Value));
end;

class procedure TCPCMachine.BusCycle(UserData: Pointer; Kind: TZ80BusCycle; Address, Count: Cardinal);
begin
  TCPCMachine(UserData).Tick(Kind, Count);
end;

procedure TCPCMachine.SetInput(const Keys: THostKeyboardKeys; Joy1, Joy2: Byte);
begin
  if (FTape <> nil) and Keys[vkScroll] and not FTapeKeyDown then
  begin
    FBoard.TapePlay := not FBoard.TapePlay;
    if FBoard.TapePlay then
      FTape.Play;
  end;
  FTapeKeyDown := Keys[vkScroll];
  FillChar(FHostMatrix, SizeOf(FHostMatrix), $FF);
  for var Row := 0 to High(Keyboard) do
    for var Bit := 0 to 7 do
    begin
      var Key := Keyboard[Row, Bit];
      if (Key <> 0) and Keys[Key] then
        FHostMatrix[Row] := FHostMatrix[Row] and not (1 shl Bit);
    end;
  FHostMatrix[9] := FHostMatrix[9] and not (Joy1 and $3F);
  FHostMatrix[6] := FHostMatrix[6] and not (Joy2 and $3F);
end;

procedure TCPCMachine.UpdateAutoKeys;
begin
  FMatrix := FHostMatrix;
  if (FAutoCommand = '') or (FBoard.AutoFrame >= 120 + Length(FAutoCommand) * 8) then
    Exit;
  Inc(FBoard.AutoFrame);
  if FBoard.AutoFrame < 120 then
    Exit;
  var Position := FBoard.AutoFrame - 120;
  if Position mod 8 >= 4 then
    Exit;
  var Index := Position div 8 + 1;
  if Index > Length(FAutoCommand) then
    Exit;
  var Ch := FAutoCommand[Index];
  var Key := Ord(Ch);
  case Ch of
    '#':
      Key := vk3;
    '"':
      Key := vk2;
    '|':
      Key := vkLeftBracket;
    '.':
      Key := vkPeriod;
    '-':
      Key := vkMinus;
    '_':
      Key := vk0;
    '+':
      Key := vkSemicolon;
    '!':
      Key := vk1;
  end;
  for var Row := 0 to High(Keyboard) do
    for var Bit := 0 to 7 do
      if Keyboard[Row, Bit] = Key then
        FMatrix[Row] := FMatrix[Row] and not (1 shl Bit);
  if CharInSet(Ch, ['#', '"', '|', '_', '+', '!']) then
    FMatrix[2] := FMatrix[2] and not $20;
end;

procedure TCPCMachine.RunFrame(out Samples: TArray<SmallInt>);
begin
  UpdateAutoKeys;
  FSampleCount := 0;
  var Frame := FBoard.FrameNumber;
  var Instructions := 0;
  repeat
    Z80DoInstruction(FCPU, FCallbacks);
    Inc(Instructions);
  until (Frame <> FBoard.FrameNumber) or (Instructions >= 40000) or (FSampleCount >= (CPCSampleBufferFrames - 64) * 2);
  Samples := Copy(FSamples, 0, FSampleCount);
end;

function TCPCMachine.GetFrameNumber: Int64;
begin
  Result := FBoard.FrameNumber;
end;

function TCPCMachine.ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  var RAMSize: Cardinal := $10000;
  if FModel = TCPCModel.CPC6128 then
    RAMSize := SizeOf(FBoard.RAM);
  if (Buffer = nil) or (Address >= RAMSize) then
    Exit(0);
  Result := Min(Count, RAMSize - Address);
  if Result <> 0 then
    Move(FBoard.RAM[Address], Buffer^, Result);
end;

function TCPCMachine.Render: TArray<TAlphaColor>;
begin
  SetLength(Result, CPCWidth * CPCHeight);
  for var Line := 0 to CPCScanlines - 1 do
  begin
    Move(FCompleted[Line * CPCWidth], Result[Line * CPCWidth * 2], CPCWidth * SizeOf(TAlphaColor));
    Move(FCompleted[Line * CPCWidth], Result[(Line * 2 + 1) * CPCWidth], CPCWidth * SizeOf(TAlphaColor));
  end;
end;

function TCPCMachine.ChangedDiskImage: TBytes;
begin
  Result := FDisk.ChangedImage;
end;

procedure TCPCMachine.LoadSNARAM(const Data: TBytes);
begin
  var RAMSize := (Integer(Data[$6B]) or (Integer(Data[$6C]) shl 8)) * 1024;
  if not (Data[$10] in [1..3]) or (RAMSize > SizeOf(FBoard.RAM)) or
    ((RAMSize <> 0) and (RAMSize <> $10000) and (RAMSize <> $20000)) or
    ((RAMSize = 0) and (Data[$10] <> 3)) or (Length(Data) < RAMSize + $100) then
    raise EReadError.Create('Unsupported Amstrad CPC snapshot memory layout.');
  if RAMSize <> 0 then
    Move(Data[$100], FBoard.RAM, RAMSize);
  if Data[$10] <> 3 then
    Exit;
  var HaveMainRAM := RAMSize <> 0;
  var Offset := $100 + RAMSize;
  while Offset < Length(Data) do
  begin
    if Length(Data) - Offset < 8 then
      raise EReadError.Create('Invalid Amstrad CPC snapshot.');
    var ChunkSize := Cardinal(Data[Offset + 4]) or (Cardinal(Data[Offset + 5]) shl 8) or
      (Cardinal(Data[Offset + 6]) shl 16) or (Cardinal(Data[Offset + 7]) shl 24);
    if ChunkSize > Cardinal(Length(Data) - Offset - 8) then
      raise EReadError.Create('Invalid Amstrad CPC snapshot.');
    var Limit := Offset + 8 + Integer(ChunkSize);
    if (Data[Offset] = Ord('M')) and (Data[Offset + 1] = Ord('E')) and
      (Data[Offset + 2] = Ord('M')) and (Data[Offset + 3] in [Ord('0'), Ord('1')]) then
    begin
      var Bank := Data[Offset + 3] - Ord('0');
      var Dest := Bank * $10000;
      var EndDest := Dest + $10000;
      Inc(Offset, 8);
      if ChunkSize = $10000 then
        Move(Data[Offset], FBoard.RAM[Dest], $10000)
      else
        while Offset < Limit do
        begin
          var Value := Data[Offset];
          Inc(Offset);
          var Count := 1;
          if Value = $E5 then
          begin
            if Offset >= Limit then
              raise EReadError.Create('Invalid Amstrad CPC snapshot.');
            Count := Data[Offset];
            Inc(Offset);
            if Count = 0 then
              Count := 1
            else
            begin
              if Offset >= Limit then
                raise EReadError.Create('Invalid Amstrad CPC snapshot.');
              Value := Data[Offset];
              Inc(Offset);
            end;
          end;
          if Dest > EndDest - Count then
            raise EReadError.Create('Invalid Amstrad CPC snapshot.');
          FillChar(FBoard.RAM[Dest], Count, Value);
          Inc(Dest, Count);
        end;
      if Bank = 0 then
        HaveMainRAM := True;
    end;
    Offset := Limit;
  end;
  if not HaveMainRAM then
    raise EReadError.Create('Unsupported Amstrad CPC snapshot memory layout.');
end;

procedure TCPCMachine.LoadSNA;
begin
  var Data := FMedia.Data;
  if Length(Data) < $100 then
    raise EReadError.Create('Invalid Amstrad CPC snapshot.');
  LoadSNARAM(Data);
  FCPU.F := Data[$11];
  FCPU.A := Data[$12];
  FCPU.C := Data[$13];
  FCPU.B := Data[$14];
  FCPU.E := Data[$15];
  FCPU.D := Data[$16];
  FCPU.L := Data[$17];
  FCPU.H := Data[$18];
  FCPU.R := Data[$19];
  FCPU.I := Data[$1A];
  FCPU.InterruptsEnabled := Data[$1B] and 1;
  FCPU.IFF2 := Data[$1C] and 1;
  FCPU.IXL := Data[$1D];
  FCPU.IXH := Data[$1E];
  FCPU.IYL := Data[$1F];
  FCPU.IYH := Data[$20];
  FCPU.StackPointer := Word(Data[$21]) or (Word(Data[$22]) shl 8);
  FCPU.ProgramCounter := Word(Data[$23]) or (Word(Data[$24]) shl 8);
  FCPU.InterruptMode := Min(Data[$25], 2);
  FCPU.FAlt := Data[$26];
  FCPU.AAlt := Data[$27];
  FCPU.CAlt := Data[$28];
  FCPU.BAlt := Data[$29];
  FCPU.EAlt := Data[$2A];
  FCPU.DAlt := Data[$2B];
  FCPU.LAlt := Data[$2C];
  FCPU.HAlt := Data[$2D];
  FBoard.SelectedPen := Min(Data[$2E], 16);
  for var Index := 0 to 16 do
    FBoard.Pens[Index] := Data[$2F + Index] and 31;
  FBoard.GateMode := Data[$40] and 15;
  FBoard.Mode := FBoard.GateMode and 3;
  if FModel = TCPCModel.CPC6128 then
    FBoard.RAMMap := Data[$41] and 7;
  FBoard.CRTCIndex := Data[$42] and 31;
  for var Index := 0 to High(CRTCMasks) do
    FBoard.CRTC[Index] := Data[$43 + Index] and CRTCMasks[Index];
  FBoard.RowAddress := (Word(FBoard.CRTC[12]) shl 8) or FBoard.CRTC[13];
  FBoard.UpperROM := Data[$55];
  FBoard.PortA := Data[$56];
  FBoard.PortC := Data[$58];
  FBoard.PPIControl := Data[$59];
  for var Index := 0 to 15 do
    FPSG.WriteRegister(Index, Data[$5B + Index]);
  FPSG.WriteAddress(Data[$5A] and 15);
end;

procedure TCPCMachine.TransferState(State: TStateArchive);
begin
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FBoard, SizeOf(FBoard));
  if (FBoard.TapePhase < 0) or (FBoard.TapePhase > 1) or
    (FBoard.SyncIRQ < 0) or (FBoard.SyncIRQ > 2) or (FBoard.IRQCount < 0) or
    (FBoard.IRQCount > 51) or (FBoard.VSync < 0) or (FBoard.VSync > 16) or
    (FBoard.Adjust < 0) or (FBoard.Adjust > 31) or (FBoard.AutoFrame < 0) or
    (FBoard.SelectedPen > 16) or (FBoard.Mode > 3) or (FBoard.RAMMap > 7) or
    (FBoard.BusPhase < 0) or (FBoard.BusPhase > 3) or
    (FBoard.AudioPhase < 0) or (FBoard.AudioPhase >= 1000000) or
    (FBoard.Horiz < 0) or (FBoard.Horiz > 255) or
    (FBoard.Raster < 0) or (FBoard.Raster > 31) or
    (FBoard.Row < 0) or (FBoard.Row > 128) or
    (FBoard.Scanline < 0) or (FBoard.Scanline > 4128) then
    raise EReadError.Create('Invalid Amstrad CPC machine state.');
  for var Pen in FBoard.Pens do
    if Pen > 31 then
      raise EReadError.Create('Invalid Amstrad CPC machine state.');
  State.Field(FVideo[0], Length(FVideo) * SizeOf(Cardinal));
  State.Field(FCompleted[0], Length(FCompleted) * SizeOf(Cardinal));
  FPSG.SerializeState(State.Field);
  FDisk.TransferState(State);
  if FTape <> nil then
    FTape.SerializeState(State);
end;

end.

