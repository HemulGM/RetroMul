unit BK.Machine;

interface

uses
  System.SysUtils, System.Classes, System.UITypes, Core.Snapshots, BK.CPU,
  BK.Media, BK.Floppy;

const
  BKWidth = 512;
  BKHeight = 256;
  BKFrameMicroseconds = 20480;
  BKFrameRate = 1000000.0 / BKFrameMicroseconds;
  BKSampleRate = 44100;

type
  TBKKey = record
    Code: Byte;
    Pressed, AR2, Translate, OtherKeyHeld: Boolean;
  end;

  TBKMachine = class(TBKBus)
  private
    type
      TDeviceState = packed record
        KeyboardStatus, KeyboardData, KeyVector: Word;
        Scroll, Palette, SystemInput, TapeOutput, MemoryPages, Joystick: Word;
        TimerReload, TimerCounter, TimerControl, TimerPrescaler: Word;
        TimerPhase, CyclesRemaining, SampleArea, SampleRemainder: Integer;
        KeyboardReadyDelay: Integer;
        StopPending, FramePending, Russian: Boolean;
        FrameNumber: UInt64;
      end;
  private
    FCPU: TBKCPU;
    FFloppy: TBKFloppy;
    FDiskROM: TBytes;
    FIOBase: Word;
    FModel: TBKModel;
    FRAM: array[0..$1FFFF] of Byte;
    FROM: TBKFirmware;
    FDevice: TDeviceState;
    FProgram: TBKProgram;
    function MemoryIndex(Address: Word; out ROMBank: Integer): Integer;
    function ReadPort(Address: Word): Word;
    procedure WritePort(Address, Value, Mask: Word);
    procedure TickTimer;
    function Speaker: Integer;
  public
    constructor Create(Model: TBKModel; const Firmware: TBKFirmware; const AProgram: TBKProgram; const DiskImage: TBytes = nil; const DiskROM: TBytes = nil; const DiskOverlay: TBytes = nil; DiskWriteProtected: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure ResetDevices; override;
    function TapeRequest(Address: Word): Boolean; override;
    function TakeInterrupt(Maskable: Boolean): Word; override;
    function Read(Address: Word; ByteAccess: Boolean): Word; override;
    procedure Write(Address, Value: Word; ByteAccess: Boolean); override;
    procedure BootProgram;
    procedure KeyEvent(const Key: TBKKey);
    procedure SetJoystick(Value: Byte);
    procedure RunFrame(out Samples: TArray<SmallInt>);
    function Render(Color: Boolean): TArray<TAlphaColor>;
    procedure TransferState(State: TStateArchive);
    function ChangedDiskImage: TBytes;
    property CPU: TBKCPU read FCPU;
    property FrameNumber: UInt64 read FDevice.FrameNumber;
  end;

implementation

const
  TapeBootName = 'SOURCE'; // BASIC's CLOAD uses a six-character filename.
  PortKeyboardStatus = $FFB0; // 177660
  PortKeyboardData = $FFB2;
  PortScroll = $FFB4;
  PortTimerReload = $FFC6; // 177706
  PortTimerCounter = $FFC8;
  PortTimerControl = $FFCA;
  PortParallel = $FFCC;
  PortSystem = $FFCE;
  PageOrder: array[0..7] of Integer = (1, 5, 2, 3, 4, 7, 0, 6);
  Prescale: array[0..3] of Word = (1, 16, 4, 64);
  Palettes: array[0..15, 0..3] of TAlphaColor = (
    ($FF000000, $FF0000FF, $FF00FF00, $FFFF0000),
    ($FF000000, $FFFFFF00, $FFFF00FF, $FFFF0000),
    ($FF000000, $FF00FFFF, $FF0000FF, $FFFF00FF),
    ($FF000000, $FF00FF00, $FF00FFFF, $FFFFFF00),
    ($FF000000, $FFFF00FF, $FF00FFFF, $FFFFFFFF),
    ($FF000000, $FFFFFFFF, $FFFFFFFF, $FFFFFFFF),
    ($FF000000, $FFC00000, $FF8E0000, $FFFF0000),
    ($FF000000, $FFC0FF00, $FF8EFF00, $FFFFFF00),
    ($FF000000, $FFC000FF, $FF8E00FF, $FFFF00FF),
    ($FF000000, $FF8EFF00, $FF8E00FF, $FF8E0000),
    ($FF000000, $FFC0FF00, $FFC000FF, $FFC00000),
    ($FF000000, $FF00FFFF, $FFFFFF00, $FFFF0000),
    ($FF000000, $FFFF0000, $FF00FF00, $FF00FFFF),
    ($FF000000, $FF00FFFF, $FFFFFF00, $FFFFFFFF),
    ($FF000000, $FFFFFF00, $FF00FF00, $FFFFFFFF),
    ($FF000000, $FF00FFFF, $FF00FF00, $FFFFFFFF));

constructor TBKMachine.Create(Model: TBKModel; const Firmware: TBKFirmware; const AProgram: TBKProgram; const DiskImage, DiskROM, DiskOverlay: TBytes; DiskWriteProtected: Boolean);
begin
  inherited Create;
  FModel := Model;
  FROM := Firmware;
  FProgram := AProgram;
  FCPU := TBKCPU.Create(Self);
  FIOBase := $FF80;
  if Length(DiskImage) > 0 then
  begin
    FIOBase := $F000;
    FDiskROM := DiskROM;
    if Model = TBKModel.BK0011M then
      FFloppy := TBKFloppy.Create(DiskImage, 4000000, DiskOverlay, DiskWriteProtected)
    else
      FFloppy := TBKFloppy.Create(DiskImage, 3000000, DiskOverlay, DiskWriteProtected);
  end;
  Reset;
end;

destructor TBKMachine.Destroy;
begin
  FFloppy.Free;
  FCPU.Free;
  inherited;
end;

procedure TBKMachine.Reset;
begin
  FillChar(FRAM, SizeOf(FRAM), 0);
  FDevice := Default(TDeviceState);
  FDevice.KeyboardStatus := $40;
  FDevice.Scroll := $2D8;
  FDevice.Palette := $4F00;
  FDevice.MemoryPages := 2;
  FDevice.TapeOutput := $80;
  FDevice.SystemInput := $80C0;
  if FModel = TBKModel.BK0011M then
    FDevice.SystemInput := $C0C0;
  FDevice.TimerReload := $1200;
  FDevice.TimerCounter := $FFFF;
  if FFloppy <> nil then
    FFloppy.Reset(True);
  ResetDevices;
  FCPU.Reset(FDevice.SystemInput and $FF00);
end;

procedure TBKMachine.ResetDevices;
begin
  if FFloppy <> nil then
    FFloppy.Reset;
  // INIT stops the timer and preserves the counter and reload registers.
  FDevice.TimerControl := $FF00;
  FDevice.TimerPrescaler := 0;
  FDevice.TimerPhase := 0;
  FDevice.KeyboardStatus := $40;
  FDevice.KeyVector := 0;
  FDevice.KeyboardReadyDelay := 0;
  FDevice.TapeOutput := FDevice.TapeOutput and not $64;
  FDevice.SystemInput := FDevice.SystemInput and not 4;
  FDevice.FramePending := False;
  FDevice.StopPending := False;
end;

function TBKMachine.MemoryIndex(Address: Word; out ROMBank: Integer): Integer;
begin
  ROMBank := -1;
  if FFloppy <> nil then
  begin
    if Address >= $E000 then
    begin
      ROMBank := Length(FROM);
      Exit(Address - $E000);
    end;
    if (FModel <> TBKModel.BK0011M) and (Address >= $A000) and (Address < $E000) then
      case FFloppy.Command and $C of
        $8:
          raise EBKBusTimeout.Create('Disabled BK floppy expansion window');
        $C:
          ;
      else
        Exit(Address - $2000);
      end;
  end;
  if FModel <> TBKModel.BK0011M then
  begin
    if Address < $8000 then
      Exit(Address);
    ROMBank := (Address shr 13) - 4;
    Exit(Address and $1FFF);
  end;

  case Address shr 14 of
    0:
      Result := Address;
    1:
      Result := (Address and $3FFF) + PageOrder[(FDevice.MemoryPages shr 12) and 7] * $4000;
    2:
      begin
        var Pages := FDevice.MemoryPages;
        if (Pages and $1B) = 0 then
          Exit((Address and $3FFF) + PageOrder[(Pages shr 8) and 7] * $4000);
        if (Pages and 1) <> 0 then
          ROMBank := (Address and $3FFF) shr 13
        else if (Pages and 2) <> 0 then
          ROMBank := 2 + ((Address and $3FFF) shr 13)
        else
          raise EBKBusTimeout.Create('Unmapped BK expansion ROM');
        Result := Address and $1FFF;
      end;
  else
    ROMBank := 4 + ((Address shr 13) and 1);
    Result := Address and $1FFF;
  end;
end;

function TBKMachine.ReadPort(Address: Word): Word;
begin
  if FFloppy <> nil then
    case Address of
      $FE58:
        Exit(FFloppy.ReadStatus); // 177130
        $FE5A:
        Exit(FFloppy.ReadData);   // 177132
    end;
  case Address of
    PortKeyboardStatus:
      Result := FDevice.KeyboardStatus;
    PortKeyboardData:
      begin
        Result := FDevice.KeyboardData;
        FDevice.KeyVector := 0;
        if ((FDevice.KeyboardStatus and $80) <> 0) and (FDevice.KeyboardReadyDelay = 0) then
          FDevice.KeyboardReadyDelay := 900;
      end;
    PortScroll:
      Result := FDevice.Scroll;
    $FFC0:
      Result := $FFE0; // CPU mode register
      $FFC2:
      Result := $FFFF; // CPU interrupt address register
      $FFC4:
      Result := $FF20; // CPU error register
      PortTimerReload:
      Result := FDevice.TimerReload;
    PortTimerCounter:
      Result := FDevice.TimerCounter;
    PortTimerControl:
      Result := FDevice.TimerControl;
    PortParallel:
      Result := FDevice.Joystick;
    PortSystem:
      begin
        Result := FDevice.SystemInput;
        FDevice.SystemInput := FDevice.SystemInput and not 4;
      end;
  else
    raise EBKBusTimeout.Create('Unmapped BK I/O register');
  end;
end;

procedure TBKMachine.WritePort(Address, Value, Mask: Word);
begin
  if FFloppy <> nil then
    case Address of
      $FE58:
        begin
          FFloppy.WriteCommand(Value, Mask);
          Exit;
        end;
      $FE5A:
        begin
          FFloppy.WriteData(Value, Mask);
          Exit;
        end;
    end;
  case Address of
    PortKeyboardStatus:
      FDevice.KeyboardStatus := (FDevice.KeyboardStatus and not (Mask and $40)) or (Value and $40);
    PortKeyboardData:
      begin
        if FModel <> TBKModel.BK0011M then
          raise EBKBusTimeout.Create('Read-only BK keyboard register');
        FDevice.Palette := (FDevice.Palette and not Mask) or Value;
        if (FDevice.Palette and $4000) <> 0 then
          FDevice.FramePending := False;
      end;
    PortScroll:
      FDevice.Scroll := ((FDevice.Scroll and not Mask) or Value) and $2FF;
    PortTimerReload:
      FDevice.TimerReload := (FDevice.TimerReload and not Mask) or Value;
    PortTimerControl:
      if (Mask and $FF) <> 0 then
      begin
        FDevice.TimerCounter := FDevice.TimerReload;
        FDevice.TimerPrescaler := 0;
        FDevice.TimerControl := $FF00 or (Value and $FF);
      end;
    PortSystem:
      begin
        FDevice.SystemInput := FDevice.SystemInput or 4;
        if (FModel = TBKModel.BK0011M) and ((Value and $0800) <> 0) then
          FDevice.MemoryPages := (FDevice.MemoryPages and not Mask) or Value
        else
          FDevice.TapeOutput := (FDevice.TapeOutput and not Mask) or Value;
      end;
    $FFC0, $FFC2, $FFC4, PortParallel, PortTimerCounter:
      ;
  else
    raise EBKBusTimeout.Create('Unmapped BK I/O register');
  end;
end;

function TBKMachine.Read(Address: Word; ByteAccess: Boolean): Word;
begin
  if Address >= FIOBase then
  begin
    var HighByte := ByteAccess and Odd(Address);
    Result := ReadPort(Address and $FFFE);
    if HighByte then
      Result := Result shr 8
    else if ByteAccess then
      Result := Result and $FF;
    Exit;
  end;

  if not ByteAccess then
    Address := Address and $FFFE;
  var ROMBank: Integer;
  var Index := MemoryIndex(Address, ROMBank);
  if ROMBank < 0 then
  begin
    Result := FRAM[Index];
    if not ByteAccess then
      Result := Result or (Word(FRAM[Index + 1]) shl 8);
  end
  else
  begin
    var Bank: TBytes;
    if ROMBank = Length(FROM) then
      Bank := FDiskROM
    else
      Bank := FROM[ROMBank];
    if Index + Ord(not ByteAccess) >= Length(Bank) then
      raise EBKBusTimeout.Create('Unmapped BK ROM');
    Result := Bank[Index];
    if not ByteAccess then
      Result := Result or (Word(Bank[Index + 1]) shl 8);
  end;
end;

procedure TBKMachine.Write(Address, Value: Word; ByteAccess: Boolean);
begin
  if Address >= FIOBase then
  begin
    if not ByteAccess then
      WritePort(Address and $FFFE, Value, $FFFF)
    else if Odd(Address) then
      WritePort(Address and $FFFE, (Value and $FF) shl 8, $FF00)
    else
      WritePort(Address, Value and $FF, $FF);
    Exit;
  end;

  if not ByteAccess then
    Address := Address and $FFFE;
  var ROMBank: Integer;
  var Index := MemoryIndex(Address, ROMBank);
  if ROMBank >= 0 then
    raise EBKBusTimeout.Create('Read-only BK memory');
  FRAM[Index] := Value and $FF;
  if not ByteAccess then
    FRAM[Index + 1] := Value shr 8;
end;

function TBKMachine.TapeRequest(Address: Word): Boolean;
begin
  Result := False;
  if (FFloppy <> nil) or (FModel = TBKModel.BK0011M) or (Address > $7FD6) or
    ((FProgram.TapeProgram = TBKTapeProgram.None) and (FProgram.Companions = nil)) then
    Exit;
  var Handler := Read($18, False);
  if (Handler < $8000) or (Handler >= $A000) then
    Exit;

  var Command := Read(Address, True);
  if Command > 4 then
    Exit;
  Result := True;
  if Command in [0, 1] then
  begin
    Write(Address + 1, 0, True);
    Exit;
  end;
  if Command = 2 then
  begin
    Write(Address + 1, 3, True); // The attached program is read-only.
    Exit;
  end;

  var TapeName: string;
  SetLength(TapeName, 16);
  for var Index := 1 to 16 do
    TapeName[Index] := Char(Read(Address + 5 + Index, True));
  TapeName := TapeName.Trim;
  var FileData: TBytes := nil;
  var FileAddress: Word := 0;
  if (FProgram.TapeProgram <> TBKTapeProgram.None) and
    ((TapeName = '') or SameText(ChangeFileExt(TapeName, ''), TapeBootName)) then
  begin
    FileData := FProgram.Data;
    FileAddress := FProgram.LoadAddress;
  end;
  if TapeName <> '' then
    for var FileImage in FProgram.Companions do
      if SameText(TapeName, FileImage.Name) or
        SameText(TapeName, ChangeFileExt(FileImage.Name, '')) then
      begin
        FileData := FileImage.Data;
        FileAddress := FileImage.LoadAddress;
        Break;
      end;
  if FileData = nil then
  begin
    Write(Address + 1, 1, True);
    Exit;
  end;
  var LoadAddress := Read(Address + 2, False);
  if LoadAddress = 0 then
    LoadAddress := FileAddress;
  if LoadAddress + Length(FileData) > $8000 then
  begin
    Write(Address + 1, 2, True);
    Exit;
  end;

  Write(Address + $16, FileAddress, False);
  Write(Address + $18, Length(FileData), False);
  for var Index := 0 to 15 do
    Write(Address + $1A + Index, Read(Address + 6 + Index, True), True);
  if Command = 3 then
    for var Index := 0 to High(FileData) do
      Write(Integer(LoadAddress) + Index, FileData[Index], True);
  Write(Address + 1, 0, True);
end;

procedure TBKMachine.BootProgram;
const
  StackBase = $0200;   // 01000 on the BK-0010 monitor
  UserMap = $4102;    // 040402 in the BK-0011M BOS workspace
  UserSP = $4110;     // 040420
  BOSGo = $C230;      // 141060
var
  Samples: TArray<SmallInt>;

  procedure EnterCommand(const Command: AnsiString);
  begin
    var Key := Default(TBKKey);
    for var Ch in Command do
    begin
      Key.Code := Ord(Ch);
      Key.Pressed := True;
      KeyEvent(Key);
      for var Tick := 1 to 5 do
        RunFrame(Samples);
      Key.Pressed := False;
      KeyEvent(Key);
      RunFrame(Samples);
    end;
  end;

begin
  if FFloppy <> nil then
  begin
    if FModel <> TBKModel.BK0011M then
    begin
      var BootState := FCPU.State;
      BootState.Registers[6] := StackBase;
      FCPU.State := BootState;
      FCPU.StartProgram($E000);
    end;
    Exit;
  end;
  if Length(FProgram.Data) = 0 then
    Exit;

  if FModel = TBKModel.BK0011M then
    FDevice.SystemInput := FDevice.SystemInput and not $40;
  for var Frame := 1 to 100 do
    RunFrame(Samples);
  FDevice.SystemInput := FDevice.SystemInput or $40;

  if FProgram.TapeProgram <> TBKTapeProgram.None then
  begin
    if FProgram.TapeProgram = TBKTapeProgram.Basic then
      EnterCommand('CLOAD"' + TapeBootName + '"' + #10)
    else
      EnterCommand('L G ' + TapeBootName + #10);
    for var Frame := 1 to 50 do
      RunFrame(Samples);
    if FProgram.TapeProgram = TBKTapeProgram.Basic then
      EnterCommand('RUN' + #10)
    else
      EnterCommand('G' + #10);
    Exit;
  end;

  var SystemMap := FDevice.MemoryPages;
  if FModel = TBKModel.BK0011M then
  begin
    var ProgramMap := Read(UserMap, False);
    if (ProgramMap and $0800) = 0 then
      raise EReadError.Create('BK-0011M did not initialize the BOS monitor.');
    FDevice.MemoryPages := ProgramMap;
  end;
  for var Index := 0 to High(FProgram.Data) do
    Write(Integer(FProgram.LoadAddress) + Index, FProgram.Data[Index], True);

  var State := FCPU.State;
  if FModel = TBKModel.BK0011M then
  begin
    // Enter the BOS G command with the address in R3, as its keyboard parser does.
    FDevice.MemoryPages := SystemMap;
    Write(UserSP, StackBase, False);
    State.Registers[3] := FProgram.Entry;
    State.Registers[7] := BOSGo;
    FCPU.State := State;
  end
  else
  begin
    State.Registers[6] := StackBase;
    FCPU.State := State;
    FCPU.StartProgram(FProgram.Entry);
  end;
  FDevice.KeyVector := 0;
  FDevice.KeyboardStatus := FDevice.KeyboardStatus and not $80;
  FDevice.KeyboardReadyDelay := 0;
  FDevice.CyclesRemaining := 0;
end;

procedure TBKMachine.KeyEvent(const Key: TBKKey);
const
  RussianKeys: array[0..25] of Byte = (
    $46, $49, $53, $57, $55, $41, $50, $52, $5B, $4F, $4C, $44, $58,
    $54, $5D, $5A, $4A, $4B, $59, $45, $47, $4D, $43, $5E, $4E, $51);
begin
  if Key.Code = $FF then
  begin
    if Key.Pressed then
      FDevice.StopPending := True;
    Exit;
  end;
  if not Key.Pressed then
  begin
    if not Key.OtherKeyHeld then
      FDevice.SystemInput := FDevice.SystemInput or $40;
    Exit;
  end;
  FDevice.SystemInput := FDevice.SystemInput and not $40;
  if Key.OtherKeyHeld then
    Exit;
  FDevice.KeyboardStatus := FDevice.KeyboardStatus or $80;
  FDevice.KeyboardReadyDelay := 0;
  var Code := Key.Code and $7F;
  case Code of
    $0E:
      FDevice.Russian := True;
    $0F:
      FDevice.Russian := False;
  end;
  if Key.Translate and FDevice.Russian then
    Code := RussianKeys[(Code and $DF) - Ord('A')] or (Code and $20);
  FDevice.KeyboardData := Code;
  if Key.AR2 then
    FDevice.KeyVector := $BC
  else
    FDevice.KeyVector := $30;
end;

procedure TBKMachine.SetJoystick(Value: Byte);
begin
  FDevice.Joystick := Value;
end;

function TBKMachine.TakeInterrupt(Maskable: Boolean): Word;
begin
  Result := 0;
  if FDevice.StopPending then
  begin
    FDevice.StopPending := False;
    if (FModel <> TBKModel.BK0011M) or ((FDevice.TapeOutput and $1000) = 0) then
    begin
      FDevice.SystemInput := FDevice.SystemInput or 4;
      Exit(4);
    end;
  end;
  if not Maskable then
    Exit;
  if FDevice.FramePending then
  begin
    FDevice.FramePending := False;
    Exit($40);
  end;
  if (FDevice.KeyboardStatus and $40) = 0 then
  begin
    Result := FDevice.KeyVector;
    FDevice.KeyVector := 0;
  end;
end;

procedure TBKMachine.TickTimer;
begin
  var Control := FDevice.TimerControl;
  if (Control and $11) <> $10 then
    Exit;
  Inc(FDevice.TimerPrescaler);
  if FDevice.TimerPrescaler < Prescale[(Control shr 5) and 3] then
    Exit;
  FDevice.TimerPrescaler := 0;
  FDevice.TimerCounter := (Integer(FDevice.TimerCounter) - 1) and $FFFF;
  if (FDevice.TimerCounter = 0) and ((Control and 2) = 0) then
  begin
    FDevice.TimerCounter := FDevice.TimerReload;
    if (Control and 8) <> 0 then
      FDevice.TimerControl := FDevice.TimerControl and not $10;
    if (Control and 4) <> 0 then
      FDevice.TimerControl := FDevice.TimerControl or $80;
  end;
end;

function TBKMachine.Speaker: Integer;
begin
  var Output := FDevice.TapeOutput;
  Result := 1000 * Ord((Output and 4) <> 0) + 2000 * Ord((Output and $20) <> 0) +
    4000 * Ord((Output and $40) <> 0);
end;

procedure TBKMachine.RunFrame(out Samples: TArray<SmallInt>);
begin
  var FrameCycles := 61440;
  if FModel = TBKModel.BK0011M then
  begin
    FrameCycles := 81920;
    if (FDevice.Palette and $4000) = 0 then
      FDevice.FramePending := True;
  end;
  Inc(FDevice.SampleRemainder, BKSampleRate * BKFrameMicroseconds);
  var SampleCount := FDevice.SampleRemainder div 1000000;
  FDevice.SampleRemainder := FDevice.SampleRemainder mod 1000000;
  SetLength(Samples, SampleCount);
  var Cycle := 0;
  for var Index := 0 to SampleCount - 1 do
  begin
    var Target := (Index + 1) * FrameCycles div SampleCount;
    var Area := 0;
    var Start := Cycle;
    while Cycle < Target do
    begin
      if FDevice.CyclesRemaining = 0 then
        FDevice.CyclesRemaining := FCPU.Step;
      var Elapsed := FDevice.CyclesRemaining;
      if Elapsed > Target - Cycle then
        Elapsed := Target - Cycle;
      if Elapsed > 128 - FDevice.TimerPhase then
        Elapsed := 128 - FDevice.TimerPhase;
      if FFloppy <> nil then
        FFloppy.Advance(Elapsed);
      Inc(Area, Speaker * Elapsed);
      Inc(Cycle, Elapsed);
      Dec(FDevice.CyclesRemaining, Elapsed);
      if FDevice.KeyboardReadyDelay > 0 then
      begin
        Dec(FDevice.KeyboardReadyDelay, Elapsed);
        if FDevice.KeyboardReadyDelay <= 0 then
        begin
          FDevice.KeyboardReadyDelay := 0;
          FDevice.KeyboardStatus := FDevice.KeyboardStatus and not $80;
        end;
      end;
      Inc(FDevice.TimerPhase, Elapsed);
      if FDevice.TimerPhase = 128 then
      begin
        FDevice.TimerPhase := 0;
        TickTimer;
      end;
    end;
    var Level := Area div (Target - Start);
    // Remove DC from the speaker's unipolar output.
    var Delta := Level - (FDevice.SampleArea div 256);
    Inc(FDevice.SampleArea, Delta);
    Samples[Index] := Delta;
  end;
  Inc(FDevice.FrameNumber);
end;

function TBKMachine.Render(Color: Boolean): TArray<TAlphaColor>;
begin
  SetLength(Result, BKWidth * BKHeight);
  var Base := $4000;
  var Palette := 0;
  if FModel = TBKModel.BK0011M then
  begin
    Base := (5 + Ord((FDevice.Palette and $8000) <> 0)) * $4000;
    Palette := (FDevice.Palette shr 8) and $F;
  end;
  var Lines := 64;
  if (FDevice.Scroll and $200) <> 0 then
    Lines := BKHeight;
  var Scroll := (Integer(FDevice.Scroll and $FF) - $D8) and $FF;
  var Pixel := 0;
  for var Y := 0 to Lines - 1 do
  begin
    var Row := Base + ((Y + Scroll) and $FF) * 64;
    for var X := 0 to 63 do
    begin
      var Bits := FRAM[Row + X];
      if Color then
      begin
        for var Pair := 0 to 3 do
        begin
          var Value := Palettes[Palette, Bits and 3];
          Result[Pixel] := Value;
          Result[Pixel + 1] := Value;
          Inc(Pixel, 2);
          Bits := Bits shr 2;
        end;
      end
      else
        for var Bit := 0 to 7 do
        begin
          Result[Pixel] := $FF000000 or ($FFFFFF * (Bits and 1));
          Inc(Pixel);
          Bits := Bits shr 1;
        end;
    end;
  end;
  for var Index := Pixel to High(Result) do
    Result[Index] := $FF000000;
end;

function TBKMachine.ChangedDiskImage: TBytes;
begin
  if FFloppy <> nil then
    Result := FFloppy.ChangedImage
  else
    Result := nil;
end;

procedure TBKMachine.TransferState(State: TStateArchive);
begin
  var Registers := FCPU.State;
  var Devices := FDevice;
  var RAM: TBytes;
  SetLength(RAM, SizeOf(FRAM));
  if not State.Loading then
    Move(FRAM, RAM[0], SizeOf(FRAM));
  State.Field(Registers, SizeOf(Registers));
  State.Field(Devices, SizeOf(Devices));
  State.Field(RAM[0], Length(RAM));
  if not State.Loading then
  begin
    if FFloppy <> nil then
      FFloppy.TransferState(State);
    Exit;
  end;
  if (Devices.TimerPhase < 0) or (Devices.TimerPhase >= 128) or
    (Devices.CyclesRemaining < 0) or (Devices.CyclesRemaining > 1140) or
    (Devices.SampleRemainder < 0) or (Devices.SampleRemainder >= 1000000) or
    (Devices.SampleArea < 0) or (Devices.SampleArea > 256 * 7000) or
    (Devices.KeyboardReadyDelay < 0) or (Devices.KeyboardReadyDelay > 900) then
    raise EReadError.Create('Invalid BK device state');
  if FFloppy <> nil then
    FFloppy.TransferState(State);
  FCPU.State := Registers;
  FDevice := Devices;
  Move(RAM[0], FRAM, SizeOf(FRAM));
end;

end.

