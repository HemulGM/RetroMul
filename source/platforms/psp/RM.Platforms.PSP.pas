unit RM.Platforms.PSP;

interface

uses
  Core.EmulatorRegistry, RM.Input, System.SysUtils, FMXInput, System.IniFiles;

type
  TPSPPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Source(Context: TCoreLoadContext): TCoreMatch; static;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, RM.Settings.Catalog,
  RM.Settings.Platform, System.StrUtils, Core.Emulation, Core.Platforms,
  Core.Platforms.PSP.Adapter, Core.Platforms.PSP.Archive, PSP.Media,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.PSP.Gamepads,
  RM.Platforms.PSP.Settings, RM.Input.Runtime, RM.Session.Runtime,
  RM.Window.Layout, RM.Settings.Runtime, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices, RM.Platforms.PSP.Input,
  System.Classes;

const
  PlatformIcon =
 'M18,0 L78,0 C90,0 96,8 96,21 C96,34 90,42 78,42 L18,42 C6,42 0,34 0,21 C0,8 6,0 18,0 Z M24,5 ' +
    'L72,5 C73.1,5 74,5.9 74,7 L74,31 C74,32.1 73.1,33 72,33 L24,33 C22.9,33 22,32.1 22,31 L22,7 ' +
    'C22,5.9 22.9,5 24,5 Z M8.2,9 L13.8,9 L13.8,14.2 L19,14.2 L19,19.8 L13.8,19.8 L13.8,25 L8.2,25 ' +
    'L8.2,19.8 L3,19.8 L3,14.2 L8.2,14.2 Z M12,28 C14.21,28 16,29.79 16,32 C16,34.21 14.21,36 12,36 ' +
    'C9.79,36 8,34.21 8,32 C8,29.79 9.79,28 12,28 Z M79,16.8 C80.77,16.8 82.2,18.23 82.2,20 C82.2,21.77 ' +
    '80.77,23.2 79,23.2 C77.23,23.2 75.8,21.77 75.8,20 C75.8,18.23 77.23,16.8 79,16.8 Z M91,16.8 ' +
    'C92.77,16.8 94.2,18.23 94.2,20 C94.2,21.77 92.77,23.2 91,23.2 C89.23,23.2 87.8,21.77 87.8,20 ' +
    'C87.8,18.23 89.23,16.8 91,16.8 Z M85,10.8 C86.77,10.8 88.2,12.23 88.2,14 C88.2,15.77 86.77,17.2 ' +
    '85,17.2 C83.23,17.2 81.8,15.77 81.8,14 C81.8,12.23 83.23,10.8 85,10.8 Z M85,22.8 C86.77,22.8 ' +
    '88.2,24.23 88.2,26 C88.2,27.77 86.77,29.2 85,29.2 C83.23,29.2 81.8,27.77 81.8,26 C81.8,24.23 ' +
    '83.23,22.8 85,22.8 Z M25,36 L31,36 L31,39 L25,39 Z M33,36 L39,36 L39,39 L33,39 Z M41,36 L47,36 ' +
    'L47,39 L41,39 Z M58,36 L70,36 L70,39 L58,39 Z';

class function TPSPPlatform.Source(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Suitable := Context.HasExtension(['.pbp', '.elf', '.prx', '.cso']);
  if Context.HasExtension(['.elf']) then
  begin
    var Header := Context.Prefix(20);
    if (Length(Header) >= 20) and (Header[0] = $7F) and (Header[1] = Ord('E')) and
      (Header[2] = Ord('L')) and (Header[3] = Ord('F')) and (Header[18] = 42) and (Header[19] = 0) then
      Suitable := False;
  end;
  var RestorePosition := False;
  if Context.HasExtension(['.iso']) and TPSPDisc.Recognizes(Context.Stream) then
  begin
    var Saved := Context.Stream.Position;
    try
      try
        var Disc := TPSPDisc.Create(Context.Stream);
        try
          Suitable := Disc.IsPSP;
          RestorePosition := Suitable;
        finally
          Disc.Free;
        end;
      except
        on E: EPSPFormat do
          Suitable := False;
      end;
    finally
      Context.Stream.Position := Saved;
    end;
  end;
  if (Context.Archive <> nil) then
    Suitable := IsPSPArchive(Context.Archive);
  if Suitable then
    Result := TCoreMatch.Create('PSP',
      function: IEmulationCore
      begin
        var Saved := Context.Stream.Position;
        try
          Result := TPSPCoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName, Context.SourceName);
        finally
          if RestorePosition then
            Context.Stream.Position := Saved;
        end;
      end);
end;

class function TPSPPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if Context.Signature(0, #0'PBP') or
    ((Length(Bytes) >= 20) and Context.Signature(0, #$7F'ELF') and (Bytes[18] = 8) and (Bytes[19] = 0)) then
    Result := ImageMatch(Context, 'PSP',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TPSPCoreAdapter.Create(Input, Context.Storage, Context.RomName, Context.SourceName);
      end);
end;

class procedure TPSPPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'psp', 'PlayStation Portable (experimental)', 'PSP',
    'Sony', 'PSP PlayStation Portable Allegrex homebrew', 'psp', ['psp'],
    ['.iso', '.cso', '.pbp', '.elf', '.prx'],
    '', 'psp', 1, '', 61);
end;

class procedure TPSPPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('PSP', ['.pbp', '.elf', '.prx', '.cso']);
  Registration.Add(TCoreLoadStage.Source, 20, Source);
  Registration.Add(TCoreLoadStage.Header, 31, Header);
  // Library platform selection routes ISO/ZIP media through disc loaders.
  Registration.AddDiscPlatform('psp', Source);
  RegisterEmulationCore(Registration);
end;

class procedure TPSPPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TPSPConfig.Create('', nil);
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Keys[0, B] := C.Keys[B];
end;

class procedure TPSPPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), False);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
  AddStandardStick(Input, Port, False, [
      PSPStickActionOf(TPSPStickDirection.StickUp), PSPStickActionOf(TPSPStickDirection.StickDown),
      PSPStickActionOf(TPSPStickDirection.StickLeft), PSPStickActionOf(TPSPStickDirection.StickRight)]);
end;

class procedure TPSPPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
      TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.X, TEmulatorButton.Y,
    TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.C, TEmulatorButton.Z);
  Definition.ButtonNames[TEmulatorButton.A] := 'Cross';
  Definition.ButtonNames[TEmulatorButton.B] := 'Circle';
  Definition.ButtonNames[TEmulatorButton.C] := 'L';
  Definition.ButtonNames[TEmulatorButton.X] := 'Square';
  Definition.ButtonNames[TEmulatorButton.Y] := 'Triangle';
  Definition.ButtonNames[TEmulatorButton.Z] := 'R';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  Definition.FilterBinding :=
    procedure(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy)
    begin
      if (Binding.Action >= PSPStickAction) and (Binding.Action < PSPStickAction + 4) then
        Policy.SourceKey := 'Source1';
    end;
  RegisterPlatformInput('psp', Definition);
end;

class procedure TPSPPlatform.RegisterClient;
begin
  RegisterSettingsPlatform('psp', TPSPSettings,
    'The CPU renderer is the default. Experimental Vulkan LLE aims to match it using compute ' +
    'shaders at 480×272. Experimental Vulkan HLE uses the GPU graphics pipeline and supports ' +
    'higher internal resolution and optional texture scaling, with possible image differences. ' +
    'The settings show available renderers for the device. Stop and reopen the game after ' +
    'changing the renderer. JIT controls CPU execution separately.');
  RegisterPlatformSettingsDevices('psp', TPSPSettingsDevices);
  RegisterPlatformDeviceCallouts('psp', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('psp', TPSPControlsHelp);
  RegisterPlatformSettingsHandler('psp', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('psp', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('psp', TPlatformSessionHandler);
  RegisterPlatformInputHandler('psp', TPSPInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('psp', TGamepadPSP, []);
  RegisterPlatformPresentation('psp', 'psp', PlatformIcon);
end;

class procedure TPSPPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('psp', RAConsolePSP, ['.iso', '.cso'], True);
end;

end.

