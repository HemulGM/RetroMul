unit RM.Platforms.System18;

interface

uses
  Core.EmulatorRegistry;

type
  TSystem18Platform = class
  private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, System.Classes, Core.Emulation, Core.Platforms, Core.Snapshots,
  S18.RomSets, Core.Platforms.System18.Adapter, RM.Platforms.SegaArcade,
  HW.SegaArcade.RomSets, Core.PlatformServices;

const
  PlatformIcon =
 'M0,0 L96,0 L96,68 L76,68 L76,77 L21,77 L21,68 L0,68 Z M26,68 L30,68 L30,75 L26,75 Z M34,68 ' +
    'L38,68 L38,75 L34,75 Z M42,68 L46,68 L46,75 L42,75 Z M50,68 L54,68 L54,75 L50,75 Z M58,68 L62,68 ' +
    'L62,75 L58,75 Z M66,68 L70,68 L70,75 L66,75 Z M6,6 L18,6 C18.55,6 19,6.45 19,7 L19,20 C19,20.55 ' +
    '18.55,21 18,21 L6,21 C5.45,21 5,20.55 5,20 L5,7 C5,6.45 5.45,6 6,6 Z M6,26 L18,26 C18.55,26 ' +
    '19,26.45 19,27 L19,40 C19,40.55 18.55,41 18,41 L6,41 C5.45,41 5,40.55 5,40 L5,27 C5,26.45 5.45,26 ' +
    '6,26 Z M6,46 L18,46 C18.55,46 19,46.45 19,47 L19,60 C19,60.55 18.55,61 18,61 L6,61 C5.45,61 ' +
    '5,60.55 5,60 L5,47 C5,46.45 5.45,46 6,46 Z M25,6 L33,6 L33,12 L25,12 Z M36.5,6 L44.5,6 L44.5,12 ' +
    'L36.5,12 Z M48,6 L56,6 L56,12 L48,12 Z M59.5,6 L67.5,6 L67.5,12 L59.5,12 Z M71,6 L79,6 L79,12 ' +
    'L71,12 Z M82.5,6 L90.5,6 L90.5,12 L82.5,12 Z M32,25.75 L41.45,19 L50.9,19 L50.9,59.5 L41.45,59.5 ' +
    'L41.45,29.8 L32,35.2 Z M58,19 L86.35,19 L86.35,59.5 L58,59.5 Z M67.45,27.1 L76.9,27.1 L76.9,35.2 ' +
    'L67.45,35.2 Z M67.45,43.3 L76.9,43.3 L76.9,51.4 L67.45,51.4 Z';

type
  TSystem18Settings = class(TSegaArcadeSettings)
  protected
    function DIPSection: string; override;
  end;

function TSystem18Settings.DIPSection: string;
begin
  Result := 'System18';
end;

class function TSystem18Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var RomSet: TSegaArcadeRomSet;
  if IdentifySystem18Rom(Context.Archive, Context.SourceName, RomSet) then
  begin
    Result := TCoreMatch.Create('System18',
      function: IEmulationCore
      begin
        Context.Stream.Position := 0;
        Result := TS18CoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName);
      end);
    Result.Format.SystemId := 'system18';
    if RomSet.ArchiveProgramMatched then
      Result.AchievementSetName := RomSet.Name;
  end;
end;

class procedure TSystem18Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, 'system18', 'Sega System 18', 'System 18',
    'Sega', 'Sega System18 arcade', 'system18', ['system18', 'segas18'],
    [], 'System18', 'system18', 4, '', 147);
  var Registration := TEmulationCoreRegistration.Create('System18', []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognize);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy('system18', TSnapshotPolicy.Create(1));
  RegisterSegaArcadeServices('system18', PlatformIcon, TSystem18Settings);
  var Services := Default(TPlatformServices);
  Services.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result.AllKeys := True;
      Result.ExitKey := $1B;
    end;
  RegisterPlatformServices('system18', Services);
  RegisterPlatformAchievementMedia('system18', RAConsoleArcade, ['.zip', '.7z']);
  FRegistered := True;
end;

end.

