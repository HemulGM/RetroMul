unit RM.Platforms.NES.Input;

{$I RM.Mobile.inc}

interface

uses
  RM.Platform.Host, Core.PlatformServices, System.Classes, System.Types,
  System.IniFiles, FMXInput, RM.Input, NES.Controller, NES.FamicomKeyboardDevice,
  NES.MiraclePianoDevice, RM.Platforms.NES.Controls.PowerPad, RM.Input.Runtime,
  NES.FamicomDataRecorder, RM.Platforms.NES.Controls.DataRecorder,
  RM.Platforms.NES.Keyboard, RM.Platforms.NES.Controls.MiraclePiano,
  RM.Platforms.NES.Controls.SenarioLcd, Core.Emulation, NES.Mapper.Fcns;

const
  PowerPadAction = 128;
  ZapperTriggerAction = 160;
  SuborAction = 256;
  FamicomAction = 384;
  PianoAction = 512;

type
  TNesInputState = class;

  INesInputState = interface
    ['{79AE514D-8F83-420B-ACD6-4CE4B0D82908}']
    function GetState: TNesInputState;
  end;

  TNesInputState = class(TInterfacedObject, INesInputState)
  private
    FContext: TInputRuntimeContext;
    FObserver: TComponent;
    function GetState: TNesInputState;
    procedure InputChanged(Sender: TObject);
    procedure KeyboardPower(Sender: TObject);
    procedure TapeAction(Sender: TObject; Action: TTapeAction; const FileName: string);
    procedure ChooseTapeFile(Sender: TObject);
    procedure SaveTapeAs(Sender: TObject);
  public
    SuborKeyboard: TNesSuborKeyboard;
    FamicomKeyboard: TNesFamicomKeyboard;
    MiraclePiano: TNesMiraclePiano;
    PowerPad: TGamepadNESPowerPad;
    DataRecorder: TNesDataRecorder;
    SenarioLcd: TFrameSenarioLcd;
    ZapperPixel: TPoint;
    SuborKeyboardTouchAttached, FamicomKeyboardTouchAttached: Boolean;
    MiraclePianoTouchAttached, PowerPadTouchAttached: Boolean;
    constructor Create(const Context: TInputRuntimeContext);
    destructor Destroy; override;
    procedure ReleaseDevices;
  end;

  TNesInputHandler = class(TPlatformInputHandler)
  public
    class function InitializationOrder: Integer; override;
    class procedure Initialize(const Context: TInputRuntimeContext); override;
    class procedure Finalize(const Context: TInputRuntimeContext); override;
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
    class function ForwardKey(const Context: TInputRuntimeContext; Code: Word; Pressed: Boolean): Boolean; override;
    class procedure CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput); override;
    class procedure UpdateInput(const Context: TInputRuntimeContext); override;
    class procedure UpdateFeedback(const Context: TInputRuntimeContext); override;
    class procedure PollInput(const Context: TInputRuntimeContext); override;
    class procedure ScreenInputChanged(const Context: TInputRuntimeContext; Sender: TObject); override;
    class procedure PointerButton(const Context: TInputRuntimeContext; X, Y: Single; Pressed: Boolean); override;
    class procedure Command(const Context: TInputRuntimeContext; const Name: string; Code: Integer; const FileName: string); override;
  private
    class procedure DoTapeAction(const Context: TInputRuntimeContext; Action: TTapeAction; const FileName: string);
    class procedure DoSelectTapeFile(const Context: TInputRuntimeContext; const FileName: string);
    class procedure DoSaveTapeAs(const Context: TInputRuntimeContext);
  end;

// Borrowed state; lifetime is bounded by the owning window or explicit finalization.
function NesInputState(const Context: TInputRuntimeContext; CreateIfMissing: Boolean = True): TNesInputState;

function ReadSuborInput(Input: IPlatformInput): TSuborKeys;

function ReadFamicomInput(Input: IPlatformInput): TFamicomKeys;

function ReadPianoInput(Input: IPlatformInput): TMiracleKeys;

procedure EnsurePeripheralBindings(Input: TInputManager; Ini: TCustomIniFile);

procedure LoadNesLegacyAuxiliaries(Input: TInputManager; Ini: TCustomIniFile);

procedure FilterNesCompatibilityBinding(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy);

implementation

uses
  System.SysUtils, System.IOUtils, System.Math, System.UITypes, FMX.Types,
  FMX.Forms, Core.Platforms.NES.Adapter, NES.Input, NES.Types, RM.Gamepad,
  RM.Settings.Rendering
  {$IFDEF MSWINDOWS}, Winapi.Windows{$ENDIF};

type
  TNesDeviceObserver = class(TComponent)
  public
    State: TNesInputState;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  end;

const
  NesStateKey = 'retromul.nes/peripherals';

procedure TNesDeviceObserver.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if Operation <> opRemove then
    Exit;
  if AComponent = State.SuborKeyboard then
    State.SuborKeyboard := nil;
  if AComponent = State.FamicomKeyboard then
    State.FamicomKeyboard := nil;
  if AComponent = State.MiraclePiano then
    State.MiraclePiano := nil;
  if AComponent = State.PowerPad then
    State.PowerPad := nil;
  if AComponent = State.DataRecorder then
    State.DataRecorder := nil;
  if AComponent = State.SenarioLcd then
    State.SenarioLcd := nil;
end;

constructor TNesInputState.Create(const Context: TInputRuntimeContext);
begin
  inherited Create;
  FContext := Context;
  var Observer := TNesDeviceObserver.Create(nil);
  Observer.State := Self;
  FObserver := Observer;
end;

destructor TNesInputState.Destroy;
begin
  ReleaseDevices;
  FObserver.Free;
  inherited;
end;

function TNesInputState.GetState: TNesInputState;
begin
  Result := Self;
end;

function NesInputState(const Context: TInputRuntimeContext; CreateIfMissing: Boolean): TNesInputState;
begin
  var Value := Context.Data(NesStateKey);
  if (Value = nil) and CreateIfMissing then
  begin
    Value := TNesInputState.Create(Context);
    Context.SetData(NesStateKey, Value);
  end;
  if Value = nil then
    Exit(nil);
  Result := (Value as INesInputState).GetState;
end;

procedure TNesInputState.InputChanged(Sender: TObject);
begin
  if Assigned(FContext.ScreenInputChanged) then
    FContext.ScreenInputChanged(Sender);
end;

procedure TNesInputState.KeyboardPower(Sender: TObject);
begin
  FContext.Host.ResetGame;
end;

procedure TNesInputState.TapeAction(Sender: TObject; Action: TTapeAction; const FileName: string);
begin
  TNesInputHandler.Command(FContext, 'tape.action', Ord(Action), FileName);
end;

procedure TNesInputState.ChooseTapeFile(Sender: TObject);
begin
  var Documents: IPlatformDocuments;
  if not Supports(FContext.Host, IPlatformDocuments, Documents) then
    Exit;
  var Selection := PlatformDocumentSelection(FContext.Host.SystemId);
  var Request := Default(TPlatformDocumentRequest);
  Request.Title := Translate(Selection.Title);
  Request.Filter := Translate(Selection.FileFilter);
  Request.AllowedExtensions := Selection.AllowedExtensions;
  Request.Extension := '.tape';
  Request.SaveFolder := 'cassettes';
  var Context := FContext;
  Documents.OpenDocument(Request,
    procedure(const FileName: string)
    begin
      TNesInputHandler.Command(Context, 'tape.select', 0, FileName);
    end);
end;

procedure TNesInputState.SaveTapeAs(Sender: TObject);
begin
  TNesInputHandler.Command(FContext, 'tape.saveas', 0, '');
end;

procedure TNesInputState.ReleaseDevices;
begin
  if SuborKeyboard <> nil then
  begin
    var Control := SuborKeyboard;
    SuborKeyboard := nil;
    Control.OnChange := nil;
    Control.OnPower := nil;
    Control.OnReset := nil;
    DisconnectSettingsControl(Control);
    Control.AttachToForm(nil);
    Control.ReleaseAll;
    RetireSettingsControl(Control);
  end;
  if FamicomKeyboard <> nil then
  begin
    var Control := FamicomKeyboard;
    FamicomKeyboard := nil;
    Control.OnChange := nil;
    DisconnectSettingsControl(Control);
    Control.AttachToForm(nil);
    Control.ReleaseAll;
    RetireSettingsControl(Control);
  end;
  if MiraclePiano <> nil then
  begin
    var Control := MiraclePiano;
    MiraclePiano := nil;
    Control.OnChange := nil;
    DisconnectSettingsControl(Control);
    Control.AttachToForm(nil);
    Control.ReleaseAll;
    RetireSettingsControl(Control);
  end;
  if PowerPad <> nil then
  begin
    var Control := PowerPad;
    PowerPad := nil;
    Control.OnChange := nil;
    DisconnectSettingsControl(Control);
    Control.AttachToForm(nil);
    Control.ReleaseAll;
    RetireSettingsControl(Control);
  end;
  if DataRecorder <> nil then
  begin
    var Control := DataRecorder;
    DataRecorder := nil;
    Control.OnAction := nil;
    Control.OnChooseFile := nil;
    Control.OnSaveAs := nil;
    RetireSettingsControl(Control);
  end;
  if SenarioLcd <> nil then
  begin
    var Control := SenarioLcd;
    SenarioLcd := nil;
    RetireSettingsControl(Control);
  end;
  SuborKeyboardTouchAttached := False;
  FamicomKeyboardTouchAttached := False;
  MiraclePianoTouchAttached := False;
  PowerPadTouchAttached := False;
end;

function ReadSuborInput(Input: IPlatformInput): TSuborKeys;
begin
  Result := [];
  if Input = nil then
    Exit;

  for var K := Low(TSuborKey) to High(TSuborKey) do
    if (K <> SkNone) and Input.IsActionPressed(SuborAction + Ord(K)) then
      Include(Result, K);
end;

function ReadFamicomInput(Input: IPlatformInput): TFamicomKeys;
begin
  Result := [];
  if Input = nil then
    Exit;

  for var K := Low(TFamicomKey) to High(TFamicomKey) do
    if (K <> FkNone) and Input.IsActionPressed(FamicomAction + Ord(K)) then
      Include(Result, K);
end;

function ReadPianoInput(Input: IPlatformInput): TMiracleKeys;
begin
  Result := [];
  if Input = nil then
    Exit;

  for var K := Low(TMiracleKey) to High(TMiracleKey) do
    if Input.IsActionPressed(PianoAction + K) then
      Include(Result, K);
end;

procedure EnsurePeripheralBindings(Input: TInputManager; Ini: TCustomIniFile);

  procedure AddKey(Action, Hid: Integer);
  begin
    Input.AddBinding(TInputBinding.Create(Action,
        TInputValue.Create(SystemKeyboardId, TInputElementKind.Key, Hid, 1)));
  end;

begin
  if Ini.ReadInteger('FMXInput', 'PeripheralVersion', 0) >= 1 then
    Exit;

  var Subor := TSuborKeyboard.Create;
  var Famicom := TFamicomKeyboard.Create;
  try
    for var Hid := 4 to 231 do
    begin
      var Code := HidToHostKey(Hid);
      if Code = 0 then
        Continue;

      Subor.Clear;
      Subor.SetHostKey(Code, True);
      for var K in Subor.GetPressedKeys do
        AddKey(SuborAction + Ord(K), Hid);
      Famicom.Clear;
      Famicom.SetHostKey(Code, True);
      for var K in Famicom.GetPressedKeys do
        AddKey(FamicomAction + Ord(K), Hid);
      var PianoKey := TMiraclePianoDevice.HostKey(Code);
      if PianoKey >= 0 then
        AddKey(PianoAction + PianoKey, Hid);
    end;
    Ini.WriteInteger('FMXInput', 'PeripheralVersion', 1);
  finally
    Famicom.Free;
    Subor.Free;
  end;
end;

procedure LoadNesLegacyAuxiliaries(Input: TInputManager; Ini: TCustomIniFile);
const
  PowerKeys: array[0..11] of Word = (vk1, vk2, vk3, vk4, vk5, vk6, vk7, vk8, vk9, vk0, vkMinus, vkEqual);
begin
  for var I := 0 to 11 do
    AddLegacyInputKey(Input, PowerPadAction + I, PowerKeys[I]);
  Input.AddBinding(TInputBinding.Create(ZapperTriggerAction,
      TInputValue.Create(SystemMouseId, TInputElementKind.Button, MouseLeft, 1)));
end;

procedure FilterNesCompatibilityBinding(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy);
begin
  if not Ini.ReadBool('Ports', 'KeyboardEnabled', True) and (Binding.Kind = TInputElementKind.Key) and
    (((Binding.Action >= SuborAction) and (Binding.Action < ExtraPadAction)) or
    ((Ini.ReadString('Ports', 'Port1', 'auto') = 'piano') and (Binding.Action < 32))) then
    Policy.Enabled := False;
  if (Binding.Action >= PowerPadAction) and (Binding.Action < SuborAction) then
    Policy.SourceKey := 'Source2';
  if (Binding.Action >= SuborAction) and (Binding.Action < PianoAction) then
    Policy.SourceKey := 'SourceExpansion';
  if (Binding.Action >= PianoAction) and (Binding.Action < ExtraPadAction) then
    Policy.SourceKey := 'Source1';
end;

class procedure TNesInputHandler.Finalize(const Context: TInputRuntimeContext);
begin
  var Devices := NesInputState(Context, False);
  if Devices <> nil then
    Devices.ReleaseDevices;
  Context.SetData(NesStateKey, nil);
end;

class function TNesInputHandler.InitializationOrder: Integer;
begin
  Result := 20;
end;

class procedure TNesInputHandler.Initialize(const Context: TInputRuntimeContext);
begin
  var Surface := Context.Surface;
  if Surface = nil then
    Exit;
  var Devices := NesInputState(Context);
  Devices.FContext := Context;
  if Devices.SuborKeyboard = nil then
  begin
    Devices.SuborKeyboard := TNesSuborKeyboard.Create(Surface.Content);
    Devices.SuborKeyboard.FreeNotification(Devices.FObserver);
    Devices.SuborKeyboard.Name := 'ScreenSuborKeyboard';
    Devices.SuborKeyboard.Parent := Surface.Content;
    Devices.SuborKeyboard.Align := TAlignLayout.Bottom;
    Devices.SuborKeyboard.OnChange := Devices.InputChanged;
    Devices.SuborKeyboard.OnPower := Devices.KeyboardPower;
    Devices.SuborKeyboard.OnReset := Devices.KeyboardPower;
    Devices.SuborKeyboard.Enabled := False;
    Devices.SuborKeyboard.Visible := False;
  end;
  if Devices.FamicomKeyboard = nil then
  begin
    Devices.FamicomKeyboard := TNesFamicomKeyboard.Create(Surface.Content);
    Devices.FamicomKeyboard.FreeNotification(Devices.FObserver);
    Devices.FamicomKeyboard.Name := 'ScreenFamicomKeyboard';
    Devices.FamicomKeyboard.Parent := Surface.Content;
    Devices.FamicomKeyboard.Align := TAlignLayout.Bottom;
    Devices.FamicomKeyboard.OnChange := Devices.InputChanged;
    Devices.FamicomKeyboard.Enabled := False;
    Devices.FamicomKeyboard.Visible := False;
  end;
  if Devices.MiraclePiano = nil then
  begin
    Devices.MiraclePiano := TNesMiraclePiano.Create(Surface.Content);
    Devices.MiraclePiano.FreeNotification(Devices.FObserver);
    Devices.MiraclePiano.Name := 'ScreenMiraclePiano';
    Devices.MiraclePiano.Parent := Surface.Content;
    Devices.MiraclePiano.Align := TAlignLayout.Bottom;
    Devices.MiraclePiano.OnChange := Devices.InputChanged;
    Devices.MiraclePiano.Enabled := False;
    Devices.MiraclePiano.Visible := False;
  end;
  if Devices.PowerPad = nil then
  begin
    Devices.PowerPad := TGamepadNESPowerPad.Create(Surface.Content);
    Devices.PowerPad.FreeNotification(Devices.FObserver);
    Devices.PowerPad.Name := 'ScreenPowerPad';
    Devices.PowerPad.Parent := Surface.Content;
    Devices.PowerPad.Align := TAlignLayout.Bottom;
    Devices.PowerPad.OnChange := Devices.InputChanged;
    Devices.PowerPad.Enabled := False;
    Devices.PowerPad.Visible := False;
    Devices.PowerPad.Margins.Bottom := 100;
  end;
  if Devices.DataRecorder = nil then
  begin
    Devices.DataRecorder := TNesDataRecorder.Create(Surface.Content);
    Devices.DataRecorder.FreeNotification(Devices.FObserver);
    Devices.DataRecorder.Name := 'ScreenDataRecorder';
    Devices.DataRecorder.Parent := Surface.Content;
    Devices.DataRecorder.Align := TAlignLayout.Bottom;
    Devices.DataRecorder.OnAction := Devices.TapeAction;
    Devices.DataRecorder.OnChooseFile := Devices.ChooseTapeFile;
    Devices.DataRecorder.OnSaveAs := Devices.SaveTapeAs;
    Devices.DataRecorder.Visible := False;
    Devices.DataRecorder.Enabled := False;
  end;
end;

class function TNesInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
var
  Peripheral: INesPeripheralCore;
  Piano: INesMiraclePianoCore;
begin
  Result := inherited KeyPolicy(Context);
  Result.KeyboardActive := ((Context.Host.Core <> nil) and NesUsesSuborKeyboard(Context.Host.Core)) or
    (Supports(Context.Host.Core, INesPeripheralCore, Peripheral) and Peripheral.UsesFamicomKeyboard) or
    (Supports(Context.Host.Core, INesMiraclePianoCore, Piano) and Piano.UsesMiraclePiano);
  if Supports(Context.Host.Core, INesPeripheralCore, Peripheral) and Peripheral.UsesFcnsController then
    Result.ControlKeys := Result.ControlKeys + FCNS_HOST_KEYS;
end;

class function TNesInputHandler.ForwardKey(const Context: TInputRuntimeContext; Code: Word; Pressed: Boolean): Boolean;
begin
  Result := False;
  {$IFDEF MSWINDOWS}
  // Windows FMX reports generic Shift. HVC-007 has two separate contacts.
  var Peripheral: INesPeripheralCore;
  if (not Context.Host.Input.HasInputSource) and (Code = vkShift) and Supports(Context.Host.Core, INesPeripheralCore, Peripheral) and Peripheral.UsesFamicomKeyboard then
  begin
    Context.Host.Core.SetKeyState(vkLShift, Winapi.Windows.GetKeyState(vkLShift) < 0);
    Context.Host.Core.SetKeyState(vkRShift, Winapi.Windows.GetKeyState(vkRShift) < 0);
    Exit(True);
  end;
  {$ENDIF}
end;

class procedure TNesInputHandler.CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput);
const
  Mapping: array[TNesButton] of TEmulatorButton = (TEmulatorButton.A,
    TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right);
begin
  var Devices := NesInputState(Context);
  var Piano: INesMiraclePianoCore;
  if Supports(Context.Host.Core, INesMiraclePianoCore, Piano) and Piano.UsesMiraclePiano then
  begin
    if Devices.MiraclePiano <> nil then
      for var Button in Devices.MiraclePiano.Buttons do
        Include(Input.Buttons, Mapping[Button]);
    if Context.Host.Input.HasInputSource then
      for var Button := Low(TNesButton) to High(TNesButton) do
        if Context.Host.Input.IsActionPressed(PadAction(0, Mapping[Button])) then
          Include(Input.Buttons, Mapping[Button]);
  end;
end;

class procedure TNesInputHandler.UpdateInput(const Context: TInputRuntimeContext);
begin
  var Devices := NesInputState(Context);
  var Peripheral: INesPeripheralCore;
  if Supports(Context.Host.Core, INesPeripheralCore, Peripheral) then
  begin
    if Context.Host.Input.HasInputSource then
      Peripheral.SetGameinisInfrared(Context.Host.Input.IsActionPressed(ZapperTriggerAction));
    if NesUsesSuborKeyboard(Context.Host.Core) then
    begin
      var Keys := ReadSuborInput(Context.Host.Input);
      if Devices.SuborKeyboard <> nil then
        Keys := Keys + Devices.SuborKeyboard.Keys;
      Peripheral.SetSuborKeys(Keys);
    end;
    if Peripheral.UsesFamicomKeyboard then
    begin
      var Keys := ReadFamicomInput(Context.Host.Input);
      if Devices.FamicomKeyboard <> nil then
        Keys := Keys + Devices.FamicomKeyboard.Keys;
      Peripheral.SetFamicomKeys(Keys);
    end;
    if Peripheral.UsesPowerPad then
    begin
      var Buttons: TPowerPadButtons := [];
      if Devices.PowerPad <> nil then
        Buttons := Devices.PowerPad.Buttons;
      if Context.Host.Input.HasInputSource then
        for var i := 0 to 11 do
          if Context.Host.Input.IsActionPressed(PowerPadAction + i) then
            Include(Buttons, i + 1);
      Peripheral.SetPowerPadButtons(Buttons);
    end;
  end;

  var Piano: INesMiraclePianoCore;
  if Supports(Context.Host.Core, INesMiraclePianoCore, Piano) and Piano.UsesMiraclePiano then
  begin
    var Keys := ReadPianoInput(Context.Host.Input);
    if Devices.MiraclePiano <> nil then
      Keys := Keys + Devices.MiraclePiano.Keys;
    Piano.SetMiracleKeys(Keys);
  end;
end;

class procedure TNesInputHandler.UpdateFeedback(const Context: TInputRuntimeContext);
var
  Peripheral: INesPeripheralCore;
  Tape: INesTapeCore;
  Piano: INesMiraclePianoCore;
begin
  var Devices := NesInputState(Context);
  if (Context.Host.Core = nil) or (Context.Host.Activity.Phase = TPlatformSessionPhase.Failed) then
    Exit;

  var Senario: INesSenarioCore;
  var TopLine, BottomLine: string;
  if Supports(Context.Host.Core, INesSenarioCore, Senario) and Senario.GetSenarioLcd(TopLine, BottomLine) then
  begin
    if (Devices.SenarioLcd = nil) and (Context.Surface <> nil) then
    begin
      Devices.SenarioLcd := TFrameSenarioLcd.Create(Context.Surface.Content);
      Devices.SenarioLcd.FreeNotification(Devices.FObserver);
      Devices.SenarioLcd.Parent := Context.Surface.Content;
    end;
    if Devices.SenarioLcd <> nil then
    begin
      Devices.SenarioLcd.UpdateText(TopLine, BottomLine);
      Devices.SenarioLcd.Visible := True;
    end;
  end
  else if Devices.SenarioLcd <> nil then
  begin
    Devices.SenarioLcd.HideText;
    Devices.SenarioLcd.Visible := False;
  end;

  if (Devices.MiraclePiano <> nil) and Devices.MiraclePiano.Visible and Devices.MiraclePiano.Enabled and
    Supports(Context.Host.Core, INesMiraclePianoCore, Piano) then
    Devices.MiraclePiano.CoreKeys := Piano.GetMiracleKeys;
  if (Devices.DataRecorder <> nil) and Supports(Context.Host.Core, INesTapeCore, Tape) and Tape.UsesDataRecorder then
    Devices.DataRecorder.Progress := Tape.GetTapeProgress;
  if (Context.Gamepad <> nil) and Context.Gamepad.Visible and Context.Gamepad.Enabled then
    Context.Gamepad.CoreButtons := Context.Host.Core.GetInputState.Buttons;
  if Supports(Context.Host.Core, INesPeripheralCore, Peripheral) then
  begin
    if (Devices.SuborKeyboard <> nil) and Devices.SuborKeyboard.Visible and Devices.SuborKeyboard.Enabled then
    begin
      Devices.SuborKeyboard.CoreKeys := Peripheral.GetSuborKeys;
      Devices.SuborKeyboard.Indicators := Peripheral.GetSuborIndicators;
    end;
    if (Devices.FamicomKeyboard <> nil) and Devices.FamicomKeyboard.Visible and Devices.FamicomKeyboard.Enabled then
      Devices.FamicomKeyboard.CoreKeys := Peripheral.GetFamicomKeys;
    if (Devices.PowerPad <> nil) and Devices.PowerPad.Visible and Devices.PowerPad.Enabled then
      Devices.PowerPad.CoreButtons := Peripheral.GetPowerPadButtons;
  end;
end;

class procedure TNesInputHandler.PollInput(const Context: TInputRuntimeContext);
begin
  var Devices := NesInputState(Context);
  var Peripheral: INesPeripheralCore;
  if Supports(Context.Host.Core, INesPeripheralCore, Peripheral) then
  begin
    if Peripheral.Zapper.Enabled or Peripheral.Zapper.SerialMouse or Peripheral.Zapper.DrawingTablet then
    begin
      if not Context.Host.Video.TryPointerToFrame(Devices.ZapperPixel) then
        Devices.ZapperPixel := Point(-1, -1);
      Peripheral.SetZapperTrigger(Context.Host.Input.IsActionPressed(ZapperTriggerAction));
    end;
  end;
end;

class procedure TNesInputHandler.ScreenInputChanged(const Context: TInputRuntimeContext; Sender: TObject);
var
  Piano: INesMiraclePianoCore;
begin
  var Devices := NesInputState(Context);
  if Sender = Devices.MiraclePiano then
  begin
    if not Supports(Context.Host.Core, INesMiraclePianoCore, Piano) or not Piano.UsesMiraclePiano then
      Exit;

    Context.Host.Input.RequestInputUpdate(True);
  end
  else if (Sender = Devices.SuborKeyboard) or (Sender = Devices.FamicomKeyboard) or
    (Sender = Devices.PowerPad) then
    Context.Host.Input.RequestInputUpdate(False);
end;

class procedure TNesInputHandler.PointerButton(const Context: TInputRuntimeContext; X, Y: Single; Pressed: Boolean);
var
  Peripheral: INesPeripheralCore;
begin
  var Devices := NesInputState(Context);
  if Supports(Context.Host.Core, INesPeripheralCore, Peripheral) then
  begin
    if Peripheral.SetGameinisInfrared(Pressed) then
      Exit;
    if Pressed and not Context.Host.Video.TryLocalToFrame(PointF(X, Y), Devices.ZapperPixel) then
      Devices.ZapperPixel := Point(-1, -1);
    Peripheral.SetZapperTrigger(Pressed);
  end;
end;

class procedure TNesInputHandler.DoTapeAction(const Context: TInputRuntimeContext; Action: TTapeAction; const FileName: string);
begin
  var Devices := NesInputState(Context);
  var Tape: INesTapeCore;
  if not Supports(Context.Host.Core, INesTapeCore, Tape) then
    Exit;

  try
    Tape.TapeCommand(Action, FileName);
    if Devices.DataRecorder <> nil then
      Devices.DataRecorder.Progress := Tape.GetTapeProgress;
  except
    on E: Exception do
      Context.Host.ShowMessage(Translate('Cassette: ') + E.Message, True);
  end;
end;

class procedure TNesInputHandler.DoSelectTapeFile(const Context: TInputRuntimeContext; const FileName: string);
begin
  var Devices := NesInputState(Context);
  var Tape: INesTapeCore;
  if not Supports(Context.Host.Core, INesTapeCore, Tape) or not Tape.UsesDataRecorder then
    raise EInvalidOperation.Create(Translate('No data recorder connected'));

  Tape.TapeCommand(TapeSelectFile, FileName);
  if Devices.DataRecorder <> nil then
    Devices.DataRecorder.Progress := Tape.GetTapeProgress;
end;

class procedure TNesInputHandler.DoSaveTapeAs(const Context: TInputRuntimeContext);
begin
  var Tape: INesTapeCore;
  var Documents: IPlatformDocuments;
  if not Supports(Context.Host.Core, INesTapeCore, Tape) or not Tape.UsesDataRecorder or
    not Supports(Context.Host, IPlatformDocuments, Documents) then
    Exit;
  var Request := Default(TPlatformDocumentRequest);
  Request.Title := Translate('Save cassette as');
  Request.Filter := Translate('Cassette (*.tape)|*.tape');
  Request.Extension := '.tape';
  Request.SuggestedName := ExtractFileName(Tape.GetTapeProgress.FileName);
  var Host := Context.Host;
  try
    Documents.SaveDocument(Request,
      procedure(const FileName: string)
      begin
        Tape.TapeCommand(TapeSaveAs, FileName);
        {$IFNDEF ANDROID}
        var Runtime := Default(TInputRuntimeContext);
        Runtime.Host := Host;
        var Devices := NesInputState(Runtime, False);
        if (Devices <> nil) and (Devices.DataRecorder <> nil) then
          Devices.DataRecorder.Progress := Tape.GetTapeProgress;
        {$ENDIF}
      end);
  except
    on E: Exception do
      Host.ShowMessage(Translate('Cassette: ') + E.Message, True);
  end;
end;

class procedure TNesInputHandler.Command(const Context: TInputRuntimeContext; const Name: string; Code: Integer; const FileName: string);
begin
  if Name = 'tape.action' then
    DoTapeAction(Context, TTapeAction(Code), FileName)
  else if Name = 'tape.select' then
    DoSelectTapeFile(Context, FileName)
  else if Name = 'tape.saveas' then
    DoSaveTapeAs(Context)
  else
    inherited Command(Context, Name, Code, FileName);
end;

end.

