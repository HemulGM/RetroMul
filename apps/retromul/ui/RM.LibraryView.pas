unit RM.LibraryView;

{$I ..\RM.Mobile.inc}

interface

uses
  System.SysUtils, System.Classes, System.Types, System.UITypes,
  System.DateUtils, System.Generics.Collections, System.IniFiles, FMX.Types,
  FMX.Graphics, FMX.TextLayout, FMX.Controls, FMX.Forms, FMX.Layouts,
  FMX.StdCtrls, FMX.Edit, FMX.Objects, Core.Storage, FMX.Controls.Presentation,
  FMX.ListBox, FMXInput, RM.LibraryNavigation, FMX.DisplayLink, FMX.Ani,
  Core.RomMetadata, RA.Account, RA.GameData, RM.ScreenScraper, RM.Tune.View;

type
  TPicturePanel = (None, Preferences, SaveList, SaveActions, CopySave, ConfirmCopy,
    ConfirmCurrent, ConfirmDelete, Details, Awards, Award, Help, RunningGame);

  TStoreCurrentSnapshot = function(const Snapshot: TStorageSnapshot; Execute: Boolean): Boolean of object;

  TPictureGlyph = class(TPathData)
  public
    Destination: TRectF;
  end;

  TPictureLocation = record
    Panel: TPicturePanel;
    Choice, Scroll: Integer;
  end;

  TLibraryGame = class
  public
    FileInfo: TStorageFile;
    SystemId, Title, Cover, BoxCover, Logo, Year, Description, Developer, Genre, Players: string;
    ScrapeJob: TScraperJob;
    NeedsMetadata: Boolean;
    Favorite, Hidden: Boolean;
    AchievementHash: string;
    AchievementChecked: Boolean;
    InLibrary: Boolean;
    LastPlayed: TDateTime;
    function Key: string;
    function GamepadCover: string;
  end;

  TLibraryAchievementCatalog = record
    Loaded: Boolean;
    Hashes: TArray<string>;
  end;

  TLibraryLoader = class(TThread)
  private
    FStorage: IStorage;
    FState: TMemIniFile;
    FGames: TObjectList<TLibraryGame>;
    FOnComplete: TThreadMethod;
    FError: string;
    function FindGame(const Location: string): TLibraryGame;
    procedure LoadRecentGames;
  protected
    procedure Execute; override;
  public
    constructor Create(const Storage: IStorage; State: TMemIniFile; const OnComplete: TThreadMethod);
    destructor Destroy; override;
  end;

  TLibraryCard = class(TLayout)
  public
    ListBackground: TPanel;
    LayoutArtwork, LayoutArtworkRow: TLayout;
    Cover: TImage;
    PathMissingCover: TPath;
    TitleLabel: TLabel;
    platform: TLabel;
    Selection: TRectangle;
    TextLayout, TitleLayout: TLayout;
    ListMode: Boolean;
    CoverSize: TSize;
    procedure ArrangeArtwork(Sender: TObject);
  end;

  TLibraryAchievementIcon = record
    Image: TImage;
    Trophy: TPath;
  end;

  TLibraryAchievementTile = record
    Button: TButton;
    Icon: TLibraryAchievementIcon;
  end;

  TLibraryAchievementRow = record
    Panel: TLayout;
    Title, Description, Status: TLabel;
    Icon: TLibraryAchievementIcon;
    UnlockedMark: TPath;
    Divider: TRectangle;
  end;

  TLibraryView = class(TFrame)
    PanelSidebar, PanelInspector: TPanel;
    LayoutLibraryBrand, LayoutBrandText: TLayout;
    LabelBrand, LabelBrandVersion: TLabel;
    LayoutOpenOpticalDisc, LayoutCompactOpenOpticalDisc: TLayout;
    ButtonOpenRom, ButtonCompactOpen, ButtonOpenOpticalDisc, ButtonCompactOpenOpticalDisc: TButton;
    LayoutCompactActions, LayoutPlatformCombo: TLayout;
    ButtonCompactHelp: TButton;
    ComboBoxPlatform: TComboBox;
    VertScrollBoxScroll: TVertScrollBox;
    LayoutGrid: TLayout;
    PanelLibraryScan: TPanel;
    LayoutLibraryScanIndicator: TLayout;
    AniIndicatorLibraryScan: TAniIndicator;
    LabelLibraryScan: TLabel;
    ButtonCancelScraping: TButton;
    PathCancelScrapingIcon: TPath;
    VertScrollBoxDetailScroll: TVertScrollBox;
    LayoutInspectorColumns, LayoutInspectorOverview, LayoutInspectorDetails: TLayout;
    LayoutInspectorSaves, LayoutInspectorDescription: TLayout;
    ButtonToggleInspectorDescription: TButton;
    LayoutInspectorAchievements, LayoutInspectorAchievementBadges: TLayout;
    LabelInspectorAchievementStatus: TLabel;
    LayoutAchievementsOverlay, LayoutAchievementList: TLayout;
    PanelAchievements: TRectangle;
    VertScrollBoxAchievements: TVertScrollBox;
    LabelAchievementsGame, LabelAchievementsProgress: TLabel;
    PathAchievementUnlockedTemplate: TPath;
    ButtonCloseAchievements: TButton;
    LabelTitle, LabelCount, LabelDetails, LabelDescription, LabelGameInfo, LabelSavesEmpty, LabelEmpty, LabelContinueTitle: TLabel;
    EditRomPath: TEdit;
    ImageCover: TImage;
    LayoutContinuePreview: TLayout;
    LabelContinueNoPreview: TLabel;
    LabelContinueCaption, LabelContinuePlatform, LabelContinueSave: TLabel;
    PathPlayIcon: TPath;
    VertScrollBoxPlatforms: TVertScrollBox;
    ButtonSidebarAll: TButton;
    RectangleSidebarAllSelection: TRectangle;
    Path2: TPath;
    PathSidebarBackIcon: TPath;
    LayoutCardStatusTemplate: TLayout;
    PathCardAchievements: TPath;
    LayoutSidebarNavigation: TLayout;
    LayoutNav: TLayout;
    ButtonNav0: TButton;
    PathNavIcon0: TPath;
    ButtonNav1: TButton;
    PathNavIcon1: TPath;
    ButtonNav2: TButton;
    ButtonRetroTune: TButton;
    PathRetroTune: TPath;
    PathNavIcon2: TPath;
    LayoutPlatforms: TLayout;
    ButtonHelp: TButton;
    ButtonSettings: TButton;
    ButtonPlay: TButton;
    ButtonHide: TButton;
    ButtonFavorite: TButton;
    ImageSavePreview0: TImage;
    ButtonSaveButton0: TButton;
    ImageSavePreview1: TImage;
    ButtonSaveButton1: TButton;
    ImageSavePreview2: TImage;
    ButtonSaveButton2: TButton;
    LayoutBody: TLayout;
    LayoutHeader: TLayout;
    LayoutHeaderTools: TLayout;
    ButtonGamepadView: TButton;
    ButtonReloadLibrary: TButton;
    LayoutSearchHost: TLayout;
    LayoutCompactNavigation: TLayout;
    ButtonCompactSettings: TButton;
    LayoutContinue: TLayout;
    RectangleContinueCover: TRectangle;
    ImageContinueGamePreview: TImage;
    ButtonResume: TButton;
    LayoutFilters: TLayout;
    LayoutFilterRow0: TLayout;
    LayoutFilterRow1: TLayout;
    LayoutFilterRow2: TLayout;
    LayoutLetterNavigationSlot: TLayout;
    LayoutPreviousActions: TLayout;
    ButtonPreviousMore: TButton;
    LayoutCardRows: TLayout;
    LayoutMoreActions: TLayout;
    ButtonMore: TButton;
    LayoutLibraryLoading: TLayout;
    AniIndicatorLibraryLoading: TAniIndicator;
    LayoutLibraryEmptyState: TLayout;
    LayoutEmptyMessage: TLayout;
    ButtonConfigureLibrary: TButton;
    LayoutGamepadLibrary: TLayout;
    ImagePictureDusk: TImage;
    ImagePictureOcean: TImage;
    ImagePictureAmber: TImage;
    ImagePictureAurora: TImage;
    ImagePictureEmber: TImage;
    ImagePictureLagoon: TImage;
    ImagePictureForest: TImage;
    ImagePictureRose: TImage;
    ImagePictureIndigo: TImage;
    ImagePictureGold: TImage;
    ImagePictureIris: TImage;
    ImagePictureAzure: TImage;
    ImagePictureCobalt: TImage;
    ImagePictureApricot: TImage;
    ImagePictureViolet: TImage;
    PathPictureDesktop: TPath;
    PathPictureConfirm: TPath;
    PathPictureUp: TPath;
    PathPictureDown: TPath;
    PathPictureBack: TPath;
    PathPictureCopy: TPath;
    PathPictureRestart: TPath;
    ImagePictureBrand: TImage;
    PathPictureSearch: TPath;
    PathPictureSettings: TPath;
    PathPicturePower: TPath;
    PathPicturePlay: TPath;
    PathPictureHeart: TPath;
    PathPictureTrophy: TPath;
    PathPictureSave: TPath;
    PathPictureKeyboard: TPath;
    PathPictureInfo: TPath;
    PathPictureClose, PathPictureHistory, PathPictureFullscreen, PathPictureMotion: TPath;
    PaintBoxPicturePanel: TPaintBox;
    PathPictureFavorite: TPath;
    PaintBoxPictureHeader: TPaintBox;
    PaintBoxPicturePlatforms: TPaintBox;
    PaintBoxPictureShelf: TPaintBox;
    PaintBoxPictureHero: TPaintBox;
    LayoutPictureAssets, LayoutPictureRows, LayoutPictureFooter, LayoutPadShelf: TLayout;
    PaintBoxPictureSky, PaintBoxPictureHints: TPaintBox;
    TimerPadTransition, TimerPadPlatforms, TimerPadLayout, TimerPictureEffects, TimerPictureClock: TTimer;
    ImagePadPageCover: TImage;
    ImagePictureSnapshot: TImage;
    LayoutInspectorOverlay: TLayout;
    ButtonInspectorBack: TButton;
    LayoutInspectorContent: TLayout;
    procedure CancelScrapingClick(Sender: TObject);
    procedure CloseAchievementsClick(Sender: TObject);
    procedure ToggleInspectorDescriptionClick(Sender: TObject);
    procedure AchievementPreviewResized(Sender: TObject);
    procedure AchievementListScrolled(Sender: TObject; const OldViewportPosition, NewViewportPosition: TPointF; const ContentSizeChanged: Boolean);
  private
    FPadMode, FPadStartPending: Boolean;
    FCheckedStartupController: Boolean;
    FGamepadStartup: string;
    procedure SelectPadTab(const Id: string);
  private
    FOrientationKnown, FOrientationLandscape, FOrientationPending: Boolean;
    FNavigation: TLibraryNavigation;
    FPadHintDevice: string;
    FPadGames: TList<TLibraryGame>;
    FPadCovers: TArray<TImage>;
    FPadCoverSize: TSize;
    FPadLogos: TArray<TImage>;
    FPicturePanel: TPicturePanel;
    FPictureBackdrop, FRunningFrame: TBitmap;
    FRunningTitle: string;
    FOnResumeGame: TNotifyEvent;
    FPictureChoice: Integer;
    FPictureSaves: TArray<TStorageSnapshot>;
    FPictureSave, FPictureDestination: Integer;
    FPictureCanStore: Boolean;
    FOnStoreCurrentSnapshot: TStoreCurrentSnapshot;
    FPictureHistory: TArray<TPictureLocation>;
    FPictureBadgeIcons: array[0..6] of TLibraryAchievementIcon;
    FPictureAward, FPictureScroll, FPictureScrollMax: Integer;
    FPictureScrollUp, FPictureScrollDown: TRectF;
    FPanelGesture: TPictureScroll;
    FPictureHints: array[0..1] of TRectF;
    FPictureHover: TPaintBox;
    FPictureHoverIndex: Integer;
    FPictureHoverTick, FPictureSkyTick, FPictureSkyPending: UInt64;
    FPictureSky, FPicturePreviousSky: Integer;
    FPictureSkies: TArray<TImage>;
    FPictureDescription: string;
    FPictureDescriptionWidth: Single;
    FPictureLines: array[0..1] of string;
    procedure PictureEffects(Sender: TObject);
    procedure PanelScrollTick(Sender: TObject);
    procedure PanelScrollChanged(Previous: Integer);
    procedure PicturePanelDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PictureMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure PictureMouseLeave(Sender: TObject);
    procedure ScrollPicture(Delta: Integer);
    function PictureSaveSlot(Index: Integer): Integer;
    procedure PreviewPictureSave(Index: Integer);
    procedure ReloadPictureSaves(const Preferred: string);
    procedure PictureSaveCommand;
    procedure PictureBack;
    procedure UpdatePictureAwards;
  private
    FPictureChoices: TArray<TRectF>;
    FPictureMotion, FPictureRemember: Boolean;
    FPictureQuery: string;
    FPadRow, FPadHeader, FPadAction, FPadWheelDelta: Integer;
    FPadScrollFirst, FPadAppearanceIndex: Integer;
    FPadUnit: Single;
    FPadRects: array[0..4] of TArray<TRectF>;
    FPadClock, FPadError: string;
    FPadSystemSignature: string;
    FPadArranging: Boolean;
    FPadTouchDown, FPadTouchHorizontal, FPadTouchVertical: Boolean;
    FPadTouchStart: TPointF;
    FPadTouchOrigin: Double;
    FPadTouchLastX, FPadTouchPreview: Single;
    FPadTouchLastTick: UInt64;
    FPadTouchInterrupted, FPadKeyScrolling: Boolean;
    FShelfKey: Word;
    FShelfPressedAt, FShelfRepeatAt: UInt64;
    FPadTouchScrolling, FPadScrollArranging, FPadScrollSnapping: Boolean;
    FPadScrollPosition, FPadScrollVelocity: Double;
    FPadScrollTick: UInt64;
    FPadFrameLink: IFMXDisplayLinkService;
    FPadSubscribed, FPadTransitionActive: Boolean;
    FPadScrollTarget: Double;
    FPadTouchIndex: Integer;
    FPadSystems: TArray<string>;
    FPadSystemNames, FPadLabels: TDictionary<string, string>;
    FPadText: array[0..4] of TObjectList<TTextLayout>;
    FPadGlyphs: TObjectDictionary<FMX.Objects.TPath, TPictureGlyph>;
    FPadPlatformPosition, FPadPlatformVelocity, FPadPlatformTarget, FPadPlatformOrigin: Double;
    FPadPlatformPitch, FPadPlatformLastX: Single;
    FPadPlatformMaximum: Double;
    FPadPlatformTick, FPadPlatformLastTick: UInt64;
    FPadPlatformDown, FPadPlatformHorizontal, FPadPlatformVertical, FPadPlatformInterrupted: Boolean;
    FPadPlatformMoving, FPadPlatformSnapping: Boolean;
    FPadPlatformStart: TPointF;
    FPadPlatformHit: Integer;
    procedure ArrangePadPlatforms;
    procedure CancelPadPlatformTouch;
    procedure PadPlatformDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PadPlatformMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure PadPlatformUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PadPlatformTick(Sender: TObject);
    procedure BindPadScrollSlots(First: Integer);
    procedure LayoutPadScroll;
    procedure UpdatePictureSky;
    procedure AdvancePictureSky(Tick: UInt64);
    procedure SetPadScrollPosition(Value: Double);
    procedure EndPadScroll;
    procedure CancelPadTouch;
    function PadTouchStep: Single;
    procedure PadTouchDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PadTouchMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure PadTouchUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PadViewportResize(Sender: TObject);
    procedure PadReflowTick(Sender: TObject);
    procedure EnsurePadSlots(Count: Integer);
    procedure UpdatePadPlatforms(KeepActiveVisible: Boolean = False);
    procedure PictureMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure PictureClock(Sender: TObject);
    procedure PictureHelp;
    procedure PictureActivate;
    procedure PictureFocus(Row: Integer);
    procedure PictureSection(Index: Integer);
    procedure SetPicturePanel(Panel: TPicturePanel);
    function PictureChoiceCount: Integer;
    procedure PicturePanelCommand(Command: Integer);
    procedure PictureGameAction(Action: Integer);
    function PictureSearchIndex: Integer;
    function PictureHeaderCount: Integer;
    function PicturePlatform: Integer;
    function PictureLabel(const Key: string): string;
    function PictureActionCaption(Index: Integer): string;
    procedure LoadPictureArt(Image: TImage; const Location, Fallback: string; const Size: TSize; Tile: Boolean = False);
    procedure PadMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
    procedure LoadPadCover(Image: TImage; Game: TLibraryGame; const Size: TSize);
    procedure UpdatePadCoverSize(AfterResize: Boolean);
  private
    procedure SetPadTransition(Active: Boolean);
    procedure UpdatePadFrameClock;
    procedure PadFrame(const Time, DeltaTime: Double);
    procedure AdvancePadTransition(DT: Double);
    procedure PadTransitionTick(Sender: TObject);
    procedure FinishPadSelection;
    procedure LayoutPadSlots;
    procedure InitializePadView;
    procedure SelectPadStartPage;
    procedure UpdatePadHints;
    procedure AnimatePadSelection(Direction: Integer);
    procedure UpdatePadView(RebuildGames: Boolean = True);
    procedure ResizePadView;
    procedure SetPadMode(Enabled, Persist: Boolean);
    procedure TogglePadView(Sender: TObject);
    function ShelfActive: Boolean;
    procedure PadCommand(Command: Integer);
    procedure ChangePadPlatform(Delta: Integer);
  private
    FLoadThread: TLibraryLoader;
    FTimerScraping: TTimer;
    FScraper: TScreenScraperWorker;
    // The automatic preference is persisted. Manual requests and stops are session-only.
    FScraperOptions, FManualScraperOptions: TScraperOptions;
    FScrapeTarget: string;
    FScrapeStopped: Boolean;
    FScrapeSystemId: string;
    FScrapePending: Boolean;
    FScrapeRetryAt: UInt64;
    FScrapeGames: TDictionary<string, TLibraryGame>;
    FScrapeAttempted, FLogoAttempted: THashSet<string>;
    FStopAchievementScan, FStopAchievementSchedule: TProc;
    FVisibleAchievementCatalogs: TArray<TPair<Cardinal, TLibraryAchievementCatalog>>;
    FScanAchievementROMs, FAchievementsEnabled: Boolean;
    FAchievementAccount: IRAAccount;
    FAchievementCatalog, FAchievementDefinitions: TArray<TRAAchievementDefinition>;
    FAchievementUnlocks, FAchievementNewUnlocks: THashSet<Cardinal>;
    FAchievementEarnedCount: Integer;
    FAchievementUnlockDates: TDictionary<Cardinal, Int64>;
    FAchievementProgressLoading, FAchievementProgressKnown: Boolean;
    FAchievementBadges: TDictionary<string, TBytes>;
    FInspectorAchievementTiles: TArray<TLibraryAchievementTile>;
    FAchievementRows: TArray<TLibraryAchievementRow>;
    FAchievementDetailsKey, FAchievementStatus, FAchievementUser, FAchievementToken: string;
    FLastAchievementUser: string;
    FAchievementDetailsActive: TFunc<Boolean>;
    FStopAchievementDetails: TProc;
    FRenderingAchievementPreviews, FInspectorDescriptionExpanded: Boolean;
    FInspectorDescriptionLocation: string;
    FReloadPending, FClosing: Boolean;
    FStorage: IStorage;
    FGames: TObjectList<TLibraryGame>;
    FState: TMemIniFile;
    FSelected, FRecent: TLibraryGame;
    FContinueDisc: TLibraryGame;
    FContinueDiscSnapshotDirectory: string;
    FSystemFilter, FLetterFilter: string;
    FMode, FCardEnd: Integer;
    FSnapshotName: string;
    FSearch: TEdit;
    FLetterScroll: TVertScrollBox;
    FLetterButtons: TList<TButton>;
    FSaveButtons: array[0..2] of TButton;
    FSaveImages: array[0..2] of TImage;
    FPlatformButtons: TList<TButton>;
    FConfiguredPlatforms: TList<string>;
    FMetadataCache: TDictionary<string, IRomMetadata>;
    FSidebarPlatformButtons: TList<TButton>;
    FSidebarPlatformBorders: TList<TRectangle>;
    FTune: TTuneView;
    FNavButtons: array[0..3] of TButton;
    FNavIcons: array[0..3] of TPath;
    FCards: TList<TLibraryCard>;
    FTimerCoverResize: TTimer;
    FListMode, FBuilding, FArranging, FLayouting, FShowPlatform, FShowLetters: Boolean;
    FShowHiddenGames, FSidebarGroupByKind: Boolean;
    FInspectorOpen, FArrangingInspector: Boolean;
    FInspectorLayoutWidth: Single;
    FCardWidth: Integer;
    FContinueCollapse, FContinueExtent: Single;
    FOnPlay, FOnCloseGame, FOnFullscreen, FOnSettings, FOnOpen, FOnPresentationChanged: TNotifyEvent;
    FOnOpenOpticalDisc: TNotifyEvent;
    procedure OpenOpticalDiscClick(Sender: TObject);
    procedure StartScraping;
    procedure ClearManualScraping;
    function HasScrapeJob(Game: TLibraryGame): Boolean;
    procedure SetScrapingPlatform(const SystemId: string);
    procedure SetScrapingActive(const Value: Boolean);
    procedure ScrapingFinished(Sender: TObject);
    procedure ScrapingTick(Sender: TObject);
    procedure ClearCards;
    procedure ReleaseCard(Card: TLibraryCard);
    procedure ScheduleAchievementScan;
    procedure StartAchievementScan;
    procedure ResetAchievementScan;
    procedure ApplyAchievementStatus(const Games: TArray<TLibraryGame>; const Digests: TArray<string>);
    procedure RefreshAchievementDetails;
    procedure ResetAchievementDetails;
    procedure RenderAchievementPreviews;
    procedure UpdateAchievementOrder;
    procedure RenderAchievementPreview(Host: TLayout; Status: TLabel; var Tiles: TArray<TLibraryAchievementTile>);
    function CreateAchievementIcon(Host: TControl): TLibraryAchievementIcon;
    procedure SetAchievementIcon(const Icon: TLibraryAchievementIcon; const URL: string; Dimmed: Boolean = False);
    procedure RequestAchievementBadges(First, Count: Integer);
    procedure QueueAchievementBadge(const Active: TFunc<Boolean>; const URL: string; const Data: TBytes);
    procedure OpenAchievementsClick(Sender: TObject);
    procedure ReadAchievementUnlockDates;
    procedure UpdateAchievementProgress;
    procedure PopulateAchievementRows;
    procedure ResizeAchievementsOverlay;
    procedure RequestVisibleAchievementBadges;
    procedure ScrollAchievements(Delta: Single; Animate: Boolean = True);
    procedure UpdateCardStatus(Host: TLayout; Game: TLibraryGame);
    procedure SaveState;
    procedure LoadContinueDisc;
    procedure WriteContinueDisc;
    function FindGame(const Location: string): TLibraryGame;
    procedure FinishReload;
    procedure SetLoading(const Value: Boolean);
    procedure ReloadClick(Sender: TObject);
    function Matches(Game: TLibraryGame): Boolean;
    function GetSelected: TLibraryGame;
    function SnapshotDirectory(Game: TLibraryGame): string;
    function Snapshots(Game: TLibraryGame): TArray<TStorageSnapshot>;
    procedure LoadImage(Image: TImage; const Location: string; OnDone: TProc<Boolean> = nil; FitWidth: Integer = 320; FitHeight: Integer = 400; KeepPreview: Boolean = False; Tile: Boolean = False);
    function PreviewSize(const W, H: Single): TSize;
    procedure UpdateCardCovers(Sender: TObject);
    procedure LoadCardCover(Card: TLibraryCard; const Size: TSize);
    function FirstCardIndex: Integer;
    procedure ResetCardPage;
    procedure BuildCards(ReuseCards: Boolean = False);
    procedure ArrangeCards;
    procedure UpdateLetterNavigation(const Games: TList<TLibraryGame>);
    procedure ArrangeLetterNavigation;
    procedure GridResize(Sender: TObject);
    procedure BodyResize(Sender: TObject);
    procedure ScrollViewportChanged(Sender: TObject; const OldPosition, NewPosition: TPointF; const ContentSizeChanged: Boolean);
    procedure InspectorColumnsResized(Sender: TObject);
    procedure ArrangeInspector;
    procedure ArrangeInspectorDescription(Width: Single);
    procedure UpdateInspector;
    procedure UpdateFavoriteButton;
    procedure SelectContinueGame;
    procedure UpdateContinue(FindRecent: Boolean = True);
    procedure LoadContinueGamePreview;
    procedure ArrangeContinuePreview;
    procedure OpenClick(Sender: TObject);
    function TuneCover(const Title, PlatformId: string): string;
    procedure TuneClick(Sender: TObject);
    procedure TuneBack(Sender: TObject);
    procedure SettingsClick(Sender: TObject);
    procedure FilterClick(Sender: TObject);
    procedure BuildSidebarPlatforms(GroupByKind: Boolean);
    procedure UpdateSidebarPlatforms;
    procedure UpdateConfiguredPlatforms;
    procedure UpdatePlatformCombo;
    procedure PlatformChange(Sender: TObject);
    procedure ModeClick(Sender: TObject);
    procedure SearchChange(Sender: TObject);
    procedure LetterClick(Sender: TObject);
    procedure CardClick(Sender: TObject);
    procedure DetailsBackClick(Sender: TObject);
    {$IFDEF ISMOBILE}
    procedure CardTap(Sender: TObject; const Point: TPointF);
    {$ELSE}
    procedure CardDblClick(Sender: TObject);
    {$ENDIF}
    procedure PlayClick(Sender: TObject);
    procedure ResumeClick(Sender: TObject);
    procedure PlaySnapshot(const Location: string);
    procedure SaveClick(Sender: TObject);
    procedure FavoriteClick(Sender: TObject);
    procedure HideClick(Sender: TObject);
    procedure MoreClick(Sender: TObject);
  protected
    procedure Resize; override;
    procedure VisibleChanged; override;
  public
    constructor CreateLibrary(AOwner: TComponent; const Storage: IStorage; const AchievementAccount: IRAAccount = nil);
    destructor Destroy; override;
    procedure PollLibraryInput(Input: TInputManager; Active: Boolean);
    procedure LibraryKeyUp(Key: Word);
    function LibraryKey(Key: Word; PhysicalKeyboard: Boolean = True; KeyChar: WideChar = #0): Boolean;
    property GamepadMode: Boolean read FPadMode;
    procedure ApplyOrientationPresentation(Landscape: Boolean);
    procedure Reload;
    procedure ApplyPreferences;
    procedure ApplyScrapingPreferences;
    function ScrapingActive: Boolean;
    function GetScrapingPlatforms(out IDs: TArray<string>): Boolean;
    function RunScraping(const Options: TScraperOptions; const SystemId: string): Boolean;
    procedure RefreshAchievementPreferences;
    procedure RecordAchievementUnlock(const Digest, UserName: string; AchievementId: Cardinal);
    procedure ApplyLanguage(const PreviousLanguage: string);
    procedure RecordSession(const FileName, SnapshotDirectory: string; const SystemId: string = ''; const DisplayName: string = ''; const Metadata: IRomMetadata = nil);
    procedure PictureReturned;
    procedure PicturePaint(Sender: TObject; Canvas: TCanvas);
    function PictureBackground: TBitmap;
    function SnapshotFiles(const Directory: string): TArray<TStorageSnapshot>;
    procedure LoadPicturePreview(const Location: string; Target: TControl);
    function PictureSky(Index: Integer): TBitmap;
    function SettingsSky: Integer;
    procedure SavePictureOptions(Sky: Integer; Motion, Remember: Boolean);
    property PictureMotion: Boolean read FPictureMotion;
    property PictureRemember: Boolean read FPictureRemember;
    function SearchSummary(const Query: string): string;
    procedure ApplyPictureSearch(const Query: string);
    function RenamePictureSave(const Source: TStorageSnapshot; const NewName: string; InGame: Boolean): TStorageSnapshot;
    procedure RefreshSnapshots(const PreferredSave: string = '');
    procedure RecordSnapshotDirectory(const FileName, Directory: string);
    function CloseDetails: Boolean;
    property Selected: TLibraryGame read GetSelected;
    property SnapshotName: string read FSnapshotName;
    property OnPresentationChanged: TNotifyEvent read FOnPresentationChanged write FOnPresentationChanged;
    property OnFullscreen: TNotifyEvent read FOnFullscreen write FOnFullscreen;
    procedure SetRunningGame(const Title: string; Frame: TBitmap; ResumeAction, CloseAction: TNotifyEvent);
    property OnStoreCurrentSnapshot: TStoreCurrentSnapshot read FOnStoreCurrentSnapshot write FOnStoreCurrentSnapshot;
    property OnPlay: TNotifyEvent read FOnPlay write FOnPlay;
    property OnSettings: TNotifyEvent read FOnSettings write FOnSettings;
    property OnOpen: TNotifyEvent read FOnOpen write FOnOpen;
    property OnOpenOpticalDisc: TNotifyEvent read FOnOpenOpticalDisc write FOnOpenOpticalDisc;
  end;

function LibrarySystemFullName(const Id: string): string;

function LibrarySystemName(const Id: string): string;

function PictureTextLines(Canvas: TCanvas; const Text: string; MaxWidth: Single): TArray<string>;

procedure SoftenLibraryBackdrop(Bitmap: FMX.Graphics.TBitmap);

implementation

{$R *.fmx}

uses
  RM.PictureAudio, RM.PictureMotion, RM.Version,
  {$IFDEF ANDROID}
  Core.Storage.Android, FMX.Platform,
  {$ENDIF}
  System.IOUtils, System.Math, System.Math.Vectors, System.Hash,
  System.Character, System.Generics.Defaults, FMX.BehaviorManager, Core.GameList,
  FMX.Image, FMX.Surfaces, Core.Platforms, Core.SavePaths, Core.CD.Physical,
  RM.Icons, RM.SearchEdit, RM.Styles, RM.Controls.Lifetime, RM.Dialogs,
  RM.Settings.Platform, System.JSON, System.SyncObjs, Core.Emulation.Types,
  Core.PlatformServices, RA.Connection, RA.Hash, RA.Http, RA.Info, RA.Protocol;

const
  CardPageSize = 48;
  MaxLibraryCards = 3 * CardPageSize;
  ScraperUpdateInterval = 12000;
  SidebarPlatformHeadingHeight: Single = 46;

function LibraryFileTitle(const SystemId, FileName: string): string;
begin
  Result := TPath.GetFileNameWithoutExtension(FileName);
  var Resolve := PlatformServices(SystemId).SetTitle;
  if Assigned(Resolve) then
    Result := Resolve(Result);
end;

{$IFDEF ISMOBILE}
type
  TLibraryScrollBox = class(TVertScrollBox)
  private
    FInputTransform: TMatrix;
    FStableInput: Boolean;
    function InputPoint(const X, Y: Single): TPointF;
  protected
    procedure AniMouseDown(const Touch: Boolean; const X, Y: Single); override;
    procedure AniMouseMove(const Touch: Boolean; const X, Y: Single); override;
    procedure AniMouseUp(const Touch: Boolean; const X, Y: Single); override;
  end;

function TLibraryScrollBox.InputPoint(const X, Y: Single): TPointF;
begin
  Result := TPointF.Create(X, Y);
  if FStableInput and (ContentLayout <> nil) then
    Result := ContentLayout.LocalToAbsolute(Result) * FInputTransform;
end;

procedure TLibraryScrollBox.AniMouseDown(const Touch: Boolean; const X, Y: Single);
begin
  if not AniCalculations.Down then
  begin
    FStableInput := Touch and (ContentLayout <> nil);
    if FStableInput then
      FInputTransform := ContentLayout.InvertAbsoluteMatrix;
  end;
  inherited;
end;

procedure TLibraryScrollBox.AniMouseMove(const Touch: Boolean; const X, Y: Single);
begin
  // FMX supplies viewport-local points. Keep the gesture's initial coordinates
  // while collapsing the header moves and enlarges the viewport under the finger.
  var P := InputPoint(X, Y);
  inherited AniMouseMove(Touch, P.X, P.Y);
end;

procedure TLibraryScrollBox.AniMouseUp(const Touch: Boolean; const X, Y: Single);
begin
  var P := InputPoint(X, Y);
  inherited AniMouseUp(Touch, P.X, P.Y);
end;
{$ENDIF}

function LibrarySystemName(const Id: string): string;
begin
  if Id = '' then
    Exit(Translate('All'));
  var Info: TPlatformInfo;
  if TPlatformRegistry.Find(Id, Info) then
    Result := Translate(Info.ShortName)
  else
    Result := Id;
end;

function LibrarySystemFullName(const Id: string): string;
begin
  if Id = '' then
    Exit(Translate('All'));
  var Info: TPlatformInfo;
  if TPlatformRegistry.Find(Id, Info) then
    Result := Translate(Info.Name)
  else
    Result := Id;
end;

function LibraryDate(const Value: TDateTime): string;
begin
  if Trunc(Value) = Trunc(Date) then
    Result := Translate('today, ') + FormatDateTime('hh:nn', Value)
  else if Trunc(Value) = Trunc(Date) - 1 then
    Result := Translate('yesterday, ') + FormatDateTime('hh:nn', Value)
  else
    Result := FormatDateTime('dd.mm.yyyy hh:nn', Value);
end;

function TLibraryGame.GamepadCover: string;
begin
  Result := BoxCover;
  if Result = '' then
    Result := Cover;
end;

procedure TLibraryCard.ArrangeArtwork(Sender: TObject);
begin
  PathMissingCover.Visible := not ListMode and Cover.Bitmap.IsEmpty;
  if ListMode then
    Exit;
  var Height: Single := 0;
  if not Cover.Bitmap.IsEmpty then
    Height := Min(LayoutArtwork.Height, LayoutArtwork.Width * Cover.Bitmap.Height / Cover.Bitmap.Width);
  LayoutArtworkRow.Height := Height;
end;

function TLibraryGame.Key: string;
begin
  Result := THashSHA2.GetHashString(FileInfo.Location);
end;

function LibraryTitleLetter(const Title: string): string;
begin
  var Value := Title.Trim;
  Result := '#';
  if (Value <> '') and Value.Chars[0].IsLetter then
    Result := Value.Substring(0, 1).ToUpper;
end;

function TextLabel(Owner: TComponent; Parent: TFmxObject; const Text: string; Size: Single = 14): TLabel;
begin
  Result := TLabel.Create(Owner);
  Result.Parent := Parent;
  Result.Text := Text;
  Result.StyledSettings := [];
  Result.TextSettings.Font.Family := 'Segoe UI';
  Result.TextSettings.Font.Size := Size;
  Result.TextSettings.FontColor := ThemeTextColor;
  Result.TextSettings.Trimming := TTextTrimming.Character;
  Result.TextSettings.WordWrap := False;
  Result.HitTest := False;
end;

function PlatformComponentSuffix(const Id: string): string;
begin
  Result := '';
  for var Part in Id.Split(['-', '_']) do
    if Part <> '' then
      Result := Result + Part.Substring(0, 1).ToUpper + Part.Substring(1);
end;

function ActionButton(Owner: TComponent; Parent: TFmxObject; const Text: string; Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner);
  Result.Parent := Parent;
  Result.Text := Translate(Text);
  Result.StyledSettings := Result.StyledSettings - [TStyledSetting.Other];
  Result.TextSettings.Trimming := TTextTrimming.Character;
  Result.TextSettings.WordWrap := False;
  Result.Height := 42;
  Result.OnClick := Click;
end;

constructor TLibraryView.CreateLibrary(AOwner: TComponent; const Storage: IStorage; const AchievementAccount: IRAAccount);
begin
  FBuilding := True;
  inherited Create(AOwner);
  LabelBrandVersion.Text := RetroMulVersionLabel;
  FStorage := Storage;
  FAchievementAccount := AchievementAccount;
  FAchievementBadges := TDictionary<string, TBytes>.Create;
  FAchievementUnlocks := THashSet<Cardinal>.Create;
  FAchievementUnlockDates := TDictionary<Cardinal, Int64>.Create;
  FAchievementNewUnlocks := THashSet<Cardinal>.Create;
  {$IFDEF ISMOBILE}
  var IsMobile := True;
  {$ELSE}
  var IsMobile := False;
  {$ENDIF}
  FPanelGesture.Init(Self, PanelScrollTick);
  FNavigation := TLibraryNavigation.Create(IsMobile);
  FPadLabels := TDictionary<string, string>.Create;
  FPadSystemNames := TDictionary<string, string>.Create;
  FPadGlyphs := TObjectDictionary<FMX.Objects.TPath, TPictureGlyph>.Create([doOwnsValues]);
  FPadGames := TList<TLibraryGame>.Create;
  FGames := TObjectList<TLibraryGame>.Create;
  FCards := TList<TLibraryCard>.Create;
  FTimerCoverResize := TTimer.Create(Self);
  FTimerCoverResize.Name := 'TimerCoverResize';
  FTimerCoverResize.Enabled := False;
  FTimerCoverResize.Interval := 150;
  FTimerCoverResize.OnTimer := UpdateCardCovers;
  FScrapeGames := TDictionary<string, TLibraryGame>.Create;
  FScrapeAttempted := THashSet<string>.Create;
  FLogoAttempted := THashSet<string>.Create;
  FTimerScraping := TTimer.Create(Self);
  FTimerScraping.Name := 'TimerScraping';
  FTimerScraping.Interval := ScraperUpdateInterval;
  FTimerScraping.OnTimer := ScrapingTick;
  FLetterButtons := TList<TButton>.Create;
  FPlatformButtons := TList<TButton>.Create;
  FConfiguredPlatforms := TList<string>.Create;
  FMetadataCache := TDictionary<string, IRomMetadata>.Create;
  FSidebarPlatformButtons := TList<TButton>.Create;
  FSidebarPlatformBorders := TList<TRectangle>.Create;
  FState := FStorage.ReadConfig(FStorage.ConfigFile('library'));
  FPictureMotion := FState.ReadBool('View', 'PictureMotion', True);
  SetPictureAnimation(Owner, FPictureMotion);
  FPictureRemember := FState.ReadBool('View', 'PictureRemember', True);
  LoadContinueDisc;
  FCardEnd := CardPageSize;

  FLetterScroll := TVertScrollBox.Create(Self);
  FLetterScroll.Name := 'VertScrollBoxLetters';
  FLetterScroll.Parent := LayoutLetterNavigationSlot;
  FLetterScroll.Align := TAlignLayout.Client;
  FLetterScroll.ShowScrollBars := False;
  FLetterScroll.ScrollAnimation := TBehaviorBoolean.True;

  var AllLetters := ActionButton(Self, FLetterScroll, '*', LetterClick);
  AllLetters.Name := 'ButtonAllLetters';
  AllLetters.TagString := '';
  AllLetters.Hint := Translate('All');
  AllLetters.ShowHint := True;
  FLetterButtons.Add(AllLetters);
  {$IFDEF ISMOBILE}
  // Retain the standard control in the designer; use stable gesture coordinates at runtime.
  var Scroll := TLibraryScrollBox.Create(Self);
  Scroll.Align := VertScrollBoxScroll.Align;
  Scroll.Margins.Assign(VertScrollBoxScroll.Margins);
  Scroll.ScrollAnimation := VertScrollBoxScroll.ScrollAnimation;
  Scroll.StyleLookup := VertScrollBoxScroll.StyleLookup;
  Scroll.Parent := VertScrollBoxScroll.Parent;
  Scroll.TabOrder := VertScrollBoxScroll.TabOrder;

  LayoutGrid.Parent := Scroll;
  VertScrollBoxScroll.Free;
  VertScrollBoxScroll := Scroll;
  VertScrollBoxScroll.Name := 'LibraryScrollBoxScroll';
  {$ENDIF}
  ButtonConfigureLibrary.OnClick := SettingsClick;
  LayoutLibraryEmptyState.BringToFront;
  ButtonInspectorBack.OnClick := DetailsBackClick;
  ButtonReloadLibrary.OnClick := ReloadClick;
  RectangleContinueCover.Fill.Bitmap.WrapMode := TWrapMode.TileStretch;

  FNavButtons[0] := ButtonNav0;
  FNavIcons[0] := PathNavIcon0;
  FSaveImages[0] := ImageSavePreview0;
  FSaveButtons[0] := ButtonSaveButton0;
  FNavButtons[1] := ButtonNav1;
  FNavIcons[1] := PathNavIcon1;
  FSaveImages[1] := ImageSavePreview1;
  FSaveButtons[1] := ButtonSaveButton1;
  FNavButtons[3] := ButtonRetroTune;
  FNavIcons[3] := PathRetroTune;
  ButtonRetroTune.OnClick := TuneClick;
  FNavButtons[2] := ButtonNav2;
  FNavIcons[2] := PathNavIcon2;
  FSaveImages[2] := ImageSavePreview2;
  FSaveButtons[2] := ButtonSaveButton2;
  for var i := 0 to 2 do
  begin
    FNavButtons[i].OnClick := ModeClick;
    FNavButtons[i].TextSettings.HorzAlign := TTextAlign.Leading;
    FNavButtons[i].StylesData['text.Margins.Left'] := 48;
    FSaveButtons[i].OnClick := SaveClick;
  end;

  var AllButton := ActionButton(Self, LayoutFilterRow0, 'All', FilterClick);
  AllButton.Name := 'ButtonFilterAll';
  AllButton.Height := 31;
  FPlatformButtons.Add(AllButton);
  ButtonSidebarAll.OnClick := FilterClick;
  ButtonSidebarAll.StylesData['text.Margins.Left'] := 48;
  FSidebarPlatformButtons.Add(ButtonSidebarAll);
  RectangleSidebarAllSelection.Stroke.Color := ThemeAccentTextColor;
  FSidebarPlatformBorders.Add(RectangleSidebarAllSelection);
  for var platform in TPlatformRegistry.All do
  begin
    var Filter := ActionButton(Self, LayoutFilterRow0, platform.ShortName, FilterClick);
    Filter.Name := 'ButtonFilter' + PlatformComponentSuffix(platform.Id);
    Filter.TagString := platform.Id;
    Filter.Height := 31;
    FPlatformButtons.Add(Filter);
  end;

  for var Button in TArray<TButton>.Create(ButtonOpenRom, ButtonSettings, ButtonHelp) do
  begin
    Button.TextSettings.HorzAlign := TTextAlign.Leading;
    Button.StylesData['text.Margins.Left'] := 48;
  end;

  FSearch := TSearchEdit.Create(Self);
  FSearch.Name := 'SearchEditSearch';
  FSearch.Parent := LayoutSearchHost;
  FSearch.Align := TAlignLayout.Client;
  FSearch.TextPrompt := Translate('Search games');
  FSearch.OnChangeTracking := SearchChange;

  ButtonOpenRom.OnClick := OpenClick;
  if PhysicalCDSupported then
  begin
    LayoutOpenOpticalDisc.Visible := True;
    LayoutCompactOpenOpticalDisc.Visible := True;
    ButtonOpenOpticalDisc.OnClick := OpenOpticalDiscClick;
    ButtonCompactOpenOpticalDisc.OnClick := OpenOpticalDiscClick;
    ButtonOpenOpticalDisc.Hint := Translate('Open optical disc');
    ButtonCompactOpenOpticalDisc.Hint := ButtonOpenOpticalDisc.Hint;
    ButtonOpenRom.StylesData['text.Margins.Right'] := 50;
    ButtonCompactOpen.StylesData['text.Margins.Right'] := 36;
  end;
  ButtonSettings.OnClick := SettingsClick;
  ButtonCompactOpen.OnClick := OpenClick;
  ButtonCompactSettings.OnClick := SettingsClick;
  FormStyles.RelocalizeUI(Self, 'en');
  ButtonPlay.OnClick := PlayClick;
  ButtonFavorite.OnClick := FavoriteClick;
  ButtonHide.OnClick := HideClick;
  ButtonResume.OnClick := ResumeClick;
  ButtonPreviousMore.OnClick := MoreClick;
  ButtonMore.OnClick := MoreClick;
  LayoutBody.OnResize := BodyResize;
  LayoutGrid.OnResize := GridResize;
  LayoutInspectorColumns.OnResized := InspectorColumnsResized;
  {$IFDEF ISMOBILE}
  LayoutContinue.ClipChildren := True;
  {$ENDIF}
  VertScrollBoxScroll.OnViewportPositionChange := ScrollViewportChanged;
  InitializePadView;
  {$IFDEF ISMOBILE}
  FPadMode := True;
  ButtonGamepadView.Visible := False;
  {$ELSE}
  FPadMode := FState.ReadBool('View', 'Gamepad', False);
  {$ENDIF}
  FBuilding := False;
  ApplyPreferences;
  {$IFNDEF ISMOBILE}
  if FGamepadStartup <> 'remember' then
    FPadMode := False;
  {$ENDIF}
  FPadStartPending := FPadMode;
  Reload;
end;

destructor TLibraryView.Destroy;

  procedure CancelImages(Owner: TComponent);
  begin
    TBitmap.RemoveCallback(Owner);
    for var i := 0 to Owner.ComponentCount - 1 do
      CancelImages(Owner.Components[i]);
  end;

begin
  FClosing := True;
  UpdatePadFrameClock;
  FPanelGesture.Stop;
  if FTimerScraping <> nil then
    FTimerScraping.Enabled := False;
  if FScraper <> nil then
    FScraper.Terminate;
  FreeAndNil(FScraper);
  FScrapeGames.Free;
  FScrapeAttempted.Free;
  FLogoAttempted.Free;
  if Assigned(FStopAchievementDetails) then
    FStopAchievementDetails();
  ResetAchievementScan;
  FBuilding := True;
  for var Timer in [TimerPadTransition, TimerPadPlatforms, TimerPadLayout, TimerPictureEffects, TimerPictureClock, FTimerCoverResize] do
    if Timer <> nil then
    begin
      Timer.Enabled := False;
      Timer.OnTimer := nil;
    end;
  CancelPadTouch;
  CancelImages(Self);
  FPictureBackdrop.Free;
  for var Pool in FPadText do
    Pool.Free;
  FPadSystemNames.Free;
  FPadLabels.Free;
  FPadGlyphs.Free;
  FRunningFrame.Free;
  FOnResumeGame := nil;
  DisconnectControl(Self);
  FOnStoreCurrentSnapshot := nil;
  FOnPlay := nil;
  FOnCloseGame := nil;
  FOnFullscreen := nil;
  FOnSettings := nil;
  FOnOpen := nil;
  FOnOpenOpticalDisc := nil;
  FOnPresentationChanged := nil;
  if FLoadThread <> nil then
  begin
    FLoadThread.Terminate;
    FLoadThread.WaitFor;
    TThread.RemoveQueuedEvents(FLoadThread);
    FreeAndNil(FLoadThread);
  end;
  try
    // Controls borrow game/model pointers; keep those valid through UI teardown.
    inherited;
  finally
    FSelected := nil;
    FRecent := nil;
    FAchievementNewUnlocks.Free;
    FAchievementUnlockDates.Free;
    FAchievementUnlocks.Free;
    FAchievementBadges.Free;
    FNavigation.Free;
    FPadGames.Free;
    FCards.Free;
    FLetterButtons.Free;
    FConfiguredPlatforms.Free;
    FMetadataCache.Free;
    FPlatformButtons.Free;
    FSidebarPlatformButtons.Free;
    FSidebarPlatformBorders.Free;
    FContinueDisc.Free;
    FGames.Free;
    FState.Free;
  end;
end;

procedure TLibraryView.ClearCards;
begin
  for var Card in FCards do
    ReleaseCard(Card);
  FCards.Clear;
end;

procedure TLibraryView.ReleaseCard(Card: TLibraryCard);
begin
  Card.OnTap := nil;
  Card.Cover.Bitmap.RemoveCallback(Card.Cover);
  RetireControl(Card);
end;

constructor TLibraryLoader.Create(const Storage: IStorage; State: TMemIniFile; const OnComplete: TThreadMethod);
begin
  inherited Create(True);
  FStorage := Storage;
  FOnComplete := OnComplete;
  FGames := TObjectList<TLibraryGame>.Create;
  FState := TMemIniFile.Create('');
  var Lines := TStringList.Create;
  try
    State.GetStrings(Lines);
    FState.SetStrings(Lines);
  finally
    Lines.Free;
  end;
end;

destructor TLibraryLoader.Destroy;
begin
  inherited;
  FGames.Free;
  FState.Free;
end;

procedure TLibraryLoader.Execute;
var
  Directories: TObjectDictionary<string, TDictionary<string, string>>;

  function DirectoryEntries(const Folder: string; FoldersOnly: Boolean): TDictionary<string, string>;
  begin
    TStorage.CheckReadCancelled;
    var Key := BoolToStr(FoldersOnly) + ':' + Folder;
    if Directories.TryGetValue(Key, Result) then
      Exit;
    Result := TDictionary<string, string>.Create(TIStringComparer.Ordinal);
    Directories.Add(Key, Result);
    {$IFDEF ANDROID}
    if Folder.StartsWith('content://', True) then
    begin
      // SAF already returns display names with URIs; do not query each child again.
      for var Item in TAndroidStorage.Enumerate(Folder, False, FoldersOnly) do
        if not Result.ContainsKey(Item.Name) then
          Result.Add(Item.Name, Item.Location);
      Exit;
    end;
    {$ENDIF}
    var Candidates: TArray<string>;
    if FoldersOnly then
      Candidates := FStorage.Folders(Folder)
    else
      Candidates := FStorage.Files(Folder);
    for var Candidate in Candidates do
    begin
      TStorage.CheckReadCancelled;
      var Name := FStorage.Describe(Candidate).Name;
      if not Result.ContainsKey(Name) then
        Result.Add(Name, Candidate);
    end;
  end;

  function MetadataPath(const Folder, Relative: string): string;
  begin
    TStorage.CheckReadCancelled;
    Result := '';
    if Relative = '' then
      Exit;
    if not Folder.StartsWith('content://', True) then
      Exit(ScraperNativePath(Folder, Relative));
    // SAF identifiers are opaque. Cache names only for this scan so a reload
    // picks up additions, removals and changed provider permissions.
    Result := Folder;
    var Parts := Relative.Replace('\', '/').Split(['/']);
    for var i := 0 to High(Parts) do
    begin
      if (Parts[i] = '') or (Parts[i] = '.') then
        Continue;
      var Entries := DirectoryEntries(Result, i <> High(Parts));
      var Found: string;
      if not Entries.TryGetValue(Parts[i], Found) then
        Exit('');
      Result := Found;
    end;
  end;

  function MetadataKey(const Location: string): string;
  begin
    if Location.StartsWith('content://', True) then
      Exit(Location);
    Result := ExpandFileName(Location);
    {$IFDEF MSWINDOWS}
    Result := LowerCase(Result);
    {$ENDIF}
  end;

begin
  {$IFDEF RETROMUL_LIBRARY_TRACE}
  var Trace := TStringList.Create;
  var LoadStarted := TThread.GetTickCount64;
  {$ENDIF}
  var Cancellation := TStorage.BeginReadCancellation(
    procedure
    begin
      if Terminated then
        Abort;
    end);
  try
    for var platform in TPlatformRegistry.All do
    begin
      if Terminated then
        Abort;
      {$IFDEF RETROMUL_LIBRARY_TRACE}
      var PlatformStarted := TThread.GetTickCount64;
      var GamesBefore := FGames.Count;
      {$ENDIF}
      // Optional metadata enriches files found in the configured platform folder.
      var Metadata := TObjectList<TGameList>.Create(True);
      var Lookup := TDictionary<string, TGame>.Create;
      Directories := TObjectDictionary<string, TDictionary<string, string>>.Create([doOwnsValues]);
      try
        var Folder := FStorage.RomFolder(platform.Id);
        var DocumentFolder := Folder.StartsWith('content://', True);
        var XML := FindLibraryGameList(FStorage, Folder);
        if XML <> '' then
        begin
          var Catalog := TGameList.Create;
          Metadata.Add(Catalog);
          try
            var Stream := FStorage.OpenRead(XML);
            try
              Catalog.LoadFromStream(Stream);
            finally
              Stream.Free;
            end;
          except
            Catalog.Clear;
          end;
          for var Game in Catalog.Games do
          begin
            TStorage.CheckReadCancelled;
            var Key: string;
            if DocumentFolder then
              Key := ScraperRelativePathKey(Game.Path)
            else
              Key := MetadataKey(MetadataPath(Folder, Game.Path));
            Lookup.AddOrSetValue(Key, Game);
          end;
        end;
        for var FileInfo in FStorage.Roms(platform.Id) do
        begin
          if Terminated then
            Abort;
          var Item := TLibraryGame.Create;
          FGames.Add(Item);
          Item.FileInfo := FileInfo;
          Item.InLibrary := True;
          Item.SystemId := platform.Id;
          Item.Title := LibraryFileTitle(Item.SystemId, FileInfo.Name);
          var Entry: TGame := nil;
          var Key: string;
          if DocumentFolder then
            Key := ScraperRelativePathKey(FileInfo.RelativePath)
          else
            Key := MetadataKey(FileInfo.Location);
          if Lookup.TryGetValue(Key, Entry) then
          begin
            if Entry.Name <> '' then
              Item.Title := Entry.Name;
            // Resolve artwork only for files actually present in the library.
            var Thumbnail := MetadataPath(Folder, Entry.Thumbnail);
            if (Thumbnail <> '') and (DocumentFolder or FStorage.Exists(Thumbnail)) then
              Item.BoxCover := Thumbnail
            else
            begin
              var Box := MetadataPath(Folder, Entry.Box);
              if (Box <> '') and (DocumentFolder or FStorage.Exists(Box)) then
                Item.BoxCover := Box;
            end;
            var Logo := MetadataPath(Folder, Entry.Logo);
            if (Logo <> '') and (DocumentFolder or FStorage.Exists(Logo)) then
              Item.Logo := Logo;
            Item.Year := Copy(Entry.ReleaseDate, 1, 4);
            Item.Cover := MetadataPath(Folder, Entry.Image);
            if Item.Cover.IsEmpty then
              Item.Cover := Item.BoxCover;
            Item.Description := Entry.Desc;
            Item.Developer := Entry.Developer;
            Item.Genre := Entry.Genre;
            Item.Players := Entry.Players;
            Item.Favorite := Entry.Favorite;
            Item.Hidden := Entry.Hidden;
          end;
          Item.NeedsMetadata := (Entry = nil) or not Entry.HasMetadata;
          if Folder <> '' then
          begin
            var ScreenSystem := ScreenScraperSystem(platform, FileInfo.Name);
            if ScreenSystem <> '' then
            begin
              Item.ScrapeJob.Key := platform.Id + '|' + FileInfo.Location;
              Item.ScrapeJob.Folder := Folder;
              if DocumentFolder then
                Item.ScrapeJob.XMLFile := Folder
              else if XML <> '' then
                Item.ScrapeJob.XMLFile := XML
              else
                Item.ScrapeJob.XMLFile := TPath.Combine(Folder, 'gamelist.xml');
              Item.ScrapeJob.SystemId := platform.Id;
              Item.ScrapeJob.ScreenSystemId := ScreenSystem;
              Item.ScrapeJob.Location := FileInfo.Location;
              Item.ScrapeJob.Name := FileInfo.Name;
              Item.ScrapeJob.RelativePath := FileInfo.RelativePath;
              Item.ScrapeJob.Size := FileInfo.Size;
            end;
          end;
          Item.Favorite := FState.ReadBool('Favorites', Item.Key, Item.Favorite);
          Item.LastPlayed := FState.ReadFloat('Recent', Item.Key, 0);
        end;
      finally
        Directories.Free;
        Lookup.Free;
        Metadata.Free;
      end;
      {$IFDEF RETROMUL_LIBRARY_TRACE}
      Trace.Add(Format('%s: %d ms, %d games', [platform.Id,
            TThread.GetTickCount64 - PlatformStarted, FGames.Count - GamesBefore]));
      {$ENDIF}
    end;
    LoadRecentGames;
    FGames.Sort(TComparer<TLibraryGame>.Construct(
      function(const A, B: TLibraryGame): Integer
      begin
        Result := CompareText(A.Title, B.Title);
      end));
  except
    on E: Exception do
      FError := E.Message;
  end;
  {$IFDEF RETROMUL_LIBRARY_TRACE}
  try
    Trace.Add(Format('Scan total: %d ms, %d games; error=%s',
        [TThread.GetTickCount64 - LoadStarted, FGames.Count, FError]));
    Trace.SaveToFile(TPath.Combine(FStorage.Root, 'library-load-timing.txt'), TEncoding.UTF8);
  finally
    Trace.Free;
  end;
  {$ENDIF}
  if not Terminated then
    TThread.Queue(Self, FOnComplete);
end;

procedure TLibraryView.SetLoading(const Value: Boolean);
begin
  LayoutLibraryLoading.Visible := Value;
  AniIndicatorLibraryLoading.Enabled := Value;
  ButtonReloadLibrary.Enabled := not Value;
  VertScrollBoxScroll.Visible := not Value;
  LayoutFilters.Visible := not Value and not (PanelSidebar.Visible and VertScrollBoxPlatforms.Visible);
  LabelCount.Visible := not Value;
  if Value then
  begin
    LayoutLibraryEmptyState.Visible := False;
    if FConfiguredPlatforms.Count = 0 then
    begin
      LayoutPlatforms.Visible := False;
      VertScrollBoxPlatforms.Visible := False;
    end;
    LayoutLetterNavigationSlot.Visible := False;
    LayoutContinue.Visible := False;
    PanelInspector.Visible := False;
    LayoutInspectorOverlay.Visible := False;
    LabelCount.Text := '';
    LayoutLibraryLoading.BringToFront;
  end;
end;

procedure TLibraryView.ReloadClick(Sender: TObject);
begin
  Reload;
end;

procedure TLibraryView.Reload;
begin
  ResetAchievementDetails;
  SetPicturePanel(TPicturePanel.None);
  PaintBoxPictureSky.Visible := True;
  LayoutPadShelf.Visible := True;
  FPadError := '';
  CancelPadTouch;
  FinishPadSelection;
  if FLoadThread <> nil then
  begin
    FReloadPending := True;
    Exit;
  end;
  ResetAchievementScan;
  if FScraper <> nil then
    FScraper.Terminate;
  SetScrapingActive(False);
  FScrapePending := FManualScraperOptions.Enabled or (FScraperOptions.Enabled and not FScrapeStopped);
  FScrapeGames.Clear;
  FInspectorOpen := False;
  FLoadThread := TLibraryLoader.Create(FStorage, FState, FinishReload);
  FNavigation.Reset;
  SetLoading(True);
  UpdatePadView;
  FLoadThread.Start;
end;

procedure TLibraryView.FinishReload;
begin
  {$IFDEF RETROMUL_LIBRARY_TRACE}
  var FinishStarted := TThread.GetTickCount64;
  {$ENDIF}
  if FClosing then
    Exit;
  FLoadThread.WaitFor;
  var Error := FLoadThread.FError;
  if (Error = '') and not FReloadPending then
  begin
    FSelected := nil;
    FRecent := nil;
    ClearCards;
    FPadGames.Clear;
    FGames.Free;
    FGames := FLoadThread.FGames;
    FLoadThread.FGames := nil;
    // Session history and favorites may have changed while scanning.
    for var Game in FGames do
    begin
      FMetadataCache.TryGetValue(Game.FileInfo.Location, Game.FileInfo.Metadata);
      Game.Favorite := FState.ReadBool('Favorites', Game.Key, Game.Favorite);
      Game.LastPlayed := FState.ReadFloat('Recent', Game.Key, 0);
    end;
  end;
  FreeAndNil(FLoadThread);
  if FReloadPending then
  begin
    FReloadPending := False;
    Reload;
    Exit;
  end;
  SetLoading(False);
  for var Game in FGames do
    if Game.ScrapeJob.Key <> '' then
      FScrapeGames.AddOrSetValue(Game.ScrapeJob.Key, Game);
  StartScraping;
  UpdateConfiguredPlatforms;
  UpdateContinue;
  BuildCards;
  Resize;
  ScheduleAchievementScan;
  {$IFDEF RETROMUL_LIBRARY_TRACE}
  TFile.AppendAllText(TPath.Combine(FStorage.Root, 'library-load-timing.txt'),
    Format('UI total: %d ms', [TThread.GetTickCount64 - FinishStarted]) + sLineBreak, TEncoding.UTF8);
  {$ENDIF}
  if Error <> '' then
  begin
    LabelEmpty.Text := Translate('Unable to load library') + sLineBreak + Error;
    LabelEmpty.Visible := True;
    LayoutLibraryEmptyState.Visible := True;
    ButtonConfigureLibrary.Visible := False;
    if FPadMode then
      FPadError := LabelEmpty.Text;
  end;
end;

procedure TLibraryView.ApplyPreferences;
begin
  var GroupByKind: Boolean;
  var Ini := FStorage.ReadConfig(FStorage.ConfigFile('config'));
  try
    FScanAchievementROMs := Ini.ReadBool(RAAchievementsSection, RAScanLibraryROMsKey, RAScanLibraryROMsDefault);
    FAchievementsEnabled := Ini.ReadBool(RAAchievementsSection, 'Enabled', False);
    FLastAchievementUser := ReadRALastProgressUser(Ini);
    FListMode := Ini.ReadString('Library', 'View', 'grid') = 'list';
    FGamepadStartup := Ini.ReadString('Library', 'GamepadStartup', 'remember');
    ButtonRetroTune.Visible := Ini.ReadBool('Library', 'ShowRetroTune', True);
    LayoutSidebarNavigation.Height := 162 + 54 * Ord(ButtonRetroTune.Visible);
    if not ButtonRetroTune.Visible and (FTune <> nil) and FTune.Visible then
      TuneBack(Self);
    FShowPlatform := Ini.ReadBool('Library', 'ShowPlatform', True);
    FShowLetters := Ini.ReadBool('Library', 'ShowLetters', False);
    FShowHiddenGames := Ini.ReadBool('Library', 'ShowHiddenGames', False);
    GroupByKind := SameText(Ini.ReadString('Library', LibraryPlatformGroupingKey,
        LibraryPlatformGroupingManufacturer), LibraryPlatformGroupingType);
    if not FShowLetters then
      FLetterFilter := '';
    FCardWidth := EnsureRange(Ini.ReadInteger('Library', 'CardWidth', 170), 140, 240);
  finally
    Ini.Free;
  end;
  if (FSidebarPlatformButtons.Count = 1) or (GroupByKind <> FSidebarGroupByKind) then
    BuildSidebarPlatforms(GroupByKind);
  ApplyScrapingPreferences;
  ButtonGamepadView.Hint := Translate('Gamepad') + ' · F3';
  if FCards <> nil then
  begin
    BuildCards;
    UpdateContinue;
  end;
end;

procedure TLibraryView.ApplyScrapingPreferences;
begin
  var Ini := FStorage.ReadConfig(FStorage.ConfigFile('config'));
  try
    var Options := TScraperOptions.Read(Ini);
    if not FScraperOptions.SameSettings(Options) then
    begin
      if not FScraperOptions.SameAccount(Options) or not Options.Enabled then
        FScrapeAttempted.Clear;
      if FScraperOptions.Enabled <> Options.Enabled then
      begin
        FScrapeStopped := False;
        if not Options.Enabled then
          ClearManualScraping;
      end;
      FScraperOptions := Options;
      if FManualScraperOptions.Enabled then
      begin
        var LogosOnly := FManualScraperOptions.LogosOnly;
        FManualScraperOptions := Options;
        FManualScraperOptions.Enabled := True;
        FManualScraperOptions.LogosOnly := LogosOnly;
      end;
      FScrapePending := FManualScraperOptions.Enabled or (Options.Enabled and not FScrapeStopped);
      FScrapeRetryAt := 0;
      if FScraper <> nil then
      begin
        FScraper.Terminate;
        SetScrapingActive(False);
      end;
      StartScraping;
    end;
  finally
    Ini.Free;
  end;
end;

function TLibraryView.ScrapingActive: Boolean;
begin
  Result := FScrapePending or ((FScraper <> nil) and not FScraper.Cancelled and
    (not FScraper.Finished or (FScraper.RetryAfter > 0)));
end;

function TLibraryView.HasScrapeJob(Game: TLibraryGame): Boolean;
begin
  Result := Game.NeedsMetadata and not FScrapeAttempted.Contains(Game.ScrapeJob.Key);
end;

function TLibraryView.GetScrapingPlatforms(out IDs: TArray<string>): Boolean;
begin
  Result := FLoadThread = nil;
  if not Result then
    Exit;
  var Platforms := THashSet<string>.Create;
  try
    for var Game in FScrapeGames.Values do
      if HasScrapeJob(Game) then
        Platforms.Add(Game.ScrapeJob.SystemId);
    IDs := Platforms.ToArray;
  finally
    Platforms.Free;
  end;
end;

procedure TLibraryView.ClearManualScraping;
begin
  FScrapeTarget := '';
  FManualScraperOptions := Default(TScraperOptions);
end;

function TLibraryView.RunScraping(const Options: TScraperOptions; const SystemId: string): Boolean;
begin
  // A new request replaces the current batch once the worker has drained its updates.
  if FScraper <> nil then
  begin
    FScraper.Terminate;
    SetScrapingActive(False);
  end;
  FManualScraperOptions := Options;
  FManualScraperOptions.Enabled := True;
  FLogoAttempted.Clear;
  FScrapeTarget := SystemId;
  FScrapeStopped := False;
  FScrapePending := True;
  FScrapeRetryAt := 0;
  StartScraping;
  Result := ScrapingActive;
end;

procedure TLibraryView.StartScraping;
begin
  if not FScrapePending or (FScraper <> nil) or
    (FLoadThread <> nil) or (TThread.GetTickCount64 < FScrapeRetryAt) then
    Exit;
  var Jobs := TList<TScraperJob>.Create;
  try
    for var Game in FScrapeGames.Values do
    begin
      var Job := Game.ScrapeJob;
      if (FScrapeTarget <> '') and not SameText(FScrapeTarget, Job.SystemId) then
        Continue;
      if FManualScraperOptions.LogosOnly then
      begin
        if FLogoAttempted.Contains(Job.Key) then
          Continue;
        // File checks belong to the worker, including for previously loaded artwork.
        Job.LogoLocation := Game.Logo;
      end
      else if not HasScrapeJob(Game) then
        Continue;
      Jobs.Add(Job);
    end;
    FScrapePending := False;
    if Jobs.Count = 0 then
    begin
      ClearManualScraping;
      Exit;
    end;
    Jobs.Sort(TComparer<TScraperJob>.Construct(
      function(const Left, Right: TScraperJob): Integer
      begin
        Result := CompareText(Left.XMLFile, Right.XMLFile);
        if Result = 0 then
          Result := CompareText(Left.Location, Right.Location);
      end));
    var Options := FScraperOptions;
    if FManualScraperOptions.Enabled then
      Options := FManualScraperOptions;
    FScraper := TScreenScraperWorker.Create(FStorage, Options, Jobs.ToArray);
    FScraper.OnPlatformChanged := SetScrapingPlatform;
    FScraper.OnTerminate := ScrapingFinished;
    FScraper.Start;
    SetScrapingActive(True);
  finally
    Jobs.Free;
  end;
end;

procedure TLibraryView.SetScrapingPlatform(const SystemId: string);
begin
  FScrapeSystemId := SystemId;
  var Caption := Translate('Scanning library for metadata...');
  if SystemId <> '' then
    Caption := LibrarySystemName(SystemId) + '  ·  ' + Caption;
  PaintBoxPictureHeader.Repaint;
  LabelLibraryScan.Text := Caption;
end;

procedure TLibraryView.CancelScrapingClick(Sender: TObject);
begin
  ClearManualScraping;
  FScrapeStopped := True;
  FScrapePending := False;
  FScrapeRetryAt := 0;
  if FScraper <> nil then
    FScraper.Terminate;
  SetScrapingActive(False);
end;

procedure TLibraryView.SetScrapingActive(const Value: Boolean);
begin
  if Value then
    SetScrapingPlatform('');
  if (PanelLibraryScan.Visible <> Value) and (FPadHeader >= 3) then
    FPadHeader := Max(3, FPadHeader + IfThen(Value, 1, -1));
  PanelLibraryScan.Visible := Value;
  AniIndicatorLibraryScan.Enabled := Value;
  FPadHeader := Min(FPadHeader, PictureHeaderCount - 1);
  TimerPictureEffects.Enabled := True;
  UpdatePadHints;
end;

procedure TLibraryView.ScrapingFinished(Sender: TObject);
begin
  if not FClosing then
  begin
    SetScrapingActive(False);
    // OnTerminate runs before Finished is set. Drain on the next UI tick.
    FTimerScraping.Interval := 100;
  end;
end;

procedure TLibraryView.ScrapingTick(Sender: TObject);
begin
  if FClosing then
    Exit;
  var TitlesChanged := False;
  var SelectedChanged := False;
  var RecentChanged := False;
  var Changed := THashSet<TLibraryGame>.Create;
  try
    if FScraper <> nil then
    begin
      var Finished := FScraper.Finished;
      for var Update in FScraper.TakeUpdates do
      begin
        var Game: TLibraryGame;
        if (FLoadThread <> nil) or not FScrapeGames.TryGetValue(Update.Job.Key, Game) or
          (Game.ScrapeJob.XMLFile <> Update.Job.XMLFile) then
          Continue;
        if Update.LogosOnly then
          FLogoAttempted.Add(Update.Job.Key)
        else
          FScrapeAttempted.Add(Update.Job.Key);
        if not Update.Found then
          Continue;
        if Update.Logo <> '' then
        begin
          Game.Logo := Update.Logo;
          Changed.Add(Game);
          // A deleted file may have been restored at exactly the old path.
          for var Image in FPadLogos do
            if Image.TagString = Game.Logo then
              Image.TagString := '';
        end;
        if Update.LogosOnly then
          Continue;
        Game.NeedsMetadata := False;
        TitlesChanged := TitlesChanged or (Game.Title <> Update.Title);
        Game.Title := Update.Title;
        Game.Year := Copy(Update.ReleaseDate, 1, 4);
        Game.Description := Update.Description;
        Game.Developer := Update.Developer;
        Game.Genre := Update.Genre;
        Game.Players := Update.Players;
        Game.BoxCover := Update.Thumbnail;
        if Game.BoxCover = '' then
          Game.BoxCover := Update.Box;
        Game.Cover := Update.Image;
        if Game.Cover = '' then
          Game.Cover := Game.BoxCover;
        Changed.Add(Game);
        SelectedChanged := SelectedChanged or (Game = FSelected);
        RecentChanged := RecentChanged or (Game = FRecent);
      end;
      if Finished then
      begin
        if not FScraper.Cancelled and (FScraper.RetryAfter > 0) then
        begin
          FScrapeRetryAt := TThread.GetTickCount64 + FScraper.RetryAfter;
          FScrapePending := True;
        end;
        FreeAndNil(FScraper);
        FTimerScraping.Interval := ScraperUpdateInterval;
        if not FScrapePending then
          ClearManualScraping;
      end;
    end;
    if Changed.Count > 0 then
    begin
      if TitlesChanged then
        FGames.Sort(TComparer<TLibraryGame>.Construct(
          function(const Left, Right: TLibraryGame): Integer
          begin
            Result := CompareText(Left.Title, Right.Title);
          end));
      if FPadMode then
      begin
        FPadScrollFirst := -1;
        UpdatePadView(TitlesChanged);
        if SelectedChanged and PaintBoxPicturePanel.Visible then
          PaintBoxPicturePanel.Repaint;
      end
      else
      begin
        for var Card in FCards do
        begin
          var Game := TLibraryGame(Card.TagObject);
          if Changed.Contains(Game) then
          begin
            Card.TitleLabel.Text := Game.Title;
            LoadCardCover(Card, PreviewSize(Card.LayoutArtwork.Width, Card.LayoutArtwork.Height));
          end;
        end;
        if TitlesChanged then
          BuildCards(True);
        if SelectedChanged then
          UpdateInspector;
      end;
      if RecentChanged then
        UpdateContinue(False);
    end;
  finally
    Changed.Free;
  end;
  StartScraping;
end;

procedure TLibraryView.RefreshAchievementPreferences;
begin
  var Ini := FStorage.ReadConfig(FStorage.ConfigFile('config'));
  var ScanChanged: Boolean;
  try
    var Scan := Ini.ReadBool(RAAchievementsSection, RAScanLibraryROMsKey, RAScanLibraryROMsDefault);
    var Enabled := Ini.ReadBool(RAAchievementsSection, 'Enabled', False);
    ScanChanged := (Scan <> FScanAchievementROMs) or (Enabled <> FAchievementsEnabled);
    FScanAchievementROMs := Scan;
    FAchievementsEnabled := Enabled;
    FLastAchievementUser := ReadRALastProgressUser(Ini);
  finally
    Ini.Free;
  end;
  for var Card in FCards do
    UpdateCardStatus(Card.TitleLayout, TLibraryGame(Card.TagObject));
  PaintBoxPictureShelf.Repaint;
  RefreshAchievementDetails;
  if ScanChanged then
  begin
    ResetAchievementScan;
    for var Game in FGames do
      Game.AchievementChecked := False;
    ScheduleAchievementScan;
  end;
end;

procedure TLibraryView.ApplyLanguage(const PreviousLanguage: string);
begin
  FPadSystemNames.Clear;
  FPadLabels.Clear;
  FormStyles.RelocalizeUI(Self, PreviousLanguage);
  if FTune <> nil then
    FTune.RefreshLanguage;
  if PanelLibraryScan.Visible then
    SetScrapingPlatform(FScrapeSystemId);
  if PhysicalCDSupported then
  begin
    ButtonOpenOpticalDisc.Hint := Translate('Open optical disc');
    ButtonCompactOpenOpticalDisc.Hint := ButtonOpenOpticalDisc.Hint;
  end;
  for var Button in FPlatformButtons do
    Button.Text := LibrarySystemName(Button.TagString);
  for var Button in FSidebarPlatformButtons do
    Button.Text := LibrarySystemFullName(Button.TagString);

  // Rebuild data captions from the game records so titles and metadata stay intact.
  BuildCards;
  UpdateInspector;
  UpdateContinue;
  PaintBoxPicturePanel.Repaint;
end;

function TLibraryView.FindGame(const Location: string): TLibraryGame;
begin
  for var Game in FGames do
    if SameText(Game.FileInfo.Location, Location) then
      Exit(Game);
  Result := nil;
end;

function TLibraryLoader.FindGame(const Location: string): TLibraryGame;
begin
  for var Game in FGames do
    if SameText(Game.FileInfo.Location, Location) then
      Exit(Game);
  Result := nil;
end;

procedure TLibraryLoader.LoadRecentGames;
begin
  var Keys := TStringList.Create;
  try
    FState.ReadSection('RecentLocations', Keys);
    for var Key in Keys do
    begin
      var Location := FState.ReadString('RecentLocations', Key, '');
      if (Location = '') or IsOpticalCDLocation(Location) or (FindGame(Location) <> nil) then
        Continue;
      var platform: TPlatformInfo;
      if not TPlatformRegistry.Find(FState.ReadString('RecentSystems', Key, ''), platform) then
        Continue;
      // Removable files and document providers may be temporarily unavailable.
      try
        if not FStorage.Exists(Location) then
          Continue;
      except
        Continue;
      end;
      var Game := TLibraryGame.Create;
      FGames.Add(Game);
      Game.FileInfo.Location := Location;
      Game.FileInfo.Name := FState.ReadString('RecentNames', Key, TPath.GetFileName(Location));
      Game.InLibrary := False;
      Game.SystemId := platform.Id;
      Game.Title := LibraryFileTitle(Game.SystemId, Game.FileInfo.Name);
      Game.LastPlayed := FState.ReadFloat('Recent', Game.Key, 0);
      Game.Favorite := FState.ReadBool('Favorites', Game.Key, False);
    end;
  finally
    Keys.Free;
  end;
end;

procedure TLibraryView.LoadContinueDisc;
const
  Section = 'ContinueDisc';
begin
  var Location := FState.ReadString(Section, 'Location', '');
  var SystemId := FState.ReadString(Section, 'System', '');
  var DisplayName := FState.ReadString(Section, 'Name', '');
  var LastPlayed := FState.ReadFloat(Section, 'LastPlayed', 0);
  FContinueDiscSnapshotDirectory := FState.ReadString(Section, 'SnapshotDirectory', '');
  if Location = '' then
  begin
    // Older versions saved optical sessions alongside opened files.
    var Keys := TStringList.Create;
    try
      FState.ReadSection('RecentLocations', Keys);
      for var Key in Keys do
      begin
        var Candidate := FState.ReadString('RecentLocations', Key, '');
        var Played := FState.ReadFloat('Recent', Key, 0);
        var CandidateSystem := FState.ReadString('RecentSystems', Key, '');
        var platform: TPlatformInfo;
        if (Played <= LastPlayed) or not IsOpticalCDLocation(Candidate) or
          not TPlatformRegistry.Find(CandidateSystem, platform) then
          Continue;
        Location := Candidate;
        SystemId := platform.Id;
        DisplayName := FState.ReadString('RecentNames', Key, '');
        LastPlayed := Played;
        FContinueDiscSnapshotDirectory := FState.ReadString('Snapshots', Key, '');
      end;
    finally
      Keys.Free;
    end;
  end;
  var platform: TPlatformInfo;
  if not IsOpticalCDLocation(Location) or not TPlatformRegistry.Find(SystemId, platform) then
    Exit;
  FContinueDisc := TLibraryGame.Create;
  FContinueDisc.FileInfo := FStorage.Describe(Location);
  if DisplayName <> '' then
    FContinueDisc.FileInfo.Name := DisplayName;
  FContinueDisc.SystemId := platform.Id;
  FContinueDisc.Title := TPath.GetFileNameWithoutExtension(FContinueDisc.FileInfo.Name);
  FContinueDisc.LastPlayed := LastPlayed;
end;

procedure TLibraryView.WriteContinueDisc;
const
  Section = 'ContinueDisc';
begin
  FState.WriteString(Section, 'Location', FContinueDisc.FileInfo.Location);
  FState.WriteString(Section, 'System', FContinueDisc.SystemId);
  FState.WriteString(Section, 'Name', FContinueDisc.FileInfo.Name);
  FState.WriteFloat(Section, 'LastPlayed', FContinueDisc.LastPlayed);
  FState.WriteString(Section, 'SnapshotDirectory', FContinueDiscSnapshotDirectory);
end;

procedure TLibraryView.RecordSession(const FileName, SnapshotDirectory, SystemId, DisplayName: string; const Metadata: IRomMetadata);
begin
  var Optical := IsOpticalCDLocation(FileName);
  var Game: TLibraryGame := nil;
  if not Optical then
    Game := FindGame(FileName);
  var NewGame := (Game = nil) and not Optical;
  if Game = nil then
  begin
    var platform: TPlatformInfo;
    if not TPlatformRegistry.Find(SystemId, platform) then
      Exit;
    if Optical then
    begin
      if FContinueDisc = nil then
        FContinueDisc := TLibraryGame.Create;
      Game := FContinueDisc;
    end
    else
    begin
      Game := TLibraryGame.Create;
      FGames.Add(Game);
    end;
    Game.FileInfo.Location := FileName;
    Game.FileInfo.Name := DisplayName;
    if Game.FileInfo.Name = '' then
      if Optical then
        Game.FileInfo.Name := FStorage.Describe(FileName).Name
      else
        Game.FileInfo.Name := TPath.GetFileName(FileName);
    Game.InLibrary := False;
    Game.SystemId := platform.Id;
    Game.Title := LibraryFileTitle(Game.SystemId, Game.FileInfo.Name);
    if not Optical then
      Game.Favorite := FState.ReadBool('Favorites', Game.Key, False);
  end;
  Game.FileInfo.Metadata := Metadata;
  Game.LastPlayed := Now;
  if Optical then
  begin
    FContinueDiscSnapshotDirectory := '';
    if SnapshotDirectoryHasFiles(FStorage, SnapshotDirectory) then
      FContinueDiscSnapshotDirectory := SnapshotDirectory;
    WriteContinueDisc;
  end
  else
  begin
    if Metadata <> nil then
      FMetadataCache.AddOrSetValue(Game.FileInfo.Location, Metadata)
    else
      FMetadataCache.Remove(Game.FileInfo.Location);
    var Key := Game.Key;
    FState.WriteFloat('Recent', Key, Game.LastPlayed);
    FState.WriteString('RecentLocations', Key, Game.FileInfo.Location);
    FState.WriteString('RecentSystems', Key, Game.SystemId);
    FState.WriteString('RecentNames', Key, Game.FileInfo.Name);
    if SnapshotDirectoryHasFiles(FStorage, SnapshotDirectory) then
      FState.WriteString('Snapshots', Key, SnapshotDirectory)
    else
      FState.DeleteKey('Snapshots', Key);
  end;
  SaveState;
  if FLoadThread <> nil then
    FReloadPending := True
  else if NewGame and (PlatformAchievementMedia(Game.SystemId) <> nil) then
    ScheduleAchievementScan;
  var ContinueWasVisible := LayoutContinue.Visible;
  UpdateContinue;
  if FPadMode then
    UpdatePadView(FMode = 1)
  else if FMode = 1 then
    BuildCards(True)
  else if FSelected = Game then
    UpdateInspector;
  if ContinueWasVisible <> LayoutContinue.Visible then
    Resize;
end;

procedure TLibraryView.SaveState;
begin
  FStorage.WriteConfig(FState);
end;

function TLibraryView.Matches(Game: TLibraryGame): Boolean;
begin
  // Standalone ROMs belong to Recent; only scanned ROMs belong to the catalog.
  Result := (Game.InLibrary or (FMode = 1)) and
    (FShowHiddenGames or not Game.Hidden) and
    ((FSystemFilter = '') or (Game.SystemId = FSystemFilter)) and
    ((FMode <> 1) or (Game.LastPlayed > 0)) and ((FMode <> 2) or Game.Favorite) and
    ((FPadMode and ((FPictureQuery = '') or Game.Title.ToLower.Contains(FPictureQuery.ToLower))) or
    (not FPadMode and ((FSearch.Text = '') or Game.Title.ToLower.Contains(FSearch.Text.ToLower))));
end;

function TLibraryView.GetSelected: TLibraryGame;
begin
  Result := FSelected;
end;

function TLibraryView.SnapshotDirectory(Game: TLibraryGame): string;
begin
  if Game = nil then
    Exit('');
  if Game = FContinueDisc then
    Exit(FContinueDiscSnapshotDirectory);
  Result := FState.ReadString('Snapshots', Game.Key, '');
end;

function TLibraryView.Snapshots(Game: TLibraryGame): TArray<TStorageSnapshot>;
begin
  Result := nil;
  var Directory := SnapshotDirectory(Game);
  if Directory = '' then
    Exit;
  Result := SnapshotFiles(Directory);
  if Length(Result) = 0 then
    RecordSnapshotDirectory(Game.FileInfo.Location, '');
end;

function TLibraryView.SnapshotFiles(const Directory: string): TArray<TStorageSnapshot>;
begin
  Result := nil;
  if (Directory = '') or not FStorage.FolderExists(Directory) then
    Exit;
  var Items := TList<TStorageSnapshot>.Create;
  try
    for var Location in FStorage.Files(Directory) do
      if SameText(ExtractFileExt(Location), SNAPSHOT_EXTENSION) and FStorage.Exists(Location) then
      begin
        var Item := Default(TStorageSnapshot);
        Item.Name := ChangeFileExt(ExtractFileName(Location), '');
        Item.Location := Location;
        Item.Modified := FStorage.ModifiedTime(Location);
        Item.PreviewLocation := ChangeFileExt(Location, '.png');
        if not FStorage.Exists(Item.PreviewLocation) then
          Item.PreviewLocation := ChangeFileExt(Location, '.bmp');
        Items.Add(Item);
      end;
    Items.Sort(TComparer<TStorageSnapshot>.Construct(
      function(const A, B: TStorageSnapshot): Integer
      begin
        Result := CompareValue(B.Modified, A.Modified);
        if Result = 0 then
          Result := CompareText(A.Location, B.Location);
      end));
    Result := Items.ToArray;
  finally
    Items.Free;
  end;
end;

procedure PreparePictureTile(Bitmap: TBitmapSurface); forward;

procedure TLibraryView.LoadImage(Image: TImage; const Location: string; OnDone: TProc<Boolean>; FitWidth, FitHeight: Integer; KeepPreview, Tile: Boolean);
begin
  Image.Bitmap.RemoveCallback(Image);
  if not KeepPreview then
    Image.Bitmap := nil;
  try
    // Opening the file on the worker also detects missing files. In particular,
    // a synchronous Exists here would query Android's document provider on every step.
    if Location <> '' then
    begin
      var Transform: TSurfaceTransform := nil;
      if Tile then
        Transform := PreparePictureTile;
      Image.Bitmap.LoadFromFileAsync(Image, Location, FitWidth, FitHeight, OnDone, FStorage, Transform);
      Exit;
    end;
  except
    Image.Bitmap := nil;
  end;
  if Assigned(OnDone) then
    OnDone(False);
end;

function TLibraryView.PreviewSize(const W, H: Single): TSize;
begin
  var PixelScale: Single := 1;
  if Scene <> nil then
    PixelScale := Scene.GetSceneScale;
  Result := TSize.Create(Max(1, Ceil(W * PixelScale)), Max(1, Ceil(H * PixelScale)));
end;

procedure TLibraryView.UpdateCardCovers(Sender: TObject);
begin
  FTimerCoverResize.Enabled := False;
  if FClosing then
    Exit;
  if FPadMode then
  begin
    UpdatePadCoverSize(Sender = FTimerCoverResize);
    Exit;
  end;
  var Pending := False;
  for var Card in FCards do
  begin
    var Size := PreviewSize(Card.LayoutArtwork.Width, Card.LayoutArtwork.Height);
    if Card.CoverSize <> Size then
    begin
      // Load new cards immediately. Coalesce resize events while dragging the window.
      if Card.CoverSize.IsZero or (Sender = FTimerCoverResize) then
        LoadCardCover(Card, Size)
      else
        Pending := True;
    end;
  end;
  FTimerCoverResize.Enabled := Pending;
end;

procedure TLibraryView.LoadCardCover(Card: TLibraryCard; const Size: TSize);
begin
  var Game := TLibraryGame(Card.TagObject);
  var KeepPreview := not Card.CoverSize.IsZero and (Card.CoverSize <> Size);
  Card.CoverSize := Size;
  var UpdateArtwork: TProc<Boolean> :=
    procedure(Success: Boolean)
    begin
      Card.ArrangeArtwork(nil);
    end;
  var Fallback := Game.Cover;
  if Card.ListMode or (Game.BoxCover = '') or (Game.BoxCover = Fallback) then
    LoadImage(Card.Cover, Fallback, UpdateArtwork, Size.cx, Size.cy, KeepPreview)
  else
    LoadImage(Card.Cover, Game.BoxCover,
      procedure(Success: Boolean)
      begin
        if Success then
          Card.ArrangeArtwork(nil)
        else
          LoadImage(Card.Cover, Fallback, UpdateArtwork, Size.cx, Size.cy, KeepPreview);
      end, Size.cx, Size.cy, KeepPreview);
  Card.ArrangeArtwork(nil);
end;

procedure TLibraryView.RefreshSnapshots(const PreferredSave: string);
begin
  if FPicturePanel = TPicturePanel.SaveList then
  begin
    var Preferred := PreferredSave;
    if (Preferred = '') and (FPictureChoice < Length(FPictureSaves)) then
      Preferred := FPictureSaves[FPictureChoice].Location;
    ReloadPictureSaves(Preferred);
  end;
  UpdateInspector;
  UpdateContinue;
  UpdatePadView;
  Resize;
end;

procedure TLibraryView.RecordSnapshotDirectory(const FileName, Directory: string);
begin
  if FileName = '' then
    Exit;
  if IsOpticalCDLocation(FileName) then
  begin
    if (FContinueDisc = nil) or not SameText(FContinueDisc.FileInfo.Location, FileName) then
      Exit;
    var CurrentDirectory := '';
    if SnapshotDirectoryHasFiles(FStorage, Directory) then
      CurrentDirectory := Directory;
    if FContinueDiscSnapshotDirectory <> CurrentDirectory then
    begin
      FContinueDiscSnapshotDirectory := CurrentDirectory;
      WriteContinueDisc;
      SaveState;
    end;
    Exit;
  end;
  var Key := THashSHA2.GetHashString(FileName);
  var Game := FindGame(FileName);
  if Game <> nil then
    Key := Game.Key;
  if SnapshotDirectoryHasFiles(FStorage, Directory) then
  begin
    if FState.ReadString('Snapshots', Key, '') = Directory then
      Exit;
    FState.WriteString('Snapshots', Key, Directory);
  end
  else
  begin
    if not FState.ValueExists('Snapshots', Key) then
      Exit;
    FState.DeleteKey('Snapshots', Key);
  end;
  SaveState;
end;

type
  TLibraryAchievementROM = record
    Location, SystemId, Digest: string;
    Media: IEmulationAchievementMedia;
    ConsoleId: Cardinal;
  end;

const
  LegacyGBAConsoleId: Cardinal = Ord(TRARomConsole.GameBoyAdvance);

function LibraryAchievementStatusSection(ConsoleId: Cardinal): string;
begin
  // Retain the section read by existing GBA profiles.
  if ConsoleId = LegacyGBAConsoleId then
    Exit('GBA achievements');
  Result := 'Achievements ' + UIntToStr(ConsoleId);
end;

function ReadLibraryAchievementCatalog(ConsoleId: Cardinal; Hashes: THashSet<string>): Boolean;
begin
  Result := False;
  try
    var Client := TRAHttpClient.Create(RetroMulUserAgent);
    try
      var Response := Client.Post(TRARequest.FetchGamesList(ConsoleId));
      try
        for var Entry in ReadRAGamesList(Response) do
          if Entry.NumAchievements > 0 then
            for var Digest in Entry.SupportedHashes do
              Hashes.Add(Digest.ToLowerInvariant);
      finally
        Response.Free;
      end;
    finally
      Client.Free;
    end;
    Result := True;
  except
    // Only a successful catalog response can replace cached availability.
  end;
end;

function NewAchievementDetailsActivity(out Stop: TProc): TFunc<Boolean>; forward;

procedure TLibraryView.ApplyAchievementStatus(const Games: TArray<TLibraryGame>; const Digests: TArray<string>);
begin
  for var Index := 0 to High(Games) do
    Games[Index].AchievementHash := Digests[Index];
  for var Card in FCards do
    UpdateCardStatus(Card.TitleLayout, TLibraryGame(Card.TagObject));
  PaintBoxPictureShelf.Repaint;
  RefreshAchievementDetails;
end;

procedure TLibraryView.ResetAchievementScan;
begin
  if Assigned(FStopAchievementSchedule) then
    FStopAchievementSchedule();
  FStopAchievementSchedule := nil;
  if Assigned(FStopAchievementScan) then
    FStopAchievementScan();
  FStopAchievementScan := nil;
  FVisibleAchievementCatalogs := nil;
end;

procedure TLibraryView.ScheduleAchievementScan;
begin
  if FClosing or not FAchievementsEnabled or (FLoadThread <> nil) or not ParentedVisible or
    Assigned(FStopAchievementSchedule) or Assigned(FStopAchievementScan) then
    Exit;
  var Active := NewAchievementDetailsActivity(FStopAchievementSchedule);
  TThread.ForceQueue(nil,
    procedure
    begin
      if not Active() then
        Exit;
      FStopAchievementSchedule := nil;
      StartAchievementScan;
    end, 50);
end;

procedure TLibraryView.StartAchievementScan;
var
  Games: TArray<TLibraryGame>;
  ROMs: TArray<TLibraryAchievementROM>;

  procedure Add(Game: TLibraryGame);
  begin
    if (Game = nil) or (Game = FContinueDisc) or Game.AchievementChecked then
      Exit;
    // A game can be visible in both a card and the inspector or Continue section.
    Game.AchievementChecked := True;
    var ROM: TLibraryAchievementROM;
    ROM.Media := PlatformAchievementMedia(Game.SystemId);
    if ROM.Media = nil then
      Exit;
    ROM.ConsoleId := ROM.Media.ConsoleId;
    ROM.Location := Game.FileInfo.Location;
    ROM.SystemId := Game.SystemId;
    ROM.Digest := '';
    Games := Games + [Game];
    ROMs := ROMs + [ROM];
  end;

begin
  if FClosing or not FAchievementsEnabled or (FLoadThread <> nil) or not ParentedVisible or
    Assigned(FStopAchievementScan) then
    Exit;

  if FPadMode then
  begin
    Add(FSelected);
    if FPicturePanel = TPicturePanel.None then
    begin
      for var I := 0 to High(FPadCovers) do
      begin
        var Index := I + FPadScrollFirst;
        if (Index >= 0) and (Index < FPadGames.Count) then
          Add(FPadGames[Index]);
      end;
    end;
  end
  else
  begin
    if PanelInspector.ParentedVisible then
      Add(FSelected);
    if not LayoutInspectorOverlay.Visible then
    begin
      if LayoutContinue.ParentedVisible and (LayoutContinue.Height > 0) then
        Add(FRecent);
      var Viewport := VertScrollBoxScroll.AbsoluteRect;
      for var Card in FCards do
        if Card.ParentedVisible and Card.AbsoluteRect.IntersectsWith(Viewport) then
          Add(TLibraryGame(Card.TagObject));
    end;
  end;

  if Length(ROMs) = 0 then
    Exit;
  var Storage := FStorage;
  var ScanROMs := FScanAchievementROMs;
  var PreviousCatalogs := FVisibleAchievementCatalogs;
  var Active := NewAchievementDetailsActivity(FStopAchievementScan);
  TThread.CreateAnonymousThread(
    procedure
    begin
      var CacheLocation := Storage.ConfigFile('library-retroachievements-v1');
      var Cache: TMemIniFile;
      try
        Cache := Storage.ReadConfig(CacheLocation);
      except
        Cache := TMemIniFile.Create('');
      end;
      var Catalogs := TDictionary<Cardinal, TLibraryAchievementCatalog>.Create;
      var Hashes := THashSet<string>.Create;
      var Digests: TArray<string>;
      SetLength(Digests, Length(ROMs));
      try
        for var Pair in PreviousCatalogs do
          Catalogs.Add(Pair.Key, Pair.Value);
        var Cancellation := TStorage.BeginReadCancellation(
          procedure
          begin
            if not Active() then
              Abort;
          end);
        var HasHash := False;
        for var Index := 0 to High(ROMs) do
        begin
          if not Active() then
            Exit;
          var ROM := ROMs[Index];
          try
            ROM.Digest := CachedRAFileHash(Storage, Cache, ROM.SystemId, ROM.Location, ROM.Media, ScanROMs);
          except
            // Individual ROMs may be unavailable or unreadable.
          end;
          ROMs[Index].Digest := ROM.Digest;
          if ROM.Digest <> '' then
          begin
            HasHash := True;
            if Cache.ReadBool(LibraryAchievementStatusSection(ROM.ConsoleId), ROM.Digest, False) then
              Digests[Index] := ROM.Digest;
          end;
        end;

        var CacheData: TBytes := nil;
        if ScanROMs and HasHash and Active() then
        begin
          var Cached := Copy(Digests);
          TThread.ForceQueue(nil,
            procedure
            begin
              if Active() then
                ApplyAchievementStatus(Games, Cached);
            end);
          for var Index := 0 to High(ROMs) do
          begin
            if not Active() then
              Exit;
            var ROM := ROMs[Index];
            if ROM.Digest = '' then
              Continue;
            var Catalog: TLibraryAchievementCatalog;
            if not Catalogs.TryGetValue(ROM.ConsoleId, Catalog) then
            begin
              Hashes.Clear;
              Catalog.Loaded := ReadLibraryAchievementCatalog(ROM.ConsoleId, Hashes);
              Catalog.Hashes := Hashes.ToArray;
              TArray.Sort<string>(Catalog.Hashes);
              Catalogs.Add(ROM.ConsoleId, Catalog);
            end;
            if Catalog.Loaded then
            begin
              var Match: Integer;
              var Supported := TArray.BinarySearch<string>(Catalog.Hashes, ROM.Digest, Match);
              Cache.WriteBool(LibraryAchievementStatusSection(ROM.ConsoleId), ROM.Digest, Supported);
              if Supported then
                Digests[Index] := ROM.Digest
              else
                Digests[Index] := '';
            end;
          end;
          var Lines := TStringList.Create;
          try
            Cache.GetStrings(Lines);
            CacheData := TEncoding.UTF8.GetBytes(Lines.Text);
          finally
            Lines.Free;
          end;
        end;
        var UpdatedCatalogs := Catalogs.ToArray;
        TThread.ForceQueue(nil,
          procedure
          begin
            if not Active() then
              Exit;
            if CacheData <> nil then
            try
              Storage.WriteBytes(CacheLocation, CacheData);
            except
              // Read-only profiles still support current-session results.
            end;
            FVisibleAchievementCatalogs := UpdatedCatalogs;
            FStopAchievementScan := nil;
            ApplyAchievementStatus(Games, Digests);
            // The viewport may have moved while the previous batch was running.
            ScheduleAchievementScan;
          end);
      finally
        Hashes.Free;
        Catalogs.Free;
        Cache.Free;
      end;
    end).Start;
end;

function NewAchievementDetailsActivity(out Stop: TProc): TFunc<Boolean>;
begin
  var Cancelled: Integer := 0;
  Stop :=
    procedure
    begin
      TInterlocked.Exchange(Cancelled, 1);
    end;
  Result :=
    function: Boolean
    begin
      Result := TInterlocked.CompareExchange(Cancelled, 0, 0) = 0;
    end;
end;

procedure TLibraryView.ResetAchievementDetails;
begin
  if Assigned(FStopAchievementDetails) then
    FStopAchievementDetails();
  FStopAchievementDetails := nil;
  FAchievementDetailsActive := nil;
  FAchievementDetailsKey := '';
  FAchievementUser := '';
  FAchievementToken := '';
  FAchievementStatus := '';
  FAchievementCatalog := nil;
  FAchievementDefinitions := nil;
  FAchievementEarnedCount := 0;
  FAchievementProgressLoading := False;
  FAchievementProgressKnown := False;
  FAchievementUnlocks.Clear;
  FAchievementNewUnlocks.Clear;
  FAchievementUnlockDates.Clear;
  FAchievementBadges.Clear;
  CloseAchievementsClick(Self);
end;

procedure TLibraryView.RefreshAchievementDetails;
begin
  if FClosing or (LayoutAchievementsOverlay = nil) then
    Exit;
  var Key := '';
  var ProgressUser := '';
  var Credentials := Default(TRACredentials);
  if FAchievementsEnabled and (FSelected <> nil) and (FLoadThread = nil) and
    (FPadMode or PanelInspector.Visible) and
    (FSelected.AchievementHash <> '') then
  begin
    Key := FSelected.SystemId + ':' + FSelected.AchievementHash;
    if FAchievementAccount <> nil then
      Credentials := FAchievementAccount.Credentials;
    if (Credentials.UserName <> '') and (Credentials.Token <> '') then
      ProgressUser := Credentials.UserName
    else
      ProgressUser := FLastAchievementUser;
  end;
  if (Key = FAchievementDetailsKey) and (ProgressUser = FAchievementUser) and (Credentials.Token = FAchievementToken) then
  begin
    RenderAchievementPreviews;
    Exit;
  end;

  ResetAchievementDetails;
  FAchievementDetailsKey := Key;
  FAchievementUser := ProgressUser;
  FAchievementToken := Credentials.Token;
  if Key = '' then
  begin
    RenderAchievementPreviews;
    Exit;
  end;
  var Media := PlatformAchievementMedia(FSelected.SystemId);
  if Media = nil then
  begin
    ResetAchievementDetails;
    RenderAchievementPreviews;
    Exit;
  end;
  var Storage := FStorage;
  var ConsoleId := Media.ConsoleId;
  var Digest := FSelected.AchievementHash;
  var Active: TFunc<Boolean> := NewAchievementDetailsActivity(FStopAchievementDetails);
  var SignedIn := (Credentials.UserName <> '') and (Credentials.Token <> '');
  FAchievementDetailsActive := Active;
  FAchievementStatus := 'Loading...';
  RenderAchievementPreviews;

  TThread.CreateAnonymousThread(
    procedure
    begin
      if not Active() then
        Exit;
      var CachedGameIds: TArray<Cardinal>;
      var Cached := LoadRAGameAchievementCache(Storage, Digest, ConsoleId, CachedGameIds);
      var CachedUnlocks: TArray<Cardinal>;
      var HasProgress := (ProgressUser <> '') and
        LoadRAUnlockCache(Storage, Digest, ProgressUser, ConsoleId, CachedUnlocks);
      if Length(Cached) > 0 then
        TThread.Queue(nil,
          procedure
          begin
            if not Active() then
              Exit;
            FAchievementCatalog := Cached;
            FAchievementStatus := '';
            FAchievementProgressKnown := HasProgress;
            FAchievementProgressLoading := SignedIn and not HasProgress;
            for var Id in CachedUnlocks do
              FAchievementUnlocks.Add(Id);
            UpdateAchievementOrder;
          end);
      if not Active() then
        Exit;

      var Definitions: TArray<TRAAchievementDefinition>;
      var GameIds: TArray<Cardinal>;
      var Unlocks: TArray<Cardinal>;
      var ProgressKnown := False;
      var Status := '';
      if SignedIn then
      begin
        var Client: TRAHttpClient := nil;
        try
          try
            Client := TRAHttpClient.Create(RetroMulUserAgent);
            Definitions := FetchRAGameAchievements(Storage, Client, Credentials, Digest, ConsoleId, GameIds);
            if Length(Definitions) = 0 then
              Status := 'No achievement sets found.';
          except
            Status := 'Could not connect to RetroAchievements.';
          end;
          if (Length(Definitions) > 0) and Active() then
          begin
            if Length(Cached) = 0 then
              TThread.Queue(nil,
                procedure
                begin
                  if not Active() then
                    Exit;
                  FAchievementCatalog := Definitions;
                  FAchievementStatus := '';
                  FAchievementProgressLoading := True;
                  UpdateAchievementOrder;
                end);
            ProgressKnown := FetchRAAchievementUnlocks(Client, Credentials, GameIds, Active, Unlocks);
          end;
        finally
          Client.Free;
        end;
      end
      else
        Status := 'Sign in to RetroAchievements';

      TThread.Queue(nil,
        procedure
        begin
          if not Active() then
            Exit;
          if Length(Definitions) > 0 then
            FAchievementCatalog := Definitions;
          if Length(FAchievementCatalog) = 0 then
            FAchievementStatus := Status
          else
            FAchievementStatus := '';
          FAchievementProgressLoading := False;
          if ProgressKnown then
          begin
            FAchievementUnlocks.Clear;
            for var Id in FAchievementNewUnlocks do
              FAchievementUnlocks.Add(Id);
          end;
          for var Id in Unlocks do
            FAchievementUnlocks.Add(Id);
          FAchievementProgressKnown := ProgressKnown or HasProgress;
          if ProgressKnown then
            SaveRAUnlockCache(Storage, Digest, Credentials.UserName, ConsoleId, FAchievementUnlocks.ToArray);
          UpdateAchievementOrder;
        end);
    end).Start;
end;

function TLibraryView.CreateAchievementIcon(Host: TControl): TLibraryAchievementIcon;
begin
  Result.Image := TImage.Create(Host);
  Result.Image.Name := 'ImageAchievementBadge';
  Result.Image.Parent := Host;
  Result.Image.Align := TAlignLayout.Contents;
  Result.Image.Margins.Rect := RectF(3, 3, 3, 3);
  Result.Image.WrapMode := TImageWrapMode.Fit;
  Result.Image.HitTest := False;
  Result.Image.Visible := False;

  Result.Trophy := FMX.Objects.TPath.Create(Host);
  Result.Trophy.Name := 'PathAchievementTrophy';
  Result.Trophy.Parent := Host;
  Result.Trophy.Align := TAlignLayout.Center;
  Result.Trophy.SetBounds(0, 0, 22, 22);
  Result.Trophy.Data.Assign(PathCardAchievements.Data);
  Result.Trophy.Fill.Color := ThemeAccentTextColor;
  Result.Trophy.Stroke.Kind := TBrushKind.None;
  Result.Trophy.WrapMode := TPathWrapMode.Fit;
  Result.Trophy.HitTest := False;
end;

procedure TLibraryView.UpdateAchievementOrder;
begin
  SetLength(FAchievementDefinitions, Length(FAchievementCatalog));
  var Index := 0;
  for var Unlocked := True downto False do
  begin
    for var Entry in FAchievementCatalog do
      if FAchievementUnlocks.Contains(Entry.ID) = Unlocked then
      begin
        FAchievementDefinitions[Index] := Entry;
        Inc(Index);
      end;
    // Unlocks may include IDs outside the current game's visible achievement set.
    if Unlocked then
      FAchievementEarnedCount := Index;
  end;
  RenderAchievementPreviews;
  UpdatePictureAwards;
  if LayoutAchievementsOverlay.Visible then
  begin
    PopulateAchievementRows;
    UpdateAchievementProgress;
    RequestVisibleAchievementBadges;
  end;
end;

procedure GrayscaleAchievementBadge(Bitmap: TBitmap);
begin
  var Pixels: TBitmapData;
  if not Bitmap.Map(TMapAccess.ReadWrite, Pixels) then
    Exit;
  try
    for var Y := 0 to Bitmap.Height - 1 do
      for var X := 0 to Bitmap.Width - 1 do
      begin
        var Color := TAlphaColorRec(Pixels.GetPixel(X, Y));
        var Shade := Byte((54 * Color.R + 183 * Color.G + 19 * Color.B) shr 8);
        Color.R := Shade;
        Color.G := Shade;
        Color.B := Shade;
        Pixels.SetPixel(X, Y, TAlphaColor(Color));
      end;
  finally
    Bitmap.Unmap(Pixels);
  end;
end;

procedure TLibraryView.SetAchievementIcon(const Icon: TLibraryAchievementIcon; const URL: string; Dimmed: Boolean);
begin
  if (Icon.Image.TagString <> URL) or (Icon.Image.Tag <> Ord(Dimmed)) then
  begin
    Icon.Image.TagString := URL;
    Icon.Image.Tag := Ord(Dimmed);
    var IconOpacity: Single := IfThen(Dimmed, 0.78, 1.0);
    Icon.Image.Opacity := IconOpacity;
    Icon.Trophy.Opacity := IconOpacity;
    Icon.Image.Bitmap := nil;
    Icon.Image.Visible := False;
    Icon.Trophy.Visible := True;
  end;
  var Data: TBytes;
  if Icon.Image.Visible or not FAchievementBadges.TryGetValue(URL, Data) or (Length(Data) = 0) then
    Exit;
  var Stream := TBytesStream.Create(Data);
  try
    try
      Icon.Image.Bitmap.LoadFromStream(Stream);
      if Dimmed then
        GrayscaleAchievementBadge(Icon.Image.Bitmap);
      Icon.Image.Visible := not Icon.Image.Bitmap.IsEmpty;
      Icon.Trophy.Visible := not Icon.Image.Visible;
    except
      FAchievementBadges.AddOrSetValue(URL, nil);
    end;
  finally
    Stream.Free;
  end;
end;

procedure TLibraryView.RenderAchievementPreview(Host: TLayout; Status: TLabel; var Tiles: TArray<TLibraryAchievementTile>);
const
  BadgeWidth = 40;
  BadgeGap = 6;
begin
  var Count := 0;
  if TControl(Host.Parent).Visible then
    Count := Min(Length(FAchievementDefinitions), Max(0, Floor((Host.Width + BadgeGap) / (BadgeWidth + BadgeGap))));
  Host.BeginUpdate;
  try
    var Previous := Length(Tiles);
    if Count > Previous then
    begin
      SetLength(Tiles, Count);
      for var Index := Previous to Count - 1 do
      begin
        var Button := TButton.Create(Host);
        Button.Name := 'ButtonAchievementBadge' + IntToStr(Index);
        Button.Parent := Host;
        Button.Align := TAlignLayout.Left;
        Button.Width := BadgeWidth;
        Button.Margins.Right := BadgeGap;
        Button.StyleLookup := 'buttonstyle_subtle';
        Button.ShowHint := True;
        Button.Tag := Index;
        Button.OnClick := OpenAchievementsClick;
        Tiles[Index].Button := Button;
        Tiles[Index].Icon := CreateAchievementIcon(Button);
      end;
    end;
    for var Index := 0 to High(Tiles) do
    begin
      Tiles[Index].Button.Visible := Index < Count;
      Tiles[Index].Button.Position.X := Index * (BadgeWidth + BadgeGap);
      if Index < Count then
      begin
        var Entry := FAchievementDefinitions[Index];
        Tiles[Index].Button.Hint := Entry.Title + sLineBreak + Entry.Description;
        SetAchievementIcon(Tiles[Index].Icon, Entry.BadgeURL,
          FAchievementProgressKnown and not FAchievementUnlocks.Contains(Entry.ID));
      end
      else
      begin
        Tiles[Index].Button.Hint := '';
        SetAchievementIcon(Tiles[Index].Icon, '');
      end;
    end;
    Status.Text := '';
    if FAchievementStatus <> '' then
      Status.Text := Translate(FAchievementStatus);
    Status.Visible := Status.Text <> '';
  finally
    Host.EndUpdate;
  end;
  RequestAchievementBadges(0, Count);
end;

procedure TLibraryView.RenderAchievementPreviews;
begin
  if FPadMode then
  begin
    PaintBoxPictureHero.Repaint;
    if FPicturePanel in [TPicturePanel.Awards, TPicturePanel.Award] then
      PaintBoxPicturePanel.Repaint;
  end;
  if FRenderingAchievementPreviews or (LayoutInspectorAchievements = nil) then
    Exit;
  FRenderingAchievementPreviews := True;
  try
    var Visible := FAchievementsEnabled and (FAchievementDetailsKey <> '');
    var InspectorVisible := Visible and not FPadMode and PanelInspector.Visible;
    var Changed := LayoutInspectorAchievements.Visible <> InspectorVisible;
    LayoutInspectorAchievements.Visible := InspectorVisible;
    RenderAchievementPreview(LayoutInspectorAchievementBadges, LabelInspectorAchievementStatus,
      FInspectorAchievementTiles);
    if Changed and not FPadMode and PanelInspector.Visible then
      ArrangeInspector;
  finally
    FRenderingAchievementPreviews := False;
  end;
end;

procedure TLibraryView.AchievementPreviewResized(Sender: TObject);
begin
  if not FClosing and not FBuilding then
    RenderAchievementPreviews;
end;

procedure TLibraryView.RequestAchievementBadges(First, Count: Integer);
begin
  var Active: TFunc<Boolean> := FAchievementDetailsActive;
  if (Count <= 0) or not Assigned(Active) then
    Exit;
  var URLs := TList<string>.Create;
  var Pending: TArray<string>;
  try
    for var Index := First to Min(First + Count, Length(FAchievementDefinitions)) - 1 do
    begin
      var URL := FAchievementDefinitions[Index].BadgeURL;
      if (URL = '') or FAchievementBadges.ContainsKey(URL) then
        Continue;
      FAchievementBadges.Add(URL, nil);
      URLs.Add(URL);
    end;
    Pending := URLs.ToArray;
  finally
    URLs.Free;
  end;
  if Length(Pending) = 0 then
    Exit;

  var Storage := FStorage;
  TThread.CreateAnonymousThread(
    procedure
    begin
      var Client := TRAHttpClient.Create(RetroMulUserAgent);
      try
        for var URL in Pending do
        begin
          if not Active() then
            Exit;
          try
            var Data := LoadRABadgePNG(Storage, Client, URL);
            if Length(Data) > 0 then
              QueueAchievementBadge(Active, URL, Data);
          except
            // Keep the trophy for an unavailable badge.
          end;
        end;
      finally
        Client.Free;
      end;
    end).Start;
end;

procedure TLibraryView.QueueAchievementBadge(const Active: TFunc<Boolean>; const URL: string; const Data: TBytes);
begin
  TThread.Queue(nil,
    procedure
    begin
      if not Active() then
        Exit;
      FAchievementBadges.AddOrSetValue(URL, Data);
      for var Tile in FInspectorAchievementTiles do
        if Tile.Button.Visible and (Tile.Icon.Image.TagString = URL) then
          SetAchievementIcon(Tile.Icon, URL, Tile.Icon.Image.Tag <> 0);
      if FPicturePanel in [TPicturePanel.Awards, TPicturePanel.Award] then
        PaintBoxPicturePanel.Repaint;
      if LayoutAchievementsOverlay.Visible then
        for var Row in FAchievementRows do
          if Row.Panel.Visible and (Row.Icon.Image.TagString = URL) then
            SetAchievementIcon(Row.Icon, URL);
    end);
end;

const
  AchievementRowHeight = 76;

procedure TLibraryView.OpenAchievementsClick(Sender: TObject);
begin
  if not FAchievementsEnabled or (FSelected = nil) or (Length(FAchievementDefinitions) = 0) then
    Exit;
  var IndexToShow := EnsureRange(TButton(Sender).Tag, 0, High(FAchievementDefinitions));
  PopulateAchievementRows;
  LabelAchievementsGame.Text := FSelected.Title;
  LayoutAchievementsOverlay.Visible := True;
  ReadAchievementUnlockDates;
  UpdateAchievementProgress;
  ResizeAchievementsOverlay;
  VertScrollBoxAchievements.RealignContent;
  VertScrollBoxAchievements.ViewportPosition := TPointF.Zero;
  ScrollAchievements(IndexToShow * AchievementRowHeight, False);
  ButtonCloseAchievements.SetFocus;
  RequestVisibleAchievementBadges;
end;

procedure TLibraryView.PopulateAchievementRows;
begin
  LayoutAchievementList.BeginUpdate;
  try
    var Previous := Length(FAchievementRows);
    if Previous < Length(FAchievementDefinitions) then
    begin
      SetLength(FAchievementRows, Length(FAchievementDefinitions));
      for var Index := Previous to High(FAchievementRows) do
      begin
        var Row := TLayout.Create(LayoutAchievementList);
        Row.Name := 'LayoutAchievementRow' + IntToStr(Index);
        Row.Parent := LayoutAchievementList;
        Row.Align := TAlignLayout.Top;
        Row.Height := AchievementRowHeight;
        Row.Padding.Rect := RectF(4, 0, 4, 0);
        var Divider := TRectangle.Create(Row);
        Divider.Name := 'RectangleAchievementDivider';
        Divider.Parent := Row;
        Divider.Align := TAlignLayout.MostBottom;
        Divider.Height := 1;
        Divider.Fill.Color := $FF474858;
        Divider.Stroke.Kind := TBrushKind.None;
        Divider.HitTest := False;
        FAchievementRows[Index].Divider := Divider;
        Row.ShowHint := True;
        FAchievementRows[Index].Panel := Row;

        var IconHost := TLayout.Create(Row);
        IconHost.Name := 'LayoutAchievementIcon';
        IconHost.Parent := Row;
        IconHost.Align := TAlignLayout.Left;
        IconHost.Width := 54;
        IconHost.Margins.Right := 12;
        IconHost.HitTest := False;
        FAchievementRows[Index].Icon := CreateAchievementIcon(IconHost);

        var StatusHost := TLayout.Create(Row);
        StatusHost.Name := 'LayoutAchievementUnlockedMark';
        StatusHost.Parent := Row;
        StatusHost.Align := TAlignLayout.Right;
        StatusHost.Width := 26;
        StatusHost.HitTest := False;
        var Mark := PathAchievementUnlockedTemplate.Clone(StatusHost) as FMX.Objects.TPath;
        Mark.Name := 'PathAchievementUnlocked';
        Mark.Parent := StatusHost;
        Mark.Align := TAlignLayout.Center;
        Mark.SetBounds(0, 0, 16, 16);
        FAchievementRows[Index].UnlockedMark := Mark;

        var TextHost := TLayout.Create(Row);
        TextHost.Name := 'LayoutAchievementText';
        TextHost.Parent := Row;
        TextHost.Align := TAlignLayout.Client;
        TextHost.HitTest := False;
        var Lines := TLayout.Create(TextHost);
        Lines.Name := 'LayoutAchievementLines';
        Lines.Parent := TextHost;
        Lines.Align := TAlignLayout.VertCenter;
        Lines.Height := 58;
        Lines.HitTest := False;
        var Title := TextLabel(Row, Lines, '', 14);
        Title.Name := 'LabelAchievementTitle';
        Title.Align := TAlignLayout.Top;
        Title.Height := 20;
        Title.TextSettings.VertAlign := TTextAlign.Center;
        Title.TextSettings.Font.Style := [TFontStyle.fsBold];
        FAchievementRows[Index].Title := Title;
        var Description := TextLabel(Row, Lines, '', 13);
        Description.Name := 'LabelAchievementDescription';
        Description.Align := TAlignLayout.Client;
        Description.TextSettings.WordWrap := False;
        Description.TextSettings.VertAlign := TTextAlign.Center;
        FAchievementRows[Index].Description := Description;
        var Status := TextLabel(Row, Lines, '', 12);
        Status.Name := 'LabelAchievementStatus';
        Status.Align := TAlignLayout.Bottom;
        Status.Height := 18;
        Status.TextSettings.VertAlign := TTextAlign.Center;
        Status.TextSettings.FontColor := ThemeSecondaryTextColor;
        FAchievementRows[Index].Status := Status;
      end;
    end;
    for var Index := 0 to High(FAchievementRows) do
    begin
      var Row := FAchievementRows[Index];
      Row.Panel.Visible := Index < Length(FAchievementDefinitions);
      Row.Panel.Position.Y := Index * AchievementRowHeight;
      Row.Divider.Visible := Index < High(FAchievementDefinitions);
      if Row.Panel.Visible then
      begin
        var Entry := FAchievementDefinitions[Index];
        Row.Title.Text := Entry.Title.Replace(#13, '').Replace(#10, ' ');
        Row.Description.Text := Entry.Description.Replace(#13, '').Replace(#10, ' ');
        SetAchievementIcon(Row.Icon, Entry.BadgeURL);
      end
      else
        SetAchievementIcon(Row.Icon, '');
    end;
    LayoutAchievementList.Height := Length(FAchievementDefinitions) * AchievementRowHeight;
  finally
    LayoutAchievementList.EndUpdate;
  end;
  VertScrollBoxAchievements.RealignContent;
  ScrollAchievements(0, False);
end;

procedure TLibraryView.ReadAchievementUnlockDates;
begin
  var Media := PlatformAchievementMedia(FSelected.SystemId);
  if Media <> nil then
    LoadRAUnlockDates(FStorage, FSelected.AchievementHash, FAchievementUser, Media.ConsoleId,
      FAchievementUnlockDates);
end;

procedure TLibraryView.UpdateAchievementProgress;
begin
  if not LayoutAchievementsOverlay.Visible then
    Exit;
  var Total := Length(FAchievementDefinitions);
  for var Index := 0 to Total - 1 do
  begin
    var Entry := FAchievementDefinitions[Index];
    var Row := FAchievementRows[Index];
    var Unlocked := FAchievementUnlocks.Contains(Entry.ID);
    Row.UnlockedMark.Visible := Unlocked;
    Row.Panel.Hint := Entry.Title + sLineBreak + Entry.Description;
    if Unlocked then
    begin
      var Awarded: Int64;
      if FAchievementUnlockDates.TryGetValue(Entry.ID, Awarded) then
        Row.Status.Text := DateToStr(UnixToDateTime(Awarded, False))
      else
        Row.Status.Text := Translate('Achievement unlocked');
    end
    else if FAchievementProgressKnown then
      Row.Status.Text := Translate('Not earned')
    else
      Row.Status.Text := '';
    if Row.Status.Text <> '' then
      Row.Panel.Hint := Row.Panel.Hint + sLineBreak + Row.Status.Text;
  end;
  LabelAchievementsProgress.ShowHint := not FAchievementProgressKnown;
  LabelAchievementsProgress.Hint := '';
  if FAchievementProgressKnown then
    LabelAchievementsProgress.Text := Format('%d / %d', [FAchievementEarnedCount, Total])
  else
  begin
    LabelAchievementsProgress.Text := #$2014 + ' / ' + IntToStr(Total);
    if FAchievementProgressLoading then
      LabelAchievementsProgress.Hint := Translate('Loading...')
    else
      LabelAchievementsProgress.Hint := Translate('Could not connect to RetroAchievements.');
  end;
end;

procedure TLibraryView.RecordAchievementUnlock(const Digest, UserName: string; AchievementId: Cardinal);
begin
  if not FAchievementsEnabled or (FAchievementDetailsKey = '') or (FSelected = nil) or
    not SameText(FAchievementUser, UserName) or (Digest = '') or not SameText(FSelected.AchievementHash, Digest) then
    Exit;
  FAchievementNewUnlocks.Add(AchievementId);
  if LayoutAchievementsOverlay.Visible then
    ReadAchievementUnlockDates;
  if FAchievementUnlocks.Add(AchievementId) then
  begin
    UpdateAchievementOrder;
    var Media := PlatformAchievementMedia(FSelected.SystemId);
    if FAchievementProgressKnown and (Media <> nil) then
      SaveRAUnlockCache(FStorage, FSelected.AchievementHash, UserName, Media.ConsoleId,
        FAchievementUnlocks.ToArray);
  end
  else
    UpdateAchievementProgress;
end;

procedure TLibraryView.CloseAchievementsClick(Sender: TObject);
begin
  if (LayoutAchievementsOverlay <> nil) and LayoutAchievementsOverlay.Visible then
    LayoutAchievementsOverlay.Visible := False;
end;

procedure TLibraryView.ResizeAchievementsOverlay;
begin
  if (LayoutAchievementsOverlay = nil) or not LayoutAchievementsOverlay.Visible then
    Exit;
  PanelAchievements.Width := Min(680, Max(0, LayoutAchievementsOverlay.Width - 24));
  PanelAchievements.Height := Min(580, Max(0, LayoutAchievementsOverlay.Height - 24));
  LayoutAchievementsOverlay.BringToFront;
end;

procedure TLibraryView.ScrollAchievements(Delta: Single; Animate: Boolean);
begin
  if Animate then
    VertScrollBoxAchievements.AniCalculations.MouseWheel(0, Delta)
  else
    VertScrollBoxAchievements.ViewportPosition := PointF(0, EnsureRange(
        VertScrollBoxAchievements.ViewportPosition.Y + Delta, 0,
        Max(0, LayoutAchievementList.Height - VertScrollBoxAchievements.Height)));
end;

procedure TLibraryView.AchievementListScrolled(Sender: TObject; const OldViewportPosition, NewViewportPosition: TPointF; const ContentSizeChanged: Boolean);
begin
  RequestVisibleAchievementBadges;
end;

procedure TLibraryView.RequestVisibleAchievementBadges;
begin
  if not FClosing and not FBuilding and (LayoutAchievementsOverlay <> nil) and LayoutAchievementsOverlay.Visible then
    RequestAchievementBadges(Max(0, Floor(VertScrollBoxAchievements.ViewportPosition.Y / AchievementRowHeight)),
      Ceil(VertScrollBoxAchievements.Height / AchievementRowHeight) + 1);
end;

procedure TLibraryView.UpdateCardStatus(Host: TLayout; Game: TLibraryGame);
begin
  var Status := Host.FindComponent('LayoutCardStatus') as TLayout;
  var Favorite := (Game <> nil) and Game.Favorite;
  var Achievements := FAchievementsEnabled and (Game <> nil) and (Game.AchievementHash <> '');
  if not (Favorite or Achievements) then
  begin
    if Status <> nil then
      Status.Visible := False;
    Exit;
  end;
  if Status = nil then
  begin
    Status := LayoutCardStatusTemplate.Clone(Host) as TLayout;
    Status.Name := 'LayoutCardStatus';
    Status.Parent := Host;
  end;
  (Status.Children[0] as TLayout).Visible := Favorite;
  (Status.Children[1] as TLayout).Visible := Achievements;
  Status.Width := 20 * (Ord(Favorite) + Ord(Achievements));
  Status.Visible := True;
end;

function TLibraryView.FirstCardIndex: Integer;
begin
  Result := Max(0, FCardEnd - MaxLibraryCards);
end;

procedure TLibraryView.BuildCards(ReuseCards: Boolean);
begin
  if FBuilding or (FLoadThread <> nil) or (LayoutGrid = nil) then
    Exit;

  if FPadMode then
  begin
    ClearCards;
    UpdatePadView;
    Resize;
    Exit;
  end;
  var PreviousSelected := FSelected;
  FBuilding := True;
  try
    var MatchesList := TList<TLibraryGame>.Create;
    var Reusable: TDictionary<TLibraryGame, TLibraryCard> := nil;
    try
      for var Game in FGames do
        if Matches(Game) then
          MatchesList.Add(Game);

      // Index the current search and platform before filtering by initial.
      if FShowLetters then
        UpdateLetterNavigation(MatchesList)
      else
        FLetterScroll.Visible := False;
      if FLetterFilter <> '' then
        for var i := MatchesList.Count - 1 downto 0 do
          if LibraryTitleLetter(MatchesList[i].Title) <> FLetterFilter then
            MatchesList.Delete(i);
      if FMode = 1 then
        MatchesList.Sort(TComparer<TLibraryGame>.Construct(
          function(const A, B: TLibraryGame): Integer
          begin
            Result := CompareValue(B.LastPlayed, A.LastPlayed);
          end));

      FCardEnd := Min(FCardEnd, Max(CardPageSize, MatchesList.Count));
      var First := FirstCardIndex;
      var PastLast := Min(FCardEnd, MatchesList.Count);
      if ReuseCards then
      begin
        // Retire outgoing controls and cancel their cover callbacks before creating any new cards.
        Reusable := TDictionary<TLibraryGame, TLibraryCard>.Create(PastLast - First);
        for var i := First to PastLast - 1 do
          Reusable.Add(MatchesList[i], nil);
        for var Card in FCards do
        begin
          var Game := TLibraryGame(Card.TagObject);
          if Reusable.ContainsKey(Game) then
            Reusable[Game] := Card
          else
            ReleaseCard(Card);
        end;
        FCards.Clear;
      end
      else
        ClearCards;

      var SelectedVisible := MatchesList.Contains(FSelected);
      if not SelectedVisible then
      begin
        FSelected := nil;
        if MatchesList.Count > 0 then
          FSelected := MatchesList[First];
      end;

      LabelCount.Text := IntToStr(MatchesList.Count) + Translate(' games');
      for var i := First to PastLast - 1 do
      begin
        var Game := MatchesList[i];
        var Card: TLibraryCard;
        if (Reusable <> nil) and Reusable.TryGetValue(Game, Card) and (Card <> nil) then
        begin
          FCards.Add(Card);
          Continue;
        end;
        Card := TLibraryCard.Create(LayoutGrid);
        Card.Parent := LayoutGrid;
        Card.HitTest := True;
        Card.ListMode := FListMode;
        Card.TagObject := Game;
        {$IFDEF ISMOBILE}
        Card.OnTap := CardTap;
        {$IF not Defined(ANDROID) and not Defined(IOS)}
        // Desktop preview uses mouse clicks instead of native touch taps.
        Card.OnClick := CardClick;
        {$ENDIF}
        {$ELSE}
        Card.OnClick := CardClick;
        Card.OnDblClick := CardDblClick;
        {$ENDIF}
        FCards.Add(Card);
        Card.ListBackground := TPanel.Create(Card);
        Card.ListBackground.Name := 'PanelListBackground';
        Card.ListBackground.Parent := Card;
        Card.ListBackground.Align := TAlignLayout.Contents;
        Card.ListBackground.StyleLookup := 'retromul_card';
        Card.ListBackground.HitTest := False;
        Card.ListBackground.Visible := FListMode;
        Card.LayoutArtwork := TLayout.Create(Card);
        Card.LayoutArtwork.Name := 'LayoutArtwork';
        Card.LayoutArtwork.Parent := Card;
        Card.LayoutArtwork.HitTest := False;
        Card.LayoutArtworkRow := TLayout.Create(Card);
        Card.LayoutArtworkRow.Name := 'LayoutArtworkRow';
        Card.LayoutArtworkRow.Parent := Card.LayoutArtwork;
        Card.LayoutArtworkRow.HitTest := False;
        var Cover := TImage.Create(Card);
        Card.Cover := Cover;
        Cover.Parent := Card.LayoutArtworkRow;
        Cover.Align := TAlignLayout.Client;
        Cover.HitTest := False;
        Cover.WrapMode := TImageWrapMode.Fit;
        Card.PathMissingCover := CreatePlatformIcon(Card.LayoutArtwork, Game.SystemId, 36);
        Card.PathMissingCover.Name := 'PathMissingCover';
        Card.PathMissingCover.Margins.Rect := TRectF.Empty;
        Card.PathMissingCover.Height := 36;
        Card.PathMissingCover.Align := TAlignLayout.Center;
        Card.PathMissingCover.Opacity := 0.6;
        Card.LayoutArtwork.OnResize := Card.ArrangeArtwork;
        Card.TextLayout := TLayout.Create(Card);
        Card.TextLayout.Parent := Card;
        Card.TextLayout.Align := TAlignLayout.Bottom;
        Card.TextLayout.Height := 58;
        Card.TitleLayout := TLayout.Create(Card);
        Card.TitleLayout.Parent := Card.TextLayout;
        Card.TitleLayout.Align := TAlignLayout.MostTop;
        Card.TitleLayout.Height := 28;
        Card.TitleLayout.HitTest := False;
        UpdateCardStatus(Card.TitleLayout, Game);
        var Title := TextLabel(Card, Card.TitleLayout, Game.Title, 14);
        Card.TitleLabel := Title;
        Title.Align := TAlignLayout.Client;
        Title.TextSettings.HorzAlign := TTextAlign.Leading;
        Title.TextSettings.Font.Style := [TFontStyle.fsBold];
        var platform := TextLabel(Card, Card.TextLayout, LibrarySystemName(Game.SystemId), 12);
        Card.platform := platform;
        platform.TextSettings.HorzAlign := TTextAlign.Leading;
        platform.Opacity := 0.6;
        platform.Visible := FShowPlatform;
        var SelectedBorder := TRectangle.Create(Card);
        Card.Selection := SelectedBorder;
        SelectedBorder.Parent := Card;
        SelectedBorder.Align := TAlignLayout.Contents;
        SelectedBorder.Fill.Kind := TBrushKind.None;
        SelectedBorder.Stroke.Color := ThemeAccentTextColor;
        SelectedBorder.Stroke.Thickness := 2;
        SelectedBorder.XRadius := 10;
        SelectedBorder.YRadius := 10;
        SelectedBorder.HitTest := False;
        SelectedBorder.Visible := FSelected = Game;
      end;
      ButtonPreviousMore.Visible := First > 0;
      ButtonMore.Visible := PastLast < MatchesList.Count;
      LabelEmpty.Visible := MatchesList.Count = 0;
      LayoutLibraryEmptyState.Visible := MatchesList.Count = 0;
      ButtonConfigureLibrary.Visible := FConfiguredPlatforms.Count = 0;
      LayoutEmptyMessage.Height := IfThen(ButtonConfigureLibrary.Visible, 160, 92);
      if (FGames.Count = 0) or (FConfiguredPlatforms.Count = 0) then
        LabelEmpty.Text := Translate('Your library is empty') + sLineBreak + Translate('Open settings and choose a ROM folder.')
      else
        LabelEmpty.Text := Translate('No games found') + sLineBreak + Translate('Change your search or filter.');
    finally
      Reusable.Free;
      MatchesList.Free;
    end;
  finally
    FBuilding := False;
  end;

  if ReuseCards then
  begin
    ArrangeLetterNavigation;
    ArrangeCards;
    if FSelected <> PreviousSelected then
      UpdateInspector;
    Exit;
  end;

  for var i := 0 to 2 do
  begin
    if i = FMode then
      FNavButtons[i].StyleLookup := 'retromul_nav_active'
    else
      FNavButtons[i].StyleLookup := 'buttonstyle_subtle';
    FNavButtons[i].StylesData['text.Margins.Left'] := 48;
    if i = FMode then
      FNavIcons[i].Stroke.Color := ThemeAccentTextColor
    else
      FNavIcons[i].Stroke.Color := ThemeSecondaryTextColor;
  end;

  for var Button in FPlatformButtons do
    if FSystemFilter = Button.TagString then
      Button.StyleLookup := 'buttonstyle_accent'
    else
      Button.StyleLookup := 'buttonstyle';

  UpdatePlatformCombo;

  for var Border in FSidebarPlatformBorders do
    Border.Visible := FSystemFilter = Border.TagString;

  Resize;
  UpdateInspector;
end;

procedure TLibraryView.UpdateLetterNavigation(const Games: TList<TLibraryGame>);
begin
  var Letters := TStringList.Create;
  try
    Letters.Sorted := True;
    Letters.Duplicates := dupIgnore;
    for var Game in Games do
      Letters.Add(LibraryTitleLetter(Game.Title));
    for var Letter in Letters do
    begin
      var Found := False;
      for var Button in FLetterButtons do
        if Button.TagString = Letter then
        begin
          Found := True;
          Break;
        end;

      if not Found then
      begin
        var Button := ActionButton(Self, FLetterScroll, Letter, LetterClick);
        Button.TagString := Letter;
        Button.StyledSettings := [];
        Button.TextSettings.Font.Size := 13;
        Button.TextSettings.HorzAlign := TTextAlign.Leading;
        Button.TextSettings.Font.Style := [TFontStyle.fsBold];
        FLetterButtons.Add(Button);
      end;
    end;

    FLetterButtons.Sort(TComparer<TButton>.Construct(
      function(const A, B: TButton): Integer
      begin
        Result := CompareText(A.TagString, B.TagString);
      end));

    for var Button in FLetterButtons do
    begin
      Button.Visible := (Button.TagString = '') or (Letters.IndexOf(Button.TagString) >= 0);
      Button.StyledSettings := Button.StyledSettings - [TStyledSetting.FontColor];
      if Button.TagString = FLetterFilter then
      begin
        Button.StyleLookup := 'buttonstyle_accent';
        Button.TextSettings.FontColor := ThemeBackgroundColor;
      end
      else
      begin
        Button.StyleLookup := 'buttonstyle_subtle';
        Button.TextSettings.FontColor := ThemeTextColor;
      end;
    end;
    FLetterButtons[0].Hint := Translate('All');
    FLetterScroll.Visible := Games.Count > 0;
  finally
    Letters.Free;
  end;
end;

procedure TLibraryView.ArrangeLetterNavigation;
begin
  var Slot := LayoutLetterNavigationSlot;
  Slot.Visible := (FLoadThread = nil) and FLetterScroll.Visible;
  var Count := 0;
  for var Button in FLetterButtons do
    if Button.Visible then
      Inc(Count);
  var H := EnsureRange(Floor(FLetterScroll.Height / Max(1, Count)), 24, 36);
  FLetterScroll.BeginUpdate;
  try
    for var i := 0 to FLetterButtons.Count - 1 do
    begin
      var Button := FLetterButtons[i];
      Button.Align := TAlignLayout.Top;
      Button.Height := H - 2;
      Button.Margins.Bottom := 2;
      Button.Position.Y := i * H; // FMX Top-alignment ordering key.
    end;
  finally
    FLetterScroll.EndUpdate;
  end;
end;

procedure TLibraryView.ArrangeCards;
begin
  if FBuilding or FArranging or (LayoutGrid = nil) then
    Exit;
  FArranging := True;
  try
    var Available := Max(1, LayoutGrid.Width);
    var Columns := Max(1, Floor((Available + 14) / (FCardWidth + 14)));
    {$IFDEF ISMOBILE}
    Columns := Max(2, Columns);
    {$ENDIF}
    if FListMode then
      Columns := 1;
    var W := Max(1, (Available - (Columns - 1) * 14) / Columns);
    var H := IfThen(FListMode, 92 * 2 / 3, W * 1.1 + 66);
    var Gap := IfThen(FListMode, 14 * 2 / 3, 14);
    var Rows := LayoutCardRows;
    Rows.BeginUpdate;
    try
      // Keep each game in its column even when a page ends mid-row.
      var Offset := FirstCardIndex mod Columns;
      var RowCount := Ceil((Offset + FCards.Count) / Columns);
      while Rows.ChildrenCount < RowCount do
      begin
        var Row := TLayout.Create(Rows);
        Row.Parent := Rows;
        Row.Align := TAlignLayout.Top;
      end;
      for var i := 0 to Rows.ChildrenCount - 1 do
      begin
        var Row := TLayout(Rows.Children[i]);
        Row.Visible := i < RowCount;
        Row.Height := H;
        Row.Margins.Bottom := Gap;
        Row.Position.Y := i * (H + Gap); // Sort aligned rows, never place cards.
      end;
      for var i := 0 to FCards.Count - 1 do
      begin
        var Card := FCards[i];
        if Card.ListMode <> FListMode then
          Card.CoverSize := TSize.Create(0, 0);
        Card.ListMode := FListMode;
        var Column := (Offset + i) mod Columns;
        Card.Parent := Rows.Children[(Offset + i) div Columns];
        Card.Align := TAlignLayout.Left;
        Card.Width := W;
        Card.Margins.Left := IfThen(i = 0, Offset * (W + 14), 0);
        Card.Margins.Right := IfThen(Column = Columns - 1, 0, 14);
        Card.Position.X := Column * (W + 14); // Alignment order within this row.
        Card.Padding.Rect := RectF(8, 8, 8, 8);
        Card.TitleLayout.Height := 28;
        Card.platform.Align := TAlignLayout.Top;
        Card.platform.Height := 22;
        Card.ListBackground.Visible := FListMode;
        if FListMode then
        begin
          Card.LayoutArtwork.Align := TAlignLayout.Left;
          Card.LayoutArtwork.Width := 40;
          Card.LayoutArtwork.Margins.Rect := RectF(0, 0, 16, 0);
          Card.LayoutArtworkRow.Align := TAlignLayout.Client;
          Card.TextLayout.Align := TAlignLayout.Client;
          Card.TextLayout.Padding.Rect := RectF(0, 0, 12, 0);
          Card.TitleLayout.Height := 24;
          Card.platform.Height := 18;
          Card.platform.Margins.Top := 0;
        end
        else
        begin
          Card.TextLayout.Align := TAlignLayout.Bottom;
          Card.TextLayout.Height := IfThen(FShowPlatform, 58, 36);
          Card.TextLayout.Padding.Rect := RectF(4, 6, 4, 0);
          Card.LayoutArtwork.Align := TAlignLayout.Client;
          Card.LayoutArtwork.Margins.Rect := TRectF.Empty;
          Card.LayoutArtworkRow.Align := TAlignLayout.Bottom;
          Card.platform.Margins.Top := 0;
        end;
        Card.Selection.Visible := Card.TagObject = FSelected;
        Card.ArrangeArtwork(nil);
      end;
      Rows.Height := RowCount * (H + Gap);
      LayoutPreviousActions.Visible := ButtonPreviousMore.Visible;
      LayoutMoreActions.Visible := ButtonMore.Visible;
      LayoutGrid.Height := Max(180, Rows.Height +
        IfThen(LayoutPreviousActions.Visible, LayoutPreviousActions.Height, 0) +
        IfThen(LayoutMoreActions.Visible, LayoutMoreActions.Height, 0));
    finally
      Rows.EndUpdate;
    end;
    UpdateCardCovers(nil);
  finally
    FArranging := False;
  end;
  ScheduleAchievementScan;
end;

procedure TLibraryView.VisibleChanged;
begin
  inherited;
  ScheduleAchievementScan;
end;

procedure TLibraryView.Resize;
begin
  if (csLoading in ComponentState) or FBuilding or FLayouting or (LayoutBody = nil) then
    Exit;
  if (FTune <> nil) and FTune.Visible then
  begin
    inherited;
    FTune.BringToFront;
    Exit;
  end;
  ScheduleAchievementScan;
  TimerPictureClock.Enabled := FPadMode;
  if FPadMode and PanelLibraryScan.Visible then
    TimerPictureEffects.Enabled := True;
  LayoutGamepadLibrary.Visible := FPadMode;
  if FPadMode then
  begin
    PanelSidebar.Visible := False;
    PanelInspector.Visible := False;
    LayoutBody.Visible := False;
    LayoutInspectorOverlay.Visible := False;
    LayoutGamepadLibrary.BringToFront;
    ResizePadView;
    RefreshAchievementDetails;
    ResizeAchievementsOverlay;
    Exit;
  end;
  FLayouting := True;
  try
    LayoutBody.Visible := True;
    inherited;
    PanelSidebar.Visible := Width >= 900;
    LayoutCompactActions.Visible := not PanelSidebar.Visible;
    var CompactNav := LayoutCompactNavigation;
    CompactNav.Visible := not PanelSidebar.Visible;
    var Nav := LayoutNav;
    var NavHost := CompactNav;
    if not CompactNav.Visible then
      NavHost := LayoutSidebarNavigation;
    if Nav.Parent <> NavHost then
      Nav.Parent := NavHost;
    var InspectorOverlay := LayoutInspectorOverlay;
    var WideInspector := Width >= 1120;
    var InspectorStyle: string;
    if WideInspector then
    begin
      PanelInspector.Parent := Self;
      PanelInspector.Align := TAlignLayout.Right;
      InspectorStyle := 'retromul_panel_right';
      PanelInspector.Width := 292;
    end
    else
    begin
      PanelInspector.Parent := LayoutInspectorContent;
      PanelInspector.Align := TAlignLayout.Client;
      InspectorStyle := 'retromul_panel_flat';
    end;
    if PanelInspector.StyleLookup <> InspectorStyle then
      PanelInspector.StyleLookup := InspectorStyle;
    InspectorOverlay.Visible := (FLoadThread = nil) and not WideInspector and FInspectorOpen;
    PanelInspector.Visible := (FLoadThread = nil) and (WideInspector or FInspectorOpen);
    if InspectorOverlay.Visible then
      InspectorOverlay.BringToFront;
    // Restoring the side panes changes the client area. Resolve that alignment
    // before wrapping filters and sizing cards against LayoutBody.Width.
    Realign;
    if PanelInspector.Visible then
      ArrangeInspector;
    RefreshAchievementDetails;
    ResizeAchievementsOverlay;
    for var i := 0 to High(FNavButtons) do
    begin
      FNavIcons[i].Visible := not CompactNav.Visible;
      if CompactNav.Visible then
      begin
        FNavButtons[i].Align := TAlignLayout.Left;
        FNavButtons[i].Width := Max(1, CompactNav.Width / (3 + Ord(ButtonRetroTune.Visible)) - 4);
        FNavButtons[i].Margins.Rect := RectF(0, 0, 4, 0);
        FNavButtons[i].Position.X := i * 1000; // Left-alignment order.
        FNavButtons[i].TextSettings.HorzAlign := TTextAlign.Center;
        FNavButtons[i].StylesData['text.Margins.Left'] := 4;
      end
      else
      begin
        FNavButtons[i].Align := TAlignLayout.Top;
        FNavButtons[i].Height := 46;
        FNavButtons[i].Margins.Rect := RectF(0, 0, 0, 8);
        FNavButtons[i].Position.Y := i * 54;
        FNavButtons[i].TextSettings.HorzAlign := TTextAlign.Leading;
        FNavButtons[i].StylesData['text.Margins.Left'] := 48;
      end;
    end;
    LayoutHeader.BeginUpdate;
    LayoutCompactActions.BeginUpdate;
    try
      var Tools := LayoutHeaderTools;
      var ToolsWidth: Single := Tools.Padding.Left + Tools.Padding.Right;
      for var i := 0 to Tools.ChildrenCount - 1 do
        if Tools.Children[i] is TControl then
        begin
          var Tool := TControl(Tools.Children[i]);
          if Tool.Visible and (Tool.Align = TAlignLayout.Right) then
            ToolsWidth := ToolsWidth + Tool.Width + Tool.Margins.Left + Tool.Margins.Right;
        end;
      Tools.Width := ToolsWidth;

      var ActionsWidth := LayoutBody.Width - LayoutBody.Padding.Left - LayoutBody.Padding.Right;
      for var I := 0 to LayoutCompactActions.ControlsCount - 1 do
      begin
        var Button := LayoutCompactActions.Controls[I];
        ActionsWidth := ActionsWidth - Button.Margins.Left - Button.Margins.Right;
      end;
      if PhysicalCDSupported then
        ActionsWidth := ActionsWidth - LayoutCompactOpenOpticalDisc.Width;
      var ActionWidth := Min(136, Max(1, ActionsWidth / LayoutCompactActions.ControlsCount));
      for var I := 0 to LayoutCompactActions.ControlsCount - 1 do
        LayoutCompactActions.Controls[I].Width := ActionWidth;
      if PhysicalCDSupported then
        ButtonCompactOpen.Width := ActionWidth + LayoutCompactOpenOpticalDisc.Width;
    finally
      LayoutCompactActions.EndUpdate;
      LayoutHeader.EndUpdate;
    end;
    if VertScrollBoxPlatforms.Content <> nil then
      for var i := 0 to VertScrollBoxPlatforms.Content.ChildrenCount - 1 do
        if VertScrollBoxPlatforms.Content.Children[i] is TLayout then
          TLayout(VertScrollBoxPlatforms.Content.Children[i]).Width := VertScrollBoxPlatforms.Width;
    LayoutEmptyMessage.Width := Min(520, Max(1, LayoutLibraryEmptyState.Width - 32));
    var ContentWidth := Max(1, LayoutBody.Width - 48);
    LayoutContinuePreview.Visible := ContentWidth >= 720;
    FContinueCollapse := 0;
    FContinueExtent := 0;
    if LayoutContinue.Visible then
    begin
      var Stacked := ContentWidth < 520;
      var CardHeight := IfThen(Stacked, 188, 134);
      FContinueExtent := CardHeight + 16;
      if LayoutBody.Height - LayoutHeader.Height - FContinueExtent < 274 then
        FContinueExtent := 0;
      {$IFDEF ISMOBILE}
      FContinueCollapse := EnsureRange(VertScrollBoxScroll.ViewportPosition.Y, 0, FContinueExtent);
      {$ENDIF}
      LayoutContinue.Opacity := IfThen(FContinueExtent > 0, 1 - FContinueCollapse / Max(1, FContinueExtent), 0);
      LayoutContinue.Enabled := (FContinueExtent > 0) and (FContinueCollapse < CardHeight);
      LayoutContinue.Height := Max(0, Min(CardHeight, FContinueExtent - FContinueCollapse));
      LayoutContinue.Margins.Bottom := Max(0, FContinueExtent - FContinueCollapse - LayoutContinue.Height);
      ButtonResume.Width := Min(144, ContentWidth - 40);
      if Stacked then
      begin
        ButtonResume.Align := TAlignLayout.Bottom;
        ButtonResume.Height := 40;
        ButtonResume.Margins.Rect := RectF(0, 12, 0, 0);
      end
      else
      begin
        ButtonResume.Align := TAlignLayout.Right;
        ButtonResume.Margins.Rect := RectF(20, 60, 0, 2);
      end;
      ArrangeContinuePreview;
    end;
    LayoutFilters.Visible := (FLoadThread = nil) and
      not (PanelSidebar.Visible and VertScrollBoxPlatforms.Visible);
    if LayoutFilters.Visible then
    begin
      // Filters wrap by moving their aligned controls between static FMX rows.
      LayoutFilters.BeginUpdate;
      try
        var Rows := TArray<TLayout>.Create(LayoutFilterRow0, LayoutFilterRow1, LayoutFilterRow2);
        for var Row in Rows do
          Row.Visible := False;
        var RowIndex := 0;
        var Used: Single := 0;
        for var B in FPlatformButtons do
        begin
          if (B.TagString <> '') and not FConfiguredPlatforms.Contains(B.TagString) then
            Continue;
          var W: Single := Max(56, Length(LibrarySystemName(B.TagString)) * 8 + 24);
          W := Min(W, ContentWidth);
          if (Used > 0) and (Used + W > ContentWidth) then
          begin
            Inc(RowIndex);
            Used := 0;
          end;
          if RowIndex >= 3 then
            Break;
          var Row := Rows[RowIndex];
          Row.Visible := True;
          Row.Position.Y := RowIndex * 41; // Top-alignment sort key.
          var Item: TControl := B;
          if B.Parent <> LayoutFilters then
            if (B.Parent is TLayout) and (B.Parent <> LayoutFilterRow0) and
              (B.Parent <> LayoutFilterRow1) and (B.Parent <> LayoutFilterRow2) then
              Item := TControl(B.Parent);
          Item.Parent := Row;
          Item.Align := TAlignLayout.Left;
          Item.Width := W;
          Item.Margins.Rect := RectF(0, 4, 7, 3);
          Item.Position.X := Used; // Left-alignment sort key.
          B.Visible := True;
          Used := Used + W + 7;
        end;
        LayoutPlatformCombo.Visible := RowIndex >= 3;
        if LayoutPlatformCombo.Visible then
        begin
          for var Row in Rows do
            Row.Visible := False;
          LayoutFilters.Height := 46;
        end
        else
          LayoutFilters.Height := (RowIndex + 1) * 41 + 5;
      finally
        LayoutFilters.EndUpdate;
      end;
    end;
    LayoutGrid.Margins.Top := FContinueCollapse;
    ArrangeLetterNavigation;
    ArrangeCards;
  finally
    FLayouting := False;
  end;
end;

procedure TLibraryView.GridResize(Sender: TObject);
begin
  ArrangeCards;
end;

procedure TLibraryView.BodyResize(Sender: TObject);
begin
  Resize;
end;

procedure TLibraryView.ScrollViewportChanged(Sender: TObject; const OldPosition, NewPosition: TPointF; const ContentSizeChanged: Boolean);
begin
  ScheduleAchievementScan;
  {$IFDEF ISMOBILE}
  if FBuilding or FLayouting or not LayoutContinue.Visible or (FContinueExtent <= 0) then
    Exit;
  var Collapse := EnsureRange(NewPosition.Y, 0, FContinueExtent);
  if SameValue(Collapse, FContinueCollapse, 0.1) then
    Exit;
  FLayouting := True;
  try
    FContinueCollapse := Collapse;
    var CardHeight := FContinueExtent - 16;
    LayoutContinue.Height := Max(0, Min(CardHeight, FContinueExtent - Collapse));
    LayoutContinue.Margins.Bottom := Max(0, FContinueExtent - Collapse - LayoutContinue.Height);
    LayoutContinue.Opacity := 1 - Collapse / FContinueExtent;
    LayoutContinue.Enabled := Collapse < CardHeight;
    LayoutGrid.Margins.Top := Collapse;
    ArrangeLetterNavigation;
  finally
    FLayouting := False;
  end;
  {$ENDIF}
end;

procedure TLibraryView.UpdateInspector;
begin
  if FLoadThread <> nil then
    Exit;
  var Location := '';
  if FSelected <> nil then
    Location := FSelected.FileInfo.Location;
  if Location <> FInspectorDescriptionLocation then
  begin
    FInspectorDescriptionLocation := Location;
    FInspectorDescriptionExpanded := False;
  end;
  LayoutInspectorColumns.BeginUpdate;
  try
    ButtonPlay.Enabled := FSelected <> nil;
    UpdateFavoriteButton;
    ButtonHide.Enabled := (FSelected <> nil) and FSelected.InLibrary and not FSelected.Hidden;
    ImageCover.Visible := (FSelected <> nil) and (FSelected.Cover <> '');
    if FSelected = nil then
    begin
      LabelTitle.Text := Translate('Select a game');
      ImageCover.Bitmap := nil;
      LabelDetails.Text := '';
      LabelDescription.Text := '';
      LabelGameInfo.Text := '';
      EditRomPath.Text := '';
    end
    else
    begin
      LabelTitle.Text := FSelected.Title;
      if (Location <> '') and not Location.Contains('://') then
        Location := ExpandFileName(Location);
      EditRomPath.Text := Location;
      EditRomPath.CaretPosition := 0;
      LabelDetails.Text := LibrarySystemFullName(FSelected.SystemId) + sLineBreak + FSelected.Developer;
      LabelDescription.Text := FSelected.Description;
      if LabelDescription.Text = '' then
        LabelDescription.Text := FSelected.Genre;
      LabelGameInfo.Text := '';
      if FSelected.Genre <> '' then
        LabelGameInfo.Text := Translate('Genre: ') + FSelected.Genre;
      if FSelected.Players <> '' then
        LabelGameInfo.Text := LabelGameInfo.Text + sLineBreak + Translate('Players: ') + FSelected.Players;
      LoadImage(ImageCover, FSelected.Cover);
    end;
    EditRomPath.Visible := EditRomPath.Text <> '';
    EditRomPath.Hint := EditRomPath.Text;
    LabelDetails.Visible := LabelDetails.Text <> '';
    LayoutInspectorDescription.Visible := LabelDescription.Text <> '';
    LabelGameInfo.Visible := LabelGameInfo.Text <> '';

    var Saves := Snapshots(FSelected);
    LabelSavesEmpty.Visible := Length(Saves) = 0;
    LabelSavesEmpty.Text := Translate('No save states yet.');
    for var i := 0 to 2 do
    begin
      FSaveButtons[i].Visible := i < Length(Saves);
      TControl(FSaveButtons[i].Parent).Visible := FSaveButtons[i].Visible;
      FSaveImages[i].Visible := i < Length(Saves);
      if i < Length(Saves) then
      begin
        FSaveButtons[i].Text := SnapshotCaption(Saves[i].Name) + sLineBreak + FormatDateTime('dd.mm.yyyy hh:nn', Saves[i].Modified);
        FSaveButtons[i].TagString := Saves[i].Location;
        LoadImage(FSaveImages[i], Saves[i].PreviewLocation);
      end;
    end;
  finally
    LayoutInspectorColumns.EndUpdate;
  end;
  ArrangeInspector;
  ScheduleAchievementScan;
  RefreshAchievementDetails;
end;

procedure TLibraryView.UpdateFavoriteButton;
begin
  ButtonFavorite.Enabled := FSelected <> nil;
  if FSelected = nil then
    Exit;
  if FSelected.Favorite then
    ButtonFavorite.Text := Translate('Remove from favorites')
  else
    ButtonFavorite.Text := Translate('Add to favorites');
end;

procedure TLibraryView.InspectorColumnsResized(Sender: TObject);
begin
  if not FBuilding and not FClosing and PanelInspector.Visible and
    not SameValue(FInspectorLayoutWidth, LayoutInspectorColumns.Width, 0.1) then
    ArrangeInspector;
end;

function ArrangeLibraryStack(const Container: TLayout): Single;
begin
  Result := 0;
  var OrderY: Single := 0;
  Container.BeginUpdate;
  try
    // A hidden Top-aligned control keeps its former Y. Restore FMX's sort order
    // from the form structure whenever content expands, collapses or reappears.
    for var Index := 0 to Container.ControlsCount - 1 do
    begin
      var Item := Container.Controls[Index];
      Item.Position.Y := OrderY + Item.Margins.Top;
      var Extent := Item.Margins.Top + Item.Height + Item.Margins.Bottom;
      OrderY := OrderY + Extent;
      if Item.Visible then
        Result := Result + Extent;
    end;
  finally
    Container.EndUpdate;
  end;
end;

procedure TLibraryView.ToggleInspectorDescriptionClick(Sender: TObject);
begin
  FInspectorDescriptionExpanded := not FInspectorDescriptionExpanded;
  ArrangeInspector;
end;

procedure TLibraryView.ArrangeInspectorDescription(Width: Single);
begin
  if not LayoutInspectorDescription.Visible then
    Exit;
  var Layout := TTextLayoutManager.DefaultTextLayout.Create;
  try
    Layout.BeginUpdate;
    Layout.Font.Assign(LabelDescription.TextSettings.Font);
    Layout.MaxSize := PointF(Max(1, Width - 4), TTextLayout.MaxLayoutSize.Y);
    Layout.WordWrap := True;
    Layout.Text := LabelDescription.Text;
    Layout.EndUpdate;
    var FullHeight := Ceil(Layout.TextHeight) + 4;
    var DescriptionHeight := FullHeight;
    var CanExpand := False;
    if PanelInspector.Parent = Self then
    begin
      Layout.Text := 'Ag' + sLineBreak + 'Ag' + sLineBreak + 'Ag' + sLineBreak + 'Ag' + sLineBreak + 'Ag';
      var LimitHeight := Ceil(Layout.TextHeight);
      CanExpand := FullHeight - 4 > LimitHeight;
      if CanExpand and not FInspectorDescriptionExpanded then
        DescriptionHeight := LimitHeight;
    end;
    LayoutInspectorDescription.BeginUpdate;
    try
      LabelDescription.Height := DescriptionHeight;
      LabelDescription.TextSettings.Trimming := TTextTrimming.None;
      if CanExpand and not FInspectorDescriptionExpanded then
        LabelDescription.TextSettings.Trimming := TTextTrimming.Character;
      ButtonToggleInspectorDescription.Position.Y := DescriptionHeight;
      ButtonToggleInspectorDescription.Visible := CanExpand;
      if FInspectorDescriptionExpanded then
        ButtonToggleInspectorDescription.Text := Translate('Show less')
      else
        ButtonToggleInspectorDescription.Text := Translate('Show more');
      LayoutInspectorDescription.Height := DescriptionHeight;
      if CanExpand then
        LayoutInspectorDescription.Height := DescriptionHeight + ButtonToggleInspectorDescription.Height;
    finally
      LayoutInspectorDescription.EndUpdate;
    end;
  finally
    Layout.Free;
  end;
end;

procedure TLibraryView.ArrangeInspector;
const
  MinimumTwoColumnWidth = 600;
  ColumnGap = 24;
begin
  if FArrangingInspector then
    Exit;
  FArrangingInspector := True;
  try
    var SideBySide := VertScrollBoxDetailScroll.Width >= MinimumTwoColumnWidth;
    // The scrollbar can change the available width after the content height is set.
    for var Pass := 1 to 2 do
    begin
      var AvailableWidth := LayoutInspectorColumns.Width;
      FInspectorLayoutWidth := AvailableWidth;
      var DescriptionWidth := AvailableWidth;
      LayoutInspectorColumns.BeginUpdate;
      try
        if SideBySide then
        begin
          LayoutInspectorOverview.Align := TAlignLayout.Left;
          LayoutInspectorOverview.Width := (AvailableWidth - ColumnGap) * 0.42;
          LayoutInspectorDetails.Margins.Left := ColumnGap;
          LayoutInspectorDetails.Align := TAlignLayout.Client;
          DescriptionWidth := AvailableWidth - LayoutInspectorOverview.Width - ColumnGap;
        end
        else
        begin
          LayoutInspectorOverview.Align := TAlignLayout.MostTop;
          LayoutInspectorDetails.Margins.Left := 0;
          LayoutInspectorDetails.Align := TAlignLayout.Top;
        end;
        ArrangeInspectorDescription(DescriptionWidth);

        LayoutInspectorSaves.Height := ArrangeLibraryStack(LayoutInspectorSaves);
        var OverviewHeight := ArrangeLibraryStack(LayoutInspectorOverview);
        var DetailsHeight := ArrangeLibraryStack(LayoutInspectorDetails);
        if SideBySide then
          LayoutInspectorColumns.Height := Max(OverviewHeight, DetailsHeight)
        else
        begin
          LayoutInspectorOverview.Height := OverviewHeight;
          LayoutInspectorDetails.Height := DetailsHeight;
          LayoutInspectorColumns.Height := OverviewHeight + DetailsHeight;
        end;
      finally
        LayoutInspectorColumns.EndUpdate;
      end;
      VertScrollBoxDetailScroll.RealignContent;
      if SameValue(AvailableWidth, LayoutInspectorColumns.Width, 0.1) then
        Break;
    end;
  finally
    FArrangingInspector := False;
  end;
end;

procedure TLibraryView.SelectContinueGame;
begin
  FRecent := nil;
  if (FContinueDisc <> nil) and FStorage.Exists(FContinueDisc.FileInfo.Location) then
    FRecent := FContinueDisc;
  for var Game in FGames do
    if (FShowHiddenGames or not Game.Hidden) and (Game.LastPlayed > 0) and
      ((FRecent = nil) or (Game.LastPlayed > FRecent.LastPlayed)) then
      FRecent := Game;
  if FRecent <> nil then
    Exit;
  var Latest: TDateTime := 0;
  for var Game in FGames do
  begin
    if Game.Hidden and not FShowHiddenGames then
      Continue;
    var Saves := Snapshots(Game);
    if (Length(Saves) > 0) and ((FRecent = nil) or (Saves[0].Modified > Latest)) then
    begin
      FRecent := Game;
      Latest := Saves[0].Modified;
    end;
  end;
end;

procedure TLibraryView.UpdateContinue(FindRecent: Boolean);
begin
  if FLoadThread <> nil then
    Exit;
  if FindRecent then
    SelectContinueGame;
  var Bitmap := RectangleContinueCover.Fill.Bitmap.Bitmap;
  Bitmap.RemoveCallback(RectangleContinueCover);
  ImageContinueGamePreview.Bitmap.RemoveCallback(ImageContinueGamePreview);
  LayoutContinue.Visible := FRecent <> nil;
  if FRecent = nil then
    Exit;

  LabelContinueTitle.Text := FRecent.Title;
  LabelContinuePlatform.Text := LibrarySystemName(FRecent.SystemId);
  if FRecent.Genre <> '' then
    LabelContinuePlatform.Text := LabelContinuePlatform.Text + ' · ' + FRecent.Genre;
  var Saves := Snapshots(FRecent);
  var Preview := '';
  if Length(Saves) > 0 then
  begin
    LabelContinueCaption.Text := Translate('Continue playing');
    ButtonResume.Text := Translate('Resume');
    LabelContinueSave.Text := Translate('Save state: ') + SnapshotCaption(Saves[0].Name) + ' · ' + LibraryDate(Saves[0].Modified);
    if FStorage.Exists(Saves[0].PreviewLocation) then
      Preview := Saves[0].PreviewLocation;
  end
  else
  begin
    if FRecent = FContinueDisc then
      LabelContinueCaption.Text := Translate('Continue playing')
    else
      LabelContinueCaption.Text := Translate('Recently played');
    ButtonResume.Text := Translate('Play');
    LabelContinueSave.Text := Translate('No save states yet');
  end;
  Bitmap.SetSize(0, 0);
  RectangleContinueCover.Fill.Kind := TBrushKind.Solid;
  RectangleContinueCover.Visible := True;
  ImageContinueGamePreview.Bitmap := nil;
  ImageContinueGamePreview.Visible := False;
  LabelContinueNoPreview.Visible := True;
  LabelContinueNoPreview.Text := Translate('No save-state screenshot');
  if Length(Saves) = 0 then
    LabelContinueNoPreview.Text := Translate('No save state');
  ArrangeContinuePreview;
  if Preview <> '' then
    Bitmap.LoadFromFileAsync(RectangleContinueCover, Preview, 320, 400,
      procedure(Success: Boolean)
      begin
        if Success then
        begin
          RectangleContinueCover.Fill.Kind := TBrushKind.Bitmap;
          LabelContinueNoPreview.Visible := False;
          Resize;
        end
        else
          LoadContinueGamePreview;
      end, FStorage)
  else
    LoadContinueGamePreview;
end;

procedure TLibraryView.LoadContinueGamePreview;
begin
  RectangleContinueCover.Visible := False;
  ImageContinueGamePreview.Visible := True;
  LabelContinueNoPreview.Text := Translate('Preview unavailable');
  LabelContinueNoPreview.Visible := (FRecent.Cover = '') or not FStorage.Exists(FRecent.Cover);
  LoadImage(ImageContinueGamePreview, FRecent.Cover);
end;

procedure TLibraryView.ArrangeContinuePreview;
begin
  var Bitmap := RectangleContinueCover.Fill.Bitmap.Bitmap;
  if not Bitmap.IsEmpty then
    LayoutContinuePreview.Width := LayoutContinuePreview.Height * Bitmap.Width / Bitmap.Height
  else
    LayoutContinuePreview.Width := 176;
  RectangleContinueCover.Align := TAlignLayout.Contents;
end;

procedure TLibraryView.OpenClick(Sender: TObject);
begin
  if Assigned(FOnOpen) then
    FOnOpen(Self);
end;

procedure TLibraryView.OpenOpticalDiscClick(Sender: TObject);
begin
  if Assigned(FOnOpenOpticalDisc) then
    FOnOpenOpticalDisc(Sender);
end;

function TLibraryView.SettingsSky: Integer;
begin
  Result := EnsureRange(FState.ReadInteger('View', 'SettingsSky', 0), 0, High(FPictureSkies));
end;

procedure TLibraryView.SavePictureOptions(Sky: Integer; Motion, Remember: Boolean);
begin
  FPictureMotion := Motion;
  SetPictureAnimation(Self, Motion);
  FPictureRemember := Remember;
  FState.WriteInteger('View', 'SettingsSky', Sky);
  FState.WriteBool('View', 'PictureMotion', Motion);
  FState.WriteBool('View', 'PictureRemember', Remember);
  SaveState;
end;

function TLibraryView.PictureSky(Index: Integer): TBitmap;
begin
  Result := FPictureSkies[EnsureRange(Index, 0, High(FPictureSkies))].Bitmap;
end;

function TLibraryView.TuneCover(const Title, PlatformId: string): string;
begin
  Result := '';
  if (Title = '') or (FLoadThread <> nil) then
    Exit;
  for var Game in FGames do
    if SameText(Game.Title, Title) and ((PlatformId = '') or SameText(Game.SystemId, PlatformId)) then
      Exit(Game.GamepadCover);
end;

procedure TLibraryView.TuneClick(Sender: TObject);
begin
  if not ButtonRetroTune.Visible then
    Exit;
  try
    if FTune = nil then
    begin
      FTune := TTuneView.CreatePage(Self, FStorage, TuneBack, SettingsClick);
      FTune.OnFindCover := TuneCover;
      FTune.Align := TAlignLayout.Contents;
      FTune.Parent := Self;
    end;
    FShelfKey := 0;
    if FPadMode then
      PictureTransition(LayoutGamepadLibrary, ptEnter);
    FTune.EnterPage(FPadMode, FNavigation.Device.Kind = TInputDeviceKind.Controller);
  except
    on E: Exception do
      ShowRetroMessage(Self, E.Message);
  end;
end;

procedure TLibraryView.TuneBack(Sender: TObject);
begin
  if FTune.PictureActive then
    PictureTransition(FTune, ptReturn);
  FTune.LeavePage;
  Resize;
  if not FPadMode and ButtonRetroTune.CanFocus then
    ButtonRetroTune.SetFocus;
end;

procedure TLibraryView.SettingsClick(Sender: TObject);
begin
  if Assigned(FOnSettings) then
    FOnSettings(Sender);
end;

procedure TLibraryView.BuildSidebarPlatforms(GroupByKind: Boolean);
begin
  var Platforms := TPlatformRegistry.All;
  if GroupByKind then
    TArray.Sort<TPlatformInfo>(Platforms, TComparer<TPlatformInfo>.Construct(
      function(const A, B: TPlatformInfo): Integer
      begin
        Result := Ord(A.Kind) - Ord(B.Kind);
        if Result = 0 then
          Result := CompareText(A.Name, B.Name);
        if Result = 0 then
          Result := CompareText(A.Id, B.Id);
      end));

  FSidebarGroupByKind := GroupByKind;
  VertScrollBoxPlatforms.BeginUpdate;
  try
    FSidebarPlatformButtons.Count := 1;
    FSidebarPlatformBorders.Count := 1;
    var Content := VertScrollBoxPlatforms.Content;
    if Content <> nil then
      for var I := Content.ChildrenCount - 1 downto 0 do
        if Content.Children[I] is TLayout then
          RetireControl(TLayout(Content.Children[I]));

    var GroupCaption := '';
    var Group: TLayout := nil;
    var GroupTop: Single := ButtonSidebarAll.Height;
    for var platform in Platforms do
    begin
      var Caption := platform.Manufacturer;
      if GroupByKind then
        Caption := PlatformKindCaption(platform.Kind, True);
      var ComponentSuffix := PlatformComponentSuffix(platform.Id);
      if Caption <> GroupCaption then
      begin
        if Group <> nil then
          GroupTop := GroupTop + Group.Height;
        GroupCaption := Caption;
        Group := TLayout.Create(Self);
        Group.Name := 'LayoutPlatformGroup' + ComponentSuffix;
        Group.Position.Y := GroupTop;
        Group.Align := TAlignLayout.Top;
        Group.Height := SidebarPlatformHeadingHeight;
        Group.Width := VertScrollBoxPlatforms.Width;
        Group.Parent := VertScrollBoxPlatforms;

        var Heading := TextLabel(Self, Group, Translate(Caption), 12);
        Heading.Name := 'LabelPlatformGroup' + ComponentSuffix;
        Heading.Align := TAlignLayout.Top;
        Heading.Height := 30;
        Heading.Margins.Rect := RectF(12, 12, 0, 4);
        Heading.TextSettings.FontColor := ThemeSecondaryTextColor;
      end;

      var Button := ActionButton(Self, Group, platform.Name, FilterClick);
      Button.Name := 'ButtonSidebar' + ComponentSuffix;
      Button.TagString := platform.Id;
      FSidebarPlatformButtons.Add(Button);
      Button.Position.Y := Group.Height;
      Button.Align := TAlignLayout.Top;
      Group.Height := Group.Height + Button.Height;
      Button.StyleLookup := 'buttonstyle_subtle';
      Button.TextSettings.HorzAlign := TTextAlign.Leading;
      Button.StylesData['text.Margins.Left'] := 48;
      CreatePlatformIcon(Button, platform.Id);

      var Border := TRectangle.Create(Button);
      Border.TagString := platform.Id;
      FSidebarPlatformBorders.Add(Border);
      Border.Parent := Button;
      Border.Align := TAlignLayout.Contents;
      Border.Fill.Kind := TBrushKind.None;
      Border.Stroke.Color := ThemeAccentTextColor;
      Border.Stroke.Thickness := 2;
      Border.XRadius := 6;
      Border.YRadius := 6;
      Border.HitTest := False;
      Border.Visible := FSystemFilter = platform.Id;
    end;
    UpdateSidebarPlatforms;
  finally
    VertScrollBoxPlatforms.EndUpdate;
  end;
end;

procedure TLibraryView.UpdateConfiguredPlatforms;
begin
  FPadSystemSignature := '';
  FConfiguredPlatforms.Clear;
  for var platform in TPlatformRegistry.All do
    if FStorage.RomFolder(platform.Id) <> '' then
      FConfiguredPlatforms.Add(platform.Id);
  LayoutPlatforms.Visible := FConfiguredPlatforms.Count > 0;
  VertScrollBoxPlatforms.Visible := FConfiguredPlatforms.Count > 0;
  if (FSystemFilter <> '') and not FConfiguredPlatforms.Contains(FSystemFilter) then
    FSystemFilter := '';

  for var Button in FPlatformButtons do
    Button.Visible := (Button.TagString = '') or FConfiguredPlatforms.Contains(Button.TagString);
  UpdateSidebarPlatforms;
end;

procedure TLibraryView.UpdateSidebarPlatforms;
begin
  var Content := VertScrollBoxPlatforms.Content;
  if Content = nil then
    Exit;
  for var I := 0 to Content.ChildrenCount - 1 do
    if Content.Children[I] is TLayout then
    begin
      var Group := TLayout(Content.Children[I]);
      var Height := SidebarPlatformHeadingHeight;
      var HasPlatforms := False;
      Group.BeginUpdate;
      try
        for var J := 0 to Group.ControlsCount - 1 do
        begin
          var Control := Group.Controls[J];
          if Control is TButton then
          begin
            Control.Visible := FConfiguredPlatforms.Contains(Control.TagString);
            if Control.Visible then
            begin
              Control.Position.Y := Height;
              Height := Height + Control.Height + Control.Margins.Top + Control.Margins.Bottom;
              HasPlatforms := True;
            end;
          end;
        end;
        Group.Height := Height;
        Group.Visible := HasPlatforms;
      finally
        Group.EndUpdate;
      end;
    end;
end;

procedure TLibraryView.UpdatePlatformCombo;
begin
  ComboBoxPlatform.OnChange := nil;
  ComboBoxPlatform.Items.BeginUpdate;
  try
    ComboBoxPlatform.Items.Clear;
    var SelectedIndex := -1;
    for var Button in FPlatformButtons do
    begin
      if (Button.TagString <> '') and not FConfiguredPlatforms.Contains(Button.TagString) then
        Continue;
      var Index := ComboBoxPlatform.Items.AddObject(LibrarySystemFullName(Button.TagString), Button);
      if Button.TagString = FSystemFilter then
        SelectedIndex := Index;
    end;
    ComboBoxPlatform.ItemIndex := SelectedIndex;
  finally
    ComboBoxPlatform.Items.EndUpdate;
    ComboBoxPlatform.OnChange := PlatformChange;
  end;
end;

procedure TLibraryView.PlatformChange(Sender: TObject);
begin
  var Index := ComboBoxPlatform.ItemIndex;
  if FBuilding or (Index < 0) or (Index >= ComboBoxPlatform.Items.Count) then
    Exit;
  var Button := TButton(ComboBoxPlatform.Items.Objects[Index]);
  if Button.TagString = FSystemFilter then
    Exit;
  FilterClick(Button);
end;

procedure TLibraryView.ResetCardPage;
begin
  FCardEnd := CardPageSize;
  BuildCards;
  VertScrollBoxScroll.ViewportPosition := TPointF.Zero;
end;

procedure TLibraryView.FilterClick(Sender: TObject);
begin
  FSystemFilter := TButton(Sender).TagString;
  FLetterFilter := '';
  ResetCardPage;
end;

procedure TLibraryView.ModeClick(Sender: TObject);
begin
  FMode := TButton(Sender).Tag;
  FLetterFilter := '';
  ResetCardPage;
end;

procedure TLibraryView.SearchChange(Sender: TObject);
begin
  FLetterFilter := '';
  ResetCardPage;
end;

procedure TLibraryView.LetterClick(Sender: TObject);
begin
  FLetterFilter := TButton(Sender).TagString;
  ResetCardPage;
end;

procedure TLibraryView.CardClick(Sender: TObject);
begin
  FSelected := TLibraryGame(TLibraryCard(Sender).TagObject);
  for var Card in FCards do
    Card.Selection.Visible := Card.TagObject = FSelected;
  UpdateInspector;
  if Width < 1120 then
  begin
    FInspectorOpen := True;
    Resize;
  end;
end;

function TLibraryView.CloseDetails: Boolean;
begin
  if LayoutAchievementsOverlay.Visible then
  begin
    CloseAchievementsClick(Self);
    Exit(True);
  end;
  Result := FInspectorOpen;
  FInspectorOpen := False;
  Resize;
end;

procedure TLibraryView.DetailsBackClick(Sender: TObject);
begin
  CloseDetails;
end;

{$IFDEF ISMOBILE}
procedure TLibraryView.CardTap(Sender: TObject; const Point: TPointF);
begin
  CardClick(Sender);
end;
{$ELSE}

procedure TLibraryView.CardDblClick(Sender: TObject);
begin
  if PanelInspector.Visible then
  begin
    CardClick(Sender);
    PlayClick(Self);
  end;
end;
{$ENDIF}

procedure TLibraryView.PlayClick(Sender: TObject);
begin
  FSnapshotName := '';
  if (FSelected <> nil) and Assigned(FOnPlay) then
  begin
    if FPadMode then
      PlayPictureSound(TPictureSound.Launch);
    FOnPlay(Self);
  end;
end;

procedure TLibraryView.ResumeClick(Sender: TObject);
begin
  if FRecent = nil then
    Exit;

  var PreviousSelection := FSelected;
  var Optical := FRecent = FContinueDisc;
  FSelected := FRecent;
  try
    var Saves := Snapshots(FRecent);
    FSnapshotName := '';
    if Length(Saves) > 0 then
      FSnapshotName := Saves[0].Location;
    if Assigned(FOnPlay) then
      FOnPlay(Self);
  finally
    if Optical and (FSelected = FContinueDisc) then
      FSelected := PreviousSelection;
  end;
end;

procedure TLibraryView.SaveClick(Sender: TObject);
begin
  PlaySnapshot(TButton(Sender).TagString);
end;

procedure TLibraryView.PlaySnapshot(const Location: string);
begin
  FSnapshotName := Location;
  if Assigned(FOnPlay) then
    FOnPlay(Self);
end;

procedure TLibraryView.FavoriteClick(Sender: TObject);
begin
  if FSelected = nil then
    Exit;

  FSelected.Favorite := not FSelected.Favorite;
  FState.WriteBool('Favorites', FSelected.Key, FSelected.Favorite);
  SaveState;
  UpdateFavoriteButton;
  if FMode = 2 then
  begin
    BuildCards(True);
    Exit;
  end;
  for var Card in FCards do
    if Card.TagObject = FSelected then
    begin
      UpdateCardStatus(Card.TitleLayout, FSelected);
      Break;
    end;
end;

procedure TLibraryView.HideClick(Sender: TObject);
begin
  if (FSelected = nil) or not FSelected.InLibrary or FSelected.Hidden or (FLoadThread <> nil) then
    Exit;
  try
    HideLibraryGame(FStorage, FSelected.SystemId, FSelected.FileInfo);
  except
    on E: Exception do
    begin
      ShowRetroMessage(Self, Translate('Unable to hide the game: ') + TranslateCoreMessage(E.Message));
      Exit;
    end;
  end;
  FSelected.Hidden := True;
  ButtonHide.Enabled := False;
  if FShowHiddenGames then
    Exit;
  var CloseInspector := FInspectorOpen;
  FInspectorOpen := False;
  var ContinueWasVisible := LayoutContinue.Visible;
  if FSelected = FRecent then
    UpdateContinue;
  BuildCards(True);
  if CloseInspector or (ContinueWasVisible <> LayoutContinue.Visible) then
    Resize;
end;

procedure TLibraryView.MoreClick(Sender: TObject);

  function RowTop(Card: TLibraryCard): Single;
  begin
    Result := LayoutCardRows.Position.Y + TControl(Card.Parent).Position.Y;
  end;

begin
  if FBuilding or FPadMode or (FLoadThread <> nil) or (FCards.Count = 0) then
    Exit;
  // Keep the row next to the clicked button at the same screen position.
  var Viewport := VertScrollBoxScroll.ViewportPosition;
  var Anchor: TLibraryCard;
  if Sender = ButtonPreviousMore then
  begin
    if not ButtonPreviousMore.Visible then
      Exit;
    Anchor := FCards.First;
    FCardEnd := Max(MaxLibraryCards, FCardEnd - CardPageSize);
  end
  else
  begin
    if not ButtonMore.Visible then
      Exit;
    Anchor := FCards.Last;
    Inc(FCardEnd, CardPageSize);
  end;
  var OldTop := RowTop(Anchor);
  BuildCards(True);
  VertScrollBoxScroll.RealignContent;
  if FCards.Contains(Anchor) then
    Viewport.Y := Max(0, Viewport.Y + RowTop(Anchor) - OldTop);
  VertScrollBoxScroll.ViewportPosition := Viewport;
end;

procedure TLibraryView.InitializePadView;
begin
  PaintBoxPictureShelf.AutoCapture := True;
  PaintBoxPictureShelf.OnMouseDown := PadTouchDown;
  PaintBoxPictureShelf.OnMouseMove := PadTouchMove;
  PaintBoxPictureShelf.OnMouseUp := PadTouchUp;
  PaintBoxPictureShelf.OnMouseWheel := PadMouseWheel;
  PaintBoxPicturePlatforms.AutoCapture := True;
  PaintBoxPicturePlatforms.OnMouseDown := PadPlatformDown;
  PaintBoxPicturePlatforms.OnMouseMove := PadPlatformMove;
  PaintBoxPicturePlatforms.OnMouseUp := PadPlatformUp;
  TimerPadPlatforms.OnTimer := PadPlatformTick;
  TimerPadTransition.OnTimer := PadTransitionTick;
  TimerPadLayout.OnTimer := PadReflowTick;
  TimerPictureEffects.OnTimer := PictureEffects;
  FPictureHoverIndex := -1;
  FPictureSkies := [ImagePictureDusk, ImagePictureOcean, ImagePictureAmber,
      ImagePictureAurora, ImagePictureEmber, ImagePictureLagoon,
      ImagePictureForest, ImagePictureRose, ImagePictureIndigo,
      ImagePictureGold, ImagePictureIris, ImagePictureAzure,
      ImagePictureCobalt, ImagePictureApricot, ImagePictureViolet];
  FPadRow := 2;
  FPadScrollFirst := -1;
  FPadAppearanceIndex := -1;
  FPadClock := FormatDateTime('hh:nn', Now);
  TimerPictureClock.OnTimer := PictureClock;
  for var Surface in [PaintBoxPictureSky, PaintBoxPictureHeader, PaintBoxPicturePlatforms, PaintBoxPictureShelf, PaintBoxPictureHero, PaintBoxPictureHints, PaintBoxPicturePanel] do
  begin
    Surface.OnPaint := PicturePaint;
    Surface.OnMouseLeave := PictureMouseLeave;
    if not Assigned(Surface.OnMouseMove) then
      Surface.OnMouseMove := PictureMouseMove;
  end;
  for var Surface in [PaintBoxPictureHeader, PaintBoxPictureHero, PaintBoxPictureHints, PaintBoxPicturePanel] do
    Surface.OnMouseUp := PictureMouseUp;
  PaintBoxPicturePanel.AutoCapture := True;
  PaintBoxPicturePanel.OnMouseDown := PicturePanelDown;
  OnMouseWheel := PadMouseWheel;
  PaintBoxPictureShelf.OnResize := PadViewportResize;
  ButtonGamepadView.OnClick := TogglePadView;
end;

procedure TLibraryView.SelectPadStartPage;
begin
  FPadStartPending := False;
  FPadRow := 2;
  FPadAction := 0;
  FMode := 0;
  FSystemFilter := '';
  FLetterFilter := '';
  FSelected := nil;
  for var Game in FGames do
    if (Game.LastPlayed > 0) and ((FSelected = nil) or (Game.LastPlayed > FSelected.LastPlayed)) then
      FSelected := Game;
  if FSelected <> nil then
    FMode := 1;
  FPadHeader := FMode;
  // An old desktop search must not hide the history/default catalog on entry.
  var Change := FSearch.OnChangeTracking;
  FSearch.OnChangeTracking := nil;
  try
    FSearch.Text := '';
  finally
    FSearch.OnChangeTracking := Change;
  end;
end;

procedure TLibraryView.ApplyOrientationPresentation(Landscape: Boolean);
begin
  {$IFDEF ISMOBILE}
  // Native rotation and intermediate resize events never change the mobile view.
  Landscape := True;
  {$ENDIF}
  if FClosing or (FOrientationKnown and (FOrientationLandscape = Landscape)) then
    Exit;
  FOrientationKnown := True;
  FOrientationLandscape := Landscape;
  FOrientationPending := True;
  // Apply outside native resize/alignment callbacks: switching rebuilds cards.
  TimerPadLayout.Enabled := True;
end;

procedure TLibraryView.SetPadMode(Enabled, Persist: Boolean);
begin
  {$IFDEF ISMOBILE}
  Enabled := True;
  Persist := False;
  {$ENDIF}
  if FPadMode = Enabled then
    Exit;
  if Persist then
    PictureTransition(Self, ptScreen, IfThen(Enabled, 1, -1));
  CancelPadTouch;
  SetPicturePanel(TPicturePanel.None);
  FPadMode := Enabled;
  UpdatePadFrameClock;
  FPictureQuery := '';
  TimerPictureClock.Enabled := Enabled;
  FNavigation.Reset;
  FInspectorOpen := False;
  if Persist then
  begin
    FState.WriteBool('View', 'Gamepad', FPadMode);
    SaveState;
  end;
  PictureMouseLeave(FPictureHover);
  TimerPictureEffects.Enabled := Enabled and PanelLibraryScan.Visible;
  if not FPadMode then
    FCardEnd := Max(CardPageSize, FPadGames.IndexOf(FSelected) + 1);
  FinishPadSelection;
  FPadStartPending := FPadMode;
  // Keep selection and catalog filters shared between both presentations.
  BuildCards;
  Resize;
  if not FPadMode then
    for var Card in FCards do
      if Card.TagObject = FSelected then
      begin
        VertScrollBoxScroll.RealignContent;
        var Row := TControl(Card.Parent);
        VertScrollBoxScroll.ViewportPosition := PointF(0, Max(0, LayoutCardRows.Position.Y +
            Row.Position.Y + (Row.Height - VertScrollBoxScroll.Height) / 2));
        Break;
      end;
  if Assigned(FOnPresentationChanged) then
    FOnPresentationChanged(Self);
end;

procedure TLibraryView.TogglePadView(Sender: TObject);
begin
  if Sender <> nil then
    FNavigation.PointerUsed;
  if not FPadMode then
  begin
    SetPadMode(True, True);
    Exit;
  end;
  {$IFNDEF ISMOBILE}
  ShowRetroChoice(Self, Translate('Return to the standard library or close RetroMul?'),
    procedure(Choice: TRetroDialogChoice)
    begin
      case Choice of
        TRetroDialogChoice.Accept:
          SetPadMode(False, True);
        TRetroDialogChoice.Alternative:
          // Let the dialog release focus before the main form runs its close query.
          TThread.ForceQueue(nil,
            procedure
            begin
              if Application.MainForm <> nil then
                Application.MainForm.Close;
            end);
      end;
    end, 'Exit Big Picture', 'Exit', 'Stay');
  {$ENDIF}
end;



{$I RM.LibraryView.Picture.inc}

procedure TLibraryView.PadViewportResize(Sender: TObject);
begin
  if FPadArranging or FPadScrollArranging then
    Exit;
  CancelPadTouch;
  if FClosing or FBuilding or (TimerPadLayout = nil) then
    Exit;
  // Resize notifications can arrive while an ancestor's AlignObjects is still
  // running. Reflow after that pass, never mutate its alignment sort keys.
  TimerPadLayout.Enabled := True;
end;

procedure TLibraryView.PadReflowTick(Sender: TObject);
begin
  TimerPadLayout.Enabled := False;
  if FClosing then
    Exit;
  if FOrientationPending then
  begin
    if FBuilding then
    begin
      TimerPadLayout.Enabled := True;
      Exit;
    end;
    FOrientationPending := False;
    if FOrientationLandscape then
      SetPadMode(True, False)
    else if FPadMode then
      TogglePadView(nil);
  end;
  if FPadMode then
  begin
    ResizePadView;
    // Resize callbacks can cancel an in-flight platform transition after its
    // target was calculated. Resolve visibility against the settled viewport.
    UpdatePadPlatforms(True);
    // Newly pooled controls can receive their scene/style only after the
    // ancestor alignment pass. Complete that lookup before the next paint.
    for var i := 0 to ComponentCount - 1 do
      if (Components[i] is TStyledControl) and string(Components[i].Name).Contains('Pad') then
        TStyledControl(Components[i]).ApplyStyleLookup;
  end;
end;

procedure TLibraryView.CancelPadPlatformTouch;
begin
  // Inactive views still receive input resets on every game tick. Only a
  // gesture, animation or change of position requires laying out the strip.
  var Position := EnsureRange(Double(Round(FPadPlatformPosition)), 0, FPadPlatformMaximum);
  var NeedsLayout := FPadPlatformDown or FPadPlatformMoving or (Position <> FPadPlatformPosition);
  FPadPlatformDown := False;
  FPadPlatformHorizontal := False;
  FPadPlatformVertical := False;
  FPadPlatformVelocity := 0;
  FPadPlatformMoving := False;
  if TimerPadPlatforms <> nil then
    TimerPadPlatforms.Enabled := False;
  if (PaintBoxPicturePlatforms <> nil) and (Root <> nil) and (Root.Captured <> nil) and
    (Root.Captured.GetObject = PaintBoxPicturePlatforms) then
    Root.SetCaptured(nil);
  FPadPlatformPosition := Position;
  if NeedsLayout and not FClosing and not FBuilding then
    ArrangePadPlatforms;
end;

procedure TLibraryView.PadPlatformDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not FPadMode or (FPadPlatformPitch <= 0) then
    Exit;
  FNavigation.PointerUsed;
  UpdatePadHints;
  FinishPadSelection;
  FPadPlatformInterrupted := FPadPlatformMoving;
  TimerPadPlatforms.Enabled := False;
  FPadPlatformVelocity := 0;
  FPadPlatformDown := True;
  FPadPlatformHorizontal := False;
  FPadPlatformVertical := False;
  FPadPlatformStart := PointF(X, Y);
  FPadPlatformLastX := X;
  FPadPlatformOrigin := FPadPlatformPosition;
  FPadPlatformLastTick := TThread.GetTickCount64;
  FPadPlatformHit := -1;
  for var I := High(FPadRects[1]) downto 0 do
    if FPadRects[1][I].Contains(PointF(X, Y)) then
    begin
      FPadPlatformHit := I;
      // The stationary shoulder buttons remain clickable while tabs are sliding.
      if I >= Length(FPadSystems) then
      begin
        FPadPlatformInterrupted := False;
        FPadPlatformMoving := False;
      end;
      Break;
    end;
end;

procedure TLibraryView.PadPlatformMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  PictureMouseMove(Sender, Shift, X, Y);
  if not FPadPlatformDown then
    Exit;
  var DX := Abs(X - FPadPlatformStart.X);
  var DY := Abs(Y - FPadPlatformStart.Y);
  if not FPadPlatformHorizontal and not FPadPlatformVertical and (Max(DX, DY) >= 12) then
  begin
    FPadPlatformHorizontal := DX > DY * 1.2;
    FPadPlatformVertical := DY > DX * 1.2;
  end;
  if not FPadPlatformHorizontal then
    Exit;
  FPadPlatformMoving := True;
  var Now := TThread.GetTickCount64;
  var DT := (Now - FPadPlatformLastTick) / 1000.0;
  if DT >= 0.004 then
  begin
    var Speed := EnsureRange((FPadPlatformLastX - X) / DT, -2600.0, 2600.0);
    FPadPlatformVelocity := FPadPlatformVelocity + (Speed - FPadPlatformVelocity) * (1 - Exp(-DT / 0.04));
    if DT > 0.12 then
      FPadPlatformVelocity := Speed;
    FPadPlatformLastX := X;
    FPadPlatformLastTick := Now;
  end;
  var Position := FPadPlatformOrigin + (FPadPlatformStart.X - X) / FPadPlatformPitch;
  if (Position < 0) or (Position > FPadPlatformMaximum) then
    FPadPlatformVelocity := 0;
  FPadPlatformPosition := EnsureRange(Position, 0, FPadPlatformMaximum);
  ArrangePadPlatforms;
end;

procedure TLibraryView.PadPlatformUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not FPadPlatformDown then
    Exit;
  PadPlatformMove(Sender, Shift, X, Y);
  FPadPlatformDown := False;
  if FPadPlatformMoving then
  begin
    if not FPictureMotion then
    begin
      CancelPadPlatformTouch;
      Exit;
    end;
    if TThread.GetTickCount64 - FPadPlatformLastTick > 100 then
      FPadPlatformVelocity := 0;
    FPadPlatformSnapping := Abs(FPadPlatformVelocity) < 70;
    FPadPlatformTarget := EnsureRange(Double(Round(FPadPlatformPosition)), 0, FPadPlatformMaximum);
    FPadPlatformTick := TThread.GetTickCount64;
    TimerPadPlatforms.Enabled := True;
  end
  else if not FPadPlatformVertical and not FPadPlatformInterrupted and
    (Abs(X - FPadPlatformStart.X) < 12) and (Abs(Y - FPadPlatformStart.Y) < 12) and
    (FPadPlatformHit >= 0) then
  begin
    CancelPadTouch;
    FNavigation.PointerUsed;
    PictureFocus(1);
    if FPadPlatformHit = Length(FPadSystems) then
      ChangePadPlatform(-1)
    else if FPadPlatformHit > Length(FPadSystems) then
      ChangePadPlatform(1)
    else
      SelectPadTab(FPadSystems[FPadPlatformHit]);
  end;
end;

procedure TLibraryView.PadPlatformTick(Sender: TObject);
begin
  if FPadPlatformDown then
    Exit;
  var Now := TThread.GetTickCount64;
  var DT := Min(0.05, (Now - FPadPlatformTick) / 1000.0);
  FPadPlatformTick := Now;
  if DT <= 0 then
    Exit;
  var Done := AdvanceLibraryScroll(FPadPlatformPosition, FPadPlatformVelocity, FPadPlatformTarget,
    FPadPlatformSnapping, DT, FPadPlatformPitch, FPadPlatformMaximum);
  ArrangePadPlatforms;
  if Done then
  begin
    TimerPadPlatforms.Enabled := False;
    FPadPlatformMoving := False;
  end;
end;

procedure TLibraryView.PadMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  if FPicturePanel <> TPicturePanel.None then
  begin
    if FPanelGesture.WheelText then
      ScrollPicture(-Sign(WheelDelta) * 3)
    else if WheelDelta <> 0 then
      PicturePanelCommand(IfThen(WheelDelta > 0, 10, 11));
    Handled := True;
    Exit;
  end;
  if not FPadMode or (WheelDelta = 0) then
    Exit;
  FNavigation.PointerUsed;
  Handled := True;
  PictureFocus(2);
  Inc(FPadWheelDelta, WheelDelta);
  while Abs(FPadWheelDelta) >= 120 do
  begin
    if FPadWheelDelta > 0 then
    begin
      Dec(FPadWheelDelta, 120);
      PadCommand(0);
    end
    else
    begin
      Inc(FPadWheelDelta, 120);
      PadCommand(1);
    end;
  end;
end;

procedure TLibraryView.CancelPadTouch;
begin
  CancelPadPlatformTouch;
  if FPadTouchDown and (FPadTouchPreview <> 0) and not FClosing then
    PaintBoxPictureShelf.Repaint;
  FPadTouchDown := False;
  FPadTouchHorizontal := False;
  FPadTouchVertical := False;
  FPadTouchIndex := -1;
  if (PaintBoxPictureShelf <> nil) and (Root <> nil) and
    (Root.Captured <> nil) and (Root.Captured.GetObject = PaintBoxPictureShelf) then
    Root.SetCaptured(nil);
  if FPadTouchScrolling then
  begin
    if FPadKeyScrolling then
      FPadScrollPosition := FPadScrollTarget;
    EndPadScroll;
  end;
end;

procedure TLibraryView.SetPadScrollPosition(Value: Double);
begin
  FPadScrollPosition := EnsureRange(Value, 0, Max(0, FPadGames.Count - 1));
  var Index := EnsureRange(Round(FPadScrollPosition), 0, Max(0, FPadGames.Count - 1));
  // LayoutPadScroll already updates the details, artwork and hints.
  if not FPadKeyScrolling and (FPadGames.Count > 0) then
    FSelected := FPadGames[Index];
  LayoutPadScroll;
end;

procedure TLibraryView.EndPadScroll;
begin
  SetPadTransition(False);
  FPadScrollVelocity := 0;
  FPadTouchScrolling := False;
  FPadKeyScrolling := False;
  var Index := EnsureRange(Round(FPadScrollPosition), 0, Max(0, FPadGames.Count - 1));
  FPadScrollPosition := Index;
  if FPadGames.Count > 0 then
    FSelected := FPadGames[Index];
  if not FClosing then
    UpdatePadView(False);
end;

procedure TLibraryView.PadTouchDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not FPadMode or FClosing or (FLoadThread <> nil) then
    Exit;
  var PreviousDevice := FNavigation.Device.Kind;
  FNavigation.PointerUsed;
  FShelfKey := 0;
  FPadTouchInterrupted := FPadTouchScrolling;
  if not FPadTouchScrolling then
  begin
    FinishPadSelection;
    FPadScrollPosition := Max(0, FPadGames.IndexOf(FSelected));
  end;
  SetPadTransition(False);
  FPadScrollVelocity := 0;
  FPadTouchOrigin := FPadScrollPosition;
  FPadKeyScrolling := False;
  FPadTouchDown := True;
  FPadTouchHorizontal := False;
  FPadTouchVertical := False;
  FPadTouchPreview := 0;
  FPadTouchStart := PointF(X, Y);
  FPadTouchLastX := X;
  FPadTouchLastTick := TThread.GetTickCount64;
  FPadTouchIndex := -1;
  for var I := 0 to High(FPadRects[2]) do
    if FPadRects[2][I].Contains(PointF(X, Y)) then
      FPadTouchIndex := FPadScrollFirst + I;
  // Do not submit a duplicate frame before the first movement of a swipe.
  if FPadRow <> 2 then
    PictureFocus(2)
  else if PreviousDevice <> FNavigation.Device.Kind then
    UpdatePadHints;
end;

procedure TLibraryView.PadTouchMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  if not FPadTouchDown then
  begin
    PictureMouseMove(Sender, Shift, X, Y);
    Exit;
  end;
  var DX := Abs(X - FPadTouchStart.X);
  var DY := Abs(Y - FPadTouchStart.Y);
  if not FPadTouchHorizontal and not FPadTouchVertical and (Max(DX, DY) >= 12) then
  begin
    FPadTouchHorizontal := DX > DY * 1.2;
    FPadTouchVertical := DY > DX * 1.2;
  end;
  if not FPadTouchHorizontal then
  begin
    // Follow the finger before the gesture crosses the tap threshold. Until
    // then only the drawing moves, never the selected game or the art pool.
    var Preview: Single := 0;
    if not FPadTouchVertical and (DX > DY * 1.2) then
      Preview := FPadTouchStart.X - X;
    if Preview <> FPadTouchPreview then
    begin
      FPadTouchPreview := Preview;
      PaintBoxPictureShelf.Repaint;
    end;
    Exit;
  end;
  FPadTouchPreview := 0;
  FNavigation.PointerUsed;
  if not FPadTouchScrolling then
    PictureMouseLeave(PaintBoxPictureShelf);
  FPadTouchScrolling := True;
  var Now := TThread.GetTickCount64;
  var DT := (Now - FPadTouchLastTick) / 1000.0;
  if DT >= 0.004 then
  begin
    var Speed := EnsureRange((FPadTouchLastX - X) / DT, -2600.0, 2600.0);
    FPadScrollVelocity := FPadScrollVelocity + (Speed - FPadScrollVelocity) * (1 - Exp(-DT / 0.04));
    if DT > 0.12 then
      FPadScrollVelocity := Speed;
    FPadTouchLastX := X;
    FPadTouchLastTick := Now;
  end;
  var Position := FPadTouchOrigin + (FPadTouchStart.X - X) / PadTouchStep;
  if (Position < 0) or (Position > FPadGames.Count - 1) then
    FPadScrollVelocity := 0;
  SetPadScrollPosition(Position);
end;

procedure TLibraryView.PadTouchUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not FPadTouchDown then
    Exit;
  PadTouchMove(Sender, Shift, X, Y);
  FPadTouchDown := False;
  if FPadTouchPreview <> 0 then
    PaintBoxPictureShelf.Repaint;
  if FPadTouchScrolling then
  begin
    if not FPictureMotion then
    begin
      EndPadScroll;
      Exit;
    end;
    if TThread.GetTickCount64 - FPadTouchLastTick > 100 then
      FPadScrollVelocity := 0;
    FPadScrollSnapping := Abs(FPadScrollVelocity) < 70;
    FPadScrollTarget := Round(FPadScrollPosition);
    FPadScrollTick := TThread.GetTickCount64;
    SetPadTransition(True);
  end
  else if not FPadTouchVertical and not FPadTouchInterrupted and
    (Abs(X - FPadTouchStart.X) < 12) and (Abs(Y - FPadTouchStart.Y) < 12) and
    (FPadTouchIndex >= 0) and (FPadTouchIndex < FPadGames.Count) then
  begin
    FNavigation.PointerUsed;
    if FSelected = FPadGames[FPadTouchIndex] then
    begin
      FPadTouchIndex := -1;
      PlayClick(Self);
      Exit;
    end;
    FSelected := FPadGames[FPadTouchIndex];
    UpdatePadView(False);
    UpdatePadHints;
  end;
  FPadTouchIndex := -1;
end;

procedure TLibraryView.LayoutPadSlots;
begin
  var Scrolling := FPadTouchScrolling;
  FPadTouchScrolling := True;
  try
    FPadScrollPosition := Max(0, FPadGames.IndexOf(FSelected));
    LayoutPadScroll;
  finally
    FPadTouchScrolling := Scrolling;
  end;
end;

procedure TLibraryView.FinishPadSelection;
begin
  if FPadTouchScrolling then
  begin
    if FPadKeyScrolling then
      FPadScrollPosition := FPadScrollTarget;
    EndPadScroll;
  end;
end;

procedure TLibraryView.SetPadTransition(Active: Boolean);
begin
  FPadTransitionActive := Active;
  UpdatePadFrameClock;
  TimerPadTransition.Enabled := Active and not FPadSubscribed;
end;

procedure TLibraryView.UpdatePadFrameClock;
begin
  // Android's delayed timer restarts after the callback. Follow presentation
  // timestamps instead, and unsubscribe as soon as the last animation ends.
  var Active := not FClosing and FPadMode and (FPadTransitionActive or (FPictureSkyTick <> 0));
  {$IFDEF ANDROID}
  if Active and (FPadFrameLink = nil) then
    FMX.platform.TPlatformServices.Current.SupportsPlatformService(IFMXDisplayLinkService, FPadFrameLink);
  {$ENDIF}
  if (FPadFrameLink = nil) or (Active = FPadSubscribed) then
    Exit;
  if Active then
    FPadFrameLink.Subscribe(PadFrame)
  else
    FPadFrameLink.Unsubscribe(PadFrame);
  FPadSubscribed := Active;
end;

procedure TLibraryView.PadFrame(const Time, DeltaTime: Double);
begin
  if FPadTransitionActive then
    AdvancePadTransition(Min(0.05, DeltaTime));
  if FPictureSkyTick <> 0 then
    AdvancePictureSky(TThread.GetTickCount64);
end;

procedure TLibraryView.PadTransitionTick(Sender: TObject);
begin
  var Now := TThread.GetTickCount64;
  var DT := Min(0.05, (Now - FPadScrollTick) / 1000.0);
  FPadScrollTick := Now;
  AdvancePadTransition(DT);
end;

procedure TLibraryView.AdvancePadTransition(DT: Double);
begin
  if not FPadTouchScrolling or FPadTouchDown or (DT <= 0) then
    Exit;
  if FPadKeyScrolling then
    DT := DT * 3.2;
  var Done := AdvanceLibraryScroll(FPadScrollPosition, FPadScrollVelocity, FPadScrollTarget,
    FPadScrollSnapping, DT, PadTouchStep, Max(0, FPadGames.Count - 1));
  SetPadScrollPosition(FPadScrollPosition);
  if Done then
    EndPadScroll;
end;

procedure TLibraryView.UpdatePadView(RebuildGames: Boolean);
begin
  if (FPadGames = nil) or (LayoutGamepadLibrary = nil) then
    Exit;
  if not FPadMode then
    Exit;
  if FLoadThread <> nil then
  begin
    LayoutPadShelf.Repaint;
    Exit;
  end;
  ScheduleAchievementScan;
  if FPadStartPending then
  begin
    SelectPadStartPage;
    RebuildGames := True;
  end;
  if RebuildGames then
  begin
    FPadScrollFirst := -1;
    FPadAppearanceIndex := -1;
    FPadGames.Clear;
    for var Game in FGames do
      if Matches(Game) then
        FPadGames.Add(Game);
    if FMode = 1 then
      FPadGames.Sort(TComparer<TLibraryGame>.Construct(
        function(const A, B: TLibraryGame): Integer
        begin
          Result := CompareValue(B.LastPlayed, A.LastPlayed);
        end));
  end;
  var Index := FPadGames.IndexOf(FSelected);
  if Index < 0 then
  begin
    FSelected := nil;
    if FPadGames.Count > 0 then
      FSelected := FPadGames[0];
  end;
  if RebuildGames then
    ResizePadView
  else if not FPadTouchScrolling then
    LayoutPadSlots;
  if (FSelected = nil) and (FPadRow > 1) then
    FPadRow := 1;
  UpdatePadHints;
  PaintBoxPictureHero.Repaint;
end;

procedure TLibraryView.ChangePadPlatform(Delta: Integer);
begin
  FinishPadSelection;
  if Length(FPadSystems) = 0 then
    Exit;
  var N := Length(FPadSystems);
  if Delta mod N <> 0 then
    PlayPictureSound(TPictureSound.Section);
  SelectPadTab(FPadSystems[(PicturePlatform + Delta + N * 2) mod N]);
end;

procedure TLibraryView.PadCommand(Command: Integer);
begin
  if LayoutAchievementsOverlay.Visible then
  begin
    case Command of
      0, 6, 10:
        ScrollAchievements(-VertScrollBoxAchievements.Height * 0.6);
      1, 7, 11:
        ScrollAchievements(VertScrollBoxAchievements.Height * 0.6);
      2, 3:
        CloseAchievementsClick(Self);
    end;
    Exit;
  end;
  if FPicturePanel <> TPicturePanel.None then
  begin
    PicturePanelCommand(Command);
    Exit;
  end;
  if not FPadMode then
    Exit;
  if (FPadRow = 2) and (Command in [0, 1]) and FPadKeyScrolling then
    CancelPadPlatformTouch
  else
    CancelPadTouch;
  if Command = 3 then
  begin
    PlayPictureSound(TPictureSound.Back);
    if FPictureQuery <> '' then
      ApplyPictureSearch('')
    else if (FSelected = nil) and ((FMode <> 0) or (FSystemFilter <> '')) then
    begin
      FMode := 0;
      SelectPadTab('');
      PictureFocus(2);
    end
    else if (FPadRow = 2) or (FSelected = nil) then
      TogglePadView(nil)
    else
      PictureFocus(2);
    Exit;
  end;
  if Command = 9 then
  begin
    PlayPictureSound(TPictureSound.Menu);
    SettingsClick(Self);
    Exit;
  end;
  if FLoadThread <> nil then
    Exit;
  case Command of
    0, 1:
      begin
        var Delta := IfThen(Command = 0, -1, 1);
        case FPadRow of
          0:
            begin
              PlayPictureSound(TPictureSound.Section);
              PictureSection((FPadHeader + Delta + PictureHeaderCount) mod PictureHeaderCount);
            end;
          1:
            ChangePadPlatform(Delta);
          2:
            if FPadGames.Count > 1 then
            begin
              var Index := FPadGames.IndexOf(FSelected);
              var Target := (Index + Delta + FPadGames.Count) mod FPadGames.Count;
              FSelected := FPadGames[Target];
              PlayPictureSound(TPictureSound.Move);
              if FPictureMotion and (Abs(Target - Index) = 1) then
                AnimatePadSelection(Target - Index)
              else
              begin
                SetPadTransition(False);
                FPadKeyScrolling := False;
                FPadTouchScrolling := False;
                UpdatePadView(False);
              end;
            end;
          3:
            begin
              PlayPictureSound(TPictureSound.Move);
              FPadAction := (FPadAction + Delta + 5) mod 5;
              PictureFocus(3);
            end;
        end;
      end;
    2:
      PictureActivate;
    4:
      if FSelected <> nil then
      begin
        PlayPictureSound(TPictureSound.Menu);
        SetPicturePanel(TPicturePanel.Details);
      end;
    5:
      if FSelected <> nil then
      begin
        PlayPictureSound(TPictureSound.Toggle);
        FavoriteClick(Self);
        PaintBoxPictureShelf.Repaint;
        PaintBoxPictureHero.Repaint;
        UpdatePadHints;
      end;
    6, 7, 16, 17:
      begin
        if FPadRow = 0 then
          PictureFocus(1);
        ChangePadPlatform(IfThen(Command in [6, 16], -1, 1) * IfThen(Command >= 16, 2, 1));
      end;
    8:
      PlayClick(Self);
    10, 11:
      begin
        var Previous := FPadRow;
        PictureFocus(FPadRow + IfThen(Command = 10, -1, 1));
        if Previous <> FPadRow then
          PlayPictureSound(TPictureSound.Move);
      end;
  end;
end;

function TLibraryView.ShelfActive: Boolean;
begin
  Result := FPadMode and (FPadRow = 2) and (FPicturePanel = TPicturePanel.None) and
    not LayoutAchievementsOverlay.Visible and (FLoadThread = nil) and
    not FClosing and (FPadGames.Count > 1) and not FPadTouchDown;
end;

procedure TLibraryView.LibraryKeyUp(Key: Word);
begin
  if Key = FShelfKey then
    FShelfKey := 0;
end;

function TLibraryView.LibraryKey(Key: Word; PhysicalKeyboard: Boolean; KeyChar: WideChar): Boolean;
begin
  if (FTune <> nil) and FTune.Visible then
  begin
    if FTune.PictureActive then
      Exit(FTune.PictureKey(Key, KeyChar));
    Result := Key = vkEscape;
    if Result then
      FTune.Back;
    Exit;
  end;
  if LayoutAchievementsOverlay.Visible then
  begin
    case Key of
      vkEscape, vkB:
        CloseAchievementsClick(Self);
      vkUp:
        ScrollAchievements(-AchievementRowHeight);
      vkDown:
        ScrollAchievements(AchievementRowHeight);
      vkPrior:
        ScrollAchievements(-VertScrollBoxAchievements.Height * 0.8);
      vkNext:
        ScrollAchievements(VertScrollBoxAchievements.Height * 0.8);
    else
      Exit(False);
    end;
    Exit(True);
  end;
  if (Key in [vkLeft, vkRight]) and ShelfActive then
  begin
    // KeyDown autorepeat varies by OS. Use the same clock as controller input.
    if Key = FShelfKey then
      Exit(True);
    FShelfKey := Key;
    FShelfPressedAt := TThread.GetTickCount64;
    FShelfRepeatAt := FShelfPressedAt + 400;
  end
  else
    FShelfKey := 0;
  if PhysicalKeyboard then
    FNavigation.KeyboardUsed
  else
    FNavigation.PointerUsed;
  UpdatePadHints;
  Result := True;
  if FPadMode and (Key in [vkF1, vkH, vkF2, vkF3, vkF4]) then
    PlayPictureSound(TPictureSound.Menu);
  if Key = vkF3 then
    TogglePadView(nil)
  else if Key = vkF2 then
    SettingsClick(Self)
  else if not FPadMode then
    Result := False
  else
    case Key of
      vkF4:
        ShowGameSearch(Self, FPictureQuery);
      vkUp:
        PadCommand(10);
      vkDown, vkTab:
        PadCommand(11);
      vkLeft:
        PadCommand(0);
      vkRight:
        PadCommand(1);
      vkReturn, vkA:
        PadCommand(2);
      vkEscape, vkBack, vkB:
        PadCommand(3);
      vkX:
        PadCommand(4);
      vkY:
        PadCommand(5);
      vkPrior, vkQ:
        PadCommand(6);
      vkNext, vkE:
        PadCommand(7);
      vkF1, vkH:
        PictureHelp;
      vkSpace:
        PadCommand(8);
    else
      Result := False;
    end;
end;

procedure TLibraryView.AnimatePadSelection(Direction: Integer);
begin
  var WasScrolling := FPadTouchScrolling;
  FPadKeyScrolling := True;
  FPadScrollTarget := Max(0, FPadGames.IndexOf(FSelected));
  if not WasScrolling then
  begin
    FPadScrollPosition := EnsureRange(FPadScrollTarget - Direction, 0, Max(0, FPadGames.Count - 1));
    FPadScrollVelocity := 0;
  end
  else if FPadScrollVelocity * (FPadScrollTarget - FPadScrollPosition) < 0 then
    FPadScrollVelocity := 0;
  FPadTouchScrolling := True;
  FPadTouchDown := False;
  FPadScrollSnapping := True;
  // Retargeting must not discard elapsed animation time between timer ticks.
  if not WasScrolling then
    FPadScrollTick := TThread.GetTickCount64;
  UpdatePadView(False);
  LayoutPadScroll;
  SetPadTransition(True);
end;

procedure TLibraryView.SelectPadTab(const Id: string);
begin
  FPadStartPending := False;
  FPadAction := 0;
  FSystemFilter := Id;
  FLetterFilter := '';
  UpdatePadView;
end;

procedure SoftenLibraryBackdrop(Bitmap: FMX.Graphics.TBitmap);
const
  Radius = 2;
  Kernel = Radius * 2 + 1;
var
  Data: TBitmapData;
  Pixels, Scratch: TArray<TAlphaColor>;
  R, G, B, A: Integer;

  procedure Add(Color: TAlphaColor; Sign: Integer);
  begin
    Inc(R, Integer((Color shr 16) and $FF) * Sign);
    Inc(G, Integer((Color shr 8) and $FF) * Sign);
    Inc(B, Integer(Color and $FF) * Sign);
    Inc(A, Integer(Color shr 24) * Sign);
  end;

  function Average: TAlphaColor;
  begin
    Result := (Cardinal((A + Kernel div 2) div Kernel) shl 24) or
      (Cardinal((R + Kernel div 2) div Kernel) shl 16) or
      (Cardinal((G + Kernel div 2) div Kernel) shl 8) or
      Cardinal((B + Kernel div 2) div Kernel);
  end;

begin
  // Blur only the reduced background staging bitmap, once per load.
  // Three small box passes approximate a Gaussian without a live GPU effect.
  if Bitmap.IsEmpty or not Bitmap.Map(TMapAccess.ReadWrite, Data) then
    Exit;
  try
    var W := Bitmap.Width;
    var H := Bitmap.Height;
    SetLength(Pixels, W * H);
    SetLength(Scratch, W * H);
    for var Y := 0 to H - 1 do
      for var X := 0 to W - 1 do
        Pixels[Y * W + X] := Data.GetPixel(X, Y);
    for var Pass := 1 to 3 do
    begin
      for var Y := 0 to H - 1 do
      begin
        R := 0;
        G := 0;
        B := 0;
        A := 0;
        for var K := -Radius to Radius do
          Add(Pixels[Y * W + EnsureRange(K, 0, W - 1)], 1);
        for var X := 0 to W - 1 do
        begin
          Scratch[Y * W + X] := Average;
          Add(Pixels[Y * W + Max(0, X - Radius)], -1);
          Add(Pixels[Y * W + Min(W - 1, X + Radius + 1)], 1);
        end;
      end;
      for var X := 0 to W - 1 do
      begin
        R := 0;
        G := 0;
        B := 0;
        A := 0;
        for var K := -Radius to Radius do
          Add(Scratch[EnsureRange(K, 0, H - 1) * W + X], 1);
        for var Y := 0 to H - 1 do
        begin
          Pixels[Y * W + X] := Average;
          Add(Scratch[Max(0, Y - Radius) * W + X], -1);
          Add(Scratch[Min(H - 1, Y + Radius + 1) * W + X], 1);
        end;
      end;
    end;
    for var Y := 0 to H - 1 do
      for var X := 0 to W - 1 do
        Data.SetPixel(X, Y, Pixels[Y * W + X]);
  finally
    Bitmap.Unmap(Data);
  end;
end;

procedure TLibraryView.UpdatePadHints;
begin
  PaintBoxPictureHints.Repaint;
  PaintBoxPictureHeader.Repaint;
  PaintBoxPicturePlatforms.Repaint;
end;

procedure TLibraryView.PollLibraryInput(Input: TInputManager; Active: Boolean);
begin
  if not Active or (Input = nil) then
  begin
    FShelfKey := 0;
    if not Active then
      CancelPadTouch;
    FNavigation.Reset;
    Exit;
  end;
  if (FTune <> nil) and FTune.Visible then
  begin
    var TuneCommand := FNavigation.Poll(Input.Devices, Input.Values, TThread.GetTickCount64,
      True, False, FTune.PictureActive);
    if TuneCommand >= 0 then
      FTune.PadCommand(TuneCommand);
    Exit;
  end;
  if not FCheckedStartupController then
  begin
    FCheckedStartupController := True;
    if not FPadMode and (FGamepadStartup <> 'never') then
      for var Device in Input.Devices do
        if Device.Available and (Device.Kind = TInputDeviceKind.Controller) then
        begin
          if FGamepadStartup = 'always' then
          begin
            SetPadMode(True, False);
            Exit;
          end;
          ShowRetroRememberableConfirmation(Self, Translate('Gamepad detected. Switch to gamepad mode?'),
            procedure(Confirmed, Remember: Boolean)
            begin
              if Remember then
              begin
                var Ini := FStorage.ReadConfig(FStorage.ConfigFile('config'));
                try
                  if Confirmed then
                    FGamepadStartup := 'always'
                  else
                    FGamepadStartup := 'never';
                  Ini.WriteString('Library', 'GamepadStartup', FGamepadStartup);
                  FStorage.WriteConfig(Ini);
                finally
                  Ini.Free;
                end;
              end;
              if Confirmed then
                SetPadMode(True, True);
            end);
          Exit;
        end;
  end;
  var Tick := TThread.GetTickCount64;
  var Shelf := ShelfActive;
  var Command := FNavigation.Poll(Input.Devices, Input.Values, Tick, FPadMode, Shelf);
  if (Command >= 0) or not Shelf then
    FShelfKey := 0
  else if (FShelfKey <> 0) and (Tick >= FShelfRepeatAt) then
  begin
    Command := IfThen(FShelfKey = vkLeft, 0, 1);
    FShelfRepeatAt := Tick + TLibraryNavigation.ShelfRepeatDelay(Tick - FShelfPressedAt);
  end;
  if FPadHintDevice <> FNavigation.Device.Id then
  begin
    FPadHintDevice := FNavigation.Device.Id;
    UpdatePadHints;
    PaintBoxPicturePanel.Repaint;
  end;
  if Command >= 0 then
    PadCommand(Command);
end;

end.

