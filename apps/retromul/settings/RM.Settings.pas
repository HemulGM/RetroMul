unit RM.Settings;

{$I ..\..\..\source\Core.Definitions.Inc}
{$I ..\RM.Mobile.inc}

interface

uses
  Core.Platforms, System.IOUtils, System.SysUtils, System.Classes,
  System.IniFiles, System.Generics.Collections, System.Types, System.UITypes,
  FMX.Forms, FMX.Types, FMX.Controls, FMX.Layouts, FMX.StdCtrls, FMX.Text,
  FMX.Graphics, FMX.Edit, FMX.EditBox, FMX.SpinBox, FMX.ListBox,
  FMX.Controls.Presentation, Core.Storage, Core.Emulation, FMXInput, FMX.Objects,
  RM.Settings.Platform, RM.Settings.Catalog, RM.ShaderBitmap, RM.BitmapShaders,
  RM.Settings.Builder, RM.Settings.Binding, RM.Settings.Session,
  RM.Settings.Rendering, RM.Settings.Template.Device, RM.Settings.Callouts,
  RM.Settings.Devices, RM.Settings.PalettePreview, RA.Account, RA.Protocol,
  RM.ScreenScraper, RM.LibraryNavigation, RM.LibraryView, RM.Dialogs;

const
  SETTINGS_CATEGORY_GENERAL = RM.Settings.platform.SETTINGS_CATEGORY_GENERAL;
  SETTINGS_CATEGORY_LIBRARY = RM.Settings.platform.SETTINGS_CATEGORY_LIBRARY;
  SETTINGS_CATEGORY_VIDEO_AUDIO = RM.Settings.platform.SETTINGS_CATEGORY_VIDEO_AUDIO;
  SETTINGS_CATEGORY_CONTROLS = RM.Settings.platform.SETTINGS_CATEGORY_CONTROLS;
  SETTINGS_CATEGORY_PERIPHERALS = RM.Settings.platform.SETTINGS_CATEGORY_PERIPHERALS;
  SETTINGS_CATEGORY_SCRAPING = SETTINGS_CATEGORY_PERIPHERALS + 1;
  SETTINGS_CATEGORY_ACHIEVEMENTS = SETTINGS_CATEGORY_SCRAPING + 1;

const
  SETTINGS_SWITCH_WIDTH = 48;
  SETTINGS_SWITCH_HEIGHT = 24;
  SETTINGS_SIDE_PREVIEW_MIN_WIDTH = 850;
  AUTOSAVE_DEFAULT_MINUTES = 10;
  AUTOSAVE_MAX_MINUTES = 1440;
  AUDIO_BACKEND_KEY = 'Backend';
  AUDIO_OUTPUT_DEVICE_KEY = 'OutputDevice';
  AUDIO_MICROPHONE_DEVICE_KEY = 'MicrophoneDevice';

const
  SettingsCategoryNames: array[SETTINGS_CATEGORY_GENERAL..SETTINGS_CATEGORY_ACHIEVEMENTS] of string =
    ('General', 'Library', 'Video and audio', 'Controls', 'Peripherals', 'Scraping', 'Achievements');

type
  TSettingsLocationPicker = reference to procedure(Folder: Boolean; const Current: string; const Callback: TStorageSelectionCallback);

  TSettingsTemplatePicker = reference to procedure(const SuggestedName: string; const Callback: TStorageSelectionCallback);

  TSettingsHiddenGameLaunch = procedure(Sender: TObject; const Game: THiddenLibraryGame) of object;

  TSettingsScrapingActions = record
    Active: function: Boolean of object;
    Platforms: function(out IDs: TArray<string>): Boolean of object;
    Run: function(const Options: TScraperOptions; const SystemId: string): Boolean of object;
    Stop: TNotifyEvent;
  end;

  TSettingsField = TSettingsBinding;

  TSettingsDevice = class
    Provider: TPlatformSettingsDevicesClass;
    Context: TSettingsDeviceContext;
    RowView: TSettingsRowView;
    Template: TSettingsDeviceTemplate;
    Control: TControl;
    Diagram: TControl;
    Capture, Clear: TButton;
    Caption: TLabel;
    Assignments: TLayout;
    AssignmentList: TLayout;
    Port: Integer;
    Device: string;
  end;

  TSettingsView = class;

  TPictureOption = record
    Id, Title, Detail: string;
    Editor: TControl;
    Binding: TSettingsField;
    Folder: TPathSetting;
    Row: TSettingsRowView;
    Destination: Integer;
  end;

  TSettingsPopup = (None, Choice, Platforms, ScrapePlatforms, Range, Text, Path, Quit, Reset, Help, MessageInfo);

  {$SCOPEDENUMS ON}
  TSettingsScroll = (None, Rows, Choices, Detail);
  {$SCOPEDENUMS OFF}

  TPictureSettings = class
  private
    V: TSettingsView;
    L: TLibraryView;
    Surface: TPaintBox;
    Platforms: TArray<TSettingsPlatform>;
    Page, Line, Top, Zone, Selection, Hover, VisibleRows: Integer;
    RowArea, ChoiceArea, DetailArea: TRectF;
    RowPitch, ChoicePitch, DetailPitch, DragFraction: Single;
    RowCount, ChoiceCount, DragLine, PressedCode: Integer;
    ScrollPart: TSettingsScroll;
    DragOrigin, ScrollPosition, ScrollSpeed, ScrollTarget: Double;
    LastDragY: Single;
    ScrollTick: UInt64;
    Gliding, Snapping, Interrupted: Boolean;
    PressPoint: TPointF;
    Pressed, Dragged: Boolean;
    Popup: TSettingsPopup;
    PopupTitle, PopupDetail, Notice, LastStatus: string;
    Keyboard: TPictureKeyboard;
    Choices, ScrapeIDs: TArray<string>;
    DetailOffset, DetailMax: Integer;
    PadUsed, IgnorePad: Boolean;
    SkyIndex, PreviousSky: Integer;
    FadeStarted: UInt64;
    Motion, Remember, RangeMarked: Boolean;
    UsedDesktopEditor: Boolean;
    OriginalValue: Single;
    NoticeUntil: UInt64;
    Clock: string;
    Changes: TDictionary<string, Integer>;
    Initial: TDictionary<string, string>;
    Backdrop: TBitmap;
    Hits: TArray<TRectF>;
    Commands: TArray<Integer>;
    procedure RememberField(Field: TSettingsFieldDefinition);
    procedure TrackField(Field: TSettingsFieldDefinition);
    procedure ChangeSky(Index: Integer);
    function Items: TArray<TPictureOption>;
    function PageTitle(Index: Integer): string;
    function PlatformIndex: Integer;
    function CoreName: string;
    function Value(const Item: TPictureOption): string;
    function CanEdit(const Item: TPictureOption): Boolean;
    function FieldKey(const Item: TPictureOption): string;
    procedure Mark(const Id: string);
    procedure Apply;
    procedure ShowPage(Index: Integer);
    procedure ChangePlatform(Index: Integer);
    procedure ShowMenu(Kind: TSettingsPopup; const Title, Detail: string; const Entries: TArray<string>; Index: Integer = 0);
    procedure MenuCommand(Code: Integer; const Item: TPictureOption);
    procedure Adjust(const Item: TPictureOption; Delta: Integer);
    procedure EnsureFolderEditor(var Item: TPictureOption);
    procedure Activate(const Item: TPictureOption);
    procedure ResetItem(const Item: TPictureOption);
    procedure Notify(const S: string);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
    function Hit(X, Y: Single): Integer;
    function ScrollMetrics(out Pitch, Maximum: Double): Boolean;
    procedure ApplyScroll;
    procedure StopScroll;
    procedure Press(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure Move(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure Leave(Sender: TObject);
    procedure Click(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure Wheel(Sender: TObject; Shift: TShiftState; Delta: Integer; var Handled: Boolean);
    procedure Tick(Sender: TObject);
    procedure ToggleEditor;
    function Key(KeyCode: Word; KeyChar: WideChar; Shift: TShiftState): Boolean;
    procedure Command(Code: Integer);
  public
    constructor Create(View: TSettingsView; LibraryView: TLibraryView);
    destructor Destroy; override;
  end;

  TSettingsView = class(TFrame)
    LayoutPictureSettings, LayoutSettingsAssets: TLayout;
    PaintBoxSettings: TPaintBox;
    TimerSettingsPicture: TTimer;
    PathSettingsOptions: TPath;
    PathSettingsLibrary: TPath;
    PathSettingsSpeaker2: TPath;
    PathSettingsPlugConnected: TPath;
    PathSettingsCloudArrowDown: TPath;
    PathSettingsGlobe: TPath;
    PathSettingsDesktop: TPath;
    PathSettingsPauseCircle: TPath;
    PathSettingsPlayCircle: TPath;
    PathSettingsSave: TPath;
    PathSettingsTimer: TPath;
    PathSettingsGames: TPath;
    PathSettingsArrowLeft: TPath;
    PathSettingsCheckmark: TPath;
    PathSettingsChevronRight: TPath;
    PathSettingsChevronLeft: TPath;
    PathSettingsChevronDown: TPath;
    PathSettingsCheckmarkCircle: TPath;
    PathSettingsArrowReset: TPath;
    PathSettingsKeyboard: TPath;
    PathSettingsQuestionCircle: TPath;
    PathSettingsImage: TPath;
    PathSettingsVideo: TPath;
    PathSettingsPerson: TPath;
    PathSettingsFolder: TPath;
    PathSettingsSoundSource: TPath;
    PathSettingsBluetooth: TPath;
    PathSettingsPaintBrush: TPath;
    PathSettingsTrophy: TPath;
    PathSettingsArrowSync: TPath;
    PathSettingsSlideSettings: TPath;
    PathSettingsSettings: TPath;
    PathSettingsDismiss: TPath;
    PathSettingsEye: TPath;
    PathSettingsSearch: TPath;
    PathSettingsStar: TPath;
    PathSettingsArrowUp: TPath;
    PathSettingsArrowDown: TPath;
    PathSettingsAdd: TPath;
    PathSettingsSubtract: TPath;
    PathSettingsTextCaseTitle: TPath;
    PathSettingsBackspace: TPath;
    PathSettingsWarning: TPath;
    PathSettingsArrowClockwise: TPath;
    PathSettingsFullScreenMaximize: TPath;
    PathSettingsHistory: TPath;
    PathSettingsClock: TPath;
    PathSettingsInfo: TPath;
    ScaledLayoutSettings: TScaledLayout;
    PanelSidebar: TPanel;
    PanelPlatforms: TPanel;
    LayoutPlatformSearchSlot: TLayout;
    ListBoxPlatforms: TListBox;
    LabelNoPlatforms: TLabel;
    LayoutPlatformPickerSlot: TLayout;
    ButtonReset: TButton;
    ButtonRefresh: TButton;
    ListBoxNavigation: TListBox;
    LayoutBody, LayoutContent, LayoutHeader, LayoutFooter: TLayout;
    LayoutSettingsMainColumn, LayoutSettingsPreviewLayer, LayoutSettingsPreviewColumn: TLayout;
    VertScrollBoxScroll: TVertScrollBox;
    LabelTitle, LabelStatus: TLabel;
    PanelGameSettings: TPanel;
    LayoutGameSettingsActions: TLayout;
    CheckBoxSaveForGame: TCheckBox;
    ButtonResetGameSettings: TButton;
    PanelConfigurationNotice: TPanel;
    VertScrollBoxConfigurationNotice: TVertScrollBox;
    LabelConfigurationNotice: TLabel;
    ButtonApply, ButtonBack, ButtonCancelCapture: TButton;
    ButtonSidebarBack: TButton;
    LayoutSettingsSearchSlot, LayoutSettingsPagePickerSlot: TLayout;
    LayoutSettingsHeading, LayoutSettingsCompactSearchSlot: TLayout;
    LayoutSettingsCompactReset, LayoutSettingsActions: TLayout;
    PathCategoryGeneral, PathCategoryLibrary, PathCategoryVideoAudio: TPath;
    PathCategoryControls, PathCategoryPeripherals, PathCategoryAchievements: TPath;
    ListBoxItemScraping: TListBoxItem;
    PathCategoryScraping: TPath;
    ListBoxItemAchievements: TListBoxItem;
    TimerScraperStatus: TTimer;
    LayoutSettingsBrand, LayoutBrandText: TLayout;
    LabelBrand, LabelBrandVersion: TLabel;
    PathBrandIcon: TPath;
  private
    {$IFDEF ISMOBILE}
    FSidebarInset: Single;
    {$ENDIF}
    FPicture: TPictureSettings;
    FStorage: IStorage;
    FOnLibraryCatalogChanged: TNotifyEvent;
    FOnLaunchHiddenGame: TSettingsHiddenGameLaunch;
    FAchievementAccount: IRAAccount;
    FSigningIn, FDetectingFolders: Boolean;
    FFolderRequest: Integer;
    FAchievementStatus: string;
    FCheckBoxScraperAnonymous: TCheckBox;
    FEditScraperUserName, FEditScraperPassword: TEdit;
    FLabelScraperQuota, FLabelScraperFailedQuota: TLabel;
    FScraperStatusRow: TSettingsRowView;
    FButtonScraperQuota, FButtonScraperToggle, FButtonScraperPlatform, FButtonScraperLogos: TButton;
    FEditAchievementUserName, FEditAchievementPassword: TEdit;
    FCheckBoxRememberAchievementPassword: TCheckBox;
    FButtonAchievementSignIn, FButtonAchievementSignOut: TButton;
    FLabelAchievementAccountStatus: TLabel;
    FOnAchievementAccountChanged: TNotifyEvent;
    FGameName: string;
    FGameFramePage, FGameFrameName: string;
    FGameFrame: TBitmap;
    FGameFrameRegions: TArray<TRect>;
    FGamePaletteIndex: Integer;
    FPicker: TSettingsLocationPicker;
    FTemplatePicker: TSettingsTemplatePicker;
    FPickingFilter, FPickingTitle: string;
    FPickingTranslation: Boolean;
    FInput: TInputManager; // Draft assignments owned by this view.
    FNavigation: TLibraryNavigation;
    FHostInput: TInputManager; // Shared device snapshots; owned by the form.
    FContext: TSettingsPageBuilder;
    FSession: TSettingsSession;
    FRows: TObjectList<TSettingsRowView>;
    FGroups: TObjectList<TSettingsGroupView>;
    FBindingDevices: TDictionary<TButton, TSettingsDevice>;
    FBlockControls: TDictionary<TSettingsBlockDefinition, TControl>;
    FSelections: TDictionary<TComboBox, TSettingsSelection>;
    FLastRow, FNextRow: TSettingsRowView;
    FNextEditor: TControl;
    FNextKind: TSettingsRowKind;
    FScaling, FPalette: TComboBox;
    FPaletteProvider: TPlatformPalettePreviewClass;
    FPaletteDefinition: TChoiceSetting;
    FPaletteSystemId: string;
    FVideoGroup: TPanel;
    FShaderStatus: TLabel;
    FShaderFileField: TSettingsField;
    FShaderResetRow: TSettingsRowView;
    FShaderParameterFields: TArray<TSettingsField>;
    FFields: TObjectList<TSettingsField>;
    FPictureMode, FPlatformListPending: Boolean;
    FFolderOptions: TArray<TPictureOption>;
    FDevices: TObjectList<TSettingsDevice>;
    FDeviceIds: array[0..11] of string;
    FAlive: TFunc<Boolean>;
    FInvalidate: TProc;
    FSearch: TEdit;
    FPagePicker: TComboBox;
    FCategory, FPlayer: Integer;
    FCorePage: string;
    FPlatformSearch: TEdit;
    FPlatformPicker: TComboBox;
    FAudioDeviceRequest: UInt64;
    FCategoryIcons: array[SETTINGS_CATEGORY_GENERAL..SETTINGS_CATEGORY_ACHIEVEMENTS] of TControl;
    FPage: string;
    FFixedPlatformPage: string;
    FPageBuildError: string;
    FGroup: TPanel;
    FPreview: TControl;
    FPreviewGroup, FPreviewRow: TPanel;
    FPreviewShaderFile: string;
    FPreviewShaderLoaded: Boolean;
    FHeight: Single;
    FBuilding, FRebuildPending, FArranging, FDeviceArranging, FLayoutPending: Boolean;
    FVolumeValue: TLabel;
    FAutosaveMinutes: TSpinBox;
    FCaptureAction: Integer;
    FCaptureDeadline: UInt64;
    FCaptureButton: TButton;
    // Analog actions: axis rest positions at capture start, and a captured
    // digital button held back briefly while its trigger axis may follow.
    FCaptureOrigins: TArray<TInputValue>;
    FPendingButton: TInputBinding;
    FPendingButtonSet: Boolean;
    FPendingDeadline: UInt64;
    FOnApply, FOnClose: TNotifyEvent;
    procedure BuildHiddenGames;
    procedure EditHiddenGamesClick(Sender: TObject);
    procedure UnhideGame(Game: THiddenLibraryGame);
    procedure LaunchHiddenGame(Game: THiddenLibraryGame);
    procedure BuildScrapingSettings;
    function CurrentScraperOptions: TScraperOptions;
    procedure RunScraping(const SystemId: string; LogosOnly: Boolean = False);
    procedure UpdateLogosClick(Sender: TObject);
    procedure ToggleScrapingClick(Sender: TObject);
    procedure ChooseScrapingPlatformClick(Sender: TObject);
    procedure RefreshScrapingQuotaClick(Sender: TObject);
    procedure ScraperStatusTick(Sender: TObject);
    procedure UpdateScrapingControls;
    procedure BuildAchievementSettings;
    procedure UpdateAchievementControls;
    procedure AchievementSignInClick(Sender: TObject);
    procedure AchievementSignOutClick(Sender: TObject);
    procedure PersistAchievementAccount(const Settings: TRAAccountSettings; const Credentials: TRACredentials; UpdateProgressUser: Boolean = False);
    function IsPlatformCategory(Index: Integer): Boolean;
    procedure UpdateGameSettingsPanel;
    procedure ResetGameSettingsClick(Sender: TObject);
    procedure StoreCapturedBinding(const Binding: TInputBinding);
    procedure InitializeRuntimeControls;
    procedure UpdateContentScale;
    procedure RefreshPlatformList;
    procedure SyncPlatformSelection;
    procedure PlatformSearchChange(Sender: TObject);
    procedure PlatformSelectionChange(Sender: TObject);
    procedure PlatformPickerChange(Sender: TObject);
    procedure BuildPalettePreview(Palette: TChoiceSetting);
    function PalettePreviewContext: TSettingsPalettePreviewContext;
    procedure DisconnectPreview;
    procedure BuildVideoPreview;
    procedure UpdateShaderPreview(ReloadFile: Boolean = False);
    procedure ShaderParameterChange(Sender: TObject);
    procedure ShaderFileChange(Sender: TObject);
    procedure UpdateShaderParameterRows;
    procedure CustomParameterChange(Sender: TObject);
    procedure ResetShaderParameters(Sender: TObject);
    function ShaderTrack(const Name, Caption, Description, Key: string; Default, Minimum, Maximum: Integer): TTrackBar;
    procedure ClearPathClick(Sender: TObject);
    procedure SaveTemplateClick(Sender: TObject);
    procedure BuildPage(PreserveScroll: Boolean = False);
    procedure BuildPageContent(PreserveScroll: Boolean);
    procedure BuildAudioDevices;
    procedure RequestRebuild;
    procedure StorePage;
    function CurrentCoreId: string;
    procedure WireConfigurationChanges;
    procedure ConfigurationChange(Sender: TObject);
    procedure UpdateConfigurationNotice;
    procedure MeasureConfigurationNotice;
    procedure Heading(const Name, Caption: string);
    procedure RenderGroup(Group: TSettingsGroup);
    procedure RenderField(Definition: TSettingsFieldDefinition);
    procedure RenderBlock(Definition: TSettingsBlockDefinition);
    procedure SelectionChange(Sender: TObject);
    function GetPageDefinition: TSettingsPageDefinition;
    procedure ReleasePage;
    function RowView(Panel: TControl): TSettingsRowView;
    procedure SetChangeHandler(Control: TControl; Handler: TNotifyEvent);
    procedure UpdateConditions;
    function Row(const Name, Caption, Description: string; Kind: TSettingsRowKind = TSettingsRowKind.Standard): TPanel;
    function Combo(const Name, Caption, Description, Section, Key: string; const Labels, Values: array of string; const Default: string): TComboBox;
    function Check(const Name, Caption, Description, Section, Key: string; Default: Boolean): TCheckBox;
    function Number(const Name, Caption, Description, Section, Key: string; Default, Max: Integer): TSpinBox;
    function EditText(const Name, Caption, Description, Section, Key, Default: string): TEdit;
    function PathEdit(const Name, Caption, Description, Section, Key, Default: string; Folder: Boolean): TEdit;
    procedure ArrangeGroup(Group: TPanel);
    procedure UpdatePreviewPosition(ViewportY: Single);
    procedure ScrollViewportChanged(Sender: TObject; const OldPosition, NewPosition: TPointF; const ContentSizeChanged: Boolean);
    procedure ContentResize(Sender: TObject);
    procedure EditorResize(Sender: TObject);
    procedure ComboResize(Sender: TObject);
    procedure RowResize(Sender: TObject);
    procedure DeviceResize(Sender: TObject);
    procedure BindingFooterResize(Sender: TObject);
    procedure NavigationChange(Sender: TObject);
    procedure PagePickerChange(Sender: TObject);
    procedure SearchChange(Sender: TObject);
    procedure PlayerChange(Sender: TObject);
    function DeviceContext(Port: Integer; const Device: string): TSettingsDeviceContext;
    procedure BuildPort(Port: Integer; const Caption: string);
    procedure BuildBindings(Port: Integer; const Device: string);
    function AddBinding(const Caption: string; Action, Port: Integer; const IdSuffix: string = ''): TButton;
    procedure BuildDevice(Port: Integer; const Device: string);
    procedure AddDeviceAssignment(Device: TSettingsDevice; Panel: TPanel; Action: Integer; const Caption: string);
    procedure RefreshBindings;
    procedure SelectBinding(Device: TSettingsDevice; Action: Integer; const Caption: string);
    procedure AssignmentClick(Sender: TObject);
    procedure CalloutClick(Sender: TObject);
    procedure VirtualDeviceChange(Sender: TObject);
    procedure DeviceChange(Sender: TObject);
    procedure RefreshDevicesClick(Sender: TObject);
    procedure PortChange(Sender: TObject);
    procedure CaptureClick(Sender: TObject);
    procedure ClearBindingClick(Sender: TObject);
    procedure CancelCaptureClick(Sender: TObject);
    procedure VolumeChange(Sender: TObject);
    procedure PreviewChange(Sender: TObject);
    procedure ResetClick(Sender: TObject);
    procedure PathClick(Sender: TObject);
    procedure DetectRomFoldersClick(Sender: TObject);
    procedure StartFolderDetection(const Location: string);
    procedure SetDetectingFolders(Value: Boolean);
    procedure ApplyClick(Sender: TObject);
    procedure Navigate(Command: Integer);
    procedure BackClick(Sender: TObject);
  protected
    procedure Resize; override;
    procedure PickLocation(Folder: Boolean; const Current: string; const Callback: TStorageSelectionCallback); virtual;
    procedure PickTemplateLocation(const Callback: TStorageSelectionCallback); virtual;
  public
    Scraping: TSettingsScrapingActions;
    constructor CreateSettings(AOwner: TComponent; const Storage: IStorage; Input: TInputManager; const GameName: string = ''; const GameRomName: string = ''; const GameSettingsId: string = ''; const FixedPlatformPage: string = ''; const AchievementAccount: IRAAccount = nil; PictureMode: Boolean = False);
    destructor Destroy; override;
    {$IFDEF ISMOBILE}
    procedure SetSidebarInset(Value: Single);
    {$ENDIF}
    procedure SetGamePreview(const PageId, GameTitle: string; Source: TShaderBitmap);
    procedure SelectCategory(Index: Integer);
    procedure SelectCore(const PageId: string; PreserveCategory: Boolean = False);
    function ControlFor(Block: TSettingsBlockDefinition): TControl;
    property PageDefinition: TSettingsPageDefinition read GetPageDefinition;
    property Bindings: TObjectList<TSettingsField> read FFields;
    property SettingsSearch: TEdit read FSearch;
    property Category: Integer read FCategory;
    property CorePage: string read FCorePage;
    // Diagnostic detail for callers; the UI displays a single translated message.
    property PageBuildError: string read FPageBuildError;
    procedure Poll;
    procedure CancelCapture;
    property InputManager: TInputManager read FInput;
    procedure EnablePicture(LibraryView: TLibraryView);
    procedure FocusFirstSetting;
    function HandleNavigationKey(Key: Word; Shift: TShiftState; KeyChar: WideChar = #0): Boolean;
    function HandleCaptureKeyDown(var Key: Word; var KeyChar: WideChar): Boolean;
    procedure ApplyLanguage(const PreviousLanguage: string);
    property OnAchievementAccountChanged: TNotifyEvent read FOnAchievementAccountChanged write FOnAchievementAccountChanged;
    property OnApply: TNotifyEvent read FOnApply write FOnApply;
    property OnLibraryCatalogChanged: TNotifyEvent read FOnLibraryCatalogChanged write FOnLibraryCatalogChanged;
    property OnLaunchHiddenGame: TSettingsHiddenGameLaunch read FOnLaunchHiddenGame write FOnLaunchHiddenGame;
    property LocationPicker: TSettingsLocationPicker read FPicker write FPicker;
    property TemplateLocationPicker: TSettingsTemplatePicker read FTemplatePicker write FTemplatePicker;
    property OnClose: TNotifyEvent read FOnClose write FOnClose;
  end;

implementation

uses
  RM.PictureAudio, RM.PictureMotion, WinUI3.Form, FMX.Platform, RM.Version,
  RM.Settings.Template.Group, RM.Settings.Template.Row,
  RM.Settings.Template.Path, RM.Settings.Template.Interval,
  RM.Settings.Template.Volume, RM.Settings.Template.Track,
  RM.Settings.Template.Preview, RM.Settings.Template.Binding, System.Math,
  System.StrUtils, RM.Input, FMX.OpenDialog, FMX.BehaviorManager,
  FMX.SpinBox.Style, FMX.Presentation.Style, FMX.Presentation.Factory, RM.Icons,
  RM.SearchEdit, RM.Styles, FMX.TextLayout, PCM.Audio.Backend, PCM.Audio.Factory,
  Core.Audio.Output, RA.Http, RA.Session
  {$IFDEF ANDROID}, Core.Storage.Android{$ENDIF};

{$R *.fmx}

type
  TSettingsButtonAccess = class(TButton);

  TSettingsLayoutAccess = class(TLayout);

  TSettingsScaledLayoutAccess = class(TScaledLayout);

  TSettingsInputBackend = class(TInputBackend)
  private
    FHost: TInputManager;
  public
    constructor Create(Host: TInputManager);
    procedure Refresh; override;
    procedure RefreshIfNeeded; override;
    function Poll: TArray<TInputValue>; override;
  end;

  TSettingsPreview = class(TShaderBitmap)
  private
    FColorPatternBuilt: Boolean;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetColorPattern;
  published
    property Align;
    property Margins;
    property Position;
    property Size;
  end;

  TSettingsComboBox = class(TComboBox)
  private
    FCaption: TLabel;
  protected
    procedure ApplyStyle; override;
    procedure DoChange; override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  TSettingsTrackBar = class(TTrackBar)
  protected
    procedure DoRealign; override;
    procedure MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean); override;
  end;

  TSettingsSpinBox = class(TSpinBox)
  protected
    function DefinePresentationName: string; override;
  end;

  TSettingsSpinBoxStyle = class(TStyledSpinBox)
  protected
    procedure MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean); override;
  end;

constructor TSettingsInputBackend.Create(Host: TInputManager);
begin
  inherited Create;
  FHost := Host;
end;

procedure TSettingsInputBackend.Refresh;
begin
  FHost.Refresh;
  RefreshIfNeeded;
end;

procedure TSettingsInputBackend.RefreshIfNeeded;
begin
  FDevices := FHost.Devices;
end;

function TSettingsInputBackend.Poll: TArray<TInputValue>;
begin
  // The frontend polls the native backend once. Editing assignments must not
  // replace the running game's map or consume relative input a second time.
  Result := FHost.Values;
end;

function SettingsLabel(Owner: TComponent): TLabel;
begin
  Result := TLabel.Create(Owner);
  Result.StyledSettings := Result.StyledSettings - [TStyledSetting.Other];
  Result.TextSettings.Trimming := TTextTrimming.Character;
  Result.TextSettings.WordWrap := False;
end;

function SettingsButton(Owner: TComponent): TButton;
begin
  Result := TButton.Create(Owner);
  Result.StyledSettings := Result.StyledSettings - [TStyledSetting.Other];
  Result.TextSettings.Trimming := TTextTrimming.Character;
  Result.TextSettings.WordWrap := False;
end;

constructor TSettingsComboBox.Create(AOwner: TComponent);
begin
  inherited;
  StyleLookup := 'comboboxstyle';
  FCaption := SettingsLabel(Self);
  FCaption.Parent := Self;
  FCaption.Align := TAlignLayout.Client;
  FCaption.Margins.Rect := TRectF.Create(12, 0, 32, 0);
  FCaption.HitTest := False;
  FCaption.StyledSettings := [];
  FCaption.TextSettings.Font.Family := 'Segoe UI';
  FCaption.TextSettings.Font.Size := 14;
  FCaption.TextSettings.FontColor := ThemeTextColor;
end;

procedure TSettingsComboBox.ApplyStyle;
begin
  inherited;
  var Content: TControl;
  if FindStyleResource<TControl>('content', Content) then
    Content.OnPaint := nil;
  if FCaption <> nil then
    FCaption.BringToFront;
end;

procedure TSettingsComboBox.DoChange;
begin
  if FCaption <> nil then
    FCaption.Text := Text;
  inherited;
end;

constructor TSettingsPreview.Create(AOwner: TComponent);
begin
  inherited;
  WrapMode := TImageWrapMode.Fit;
  DisableInterpolation := True;
end;

procedure TSettingsPreview.SetColorPattern;
begin
  if FColorPatternBuilt then
    Exit;
  Bitmap.SetSize(256, 240);
  var Data: TBitmapData;
  if not Bitmap.Map(TMapAccess.Write, Data) then
    Exit;
  try
    // Fine edges, gradients and saturated colors make all built-in effects visible.
    for var Y := 0 to Bitmap.Height - 1 do
      for var X := 0 to Bitmap.Width - 1 do
      begin
        var Pixel: TAlphaColorRec;
        Pixel.A := 255;
        Pixel.R := X;
        Pixel.G := Y * 255 div 239;
        Pixel.B := 255 - X;
        if Y < 48 then
        begin
          Pixel.R := 255 * Ord((X div 32 and 1) <> 0);
          Pixel.G := 255 * Ord((X div 32 and 2) <> 0);
          Pixel.B := 255 * Ord((X div 32 and 4) <> 0);
        end;
        if (Y > 176) and (X > 16) and (X < 240) then
        begin
          var Shade := Byte(48 + 160 * Ord(((X div 4 + Y div 4) and 1) = 0));
          Pixel.R := Shade;
          Pixel.G := Shade;
          Pixel.B := Shade;
        end;
        if (X in [16, 239]) or (Y in [64, 160]) then
          Pixel.Color := TAlphaColors.White;
        Data.SetPixel(X, Y, Pixel.Color);
      end;
    FColorPatternBuilt := True;
  finally
    Bitmap.Unmap(Data);
  end;
  ResetHistory;
end;

procedure TSettingsTrackBar.DoRealign;
begin
  inherited;
  // FMX updates the highlight during Resize, before the styled track is resized.
  // Recalculate it after alignment, when the track and thumb have their final bounds.
  if (FTrack = nil) or (FTrackHighlight = nil) then
    Exit;
  var Center := GetThumbRect.CenterPoint;
  if Orientation = TOrientation.Horizontal then
  begin
    if Reverse then
      Center.X := FTrack.Width - Center.X;
    FTrackHighlight.Width := Round(Center.X);
  end
  else
  begin
    if Reverse then
      Center.Y := FTrack.Height - Center.Y;
    FTrackHighlight.Height := Round(Center.Y);
  end;
end;

procedure TSettingsTrackBar.MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  // Leave the wheel unhandled so the containing scroll box receives it.
end;

function TSettingsSpinBox.DefinePresentationName: string;
begin
  Result := 'SettingsSpinBox-' + GetPresentationSuffix;
end;

procedure TSettingsSpinBoxStyle.MouseWheel(Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  // TStyledEditBox increments even when Handled is true; bypass that implementation.
end;

constructor TSettingsView.CreateSettings(AOwner: TComponent; const Storage: IStorage; Input: TInputManager; const GameName, GameRomName, GameSettingsId, FixedPlatformPage: string; const AchievementAccount: IRAAccount; PictureMode: Boolean);
begin
  FBuilding := True;
  inherited Create(AOwner);
  FPictureMode := PictureMode;
  if PictureMode then
    ScaledLayoutSettings.Visible := False;
  LabelBrandVersion.Text := RetroMulVersionLabel;
  FCategory := SETTINGS_CATEGORY_GENERAL;
  FPage := 'main';
  FCorePage := '';
  if FixedPlatformPage <> '' then
  begin
    FFixedPlatformPage := SettingsPlatforms.Require(FixedPlatformPage).PageId;
    FCorePage := FFixedPlatformPage;
    FPage := FFixedPlatformPage;
    FCategory := SETTINGS_CATEGORY_VIDEO_AUDIO;
  end;
  if SettingsPlatforms.Find(FCorePage) = nil then
  begin
    var Available := SettingsPlatforms.Matching('');
    if Length(Available) > 0 then
      FCorePage := Available[0].PageId
    else
      FCorePage := 'main';
  end;
  FStorage := Storage;
  FAchievementAccount := AchievementAccount;
  FGameName := GameName;
  FNavigation := TLibraryNavigation.Create;
  FHostInput := Input;
  if Input <> nil then
    FInput := TInputManager.Create(TSettingsInputBackend.Create(Input));
  FFields := TObjectList<TSettingsField>.Create;
  FRows := TObjectList<TSettingsRowView>.Create;
  FGroups := TObjectList<TSettingsGroupView>.Create;
  FBindingDevices := TDictionary<TButton, TSettingsDevice>.Create;
  FBlockControls := TDictionary<TSettingsBlockDefinition, TControl>.Create;
  FSelections := TDictionary<TComboBox, TSettingsSelection>.Create;
  FDevices := TObjectList<TSettingsDevice>.Create;
  var Alive := True;
  FAlive :=
    function: Boolean
    begin
      Result := Alive;
    end;
  FInvalidate :=
    procedure
    begin
      Alive := False;
    end;
  FSession := TSettingsSession.Create(FStorage, GameRomName, GameSettingsId);
  FSession.Open('main', 'config');
  var AccountDraft := FSession.Drafts['main'];
  AccountDraft.WriteString(RAAchievementsSection, RALastProgressUserKey, ReadRALastProgressUser(AccountDraft));
  for var SettingsPlatform in SettingsPlatforms.Items do
    if (FFixedPlatformPage = '') or SameText(SettingsPlatform.PageId, FFixedPlatformPage) then
      FSession.Open(SettingsPlatform.PageId, SettingsPlatform.CoreId);
  FContext := TSettingsPageBuilder.Create;
  FContext.OnRebuild := PortChange;
  FContext.OnGroup :=
    procedure(Group: TSettingsGroup)
    begin
      RenderGroup(Group);
    end;
  FContext.OnField :=
    procedure(Field: TSettingsFieldDefinition)
    begin
      // Folder options use the draft directly until a user opens an editor.
      if FPictureMode and (FCategory = SETTINGS_CATEGORY_LIBRARY) and
        (Field is TPathSetting) and (Field.Section = 'RomFolders') then
        Exit;
      RenderField(Field);
    end;
  FContext.OnBlock :=
    procedure(Block: TSettingsBlockDefinition)
    begin
      RenderBlock(Block);
    end;
  FContext.OnBindings :=
    procedure(Port: Integer; Device: string)
    begin
      BuildBindings(Port, Device);
    end;
  FContext.OnPalette :=
    procedure(Palette: TChoiceSetting)
    begin
      BuildPalettePreview(Palette);
    end;
  InitializeRuntimeControls;
  FormStyles.RelocalizeUI(Self, 'en');
  if FFixedPlatformPage <> '' then
  begin
    ButtonSidebarBack.Text := Translate('Back');
    ButtonBack.Text := Translate('Back');
    ListBoxNavigation.ListItems[SETTINGS_CATEGORY_GENERAL].Visible := False;
    ListBoxNavigation.ListItems[SETTINGS_CATEGORY_LIBRARY].Visible := False;
  end;
  ListBoxItemScraping.Visible := FFixedPlatformPage = '';
  ListBoxItemAchievements.Visible := (FFixedPlatformPage = '') and (FAchievementAccount <> nil);
  ButtonSidebarBack.OnClick := BackClick;
  ButtonSidebarBack.StylesData['text.Margins.Left'] := 44;
  ButtonSidebarBack.StylesData['text.Margins.Right'] := 10;
  for var i := Low(FCategoryIcons) to High(FCategoryIcons) do
  begin
    ListBoxNavigation.ListItems[i].StyledSettings := ListBoxNavigation.ListItems[i].StyledSettings + [TStyledSetting.Other];
    ListBoxNavigation.ListItems[i].TextSettings.HorzAlign := TTextAlign.Leading;
    ListBoxNavigation.ListItems[i].StylesData['text.Margins.Left'] := 48;
  end;
  ListBoxNavigation.OnChange := NavigationChange;
  FSearch.OnChangeTracking := SearchChange;
  FSearch.OnResize := EditorResize;
  FPlatformSearch.TextPrompt := Translate('Search platforms');
  FPlatformSearch.OnChangeTracking := PlatformSearchChange;
  FPlatformSearch.OnResize := EditorResize;
  FPlatformPicker.OnChange := PlatformPickerChange;
  FPlatformPicker.OnResize := ComboResize;
  ListBoxPlatforms.OnChange := PlatformSelectionChange;
  RefreshPlatformList;
  FPagePicker.OnResize := ComboResize;
  ComboResize(FPagePicker);
  FPagePicker.OnChange := PagePickerChange;
  ButtonApply.OnClick := ApplyClick;
  ButtonBack.OnClick := BackClick;
  ButtonReset.OnClick := ResetClick;
  ButtonResetGameSettings.OnClick := ResetGameSettingsClick;
  UpdateGameSettingsPanel;
  ButtonRefresh.OnClick := RefreshDevicesClick;
  ButtonRefresh.Enabled := FInput <> nil;
  ButtonCancelCapture.OnClick := CancelCaptureClick;
  {$IFDEF ISMOBILE}
  VertScrollBoxScroll.TouchTracking := TBehaviorBoolean.True;
  VertScrollBoxConfigurationNotice.TouchTracking := TBehaviorBoolean.True;
  {$ENDIF}
  VertScrollBoxScroll.OnResize := ContentResize;
  VertScrollBoxScroll.OnViewportPositionChange := ScrollViewportChanged;
  BuildPage;
end;

procedure TSettingsView.SetGamePreview(const PageId, GameTitle: string; Source: TShaderBitmap);
begin
  if (PageId = '') or (Source = nil) then
    Exit;
  // The game is paused. Capture the original pixels once, before any effects.
  // Assign alone could share a texture written in place by the Vulkan bridge.
  var Frame := TBitmap.Create;
  try
    try
      var Pixels := Source.FrameBitmap;
      if Pixels.IsEmpty then
        Exit;
      Frame.SetSize(Pixels.Width, Pixels.Height);
      Frame.CopyFromBitmap(Pixels);
      FGameFrameRegions := Copy(Source.ScreenRegions);
    except
      // An unavailable GPU surface must not prevent opening settings.
      on E: Exception do
        Exit;
    end;
    FGameFrame.Free;
    FGameFrame := Frame;
    Frame := nil;
    FGameFramePage := PageId;
    FGameFrameName := GameTitle;
    FGamePaletteIndex := -1;
  finally
    Frame.Free;
  end;
end;

procedure TSettingsView.BuildVideoPreview;
begin
  var PreviousGroup := FGroup;
  var PreviousDefinition := FContext.CurrentGroup;
  FContext.Heading('GroupPreview', 'Preview', True);
  FPreviewGroup := FGroup;
  AddSettingsControl(FContext, 'Row160144', '160 × 144',
    'Preview of the selected palette and shader settings.', TSettingsRowKind.Preview,
    function(Row: TSettingsRowView): TControl
    begin
      Row.CustomLayout := True;
      Row.Panel.Padding.Rect := TRectF.Empty;
      FPreviewRow := Row.Panel;
      Row.Text.Visible := False;
      var Template := TSettingsPreviewTemplate(Row.Template);
      if FPaletteProvider <> nil then
        FPreview := FPaletteProvider.CreatePreview(Template, PalettePreviewContext)
      else
        FPreview := TSettingsPreview.Create(Template);
      if FPreview = nil then
        raise EInvalidOperation.Create('Palette preview provider returned no control');
      if (FGameFrame <> nil) and SameText(FPage, FGameFramePage) then
      begin
        TShaderBitmap(FPreview).Bitmap.Assign(FGameFrame);
        TShaderBitmap(FPreview).ScreenRegions := FGameFrameRegions;
      end
      else if FPaletteProvider = nil then
        TSettingsPreview(FPreview).SetColorPattern;
      FPreview.Parent := Template.LayoutPalettePreviewSlot;
      FPreview.Align := TAlignLayout.Client;
      FShaderStatus := Template.LabelShaderStatus;
      FShaderStatus.Parent := FPreviewGroup;
      Result := FPreview;
    end);
  FGroup := PreviousGroup;
  FContext.CurrentGroup := PreviousDefinition;
end;

function TSettingsView.PalettePreviewContext: TSettingsPalettePreviewContext;
begin
  Result := Default(TSettingsPalettePreviewContext);
  Result.SystemId := FPaletteSystemId;
  Result.Palette := FPaletteDefinition;
  if SameText(FPage, FGameFramePage) then
  begin
    Result.SourceFrame := FGameFrame;
    Result.SourcePaletteIndex := FGamePaletteIndex;
  end;
  Result.SelectedIndex := -1;
  if FPalette <> nil then
    Result.SelectedIndex := FPalette.ItemIndex;
end;

procedure TSettingsView.DisconnectPreview;
begin
  if FPreview is TShaderBitmap then
    if FPaletteProvider <> nil then
      FPaletteProvider.DisconnectPreview(TShaderBitmap(FPreview), PalettePreviewContext)
    else
      TShaderBitmap(FPreview).Mode := TBitmapShaderMode.Original;
  FPreview := nil;
  FPaletteProvider := nil;
  FPaletteDefinition := nil;
  FPaletteSystemId := '';
end;

procedure TSettingsView.BuildPalettePreview(Palette: TChoiceSetting);
begin
  if not TryPlatformPalettePreview(CurrentCoreId, FPaletteProvider) then
    Exit;
  for var Binding in FFields do
    if Binding.Definition = Palette then
      FPalette := TComboBox(Binding.Control);
  if FPalette = nil then
  begin
    FPaletteProvider := nil;
    Exit;
  end;
  FPaletteDefinition := Palette;
  FPaletteSystemId := CurrentCoreId;
  if SameText(FPage, FGameFramePage) and (FGamePaletteIndex < 0) then
    FGamePaletteIndex := Palette.SelectionIndex;
  SetChangeHandler(FPalette, PreviewChange);
  if FScaling <> nil then
    SetChangeHandler(FScaling, PreviewChange);
  BuildVideoPreview;
  FPaletteProvider.UpdatePreview(TShaderBitmap(FPreview), PalettePreviewContext);
  if FScaling <> nil then
    TShaderBitmap(FPreview).DisableInterpolation := FScaling.ItemIndex = 0;
end;

function TSettingsView.ShaderTrack(const Name, Caption, Description, Key: string; Default, Minimum, Maximum: Integer): TTrackBar;
begin
  FNextKind := TSettingsRowKind.Track;
  var Definition := FContext.AddSlider(Name, Caption, Description, 'Shaders', Key,
    Default, Minimum, Maximum, 1, True);
  if Key = 'LCDResponseMS' then
    Definition.UnitCaption := 'ms'
  else
    Definition.UnitCaption := '%';
  Result := TTrackBar(FFields.Last.Control);
  Result.Frequency := 1;
  Result.Tracking := True;
  SetChangeHandler(Result, ShaderParameterChange);
  ShaderParameterChange(Result);
end;

procedure TSettingsView.ShaderParameterChange(Sender: TObject);
begin
  for var Binding in FFields do
    if Binding.Control = Sender then
    begin
      var Definition := TSliderSetting(Binding.Definition);
      if Binding.RowView.ValueLabel <> nil then
        Binding.RowView.ValueLabel.Text := IntToStr(Round(TTrackBar(Sender).Value)) +
          IfThen(Definition.UnitCaption = '%', '%', ' ' + Translate(Definition.UnitCaption));
      Break;
    end;
  if FBuilding then
    Exit;
  StorePage;
  UpdateShaderPreview;
end;

procedure TSettingsView.ShaderFileChange(Sender: TObject);
begin
  if FBuilding then
    Exit;
  StorePage;
  UpdateShaderPreview;
end;

procedure TSettingsView.ResetShaderParameters(Sender: TObject);
begin
  if FBuilding or not FPreviewShaderLoaded or (Length(FShaderParameterFields) = 0) then
    Exit;
  FBuilding := True;
  try
    for var Field in FShaderParameterFields do
    begin
      // An absent override also follows a changed default in a newer shader.
      if FPicture <> nil then
        FPicture.RememberField(Field.Definition);
      Field.Definition.Draft.DeleteKey(Field.Section, Field.Key);
      if FPicture <> nil then
        FPicture.TrackField(Field.Definition);
      Field.Load;
    end;
  finally
    FBuilding := False;
  end;
  CustomParameterChange(Sender);
  LabelStatus.Text := Translate('Click Apply to save changes.');
end;

procedure TSettingsView.CustomParameterChange(Sender: TObject);
begin
  if FBuilding or not FPreviewShaderLoaded then
    Exit;
  // ConfigurationChange has already written the new value to this draft.
  TShaderBitmap(FPreview).RefreshShaderParameters(FSession.Drafts[FPage]);
end;

procedure ReleaseSettingRow(R: TSettingsRowView);
begin
  DisconnectSettingsControl(R.Panel);
  R.Panel.Visible := False;
  R.Panel.Parent := nil;
  R.Template.Name := '';
  R.Template.Release;
end;

procedure TSettingsView.UpdateShaderParameterRows;
begin
  if (FShaderFileField = nil) or (FVideoGroup = nil) then
    Exit;
  var Preview := TShaderBitmap(FPreview);
  var PreviousGroup := FGroup;
  var PreviousDefinition := FContext.CurrentGroup;
  var PreviousRow := FLastRow;
  var PreviousDraft := FContext.Draft;
  var WasBuilding := FBuilding;
  FBuilding := True;
  FVideoGroup.BeginUpdate;
  try
    // Keep the file editor alive while its text is changing or the picker
    // callback is running. Only the parameter rows belong to the old file.
    for var Field in FShaderParameterFields do
    begin
      var R := Field.RowView;
      if PreviousRow = R then
        PreviousRow := nil;
      ReleaseSettingRow(R);
      FContext.Definition.RemoveField(Field.Definition);
      FFields.Remove(Field);
      FRows.Remove(R);
    end;
    FShaderParameterFields := nil;
    if FPreviewShaderLoaded then
    begin
      FGroup := FVideoGroup;
      FContext.CurrentGroup := FShaderFileField.Definition.Group;
      FContext.Draft := FShaderFileField.Definition.Draft;
      var Index := FShaderFileField.Row.Index;
      for var Param in Preview.ShaderParameters do
      begin
        var Format: string := '0';
        if Param.Digits > 0 then
          Format := Format + '.' + StringOfChar('#', Param.Digits);
        var Detail := Param.Name + '   ·   ' + FormatFloat(Format, Param.Minimum) + ' … ' +
          FormatFloat(Format, Param.Maximum) + '   ·   Δ ' + FormatFloat(Format, Param.Step);
        var Definition := FContext.AddSlider('RowShaderParam' + Param.Name, Param.Caption, Detail,
          Preview.ParameterSection, Param.Name, Param.Initial, Param.Minimum, Param.Maximum, 1, False, Param.Step);
        Definition.DecimalDigits := Param.Digits;
        Definition.OnChange := CustomParameterChange;
        var Field := FFields.Last;
        FShaderParameterFields := FShaderParameterFields + [Field];
        var Slider := TSettingsTrackBar(Field.Control);
        Slider.Tracking := True;
        Slider.SmallChange := Param.Step;
        TSliderSettingsBinding(Field).UpdateValueLabel;
        Inc(Index);
        Field.Row.Index := Index;
      end;
      if FShaderResetRow <> nil then
      begin
        FShaderResetRow.Panel.Index := Index + 1;
        var Title := Translate('Shader');
        if not FPreviewShaderFile.StartsWith('content://', True) then
          Title := Title + ' · ' + ExtractFileName(FPreviewShaderFile);
        FShaderResetRow.Title.Text := Title;
        FShaderResetRow.Panel.TagString := Title + ' #pragma parameter ' + Translate('Reset');
      end;
    end;
  finally
    FContext.Draft := PreviousDraft;
    FContext.CurrentGroup := PreviousDefinition;
    FGroup := PreviousGroup;
    FLastRow := PreviousRow;
    FVideoGroup.EndUpdate;
    FBuilding := WasBuilding;
  end;
  if not FBuilding then
    SearchChange(FSearch);
end;

procedure TSettingsView.UpdateShaderPreview(ReloadFile: Boolean);
begin
  if not (FPreview is TShaderBitmap) then
    Exit;
  var Preview := TShaderBitmap(FPreview);
  var Draft := FSession.Drafts[FPage];
  Preview.Backend := ReadVideoBackend(Draft);
  var Options := TBitmapShaderSettings.Default;
  Options.ScanlineStrength := Draft.ReadInteger('Shaders', 'Scanlines', 35) / 100;
  Options.Curvature := Draft.ReadInteger('Shaders', 'Curvature', 8) / 100;
  Options.MaskStrength := Draft.ReadInteger('Shaders', 'Mask', 65) / 100;
  Options.Glow := Draft.ReadInteger('Shaders', 'Glow', 20) / 100;
  Options.LCDGridStrength := Draft.ReadInteger('Shaders', 'LCDGrid', 35) / 100;
  Options.LCDResponseMS := Draft.ReadInteger('Shaders', 'LCDResponseMS', 65);
  Options.Gamma := Draft.ReadInteger('Shaders', 'Gamma', 100) / 100;
  Options.Saturation := Draft.ReadInteger('Shaders', 'Saturation', 100) / 100;
  Options.Temperature := Draft.ReadInteger('Shaders', 'Temperature', 100) / 100 - 1;
  Preview.Settings := Options;
  Preview.DisableInterpolation := Draft.ReadString('Video', 'Filter', 'nearest') = 'nearest';
  var Effect := Draft.ReadString('Shaders', 'Mode', 'off');
  var NextMode := TBitmapShaderMode.Original;
  if Effect = 'scanlines' then
    NextMode := TBitmapShaderMode.Scanlines
  else if Effect = 'crt' then
    NextMode := TBitmapShaderMode.CRT
  else if Effect = 'lcd' then
    NextMode := TBitmapShaderMode.LCD
  else if Effect = 'color' then
    NextMode := TBitmapShaderMode.ColorCorrection;
  var Status := FShaderStatus;
  var WasStatusVisible := Status.Visible;
  if Effect = 'custom' then
  begin
    var FileName := Draft.ReadString('Shaders', 'File', '').Trim;
    if ReloadFile or (FileName <> FPreviewShaderFile) or (not FPreviewShaderLoaded and not Status.Visible) then
    begin
      FPreviewShaderFile := FileName;
      FPreviewShaderLoaded := False;
      Status.Visible := False;
      Status.Hint := '';
      Status.ShowHint := False;
      if FileName <> '' then
      begin
        var ShaderError: string;
        FPreviewShaderLoaded := Preview.TryLoadConfiguredShader(FileName, ShaderError, Draft);
        if not FPreviewShaderLoaded then
        begin
          Status.Text := Translate('Cannot preview this shader. Check the shader file.');
          Status.Hint := ShaderError;
          Status.ShowHint := True;
          Status.Visible := True;
        end;
      end
      else
      begin
        Status.Text := Translate('Choose a shader file to see the preview.');
        Status.Visible := True;
      end;
      UpdateShaderParameterRows;
      // On narrow screens the preview may be below the visible settings.
      if FShaderFileField <> nil then
      begin
        var Detail := FShaderFileField.RowView.Detail;
        if (FileName <> '') and not FPreviewShaderLoaded then
        begin
          Detail.Text := Translate('Cannot load this shader. Games will run without it.');
          Detail.TextSettings.FontColor := $FFFFA89E;
          Detail.Opacity := 1;
        end
        else
        begin
          Detail.Text := Translate(FShaderFileField.Definition.Description);
          {$IFDEF VULKAN_POST}
          Detail.Text := Detail.Text.Replace('.shader.json', '.glsl, .frag, .spv, .pasm, .pas, .shader.json');
          {$ENDIF}
          Detail.TextSettings.FontColor := TAlphaColors.White;
          Detail.Opacity := 0.72;
        end;
      end;
    end;
    if FPreviewShaderLoaded then
      NextMode := TBitmapShaderMode.Custom;
  end
  else
    Status.Visible := False;
  Preview.Mode := NextMode;
  if (Status.Visible <> WasStatusVisible) and not FBuilding then
    Resize;
end;

procedure TSettingsView.ClearPathClick(Sender: TObject);
begin
  for var R in FRows do
    if R.Clear = Sender then
    begin
      TEdit(R.Editor).Text := '';
      Exit;
    end;
end;

procedure TSettingsView.InitializeRuntimeControls;
type
  TControlClass = class of TControl;

  function CreateInSlot(Slot: TLayout; Kind: TControlClass): TControl;
  begin
    Result := Kind.Create(Self);
    Result.Name := Copy(Kind.ClassName, 2, MaxInt) + string(Slot.Name).Substring(6).Replace('Slot', '');
    Result.Parent := Slot.Parent;
    Result.Size.Size := Slot.Size.Size;
    Result.Margins.Assign(Slot.Margins);
    Result.Align := Slot.Align;
    Result.Index := Slot.Index;
    Slot.Visible := False;
  end;

begin
  FSearch := TEdit(CreateInSlot(LayoutSettingsSearchSlot, TSearchEdit));
  FSearch.TextPrompt := Translate('Search this section');
  FPagePicker := TComboBox(CreateInSlot(LayoutSettingsPagePickerSlot, TSettingsComboBox));
  for var Category := Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO to High(SettingsCategoryNames) do
    if ((FFixedPlatformPage = '') or IsPlatformCategory(Category)) and
      ((Category <> SETTINGS_CATEGORY_ACHIEVEMENTS) or (FAchievementAccount <> nil)) then
      FPagePicker.Items.Add(Translate(SettingsCategoryNames[Category]));
  FPlatformSearch := TEdit(CreateInSlot(LayoutPlatformSearchSlot, TSearchEdit));
  FPlatformPicker := TComboBox(CreateInSlot(LayoutPlatformPickerSlot, TSettingsComboBox));
  FCategoryIcons[0] := PathCategoryGeneral;
  FCategoryIcons[1] := PathCategoryLibrary;
  FCategoryIcons[2] := PathCategoryVideoAudio;
  FCategoryIcons[3] := PathCategoryControls;
  FCategoryIcons[4] := PathCategoryPeripherals;
  FCategoryIcons[SETTINGS_CATEGORY_SCRAPING] := PathCategoryScraping;
  FCategoryIcons[SETTINGS_CATEGORY_ACHIEVEMENTS] := PathCategoryAchievements;
end;

destructor TSettingsView.Destroy;
begin
  FBuilding := True;
  FreeAndNil(FPicture);
  if Assigned(FInvalidate) then
    FInvalidate();
  // FMX may reject a second named frame during inherited Create, before
  // the page collections and the builder have been constructed.
  if FContext <> nil then
  begin
    CancelCapture;
    ReleasePage;
  end;
  FContext.Free;
  FFields.Free;
  FRows.Free;
  FGroups.Free;
  FBindingDevices.Free;
  FBlockControls.Free;
  FSelections.Free;
  FDevices.Free;
  FGameFrame.Free;
  FSession.Free;
  FNavigation.Free;
  FInput.Free;
  inherited;
end;

procedure TSettingsView.BuildPage(PreserveScroll: Boolean);
begin
  var Draft: TMemIniFile := nil;
  var Before := TStringList.Create;
  try
    FPageBuildError := '';
    try
      Draft := FSession.Drafts[FPage];
      Draft.GetStrings(Before);
      BuildPageContent(PreserveScroll);
      ButtonApply.Enabled := not (FDetectingFolders or FSigningIn);
      ButtonReset.Enabled := True;
      ButtonRefresh.Enabled := FInput <> nil;
    except
      on E: Exception do
      begin
        FPageBuildError := E.ClassName + ': ' + E.Message;
        FBuilding := True;
        try
          // Drop partially rendered controls before their definitions. ReleasePage
          // disconnects events and capture and retires the controls through FMX.
          ReleasePage;
          if Draft <> nil then
          begin
            Draft.Clear;
            Draft.SetStrings(Before);
          end;
          FGroup := nil;
          FPreviewGroup := nil;
          FAutosaveMinutes := nil;
          FVolumeValue := nil;
          FNextKind := TSettingsRowKind.Standard;
          LabelConfigurationNotice.Text := '';
          PanelConfigurationNotice.Visible := False;
          LabelStatus.Text := Translate('Unable to build the settings page.');
          ButtonApply.Enabled := False;
          ButtonReset.Enabled := False;
          ButtonRefresh.Enabled := False;
        finally
          FBuilding := False;
        end;
        Resize;
      end;
    end;
  finally
    Before.Free;
  end;
  if FPicture <> nil then
    PaintBoxSettings.Repaint;
end;

// Most platform names are proper names. Avoid a linear TLang scan for
// every missing key when constructing either platform selector.
function PlatformCaption(const Name: string): string;
begin
  if FormStyles.HasTranslationKey(Name) then
    Exit(Translate(Name));
  Result := Name;
end;

function AudioDeviceChoices(Kind: TAudioDeviceKind; const Selected: string): TArray<TSettingsChoiceItem>;
begin
  Result := [SettingChoice('System default', '')];
  var Devices := ListPlatformAudioDevices(Kind, Selected);
  var Found := Selected = '';
  for var Index := 0 to High(Devices) do
  begin
    var Device := Devices[Index];
    var Caption := Device.Name;
    var Occurrence := 1;
    for var Previous := 0 to Index - 1 do
      if SameText(Device.Name, Devices[Previous].Name) then
        Inc(Occurrence);
    if Occurrence > 1 then
      Caption := Caption + ' (' + IntToStr(Occurrence) + ')';
    Result := Result + [SettingChoice(Caption, Device.EndpointId)];
    Found := Found or SameText(Device.EndpointId, Selected);
  end;
  if not Found then
    Result := Result + [SettingChoice('Unavailable device', Selected)];
end;

procedure TSettingsView.BuildAudioDevices;

  function InitialChoices(Kind: TAudioDeviceKind; const Selected: string): TArray<TSettingsChoiceItem>;
  begin
    if not FPictureMode then
      Exit(AudioDeviceChoices(Kind, Selected));
    // Preserve the saved endpoint if the user leaves before enumeration ends.
    Result := [SettingChoice('System default', '')];
    if Selected <> '' then
      Result := Result + [SettingChoice('Loading...', Selected)];
  end;

begin
  var OutputId := FContext.Draft.ReadString('Audio', AUDIO_OUTPUT_DEVICE_KEY, '');
  var MicId := FContext.Draft.ReadString('Audio', AUDIO_MICROPHONE_DEVICE_KEY, '');
  FContext.AddChoice('RowAudioOutputDevice', 'Audio output device',
    'Plays RetroMul audio through the selected device.', 'Audio', AUDIO_OUTPUT_DEVICE_KEY,
    InitialChoices(TAudioDeviceKind.Playback, OutputId), '');
  var Playback := FFields.Last;
  FContext.AddChoice('RowMicrophoneDevice', 'Microphone device',
    'Microphone input for supported games.', 'Audio', AUDIO_MICROPHONE_DEVICE_KEY,
    InitialChoices(TAudioDeviceKind.Capture, MicId), '');
  var Microphone := FFields.Last;
  if not FPictureMode then
    Exit;

  Playback.Control.Enabled := False;
  Microphone.Control.Enabled := False;
  var Request := FAudioDeviceRequest;
  var Alive: TFunc<Boolean> := FAlive;
  TThread.CreateAnonymousThread(
    procedure
    var
      Outputs, Inputs: TArray<TSettingsChoiceItem>;
      Error: string;
    begin
      try
        Outputs := AudioDeviceChoices(TAudioDeviceKind.Playback, OutputId);
        Inputs := AudioDeviceChoices(TAudioDeviceKind.Capture, MicId);
      except
        on E: Exception do
          Error := E.Message;
      end;
      TThread.ForceQueue(nil,
        procedure
        begin
          if not Alive() then
            Exit;
          if Request <> FAudioDeviceRequest then
            Exit;
          if Error <> '' then
          begin
            LabelStatus.Text := Error;
            Outputs := [SettingChoice('System default', '')];
            Inputs := [SettingChoice('System default', '')];
            if OutputId <> '' then
              Outputs := Outputs + [SettingChoice('Unavailable device', OutputId)];
            if MicId <> '' then
              Inputs := Inputs + [SettingChoice('Unavailable device', MicId)];
          end;
          var WasBuilding := FBuilding;
          FBuilding := True;
          try
            TChoiceSetting(Playback.Definition).Items := Outputs;
            TChoiceSetting(Microphone.Definition).Items := Inputs;
            Playback.Load;
            Microphone.Load;
            Playback.Control.Enabled := True;
            Microphone.Control.Enabled := True;
          finally
            FBuilding := WasBuilding;
          end;
          PaintBoxSettings.Repaint;
        end);
    end).Start;
end;

procedure TSettingsView.BuildPageContent(PreserveScroll: Boolean);
begin
  var Position := VertScrollBoxScroll.ViewportPosition;
  var Complete := False;
  FBuilding := True;
  VertScrollBoxScroll.BeginUpdate;
  LayoutSettingsMainColumn.BeginUpdate;
  LayoutSettingsPreviewColumn.BeginUpdate;
  try
    FPagePicker.ItemIndex := FCategory - Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO;
    CancelCapture;
    FAutosaveMinutes := nil;
    FVolumeValue := nil;
    DisconnectPreview;
    FPreviewShaderFile := '';
    FPreviewShaderLoaded := False;
    ReleasePage;
    FContext.PageId := FPage;
    FContext.Draft := FSession.Drafts[FPage];
    FGroup := nil;
    FHeight := 0;
    LabelStatus.Text := Translate('Click Apply to save changes.');
    if FCategory = SETTINGS_CATEGORY_GENERAL then
    begin
      Heading('GroupAppearance', 'Appearance');
      Combo('RowLanguage', 'Language', 'Detected on first launch. Your selection is saved.', 'General', 'Language', ['English', 'Русский', 'Português'], ['en', 'ru', 'pt'], 'en');
      PathEdit('RowTranslationfile', 'Translation file', 'Overrides the selected language. Leave empty to use the built-in' + ' translation.', 'General', 'TranslationFile', '',
        False);
      FContext.AddAction('RowTranslationtemplate', 'Translation template',
        'Save all original strings to a UTF-8 file for translation.',
        'Save translation template', SaveTemplateClick);
      FContext.AddInformation('RowTheme', 'Theme',
        'RetroMul dark theme with a purple accent.', 'Dark · RetroMul');

      Heading('GroupDuringgameplay', 'During gameplay');
      Check('RowPausewhenfocusislost', 'Pause when focus is lost', 'When switching to another application.', 'General', 'PauseOnFocusLoss', True);
      {$IFDEF ISMOBILE}
      Check('RowPauseOnStartup', 'Pause on startup', PauseOnStartupDescription,
        'General', 'StartPaused', False);
      {$ELSE}
      Check('RowStartinfullscreen', 'Start in full screen', 'Open games in full screen.', 'General', 'StartFullscreen', False);
      {$ENDIF}
      Heading('GroupAutosave', 'Autosave');
      Check('RowAutosaveonexit', 'Autosave on exit', 'Save when closing a game or the application.', 'General', 'AutosaveOnExit', True);
      FNextKind := TSettingsRowKind.Interval;
      var Periodic := Check('RowAutosaveeveryNminutes', 'Autosave every N minutes', 'Overwrite the autosave slot at the selected interval.', 'General', 'AutosavePeriodic', False);
      var PeriodicDefinition := TBooleanSetting(FFields.Last.Definition);
      var IntervalRow := FLastRow;
      var IntervalTemplate := TSettingsIntervalTemplate(IntervalRow.Template);
      FAutosaveMinutes := TSettingsSpinBox.Create(IntervalRow.Template);
      FAutosaveMinutes.Parent := IntervalTemplate.LayoutAutosaveMinutesSlot;
      FNextRow := IntervalRow;
      FNextEditor := FAutosaveMinutes;
      var Minutes := FContext.AddInteger('AutosaveMinutes', 'Autosave interval', '',
        'General', 'AutosaveMinutes', AUTOSAVE_DEFAULT_MINUTES, AUTOSAVE_MAX_MINUTES);
      Minutes.Min := 1;
      FAutosaveMinutes.Align := TAlignLayout.Client;
      FAutosaveMinutes.Enabled := Periodic.IsChecked;
      Minutes.EnabledWhen := PeriodicDefinition.IsTrue();
      Heading('GroupOnscreenbuttons', 'On-screen buttons');
      Combo('RowVirtualGamepadVisibility', 'Virtual gamepad',
        'Automatic hides the gamepad on desktop and follows the selected input device on mobile. Show and Hide override automatic display.',
        'General', 'VirtualGamepadVisibility', ['Automatic', 'Show', 'Hide'], ['auto', 'show', 'hide'], 'auto');
      var PadScale := Number('RowGamepadscale', 'Gamepad scale (%)', '50-200%. Limited by available screen space.', 'General', 'GamepadScale', 100, 200);
      TIntegerSetting(FFields.Last.Definition).Min := 50;
      PadScale.Min := 50;
      PadScale.Value := Max(50, PadScale.Value);
      Number('RowBottominset', 'Bottom inset', 'Distance from the bottom edge.', 'General', 'ControlBottomInset', 100, 400);
      Check('RowTouchhaptics', 'Touch vibration', 'A short pulse when an on-screen gamepad button is pressed.', 'General', 'TouchHaptics', True);
    end
    else if FCategory = SETTINGS_CATEGORY_LIBRARY then
    begin
      Heading('GroupGamelibrary', 'Game library');
      Combo('RowLibraryview', 'Library view', 'Cover grid or compact list.', 'Library', 'View', ['Covers', 'List'], ['grid', 'list'], 'grid');
      Combo('RowPlatformGrouping', 'Platform grouping', 'Group platforms in the library sidebar.',
        'Library', LibraryPlatformGroupingKey, ['By manufacturer', 'By type'],
        [LibraryPlatformGroupingManufacturer, LibraryPlatformGroupingType], LibraryPlatformGroupingManufacturer);
      Combo('RowCardsize', 'Card size', 'The number of covers per row adapts to the window.', 'Library', 'CardWidth', ['Compact', 'Normal', 'Large'], ['140', '170', '220'], '170');
      {$IFNDEF ISMOBILE}
      Combo('RowGamepadStartup', 'Big Picture at startup', 'When a gamepad is detected.', 'Library', 'GamepadStartup',
        ['Remember last mode', 'Ask', 'Always', 'Never'], ['remember', 'ask', 'always', 'never'], 'remember');
      {$ENDIF}
      Check('RowShowRetroTune', 'Show RetroTune', 'Display the music player in the library.', 'Library', 'ShowRetroTune', True);
      Check('RowShowplatformoncards', 'Show platform on cards', 'Console name below each game cover.', 'Library', 'ShowPlatform', True);
      Check('RowLetternavigation', 'Letter navigation', 'Filter ROMs by their first letter using the column on the left.', 'Library', 'ShowLetters', False);
      Check('RowShowHiddenGames', 'Show hidden games', 'Include games marked as hidden in gamelist.xml.',
        'Library', 'ShowHiddenGames', False);
      Heading('GroupMetadata', 'Metadata');
      FContext.AddInformation('RowCoversanddescriptions', 'Covers and descriptions',
        'Each platform folder lists only formats supported by that platform. Optional gamelist.xml adds descriptions and artwork.', '');
      BuildHiddenGames;
      Heading('GroupPlatformFolders', 'Platform ROM folders');
      FContext.AddAction('RowDetectRomFolders', 'Detect platform folders',
        'Choose a parent folder to fill the platform paths below.',
        'Detect automatically', DetectRomFoldersClick);
      var FolderCaptions: array[TPlatformKind] of string;
      var FolderTitle := Translate('ROM folder');
      for var Kind := Low(TPlatformKind) to High(TPlatformKind) do
        FolderCaptions[Kind] := FolderTitle + ' · ' + Translate(PlatformKindCaption(Kind));
      var DetectTitle := Translate('Detect automatically');
      var Platforms := TPlatformRegistry.All;
      if FPictureMode then
        SetLength(FFolderOptions, Length(Platforms));
      for var I := 0 to High(Platforms) do
      begin
        var Item := Platforms[I];
        var FolderDescription := FolderCaptions[Item.Kind];
        var Names := Item.DetectableFolderNames;
        if Length(Names) > 0 then
          FolderDescription := FolderDescription + ' · ' + DetectTitle +
            ' (' + string.Join(', ', Names) + ')';
        var Path := FContext.AddPath('RowRomFolder' + Item.Folder.Substring(0, 1).ToUpper + Item.Folder.Substring(1),
          Item.Name.Replace(' (experimental)', ''),
          FolderDescription, 'RomFolders', Item.Id, '', True);
        if FPictureMode then
        begin
          FFolderOptions[I].Folder := Path;
          FFolderOptions[I].Id := Path.Id;
          FFolderOptions[I].Title := PlatformCaption(Path.Caption);
          FFolderOptions[I].Detail := FolderDescription;
          FFolderOptions[I].Destination := -1;
        end;
      end;
    end
    else if FCategory = SETTINGS_CATEGORY_SCRAPING then
      BuildScrapingSettings
    else if FCategory = SETTINGS_CATEGORY_ACHIEVEMENTS then
      BuildAchievementSettings
    else
    begin
      var SettingsPlatform := SettingsPlatforms.Find(FPage);
      if SettingsPlatform = nil then
      begin
        LabelStatus.Text := Translate('No platforms found');
        Exit;
      end;
      FContext.PageId := FPage;
      FContext.Draft := FSession.Drafts[FPage];
      if FInput <> nil then
        LoadInputBindings(FInput, FSession.Drafts[FPage], CurrentCoreId);
      if FCategory = SETTINGS_CATEGORY_VIDEO_AUDIO then
      begin
        Heading('GroupVideo', 'Video');
        FVideoGroup := FGroup;
        var VideoDefinition := FContext.CurrentGroup;
        Heading('GroupAudio', 'Audio');
        var AudioGroup := FGroup;
        var AudioDefinition := FContext.CurrentGroup;

        FGroup := nil;
        FContext.CurrentGroup := nil;
        SettingsPlatform.Configuration(FContext);
        FGroup := FVideoGroup;
        FContext.CurrentGroup := VideoDefinition;
        var Backend := Combo('RowGraphicsBackend', 'Graphics backend',
          'Controls frame output and shaders. Automatic selection prefers Vulkan when available.',
          'Video', VIDEO_BACKEND_KEY,
          ['Automatic selection', {$IFDEF VULKAN_POST}'Vulkan', {$ENDIF}
          Format(Translate('Standard (%s)'), [FMXBackendName])],
          ['auto', {$IFDEF VULKAN_POST}'vulkan', {$ENDIF}'fmx'], 'auto');
        SetChangeHandler(Backend, PortChange);
        Combo('RowFrameScale', 'Frame scale',
          'Stretch fills the game area without preserving proportions. Fixed scales are reduced if they do not fit.',
          'Video', 'FrameScale',
          ['Proportional', 'Stretch', 'Original within window', 'x2', 'x3', 'x4', 'x5', 'x6', 'x7', 'x8', 'x9', 'x10'],
          ['0', IntToStr(FRAME_SCALE_STRETCH), '1', '2', '3', '4', '5', '6', '7', '8', '9', '10'], '0');
        var Scaling := Combo('RowImagescaling', 'Image scaling', 'Nearest neighbor preserves sharp pixels; smoothing softens the i' + 'mage.', 'Video', 'Filter',
          ['Nearest neighbor', 'Smoothing'], ['nearest', 'linear'], 'nearest');
        FScaling := Scaling;
        SetChangeHandler(Scaling, PreviewChange);
        SettingsPlatform.Video(FContext);
        FGroup := FVideoGroup;
        FContext.CurrentGroup := VideoDefinition;
        var ShaderMode := Combo('RowShaderMode', 'Shader', 'Display effect for this platform.', 'Shaders', 'Mode', ['Off', 'Scanlines', 'CRT', 'LCD', 'Color correction',
            'Custom'], ['off', 'scanlines', 'crt', 'lcd', 'color', 'custom'], 'off');
        SetChangeHandler(ShaderMode, PortChange);
        var Effect := FSession.Drafts[FPage].ReadString('Shaders', 'Mode', 'off');
        if (Effect = 'scanlines') or (Effect = 'crt') then
          ShaderTrack('RowShaderScanlines', 'Scanline strength (%)', 'Darkening between scanlines.', 'Scanlines', 35, 0, 100);
        if Effect = 'crt' then
        begin
          ShaderTrack('RowShaderCurvature', 'CRT curvature (%)', 'Screen curvature.', 'Curvature', 8, 0, 30);
          ShaderTrack('RowShaderMask', 'CRT mask (%)', 'Phosphor mask strength.', 'Mask', 65, 0, 100);
          ShaderTrack('RowShaderGlow', 'CRT glow (%)', 'Phosphor glow strength.', 'Glow', 20, 0, 100);
        end;
        if Effect = 'lcd' then
        begin
          ShaderTrack('RowShaderLCDGrid', 'LCD grid (%)', 'Pixel grid strength.', 'LCDGrid', 35, 0, 100);
          ShaderTrack('RowShaderLCDResponse', 'LCD response (ms)', 'Set to zero to disable image persistence.', 'LCDResponseMS', 65, 0, 500);
        end;
        if Effect = 'custom' then
        begin
          var ShaderFile := FContext.AddPath('RowShaderFile', 'Custom shader file',
            'Absolute path or path relative to Documents (.shader.json).', 'Shaders', 'File', '', False);
          ShaderFile.PickerTitle := ShaderFile.Caption;
          ShaderFile.FileFilter := Translate('Custom shaders') +
            '|*.shader.json;*.hlsl;*.fx;*.glsl;*.frag;' +
            {$IFDEF VULKAN_POST}
            '*.spv;*.pasm;*.pas;' +
            {$ENDIF}
            '*.metal;*.sksl|' + Translate('All files|*.*');
          ShaderFile.OnChange := ShaderFileChange;
          FShaderFileField := FFields.Last;
          {$IFDEF ISMOBILE}
          TEdit(FShaderFileField.Control).ReadOnly := False;
          {$ENDIF}
          FContext.AddAction('RowResetShaderParameters', 'Shader', '#pragma parameter', 'Reset', ResetShaderParameters);
          FShaderResetRow := FLastRow;
          FShaderResetRow.Editor.Name := 'ButtonResetShaderParameters';
        end;
        if (Effect = 'color') or (Effect = 'custom') then
        begin
          ShaderTrack('RowShaderGamma', 'Gamma (%)', '100 is neutral.', 'Gamma', 100, 25, 400);
          ShaderTrack('RowShaderSaturation', 'Saturation (%)', '100 is neutral.', 'Saturation', 100, 0, 200);
          ShaderTrack('RowShaderTemperature', 'Color temperature', '100 is neutral; lower is cooler, higher is warmer.', 'Temperature', 100, 0, 200);
        end;
        if FPreview = nil then
          BuildVideoPreview;
        FGroup := AudioGroup;
        FContext.CurrentGroup := AudioDefinition;
        var BackendItems: TArray<TSettingsChoiceItem> := nil;
        for var Kind in AudioBackendChoices do
        begin
          var BackendName := AudioBackendName(Kind);
          BackendItems := BackendItems + [SettingChoice(BackendName, BackendName)];
        end;
        if Length(BackendItems) = 1 then
          BackendItems[0].Caption := '(Auto)';
        FContext.Draft := FSession.Drafts['main'];
        try
          FContext.AddSlider('RowPictureVolume', 'Big Picture sound volume (%)',
            'Menu feedback for Big Picture. Set to 0 to mute.', 'Audio', PictureVolumeKey,
            DefaultPictureVolume, 0, 100, 1, True, 5);
          FContext.AddChoice('RowAudioBackend', 'Audio backend', 'Applies to all games.',
            'Audio', AUDIO_BACKEND_KEY, BackendItems, 'Auto');
          FFields.Last.Control.Enabled := Length(BackendItems) > 1;

          if PlatformSupportsAudioDeviceSelection then
            BuildAudioDevices;
        finally
          FContext.Draft := FSession.Drafts[FPage];
        end;

        FNextKind := TSettingsRowKind.Volume;
        FContext.AddSlider('RowVolume', 'Volume', 'Audio level for the selected platform.', 'Audio', 'Volume', DEFAULT_AUDIO_VOLUME, 0, 100, 100, False);
        var Volume := TTrackBar(FFields.Last.Control);
        FVolumeValue := FLastRow.ValueLabel;
        SetChangeHandler(Volume, VolumeChange);
        VolumeChange(Volume);
        SettingsPlatform.Audio(FContext);
      end
      else if FCategory = SETTINGS_CATEGORY_CONTROLS then
      begin
        Heading('GroupController', 'Controller');
        var Count := SettingsPlatform.PlayerCount(FSession.Drafts[FPage]);
        FPlayer := EnsureRange(FPlayer, 0, Count - 1);
        var Players: TArray<string>;
        SetLength(Players, Count);
        for var i := 0 to Count - 1 do
          Players[i] := Translate('Player ') + IntToStr(i + 1);
        FContext.AddSelection('RowPlayer', 'Player', 'Bindings are saved separately for each player.',
          Players, FPlayer, PlayerChange);
        var ControllerGroup := FGroup;
        var ControllerDefinition := FContext.CurrentGroup;
        Heading('GroupAnalogControls', 'Analog controls');
        Number('RowAnalogButtonRamp', 'Analog button ramp (ms)',
          'Time for keyboard and on-screen buttons to reach full analog travel. 0 is immediate. Physical device buttons and axes are unaffected.',
          'AnalogControls', 'ButtonRampMs', 160, 5000);
        Check('RowSteeringAutoCenter', 'Steering auto-center',
          'Return the wheel to center after releasing keyboard or on-screen steering buttons. Physical device bindings are unaffected.',
          'AnalogControls', 'SteeringAutoCenter', False);
        FGroup := ControllerGroup;
        FContext.CurrentGroup := ControllerDefinition;
        BuildPort(FPlayer, Translate('Bindings · player ') + IntToStr(FPlayer + 1));
      end
      else if PlatformSettingsDevices(CurrentCoreId).HasPortSettings then
      begin
        for var Port := 0 to SettingsPlatform.PeripheralPortCount(FSession.Drafts[FPage]) - 1 do
          BuildPort(Port, Translate('Port ') + IntToStr(Port + 1));
        SettingsPlatform.Peripherals(FContext);
        SettingsPlatform.Expansion(FContext);
      end;

      LabelStatus.Text := Translate('Settings are saved separately for each platform. Core options apply when you next open a ROM.');
      if SettingsPlatform.HasConfiguration then
        LabelStatus.Text := Translate('Configuration changes stay in this draft until you click Apply. Hardware options apply when you next open a ROM.');
    end;
    WireConfigurationChanges;
    Complete := True;
  finally
    try
      if Complete then
      begin
        UpdateShaderPreview;
        UpdateConfigurationNotice;
      end;
    finally
      // Balance every update even when a provider, preview or notice fails.
      // Keep resize callbacks suspended until all containers are settled.
      try
        try
          LayoutSettingsMainColumn.EndUpdate;
        finally
          LayoutSettingsPreviewColumn.EndUpdate;
        end;
      finally
        try
          VertScrollBoxScroll.EndUpdate;
        finally
          FBuilding := False;
        end;
      end;
    end;
  end;
  Resize;
  if PreserveScroll then
    VertScrollBoxScroll.ViewportPosition := TPointF.Create(0, EnsureRange(Position.Y, 0,
        Max(0, VertScrollBoxScroll.ContentBounds.Height - VertScrollBoxScroll.ClientHeight)))
  else
    VertScrollBoxScroll.ViewportPosition := TPointF.Zero;
  SearchChange(FSearch);
end;

procedure TSettingsView.RequestRebuild;
begin
  if FRebuildPending then
    Exit;

  FRebuildPending := True;
  var Alive: TFunc<Boolean> := FAlive;
  TThread.ForceQueue(nil,
    procedure
    begin
      if not Alive() then
        Exit;

      FRebuildPending := False;
      BuildPage(True);
    end);
end;

procedure TSettingsView.BuildHiddenGames;
begin
  Heading('GroupHiddenGames', 'Hidden games');
  var Action := FContext.AddAction('RowEditHiddenGames', 'Manage hidden games', '', 'Edit',
    EditHiddenGamesClick);
  TButton(ControlFor(Action)).Name := 'ButtonEditHiddenGames';
end;

procedure TSettingsView.EditHiddenGamesClick(Sender: TObject);
begin
  if FBuilding then
    Exit;
  var Games := HiddenLibraryGames(FStorage);
  var Play: TProc<THiddenLibraryGame> := nil;
  if Assigned(FOnLaunchHiddenGame) then
    Play := LaunchHiddenGame;
  ShowRetroHiddenGames(Self, Games, UnhideGame, Play);
end;

procedure TSettingsView.UnhideGame(Game: THiddenLibraryGame);
begin
  UnhideLibraryGame(FStorage, Game);
  LabelStatus.Text := Translate('Game is now visible in the library.');
  if Assigned(FOnLibraryCatalogChanged) then
    FOnLibraryCatalogChanged(Self);
end;

procedure TSettingsView.LaunchHiddenGame(Game: THiddenLibraryGame);
begin
  if not FStorage.Exists(Game.Location) then
    raise EInOutError.Create(Translate('ROM file not found.'));
  FOnLaunchHiddenGame(Self, Game);
end;

procedure TSettingsView.WireConfigurationChanges;
begin
  // Providers may refine defaults or limits after creating a field. The
  // choice lists were already populated in RenderField, only reselect here.
  for var Field in FFields do
    if Field is TChoiceSettingsBinding then
      TComboBox(Field.Control).ItemIndex := TChoiceSetting(Field.Definition).SelectionIndex
    else
      Field.Load;
  UpdateConditions;
end;

procedure TSettingsView.ConfigurationChange(Sender: TObject);
begin
  if FBuilding then
    Exit;
  for var F in FFields do
    if F.Control = Sender then
    begin
      if FPicture <> nil then
        FPicture.RememberField(F.Definition);
      if not F.Pull then
        Exit;
      if FPicture <> nil then
        FPicture.TrackField(F.Definition);
      // Multiple panels can edit a shared setting (for example a keyboard
      // connected through different ports). Keep their editors in agreement.
      FBuilding := True;
      try
        for var Other in FFields do
          if (Other <> F) and SameText(Other.Section, F.Section) and SameText(Other.Key, F.Key) then
            Other.Load;
      finally
        FBuilding := False;
      end;
      if FRebuildPending then
        Exit;
      if Assigned(F.Definition.OnChange) then
        F.Definition.OnChange(Sender)
      else if Assigned(F.ChangeHandler) then
        F.ChangeHandler(Sender)
      else if F.Definition.Draft = FSession.Drafts[FPage] then
      begin
        var SettingsPlatform := SettingsPlatforms.Find(FPage);
        if (SettingsPlatform <> nil) and SettingsPlatform.HasConfiguration then
        begin
          LabelStatus.Text := Translate('Configuration changed in the draft. Click Apply to save, or Cancel to discard.');
          StorePage;
          if SettingsPlatform.ChangeConfiguration(FSession.Drafts[FPage], F.Section, F.Key) then
            RequestRebuild
          else
          begin
            FBuilding := True;
            try
              for var Preset in FFields do
                if SameText(Preset.Section, 'Hardware') and SameText(Preset.Key, 'Preset') then
                  Preset.Load;
            finally
              FBuilding := False;
            end;
          end;
          UpdateConfigurationNotice;
        end;
      end;
      UpdateConditions;
      Exit;
    end;
end;

procedure TSettingsView.MeasureConfigurationNotice;
begin
  if not PanelConfigurationNotice.Visible then
    Exit;
  var Layout := TTextLayoutManager.DefaultTextLayout.Create;
  try
    Layout.BeginUpdate;
    Layout.Font.Assign(LabelConfigurationNotice.TextSettings.Font);
    Layout.MaxSize := TPointF.Create(Max(1, PanelConfigurationNotice.Width - 48), 100000);
    Layout.WordWrap := True;
    Layout.Text := LabelConfigurationNotice.Text;
    Layout.EndUpdate;
    LabelConfigurationNotice.Height := Max(24, Ceil(Layout.TextHeight) + 8);
    PanelConfigurationNotice.Height := Min(Max(64, LabelConfigurationNotice.Height + 16),
      Max(64, Min(180, ScaledLayoutSettings.OriginalHeight * 0.25)));
  finally
    Layout.Free;
  end;
  VertScrollBoxConfigurationNotice.RealignContent;
end;

procedure TSettingsView.UpdateConfigurationNotice;
begin
  if FPageBuildError <> '' then
    Exit;
  var SettingsPlatform := SettingsPlatforms.Find(FPage);
  var Text := '';
  if (SettingsPlatform <> nil) and SettingsPlatform.HasConfiguration then
    Text := SettingsPlatform.ConfigurationNotice(FSession.Drafts[FPage]);
  if LabelConfigurationNotice.Text <> Text then
    VertScrollBoxConfigurationNotice.ViewportPosition := TPointF.Zero;
  LabelConfigurationNotice.Text := Text;
  PanelConfigurationNotice.Visible := Text <> '';
  MeasureConfigurationNotice;
end;

function TSettingsView.CurrentCoreId: string;
begin
  var SettingsPlatform := SettingsPlatforms.Find(FPage);
  if SettingsPlatform = nil then
    Exit('');
  Result := SettingsPlatform.CoreId;
end;

procedure TSettingsView.StorePage;
begin
  if FPageBuildError <> '' then
    Exit;
  for var Field in FFields do
    Field.Pull;
  if FEditScraperPassword <> nil then
    WriteScraperPassword(FSession.Drafts['main'], FEditScraperUserName.Text.Trim, FEditScraperPassword.Text);
  if FEditAchievementUserName <> nil then
    FSession.Drafts['main'].WriteString(RAAchievementsSection, 'UserName', FEditAchievementUserName.Text.Trim);
  if (FPage <> 'main') and (FInput <> nil) then
    SaveInputBindings(FInput, FSession.Drafts[FPage]);
end;

procedure TSettingsView.Heading(const Name, Caption: string);
begin
  FContext.Heading(Name, Caption);
end;

procedure TSettingsView.RenderGroup(Group: TSettingsGroup);
begin
  var Template := TSettingsGroupTemplate.Create(nil);
  Template.Name := '';
  InsertComponent(Template);
  var View := TSettingsGroupView.Create;
  FGroups.Add(View);
  View.Definition := Group;
  View.Template := Template;
  View.Panel := Template.PanelSetting;
  View.Title := Template.LabelSettingTitle;
  View.Title.Text := Translate(Group.Caption);
  View.Panel.TagString := View.Title.Text;
  FGroup := View.Panel;
  if Group.Preview then
    FGroup.Parent := LayoutSettingsPreviewColumn
  else
    FGroup.Parent := LayoutSettingsMainColumn;
  FGroup.Position.Y := 0;
  FGroup.OnResize := ContentResize;
  FGroup.Width := VertScrollBoxScroll.Width - 16;
end;

function TSettingsView.Row(const Name, Caption, Description: string; Kind: TSettingsRowKind): TPanel;
begin
  FLastRow := CreateSettingsRow(Self, Kind, Name, Caption, Description);
  FRows.Add(FLastRow);
  Result := FLastRow.Panel;
  Result.Parent := FGroup;
  Result.Position.Y := 0;
  Result.Width := VertScrollBoxScroll.Width - 16;
  Result.OnResize := RowResize;
end;

function TSettingsView.RowView(Panel: TControl): TSettingsRowView;
begin
  Result := nil;
  for var Item in FRows do
    if Item.Panel = Panel then
      Exit(Item);
end;

procedure TSettingsView.ReleasePage;
begin
  Inc(FAudioDeviceRequest);
  if TimerScraperStatus <> nil then
  begin
    TimerScraperStatus.Enabled := False;
    TimerScraperStatus.OnTimer := nil;
  end;
  DisconnectPreview;
  FFolderOptions := nil;
  FLastRow := nil;
  FNextRow := nil;
  FNextEditor := nil;
  FCheckBoxScraperAnonymous := nil;
  FEditScraperUserName := nil;
  if FEditScraperPassword <> nil then
    FEditScraperPassword.Text := '';
  FEditScraperPassword := nil;
  FLabelScraperQuota := nil;
  FLabelScraperFailedQuota := nil;
  FScraperStatusRow := nil;
  FButtonScraperQuota := nil;
  FButtonScraperToggle := nil;
  FButtonScraperPlatform := nil;
  FButtonScraperLogos := nil;
  FEditAchievementUserName := nil;
  if FEditAchievementPassword <> nil then
    FEditAchievementPassword.Text := '';
  FEditAchievementPassword := nil;
  FCheckBoxRememberAchievementPassword := nil;
  FButtonAchievementSignIn := nil;
  FButtonAchievementSignOut := nil;
  FLabelAchievementAccountStatus := nil;
  FScaling := nil;
  FPalette := nil;
  FVideoGroup := nil;
  FPreviewGroup := nil;
  FPreviewRow := nil;
  FShaderStatus := nil;
  FShaderFileField := nil;
  FShaderResetRow := nil;
  FShaderParameterFields := nil;
  FBindingDevices.Clear;
  FBlockControls.Clear;
  FSelections.Clear;
  for var D in FDevices do
    if D.Provider <> nil then
      D.Provider.Disconnect(D.Context, D.Control);
  // Templates own their detached visual roots. Disconnect every root before
  // releasing its owner; queued FMX events must not see obsolete bindings.
  for var R in FRows do
    ReleaseSettingRow(R);
  for var G in FGroups do
  begin
    DisconnectSettingsControl(G.Panel);
    G.Panel.Parent := nil;
    G.Template.Name := '';
    G.Template.Release;
  end;
  FFields.Clear;
  FDevices.Clear;
  FRows.Clear;
  FGroups.Clear;
  if FContext <> nil then
    FContext.Clear;
end;

procedure TSettingsView.SetChangeHandler(Control: TControl; Handler: TNotifyEvent);
begin
  for var Binding in FFields do
    if Binding.Control = Control then
    begin
      Binding.ChangeHandler := Handler;
      Exit;
    end;
  raise EArgumentException.Create('Settings control has no binding');
end;

procedure TSettingsView.UpdateConditions;
begin
  for var F in FFields do
  begin
    if Assigned(F.Definition.EnabledWhen) then
      F.Control.Enabled := F.Definition.EnabledWhen();
    if Assigned(F.Definition.VisibleWhen) then
      F.Row.Visible := F.Definition.VisibleWhen();
  end;
  if not FBuilding then
    SearchChange(FSearch);
end;

function TSettingsView.GetPageDefinition: TSettingsPageDefinition;
begin
  Result := FContext.Definition;
end;

procedure TSettingsView.RenderBlock(Definition: TSettingsBlockDefinition);
begin
  var Kind := TSettingsRowKind.Standard;
  if Definition is TSettingsControlDefinition then
    Kind := TSettingsControlDefinition(Definition).RowKind;
  Row(Definition.Id, Definition.Caption, Definition.Description, Kind);
  var R := FLastRow;
  if Definition is TSettingsAction then
  begin
    var Action := TSettingsAction(Definition);
    var Slot := TSettingsRowTemplate(R.Template).LayoutSettingEditorSlot;
    Slot.Align := TAlignLayout.VertCenter;
    Slot.Margins.Rect := TRectF.Empty;
    Slot.Height := 32;
    var Button := SettingsButton(R.Template);
    Button.Parent := Slot;
    Button.Align := TAlignLayout.Client;
    Button.Text := Translate(Action.ActionCaption);
    Button.OnClick := Action.OnExecute;
    R.Editor := Button;
  end
  else if Definition is TSettingsSelection then
  begin
    var Selection := TSettingsSelection(Definition);
    var Combo := TSettingsComboBox.Create(R.Template);
    Combo.Parent := TSettingsRowTemplate(R.Template).LayoutSettingEditorSlot;
    TControl(Combo.Parent).Margins.Rect := TRectF.Empty;
    Combo.Align := TAlignLayout.Client;
    for var Item in Selection.Items do
      Combo.Items.Add(Translate(Item));
    Combo.ItemIndex := Selection.Index;
    FSelections.Add(Combo, Selection);
    Combo.OnChange := SelectionChange;
    Combo.OnResize := ComboResize;
    ComboResize(Combo);
    R.Editor := Combo;
  end
  else if Definition is TSettingsInformation then
  begin
    var LabelValue := SettingsLabel(R.Template);
    LabelValue.Parent := TSettingsRowTemplate(R.Template).LayoutSettingEditorSlot;
    TControl(LabelValue.Parent).Margins.Rect := TRectF.Empty;
    LabelValue.Align := TAlignLayout.Client;
    LabelValue.Text := Translate(TSettingsInformation(Definition).Text);
    R.Editor := LabelValue;
    if TSettingsInformation(Definition).Text = '' then
    begin
      R.Editors.Visible := False;
      R.CustomLayout := True;
    end;
  end
  else if Definition is TSettingsControlDefinition then
  begin
    var Custom := TSettingsControlDefinition(Definition);
    if Assigned(Custom.Factory) then
      R.Editor := Custom.Factory(R);
  end
  else
    raise EArgumentException.Create('Unsupported settings block: ' + Definition.Id);
  FBlockControls.Add(Definition, R.Editor);
end;

function TSettingsView.ControlFor(Block: TSettingsBlockDefinition): TControl;
begin
  if not FBlockControls.TryGetValue(Block, Result) then
    Result := nil;
end;

procedure TSettingsView.SelectionChange(Sender: TObject);
begin
  if FBuilding then
    Exit;
  var Selection: TSettingsSelection;
  if not FSelections.TryGetValue(TComboBox(Sender), Selection) then
    Exit;
  Selection.Index := TComboBox(Sender).ItemIndex;
  if Assigned(Selection.OnChange) then
    Selection.OnChange(Sender);
end;

procedure TSettingsView.RenderField(Definition: TSettingsFieldDefinition);
begin
  var Kind := FNextKind;
  FNextKind := TSettingsRowKind.Standard;
  if Definition.Kind = TSettingsFieldKind.Path then
    Kind := TSettingsRowKind.Path;
  if (Definition.Kind = TSettingsFieldKind.Slider) and (Kind = TSettingsRowKind.Standard) then
    Kind := TSettingsRowKind.Track;
  var R := FNextRow;
  FNextRow := nil;
  if R = nil then
  begin
    Row(Definition.Id, Definition.Caption, Definition.Description, Kind);
    R := FLastRow;
  end;
  var C := FNextEditor;
  FNextEditor := nil;
  var Binding: TSettingsBinding;
  case Definition.Kind of
    TSettingsFieldKind.BooleanValue:
      begin
        Binding := TBooleanSettingsBinding.Create;
        if C = nil then
          C := R.Editor;
        if C = nil then
        begin
          var CheckBox := TCheckBox.Create(R.Template);
          CheckBox.StyleLookup := 'checkboxstyle_switch';
          C := CheckBox;
        end;
      end;
    TSettingsFieldKind.Choice:
      begin
        Binding := TChoiceSettingsBinding.Create;
        if C = nil then
          C := TSettingsComboBox.Create(R.Template);
      end;
    TSettingsFieldKind.IntegerValue:
      begin
        Binding := TIntegerSettingsBinding.Create;
        if C = nil then
          C := TSettingsSpinBox.Create(R.Template);
      end;
    TSettingsFieldKind.Text, TSettingsFieldKind.Path:
      begin
        Binding := TTextSettingsBinding.Create;
        if C = nil then
          C := R.Editor;
        if C = nil then
          C := TEdit.Create(R.Template);
      end;
    TSettingsFieldKind.Slider:
      begin
        Binding := TSliderSettingsBinding.Create;
        if C = nil then
          C := TSettingsTrackBar.Create(R.Template);
      end;
  else
    raise EArgumentException.Create('Unsupported setting kind');
  end;
  if Definition.SingleLineDescription then
  begin
    R.Title.TextSettings.Trimming := TTextTrimming.Character;
    R.Detail.TextSettings.Trimming := TTextTrimming.None;
    R.Detail.TextSettings.WordWrap := True;
  end;
  Binding.Definition := Definition;
  Binding.RowView := R;
  Binding.Control := C;
  Binding.Row := R.Panel;
  FFields.Add(Binding);
  if C.Parent = nil then
  begin
    if R.Template is TSettingsRowTemplate then
      C.Parent := TSettingsRowTemplate(R.Template).LayoutSettingEditorSlot
    else if R.Template is TSettingsTrackTemplate then
      C.Parent := TSettingsTrackTemplate(R.Template).LayoutSettingEditorSlot
    else if R.Template is TSettingsVolumeTemplate then
      C.Parent := TSettingsVolumeTemplate(R.Template).LayoutVolumeTrackSlot
    else
      C.Parent := R.Editors;
    // Slots keep the designer independent of runtime editor classes. Their
    // original margins belong to the editor container, not to a second inset.
    if C.Parent <> R.Editors then
      TControl(C.Parent).Margins.Rect := TRectF.Empty;
    C.Align := TAlignLayout.Client;
  end;
  if C is TCheckBox then
  begin
    C.Align := TAlignLayout.Center;
    C.Size.PlatformDefault := False;
    C.Size.Size := TSizeF.Create(SETTINGS_SWITCH_WIDTH, SETTINGS_SWITCH_HEIGHT);
    if not (R.Template is TSettingsIntervalTemplate) then
    begin
      R.Editors.Width := SETTINGS_SWITCH_WIDTH;
      var Slot := TControl(C.Parent);
      Slot.Align := TAlignLayout.Right;
      Slot.Width := SETTINGS_SWITCH_WIDTH;
    end;
  end;
  if R.Editor = nil then
    R.Editor := C;
  if R.Template is TSettingsIntervalTemplate then
    R.Editor := TSettingsIntervalTemplate(R.Template).LayoutAutosaveInterval;
  if R.Template is TSettingsVolumeTemplate then
    R.Editor := TSettingsVolumeTemplate(R.Template).LayoutVolumeEditor;
  if C.Name = '' then
    C.Name := Copy(C.ClassName, 2, MaxInt) + Definition.Id + 'Editor';
  C.OnResize := EditorResize;
  Binding.Load;
  case Definition.Kind of
    TSettingsFieldKind.BooleanValue:
      TCheckBox(C).OnChange := ConfigurationChange;
    TSettingsFieldKind.Choice:
      begin
        TComboBox(C).OnChange := ConfigurationChange;
        C.OnResize := ComboResize;
        ComboResize(C);
      end;
    TSettingsFieldKind.IntegerValue:
      TSpinBox(C).OnChange := ConfigurationChange;
    TSettingsFieldKind.Text, TSettingsFieldKind.Path:
      TEdit(C).OnChangeTracking := ConfigurationChange;
    TSettingsFieldKind.Slider:
      TTrackBar(C).OnChange := ConfigurationChange;
  end;
  if Definition is TPathSetting then
  begin
    {$IFDEF ISMOBILE}
    TEdit(C).ReadOnly := True;{$ENDIF}
    R.Folder := TPathSetting(Definition).Folder;
    TSettingsPathTemplate(R.Template).PathSettingBrowseIcon.Visible := not R.Folder;
    TSettingsPathTemplate(R.Template).PathFolderBrowseIcon.Visible := R.Folder;
    if R.Folder then
      R.Browse.Hint := Translate('Choose folder')
    else
      R.Browse.Hint := Translate('Choose file');
    R.Clear.Visible := TPathSetting(Definition).AllowClear;
    if Definition.SingleLineDescription then
    begin
      TSettingsPathTemplate(R.Template).PathSettingBrowseIcon.Visible := False;
      TSettingsPathTemplate(R.Template).PathFolderBrowseIcon.Visible := False;
      R.Browse.Text := '…';
      R.Clear.Text := '×';
    end;
    R.Clear.Hint := Translate('Clear');
    R.Browse.OnClick := PathClick;
    R.Clear.OnClick := ClearPathClick;
  end;
end;

function TSettingsView.Combo(const Name, Caption, Description, Section, Key: string; const Labels, Values: array of string; const Default: string): TComboBox;
begin
  FContext.AddChoice(Name, Caption, Description, Section, Key, SettingChoices(Labels, Values), Default);
  Result := TComboBox(FFields.Last.Control);
end;

function TSettingsView.Check(const Name, Caption, Description, Section, Key: string; Default: Boolean): TCheckBox;
begin
  FContext.AddBoolean(Name, Caption, Description, Section, Key, Default);
  Result := TCheckBox(FFields.Last.Control);
end;

function TSettingsView.Number(const Name, Caption, Description, Section, Key: string; Default, Max: Integer): TSpinBox;
begin
  FContext.AddInteger(Name, Caption, Description, Section, Key, Default, Max);
  Result := TSpinBox(FFields.Last.Control);
end;

function TSettingsView.EditText(const Name, Caption, Description, Section, Key, Default: string): TEdit;
begin
  FContext.AddText(Name, Caption, Description, Section, Key, Default);
  Result := TEdit(FFields.Last.Control);
end;

function TSettingsView.PathEdit(const Name, Caption, Description, Section, Key, Default: string; Folder: Boolean): TEdit;
begin
  FContext.AddPath(Name, Caption, Description, Section, Key, Default, Folder);
  Result := TEdit(FFields.Last.Control);
end;

{$IFDEF ISMOBILE}
procedure TSettingsView.SetSidebarInset(Value: Single);
begin
  if SameValue(FSidebarInset, Value) then
    Exit;
  FSidebarInset := Value;
  Resize;
end;
{$ENDIF}

procedure TSettingsView.UpdateContentScale;
begin
  // Keep FMX's density handling and scale only the settings content. Both
  // original dimensions use the same factor, preserving text and icon shapes.
  var ContentScale: Single := 1;
  {$IFDEF ISMOBILE}
  if (Width >= 600) and (Width > Height) and (Height > 0) then
    ContentScale := RoundTo(EnsureRange(Min(Width / 1100, Height / 520), 0.65, 1.0), -3);
  PanelSidebar.Margins.Left := FSidebarInset / ContentScale;
  {$ENDIF}
  ScaledLayoutSettings.OriginalWidth := Max(1, Width / ContentScale);
  ScaledLayoutSettings.OriginalHeight := Max(1, Height / ContentScale);
  TSettingsScaledLayoutAccess(ScaledLayoutSettings).Realign;
end;

procedure TSettingsView.Resize;
begin
  if (csLoading in ComponentState) or FBuilding or (csDestroying in ComponentState) then
    Exit;

  inherited;
  if FPictureMode or (LayoutBody = nil) or FArranging then
    Exit;

  // FMX can call Resize from inside an unfinished parent alignment. Settle
  // once more after that alignment has applied the final column bounds.
  if not FLayoutPending then
  begin
    FLayoutPending := True;
    var Alive: TFunc<Boolean> := FAlive;
    TThread.ForceQueue(nil,
      procedure
      begin
        if not Alive() then
          Exit;
        try
          Resize;
        finally
          FLayoutPending := False;
        end;
      end);
  end;

  FArranging := True;
  try
    UpdateContentScale;
    PanelSidebar.Visible := ScaledLayoutSettings.OriginalWidth >= 1050;
    PanelSidebar.Width := 264;
    if FFixedPlatformPage <> '' then
    begin
      PanelSidebar.Visible := ScaledLayoutSettings.OriginalWidth >= 760;
      PanelSidebar.Width := 220;
    end;
    PanelPlatforms.Visible := (FFixedPlatformPage = '') and IsPlatformCategory(FCategory) and
      (ScaledLayoutSettings.OriginalWidth >= 760);
    PanelPlatforms.Width := 216;
    PanelSidebar.Align := TAlignLayout.MostLeft;
    PanelPlatforms.Align := TAlignLayout.Left;
    LayoutBody.Align := TAlignLayout.Client;
    ListBoxNavigation.Visible := PanelSidebar.Visible;
    FPagePicker.Visible := not PanelSidebar.Visible;
    FPlatformPicker.Visible := (FFixedPlatformPage = '') and IsPlatformCategory(FCategory) and
      not PanelPlatforms.Visible;
    // Settle the sidebar widths before using the header's available width.
    // During a window-state transition the parent can still be realigning.
    Realign;
    TSettingsScaledLayoutAccess(ScaledLayoutSettings).Realign;
    TSettingsLayoutAccess(LayoutBody).Realign;
    LabelTitle.Text := Translate(SettingsCategoryNames[FCategory]);
    if FCategory = SETTINGS_CATEGORY_GENERAL then
      LabelTitle.Text := Translate('General settings');
    for var i := Low(FCategoryIcons) to High(FCategoryIcons) do
    begin
      var Color := ThemeSecondaryTextColor;
      if i = FCategory then
        Color := ThemeAccentTextColor;
      TPath(FCategoryIcons[i]).Stroke.Color := Color;
      if i in [SETTINGS_CATEGORY_SCRAPING, SETTINGS_CATEGORY_ACHIEVEMENTS] then
        TPath(FCategoryIcons[i]).Fill.Color := Color;
    end;
    var CompactSearch := LayoutHeader.Width < 740;
    var HeadingRow := LayoutSettingsHeading;
    var CompactSearchSlot := LayoutSettingsCompactSearchSlot;
    CompactSearchSlot.Visible := CompactSearch;
    if CompactSearch then
    begin
      FSearch.Parent := CompactSearchSlot;
      FSearch.Align := TAlignLayout.Client;
      FSearch.Margins.Rect := TRectF.Empty;
    end
    else
    begin
      FSearch.Parent := HeadingRow;
      FSearch.Align := TAlignLayout.Right;
      FSearch.Width := 260;
      FSearch.Margins.Rect := RectF(16, 0, 0, 12);
    end;
    LayoutHeader.Height := 60 + 44 * (Ord(FPagePicker.Visible) + Ord(FPlatformPicker.Visible) + Ord(CompactSearch));
    VertScrollBoxScroll.Align := TAlignLayout.Client;
    FSearch.Visible := True;
    if LayoutContent = nil then
      Exit;

    var CompactReset := LayoutFooter.Width < 520;
    var ResetRow := LayoutSettingsCompactReset;
    ResetRow.Visible := CompactReset and (FCaptureButton = nil) and (FCategory <> SETTINGS_CATEGORY_ACHIEVEMENTS);
    if CompactReset then
      ButtonReset.Parent := ResetRow
    else
      ButtonReset.Parent := LayoutSettingsActions;
    ButtonReset.Visible := (FCaptureButton = nil) and (FCategory <> SETTINGS_CATEGORY_ACHIEVEMENTS);
    LayoutFooter.Height := 96 + 44 * Ord(ResetRow.Visible);
    ButtonRefresh.Visible := (FCategory = SETTINGS_CATEGORY_CONTROLS) and (LayoutFooter.Width >= 700);
    ButtonApply.Visible := FCaptureButton = nil;
    ButtonBack.Visible := FCaptureButton = nil;
    MeasureConfigurationNotice;
    // Header/footer heights determine the viewport. Apply them, then settle
    // the content width before measuring responsive rows and column heights.
    TSettingsLayoutAccess(LayoutBody).Realign;
    var SideMargin := Max(16, (VertScrollBoxScroll.ClientWidth - 1224) / 2);
    LayoutContent.Margins.Rect := RectF(SideMargin, 0, SideMargin, 0);
    VertScrollBoxScroll.RealignContent;
    LayoutContent.BeginUpdate;
    try
      var ShowPreview := (FPreviewRow <> nil) and (FVideoGroup <> nil) and FVideoGroup.Visible;
      var SidePreview := ShowPreview and (LayoutContent.Width >= SETTINGS_SIDE_PREVIEW_MIN_WIDTH);
      LayoutSettingsPreviewColumn.Visible := SidePreview;
      if FPreviewGroup <> nil then
        FPreviewGroup.Visible := ShowPreview;
      if SidePreview then
      begin
        if FPreviewGroup.Parent <> LayoutSettingsPreviewColumn then
          FPreviewGroup.Parent := LayoutSettingsPreviewColumn;
        LayoutSettingsPreviewColumn.Width := LayoutContent.Width * 0.38;
        FVideoGroup.Margins.Right := LayoutSettingsPreviewColumn.Width + 16;
      end
      else if FVideoGroup <> nil then
      begin
        FVideoGroup.Margins.Right := 0;
        if ShowPreview and (FPreviewGroup.Parent <> LayoutSettingsMainColumn) then
        begin
          FPreviewGroup.Parent := LayoutSettingsMainColumn;
          FPreviewGroup.Index := FVideoGroup.Index + 1;
        end;
      end;
      var MainHeight: Single := 0;
      LayoutSettingsMainColumn.BeginUpdate;
      try
        for var I := 0 to LayoutSettingsMainColumn.ChildrenCount - 1 do
          if LayoutSettingsMainColumn.Children[I] is TPanel then
          begin
            var Card := TPanel(LayoutSettingsMainColumn.Children[I]);
            if not Card.Visible then
              Continue;
            // Keep the stack ordered when FMX is already inside alignment.
            Card.Position.Y := MainHeight;
            Card.Width := Max(0, LayoutContent.Width - Card.Margins.Left - Card.Margins.Right);
            ArrangeGroup(Card);
            MainHeight := MainHeight + Card.Height + Card.Margins.Top + Card.Margins.Bottom;
          end;
        LayoutSettingsMainColumn.Height := MainHeight;
      finally
        LayoutSettingsMainColumn.EndUpdate;
      end;
      if SidePreview then
      begin
        FPreviewGroup.Width := LayoutSettingsPreviewColumn.Width;
        ArrangeGroup(FPreviewGroup);
      end;
      LayoutContent.Height := MainHeight;
    finally
      LayoutContent.EndUpdate;
    end;
    // Publishing the measured height also refreshes the scroll range.
    VertScrollBoxScroll.RealignContent;
    UpdatePreviewPosition(VertScrollBoxScroll.ViewportPosition.Y);
  finally
    FArranging := False;
  end;
end;

procedure TSettingsView.ArrangeGroup(Group: TPanel);
begin
  Group.BeginUpdate;
  try
    // Group padding and Top-aligned rows are shared by every platform.
    Group.Padding.Rect := TRectF.Create(16, 14, 16, 12);
    var ContentHeight: Single := 0;
    for var I := 0 to Group.ChildrenCount - 1 do
      if (Group.Children[I] is TControl) and
        ((Group.Children[I] is TLabel) or (RowView(TControl(Group.Children[I])) <> nil)) then
      begin
        var C := TControl(Group.Children[I]);
        C.Align := TAlignLayout.Top;
        C.Position.Y := Group.Padding.Top + ContentHeight;
        C.Margins.Rect := TRectF.Create(0, 0, 0, 6);
        if C is TPanel then
        begin
          C.Width := Max(0, Group.Width - 32);
          if C = FPreviewRow then
            C.Height := Min(C.Width, 350)
          else if (RowView(C) <> nil) and RowView(C).CustomLayout then
            DeviceResize(C)
          else
            RowResize(C);
        end;
        if C.Visible then
          ContentHeight := ContentHeight + C.Height + C.Margins.Bottom;
      end;
    var CardHeight := ContentHeight + Group.Padding.Top + Group.Padding.Bottom;
    if (Group = FPreviewGroup) and LayoutSettingsPreviewColumn.Visible then
    begin
      var HeightLimit := Min(FVideoGroup.Height, VertScrollBoxScroll.ClientHeight);
      var Reduction := EnsureRange(CardHeight - HeightLimit, 0, FPreviewRow.Height);
      FPreviewRow.Height := FPreviewRow.Height - Reduction;
      CardHeight := CardHeight - Reduction;
    end;
    Group.Height := CardHeight;
  finally
    Group.EndUpdate;
  end;
end;

procedure TSettingsView.UpdatePreviewPosition(ViewportY: Single);
begin
  if FBuilding or (FPreviewGroup = nil) or not LayoutSettingsPreviewColumn.Visible then
    Exit;
  var GroupTop := LayoutSettingsMainColumn.Position.Y + FVideoGroup.Position.Y;
  var LastTop := GroupTop + Max(0, FVideoGroup.Height - FPreviewGroup.Height);
  LayoutSettingsPreviewColumn.Padding.Top :=
    EnsureRange(ViewportY - LayoutContent.Position.Y, GroupTop, LastTop);
end;

procedure TSettingsView.ScrollViewportChanged(Sender: TObject; const OldPosition, NewPosition: TPointF; const ContentSizeChanged: Boolean);
begin
  if not FArranging then
    UpdatePreviewPosition(NewPosition.Y);
end;

procedure TSettingsView.ContentResize(Sender: TObject);
begin
  Resize;
end;

procedure TSettingsView.EditorResize(Sender: TObject);
begin
  var C := TControl(Sender);
  if C is TCheckBox then
    C.Size.Size := TSizeF.Create(SETTINGS_SWITCH_WIDTH, SETTINGS_SWITCH_HEIGHT)
  else if C.Height > 32 then
    C.Height := 32;
end;

procedure TSettingsView.ComboResize(Sender: TObject);
begin
  EditorResize(Sender);
  var C := TComboBox(Sender);
  C.DisableMouseWheel := True;
  C.ItemHeight := C.Height;
  C.ListBox.ScrollAnimation := TBehaviorBoolean.True;
end;

function SettingsDescriptionHeight(Row: TSettingsRowView; TextWidth: Single): Single;
begin
  Result := Row.Title.Height;
  if not Row.Detail.Visible or (Row.Detail.Text = '') then
    Exit;
  // Legacy providers requested single-line rows, including Dreamcast's long
  // controller descriptions. Descriptions now wrap consistently for every core.
  Row.Detail.TextSettings.WordWrap := True;
  Row.Detail.TextSettings.Trimming := TTextTrimming.None;
  var Layout := TTextLayoutManager.DefaultTextLayout.Create;
  try
    Layout.BeginUpdate;
    Layout.Font.Assign(Row.Detail.ResultingTextSettings.Font);
    Layout.MaxSize := TPointF.Create(Max(1, TextWidth - 4), 100000);
    Layout.WordWrap := True;
    Layout.Text := Row.Detail.Text;
    Layout.EndUpdate;
    Result := Result + Max(24, Ceil(Layout.TextHeight) + 4);
  finally
    Layout.Free;
  end;
end;

procedure TSettingsView.RowResize(Sender: TObject);
begin
  if FPictureMode then
    Exit;
  var P := TPanel(Sender);
  var R := RowView(P);
  if R = nil then
    Exit;
  if R.CustomLayout then
  begin
    // Information-only blocks use the same row template but have no editor.
    if not R.Editors.Visible and R.Text.Visible then
      P.Height := P.Padding.Top + P.Padding.Bottom +
        SettingsDescriptionHeight(R, Max(1, P.Width - P.Padding.Left - P.Padding.Right));
    Exit;
  end;
  P.Padding.Rect := TRectF.Create(16, 12, 16, 12);
  var Text := R.Text;
  var Editors := R.Editors;
  Text.Align := TAlignLayout.Client;
  Text.Margins.Rect := TRectF.Empty;
  R.Detail.Visible := True;
  var Narrow := P.Width < 600;
  var W: Single := 220;
  if R.Editor <> nil then
  begin
    var Editor := R.Editor;
    if Editor is TCheckBox then
    begin
      W := SETTINGS_SWITCH_WIDTH;
      Editor.Align := TAlignLayout.Center;
      Editor.Size.Size := TSizeF.Create(SETTINGS_SWITCH_WIDTH, SETTINGS_SWITCH_HEIGHT);
    end
    else
    begin
      if Editor is TLayout then
        W := 268;
      Editor.Align := TAlignLayout.Client;
    end;
    Editor.Margins.Rect := TRectF.Empty;
  end;
  if Narrow then
  begin
    Editors.Align := TAlignLayout.Bottom;
    Editors.Height := 32;
    Editors.Margins.Rect := TRectF.Create(0, 8, 0, 0);
  end
  else
  begin
    Editors.Align := TAlignLayout.Right;
    Editors.Width := Min(W, Max(0, P.Width - 32));
    Editors.Margins.Rect := TRectF.Create(16, 8, 0, 8);
  end;
  // Measure wrapped translations at their final available width. A fixed
  // 72px row clips multi-line descriptions even in the desktop layout.
  var TextWidth := Max(1, P.Width - P.Padding.Left - P.Padding.Right);
  if not Narrow then
    TextWidth := Max(1, TextWidth - Editors.Width - Editors.Margins.Left);
  var TextHeight := SettingsDescriptionHeight(R, TextWidth);
  var RowHeight := P.Padding.Top + P.Padding.Bottom + TextHeight;
  if Narrow then
    RowHeight := RowHeight + Editors.Height + Editors.Margins.Top;
  P.Height := Max(IfThen(Narrow, 134, 72), RowHeight);
  for var Binding in FFields do
    if (Binding.RowView = R) and (Binding is TSliderSettingsBinding) then
    begin
      TSliderSettingsBinding(Binding).UpdateValueLabel;
      Break;
    end;
  // Mobile FMX can resize aligned rows after the view's layout pass. Keep
  // card and scroll-content heights in sync with those final row sizes.
  if not FBuilding and not FArranging then
    Resize;
end;

procedure TSettingsView.DeviceResize(Sender: TObject);
begin
  if FDeviceArranging or (FDevices = nil) or (csDestroying in ComponentState) then
    Exit;
  FDeviceArranging := True;
  try
    var P := TPanel(Sender);
    for var D in FDevices do
      if (D.Control <> nil) and (D.Control.Owner = P) then
      begin
        var Header := D.RowView.Text;
        if Header.Visible and D.RowView.Detail.Visible then
          Header.Height := SettingsDescriptionHeight(D.RowView, Max(1, P.Width - P.Padding.Left - P.Padding.Right));
        var Slot := D.Template.LayoutBindingPreview;
        Slot.Visible := (D.Assignments = nil) or (P.Width >= 600);
        Slot.Align := TAlignLayout.Client;
        P.Height := 460;
        if D.Assignments <> nil then
        begin
          D.Assignments.Visible := True;
          D.Assignments.Align := TAlignLayout.Client;
          D.Assignments.Margins.Rect := TRectF.Create(0, 8, 0, 8);
          var BodyHeight := D.AssignmentList.Height + D.Assignments.Margins.Top + D.Assignments.Margins.Bottom;
          if Slot.Visible then
            if P.Width >= 850 then
            begin
              D.Assignments.Align := TAlignLayout.Right;
              D.Assignments.Width := 248;
              D.Assignments.Margins.Left := 12;
              BodyHeight := Max(BodyHeight, 280 + Slot.Margins.Top + Slot.Margins.Bottom);
            end
            else
            begin
              Slot.Align := TAlignLayout.Top;
              Slot.Height := 280;
              BodyHeight := BodyHeight + Slot.Height + Slot.Margins.Top + Slot.Margins.Bottom;
            end;
          var Footer := D.Template.LayoutBindingFooter;
          P.Height := P.Padding.Top + P.Padding.Bottom +
            Header.Height + Header.Margins.Top + Header.Margins.Bottom +
            BodyHeight + Footer.Height + Footer.Margins.Top + Footer.Margins.Bottom;
        end;
        if D.Diagram is TDeviceCallouts then
          TDeviceCallouts(D.Diagram).ShowAnnotations(True);
      end;
  finally
    FDeviceArranging := False;
  end;
end;

procedure TSettingsView.BindingFooterResize(Sender: TObject);
begin
  var Footer := TLayout(Sender);
  var Device: TSettingsDevice := nil;
  for var D in FDevices do
    if D.Template.LayoutBindingFooter = Footer then
      Device := D;
  if Device = nil then
    Exit;
  var Caption := Device.Template.LabelBindingCaption;
  var Editors := Device.Template.LayoutPadEditors;
  if Footer.Width < 600 then
  begin
    Caption.Align := TAlignLayout.Top;
    Caption.Height := 24;
    Editors.Align := TAlignLayout.Bottom;
    Editors.Height := 32;
    Editors.Margins.Top := 0;
    Editors.Margins.Bottom := 0;
  end
  else
  begin
    Caption.Align := TAlignLayout.Client;
    Editors.Align := TAlignLayout.Right;
    Editors.Width := 268;
    Editors.Margins.Top := 14;
    Editors.Margins.Bottom := 14;
  end;
end;

function TSettingsView.IsPlatformCategory(Index: Integer): Boolean;
begin
  Result := (Index >= SETTINGS_CATEGORY_VIDEO_AUDIO) and (Index <= SETTINGS_CATEGORY_PERIPHERALS);
end;

procedure TSettingsView.BuildScrapingSettings;
begin
  Heading('GroupScreenScraper', 'ScreenScraper');
  Check('RowBackgroundScraping', 'Background scraping',
    'Add information, front covers and logos for games without metadata.',
    ScraperSection, 'Enabled', False);
  FContext.AddAction('RowScraperToggle', 'Scan library now',
    'Look up missing game information once, even when automatic scraping is off.',
    'Start scan', ToggleScrapingClick);
  FButtonScraperToggle := TButton(FLastRow.Editor);
  FButtonScraperToggle.Name := 'ButtonScraperToggle';
  FContext.AddAction('RowScraperPlatform', 'Scan one platform',
    'Choose a platform with missing game information. This replaces the current scan.',
    'Choose platform', ChooseScrapingPlatformClick);
  FButtonScraperPlatform := TButton(FLastRow.Editor);
  FButtonScraperPlatform.Name := 'ButtonScraperPlatform';
  FContext.AddAction('RowScraperLogos', 'Update logos',
    'Download missing logos for all platforms. Skip ignored games.',
    'Start scan', UpdateLogosClick);
  FButtonScraperLogos := TButton(FLastRow.Editor);
  FButtonScraperLogos.Name := 'ButtonScraperLogos';
  FCheckBoxScraperAnonymous := Check('RowScraperAnonymous', 'Use ScreenScraper anonymously',
    'Use the service without a personal account. Turn this off to use your ScreenScraper username and password.',
    ScraperSection, 'Anonymous', True);
  FEditScraperUserName := EditText('RowScraperUserName', 'Username',
    'Your ScreenScraper username for personal account mode.', ScraperSection, 'UserName', '');
  {$IFDEF MSWINDOWS}
  Row('RowScraperPassword', 'Password', 'Saved with Windows account protection.');
  {$ELSE}
  Row('RowScraperPassword', 'Password', 'Saved in the local RetroMul configuration.');
  {$ENDIF}
  FEditScraperPassword := TEdit.Create(FLastRow.Template);
  FEditScraperPassword.Name := 'EditScraperPassword';
  FEditScraperPassword.Parent := TSettingsRowTemplate(FLastRow.Template).LayoutSettingEditorSlot;
  TControl(FEditScraperPassword.Parent).Margins.Rect := TRectF.Empty;
  FEditScraperPassword.Align := TAlignLayout.Client;
  FEditScraperPassword.Password := True;
  FEditScraperPassword.Text := TScraperOptions.Read(FSession.Drafts['main']).Password;
  FLastRow.Editor := FEditScraperPassword;
  Heading('GroupScraperQuota', 'Daily quota');
  FContext.AddInformation('RowScraperQuota', 'Requests remaining',
    'ScreenScraper applies daily quotas by account, public IP address, or both.', '—');
  FLabelScraperQuota := TLabel(FLastRow.Editor);
  FContext.AddInformation('RowScraperFailedQuota', 'Unmatched requests remaining',
    'A separate limit for lookups that find no matching game or ROM.', '—');
  FLabelScraperFailedQuota := TLabel(FLastRow.Editor);
  FContext.AddInformation('RowScraperStatus', 'ScreenScraper status', '', '—');
  FScraperStatusRow := FLastRow;
  FContext.AddAction('RowRefreshScraperQuota', 'Refresh quota',
    'Check the quota for the account mode shown above.', 'Refresh', RefreshScrapingQuotaClick);
  FButtonScraperQuota := TButton(FLastRow.Editor);
  TimerScraperStatus.OnTimer := ScraperStatusTick;
  TimerScraperStatus.Enabled := True;
  UpdateScrapingControls;
end;

function TSettingsView.CurrentScraperOptions: TScraperOptions;
begin
  Result := Default(TScraperOptions);
  Result.Anonymous := FCheckBoxScraperAnonymous.IsChecked;
  Result.UserName := FEditScraperUserName.Text.Trim;
  Result.Password := FEditScraperPassword.Text;
  Result.Language := FSession.Drafts['main'].ReadString('General', 'Language', 'en');
end;

procedure TSettingsView.UpdateLogosClick(Sender: TObject);
begin
  RunScraping('', True);
end;

procedure TSettingsView.RunScraping(const SystemId: string; LogosOnly: Boolean);
begin
  if (FButtonScraperToggle = nil) or not Assigned(Scraping.Run) then
    Exit;
  var Options := CurrentScraperOptions;
  if not Options.Anonymous and ((Options.UserName = '') or (Options.Password = '')) then
  begin
    LabelStatus.Text := Translate('Enter your ScreenScraper username and password.');
    Exit;
  end;
  Options.LogosOnly := LogosOnly;
  if Scraping.Run(Options, SystemId) then
    LabelStatus.Text := ''
  else
    LabelStatus.Text := Translate('No games need scraping.');
  UpdateScrapingControls;
end;

procedure TSettingsView.ToggleScrapingClick(Sender: TObject);
begin
  if Assigned(Scraping.Active) and Scraping.Active() then
  begin
    Scraping.Stop(Sender);
    UpdateScrapingControls;
  end
  else
    RunScraping('');
end;

procedure TSettingsView.ChooseScrapingPlatformClick(Sender: TObject);
begin
  var IDs: TArray<string>;
  if not Scraping.Platforms(IDs) then
  begin
    LabelStatus.Text := Translate('Loading library...');
    Exit;
  end;
  if Length(IDs) = 0 then
  begin
    LabelStatus.Text := Translate('No games need scraping.');
    Exit;
  end;
  var Names: TArray<string>;
  SetLength(Names, Length(IDs));
  for var I := 0 to High(IDs) do
    Names[I] := Translate(TPlatformRegistry.Require(IDs[I]).Name);
  var Detail := Translate('Choose a platform with missing game information. This replaces the current scan.');
  if (FPicture <> nil) and LayoutPictureSettings.Visible then
  begin
    FPicture.ScrapeIDs := IDs;
    FPicture.ShowMenu(TSettingsPopup.ScrapePlatforms, 'ScreenScraper', Detail, Names);
    Exit;
  end;
  ShowRetroPlatformChoice(Self, Detail, Names,
    procedure(Index: Integer)
    begin
      if (Index >= 0) and (Index < Length(IDs)) then
        RunScraping(IDs[Index]);
    end, 'Start scan', 'Cancel');
end;

procedure TSettingsView.RefreshScrapingQuotaClick(Sender: TObject);
begin
  RefreshScreenScraperQuota(FStorage, CurrentScraperOptions);
  UpdateScrapingControls;
end;

procedure TSettingsView.ScraperStatusTick(Sender: TObject);
begin
  UpdateScrapingControls;
end;

procedure TSettingsView.UpdateScrapingControls;

  function QuotaText(Remaining, Limit: Integer): string;
  begin
    if (Remaining < 0) or (Limit < 0) then
      Result := '—'
    else
      Result := Format('%d / %d', [Remaining, Limit]);
  end;

  function HTTPErrorDescription(Code: Integer): string;
  begin
    case Code of
      400:
        Result := Translate('ScreenScraper rejected the request parameters.');
      401:
        Result := Translate('ScreenScraper is restricting access for guests or inactive accounts.');
      403:
        Result := Translate('ScreenScraper rejected the application developer credentials.');
      404:
        Result := Translate('ScreenScraper found no matching game or ROM.');
      423:
        Result := Translate('ScreenScraper temporarily closed its API.');
      426:
        Result := Translate('ScreenScraper blocked access for this app or version.');
      429:
        Result := Translate('The concurrent or per-minute request limit was reached. Try again later.');
      430:
        Result := Translate('The daily request quota is exhausted.');
      431:
        Result := Translate('The daily quota for requests without a match is exhausted.');
      500..599:
        Result := Translate('ScreenScraper or its gateway returned a server error.');
    else
      Result := '';
    end;
  end;

begin
  if FLabelScraperQuota = nil then
    Exit;
  var Options := CurrentScraperOptions;
  var Status := ScreenScraperStatus(Options);
  FButtonScraperToggle.Enabled := Assigned(Scraping.Run) and Assigned(Scraping.Stop);
  FButtonScraperPlatform.Enabled := Assigned(Scraping.Platforms) and Assigned(Scraping.Run);
  FButtonScraperLogos.Enabled := Assigned(Scraping.Run);
  if Assigned(Scraping.Active) and Scraping.Active() then
    FButtonScraperToggle.Text := Translate('Stop scan')
  else
    FButtonScraperToggle.Text := Translate('Start scan');
  FEditScraperUserName.Enabled := not Options.Anonymous;
  FEditScraperPassword.Enabled := not Options.Anonymous;
  FButtonScraperQuota.Enabled := not Status.Checking;
  FLabelScraperQuota.Text := QuotaText(Status.Remaining, Status.Limit);
  FLabelScraperFailedQuota.Text := QuotaText(Status.FailedRemaining, Status.FailedLimit);
  var Value: string := '—';
  var Detail := '';
  if not ScraperApplicationConfigured then
    Detail := Translate('ScreenScraper developer credentials are missing.')
  else if Status.Checking then
    Value := Translate('Checking quota…')
  else if Status.HTTPStatusCode <> 0 then
  begin
    Value := Format('HTTP %d', [Status.HTTPStatusCode]);
    Detail := HTTPErrorDescription(Status.HTTPStatusCode);
  end
  else if Status.Error <> '' then
    Detail := Translate(Status.Error);
  TLabel(FScraperStatusRow.Editor).Text := Value;
  if FScraperStatusRow.Detail.Text <> Detail then
  begin
    FScraperStatusRow.Detail.Text := Detail;
    RowResize(FScraperStatusRow.Panel);
  end;
end;

procedure TSettingsView.BuildAchievementSettings;
begin
  Heading('GroupAchievementAccount', 'RetroAchievements account');
  FEditAchievementUserName := EditText('RowAchievementUserName', 'Username',
    'Use the name registered with RetroAchievements.', RAAchievementsSection, 'UserName', '');
  FEditAchievementUserName.MaxLength := 64;

  Row('RowAchievementPassword', 'Password', '');
  FEditAchievementPassword := TEdit.Create(FLastRow.Template);
  FEditAchievementPassword.Name := 'EditAchievementPassword';
  FEditAchievementPassword.Parent := TSettingsRowTemplate(FLastRow.Template).LayoutSettingEditorSlot;
  TControl(FEditAchievementPassword.Parent).Margins.Rect := TRectF.Empty;
  FEditAchievementPassword.Align := TAlignLayout.Client;
  FEditAchievementPassword.Password := True;
  FLastRow.Editor := FEditAchievementPassword;

  var RememberDescription := 'Stores a protected sign-in token.';
  if not CanRememberRAAccount then
    RememberDescription := 'Remembering sign-in is unavailable on this platform.';
  FCheckBoxRememberAchievementPassword := Check('RowRememberAchievementPassword', 'Remember password',
    RememberDescription, RAAchievementsSection, 'Remember', False);
  FContext.AddAction('RowAchievementSignIn', 'Sign in to RetroAchievements', '', 'Sign in', AchievementSignInClick);
  FButtonAchievementSignIn := TButton(FLastRow.Editor);
  FContext.AddAction('RowAchievementSignOut', 'Sign out of RetroAchievements',
    'Sign out and remove the saved sign-in token.', 'Sign out', AchievementSignOutClick);
  FButtonAchievementSignOut := TButton(FLastRow.Editor);
  FContext.AddInformation('RowAchievementAccountStatus', 'Account status', '', 'Not signed in');
  FLabelAchievementAccountStatus := TLabel(FLastRow.Editor);

  Heading('GroupAchievementOptions', 'Achievement options');
  Check('RowEnableAchievements', 'Enable RetroAchievements', 'Available in Casual mode on supported platforms.',
    RAAchievementsSection, 'Enabled', False);
  Check('RowScanLibraryROMs', 'Scan library ROMs for achievements',
    'Check for available achievements when loading the game library.',
    RAAchievementsSection, RAScanLibraryROMsKey, RAScanLibraryROMsDefault);
  Check('RowAchievementRichPresence', 'Share game status (Rich Presence)',
    'Send supported games'' activity to your RetroAchievements profile.',
    RAAchievementsSection, 'RichPresence', True);

  Heading('GroupAchievementNotifications', 'Achievement notifications');
  var Notifications := FContext.AddBoolean('RowAchievementNotifications', 'Show achievement notifications',
    'Show a pop-up when you unlock an achievement.',
    RAAchievementsSection, 'Notifications', True);
  var Corners := FContext.AddChoice('RowAchievementNoticeCorner', 'Notification corner',
    'Choose where achievement notifications appear.',
    RAAchievementsSection, RANotificationCornerKey,
    SettingChoices(['Top right', 'Top left', 'Bottom right', 'Bottom left'], RANotificationCornerValues),
    RANotificationCornerValues[TRAAchievementCorner.TopRight]);
  Corners.EnabledWhen := Notifications.IsTrue();
  var Duration := FContext.AddSlider('RowAchievementNoticeDuration', 'Notification duration (seconds)',
    'Choose how long each notification stays visible.',
    RAAchievementsSection, RANotificationDurationKey, RANotificationDefaultDuration,
    RANotificationMinDuration / 1000, RANotificationMaxDuration / 1000, 0.001, True);
  Duration.DecimalDigits := 1;
  Duration.EnabledWhen := Notifications.IsTrue();
  TTrackBar(FFields.Last.Control).Frequency := 0.5;
  UpdateAchievementControls;
end;

procedure TSettingsView.UpdateAchievementControls;
begin
  ButtonApply.Enabled := not (FDetectingFolders or FSigningIn) and (FPageBuildError = '');
  if (FAchievementAccount = nil) or (FEditAchievementUserName = nil) then
    Exit;
  FEditAchievementUserName.Enabled := not FSigningIn;
  FEditAchievementPassword.Enabled := not FSigningIn;
  FButtonAchievementSignIn.Enabled := not FSigningIn;
  FButtonAchievementSignOut.Enabled := not FSigningIn and
    ((FAchievementAccount.Credentials.Token <> '') or (ReadRALastProgressUser(FSession.Drafts['main']) <> ''));
  FCheckBoxRememberAchievementPassword.Enabled := CanRememberRAAccount and not FSigningIn;
  if FAchievementStatus <> '' then
    FLabelAchievementAccountStatus.Text := Translate(FAchievementStatus)
  else if FAchievementAccount.Credentials.Token <> '' then
    FLabelAchievementAccountStatus.Text := Format(Translate('Signed in as %s'), [FAchievementAccount.Credentials.UserName])
  else
    FLabelAchievementAccountStatus.Text := Translate('Not signed in');
end;

procedure TSettingsView.PersistAchievementAccount(const Settings: TRAAccountSettings; const Credentials: TRACredentials; UpdateProgressUser: Boolean);
begin
  var Ini := FStorage.ReadConfig(FStorage.ConfigFile('config'));
  var ProgressUser: string;
  try
    ProgressUser := ReadRALastProgressUser(Ini);
    if UpdateProgressUser then
      ProgressUser := Credentials.UserName;
    Ini.WriteString(RAAchievementsSection, RALastProgressUserKey, ProgressUser);
    Ini.WriteString(RAAchievementsSection, 'UserName', Settings.UserName);
    Ini.WriteBool(RAAchievementsSection, 'Remember', Settings.Remember);
    WriteRAStoredCredentials(Ini, Settings, Credentials);
    FStorage.WriteConfig(Ini);
  finally
    Ini.Free;
  end;
  var Draft := FSession.Drafts['main'];
  Draft.WriteString(RAAchievementsSection, 'UserName', Settings.UserName);
  Draft.WriteBool(RAAchievementsSection, 'Remember', Settings.Remember);
  Draft.WriteString(RAAchievementsSection, RALastProgressUserKey, ProgressUser);
  FAchievementAccount.Credentials := Credentials;
  if Assigned(FOnAchievementAccountChanged) then
    FOnAchievementAccountChanged(Self);
end;

procedure TSettingsView.AchievementSignInClick(Sender: TObject);
begin
  if FSigningIn or (FAchievementAccount = nil) then
    Exit;
  StorePage;
  var Settings := TRAAccountSettings.Read(FSession.Drafts['main']);
  var Password := FEditAchievementPassword.Text;
  if (Settings.UserName = '') or (Password = '') then
  begin
    FAchievementStatus := 'Enter your RetroAchievements username and password.';
    UpdateAchievementControls;
    Exit;
  end;

  try
    var Previous := FAchievementAccount.Credentials;
    if not SameText(Previous.UserName, Settings.UserName) then
      Previous := Default(TRACredentials);
    PersistAchievementAccount(Settings, Previous);
  except
    FAchievementStatus := 'Unable to save the RetroAchievements account.';
    UpdateAchievementControls;
    Exit;
  end;

  var Alive: TFunc<Boolean> := FAlive;
  FEditAchievementPassword.Text := '';
  FSigningIn := True;
  FAchievementStatus := 'Signing in to RetroAchievements…';
  UpdateAchievementControls;
  TThread.CreateAnonymousThread(
    procedure
    var
      Client: TRAHttpClient;
      Credentials: TRACredentials;
      Status: string;
    begin
      try
        Client := TRAHttpClient.Create(RetroMulUserAgent);
        try
          Credentials := TRASession.Login(Client.Post, Settings.UserName, Password);
        finally
          Client.Free;
        end;
      except
        on E: ERAServerError do
          if (E.StatusCode = 401) or SameText(E.Code, 'invalid_credentials') then
            Status := 'RetroAchievements rejected the username or password.'
          else
            Status := 'Could not sign in to RetroAchievements.';
        on E: Exception do
          Status := 'Could not sign in to RetroAchievements.';
      end;
      Password := '';
      var CompleteSignIn: TThreadProcedure :=
        procedure
        begin
          if not Alive() then
            Exit;
          FSigningIn := False;
          FAchievementStatus := Status;
          if Status = '' then
          try
            PersistAchievementAccount(Settings, Credentials, True);
          except
            FAchievementStatus := 'Unable to save the RetroAchievements account.';
          end;
          UpdateAchievementControls;
        end;
      TThread.ForceQueue(nil, CompleteSignIn);
    end).Start;
end;

procedure TSettingsView.AchievementSignOutClick(Sender: TObject);
begin
  if FSigningIn or (FAchievementAccount = nil) then
    Exit;
  StorePage;
  var Settings := TRAAccountSettings.Read(FSession.Drafts['main']);
  Settings.Remember := False;
  try
    PersistAchievementAccount(Settings, Default(TRACredentials), True);
    FAchievementStatus := '';
    FCheckBoxRememberAchievementPassword.IsChecked := False;
    FEditAchievementPassword.Text := '';
  except
    FAchievementStatus := 'Unable to save the RetroAchievements account.';
  end;
  UpdateAchievementControls;
end;

procedure TSettingsView.SelectCategory(Index: Integer);
begin
  if FBuilding or (Index < Low(SettingsCategoryNames)) or (Index > High(SettingsCategoryNames)) or (Index = FCategory) or
    ((FFixedPlatformPage <> '') and not IsPlatformCategory(Index)) or
    ((Index = SETTINGS_CATEGORY_ACHIEVEMENTS) and (FAchievementAccount = nil)) then
    Exit;

  StorePage;
  FCategory := Index;
  if not IsPlatformCategory(Index) then
    FPage := 'main'
  else
    FPage := FCorePage;
  FBuilding := True;
  try
    ListBoxNavigation.ItemIndex := Index;
    FPagePicker.ItemIndex := Index - Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO;
  finally
    FBuilding := False;
  end;
  FSearch.Text := '';
  UpdateGameSettingsPanel;
  BuildPage;
end;

procedure TSettingsView.SelectCore(const PageId: string; PreserveCategory: Boolean);
begin
  if FBuilding or (SettingsPlatforms.Find(PageId) = nil) or
    ((FFixedPlatformPage <> '') and not SameText(FFixedPlatformPage, PageId)) then
    Exit;

  // The shared pages do not depend on the chosen platform.
  if FPictureMode and PreserveCategory and not IsPlatformCategory(FCategory) then
  begin
    FCorePage := SettingsPlatforms.Require(PageId).PageId;
    FPlayer := 0;
    SyncPlatformSelection;
    Exit;
  end;
  StorePage;
  FCorePage := SettingsPlatforms.Require(PageId).PageId;
  FPlayer := 0;
  if not IsPlatformCategory(FCategory) and not PreserveCategory then
    FCategory := SETTINGS_CATEGORY_VIDEO_AUDIO;
  if not IsPlatformCategory(FCategory) then
    FPage := 'main'
  else
    FPage := FCorePage;
  FBuilding := True;
  try
    ListBoxNavigation.ItemIndex := FCategory;
    FPagePicker.ItemIndex := FCategory - Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO;
  finally
    FBuilding := False;
  end;
  SyncPlatformSelection;
  BuildPage;
end;

procedure TSettingsView.NavigationChange(Sender: TObject);
begin
  // TListBox.OnChange passes the selected item as Sender.
  SelectCategory(ListBoxNavigation.ItemIndex);
end;

procedure TSettingsView.PagePickerChange(Sender: TObject);
begin
  if FPagePicker.ItemIndex >= 0 then
    SelectCategory(FPagePicker.ItemIndex + Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO);
end;

function PlatformItemName(const PageId: string): string;
begin
  Result := 'ListBoxItemPlatform';
  // Page IDs may contain punctuation; encode it instead of putting invalid
  // characters in component names or making distinct IDs collide.
  for var C in PageId do
    if CharInSet(C, ['a'..'z', 'A'..'Z', '0'..'9']) then
    begin
      if Length(Result) = Length('ListBoxItemPlatform') then
        Result := Result + UpCase(C)
      else
        Result := Result + C;
    end
    else
      Result := Result + '_' + IntToHex(Ord(C), 4);
end;

procedure TSettingsView.RefreshPlatformList;
begin
  FPlatformListPending := FPictureMode;
  if FPlatformListPending then
    Exit;
  var WasBuilding := FBuilding;
  FBuilding := True;
  ListBoxPlatforms.BeginUpdate;
  FPlatformPicker.Items.BeginUpdate;
  try
    while ListBoxPlatforms.Count > 0 do
      RetireSettingsControl(ListBoxPlatforms.ListItems[0]);
    FPlatformPicker.Items.Clear;
    var Brand := '';
    var Matches := SettingsPlatforms.Matching(FPlatformSearch.Text);
    for var Match in Matches do
    begin
      if Brand <> Match.Brand then
      begin
        Brand := Match.Brand;
        var Header := TListBoxGroupHeader.Create(ListBoxPlatforms);
        Header.StyledSettings := Header.StyledSettings - [TStyledSetting.Other];
        Header.TextSettings.WordWrap := False;
        Header.TextSettings.Trimming := TTextTrimming.Character;
        Header.Text := PlatformCaption(Brand);
        Header.Height := 36;
        Header.HitTest := False;
        Header.Selectable := False;
        Header.Parent := ListBoxPlatforms;
      end;
      var Item := TListBoxItem.Create(ListBoxPlatforms);
      Item.Name := PlatformItemName(Match.PageId);
      Item.TagString := Match.PageId;
      Item.Text := PlatformCaption(Match.Name);
      Item.Height := 44;
      Item.TextSettings.HorzAlign := TTextAlign.Leading;
      Item.TextSettings.Trimming := TTextTrimming.Character;
      Item.TextSettings.WordWrap := False;
      Item.StylesData['text.Margins.Left'] := 44;
      CreatePlatformIcon(Item, Match.CoreId);
      Item.StyleLookup := 'listboxitemstyle';
      Item.Parent := ListBoxPlatforms;
      if Match.PageId = FCorePage then
        ListBoxPlatforms.ItemIndex := Item.Index;
    end;
    // The compact selector remains complete even when the sidebar is filtered.
    for var Match in SettingsPlatforms.Matching('') do
    begin
      var Index := FPlatformPicker.Items.AddObject(PlatformCaption(Match.Brand) + ' · ' + PlatformCaption(Match.Name), Match);
      if Match.PageId = FCorePage then
        FPlatformPicker.ItemIndex := Index;
    end;
    LabelNoPlatforms.Visible := Length(Matches) = 0;
    LabelNoPlatforms.Text := Translate('No platforms found');
    FPlatformSearch.TextPrompt := Translate('Search platforms');
  finally
    try
      FPlatformPicker.Items.EndUpdate;
    finally
      ListBoxPlatforms.EndUpdate;
      FBuilding := WasBuilding;
    end;
  end;
end;

procedure TSettingsView.PlatformSearchChange(Sender: TObject);
begin
  if not FBuilding then
    RefreshPlatformList;
end;

procedure TSettingsView.SyncPlatformSelection;
begin
  var WasBuilding := FBuilding;
  FBuilding := True;
  try
    ListBoxPlatforms.ItemIndex := -1;
    for var i := 0 to ListBoxPlatforms.Count - 1 do
      if ListBoxPlatforms.ListItems[i].TagString = FCorePage then
      begin
        ListBoxPlatforms.ItemIndex := i;
        Break;
      end;
    for var i := 0 to FPlatformPicker.Items.Count - 1 do
      if TSettingsPlatform(FPlatformPicker.Items.Objects[i]).PageId = FCorePage then
      begin
        FPlatformPicker.ItemIndex := i;
        Break;
      end;
  finally
    FBuilding := WasBuilding;
  end;
end;

procedure TSettingsView.PlatformSelectionChange(Sender: TObject);
begin
  if not FBuilding and (ListBoxPlatforms.Selected <> nil) and (ListBoxPlatforms.Selected.TagString <> '') then
    SelectCore(ListBoxPlatforms.Selected.TagString, True);
end;

procedure TSettingsView.PlatformPickerChange(Sender: TObject);
begin
  if not FBuilding and (FPlatformPicker.ItemIndex >= 0) then
    SelectCore(TSettingsPlatform(FPlatformPicker.Items.Objects[FPlatformPicker.ItemIndex]).PageId, True);
end;

procedure TSettingsView.SearchChange(Sender: TObject);
begin
  if FBuilding or (LayoutContent = nil) then
    Exit;
  var Query := FSearch.Text.Trim.ToLower;
  var PreviewMatches := (FPreviewRow <> nil) and (Query <> '') and
    (FPreviewGroup.TagString.ToLower.Contains(Query) or FPreviewRow.TagString.ToLower.Contains(Query));
  for var Group in FGroups do
  begin
    if Group.Panel = FPreviewGroup then
      Continue;
    var ShowAllRows := (Query = '') or ((Group.Panel = FVideoGroup) and PreviewMatches);
    var ShowGroup := ShowAllRows;
    var GroupAllowed := not Assigned(Group.Definition.VisibleWhen) or Group.Definition.VisibleWhen();
    for var Row in FRows do
      if Row.Panel.Parent = Group.Panel then
      begin
        var Allowed := (Row <> FShaderResetRow) or (Length(FShaderParameterFields) <> 0);
        for var Binding in FFields do
          if (Binding.RowView = Row) and Assigned(Binding.Definition.VisibleWhen) then
            Allowed := Allowed and Binding.Definition.VisibleWhen();
        Row.Panel.Visible := Allowed and (ShowAllRows or
          Row.Panel.TagString.ToLower.Contains(Query) or Group.Panel.TagString.ToLower.Contains(Query));
        ShowGroup := ShowGroup or Row.Panel.Visible;
      end;
    Group.Panel.Visible := GroupAllowed and ShowGroup;
  end;
  Resize;
end;

procedure TSettingsView.PlayerChange(Sender: TObject);
begin
  if FBuilding then
    Exit;

  StorePage;
  FPlayer := TComboBox(Sender).ItemIndex;
  RequestRebuild;
end;

function TSettingsView.DeviceContext(Port: Integer; const Device: string): TSettingsDeviceContext;
begin
  Result := Default(TSettingsDeviceContext);
  Result.SystemId := CurrentCoreId;
  Result.Port := Port;
  Result.Device := Device;
  Result.OnChange := VirtualDeviceChange;
end;

procedure TSettingsView.BuildPort(Port: Integer; const Caption: string);
begin
  if FCategory <> SETTINGS_CATEGORY_CONTROLS then
    Heading('GroupPort' + IntToStr(Port + 1), 'Port ' + IntToStr(Port + 1));
  var Key := 'Port' + IntToStr(Port + 1);
  var FixedDevice := PlatformSettingsDevices(CurrentCoreId).FixedDevice(DeviceContext(Port, ''));
  if FixedDevice <> '' then
  begin
    FSession.Drafts[FPage].WriteString('Ports', Key, FixedDevice);
    BuildBindings(Port, FixedDevice);
    Exit;
  end;
  var Device := FSession.Drafts[FPage].ReadString('Ports', Key, 'auto');
  var Options := SettingsPlatforms.Find(FPage).PortOptions(Port);
  var C := Combo(Options.RowName, Options.Caption, Options.Description, 'Ports', Key,
    Options.Labels, Options.Values, Options.Default);
  if Options.SingleLineDescription then
  begin
    FFields.Last.Definition.SingleLineDescription := True;
    FFields.Last.RowView.Detail.TextSettings.WordWrap := True;
    FFields.Last.RowView.Detail.TextSettings.Trimming := TTextTrimming.None;
  end;
  // Normalize absent legacy values to the device displayed by the selector.
  for var F in FFields do
    if F.Control = C then
      Device := F.Values[C.ItemIndex];
  SetChangeHandler(C, PortChange);
  if FCategory = SETTINGS_CATEGORY_CONTROLS then
    BuildBindings(Port, Device);
end;

procedure TSettingsView.BuildBindings(Port: Integer; const Device: string);
begin
  if Device = 'none' then
    Exit;

  var Labels, Values: TArray<string>;
  var Devices: TArray<TInputDevice>;
  if FInput <> nil then
    Devices := FInput.Devices;
  SetLength(Labels, Length(Devices) + 1);
  SetLength(Values, Length(Labels));
  Labels[0] := Translate('All devices');
  Values[0] := '';
  for var i := 0 to High(Devices) do
  begin
    Labels[i + 1] := Devices[i].Name;
    if Devices[i].Id = SystemKeyboardId then
      Labels[i + 1] := Translate('Keyboard')
    else if Devices[i].Id = SystemMouseId then
      Labels[i + 1] := Translate('Mouse');
    Values[i + 1] := Devices[i].Id;
  end;
  var Provider := PlatformSettingsDevices(CurrentCoreId);
  var Context := DeviceContext(Port, Device);
  var SourceKey := Provider.SourceKey(Context);
  var SavedId := FSession.Drafts[FPage].ReadString('Ports', SourceKey, '');
  var Found := SavedId = '';
  for var Id in Values do
    if Id = SavedId then
      Found := True;
  if not Found then
  begin
    var N := Length(Labels);
    SetLength(Labels, N + 1);
    SetLength(Values, N + 1);
    Labels[N] := Translate('Disconnected device');
    Values[N] := SavedId;
  end;
  var Source := Combo('RowInputsource' + IntToStr(Port), 'Input source', 'Choose a device, then assign its buttons, axes or D-pad.', 'Ports', SourceKey, Labels, Values, '');
  FDeviceIds[Port] := SavedId;
  Source.Tag := Port;
  SetChangeHandler(Source, DeviceChange);
  Source.Enabled := FInput <> nil;
  Provider.BindingFields(Context, FContext);
  var Bindings := Provider.DirectBindings(Context);
  if Length(Bindings) > 0 then
    for var i := 0 to High(Bindings) do
    begin
      var Suffix := '';
      if i > 0 then
        Suffix := '_' + IntToStr(i);
      AddBinding(Bindings[i].Caption, Bindings[i].Action, Port, Suffix);
    end
  else
    BuildDevice(Port, Device);
end;

function TSettingsView.AddBinding(const Caption: string; Action, Port: Integer; const IdSuffix: string): TButton;
begin
  var Capture: TButton := nil;
  AddSettingsControl(FContext, 'RowBinding' + IntToStr(Port) + IdSuffix, Caption,
    'Click Assign, then press a button or direction on the device.', TSettingsRowKind.Binding,
    function(R: TSettingsRowView): TControl
    begin
      var Template := TSettingsBindingTemplate(R.Template);
      Capture := Template.ButtonBindingEditorsCapture;
      Capture.Text := Translate('Assign · ') + BindingCaption(FInput, Action, CurrentCoreId);
      Capture.Tag := Action;
      Capture.TagString := IntToStr(Port);
      Capture.OnClick := CaptureClick;
      Capture.Enabled := FInput <> nil;
      var Clear := Template.ButtonBindingEditorsClear;
      Clear.Tag := Action;
      Clear.OnClick := ClearBindingClick;
      Clear.Enabled := FInput <> nil;
      Result := Template.LayoutBindingEditors;
    end);
  Result := Capture;
end;

procedure TSettingsView.AddDeviceAssignment(Device: TSettingsDevice; Panel: TPanel; Action: Integer; const Caption: string);
begin
  var Binding := SettingsButton(Panel);
  Binding.Parent := Device.AssignmentList;
  Binding.Align := TAlignLayout.Top;
  Binding.Height := 32;
  Binding.Margins.Rect := RectF(8, 4, 8, 4);
  Binding.Index := Device.AssignmentList.ChildrenCount - 1;
  Binding.Tag := Action;
  FBindingDevices.Add(Binding, Device);
  Binding.TagString := Caption;
  Binding.Text := Translate(Caption) + '   ·   ' + BindingCaption(FInput, Action, CurrentCoreId);
  Binding.OnClick := AssignmentClick;
  Binding.Enabled := FInput <> nil;
end;

procedure TSettingsView.BuildDevice(Port: Integer; const Device: string);
begin
  Heading('GroupBindings' + IntToStr(Port), 'Bindings');
  AddSettingsControl(FContext, 'RowButtonbindings' + IntToStr(Port), 'Button bindings',
    'Select a button on the diagram, then press a key or controller button.', TSettingsRowKind.Device,
    function(R: TSettingsRowView): TControl
    begin
      var D := TSettingsDevice.Create;
      FDevices.Add(D);
      D.Port := Port;
      D.Device := Device;
      var P := R.Panel;
      D.RowView := R;
      D.Template := TSettingsDeviceTemplate(R.Template);
      D.RowView.CustomLayout := True;
      P.Height := 340;
      var Text := D.RowView.Text;
      Text.Align := TAlignLayout.Top;
      Text.Height := 34;
      D.RowView.Detail.Visible := False;
      D.Provider := PlatformSettingsDevices(CurrentCoreId);
      D.Context := DeviceContext(Port, Device);
      D.Context.Owner := P;
      var DiagramOwner := P;
      var DiagramInput := FInput;
      var DiagramCore := CurrentCoreId;
      var DiagramPort := Port;
      D.Context.CreateDiagram :=
        function(Control: TControl): TControl
        begin
          var Diagram := TDeviceCallouts.Create(DiagramOwner);
          Diagram.Configure(Control, DiagramInput, DiagramCore, DiagramPort, CalloutClick);
          Result := Diagram;
        end;
      var Visual := D.Provider.CreateVisual(D.Context);
      D.Control := Visual.Control;
      D.Diagram := Visual.Diagram;
      if D.Control = nil then
        raise EInvalidOpException.Create('Settings device provider returned no control');
      P.Height := Visual.InitialHeight;
      var Preview := D.Control;
      if D.Diagram <> nil then
        Preview := D.Diagram;
      D.Template.LayoutPadAssignments.Visible := False;
      if Visual.ShowAssignments then
      begin
        D.Assignments := D.Template.LayoutPadAssignments;
        D.Assignments.Visible := True;
        D.AssignmentList := D.Template.LayoutPadAssignmentList;
        var Y: Single := 8;
        for var Binding in D.Provider.Assignments(D.Context) do
        begin
          AddDeviceAssignment(D, P, Binding.Action, Binding.Caption);
          Y := Y + 40;
        end;
        D.AssignmentList.Height := Y;
      end;
      Preview.Parent := D.Template.LayoutBindingPreview;
      Preview.Align := TAlignLayout.Client;
      Preview.Margins.Rect := TRectF.Empty;
      D.Control.Tag := Port;
      // Keep the editor inside this card. No button is selected until the user clicks.
      var Footer := D.Template.LayoutBindingFooter;
      D.Caption := D.Template.LabelBindingCaption;
      D.Caption.Text := '';
      D.Capture := D.Template.ButtonPadEditorsCapture;
      D.Capture.Text := Translate('Assign');
      D.Capture.Tag := -1;
      D.Capture.TagString := IntToStr(Port);
      D.Capture.OnClick := CaptureClick;
      D.Capture.Enabled := FInput <> nil;
      D.Capture.Visible := False;
      D.Clear := D.Template.ButtonPadEditorsClear;
      D.Clear.Tag := -1;
      D.Clear.OnClick := ClearBindingClick;
      D.Clear.Enabled := FInput <> nil;
      D.Clear.Visible := False;
      Footer.OnResize := BindingFooterResize;
      BindingFooterResize(Footer);
      P.OnResize := DeviceResize;
      DeviceResize(P);
      Result := D.Control;
    end);
end;

procedure TSettingsView.RefreshBindings;
begin
  for var D in FDevices do
  begin
    if D.Diagram is TDeviceCallouts then
      TDeviceCallouts(D.Diagram).Refresh;
    if D.AssignmentList <> nil then
      for var i := 0 to D.AssignmentList.ChildrenCount - 1 do
        if D.AssignmentList.Children[i] is TButton then
        begin
          var B := TButton(D.AssignmentList.Children[i]);
          B.Text := Translate(B.TagString) + '   ·   ' + BindingCaption(FInput, B.Tag, CurrentCoreId);
        end;
    if (D.Capture.Tag >= 0) and (D.Capture <> FCaptureButton) then
      D.Capture.Text := Translate('Assign · ') + BindingCaption(FInput, D.Capture.Tag, CurrentCoreId);
  end;
end;

procedure TSettingsView.SelectBinding(Device: TSettingsDevice; Action: Integer; const Caption: string);
begin
  CancelCapture;
  Device.Capture.Tag := Action;
  Device.Clear.Tag := Action;
  Device.Caption.Text := Caption;
  Device.Capture.Text := Translate('Assign · ') + BindingCaption(FInput, Action, CurrentCoreId);
  Device.Capture.Visible := True;
  Device.Clear.Visible := True;
  CaptureClick(Device.Capture);
end;

procedure TSettingsView.AssignmentClick(Sender: TObject);
begin
  var B := TButton(Sender);
  var Device: TSettingsDevice;
  if FBindingDevices.TryGetValue(B, Device) then
    SelectBinding(Device, B.Tag, Translate('Button ') + B.TagString);
end;

procedure TSettingsView.CalloutClick(Sender: TObject);
begin
  if FBuilding or (FInput = nil) then
    Exit;

  var LabelControl := TLabel(Sender);
  for var D in FDevices do
    if (D.Diagram = LabelControl.Parent) or ((LabelControl.Parent <> nil) and (D.Diagram = LabelControl.Parent.Parent)) then
    begin
      SelectBinding(D, LabelControl.Tag, LabelControl.TagString);
      Exit;
    end;
end;

procedure TSettingsView.VirtualDeviceChange(Sender: TObject);
begin
  if FBuilding or (FInput = nil) then
    Exit;
  for var D in FDevices do
    if D.Control = Sender then
    begin
      var Binding := D.Provider.Selection(D.Context, D.Control);
      if Binding.Action >= 0 then
        SelectBinding(D, Binding.Action, Binding.Caption);
      Exit;
    end;
end;

procedure TSettingsView.DeviceChange(Sender: TObject);
begin
  if FBuilding then
    Exit;

  var C := TComboBox(Sender);
  for var F in FFields do
    if F.Control = C then
      FDeviceIds[C.Tag] := F.Values[C.ItemIndex];
end;

procedure TSettingsView.RefreshDevicesClick(Sender: TObject);
begin
  CancelCapture;
  StorePage;
  FInput.Refresh;
  RequestRebuild;
end;

procedure TSettingsView.PortChange(Sender: TObject);
begin
  if FBuilding then
    Exit;

  StorePage;
  RequestRebuild;
end;

procedure TSettingsView.CaptureClick(Sender: TObject);
begin
  if (FInput = nil) or (TButton(Sender).Tag < 0) then
    Exit;

  CancelCapture;
  if FPicture <> nil then
    PictureTransition(PaintBoxSettings, ptOpen);
  FCaptureButton := TButton(Sender);
  FCaptureAction := FCaptureButton.Tag;
  var Port := StrToIntDef(FCaptureButton.TagString, 0);
  FHostInput.Poll;
  FInput.BeginCapture(FCaptureAction, FDeviceIds[Port]);
  FCaptureOrigins := nil;
  if IsAnalogInputAction(CurrentCoreId, FCaptureAction) then
    FCaptureOrigins := AxisOrigins(FInput);
  FCaptureDeadline := TThread.GetTickCount64 + 10000;
  LabelStatus.Text := Translate('Press a button or direction. Esc cancels. Waiting: 10 seconds.');
  FCaptureButton.Text := Translate('Waiting for input…');
  ButtonCancelCapture.Visible := True;
  Resize;
end;

procedure TSettingsView.ClearBindingClick(Sender: TObject);
begin
  CancelCapture;
  FInput.RemoveBindings(TButton(Sender).Tag);
  if FPicture <> nil then
    FPicture.Mark(FPage + ':binding:' + IntToStr(TButton(Sender).Tag));
  StorePage;
  RefreshBindings;
  LabelStatus.Text := Translate('Binding removed. Click Apply.');
  Resize;
end;

procedure TSettingsView.CancelCapture;
begin
  if FInput <> nil then
    FInput.CancelCapture;
  FCaptureOrigins := nil;
  FPendingButtonSet := False;
  if FCaptureButton <> nil then
    FCaptureButton.Text := Translate('Assign · ') + BindingCaption(FInput, FCaptureAction, CurrentCoreId);
  if (FPicture <> nil) and (FCaptureButton <> nil) then
    PictureTransition(PaintBoxSettings, ptClose);
  FCaptureButton := nil;
  if ButtonCancelCapture <> nil then
    ButtonCancelCapture.Visible := False;
end;

procedure TSettingsView.CancelCaptureClick(Sender: TObject);
begin
  CancelCapture;
  LabelStatus.Text := Translate('Binding cancelled.');
  Resize;
end;

function TSettingsView.HandleCaptureKeyDown(var Key: Word; var KeyChar: WideChar): Boolean;
begin
  Result := FCaptureButton <> nil;
  if not Result then
    Exit;

  // Native input captures the physical key. Do not also let the focused editor
  // change the source, move focus, or restart capture with Enter/Space.
  if Key = vkEscape then
    CancelCaptureClick(Self);
  Key := 0;
  KeyChar := #0;
end;

{$I RM.Settings.Picture.inc}

procedure TSettingsView.FocusFirstSetting;
begin
  if FPicture = nil then
    Navigate(11);
end;

function TSettingsView.HandleNavigationKey(Key: Word; Shift: TShiftState; KeyChar: WideChar): Boolean;
begin
  if (FPicture <> nil) and (LayoutPictureSettings.Visible or (Key = vkF2)) then
    Exit(FPicture.Key(Key, KeyChar, Shift));
  case Key of
    vkEscape:
      Navigate(3);
    vkPrior:
      Navigate(6);
    vkNext:
      Navigate(7);
    vkTab:
      Navigate(IfThen(ssShift in Shift, 10, 11));
    vkReturn:
      if ssCtrl in Shift then
        Navigate(8)
      else
        Exit(False);
  else
    Exit(False);
  end;
  Result := True;
end;

procedure TSettingsView.Navigate(Command: Integer);
var
  Items: TArray<TControl>;

  procedure Collect(Parent: TControl);
  begin
    for var I := 0 to Parent.ControlsCount - 1 do
    begin
      var C := Parent.Controls[I];
      if (C = VertScrollBoxScroll) or not C.Visible or not C.Enabled then
        Continue;
      if (C is TButton) or (C is TCheckBox) or (C is TComboBox) or
        (C is TTrackBar) or (C is TCustomEdit) then
      begin
        if C.CanFocus then
          Items := Items + [C];
      end
      else if not (C is TListBox) then
        Collect(C);
    end;
  end;

begin
  if FBuilding or not Visible or (Root = nil) then
    Exit;
  var Form := Root.GetObject as TCustomForm;
  if Form is TWinUIForm then
    TWinUIForm(Form).FocusMode := Command <> 3;
  case Command of
    3:
      begin
        BackClick(Self);
        Exit;
      end;
    6, 7:
      SelectCategory(FCategory + IfThen(Command = 6, -1, 1));
    8:
      begin
        if ButtonApply.Enabled and ButtonApply.IsVisible then
        begin
          ButtonApply.SetFocus;
          ApplyClick(Self);
        end;
        Exit;
      end;
  end;

  // Category changes should land on the first editable setting.
  Collect(VertScrollBoxScroll);
  Collect(Self);
  if Length(Items) = 0 then
    Exit;
  var Index := -1;
  for var I := 0 to High(Items) do
    if Items[I].IsFocused then
      Index := I;
  if (Index >= 0) and (Command in [0, 1, 2]) then
  begin
    var C := Items[Index];
    var Delta := IfThen(Command = 0, -1, 1);
    if C is TComboBox then
    begin
      var Combo := TComboBox(C);
      if Combo.Count > 0 then
        Combo.ItemIndex := EnsureRange(Combo.ItemIndex + Delta, 0, Combo.Count - 1);
    end
    else if C is TCheckBox then
      TCheckBox(C).IsChecked := not TCheckBox(C).IsChecked
    else if C is TTrackBar then
      TTrackBar(C).Value := TTrackBar(C).Value + Delta * Max(1.0, TTrackBar(C).Frequency)
    else if C is TSpinBox then
      TSpinBox(C).Value := TSpinBox(C).Value + Delta
    else if (Command = 2) and (C is TButton) then
      TSettingsButtonAccess(C).Click;
    Exit;
  end;

  if (Index < 0) or (Command in [6, 7]) then
    Index := 0
  else if Command in [10, 11] then
    Index := (Index + Length(Items) + IfThen(Command = 10, -1, 1)) mod Length(Items)
  else
    Exit;
  var Target := Items[Index];
  Target.SetFocus;
  if VertScrollBoxScroll.IsChild(Target) then
  begin
    var Box := VertScrollBoxScroll;
    var Y := Box.AbsoluteToLocal(Target.AbsoluteRect.TopLeft).Y;
    var Offset := Min(0.0, Y - 8) + Max(0.0, Y + Target.Height + 8 - Box.Height);
    Box.ViewportPosition := PointF(0, Max(0.0, Box.ViewportPosition.Y + Offset));
  end;
end;

procedure TSettingsView.Poll;
begin
  if FInput = nil then
    Exit;

  FInput.Enabled := FHostInput.Enabled;
  FInput.Poll;
  if FCaptureButton = nil then
  begin
    var PictureActive := (FPicture <> nil) and LayoutPictureSettings.Visible;
    var Command := FNavigation.Poll(FHostInput.Devices, FHostInput.Values, TThread.GetTickCount64, PictureActive);
    if PictureActive then
    begin
      if FPicture.IgnorePad then
        FPicture.IgnorePad := False
      else if Command >= 0 then
      begin
        FPicture.PadUsed := True;
        FPicture.Command(Command);
      end;
      Exit;
    end;
    if Command in [0, 1, 2, 3, 6, 7, 8, 10, 11] then
      Navigate(Command);
    Exit;
  end;
  FNavigation.Reset;

  var Binding: TInputBinding;
  if FPendingButtonSet then
  begin
    // A trigger reporting both a digital button and an axis keeps its axis.
    // The button is kept when the axis does not follow (a plain button).
    var Held := False;
    for var V in FInput.Values do
      if (V.DeviceId = FPendingButton.DeviceId) and (V.Kind = TInputElementKind.Button) and
        (V.Code = FPendingButton.Code) and (V.Value > 0.5) then
        Held := True;
    if FindMovedAxis(FCaptureOrigins, FInput.Values, FCaptureAction, FPendingButton.DeviceId, 0.3, Binding) then
      StoreCapturedBinding(Binding)
    else if not Held or (TThread.GetTickCount64 >= FPendingDeadline) then
      StoreCapturedBinding(FPendingButton);
    Exit;
  end;

  if FInput.TakeCaptured(Binding) then
  begin
    if (Binding.Kind = TInputElementKind.Key) and (Binding.Code = 41) then
    begin
      CancelCaptureClick(Self);
      Exit;
    end;

    if (Length(FCaptureOrigins) > 0) and (Binding.Kind = TInputElementKind.Button) then
    begin
      FPendingButton := Binding;
      FPendingButtonSet := True;
      FPendingDeadline := TThread.GetTickCount64 + 1500;
      Exit;
    end;
    StoreCapturedBinding(Binding);
  end
  else if TThread.GetTickCount64 >= FCaptureDeadline then
    CancelCaptureClick(Self);
end;

procedure TSettingsView.StoreCapturedBinding(const Binding: TInputBinding);
begin
  FInput.RemoveBindings(FCaptureAction);
  FInput.AddBinding(Binding);
  if FPicture <> nil then
  begin
    FPicture.IgnorePad := True;
    FPicture.Mark(FPage + ':binding:' + IntToStr(FCaptureAction));
  end;
  CancelCapture;
  RefreshBindings;
  LabelStatus.Text := Translate('Binding saved in the draft. Click Apply.');
  Resize;
end;

procedure TSettingsView.VolumeChange(Sender: TObject);
begin
  if FVolumeValue <> nil then
    FVolumeValue.Text := IntToStr(Round(TTrackBar(Sender).Value)) + '%';
end;

procedure TSettingsView.PreviewChange(Sender: TObject);
begin
  if FBuilding then
    Exit;
  StorePage;
  if (FPalette <> nil) and (FPaletteProvider <> nil) and (FPreview is TShaderBitmap) then
    FPaletteProvider.UpdatePreview(TShaderBitmap(FPreview), PalettePreviewContext);
  UpdateShaderPreview;
end;

procedure TSettingsView.ResetClick(Sender: TObject);
begin
  if FPageBuildError <> '' then
    Exit;
  if FDetectingFolders and (FCategory = SETTINGS_CATEGORY_LIBRARY) then
    SetDetectingFolders(False);
  CancelCapture;
  // Include draft-only fields which have no desktop editor yet.
  for var Field in FContext.Fields do
  begin
    if FPicture <> nil then
      FPicture.RememberField(Field);
    Field.Reset;
    if FPicture <> nil then
      FPicture.TrackField(Field);
  end;
  if (FCategory = SETTINGS_CATEGORY_CONTROLS) and (FInput <> nil) then
  begin
    FSession.Drafts[FPage].DeleteKey('FMXInput', 'Bindings');
    LoadInputBindings(FInput, FSession.Drafts[FPage], CurrentCoreId);
    SaveInputBindings(FInput, FSession.Drafts[FPage]);
  end;
  BuildPage;
  LabelStatus.Text := Translate('Section reset. Click Apply to save.');
end;

procedure TSettingsView.PathClick(Sender: TObject);
begin
  CancelCapture;
  var Button := TEditButton(Sender);
  var Row: TSettingsRowView := nil;
  for var R in FRows do
    if R.Browse = Button then
      Row := R;
  if Row = nil then
    Exit;
  var Edit := TEdit(Row.Editor);
  var Section, Key: string;
  for var F in FFields do
    if F.Control = Edit then
    begin
      Section := F.Section;
      Key := F.Key;
      if F.Definition is TPathSetting then
      begin
        FPickingFilter := TPathSetting(F.Definition).FileFilter;
        FPickingTitle := TPathSetting(F.Definition).PickerTitle;
      end;
      Break;
    end;

  var Page := FPage;
  var Alive: TFunc<Boolean> := FAlive;
  FPickingTranslation := (Section = 'General') and (Key = 'TranslationFile');
  var Current := Edit.Text;
  if (Section = 'Shaders') and (Key = 'File') and (Current.Trim <> '') then
    Current := ResolveShaderFileName(Current.Trim);
  PickLocation(Row.Folder, Current,
    procedure(const Selection: TStorageSelection)
    begin
      if not Alive() then
        Exit;

      if Selection.Error <> '' then
        LabelStatus.Text := Selection.Error
      else if not Selection.Cancelled then
      begin
        // The page may have been rebuilt or closed while the picker was open.
        var ActiveField: TSettingsField := nil;
        if FPage = Page then
          for var F in FFields do
            if (F.Section = Section) and (F.Key = Key) then
            begin
              ActiveField := F;
              Break;
            end;
        if ActiveField = nil then
        begin
          FSession.Drafts[Page].WriteString(Section, Key, Selection.Location);
          if FPicture <> nil then
            FPicture.Mark(Page + ':' + Section + ':' + Key);
        end
        else if (ActiveField = FShaderFileField) and (TEdit(ActiveField.Control).Text = Selection.Location) then
          UpdateShaderPreview(True)
        else
          TEdit(ActiveField.Control).Text := Selection.Location;
        LabelStatus.Text := Translate('Click Apply to save changes.');
      end;
    end);
end;

procedure TSettingsView.DetectRomFoldersClick(Sender: TObject);
begin
  if FDetectingFolders then
    Exit;
  CancelCapture;
  StorePage;
  var Alive: TFunc<Boolean> := FAlive;
  PickLocation(True, '',
    procedure(const Selection: TStorageSelection)
    begin
      if not Alive() then
        Exit;
      if Selection.Error <> '' then
        LabelStatus.Text := Selection.Error
      else if not Selection.Cancelled then
        StartFolderDetection(Selection.Location);
    end);
end;

procedure TSettingsView.SetDetectingFolders(Value: Boolean);
begin
  Inc(FFolderRequest);
  FDetectingFolders := Value;
  ButtonApply.Enabled := not (FDetectingFolders or FSigningIn) and (FPageBuildError = '');
end;

procedure TSettingsView.StartFolderDetection(const Location: string);
begin
  var RootFolder := Location;
  var Storage := FStorage;
  var Alive: TFunc<Boolean> := FAlive;
  var Platforms := TPlatformRegistry.All;
  var Previous: TArray<string>;
  SetLength(Previous, Length(Platforms));
  for var I := 0 to High(Platforms) do
    Previous[I] := FSession.Drafts['main'].ReadString('RomFolders', Platforms[I].Id, '');

  SetDetectingFolders(True);
  var Request := FFolderRequest;
  LabelStatus.Text := Translate('Loading...');
  TThread.CreateAnonymousThread(
    procedure
    var
      Paths: TArray<string>;
      Error: string;
    begin
      try
        var Index := TRomFolderIndex.Read(Storage, RootFolder);
        SetLength(Paths, Length(Platforms));
        for var I := 0 to High(Platforms) do
          Paths[I] := Index.Find(Platforms[I].Id);
      except
        on E: Exception do
          Error := E.Message;
      end;
      TThread.ForceQueue(nil,
        procedure
        begin
          if not Alive() then
            Exit;
          if Request <> FFolderRequest then
            Exit;
          SetDetectingFolders(False);
          if Error <> '' then
          begin
            LabelStatus.Text := Error;
            Exit;
          end;

          // The user may have switched pages or edited a path during the scan.
          var Draft := FSession.Drafts['main'];
          var Count := 0;
          for var I := 0 to High(Paths) do
          begin
            var Id := Platforms[I].Id;
            if (Paths[I] = '') or (Draft.ReadString('RomFolders', Id, '') <> Previous[I]) then
              Continue;
            Inc(Count);
            if Paths[I] = Previous[I] then
              Continue;
            Draft.WriteString('RomFolders', Id, Paths[I]);
            if FPicture <> nil then
            begin
              var Key := 'main:RomFolders:' + Id;
              if not FPicture.Initial.ContainsKey(Key) then
                FPicture.Initial.Add(Key, Previous[I]);
              if FPicture.Initial[Key] = Paths[I] then
                FPicture.Changes.Remove(Key)
              else
                FPicture.Changes.AddOrSetValue(Key, PicturePages[SETTINGS_CATEGORY_LIBRARY]);
            end;
          end;
          if (FPage = 'main') and (FCategory = SETTINGS_CATEGORY_LIBRARY) then
          begin
            var WasBuilding := FBuilding;
            FBuilding := True;
            try
              for var Field in FFields do
                if Field.Section = 'RomFolders' then
                  Field.Load;
            finally
              FBuilding := WasBuilding;
            end;
          end;
          if FPicture <> nil then
            FPicture.Surface.Repaint;
          LabelStatus.Text := Format(Translate('Platform folders found: %d. Click Apply to save changes.'), [Count]);
        end);
    end).Start;
end;

procedure TSettingsView.PickLocation(Folder: Boolean; const Current: string; const Callback: TStorageSelectionCallback);
begin
  if Assigned(FPicker) then
  begin
    FPicker(Folder, Current, Callback);
    Exit;
  end;

  var Dialog := TFMXOpenDialog.Create(nil);
  try
    Dialog.MultipleSelection := False;
    Dialog.InitialDirectory := Current;
    if not Folder then
      Dialog.InitialDirectory := ExtractFilePath(Current);
    Dialog.Title := Translate('Choose ROM folder');
    if not Folder then
    begin
      if FPickingTranslation then
      begin
        Dialog.Title := Translate('Choose translation file');
        Dialog.Filter := Translate('Translation files (*.txt;*.lng)|*.txt;*.lng|All files|*.*');
      end
      else
      begin
        Dialog.Title := Translate(FPickingTitle);
        Dialog.Filter := Translate(FPickingFilter);
      end;
      Dialog.FileMustExist := True;
    end;
    var Completion: TFMXSelectionCallback :=
      procedure(const Selection: TFMXSelectionResult)
      begin
        var Result := Default(TStorageSelection);
        Result.Cancelled := Selection.Status = TFMXSelectionStatus.Cancelled;
        Result.Error := Selection.Error;
        if Selection.Status = TFMXSelectionStatus.Selected then
          Result.Location := Selection.Locations[0];
        Callback(Result);
      end;
    if Folder then
      Dialog.SelectFolder(Completion)
    else
      Dialog.SelectFiles(Completion);
  finally
    Dialog.Free;
  end;
end;

procedure TSettingsView.PickTemplateLocation(const Callback: TStorageSelectionCallback);
begin
  if Assigned(FTemplatePicker) then
  begin
    FTemplatePicker('lang_template.txt', Callback);
    Exit;
  end;
  var Dialog := TFMXOpenDialog.Create(nil);
  try
    Dialog.Title := Translate('Save translation template');
    Dialog.Filter := Translate('Text files (*.txt)|*.txt|All files|*.*');
    Dialog.MimeType := 'text/plain';
    Dialog.SaveFile('lang_template.txt',
      procedure(const Selection: TFMXSelectionResult)
      begin
        var Result := Default(TStorageSelection);
        Result.Cancelled := Selection.Status = TFMXSelectionStatus.Cancelled;
        Result.Error := Selection.Error;
        if Selection.Status = TFMXSelectionStatus.Selected then
          Result.Location := Selection.Locations[0];
        Callback(Result);
      end);
  finally
    Dialog.Free;
  end;
end;

procedure TSettingsView.SaveTemplateClick(Sender: TObject);
begin
  CancelCapture;
  var Alive: TFunc<Boolean> := FAlive;
  try
    PickTemplateLocation(
      procedure(const Selection: TStorageSelection)
      begin
        if not Alive() or Selection.Cancelled then
          Exit;
        try
          if Selection.Error <> '' then
            raise Exception.Create(Selection.Error);
          FormStyles.SaveTranslationTemplate(FStorage, Selection.Location);
          LabelStatus.Text := Translate('Translation template saved.');
        except
          on E: Exception do
            LabelStatus.Text := Translate('Unable to save translation template: ') + E.Message;
        end;
      end);
  except
    on E: Exception do
      LabelStatus.Text := Translate('Unable to save translation template: ') + E.Message;
  end;
end;

procedure TSettingsView.ApplyClick(Sender: TObject);
begin
  if FDetectingFolders then
  begin
    LabelStatus.Text := Translate('Loading...');
    Exit;
  end;
  if FPageBuildError <> '' then
    Exit;
  try
    CancelCapture;
    StorePage;
    var ScraperOptions := TScraperOptions.Read(FSession.Drafts['main']);
    if ScraperOptions.Enabled and not ScraperOptions.Anonymous and
      ((ScraperOptions.UserName = '') or (ScraperOptions.Password = '')) then
      raise Exception.Create(Translate('Enter your ScreenScraper username and password.'));
    FContext.Validate;
    var Translation := FormStyles.LoadTranslation(FStorage,
      FSession.Drafts['main'].ReadString('General', 'TranslationFile', '').Trim,
      FSession.Drafts['main'].ReadString('General', 'Language', 'en'));
    Translation.Free; // Validate the file before writing any settings.
    for var SettingsPlatform in TPlatformRegistry.All do
    begin
      var Folder := FSession.Drafts['main'].ReadString('RomFolders', SettingsPlatform.Id, '').Trim;
      if (Folder <> '') and not FStorage.FolderExists(Folder) then
        raise Exception.Create(SettingsPlatform.Name + ': ' + Translate('ROM folder not found. Choose an existing folder.'));
    end;
    FSession.Drafts['main'].DeleteKey('General', 'Path');

    for var SettingsPlatform in SettingsPlatforms.Items do
    begin
      if (FFixedPlatformPage <> '') and not SameText(SettingsPlatform.PageId, FFixedPlatformPage) then
        Continue;
      var Draft := FSession.Drafts[SettingsPlatform.PageId];
      Draft.DeleteKey('Audio', 'Enabled');
      SettingsPlatform.PrepareSave(Draft);
      SettingsPlatform.Validate(Draft);
    end;

    // Config writes are per core and retain all settings that this UI does not expose.
    if FAchievementAccount <> nil then
    begin
      var Ini := FSession.Drafts['main'];
      WriteRAStoredCredentials(Ini, TRAAccountSettings.Read(Ini), FAchievementAccount.Credentials);
    end;
    FSession.Save(CheckBoxSaveForGame.IsChecked);
    if FPicture <> nil then
    begin
      FPicture.L.SavePictureOptions(FPicture.SkyIndex, FPicture.Motion, FPicture.Remember);
      FPicture.Changes.Clear;
      FPicture.Initial.Clear;
    end;
    UpdateGameSettingsPanel;
    if Assigned(FOnApply) then
      FOnApply(Self);
    if FCategory = SETTINGS_CATEGORY_ACHIEVEMENTS then
      UpdateAchievementControls;
    if FCategory = SETTINGS_CATEGORY_LIBRARY then
      BuildPage(True);
    LabelStatus.Text := Translate('Saved. Runtime settings applied. Hardware and boot options apply when you next open a ROM.');
  except
    on E: Exception do
      LabelStatus.Text := Translate('Unable to save settings: ') + E.Message;
  end;
  UpdateConfigurationNotice;
end;

procedure TSettingsView.UpdateGameSettingsPanel;
begin
  PanelGameSettings.Visible := (FGameName <> '') and not (FCategory in [SETTINGS_CATEGORY_SCRAPING, SETTINGS_CATEGORY_ACHIEVEMENTS]);
  CheckBoxSaveForGame.Text := Format(Translate('Save only for %s'), [FGameName]);
  ButtonResetGameSettings.Text := Format(Translate('Reset for %s'), [FGameName]);
  var Specific := FSession.HasGameSettings;
  CheckBoxSaveForGame.Visible := PanelGameSettings.Visible and not Specific;
  ButtonResetGameSettings.Visible := PanelGameSettings.Visible and Specific;
end;

procedure TSettingsView.ResetGameSettingsClick(Sender: TObject);
begin
  try
    CancelCapture;
    FSession.ResetGameSettings;
    CheckBoxSaveForGame.IsChecked := False;
    UpdateGameSettingsPanel;
    BuildPage(True);
    if Assigned(FOnApply) then
      FOnApply(Self);
    if FCategory = SETTINGS_CATEGORY_ACHIEVEMENTS then
      UpdateAchievementControls;
    LabelStatus.Text := Translate('Game settings reset. Shared platform settings restored.');
  except
    on E: Exception do
      LabelStatus.Text := Translate('Unable to save settings: ') + E.Message;
  end;
end;

procedure TSettingsView.ApplyLanguage(const PreviousLanguage: string);
begin
  FBuilding := True;
  try
    FormStyles.RelocalizeUI(Self, PreviousLanguage);
    for var I := 0 to FPagePicker.Items.Count - 1 do
      FPagePicker.Items[I] := Translate(SettingsCategoryNames[I + Ord(FFixedPlatformPage <> '') * SETTINGS_CATEGORY_VIDEO_AUDIO]);
  finally
    FBuilding := False;
  end;
  RefreshPlatformList;
  UpdateGameSettingsPanel;
  BuildPage(True);
end;

procedure TSettingsView.BackClick(Sender: TObject);
begin
  CancelCapture;
  if Assigned(FOnClose) then
    FOnClose(Self);
end;

initialization
  TPresentationProxyFactory.Current.Register(TSettingsSpinBox, TControlType.Styled,
    TStyledPresentationProxy<TSettingsSpinBoxStyle>);

finalization
  TPresentationProxyFactory.Current.Unregister(TSettingsSpinBox, TControlType.Styled,
    TStyledPresentationProxy<TSettingsSpinBoxStyle>);

end.

