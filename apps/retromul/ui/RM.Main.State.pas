unit RM.Main.State;

{$I ..\RM.Mobile.inc}

interface

uses
  System.SysUtils, System.Types, System.UITypes, FMX.Forms, FMX.StdCtrls,
  FMX.Menus, Core.Emulation, Core.Storage, Core.InputConfig, FMX.OpenDialog,
  RM.LibraryView, RM.Settings, RM.ControlsHelp, RM.Input, FMXInput, RM.Rumble,
  RM.Gamepad, Core.RomMetadata, RA.Account
  {$IFDEF MSWINDOWS}
    , Winapi.Windows
  {$ENDIF}
  {$IF not Defined(LINUX)}
    , System.Sensors.Components
  {$ENDIF}
  {$IFDEF ISMOBILE}
    , FMX.ApplicationEvents
  {$ENDIF}
  {$IFDEF ANDROID}
    , RM.DocumentTransfer.Android, RM.Platform.Host
  {$ENDIF};

type
  TMainSessionState = record
    Emulation: IEmulationCore;
    Storage: IStorage;
    FileDialog: TFMXOpenDialog;
    CallbackAlive: TFunc<Boolean>;
    InvalidateCallbacks: TProc;
    SoundErrorShown: Boolean;
    RomDisplayName: string;
    PlatformTitle, PausedTitle, FinishedTitle: string;
    RomLocation: string;
    RomMetadata: IRomMetadata;
    LastReportError, LastReportRom, LastReportFilename, LastReportPlatform: string;
    LastReportLaunch, LastReportLaunchState, ReportLaunchSource: string;
    OpeningRom: Boolean;
    SnapshotBusy: Boolean;
    Reporting: Boolean;
    PendingLaunchChoice: Boolean;
    PreserveOpeningAutosave: Boolean;
    EmulationFaulted: Boolean;
    HasPresentedFrame: Boolean;
    UserPaused: Boolean;
    AutoPaused: Boolean;
    DialogWasPaused: Boolean;
    DialogCore: IEmulationCore;
    PreviousExceptionHandler: FMX.Forms.TExceptionEvent;
  end;

  TMainBrowserState = record
    View: TLibraryView;
    ViewingLibrary: Boolean;
    ReloadPending: Boolean;
    PendingLanguage: string;
    BackTool, ScreenshotTool: TButton;
    Tools: array[0..4] of TButton;
    ScreenshotMenu, SaveMenu, LoadMenu: TPopupMenu;
    HelpTool, CoinTool: TButton;
    GamePlatform, GameFPS, GameAudio: TLabel;
    GameStatus: TPanel;
    FullScreenPadding: TRectF;
  end;

  TVirtualGamepadVisibility = (Automatic, Show, Hide);

  TMainPreferencesState = record
    PauseOnFocusLoss, StartFullscreen: Boolean;
    {$IFDEF ISMOBILE}
    StartPaused: Boolean;
    {$ENDIF}
    VirtualGamepadVisibility: TVirtualGamepadVisibility;
    HideVirtualPeripheral: Boolean;
  end;

  TMainHelpState = record
    View: TControlsHelpView;
    WasPaused, Closing: Boolean;
  end;

  TMainSettingsState = record
    View: TSettingsView;
    ClientVisible, WasPaused, Closing, ApplyPending: Boolean;
    LibraryVisible: Boolean;
  end;

  TMainAutosaveState = record
    OnExit, Periodic: Boolean;
    Minutes: Integer;
    LastTick: UInt64;
  end;

  TMainInputState = record
    // Provider data is owned by this view's state, never by a shared handler.
    RuntimeData: IInterface;
    Manager: TInputManager;
    Ports: TCoreInputPorts;
    SystemId: string;
    PrimarySourceId: string; // Explicit host source for player one; empty allows touch.
    BottomInset: Integer;
    DispatchingInput, SuppressInputUntilRelease, PollingFailed: Boolean;
    HostStartDown: Boolean;
    Gamepad: TScreenGamepad;
    Rumble: TRumbleRouter;
    GamepadInput: TEmulatorInput;
    KeysDown: array[0..2048] of Boolean;
    {$IF not Defined(LINUX)}
    MotionSensor: TMotionSensor;
    MotionAttempted: Boolean;
    {$ENDIF}
  end;

  TMainWindowState = record
    {$IFDEF MSWINDOWS}
    FullScreenBorderStyle: TFmxFormBorderStyle;
    FullScreenWindowState: TWindowState;
    FullScreenPlacement: TWindowPlacement;
    {$ENDIF}
    {$IFNDEF ISMOBILE}
    PictureFullScreen, PausedGameFullScreen: Boolean;
    WindowStateRestored, WindowStateSaved: Boolean;
    WindowStateSaveAttempted: Boolean;
    {$ENDIF}
  end;

  TMainMobileState = record
    {$IFDEF ISMOBILE}
    AppEvents: TApplicationEvents;
    InBackground, ActivityPaused: Boolean;
    {$ENDIF}
    {$IFDEF ANDROID}
    Transfer: TAndroidDocumentTransfer;
    PlatformDocumentSelected: TPlatformDocumentAction;
    PlatformDocumentFolder, PlatformDocumentExtension: string;
    PlatformDocumentCore: IEmulationCore;
    {$ENDIF}
  end;

  // Shared data used by controllers; behavior lives in RM.Controllers.*.
  TMainState = class
  public
    Session: TMainSessionState;
    AchievementAccount: IRAAccount;
    Browser: TMainBrowserState;
    Preferences: TMainPreferencesState;
    Help: TMainHelpState;
    Settings: TMainSettingsState;
    Autosave: TMainAutosaveState;
    Input: TMainInputState;
    Window: TMainWindowState;
    Mobile: TMainMobileState;
  end;

implementation

end.

