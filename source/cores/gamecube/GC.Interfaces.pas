unit GC.Interfaces;

interface

uses
  System.Classes, System.SysUtils, Core.Snapshots, GC.Memory.Types, GC.DVD;

const
  GameCubeRAMPageShift = GC.Memory.Types.GameCubeRAMPageShift;
  GameCubeMIPageShift = GC.Memory.Types.GameCubeMIPageShift;
  GameCubeRAMRead = GC.Memory.Types.GameCubeRAMRead;
  GameCubeRAMWrite = GC.Memory.Types.GameCubeRAMWrite;

type
  PGameCubeRAMVersions = GC.Memory.Types.PGameCubeRAMVersions;

  TGameCubeRAMVersions = GC.Memory.Types.TGameCubeRAMVersions;

  TGameCubeRAMRange = GC.Memory.Types.TGameCubeRAMRange;

  PGameCubeRAMRange = GC.Memory.Types.PGameCubeRAMRange;

  TGameCubeRAMAccess = GC.Memory.Types.TGameCubeRAMAccess;

  TGameCubeDiscInterface = GC.DVD.TGameCubeDiscInterface;

  TGameCubeControllerKind = (Pad, SpeedForce, Bongos, DanceMat, Keyboard, WaveBird);

  IGameCubeJoyBusDevice = interface
    ['{CA6754A9-5F86-4A56-816C-B52D55880255}']
    function Exchange(const Request: TBytes; ReplyBytes: Integer; Clock: UInt64): TBytes;
  end;

  IGameCubeLocalJoyBus = interface
    ['{47EED58A-2288-4404-9398-A131AE9A6E67}']
    procedure Advance(Clock: UInt64);
    procedure Reset;
    procedure SerializeState(State: TStateArchive);
  end;

  TGameCubeKeyboardKeys = packed array[0..2] of Byte;

  TGameCubePadState = record
    Connected: Boolean;
    Buttons: Word;
    StickX, StickY, CStickX, CStickY, TriggerL, TriggerR: Byte;
  end;

  TGameCubePadOrigin = packed record
    StickX, StickY, CStickX, CStickY, TriggerL, TriggerR: Byte;
  end;

  TGameCubeMotorSample = record
    Elapsed: UInt64;
    OnTicks, StrengthTicks: array[0..3] of UInt64;
    Strength: array[0..3] of Byte;
    Motors, Stopped: Byte;
  end;

  TGameCubeSerialInterface = class
  private
    FRegs: array[0..15] of Cardinal;
    FBuffer: array[0..31] of Cardinal;
    FPads: array[0..3] of TGameCubePadState;
    FDevices: array[0..3] of TGameCubeControllerKind;
    FKeyboardKeys: array[0..3] of TGameCubeKeyboardKeys;
    FKeyboardSequence: array[0..3] of Byte;
    FWaveBirdIds: array[0..3] of Word;
    FWaveBirdReceived, FWaveBirdFixed: Byte;
    FNextPollAt: UInt64;
    FJoyBus: array[0..3] of IGameCubeJoyBusDevice;
    FLocalJoyBus: array[0..3] of IGameCubeLocalJoyBus;
    FJoyBusDue: UInt64;
    FJoyBusReply: array[0..4] of Byte;
    FJoyBusReplyCount: Byte;
    FPollInterval: Cardinal;
    FPollsLeft, FPollingPorts: Byte;
    FPendingInput: array[0..3, 0..1] of Cardinal;
    FInputLocked, FInputWaiting: Byte;
    FAnalogModes: array[0..3] of Byte;
    FOrigins: array[0..3] of TGameCubePadOrigin;
    FOriginComboAt: array[0..3] of UInt64;
    FOriginPending: Byte;
    FMotors: Byte;
    FMotorStrength: array[0..3] of Byte;
    FMotorClock: UInt64;
    FMotorSample: TGameCubeMotorSample;
    procedure Poll(Clock: UInt64);
    procedure PublishInput(Port: Integer);
    procedure Transfer(Clock: UInt64);
    procedure BeginJoyBus(Port: Integer; Clock: UInt64);
    procedure SetTransferError(Flag: Cardinal);
    procedure WriteResponse(const Words: array of Cardinal; Count: Integer);
    procedure SendPadCommand(Port: Integer; Command: Cardinal; Polling: Boolean; Clock: UInt64);
    procedure ResetOrigin(Port: Integer);
    procedure CaptureOrigin(Port: Integer);
    procedure CheckOriginCombo(Port: Integer; Clock: UInt64);
    procedure SetMotor(Port: Integer; Strength: Byte; HardStop: Boolean; Clock: UInt64);
    procedure AccumulateMotors(Clock: UInt64);
    procedure RefreshReady;
    function PadForReport(Port: Integer): TGameCubePadState;
    function WaveBirdIdentity(Port: Integer): Cardinal;
    function PackStick(Port: Integer): Cardinal;
    function PackTriggers(Port: Integer): Cardinal;
    procedure ReadKeyboard(Port: Integer; out First, Second: Cardinal);
    procedure ReadController(Port: Integer; WheelReport: Boolean; Clock: UInt64; out First, Second: Cardinal);
  public
    constructor Create;
    procedure Reset;
    procedure SerializeState(State: TStateArchive);
    procedure UpdatePad(Port: Integer; const State: TGameCubePadState; Clock: UInt64; Device: TGameCubeControllerKind = TGameCubeControllerKind.Pad);
    procedure UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys; Clock: UInt64);
    procedure ResetMotorSample(Clock: UInt64);
    function TakeMotorSample(Clock: UInt64): TGameCubeMotorSample;
    procedure BeginPollField(Clock: UInt64; HalfLineClocks: Cardinal);
    procedure CancelPolling;
    procedure PollUntil(Clock: UInt64);
    procedure AdvanceTransfer(Clock: UInt64);
    function NextTransferEvent: UInt64;
    procedure Advance(Clock: UInt64);
    function NextEvent: UInt64;
    procedure ConnectJoyBus(Port: Integer; const Device: IGameCubeJoyBusDevice);
    procedure SynchronizeJoyBus(Clock: UInt64);
    function ReadReg(Offset: Cardinal): Cardinal;
    procedure WriteReg(Offset, Value: Cardinal; Clock: UInt64);
    function InterruptPending: Boolean;
    property NextPollAt: UInt64 read FNextPollAt;
  end;

implementation

uses
  System.Math;

const
  SerialCPUClock = 486000000;
  SerialPoll = 12;
  SerialControl = 13;
  SerialStatus = 14;
  SerialReady = $20202020;
  SerialWritePending = $10101010;
  SerialSendCommands = Cardinal($80000000);
  SerialTransferComplete = $80000000;
  SerialTransferInterrupt = $40000000;
  SerialError = $20000000;
  SerialPollComplete = $10000000;
  SerialPollInterrupt = $08000000;
  SerialPollPorts = $F0;
  SerialMinimumPollLines = 7;
  SerialFirstResponseHalfLines = 15;
  SerialInputError = $80000000;
  SerialInputErrorLatched = $40000000;
  SerialUnderrun = $01;
  SerialOverrun = $02;
  SerialNoResponse = Cardinal($08);
  PadUseOrigin = $0080;
  PadOriginChanged = $2000;
  PadOriginCombo = $1C00;
  PadOriginComboTicks = UInt64(3) * 486000000;
  WheelCommand = $30;
  WheelDeviceId = $08000000;
  WheelPedalsPresent = $00000800;
  WheelForceMask = $0600;
  WheelForceStop = $0400;
  WheelForceDrive = $0600;
  WheelForceCenter = 128;
  BongosButtons = $1F20; // Start, four drum switches and the digital clap signal
  DanceMatButtons = $131F; // Start, A, B, Z and four directions
  DanceMatDeviceId = $09000300;
  KeyboardDeviceId = $08200000;
  KeyboardCommand = $54;
  WaveBirdProbeCommand = $4D;
  WaveBirdFixCommand = $4E;
  WaveBirdReceiverId = $A8000000; // Wireless GameCube receiver, with no motor.
  WaveBirdSignalReceived = $41000000; // Wireless receive and standard controller.
  WaveBirdOriginValid = $00200000;
  WaveBirdFixedId = $00100000;
  WaveBirdActiveState = $02000000;
  WaveBirdMaxId = $3FF;
  DanceMatAnalogReport = $8080FFFF;

constructor TGameCubeSerialInterface.Create;
begin
  inherited Create;
  Reset;
end;

procedure TGameCubeSerialInterface.Reset;
begin
  FJoyBusDue := 0;
  FJoyBusReplyCount := 0;
  for var Device in FLocalJoyBus do
    if Device <> nil then
      Device.Reset;
  FillChar(FRegs, SizeOf(FRegs), 0);
  FillChar(FBuffer, SizeOf(FBuffer), 0);
  FRegs[SerialPoll] := SerialMinimumPollLines shl 16;
  CancelPolling;
  FInputLocked := 0;
  FInputWaiting := 0;
  FillChar(FPendingInput, SizeOf(FPendingInput), 0);
  FillChar(FKeyboardSequence, SizeOf(FKeyboardSequence), 0);
  for var Port := Low(FPads) to High(FPads) do
    if FDevices[Port] = TGameCubeControllerKind.WaveBird then
    begin
      FAnalogModes[Port] := 3;
      FOriginComboAt[Port] := 0;
      FOriginPending := FOriginPending or Byte(1 shl Port);
    end
    else
      ResetOrigin(Port);
  FMotors := 0;
  FillChar(FMotorStrength, SizeOf(FMotorStrength), 0);
  ResetMotorSample(0);
end;

procedure TGameCubeSerialInterface.ConnectJoyBus(Port: Integer; const Device: IGameCubeJoyBusDevice);
begin
  if (Port < Low(FJoyBus)) or (Port > High(FJoyBus)) then
    raise EArgumentOutOfRangeException.Create('GameCube JoyBus port');
  FJoyBus[Port] := Device;
  Supports(Device, IGameCubeLocalJoyBus, FLocalJoyBus[Port]);
end;

procedure TGameCubeSerialInterface.SynchronizeJoyBus(Clock: UInt64);
begin
  for var Device in FLocalJoyBus do
    if Device <> nil then
      Device.Advance(Clock);
end;

function TGameCubeSerialInterface.NextEvent: UInt64;
begin
  Result := Min(FNextPollAt, NextTransferEvent);
end;

function TGameCubeSerialInterface.NextTransferEvent: UInt64;
begin
  if FJoyBusDue <> 0 then
    Exit(FJoyBusDue);
  Result := High(UInt64);
end;

procedure TGameCubeSerialInterface.Advance(Clock: UInt64);
begin
  if (FJoyBusDue <> 0) and (FJoyBusDue <= Clock) then
    PollUntil(FJoyBusDue - 1);
  AdvanceTransfer(Clock);
  PollUntil(Clock);
end;

procedure TGameCubeSerialInterface.AdvanceTransfer(Clock: UInt64);
begin
  if (FJoyBusDue <> 0) and (FJoyBusDue <= Clock) then
  begin
    FJoyBusDue := 0;
    FRegs[SerialControl] := (FRegs[SerialControl] and not Cardinal(1)) or SerialTransferComplete;
    if FJoyBusReplyCount = 0 then
      SetTransferError(SerialNoResponse)
    else
    begin
      var First := Cardinal(0);
      for var Index := 0 to Min(FJoyBusReplyCount, 4) - 1 do
        First := First or (Cardinal(FJoyBusReply[Index]) shl (24 - 8 * Index));
      WriteResponse([First, Cardinal(FJoyBusReply[4]) shl 24], FJoyBusReplyCount);
    end;
  end;
end;

procedure TGameCubeSerialInterface.BeginPollField(Clock: UInt64; HalfLineClocks: Cardinal);
begin
  var Config := FRegs[SerialPoll];
  FPollingPorts := Byte(Config and SerialPollPorts);
  FPollsLeft := Byte(Config shr 8 and $FF);
  if (FPollingPorts = 0) or (FPollsLeft = 0) then
  begin
    CancelPolling;
    Exit;
  end;
  FPollInterval := 2 * Cardinal(Max(SerialMinimumPollLines, Integer(Config shr 16 and $3FF))) * HalfLineClocks;
  FNextPollAt := Clock + SerialFirstResponseHalfLines * HalfLineClocks;
end;

procedure TGameCubeSerialInterface.CancelPolling;
begin
  FNextPollAt := High(UInt64);
  FPollInterval := 0;
  FPollsLeft := 0;
  FPollingPorts := 0;
end;

procedure TGameCubeSerialInterface.PollUntil(Clock: UInt64);
begin
  while (FPollsLeft <> 0) and (FNextPollAt <= Clock) do
  begin
    Poll(FNextPollAt);
    Dec(FPollsLeft);
    if FPollsLeft = 0 then
      CancelPolling
    else
      Inc(FNextPollAt, FPollInterval);
  end;
end;

procedure TGameCubeSerialInterface.ResetOrigin(Port: Integer);
begin
  // The bongos report zero for their absent sticks, including on an origin request.
  var Center := Byte(128 * Ord(FDevices[Port] <> TGameCubeControllerKind.Bongos));
  FOrigins[Port].StickX := Center;
  FOrigins[Port].StickY := Center;
  FOrigins[Port].CStickX := Center;
  FOrigins[Port].CStickY := Center;
  FOrigins[Port].TriggerL := 0;
  FOrigins[Port].TriggerR := 0;
  FAnalogModes[Port] := 3;
  FOriginComboAt[Port] := 0;
  FOriginPending := FOriginPending or Byte(1 shl Port);
end;

procedure TGameCubeSerialInterface.CaptureOrigin(Port: Integer);
begin
  if FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat] then
    Exit;
  if (FDevices[Port] = TGameCubeControllerKind.WaveBird) and not FPads[Port].Connected then
    Exit;
  var Pad := FPads[Port];
  FOrigins[Port].StickX := Pad.StickX;
  FOrigins[Port].StickY := Pad.StickY;
  FOrigins[Port].CStickX := Pad.CStickX;
  FOrigins[Port].CStickY := Pad.CStickY;
  FOrigins[Port].TriggerL := Pad.TriggerL;
  FOrigins[Port].TriggerR := Pad.TriggerR;
end;

procedure TGameCubeSerialInterface.CheckOriginCombo(Port: Integer; Clock: UInt64);
begin
  if FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat,
      TGameCubeControllerKind.WaveBird] then
    Exit;
  if FPads[Port].Buttons and $1F00 <> PadOriginCombo then
    FOriginComboAt[Port] := 0
  else if FOriginComboAt[Port] = 0 then
    FOriginComboAt[Port] := Clock + PadOriginComboTicks
  else if Clock >= FOriginComboAt[Port] then
  begin
    CaptureOrigin(Port);
    FOriginPending := FOriginPending or Byte(1 shl Port);
    // Keep the new origin until the buttons are released and held again.
    FOriginComboAt[Port] := High(UInt64);
  end;
end;

function TGameCubeSerialInterface.PadForReport(Port: Integer): TGameCubePadState;
begin
  Result := FPads[Port];
  if (FDevices[Port] = TGameCubeControllerKind.WaveBird) and not Result.Connected then
  begin
    // At signal loss the receiver reports its origin, with all buttons released.
    var Origin := FOrigins[Port];
    Result.Buttons := 0;
    Result.StickX := Origin.StickX;
    Result.StickY := Origin.StickY;
    Result.CStickX := Origin.CStickX;
    Result.CStickY := Origin.CStickY;
    Result.TriggerL := Origin.TriggerL;
    Result.TriggerR := Origin.TriggerR;
  end;
end;

function TGameCubeSerialInterface.WaveBirdIdentity(Port: Integer): Cardinal;
begin
  var Id := Cardinal(FWaveBirdIds[Port]);
  // Two ID bits share the type word, with the remaining eight in the status byte.
  Result := WaveBirdReceiverId or ((Id and $300) shl 14) or ((Id and $FF) shl 8);
  if FWaveBirdReceived and (1 shl Port) <> 0 then
    Result := Result or WaveBirdSignalReceived or WaveBirdOriginValid;
  if FWaveBirdFixed and (1 shl Port) <> 0 then
  begin
    Result := Result or WaveBirdFixedId;
    if FWaveBirdReceived and (1 shl Port) <> 0 then
      Result := Result or WaveBirdActiveState;
  end;
end;

function TGameCubeSerialInterface.PackStick(Port: Integer): Cardinal;
begin
  var Pad := PadForReport(Port);
  case FDevices[Port] of
    TGameCubeControllerKind.Bongos:
      Exit(Cardinal(Pad.Buttons and BongosButtons) shl 16);
    TGameCubeControllerKind.DanceMat:
      Exit((Cardinal(Pad.Buttons and DanceMatButtons) shl 16) or $8080);
  end;
  var Buttons := Pad.Buttons or PadUseOrigin;
  if FOriginPending and (1 shl Port) <> 0 then
    Buttons := Buttons or PadOriginChanged;
  Result := (Cardinal(Buttons) shl 16) or
    (Cardinal(Pad.StickX) shl 8) or Pad.StickY;
end;

function TGameCubeSerialInterface.PackTriggers(Port: Integer): Cardinal;
begin
  var Pad := PadForReport(Port);
  case FDevices[Port] of
    TGameCubeControllerKind.Bongos:
      begin
        Pad.CStickX := 0;
        Pad.CStickY := 0;
        Pad.TriggerL := 0;
      end;
    TGameCubeControllerKind.DanceMat:
      Exit(DanceMatAnalogReport);
  end;
  var Sticks := (Cardinal(Pad.CStickX) shl 24) or (Cardinal(Pad.CStickY) shl 16);
  var NibbleSticks := (Cardinal(Pad.CStickX shr 4) shl 28) or (Cardinal(Pad.CStickY shr 4) shl 24);
  var NibbleTriggers := (Cardinal(Pad.TriggerL shr 4) shl 4) or (Pad.TriggerR shr 4);
  case FAnalogModes[Port] of
    1:
      Result := NibbleSticks or (Cardinal(Pad.TriggerL) shl 16) or (Cardinal(Pad.TriggerR) shl 8);
    2:
      Result := NibbleSticks or (NibbleTriggers shl 16);
    3:
      Result := Sticks or (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
    4:
      Result := Sticks;
  else
    Result := Sticks or (NibbleTriggers shl 8);
  end;
end;

procedure TGameCubeSerialInterface.ReadKeyboard(Port: Integer; out First, Second: Cardinal);
begin
  var Sequence := FKeyboardSequence[Port];
  var Keys := FKeyboardKeys[Port];
  First := Cardinal(Sequence) shl 24;
  Second := (Cardinal(Keys[0]) shl 24) or (Cardinal(Keys[1]) shl 16) or
    (Cardinal(Keys[2]) shl 8) or (Keys[0] xor Keys[1] xor Keys[2] xor Sequence);
  FKeyboardSequence[Port] := (Sequence + 1) and $F;
end;

procedure TGameCubeSerialInterface.ReadController(Port: Integer; WheelReport: Boolean; Clock: UInt64; out First, Second: Cardinal);
begin
  if WheelReport then
  begin
    var Pad := FPads[Port];
    var Gas := EnsureRange(2 * Max(Integer(Pad.StickY) - 128, 128 - Integer(Pad.CStickY)), 0, 255);
    var Brake := EnsureRange(2 * Max(128 - Integer(Pad.StickY), Integer(Pad.CStickY) - 128), 0, 255);
    First := (Cardinal(Pad.Buttons or PadUseOrigin) shl 16) or WheelPedalsPresent or Pad.StickX;
    Second := (Cardinal(Gas) shl 24) or (Cardinal(Brake) shl 16) or
      (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
    Exit;
  end;
  CheckOriginCombo(Port, Clock);
  First := PackStick(Port);
  Second := PackTriggers(Port);
end;

procedure TGameCubeSerialInterface.UpdatePad(Port: Integer; const State: TGameCubePadState; Clock: UInt64; Device: TGameCubeControllerKind);
begin
  var KindChanged := FDevices[Port] <> Device;
  var WaveBird := Device = TGameCubeControllerKind.WaveBird;
  var ReceiverMask := Byte(1 shl Port);
  if KindChanged or (not WaveBird and (FPads[Port].Connected <> State.Connected)) then
  begin
    if KindChanged or not State.Connected then
      SetMotor(Port, 0, True, Clock);
    if KindChanged and (FPads[Port].Connected or (FDevices[Port] = TGameCubeControllerKind.WaveBird)) then
    begin
      // An already connected device is replaced. Drop any unread report in the old format.
      var Channel := Port * 3;
      var Mask := Byte($80 shr Port);
      var Shift := 24 - Port * 8;
      FInputLocked := FInputLocked and not Mask;
      FInputWaiting := FInputWaiting and not Mask;
      FPendingInput[Port, 0] := SerialInputError;
      FPendingInput[Port, 1] := 0;
      FRegs[Channel + 1] := SerialInputError;
      FRegs[Channel + 2] := 0;
      FRegs[SerialStatus] := (FRegs[SerialStatus] and not (Cardinal($20) shl Shift)) or
        (SerialNoResponse shl Shift);
      RefreshReady;
    end;
    if KindChanged then
    begin
      FWaveBirdIds[Port] := 0;
      FWaveBirdReceived := FWaveBirdReceived and not ReceiverMask;
      FWaveBirdFixed := FWaveBirdFixed and not ReceiverMask;
    end;
    FDevices[Port] := Device;
    FKeyboardKeys[Port] := Default(TGameCubeKeyboardKeys);
    FKeyboardSequence[Port] := 0;
    ResetOrigin(Port);
  end;
  var PowerOn := WaveBird and State.Connected and (KindChanged or not FPads[Port].Connected);
  FPads[Port] := State;
  if PowerOn then
  begin
    // Keep an ID fixed by the guest. Otherwise each virtual transmitter has a port-local ID.
    if FWaveBirdFixed and ReceiverMask = 0 then
      FWaveBirdIds[Port] := Word($100 + Port);
    FWaveBirdReceived := FWaveBirdReceived or ReceiverMask;
    CaptureOrigin(Port);
    FOriginPending := FOriginPending or ReceiverMask;
  end
  else if WaveBird and not State.Connected and (FWaveBirdFixed and ReceiverMask = 0) then
  begin
    FWaveBirdIds[Port] := 0;
    FWaveBirdReceived := FWaveBirdReceived and not ReceiverMask;
  end;
  if State.Connected and (State.Buttons and $1F00 <> PadOriginCombo) then
    FOriginComboAt[Port] := 0;
end;

procedure TGameCubeSerialInterface.UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys; Clock: UInt64);
begin
  var State := Default(TGameCubePadState);
  State.Connected := True;
  UpdatePad(Port, State, Clock, TGameCubeControllerKind.Keyboard);
  FKeyboardKeys[Port] := Keys;
end;

procedure TGameCubeSerialInterface.ResetMotorSample(Clock: UInt64);
begin
  FMotorClock := Clock;
  FMotorSample := Default(TGameCubeMotorSample);
end;

procedure TGameCubeSerialInterface.AccumulateMotors(Clock: UInt64);
begin
  var Delta := Clock - FMotorClock;
  FMotorClock := Clock;
  Inc(FMotorSample.Elapsed, Delta);
  if FMotors <> 0 then
    for var Port := 0 to 3 do
      if FMotors and (1 shl Port) <> 0 then
      begin
        Inc(FMotorSample.OnTicks[Port], Delta);
        Inc(FMotorSample.StrengthTicks[Port], Delta * FMotorStrength[Port]);
      end;
end;

function TGameCubeSerialInterface.TakeMotorSample(Clock: UInt64): TGameCubeMotorSample;
begin
  AccumulateMotors(Clock);
  Result := FMotorSample;
  Result.Motors := FMotors;
  Move(FMotorStrength, Result.Strength, SizeOf(FMotorStrength));
  ResetMotorSample(Clock);
end;

procedure TGameCubeSerialInterface.SetMotor(Port: Integer; Strength: Byte; HardStop: Boolean; Clock: UInt64);
begin
  if not HardStop and (Strength = FMotorStrength[Port]) then
    Exit;
  AccumulateMotors(Clock);
  var Mask := Byte(1 shl Port);
  FMotors := (FMotors and not Mask) or (Byte(Ord(Strength <> 0)) shl Port);
  FMotorStrength[Port] := Strength;
  if HardStop then
  begin
    FMotorSample.OnTicks[Port] := 0;
    FMotorSample.StrengthTicks[Port] := 0;
    FMotorSample.Stopped := FMotorSample.Stopped or Mask;
  end;
end;

procedure TGameCubeSerialInterface.SendPadCommand(Port: Integer; Command: Cardinal; Polling: Boolean; Clock: UInt64);
begin
  var WaveBird := FDevices[Port] = TGameCubeControllerKind.WaveBird;
  if (not FPads[Port].Connected and not WaveBird) or (FDevices[Port] = TGameCubeControllerKind.Keyboard) then
    Exit;
  case Command shr 16 of
    WheelCommand:
      if FDevices[Port] = TGameCubeControllerKind.SpeedForce then
        case Command and WheelForceMask of
          WheelForceStop:
            SetMotor(Port, 0, True, Clock);
          WheelForceDrive:
            begin
              // Existing host rumble uses an unsigned level. Keep the magnitude of the signed force.
              var Force := Abs(Integer(Command and $1FF) - WheelForceCenter);
              var Strength := (Min(Force, WheelForceCenter) * 255 + WheelForceCenter div 2) div WheelForceCenter;
              SetMotor(Port, Byte(Strength), False, Clock);
            end;
        end;
    $40:
      begin
        if FDevices[Port] in [TGameCubeControllerKind.Pad, TGameCubeControllerKind.SpeedForce] then
        begin
          var Motor := Command and 3;
          SetMotor(Port, Byte(255 * Ord(Motor = 1)), Motor = 2, Clock);
        end;
        if not Polling or WaveBird then
          FAnalogModes[Port] := Byte(Command shr 8 and 7);
      end;
  end;
end;

procedure TGameCubeSerialInterface.RefreshReady;
begin
  if FRegs[SerialStatus] and SerialReady <> 0 then
    FRegs[SerialControl] := FRegs[SerialControl] or SerialPollComplete
  else
    FRegs[SerialControl] := FRegs[SerialControl] and not SerialPollComplete;
end;

procedure TGameCubeSerialInterface.PublishInput(Port: Integer);
begin
  var Channel := Port * 3;
  FRegs[Channel + 1] := FPendingInput[Port, 0];
  FRegs[Channel + 2] := FPendingInput[Port, 1];
  if FRegs[Channel + 1] and SerialInputError = 0 then
    FRegs[SerialStatus] := FRegs[SerialStatus] or (Cardinal($20) shl (24 - Port * 8));
end;

procedure TGameCubeSerialInterface.Poll(Clock: UInt64);
begin
  for var Port := 0 to 3 do
  begin
    var PortMask := Byte($80 shr Port);
    if (FPollingPorts and PortMask = 0) or (FJoyBus[Port] <> nil) then
      Continue;
    var Command := FRegs[Port * 3];
    var Keyboard := FDevices[Port] = TGameCubeControllerKind.Keyboard;
    var WaveBird := FDevices[Port] = TGameCubeControllerKind.WaveBird;
    if (FPads[Port].Connected or WaveBird) and (not Keyboard or (Command shr 16 = KeyboardCommand)) and
      (not WaveBird or (Command shr 16 = $40)) then
    begin
      if Keyboard then
        ReadKeyboard(Port, FPendingInput[Port, 0], FPendingInput[Port, 1])
      else
      begin
        var WheelReport := (FDevices[Port] = TGameCubeControllerKind.SpeedForce) and (Command shr 16 = WheelCommand);
        if WheelReport or WaveBird then
          SendPadCommand(Port, Command, True, Clock);
        ReadController(Port, WheelReport, Clock, FPendingInput[Port, 0], FPendingInput[Port, 1]);
      end;
    end
    else
    begin
      FPendingInput[Port, 0] := FPendingInput[Port, 0] or SerialInputError;
      FRegs[SerialStatus] := FRegs[SerialStatus] or (SerialNoResponse shl (24 - Port * 8));
    end;
    if FInputLocked and PortMask <> 0 then
      FInputWaiting := FInputWaiting or PortMask
    else
      PublishInput(Port);
  end;
  RefreshReady;
end;

procedure TGameCubeSerialInterface.SetTransferError(Flag: Cardinal);
begin
  var Port := Integer(FRegs[SerialControl] shr 1 and 3);
  FRegs[SerialControl] := FRegs[SerialControl] or SerialError;
  FRegs[SerialStatus] := FRegs[SerialStatus] or (Flag shl (24 - Port * 8));
end;

procedure TGameCubeSerialInterface.WriteResponse(const Words: array of Cardinal; Count: Integer);
begin
  var ReadLength := Integer(FRegs[SerialControl] shr 8 and $7F);
  if ReadLength = 0 then
    ReadLength := SizeOf(FBuffer);
  if Count < ReadLength then
    SetTransferError(SerialUnderrun)
  else if Count > ReadLength then
  begin
    SetTransferError(SerialOverrun);
    Count := ReadLength;
  end;
  for var Index := 0 to (Count - 1) div 4 do
  begin
    var Shift := 8 * (4 - Min(4, Count - Index * 4));
    var Mask := High(Cardinal) shl Shift;
    FBuffer[Index] := (FBuffer[Index] and not Mask) or (Words[Index] and Mask);
  end;
end;

procedure TGameCubeSerialInterface.Transfer(Clock: UInt64);
begin
  var Port := Integer(FRegs[SerialControl] shr 1 and 3);
  var Command := FBuffer[0] shr 24;
  var Mask := Byte(1 shl Port);
  var Device := FDevices[Port];
  var Wheel := Device = TGameCubeControllerKind.SpeedForce;
  var WaveBird := Device = TGameCubeControllerKind.WaveBird;
  var WriteLength := FRegs[SerialControl] shr 16 and $7F;
  var HasParameters := (WriteLength = 0) or (WriteLength >= 3);
  // A transfer through communication RAM takes this port out of automatic polling until vblank.
  FPollingPorts := FPollingPorts and not Byte($80 shr Port);
  if FPollingPorts = 0 then
    CancelPolling;
  if FJoyBus[Port] <> nil then
  begin
    BeginJoyBus(Port, Clock);
    Exit;
  end;
  FRegs[SerialControl] := (FRegs[SerialControl] and not (SerialError or 1)) or SerialTransferComplete;
  if Device = TGameCubeControllerKind.Keyboard then
  begin
    if not FPads[Port].Connected then
      SetTransferError(SerialNoResponse)
    else
      case Command of
        $00:
          WriteResponse([KeyboardDeviceId], 3);
        $FF:
          begin
            FKeyboardSequence[Port] := 0;
            WriteResponse([KeyboardDeviceId], 3);
          end;
        KeyboardCommand:
          if HasParameters then
          begin
            var First, Second: Cardinal;
            ReadKeyboard(Port, First, Second);
            WriteResponse([First, Second], 8);
          end
          else
            SetTransferError(SerialNoResponse);
      else
        SetTransferError(SerialNoResponse);
      end;
    Exit;
  end;
  if (FPads[Port].Connected or WaveBird) and
    ((Command in [$00, $41, $FF]) or ((Command in [$40, $42, $43]) and (not WaveBird or HasParameters)) or
    ((Command = WheelCommand) and Wheel and HasParameters) or
    ((Command in [WaveBirdProbeCommand, WaveBirdFixCommand]) and WaveBird and HasParameters)) then
  begin
    case Command of
      $00, $FF:
        begin
          if (Command = $FF) and not WaveBird then
          begin
            SetMotor(Port, 0, True, Clock);
            ResetOrigin(Port);
          end;
          case Device of
            TGameCubeControllerKind.SpeedForce:
              WriteResponse([WheelDeviceId], 3);
            TGameCubeControllerKind.Bongos:
              WriteResponse([$09000000], 3);
            TGameCubeControllerKind.DanceMat:
              WriteResponse([DanceMatDeviceId], 3);
            TGameCubeControllerKind.WaveBird:
              WriteResponse([WaveBirdIdentity(Port)], 3);
          else
            var Status := Cardinal(FAnalogModes[Port]);
            if FMotors and Mask <> 0 then
              Status := Status or $08;
            if FOriginPending and Mask <> 0 then
              Status := Status or $20;
            WriteResponse([$09000000 or (Status shl 8)], 3);
          end;
        end;
      $40, WheelCommand:
        begin
          if HasParameters then
            SendPadCommand(Port, FBuffer[0] shr 8, False, Clock);
          var First, Second: Cardinal;
          ReadController(Port, Command = WheelCommand, Clock, First, Second);
          WriteResponse([First, Second], 8);
        end;
      $41, $42:
        begin
          if (Command = $42) and not WaveBird then
            CaptureOrigin(Port);
          FOriginPending := FOriginPending and not Mask;
          var Origin := FOrigins[Port];
          var Stick := (PackStick(Port) and $FFFF0000) or
            (Cardinal(Origin.StickX) shl 8) or Origin.StickY;
          var Analog := (Cardinal(Origin.CStickX) shl 24) or (Cardinal(Origin.CStickY) shl 16) or
            (Cardinal(Origin.TriggerL) shl 8) or Origin.TriggerR;
          WriteResponse([Stick, Analog, 0], 10);
        end;
      $43:
        begin
          CheckOriginCombo(Port, Clock);
          var Pad := PadForReport(Port);
          var Analog := (Cardinal(Pad.CStickX) shl 24) or (Cardinal(Pad.CStickY) shl 16) or
            (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
          case Device of
            TGameCubeControllerKind.Bongos:
              Analog := Pad.TriggerR;
            TGameCubeControllerKind.DanceMat:
              Analog := DanceMatAnalogReport;
          end;
          WriteResponse([PackStick(Port), Analog, 0], 10);
        end;
      WaveBirdProbeCommand:
        if FWaveBirdReceived and Mask = 0 then
          WriteResponse([0, 0], 8)
        else
          SetTransferError(SerialNoResponse);
      WaveBirdFixCommand:
        begin
          var Id := FBuffer[0] shr 8;
          FWaveBirdIds[Port] := Word(((Id shr 6) and $300) or (Id and $FF));
          FWaveBirdFixed := FWaveBirdFixed or Mask;
          WriteResponse([WaveBirdIdentity(Port)], 3);
        end;
    end;
  end
  else
    SetTransferError(SerialNoResponse);
end;

function TGameCubeSerialInterface.ReadReg(Offset: Cardinal): Cardinal;
begin
  if Offset >= $80 then
    Exit(FBuffer[(Offset - $80) shr 2]);
  if Offset >= $40 then
    Exit(0);
  var Reg := Offset shr 2;
  Result := FRegs[Reg];
  if (Reg < SerialPoll) and (Reg mod 3 <> 0) then
  begin
    var Port := Reg div 3;
    var PortMask := Byte($80 shr Port);
    var Shift := 24 - Port * 8;
    FRegs[SerialStatus] := FRegs[SerialStatus] and not (Cardinal($20) shl Shift);
    if Reg mod 3 = 1 then
    begin
      FInputLocked := FInputLocked or PortMask;
      if FRegs[SerialStatus] and (Cardinal($0F) shl Shift) <> 0 then
        Result := Result or SerialInputErrorLatched;
    end
    else
    begin
      FInputLocked := FInputLocked and not PortMask;
      if FInputWaiting and PortMask <> 0 then
      begin
        FInputWaiting := FInputWaiting and not PortMask;
        PublishInput(Port);
      end;
    end;
    RefreshReady;
  end;
end;

procedure TGameCubeSerialInterface.BeginJoyBus(Port: Integer; Clock: UInt64);
begin
  var Count := 1;
  var ReplyBytes := 0;
  case Byte(FBuffer[0] shr 24) of
    $00, $FF:
      ReplyBytes := 3;
    $14:
      ReplyBytes := 5;
    $15:
      begin
        Count := 5;
        ReplyBytes := 1;
      end;
  end;
  var WriteLength := Integer(FRegs[SerialControl] shr 16 and $7F);
  var WireReply: TBytes;
  if (ReplyBytes <> 0) and ((WriteLength = 0) or (WriteLength >= Count)) then
  begin
    var Request: TBytes;
    SetLength(Request, Count);
    for var Index := 0 to Count - 1 do
      Request[Index] := Byte(FBuffer[Index div 4] shr (24 - (Index and 3) * 8));
    WireReply := FJoyBus[Port].Exchange(Request, ReplyBytes, Clock);
  end;
  FJoyBusReplyCount := Min(Length(WireReply), ReplyBytes);
  if FJoyBusReplyCount <> 0 then
    Move(WireReply[0], FJoyBusReply[0], FJoyBusReplyCount);
  // JoyBus uses different bit periods in each direction and two stop bits.
  FJoyBusDue := Clock + UInt64(Count * 8) * SerialCPUClock div 200000 +
    UInt64(ReplyBytes * 8) * SerialCPUClock div 250000 + UInt64(20500) * SerialCPUClock div 1000000000;
  FRegs[SerialControl] := FRegs[SerialControl] and not (SerialError or SerialTransferComplete);
end;

procedure TGameCubeSerialInterface.WriteReg(Offset, Value: Cardinal; Clock: UInt64);
begin
  if Offset >= $80 then
  begin
    FBuffer[(Offset - $80) shr 2] := Value;
    Exit;
  end;
  if Offset >= $40 then
    Exit;
  var Reg := Offset shr 2;
  case Reg of
    SerialControl:
      begin
        if FJoyBusDue <> 0 then
          Advance(Clock);
        if FJoyBusDue <> 0 then
        begin
          FRegs[Reg] := (FRegs[Reg] and not (Value and SerialTransferComplete)) and not Cardinal($48000000) or
            (Value and $48000000);
          Exit;
        end;
        var Status := FRegs[Reg] and (SerialTransferComplete or SerialPollComplete or SerialError);
        Status := Status and not (Value and SerialTransferComplete);
        FRegs[Reg] := Status or (Value and $487F7F07);
        if Value and 1 <> 0 then
          Transfer(Clock);
      end;
    SerialStatus:
      begin
        FRegs[Reg] := FRegs[Reg] and not (Value and $0F0F0F0F);
        if Value and SerialSendCommands <> 0 then
        begin
          for var Port := 0 to 3 do
            SendPadCommand(Port, FRegs[Port * 3], FRegs[SerialPoll] and ($80 shr Port) <> 0, Clock);
          FRegs[Reg] := FRegs[Reg] and not Cardinal(SerialWritePending);
        end;
      end;
    SerialPoll:
      begin
        FRegs[Reg] := Value and $03FFFFFF;
        FPollingPorts := FPollingPorts and Byte(Value and SerialPollPorts);
        if FPollingPorts = 0 then
          CancelPolling;
      end;
  else
    if (Reg < SerialPoll) and (Reg mod 3 = 0) then
    begin
      FRegs[Reg] := Value and $00FFFFFF;
      FRegs[SerialStatus] := FRegs[SerialStatus] or (Cardinal($10) shl (24 - (Reg div 3) * 8));
    end;
  end;
end;

function TGameCubeSerialInterface.InterruptPending: Boolean;
begin
  Result := (FRegs[SerialControl] and (SerialTransferComplete or SerialTransferInterrupt) =
    (SerialTransferComplete or SerialTransferInterrupt)) or
    (FRegs[SerialControl] and (SerialPollComplete or SerialPollInterrupt) =
    (SerialPollComplete or SerialPollInterrupt));
end;

procedure TGameCubeSerialInterface.SerializeState(State: TStateArchive);
begin
  State.Field(FRegs, SizeOf(FRegs));
  State.Field(FBuffer, SizeOf(FBuffer));
  State.Field(FPads, SizeOf(FPads));
  if State.Loading and ((State.Version = 1) or (State.Version = 2)) then
  begin
    for var Port := Low(FPads) to High(FPads) do
      ResetOrigin(Port);
    FOriginPending := 0;
  end;
  if State.Version = 1 then
  begin
    if State.Loading then
      FMotors := 0;
  end
  else
  begin
    State.Field(FAnalogModes, SizeOf(FAnalogModes));
    State.Field(FMotors, SizeOf(FMotors));
  end;
  if (State.Version = 0) or (State.Version >= 3) then
  begin
    State.Field(FOrigins, SizeOf(FOrigins));
    State.Field(FOriginComboAt, SizeOf(FOriginComboAt));
    State.Field(FOriginPending, SizeOf(FOriginPending));
  end;
  if (State.Version = 0) or (State.Version >= 4) then
  begin
    State.Field(FNextPollAt, SizeOf(FNextPollAt));
    State.Field(FPollInterval, SizeOf(FPollInterval));
    State.Field(FPollsLeft, SizeOf(FPollsLeft));
    State.Field(FPollingPorts, SizeOf(FPollingPorts));
    State.Field(FPendingInput, SizeOf(FPendingInput));
    State.Field(FInputLocked, SizeOf(FInputLocked));
    State.Field(FInputWaiting, SizeOf(FInputWaiting));
  end
  else if State.Loading then
  begin
    CancelPolling;
    FInputLocked := 0;
    FInputWaiting := 0;
    for var Port := Low(FPads) to High(FPads) do
    begin
      FPendingInput[Port, 0] := FRegs[Port * 3 + 1];
      FPendingInput[Port, 1] := FRegs[Port * 3 + 2];
    end;
  end;
  if (State.Version = 0) or (State.Version >= 5) then
  begin
    State.Field(FDevices, SizeOf(FDevices));
    State.Field(FMotorStrength, SizeOf(FMotorStrength));
    if State.Loading then
      for var Port := Low(FDevices) to High(FDevices) do
        if (Ord(FDevices[Port]) > Ord(High(TGameCubeControllerKind))) or
          ((FDevices[Port] = TGameCubeControllerKind.Keyboard) and (State.Version in [5..8])) or
          ((FDevices[Port] = TGameCubeControllerKind.WaveBird) and (State.Version in [5..9])) or
          ((FMotorStrength[Port] <> 0) <> (FMotors and (1 shl Port) <> 0)) or
          ((FMotorStrength[Port] <> 0) and
          (FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat,
            TGameCubeControllerKind.Keyboard, TGameCubeControllerKind.WaveBird])) then
          raise EReadError.Create('Invalid GameCube controller state.');
  end
  else if State.Loading then
    for var Port := Low(FDevices) to High(FDevices) do
    begin
      FDevices[Port] := TGameCubeControllerKind.Pad;
      FMotorStrength[Port] := Byte(255 * Ord(FMotors and (1 shl Port) <> 0));
    end;
  if (State.Version = 0) or (State.Version >= 9) then
  begin
    State.Field(FKeyboardKeys, SizeOf(FKeyboardKeys));
    State.Field(FKeyboardSequence, SizeOf(FKeyboardSequence));
    if State.Loading then
      for var Sequence in FKeyboardSequence do
        if Sequence > $F then
          raise EReadError.Create('Invalid GameCube keyboard sequence.');
  end
  else if State.Loading then
  begin
    FillChar(FKeyboardKeys, SizeOf(FKeyboardKeys), 0);
    FillChar(FKeyboardSequence, SizeOf(FKeyboardSequence), 0);
  end;
  if (State.Version = 0) or (State.Version >= 10) then
  begin
    State.Field(FWaveBirdIds, SizeOf(FWaveBirdIds));
    State.Field(FWaveBirdReceived, SizeOf(FWaveBirdReceived));
    State.Field(FWaveBirdFixed, SizeOf(FWaveBirdFixed));
    if State.Loading then
    begin
      var Flags := FWaveBirdReceived or FWaveBirdFixed;
      if Flags and $F0 <> 0 then
        raise EReadError.Create('Invalid GameCube WaveBird receiver state.');
      for var Port := Low(FDevices) to High(FDevices) do
        if (FWaveBirdIds[Port] > WaveBirdMaxId) or
          ((FDevices[Port] <> TGameCubeControllerKind.WaveBird) and
          ((FWaveBirdIds[Port] <> 0) or (Flags and (1 shl Port) <> 0))) then
          raise EReadError.Create('Invalid GameCube WaveBird receiver state.');
    end;
  end
  else if State.Loading then
  begin
    FillChar(FWaveBirdIds, SizeOf(FWaveBirdIds), 0);
    FWaveBirdReceived := 0;
    FWaveBirdFixed := 0;
  end;
  if State.Version >= 14 then
  begin
    State.Field(FJoyBusDue, SizeOf(FJoyBusDue));
    State.Field(FJoyBusReplyCount, SizeOf(FJoyBusReplyCount));
    State.Field(FJoyBusReply, SizeOf(FJoyBusReply));
    if FJoyBusReplyCount > Length(FJoyBusReply) then
      raise EReadError.Create('Invalid GameCube JoyBus response length');
  end
  else if State.Loading then
  begin
    FJoyBusDue := 0;
    FJoyBusReplyCount := 0;
  end;
  if State.Version >= 15 then
    for var Device in FLocalJoyBus do
    begin
      var Attached := Device <> nil;
      State.Field(Attached, SizeOf(Attached));
      if Attached <> (Device <> nil) then
        raise EReadError.Create('GameCube local GBA link configuration differs from the snapshot');
      if Attached then
        Device.SerializeState(State);
    end;
end;

end.

