unit RM.Platforms.Atomiswave;

interface

uses
  Core.EmulatorRegistry;

type
  TAtomiswavePlatform = class
  private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  Core.PlatformServices, Atomiswave.Cartridge, RA.Console, Core.Emulation,
  Core.Platforms, Core.Snapshots, FMX.Types, HW.JIT,
  Core.Platforms.Atomiswave.Adapter, RM.Platforms.Presentation,
  RM.Settings.Catalog, RM.Settings.Platform, RM.Settings.Builder,
  RM.Platforms.DC.Arcade;

const
  // Front panel, cartridge slot and vents of the Atomiswave main unit.
  PlatformIcon =
 'M5,0 L91,0 L96,6 L96,65 L90,70 L6,70 L0,65 L0,6 Z ' +
    'M7,6 L7,46 L89,46 L89,6 Z M12,11 L84,11 L84,41 L12,41 Z ' +
    'M19,17 L19,25 L77,25 L77,17 Z M20,31 L20,35 L44,35 L44,31 Z ' +
    'M52,31 L52,35 L58,35 L58,31 Z M62,31 L62,35 L68,35 L68,31 Z ' +
    'M72,31 L72,35 L78,35 L78,31 Z M8,53 L8,63 L35,63 L35,53 Z ' +
    'M40,53 L40,63 L57,63 L57,53 Z M69,53 L69,63 L78,63 L78,53 Z ' +
    'M82,53 L82,63 L89,63 L89,53 Z';

type
  TAtomiswaveSettings = class(TSettingsPlatform)
  public
    procedure Configuration(Context: TSettingsPageBuilder); override;
  end;

procedure TAtomiswaveSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupAtomiswave', 'Sammy Atomiswave');
  AddDCArcadeMode(Context, 'RowAtomiswaveCoreMode');
  var Bios := Context.AddPath('RowAtomiswaveBios', 'Atomiswave BIOS archive',
    'Leave empty to use the built-in BIOS. To override it, select awbios.zip with bios1.ic23 or bios0.ic23.',
    'Atomiswave', 'BiosPath', '', False);
  Bios.ApplyMode := TSettingsApplyMode.OnNextLoad;
  if JitSupported then
    Context.AddChoice('RowAtomiswaveExecution', 'CPU (SH-4)',
      'Use the recompiler for speed or the interpreter for compatibility.',
      'Emulation', 'Execution', SettingChoices([Translate('Recompiler (JIT)'), Translate('Interpreter')],
        ['jit', 'interpreter']), 'jit', True);
end;

class function TAtomiswavePlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.ArchiveEntry or (Context.Archive = nil) then
    Exit;
  var Name := TAtomiswaveCartridge.Identify(Context.Archive);
  if Name = '' then
    Exit;
  Result := TCoreMatch.Create('Atomiswave',
    function: IEmulationCore
    begin
      Result := TAtomiswaveCoreAdapter.Create(Name, Context.Archive, Context.EffectiveStorage);
    end);
  Result.Format.SystemId := 'atomiswave';
  Result.AchievementSetName := Name;
end;

class procedure TAtomiswavePlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, 'atomiswave', 'Sammy Atomiswave', 'Atomiswave',
    'Sammy', 'Sammy Atomiswave Sega AW SH-4 arcade', 'atomiswave', ['atomiswave', 'awave'],
    [], 'Atomiswave', 'atomiswave', 4, '', 53);
  var Registration := TEmulationCoreRegistration.Create('Atomiswave', []);
  Registration.Add(TCoreLoadStage.Source, 15, Recognize);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy('atomiswave', TSnapshotPolicy.Create(1));
  RegisterSettingsPlatform('atomiswave', TAtomiswaveSettings,
    'Open a complete Atomiswave cartridge archive (ZIP, 7z or RAR). The BIOS is built in. Insert a coin and press Start.');
  RegisterDCArcadeControls('atomiswave', 4);
  RegisterPlatformPresentation('atomiswave', 'atomiswave', PlatformIcon);
  var Services := Default(TPlatformServices);
  Services.CompanionArchives := TArray<string>.Create('awbios');
  RegisterPlatformServices('atomiswave', Services);
  RegisterPlatformAchievementMedia('atomiswave', RAConsoleArcade, ['.zip', '.7z', '.rar']);
  FRegistered := True;
end;

end.

