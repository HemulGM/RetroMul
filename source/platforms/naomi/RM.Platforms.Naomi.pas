unit RM.Platforms.Naomi;

interface

uses
  Core.EmulatorRegistry;

type
  TNaomiPlatform = class
  private
    class var
      FRegistered: Boolean;
    class function RecognizeImage(Context: TCoreLoadContext): TCoreMatch; static;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  Core.PlatformServices, DC.Disc, Naomi.DIMM, Naomi.Layout, RA.Console,
  System.Classes, Core.Emulation, Core.Platforms, Core.Snapshots, Naomi.Media,
  System.SysUtils, FMX.Types, HW.JIT, Core.Platforms.Naomi.Adapter,
  RM.Platforms.Presentation, RM.Settings.Catalog, RM.Settings.Platform,
  RM.Settings.Builder, RM.Platforms.DC.Arcade;

const
  PlatformIcon =
 'M6,0 L90,0 L96,7 L96,70 L0,70 L0,7 Z M10,7 L86,7 C87.66,7 89,8.34 89,10 L89,43 C89,44.66 87.66,46 ' +
    '86,46 L10,46 C8.34,46 7,44.66 7,43 L7,10 C7,8.34 8.34,7 10,7 Z M14,12 L82,12 C83.1,12 84,12.9 ' +
    '84,14 L84,39 C84,40.1 83.1,41 82,41 L14,41 C12.9,41 12,40.1 12,39 L12,14 C12,12.9 12.9,12 14,12 ' +
    'Z M18,17 L47,17 L47,22 L18,22 Z M18,26 L43,26 L43,28.3 L18,28.3 Z M18,30 L43,30 L43,32.3 L18,32.3 ' +
    'Z M18,34 L43,34 L43,36.3 L18,36.3 Z M68,14.5 C74.63,14.5 80,19.87 80,26.5 C80,33.13 74.63,38.5 ' +
    '68,38.5 C61.37,38.5 56,33.13 56,26.5 C56,19.87 61.37,14.5 68,14.5 Z M66,24.5 C60,23.5 60,19.5 ' +
    '66,17.5 C70,16.5 72,18.5 69,23.5 Z M70,24.5 C71,18.5 75,18.5 77,24.5 C78,28.5 76,30.5 71,27.5 ' +
    'Z M70,28.5 C76,29.5 76,33.5 70,35.5 C66,36.5 64,34.5 67,29.5 Z M66,28.5 C65,34.5 61,34.5 59,28.5 ' +
    'C58,24.5 60,22.5 65,25.5 Z M5,51 L91,51 L91,54.5 L5,54.5 Z M7,59 L29,59 L29,65 L7,65 Z M34,59 ' +
    'L49,59 L49,65 L34,65 Z M65,59 L71,59 L71,65 L65,65 Z M74,59 L80,59 L80,65 L74,65 Z M83,59 L89,59 ' +
    'L89,65 L83,65 Z';

type
  TNaomiSettings = class(TSettingsPlatform)
  public
    procedure Configuration(Context: TSettingsPageBuilder); override;
  end;

procedure TNaomiSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupNaomi', 'Sega NAOMI');
  AddDCArcadeMode(Context, 'RowNaomiCoreMode');
  var Bios := Context.AddPath('RowNaomiBios', 'NAOMI BIOS archive',
    'Leave empty to use naomi.zip beside the game. The Japanese BIOS epr-21576h.ic27 is required.',
    'Naomi', 'BiosPath', '', False);
  Bios.ApplyMode := TSettingsApplyMode.OnNextLoad;
  if JitSupported then
    Context.AddChoice('RowNaomiExecution', 'CPU (SH-4)',
      'Use the recompiler for speed or the interpreter for compatibility.',
      'Emulation', 'Execution', SettingChoices([Translate('Recompiler (JIT)'), Translate('Interpreter')],
        ['jit', 'interpreter']), 'jit', True);
end;

class function TNaomiPlatform.RecognizeImage(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Index: Integer;
  var Game: TNaomiSet;
  var Layout: TNaomiLayout;
  if not Context.ArchiveEntry and TNaomiLayout.Identify(Context.EffectiveStorage, Context.RomName,
    Context.SourceName, Context.Archive, Context.Stream, Layout) then
  begin
    Game := Default(TNaomiSet);
    Game.Name := Layout.Name;
    Game.Layout := Layout;
    Index := -1;
  end
  else if not TNaomiSet.IdentifyRaw(Context.Archive, Context.SourceName, Context.Stream, Game, Index) then
    Exit;
  Result := TCoreMatch.Create('Naomi',
    function: IEmulationCore
    begin
      var Input := Context.Stream;
      if Index >= 0 then
        Input := Context.Archive.OpenRead(Index);
      try
        Result := TNaomiCoreAdapter.Create(Game, nil, Context.EffectiveStorage, Context.RomName, Input);
      finally
        if Index >= 0 then
          Input.Free;
      end;
    end);
  Result.Format.SystemId := 'naomi';
  Result.AchievementSetName := Game.Name;
end;

class function TNaomiPlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.ArchiveEntry then
    Exit;
  var Source := Context.SourceName;
  if (Context.Archive = nil) and not Context.HasExtension(['.pic', '.data']) then
  begin
    var Product: string;
    if not Context.HasExtension(['.chd', '.gdi']) or not Context.Disc.HighDensity or
      not ReadSegaDiscID(Context.Disc, Product) then
      Exit;
    Source := Product + '.chd';
  end;
  var Game: TNaomiSet;
  if not TNaomiSet.Identify(Context.Archive, Source, Game, Context.EffectiveStorage) then
    Exit;
  Result := TCoreMatch.Create('Naomi',
    function: IEmulationCore
    begin
      Result := TNaomiCoreAdapter.Create(Game, Context.Archive, Context.EffectiveStorage, Context.RomName);
    end);
  Result.Format.SystemId := 'naomi';
  Result.AchievementSetName := Game.Name;
end;

class procedure TNaomiPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, 'naomi', 'Sega NAOMI', 'NAOMI',
    'Sega', 'Sega NAOMI GD-ROM SH-4 arcade', 'naomi', ['naomi', 'seganaomi'],
    ['.chd', '.gdi', '.pic', '.data', '.dat', '.bin', '.rom', '.raw', '.dimm', '.lst', '.ic22', '.ic11', '.2f'], 'Naomi', 'naomi', 2, '', 56);
  var Registration := TEmulationCoreRegistration.Create('Naomi', ['.dat']);
  Registration.MaxArchiveImageSize := TNaomiDIMM.MaxImageSize;
  Registration.Add(TCoreLoadStage.Stream, 15, RecognizeImage);
  Registration.Add(TCoreLoadStage.Source, 15, Recognize);
  Registration.AddDiscPlatform('naomi', Recognize);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy('naomi', TSnapshotPolicy.Create(1));
  RegisterSettingsPlatform('naomi', TNaomiSettings,
    'Open a flat NAOMI image (DAT, BIN, ROM, RAW or DIMM), an LST with its parts, or a cartridge archive (ZIP, 7z or RAR). For loose chips open the program ROM. For GD-ROM keep the CHD or GDI with its tracks beside the game archive or PIC, or in a subfolder named after the set. Insert a coin and press Start.');
  RegisterDCArcadeControls('naomi', 2);
  RegisterPlatformPresentation('naomi', 'naomi', PlatformIcon);
  RegisterPlatformAchievementMedia('naomi', RAConsoleArcade, ['.zip', '.7z', '.rar', '.chd', '.gdi', '.pic', '.data', '.dat', '.bin', '.rom', '.raw', '.dimm', '.lst', '.ic22', '.ic11', '.2f']);
  FRegistered := True;
end;

end.

