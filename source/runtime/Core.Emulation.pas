unit Core.Emulation;

interface

// Compatibility facade. New hardware code can use Core.Emulation.Types directly.

uses
  System.IniFiles, Core.Emulation.Types, Core.Emulation.Config,
  Core.Emulation.Timing;

type
  IEmulationRomMetadata = Core.Emulation.Types.IEmulationRomMetadata;

  TEmulatorButton = Core.Emulation.Types.TEmulatorButton;

  TEmulatorButtons = Core.Emulation.Types.TEmulatorButtons;

  TEmulatorInput = Core.Emulation.Types.TEmulatorInput;

  TEmulatorAnalogButtons = Core.Emulation.Types.TEmulatorAnalogButtons;

  IEmulatorConfig = Core.Emulation.Types.IEmulatorConfig;

  IEmulatorConfigLocation = Core.Emulation.Types.IEmulatorConfigLocation;

  TEmulatorFrame = Core.Emulation.Types.TEmulatorFrame;

  IEmulationVideoRegions = Core.Emulation.Types.IEmulationVideoRegions;

  IEmulationCompletion = Core.Emulation.Types.IEmulationCompletion;

  IEmulationAudioDiagnostics = Core.Emulation.Types.IEmulationAudioDiagnostics;

  IEmulationExternalLinks = Core.Emulation.Types.IEmulationExternalLinks;

  IEmulationMouseInput = Core.Emulation.Types.IEmulationMouseInput;

  IEmulationPointerInput = Core.Emulation.Types.IEmulationPointerInput;

  TEmulationTouchPhase = Core.Emulation.Types.TEmulationTouchPhase;

  TEmulationTouchEvent = Core.Emulation.Types.TEmulationTouchEvent;

  IEmulationTouchInput = Core.Emulation.Types.IEmulationTouchInput;

  IEmulationMotionInput = Core.Emulation.Types.IEmulationMotionInput;

  IEmulationMotionInput3D = Core.Emulation.Types.IEmulationMotionInput3D;

  IEmulationRotationInput = Core.Emulation.Types.IEmulationRotationInput;

  IEmulationRumbleOutput = Core.Emulation.Types.IEmulationRumbleOutput;

  TEmulationRumbleLevels = Core.Emulation.Types.TEmulationRumbleLevels;

  IEmulationRumblePorts = Core.Emulation.Types.IEmulationRumblePorts;

  IEmulationDiscControl = Core.Emulation.Types.IEmulationDiscControl;

  IEmulationMediaCheck = Core.Emulation.Types.IEmulationMediaCheck;

  IEmulationSnapshotLocation = Core.Emulation.Types.IEmulationSnapshotLocation;

  IEmulationSnapshotOperation = Core.Emulation.Types.IEmulationSnapshotOperation;

  IEmulationVirtualControls = Core.Emulation.Types.IEmulationVirtualControls;

  IEmulationLiveSettings = Core.Emulation.Types.IEmulationLiveSettings;

  TEmulationGameAction = Core.Emulation.Types.TEmulationGameAction;

  IEmulationGameActions = Core.Emulation.Types.IEmulationGameActions;

  IEmulationCore = Core.Emulation.Types.IEmulationCore;

  TEmulatorConfigBase = Core.Emulation.Config.TEmulatorConfigBase;

  TEmulationFrameRate = Core.Emulation.Timing.TEmulationFrameRate;

const
  EmulatorMaxPlayers = Core.Emulation.Types.EmulatorMaxPlayers;
  DEFAULT_AUDIO_VOLUME = Core.Emulation.Config.DEFAULT_AUDIO_VOLUME;

function EmulatorConfigFileName(const EmulatorId: string): string;

function ReadEmulatorKey(Ini: TCustomIniFile; const Section, Name: string; DefaultValue: UInt32): UInt32;

implementation

function EmulatorConfigFileName(const EmulatorId: string): string;
begin
  Result := Core.Emulation.Config.EmulatorConfigFileName(EmulatorId);
end;

function ReadEmulatorKey(Ini: TCustomIniFile; const Section, Name: string; DefaultValue: UInt32): UInt32;
begin
  Result := Core.Emulation.Config.ReadEmulatorKey(Ini, Section, Name, DefaultValue);
end;

end.

