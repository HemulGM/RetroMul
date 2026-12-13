unit RM.Platforms.System16;

interface

uses
  Core.EmulatorRegistry;

type
  TSystem16Platform = class
  private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  Core.PlatformServices, RA.Console, System.Classes, Core.Emulation,
  Core.Platforms, Core.Snapshots, S16.RomSets, Core.Platforms.System16.Adapter,
  RM.Platforms.SegaArcade;

const
  PlatformIcon =
 'M0,0 L96,0 L96,68 L76,68 L76,77 L21,77 L21,68 L0,68 Z M26,68 L30,68 L30,75 L26,75 Z M34,68 ' +
    'L38,68 L38,75 L34,75 Z M42,68 L46,68 L46,75 L42,75 Z M50,68 L54,68 L54,75 L50,75 Z M58,68 L62,68 ' +
    'L62,75 L58,75 Z M66,68 L70,68 L70,75 L66,75 Z M6,6 L18,6 C18.55,6 19,6.45 19,7 L19,35 C19,35.55 ' +
    '18.55,36 18,36 L6,36 C5.45,36 5,35.55 5,35 L5,7 C5,6.45 5.45,6 6,6 Z M6,41 L18,41 C18.55,41 ' +
    '19,41.45 19,42 L19,60 C19,60.55 18.55,61 18,61 L6,61 C5.45,61 5,60.55 5,60 L5,42 C5,41.45 5.45,41 ' +
    '6,41 Z M25,6 L33,6 L33,12 L25,12 Z M36.5,6 L44.5,6 L44.5,12 L36.5,12 Z M48,6 L56,6 L56,12 L48,12 ' +
    'Z M59.5,6 L67.5,6 L67.5,12 L59.5,12 Z M71,6 L79,6 L79,12 L71,12 Z M82.5,6 L90.5,6 L90.5,12 ' +
    'L82.5,12 Z M32,25.75 L41.45,19 L50.9,19 L50.9,59.5 L41.45,59.5 L41.45,29.8 L32,35.2 Z M58,19 ' +
    'L86.35,19 L86.35,27.1 L67.45,27.1 L67.45,35.2 L86.35,35.2 L86.35,59.5 L58,59.5 Z M67.45,43.3 ' +
    'L76.9,43.3 L76.9,51.4 L67.45,51.4 Z';

type
  TSystem16Settings = class(TSegaArcadeSettings)
  protected
    function DIPSection: string; override;
  end;

function TSystem16Settings.DIPSection: string;
begin
  Result := 'System16';
end;

class function TSystem16Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var RomSet: TS16RomSet;
  if IdentifySystem16Rom(Context.Archive, Context.SourceName, RomSet) then
  begin
    Result := TCoreMatch.Create('System16',
      function: IEmulationCore
      begin
        Context.Stream.Position := 0;
        Result := TS16CoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName);
      end);
    Result.Format.SystemId := 'system16';
    if RomSet.ArchiveProgramMatched then
      Result.AchievementSetName := RomSet.Name;
  end;
end;

class procedure TSystem16Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, 'system16', 'Sega System 16', 'System 16',
    'Sega', 'Sega System16 System 16A 16B arcade', 'system16', ['system16', 'segas16'],
    [], 'System16', 'system16', 4, '', 147);
  var Registration := TEmulationCoreRegistration.Create('System16', []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognize);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy('system16', TSnapshotPolicy.Create(2));
  RegisterSegaArcadeServices('system16', PlatformIcon, TSystem16Settings);
  RegisterPlatformAchievementMedia('system16', RAConsoleArcade, ['.zip', '.7z']);
  FRegistered := True;
end;

end.

