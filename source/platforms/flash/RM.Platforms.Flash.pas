unit RM.Platforms.Flash;

interface

type
  TFlashPlatform = class
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.UITypes, Core.Emulation,
  Core.Platforms, Core.EmulatorRegistry, Core.Platforms.Flash.Adapter,
  Core.PlatformServices, RM.Input, RM.Input.Runtime, RM.Settings.Platform,
  RM.Window.Layout, RM.Session.Runtime, RM.Settings.Runtime,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Gamepad, RM.Settings.Catalog,
  FMXInput, RM.Input.Gamepads, RM.Platforms.Flash.Gamepads;

const
  PlatformIcon = '''
     M269.2,138.7c-22.5,27.5-35.8,61.8-48.7,95c-26.1,67.3-43.6,105.8-99.7,105.8V402c46.4,0,84.1-17.2,112-51.2
     c17.9-21.9,30.3-49.3,40.9-75.8h74.1v-62.5h-48.8c18.9-40.6,39.2-62.5,82.1-62.5V87.5C334.8,87.5,297.1,104.7,269.2,138.7
     ''';

type
  TFlashSettings = class(TSettingsPlatform)
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
  end;

  TFlashInputHandler = class(TPlatformInputHandler)
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
    class procedure CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput); override;
  end;

var
  Registered: Boolean;

function TFlashSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited;
  Result.Caption := 'Gamepad layout';
  Result.Description := 'On-screen buttons send keyboard input to the Flash game. PS1 L2 sends Q.';
  Result.Labels := ['NES', 'SEGA · 3 buttons', 'SEGA · 6 buttons', 'PS1', 'None'];
  Result.Values := [FlashPadNES, FlashPadSega3, FlashPadSega6, FlashPadPS1, 'none'];
  Result.Default := FlashPadNES;
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var B := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, B), Ord(B), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TFlashInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited;
  Result.KeyboardActive := True;
  Result.ForwardWithManager := True;
  Result.ReserveCaptureShortcuts := True;
  Result.ControlKeys := [vkF7, vkF8, vkF9, vkF10];
end;

class procedure TFlashInputHandler.CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput);
begin
  var Pad := Context.Gamepad;
  Input.Analog[0].LeftTrigger := 0;
  if (Pad <> nil) and (Pad.DeviceId = FlashPadPS1) and
    ((Pad.AuxiliaryButtons and (Cardinal(1) shl FlashPadL2Index)) <> 0) then
    Input.Analog[0].LeftTrigger := High(Byte);
end;

function Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.Signature(0, 'FWS') or Context.Signature(0, 'CWS') or Context.Signature(0, 'ZWS') then
    Result := ImageMatch(Context, 'FLASH',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TFlashCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end,
          False, 'flash');
end;

class procedure TFlashPlatform.RegisterPlatform;
begin
  if Registered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Software, 'flash', 'Adobe Flash (AS1/AS2)', 'Flash',
    'Adobe / Macromedia', 'Flash SWF ActionScript AVM1', 'flash', ['flash', 'swf'], ['.swf'], 'Flash', 'flash', 1);
  var Registration := TEmulationCoreRegistration.Create('FLASH', ['.swf']);
  Registration.Add(TCoreLoadStage.Image, 60, Recognize);
  RegisterEmulationCore(Registration);
  RegisterPlatformInputHandler('flash', TFlashInputHandler);
  RegisterSettingsPlatform('flash', TFlashSettings,
    'Open a local .swf file. ActionScript 1 and 2 use AVM1. ActionScript 3 uses the separate ' +
    'AVM2 implementation, whose support is limited. Compatibility depends on the Flash APIs ' +
    'and assets used by the game.');
  RegisterPlatformWindowLayout('flash', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('flash', TPlatformSessionHandler);
  RegisterPlatformSettingsHandler('flash', TPlatformSettingsHandler);
  var NESButtons: TEmulatorButtons := [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.Select, TEmulatorButton.Start];
  var Sega3Buttons := (NESButtons - [TEmulatorButton.Select]) + [TEmulatorButton.C];
  var Sega6Buttons := Sega3Buttons + [TEmulatorButton.X, TEmulatorButton.Y,
      TEmulatorButton.Z, TEmulatorButton.Mode];
  var PS1Buttons := Sega6Buttons + [TEmulatorButton.Select];
  var Definition := TPlatformInputDefinition.Create(NESButtons);
  Definition.Devices := [
      TInputDeviceVariant.Create(FlashPadSega3, Sega3Buttons),
      TInputDeviceVariant.Create(FlashPadSega6, Sega6Buttons),
      TInputDeviceVariant.Create(FlashPadPS1, PS1Buttons)];
  Definition.ButtonNames[TEmulatorButton.A] := 'Space';
  Definition.ButtonNames[TEmulatorButton.B] := 'X';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Shift';
  Definition.ButtonNames[TEmulatorButton.Start] := 'Enter';
  Definition.ButtonNames[TEmulatorButton.C] := 'Z';
  Definition.ButtonNames[TEmulatorButton.X] := 'A';
  Definition.ButtonNames[TEmulatorButton.Y] := 'S';
  Definition.ButtonNames[TEmulatorButton.Z] := 'D';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Esc';
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('flash', Definition);
  RegisterPlatformGamepads('flash', TFlashNESGamepad, [
      TGamepadDeviceVariant.Create(FlashPadSega3, TFlashSega3Gamepad),
      TGamepadDeviceVariant.Create(FlashPadSega6, TFlashSega6Gamepad),
      TGamepadDeviceVariant.Create(FlashPadPS1, TFlashPS1Gamepad)]);
  RegisterPlatformPresentation('flash', 'flash', PlatformIcon);
  var Services := Default(TPlatformServices);
  Services.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := True;
      Result.ExitKey := vkEscape;
    end;
  RegisterPlatformServices('flash', Services);
  Registered := True;
end;

end.

