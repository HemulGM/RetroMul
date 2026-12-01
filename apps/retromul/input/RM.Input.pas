unit RM.Input;

interface

uses
  System.SysUtils, System.Classes, System.IniFiles, System.UITypes, FMXInput,
  Core.Emulation, Core.InputConfig;

const
  // Historical encoding of logical buttons for players 5..12.
  ExtraPadAction = 1024;

type
  THostKeys = array[0..255] of Boolean;

  TPlatformInputKeyMap = array[0..11, TEmulatorButton] of Word;

  TInputButtonNames = array[TEmulatorButton] of string;

  TInputKeyMapLoader = reference to procedure(var Keys: TPlatformInputKeyMap);

  TInputBindingsSetup = reference to procedure(Input: TInputManager; Ini: TCustomIniFile);

  TInputGamepadPreset = reference to procedure(Input: TInputManager; Port: Integer);

  TInputBindingPolicy = record
    Enabled: Boolean;
    SourceKey: string;
  end;

  TInputBindingFilter = reference to procedure(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy);

  TInputDeviceVariant = record
    DeviceId: string;
    Buttons: TEmulatorButtons;
    class function Create(const DeviceId: string; const Buttons: TEmulatorButtons): TInputDeviceVariant; static;
  end;

  TPlatformInputDefinition = record
    Buttons: TEmulatorButtons;
    // Preserve the historical auto/pad* fallback without limiting explicit variants.
    PadDevicesOnly: Boolean;
    Devices: TArray<TInputDeviceVariant>;
    ButtonNames, LegacyKeyNames: TInputButtonNames;
    AssignmentButtonOrder: TArray<TEmulatorButton>;
    LegacyPorts: Integer;
    LegacySection: string;
    LegacyButtons: TEmulatorButtons;
    // Pad buttons read as travel (0..1) when bound to an axis. Digital
    // buttons and keys press them fully. Capture prefers the axis of a
    // controller trigger that also reports a digital button.
    AnalogButtons: TEmulatorButtons;
    // Existing profiles opt into shared historical codecs. New profiles are independent.
    UseSharedBindingRules: Boolean;
    SharedBindingOrder: Integer;
    SharedLegacyBindings: TInputBindingsSetup;
    SharedFilterBinding, FilterBinding: TInputBindingFilter;
    LoadLegacyKeys: TInputKeyMapLoader;
    // The owning platform contributes its full standard layout for one port.
    // Called only on first initialization or an explicit Controls reset.
    LoadGamepadPreset: TInputGamepadPreset;
    BeforeLegacyBindings, AfterLegacyBindings, AfterLoadBindings: TInputBindingsSetup;
    class function Create(const Buttons: TEmulatorButtons): TPlatformInputDefinition; static;
  end;

// Static platform registration. Definitions and device arrays are copied.
procedure RegisterPlatformInput(const PlatformId: string; const Definition: TPlatformInputDefinition);

function TryPlatformInput(const PlatformId: string; out Definition: TPlatformInputDefinition): Boolean;

procedure AddLegacyInputKey(Input: TInputManager; Action: Integer; Code: Word);
// Opt-in compatibility contributions registered by the owning platform modules.

procedure LoadSharedLegacyBindings(Input: TInputManager; Ini: TCustomIniFile);

function HidToHostKey(Code: Integer): Word;

function HostKeyToHid(Code: Word): Integer;

function PadAction(Port: Integer; Button: TEmulatorButton): Integer;

function IsAnalogInputAction(const SystemId: string; Action: Integer): Boolean;

// Rest positions of the current controller axes, as binding capture records
// them (NaN: deflected at the start, never chosen).
function AxisOrigins(Input: TInputManager): TArray<TInputValue>;

// The axis of DeviceId that has moved furthest from its origin, by at least
// MinimumTravel of its range, as a binding for Action.
function FindMovedAxis(const Origins, Values: TArray<TInputValue>; Action: Integer; const DeviceId: string; MinimumTravel: Single; out Binding: TInputBinding): Boolean;

// Generic axis travel, including calibrated trigger origins and digital fallback.
function ActionAmount(Input: TInputManager; const Bindings: TArray<TInputBinding>; const Values: TArray<TInputValue>; Action: Integer): Single;

function CoreButtons(const SystemId, Device: string): TEmulatorButtons;

function CoreButtonName(const SystemId: string; Button: TEmulatorButton): string;

function LoadInputBindings(Input: TInputManager; Ini: TCustomIniFile; const SystemId: string): Boolean;

procedure SaveInputBindings(Input: TInputManager; Ini: TCustomIniFile);

procedure FilterInputBindings(Input: TInputManager; Ini: TCustomIniFile; const SystemId: string = '');

function BindingCaption(Input: TInputManager; Action: Integer; const SystemId: string = ''): string;

// First available rumble controller bound to this player's pad buttons.
function RumbleDeviceId(Input: TInputManager; Port: Integer): string;

function ReadHostKeys(Input: TInputManager): THostKeys;

procedure MergeVirtualAnalogButtons(Input: TInputManager; const VirtualPad: TEmulatorInput; var Packet: TEmulatorInput);

function ReadPadInput(Input: TInputManager; const Ports: TCoreInputPorts): TEmulatorInput;

// Reads the aggregate mouse once, avoiding duplicate physical-device aliases.
procedure ReadRelativeMouse(Input: TInputManager; out DX, DY: Integer; out Buttons: Byte);

implementation

uses
  System.Generics.Collections, System.Generics.Defaults, Core.Platforms,
  System.Math, System.RegularExpressions, FMX.Types, RM.Input.Gamepads;

var
  PlatformInputs: TDictionary<string, TPlatformInputDefinition>;

class function TInputDeviceVariant.Create(const DeviceId: string; const Buttons: TEmulatorButtons): TInputDeviceVariant;
begin
  Result.DeviceId := DeviceId;
  Result.Buttons := Buttons;
end;

class function TPlatformInputDefinition.Create(const Buttons: TEmulatorButtons): TPlatformInputDefinition;
const
  Names: TInputButtonNames = ('↑', '↓', '←', '→', 'A', 'B', 'Select', 'Start', 'C', 'X', 'Y', 'Z', 'Mode');
  Keys: TInputButtonNames = ('Up', 'Down', 'Left', 'Right', 'A', 'B', 'Select', 'Start', 'C', 'X', 'Y', 'Z', 'Mode');
begin
  Result := Default(TPlatformInputDefinition);
  Result.Buttons := Buttons;
  Result.PadDevicesOnly := True;
  Result.ButtonNames := Names;
  Result.LegacyKeyNames := Keys;
  Result.LegacyButtons := Buttons;
  Result.LegacyPorts := 1;
  Result.LegacySection := 'Keys';
end;

procedure RegisterPlatformInput(const PlatformId: string; const Definition: TPlatformInputDefinition);
begin
  var Id := PlatformId.Trim.ToLower;
  if (Id = '') or (Definition.LegacyPorts < 0) or (Definition.LegacyPorts > 12) or
    ((Definition.LegacyPorts > 0) and (Definition.LegacySection = '')) then
    raise EArgumentException.Create('Invalid platform input: ' + PlatformId);
  if PlatformInputs.ContainsKey(Id) then
    raise EArgumentException.Create('Duplicate platform input: ' + Id);
  var Item := Definition;
  Item.Devices := Copy(Definition.Devices);
  Item.AssignmentButtonOrder := Copy(Definition.AssignmentButtonOrder);
  for var I := 0 to High(Item.Devices) do
  begin
    if Item.Devices[I].DeviceId = '' then
      raise EArgumentException.Create('Empty input device variant');
    for var J := 0 to I - 1 do
      if Item.Devices[J].DeviceId = Item.Devices[I].DeviceId then
        raise EArgumentException.Create('Duplicate input device variant: ' + Item.Devices[I].DeviceId);
  end;
  PlatformInputs.Add(Id, Item);
end;

function FindPlatformInput(const PlatformId: string; out Definition: TPlatformInputDefinition): Boolean;
begin
  Definition := Default(TPlatformInputDefinition);
  var Id := PlatformId.Trim.ToLower;
  Result := PlatformInputs.TryGetValue(Id, Definition);
  if not Result then
    Result := PlatformInputs.TryGetValue(TPlatformRegistry.CanonicalId(Id), Definition);
end;

function TryPlatformInput(const PlatformId: string; out Definition: TPlatformInputDefinition): Boolean;
begin
  Result := FindPlatformInput(PlatformId, Definition);
  if Result then
  begin
    Definition.Devices := Copy(Definition.Devices);
    Definition.AssignmentButtonOrder := Copy(Definition.AssignmentButtonOrder);
  end;
end;

procedure ReadRelativeMouse(Input: TInputManager; out DX, DY: Integer; out Buttons: Byte);
begin
  DX := 0;
  DY := 0;
  Buttons := 0;
  if Input = nil then
    Exit;
  for var V in Input.Values do
    if V.DeviceId = SystemMouseId then
      if V.Kind = TInputElementKind.RelativeAxis then
      begin
        if V.Code = MouseX then
          DX := Round(EnsureRange(V.Value, -32768.0, 32767.0));
        if V.Code = MouseY then
          DY := Round(EnsureRange(V.Value, -32768.0, 32767.0));
      end
      else if (V.Kind = TInputElementKind.Button) and (V.Code in [MouseLeft, MouseRight, MouseMiddle]) and (V.Value > 0.5) then
        Buttons := Buttons or (1 shl V.Code);
end;

function HidToHostKey(Code: Integer): Word;
const
  Keys: array[40..101] of Word = (vkReturn, vkEscape, vkBack, vkTab, vkSpace,
    vkMinus, vkEqual, vkLeftBracket, vkRightBracket, vkBackslash, 0, vkSemicolon,
    vkQuote, vkTilde, vkComma, vkPeriod, vkSlash, vkCapital,
    vkF1, vkF2, vkF3, vkF4, vkF5, vkF6, vkF7, vkF8, vkF9, vkF10, vkF11, vkF12,
    vkSnapshot, vkScroll, vkPause, vkInsert, vkHome, vkPrior, vkDelete, vkEnd,
    vkNext, vkRight, vkLeft, vkDown, vkUp, vkNumLock, vkDivide, vkMultiply,
    vkSubtract, vkAdd, vkReturn, vkNumpad1, vkNumpad2, vkNumpad3, vkNumpad4,
    vkNumpad5, vkNumpad6, vkNumpad7, vkNumpad8, vkNumpad9, vkNumpad0,
    vkDecimal, vkBackslash, vkApps);
begin
  Result := 0;
  if (Code >= 4) and (Code <= 29) then
    Exit(vkA + Code - 4);

  if (Code >= 30) and (Code <= 38) then
    Exit(vk1 + Code - 30);

  if Code = 39 then
    Exit(vk0);

  if (Code >= Low(Keys)) and (Code <= High(Keys)) then
    Exit(Keys[Code]);

  case Code of
    224:
      Result := vkLControl;
    225:
      Result := vkLShift;
    226:
      Result := vkLMenu;
    227:
      Result := vkLWin;
    228:
      Result := vkRControl;
    229:
      Result := vkRShift;
    230:
      Result := vkRMenu;
    231:
      Result := vkRWin;
  end;
end;

function HostKeyToHid(Code: Word): Integer;
begin
  case Code of
    vkShift:
      Exit(225);
    vkControl:
      Exit(224);
    vkMenu:
      Exit(226);
  end;

  for var i := 4 to 231 do
    if (Code <> 0) and (HidToHostKey(i) = Code) then
      Exit(i);

  Result := 0;
end;

function RumbleDeviceId(Input: TInputManager; Port: Integer): string;
begin
  Result := '';
  if Input = nil then
    Exit;

  var Devices := Input.Devices;
  for var Binding in Input.Bindings do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      if Binding.Action = PadAction(Port, Button) then
        for var Device in Devices do
          if (Device.Id = ResolveGamepadSource(Input, Binding.DeviceId)) and (Device.Kind = TInputDeviceKind.Controller) and Device.Available and
            Device.RumbleSupported then
            Exit(Device.Id);
end;

function PadAction(Port: Integer; Button: TEmulatorButton): Integer;
begin
  if Port < 4 then
    Result := Port * 32 + Ord(Button)
  else
    Result := ExtraPadAction + (Port - 4) * 32 + Ord(Button);
end;

function IsAnalogInputAction(const SystemId: string; Action: Integer): Boolean;
begin
  Result := False;
  var Definition: TPlatformInputDefinition;
  if (Action < 0) or not FindPlatformInput(SystemId, Definition) or (Definition.AnalogButtons = []) then
    Exit;
  var Base := Action;
  if Action >= ExtraPadAction then
    Base := Action - ExtraPadAction + 4 * 32;
  var Slot := Base mod 32;
  if (Base div 32 >= 12) or (Slot > Ord(High(TEmulatorButton))) then
    Exit;
  Result := TEmulatorButton(Slot) in Definition.AnalogButtons;
end;

function AxisOrigins(Input: TInputManager): TArray<TInputValue>;
begin
  Result := nil;
  if Input = nil then
    Exit;
  for var V in Input.Values do
    if V.Kind = TInputElementKind.Axis then
    begin
      // As FMXInput's capture: triggers rest at an end, sticks at the center.
      var Origin := V;
      Origin.Value := 0;
      if V.Value <= -0.9 then
        Origin.Value := -1
      else if V.Value >= 0.9 then
        Origin.Value := 1
      else if Abs(V.Value) > 0.25 then
        Origin.Value := NaN;
      Result := Result + [Origin];
    end;
end;

function FindMovedAxis(const Origins, Values: TArray<TInputValue>; Action: Integer; const DeviceId: string; MinimumTravel: Single; out Binding: TInputBinding): Boolean;
begin
  Result := False;
  var Best: Single := MinimumTravel;
  for var O in Origins do
  begin
    if (O.DeviceId <> DeviceId) or IsNan(O.Value) then
      Continue;
    for var V in Values do
      if (V.DeviceId = O.DeviceId) and (V.Kind = TInputElementKind.Axis) and (V.Code = O.Code) then
      begin
        var Direction := 1;
        if V.Value < O.Value then
          Direction := -1;
        var Range: Extended := 1.0 - O.Value * Direction;
        if Range <= 0 then
          Continue;
        var Travel: Extended := Abs(V.Value - O.Value) / Range;
        if Travel >= Best then
        begin
          Best := Travel;
          Binding := TInputBinding.Create(Action, V);
          Binding.AxisOrigin := O.Value;
          Binding.Direction := Direction;
          Result := True;
        end;
      end;
  end;
end;

type
  TActionTravel = record
    Amount: Single;
    Digital, Axis, Continuous, Relative: Boolean;
  end;

procedure AccumulateTravel(const B: TInputBinding; const V: TInputValue; var Travel: TActionTravel);
begin
  case B.Kind of
    TInputElementKind.Axis:
      begin
        Travel.Axis := True;
        Travel.Continuous := True;
        var Range := 1.0 - B.AxisOrigin * B.Direction;
        if Range > 0 then
          Travel.Amount := Max(Travel.Amount,
            EnsureRange((V.Value - B.AxisOrigin) * B.Direction / Range, 0.0, 1.0));
      end;
    TInputElementKind.RelativeAxis:
      begin
        Travel.Axis := True;
        if V.Value * B.Direction >= B.PressThreshold then
          Travel.Amount := 1;
      end;
    TInputElementKind.Hat:
      begin
        var Down := (Round(V.Value) >= 0) and
          ((Round(V.Value) = B.Direction) or (((B.Direction and 1) = 0) and
          (((Round(V.Value) + 1) mod 8 = B.Direction) or ((Round(V.Value) + 7) mod 8 = B.Direction))));
        Travel.Digital := Travel.Digital or Down;
        if Down then
          Travel.Amount := 1;
      end;
    TInputElementKind.Button:
      begin
        // Real device buttons retain their instantaneous travel too.
        Travel.Digital := Travel.Digital or (V.Value > 0.5);
        if V.Value > 0.5 then
          Travel.Amount := 1;
      end;
  else
    Travel.Digital := Travel.Digital or (V.Value > 0.5);
    Travel.Relative := Travel.Relative or (V.Value > 0.5);
  end;
end;

function ResolvedTravel(Input: TInputManager; Action: Integer; const Travel: TActionTravel): Single;
begin
  var Digital := Single(Ord(Travel.Digital));
  if Input is TGamepadInputManager then
    Digital := TGamepadInputManager(Input).DigitalAnalogAmount(Action, Travel.Digital);
  Result := Max(Travel.Amount, Digital);
end;

// Raw physical axes bypass interpolation. Only digital bindings get travel.
procedure ReadActionAmount(Input: TInputManager; const Bindings: TArray<TInputBinding>; const Values: TArray<TInputValue>; Action: Integer; out Amount: Single; out Digital, Axis: Boolean);
begin
  var Travel := Default(TActionTravel);
  for var B in Bindings do
    if B.Action = Action then
      for var V in Values do
        if (V.DeviceId = B.DeviceId) and (V.Kind = B.Kind) and (V.Code = B.Code) then
          AccumulateTravel(B, V, Travel);
  Digital := Travel.Digital;
  Axis := Travel.Axis;
  Amount := ResolvedTravel(Input, Action, Travel);
end;

function ActionAmount(Input: TInputManager; const Bindings: TArray<TInputBinding>; const Values: TArray<TInputValue>; Action: Integer): Single;
begin
  if Input = nil then
    Exit(0);
  if not Input.Enabled or Input.Capturing then
  begin
    if Input is TGamepadInputManager then
      TGamepadInputManager(Input).ResetAnalogRamps;
    Exit(0);
  end;
  var Digital, Axis: Boolean;
  ReadActionAmount(Input, Bindings, Values, Action, Result, Digital, Axis);
end;

procedure MergeVirtualAnalogButtons(Input: TInputManager; const VirtualPad: TEmulatorInput; var Packet: TEmulatorInput);
begin
  for var P := 0 to EmulatorMaxPlayers - 1 do
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    begin
      var Down := B in VirtualPad.PortButtons(P);
      var Amount := Single(Ord(Down));
      if Input is TGamepadInputManager then
        Amount := TGamepadInputManager(Input).DigitalAnalogAmount($20000 + P * 32 + Ord(B), Down);
      if not (B in Packet.AnalogButtons[P].Valid) then
        Packet.AnalogButtons[P].Values[B] := Round(Packet.ButtonAmount(P, B) * 255);
      Include(Packet.AnalogButtons[P].Valid, B);
      if Down then
      begin
        Include(Packet.AnalogButtons[P].Digital, B);
        Include(Packet.RelativeButtons[P], B);
      end;
      Packet.AnalogButtons[P].Values[B] := Max(Packet.AnalogButtons[P].Values[B], Round(Amount * 255));
    end;
end;

function CoreButtons(const SystemId, Device: string): TEmulatorButtons;
begin
  Result := [];
  var Definition: TPlatformInputDefinition;
  if not FindPlatformInput(SystemId, Definition) then
    Exit;
  for var Variant in Definition.Devices do
    if Variant.DeviceId = Device then
      Exit(Variant.Buttons);
  if Definition.PadDevicesOnly and (Device <> 'auto') and not Device.StartsWith('pad') then
    Exit;
  Result := Definition.Buttons;
end;

function CoreButtonName(const SystemId: string; Button: TEmulatorButton): string;
begin
  var Definition: TPlatformInputDefinition;
  if not FindPlatformInput(SystemId, Definition) then
    Definition := TPlatformInputDefinition.Create([]);
  Result := Definition.ButtonNames[Button];
end;

procedure WriteInputBindings(Input: TInputManager; Ini: TCustomIniFile);
begin
  var Stream := TMemoryStream.Create;
  try
    Input.SaveBindings(Stream);
    var Bytes: TBytes;
    SetLength(Bytes, Stream.Size);
    Stream.Position := 0;
    if Length(Bytes) > 0 then
      Stream.ReadBuffer(Bytes[0], Length(Bytes));
    Ini.WriteString('FMXInput', 'Bindings', TEncoding.UTF8.GetString(Bytes));
  finally
    Stream.Free;
  end;
end;

procedure SaveInputBindings(Input: TInputManager; Ini: TCustomIniFile);
begin
  WriteInputBindings(Input, Ini);
  Ini.WriteInteger('FMXInput', 'PeripheralVersion', 1);
end;

function LegacyBluetoothModel(const Id: string): string;
begin
  var Match := TRegEx.Match(Id,
    '^linux:physical:/sys/devices/virtual/misc/uhid/0005:([0-9A-F]{4}:[0-9A-F]{4})\.[0-9A-F]+:controller$',
    [roIgnoreCase]);
  Result := '';
  if Match.Success then
    Result := Match.Groups[1].Value.ToUpperInvariant;
end;

function MigrateBluetoothInputIds(Input: TInputManager; Ini: TCustomIniFile): Boolean;
const
  BluetoothPrefix = 'linux:physical:bt:';
  LegacyPrefix = 'linux:physical:/sys/devices/virtual/misc/uhid/0005:';
begin
  Result := False;
  var Bindings := Input.Bindings;
  var Sources := TStringList.Create;
  var ExistingIds := TDictionary<string, string>.Create;
  var Replacements := TDictionary<string, string>.Create;
  try
    Ini.ReadSectionValues('Ports', Sources);
    for var I := 0 to Sources.Count - 1 do
      if Sources.Names[I].StartsWith('Source', True) then
        ExistingIds.TryAdd(Sources.ValueFromIndex[I], '');
    for var Binding in Bindings do
      ExistingIds.TryAdd(Binding.DeviceId, '');

    var HasLegacy := False;
    for var Id in ExistingIds.Keys.ToArray do
      if Id.StartsWith(LegacyPrefix, True) then
      begin
        var Model := LegacyBluetoothModel(Id);
        ExistingIds[Id] := Model;
        HasLegacy := HasLegacy or (Model <> '');
      end;
    if not HasLegacy then
      Exit;

    Input.Refresh;
    var Devices := Input.Devices;
    for var Saved in ExistingIds do
    begin
      if Saved.Value = '' then
        Continue;
      // Two old IDs for this model could belong to separate controllers.
      var SavedCount := 0;
      for var Model in ExistingIds.Values do
        if Model = Saved.Value then
          Inc(SavedCount);
      if SavedCount <> 1 then
        Continue;

      var StablePrefix := BluetoothPrefix + Saved.Value + ':';
      var Candidate := '';
      var Matches := 0;
      for var Device in Devices do
        if Device.Id.StartsWith(StablePrefix) then
        begin
          Inc(Matches);
          if Device.Available then
            Candidate := Device.Id;
        end
        else if Device.Id.StartsWith(LegacyPrefix + Saved.Value + '.', True) then
          Inc(Matches);
      if (Matches = 1) and (Candidate <> '') and not ExistingIds.ContainsKey(Candidate) then
        Replacements.Add(Saved.Key, Candidate);
    end;

    if Replacements.Count = 0 then
      Exit;
    var BindingsChanged := False;
    for var I := 0 to High(Bindings) do
    begin
      var StableId: string;
      if Replacements.TryGetValue(Bindings[I].DeviceId, StableId) then
      begin
        Bindings[I].DeviceId := StableId;
        BindingsChanged := True;
      end;
    end;
    if BindingsChanged then
    begin
      Input.ClearBindings;
      for var Binding in Bindings do
        Input.AddBinding(Binding);
      WriteInputBindings(Input, Ini);
    end;
    for var I := 0 to Sources.Count - 1 do
      if Sources.Names[I].StartsWith('Source', True) then
      begin
        var StableId: string;
        if Replacements.TryGetValue(Sources.ValueFromIndex[I], StableId) then
          Ini.WriteString('Ports', Sources.Names[I], StableId);
      end;
    Result := True;
  finally
    Replacements.Free;
    ExistingIds.Free;
    Sources.Free;
  end;
end;

procedure AddLegacyInputKey(Input: TInputManager; Action: Integer; Code: Word);
begin
  var Hid := HostKeyToHid(Code);
  if Hid <> 0 then
    Input.AddBinding(TInputBinding.Create(Action,
        TInputValue.Create(SystemKeyboardId, TInputElementKind.Key, Hid, 1)));
end;

function LoadInputBindings(Input: TInputManager; Ini: TCustomIniFile; const SystemId: string): Boolean;
begin
  Input.CancelCapture;
  Input.ClearBindings;
  if Input is TGamepadInputManager then
    TGamepadInputManager(Input).LoadAnalogSettings(Ini);
  var Definition: TPlatformInputDefinition;
  var Registered := FindPlatformInput(SystemId, Definition);
  var JSON := Ini.ReadString('FMXInput', 'Bindings', '');
  if JSON <> '' then
  begin
    var Stream := TStringStream.Create(JSON, TEncoding.UTF8);
    try
      Input.LoadBindings(Stream);
    finally
      Stream.Free;
    end;
  end;
  Result := MigrateBluetoothInputIds(Input, Ini);
  if (JSON = '') and Registered then
  begin
    var Keys := Default(TPlatformInputKeyMap);
    if Assigned(Definition.LoadLegacyKeys) then
      Definition.LoadLegacyKeys(Keys);
    if Assigned(Definition.BeforeLegacyBindings) then
      Definition.BeforeLegacyBindings(Input, Ini);
    for var Port := 0 to Definition.LegacyPorts - 1 do
      for var B in Definition.LegacyButtons do
      begin
        var Section := Definition.LegacySection;
        if Port > 0 then
          Section := Section + IntToStr(Port + 1);
        AddLegacyInputKey(Input, PadAction(Port, B),
          ReadEmulatorKey(Ini, Section, Definition.LegacyKeyNames[B], Keys[Port, B]));
      end;
    if Assigned(Definition.AfterLegacyBindings) then
      Definition.AfterLegacyBindings(Input, Ini);
    if Assigned(Definition.LoadGamepadPreset) then
      for var Port := 0 to Definition.LegacyPorts - 1 do
        Definition.LoadGamepadPreset(Input, Port);
  end;
  if Registered and Assigned(Definition.AfterLoadBindings) then
    Definition.AfterLoadBindings(Input, Ini);
end;

// The element of the action's first binding.
function PlainBindingCaption(Input: TInputManager; Action: Integer): string;
begin
  Result := Translate('Unassigned');
  if Input = nil then
    Exit;

  for var B in Input.Bindings do
    if B.Action = Action then
    begin
      if IsStandardGamepadId(B.DeviceId) then
      begin
        var Port := StandardGamepadPort(B.DeviceId);
        if Port >= 0 then
          Exit(Format('%s %d · %s', [Translate('Gamepad'), Port + 1, StandardGamepadCaption(B)]));
        Exit(Translate('Gamepad') + ' · ' + StandardGamepadCaption(B));
      end;
      if B.Kind = TInputElementKind.Key then
        Exit(InputKeyName(B.Code));

      if B.DeviceId = SystemMouseId then
        Exit(Translate(MouseElementName(B.Kind, B.Code)));

      Result := Format('%s %d', [Translate('Button'), B.Code + 1]);
      if B.Kind = TInputElementKind.Axis then
        Result := Format(Translate('Axis %d (%d)'), [B.Code, B.Direction]);
      if B.Kind = TInputElementKind.Hat then
        Result := Format('D-pad %d', [B.Direction]);
      for var D in Input.Devices do
        if D.Id = B.DeviceId then
          for var E in D.Elements do
            if (E.Kind = B.Kind) and (E.Code = B.Code) then
              Exit(E.Name);
      Exit;
    end;
end;

function BindingCaption(Input: TInputManager; Action: Integer; const SystemId: string): string;
begin
  Result := PlainBindingCaption(Input, Action);
  if Input <> nil then
    for var B in Input.Bindings do
      if B.Action = Action then
      begin
        if IsStandardGamepadId(B.DeviceId) then
          Break;
        // The first legacy keyboard binding remains visible. Add one concise
        // standard mapping; redundant hat/button/axis alternatives stay hidden.
        for var Standard in Input.Bindings do
          if (Standard.Action = Action) and IsStandardGamepadId(Standard.DeviceId) then
          begin
            Result := Result + ' / ' + StandardGamepadCaption(Standard);
            Break;
          end;
        Break;
      end;
  if (Input = nil) or not IsAnalogInputAction(SystemId, Action) then
    Exit;

  // An analog action bound to an axis reads its travel.
  for var B in Input.Bindings do
    if B.Action = Action then
    begin
      if B.Kind = TInputElementKind.Axis then
        Result := Result + ' · ' + Translate('Analog');
      Exit;
    end;
end;

function ReadHostKeys(Input: TInputManager): THostKeys;
begin
  FillChar(Result, SizeOf(Result), 0);
  for var V in Input.Values do
    if (V.Kind = TInputElementKind.Key) and (V.Value > 0.5) then
    begin
      var K := HidToHostKey(V.Code);
      if (K > 0) and (K <= High(Result)) then
        Result[K] := True;
    end;
  Result[vkShift] := Result[vkLShift] or Result[vkRShift];
  Result[vkControl] := Result[vkLControl] or Result[vkRControl];
  Result[vkMenu] := Result[vkLMenu] or Result[vkRMenu];
end;

function OrderedSharedInputs: TArray<string>;
begin
  Result := PlatformInputs.Keys.ToArray;
  TArray.Sort<string>(Result, TComparer<string>.Construct(
    function(const A, B: string): Integer
    begin
      Result := CompareValue(PlatformInputs[A].SharedBindingOrder, PlatformInputs[B].SharedBindingOrder);
      if Result = 0 then
        Result := CompareStr(A, B);
    end));
end;

procedure LoadSharedLegacyBindings(Input: TInputManager; Ini: TCustomIniFile);
begin
  for var Id in OrderedSharedInputs do
  begin
    var Definition := PlatformInputs[Id];
    if Assigned(Definition.SharedLegacyBindings) then
      Definition.SharedLegacyBindings(Input, Ini);
  end;
end;

procedure FilterInputBindings(Input: TInputManager; Ini: TCustomIniFile; const SystemId: string);
begin
  var Definition: TPlatformInputDefinition;
  var Registered := FindPlatformInput(SystemId, Definition);
  var Rules := OrderedSharedInputs;
  var Bindings := Input.Bindings;
  Input.ClearBindings;
  for var Binding in Bindings do
  begin
    var Policy := Default(TInputBindingPolicy);
    Policy.Enabled := True;
    var Port := Binding.Action div 32;
    if Binding.Action >= ExtraPadAction then
      Port := 4 + (Binding.Action - ExtraPadAction) div 32;
    if StandardGamepadPort(Binding.DeviceId) >= 0 then
      Port := StandardGamepadPort(Binding.DeviceId);
    if (Port >= 0) and (Port < 12) then
      Policy.SourceKey := 'Source' + IntToStr(Port + 1);
    if not Registered or Definition.UseSharedBindingRules then
      for var Id in Rules do
      begin
        var Shared := PlatformInputs[Id];
        if Assigned(Shared.SharedFilterBinding) then
          Shared.SharedFilterBinding(Binding, Ini, Policy);
      end;
    if Registered and Assigned(Definition.FilterBinding) then
      Definition.FilterBinding(Binding, Ini, Policy);
    if not Policy.Enabled then
      Continue;
    var Source := '';
    if Policy.SourceKey <> '' then
      Source := Ini.ReadString('Ports', Policy.SourceKey, '');
    if (Source <> '') and (StandardGamepadPort(Binding.DeviceId) >= 0) then
    begin
      // A chosen physical source gets its own normalized stream, independently
      // of its current player slot. Keyboard/mouse selection excludes gamepads.
      if (Source = SystemKeyboardId) or (Source = SystemMouseId) then
        Continue;
      var Selected := Binding;
      Selected.DeviceId := StandardGamepadSource(Source);
      Input.AddBinding(Selected);
    end
    else if (Source = '') or (Source = Binding.DeviceId) or
      (IsStandardGamepadId(Binding.DeviceId) and (Binding.DeviceId = StandardGamepadSource(Source))) then
      Input.AddBinding(Binding);
  end;
end;

function ReadPadInput(Input: TInputManager; const Ports: TCoreInputPorts): TEmulatorInput;
begin
  Result := Default(TEmulatorInput);
  if Input is TGamepadInputManager then
    Result.SteeringAutoCenter := TGamepadInputManager(Input).SteeringAutoCenter;
  if Input = nil then
    Exit;
  if not Input.Enabled or Input.Capturing then
  begin
    if Input is TGamepadInputManager then
      TGamepadInputManager(Input).ResetAnalogRamps;
    Exit;
  end;
  var Bindings := Input.Bindings;
  var Values := Input.Values;
  var Raw := TDictionary<Integer, TActionTravel>.Create;
  try
    // Runs on every host input poll for every binding and every published
    // value (a desktop keyboard alone publishes all of its keys). Index the
    // array instead of copying each record, and compare the integer fields
    // before the device id string.
    for var B in Bindings do
      for var I := 0 to High(Values) do
        if (Values[I].Code = B.Code) and (Values[I].Kind = B.Kind) and (Values[I].DeviceId = B.DeviceId) then
        begin
          var Travel: TActionTravel;
          if not Raw.TryGetValue(B.Action, Travel) then
            Travel := Default(TActionTravel);
          AccumulateTravel(B, Values[I], Travel);
          Raw.AddOrSetValue(B.Action, Travel);
        end;
    var Pads: array[0..EmulatorMaxPlayers - 1] of TEmulatorButtons;
    for var P := 0 to High(Ports.Devices) do
    begin
      Pads[P] := [];
      for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
      begin
        var Action := PadAction(P, B);
        var Travel: TActionTravel;
        if not Raw.TryGetValue(Action, Travel) then
          Travel := Default(TActionTravel);
        Include(Result.AnalogButtons[P].Valid, B);
        if Ports.Devices[P] = 'none' then
        begin
          if Input is TGamepadInputManager then
            TGamepadInputManager(Input).DigitalAnalogAmount(Action, False);
          Continue;
        end;
        var Amount := ResolvedTravel(Input, Action, Travel);
        Result.AnalogButtons[P].Values[B] := Round(Amount * 255);
        if Travel.Digital then
          Include(Result.AnalogButtons[P].Digital, B);
        if Travel.Relative then
          Include(Result.RelativeButtons[P], B);
        if Travel.Axis then
          Include(Result.AnalogButtons[P].Axes, B);
        if ((Ports.Devices[P] = 'auto') or Ports.Devices[P].StartsWith('pad')) and Input.IsPressed(Action) then
          Include(Pads[P], B);
        if (Ports.Devices[P] <> 'pad-analog') or not Travel.Continuous then
          Continue;
        var Magnitude := Round(Travel.Amount * 32767);
        case B of
          TEmulatorButton.Left:
            Dec(Result.Analog[P].X, Magnitude);
          TEmulatorButton.Right:
            Inc(Result.Analog[P].X, Magnitude);
          TEmulatorButton.Up:
            Dec(Result.Analog[P].Y, Magnitude);
          TEmulatorButton.Down:
            Inc(Result.Analog[P].Y, Magnitude);
          TEmulatorButton.Select:
            Result.Analog[P].LeftTrigger := Round(Travel.Amount * 255);
          TEmulatorButton.Mode:
            Result.Analog[P].RightTrigger := Round(Travel.Amount * 255);
        end;
        if B in [TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.Up,
            TEmulatorButton.Down, TEmulatorButton.Select, TEmulatorButton.Mode] then
          Result.Analog[P].Valid := True;
      end;
    end;
    Result.Buttons := Pads[0];
    Result.Buttons2 := Pads[1];
    Result.Buttons3 := Pads[2];
    Result.Buttons4 := Pads[3];
    Result.Buttons5 := Pads[4];
    Result.Buttons6 := Pads[5];
    Result.Buttons7 := Pads[6];
    Result.Buttons8 := Pads[7];
    Result.Buttons9 := Pads[8];
    Result.Buttons10 := Pads[9];
    Result.Buttons11 := Pads[10];
    Result.Buttons12 := Pads[11];
  finally
    Raw.Free;
  end;
end;

initialization
  PlatformInputs := TDictionary<string, TPlatformInputDefinition>.Create(TIStringComparer.Ordinal);

finalization
  PlatformInputs.Free;

end.

