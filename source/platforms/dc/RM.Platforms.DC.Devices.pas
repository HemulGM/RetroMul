unit RM.Platforms.DC.Devices;

interface

uses
  FMX.Controls, RM.Settings.Devices;

type
  TDCSettingsDevices = class(TPlatformSettingsDevices)
  public
    class function Assignments(const Context: TSettingsDeviceContext): TArray<TSettingsDeviceBinding>; override;
  end;

implementation

uses
  RM.Platforms.DC.Runtime, Core.Platforms.DC.Adapter, Core.Emulation, RM.Input;

class function TDCSettingsDevices.Assignments(const Context: TSettingsDeviceContext): TArray<TSettingsDeviceBinding>;
const
  ButtonOrder: array[0..10] of TEmulatorButton = (
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.X, TEmulatorButton.Y,
    TEmulatorButton.Start, TEmulatorButton.Select, TEmulatorButton.Mode);
begin
  Result := nil;
  var Buttons := CoreButtons(Context.SystemId, Context.Device);
  for var Button in ButtonOrder do
    if Button in Buttons then
      Result := Result + [TSettingsDeviceBinding.Create(PadAction(Context.Port, Button),
        CoreButtonName(Context.SystemId, Button))];
  for var Extra := Low(TDCExtra) to High(TDCExtra) do
    Result := Result + [TSettingsDeviceBinding.Create(DCAction(Context.Port, Extra), DCExtraName(Extra))];
end;

end.
