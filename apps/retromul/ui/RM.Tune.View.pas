unit RM.Tune.View;

interface

uses
  System.Classes, System.SysUtils, System.Types, System.UITypes,
  System.Generics.Collections, FMX.Forms, FMX.Controls,
  FMX.Controls.Presentation, FMX.Layouts, FMX.StdCtrls, FMX.Types, FMX.Objects,
  FMX.Graphics, FMX.Edit, FMX.ListBox, Core.Storage, Audio.Types, Audio.Registry,
  Audio.Spectrum, Audio.Export.WAV, Core.Audio.Player, RM.Tune.Playlists;

type
  TTuneCoverLookup = function(const Title, PlatformId: string): string of object;

  TTuneView = class(TFrame)
    RectangleBackground: TRectangle;
    PanelSidebar: TPanel;
    LayoutBrand: TLayout;
    PathBrand: TPath;
    LayoutBrandText: TLayout;
    LabelBrand: TLabel;
    LabelBrandSubtitle: TLabel;
    ButtonBack: TButton;
    PathBack: TPath;
    ButtonQueue: TButton;
    PathQueue: TPath;
    ButtonRecent: TButton;
    PathRecent: TPath;
    ButtonFavorites: TButton;
    PathFavorites: TPath;
    LayoutPlaylists: TLayout;
    ButtonNew: TButton;
    PathNew: TPath;
    ButtonDelete: TButton;
    PathDelete: TPath;
    LabelPlaylists: TLabel;
    LayoutPlaylistContent: TLayout;
    LayoutCreate: TLayout;
    EditName: TEdit;
    EditButtonCreatePlaylist: TEditButton;
    PathCreatePlaylist: TPath;
    EditButtonCancelPlaylist: TEditButton;
    PathCancelPlaylist: TPath;
    ButtonSettings: TButton;
    PathSettings: TPath;
    ButtonOpen: TButton;
    PathOpen: TPath;
    VertScrollBoxLists: TVertScrollBox;
    PanelInspector: TPanel;
    LabelDetails: TLabel;
    VertScrollBoxInfo: TVertScrollBox;
    LayoutDevice: TLayout;
    PathDevice: TPath;
    LabelPlatformCaption: TLabel;
    LabelPlatform: TLabel;
    LabelGameCaption: TLabel;
    LabelGame: TLabel;
    LabelArtistCaption: TLabel;
    LabelArtist: TLabel;
    LabelYearCaption: TLabel;
    LabelYear: TLabel;
    LabelChipsCaption: TLabel;
    LabelChips: TLabel;
    LabelFormatCaption: TLabel;
    LabelFormat: TLabel;
    LabelFileCaption: TLabel;
    LabelFile: TLabel;
    LayoutBody: TLayout;
    LayoutHeader: TLayout;
    ButtonMenu: TButton;
    PathMenu: TPath;
    ButtonExport: TButton;
    PathExport: TPath;
    ComboBoxVisualization: TComboBox;
    LabelHeader: TLabel;
    LayoutExport: TLayout;
    ButtonCancel: TButton;
    ButtonSave: TButton;
    EditDuration: TEdit;
    LabelDuration: TLabel;
    RectanglePlayer: TRectangle;
    LayoutCover: TLayout;
    PathArtwork: TPath;
    ImageCover: TImage;
    LayoutPlayback: TLayout;
    LayoutSong: TLayout;
    ButtonLike: TButton;
    PathLike: TPath;
    PathLiked: TPath;
    LabelTitle: TLabel;
    LabelSubtitle: TLabel;
    LayoutTransport: TLayout;
    ButtonShuffle: TButton;
    PathShuffle: TPath;
    ButtonPrevious: TButton;
    PathPrevious: TPath;
    ButtonPlay: TButton;
    PathPlay: TPath;
    PathPause: TPath;
    ButtonNext: TButton;
    PathNext: TPath;
    ButtonStop: TButton;
    PathStop: TPath;
    ButtonRepeat: TButton;
    PathRepeat: TPath;
    PathRepeatOne: TPath;
    LayoutVolume: TLayout;
    PathSpeaker: TPath;
    LabelVolume: TLabel;
    TrackBarVolume: TTrackBar;
    LayoutTimes: TLayout;
    LabelElapsed: TLabel;
    LabelTotal: TLabel;
    TrackBarPosition: TTrackBar;
    PaintBoxSpectrum: TPaintBox;
    LayoutToolbar: TLayout;
    LayoutTrackActions: TLayout;
    LayoutTrackHeading: TLayout;
    ButtonAddFiles: TButton;
    PathAddFiles: TPath;
    ButtonAddCurrent: TButton;
    PathAddCurrent: TPath;
    EditSearch: TEdit;
    LabelList: TLabel;
    LayoutColumns: TLayout;
    LabelNumber: TLabel;
    LabelTime: TLabel;
    LabelExtension: TLabel;
    LabelAlbum: TLabel;
    LabelName: TLabel;
    VertScrollBoxTracks: TVertScrollBox;
    LayoutTrackRows: TLayout;
    LabelEmpty: TLabel;
    PathChevronRight: TPath;
    PathChevronDown: TPath;
    PathPlayingList: TPath;
    PathPictureGamepad: TPath;
    PaintBoxPictureTune: TPaintBox;
    TimerPlayer: TTimer;
    procedure TracksScrolled(Sender: TObject; const OldViewportPosition, NewViewportPosition: TPointF; const ContentSizeChanged: Boolean);
    procedure ActionClick(Sender: TObject);
    procedure NameKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
    procedure SearchChange(Sender: TObject);
    procedure VisualizationChange(Sender: TObject);
    procedure NextVisualization(Sender: TObject);
    procedure SeekChange(Sender: TObject);
    procedure SeekTracking(Sender: TObject);
    procedure VolumeChange(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure SpectrumPaint(Sender: TObject; Canvas: TCanvas);
  private
    type
      TLibraryJob = class(TThread)
        Storage: IStorage;
        Path: string;
        Data: TTuneLibrary;
        procedure Execute; override;
        destructor Destroy; override;
      end;

      TAudioJob = class(TThread)
        Storage: IStorage;
        Registry: IAudioRegistry;
        Locations: TArray<string>;
        Tracks: TList<TTuneTrack>;
        Processed: Integer;
        Errors: string;
        Track: TTuneTrack;
        Data: TBytes;
        Info: TAudioInfo;
        Previous, Player: TAudioPlayer;
        function ReadTune(const Location, Name: string; out Bytes: TBytes): IAudioSource;
        procedure Execute; override;
        destructor Destroy; override;
      end;
  private
    FPicture: TObject;
    FReading, FWriting: TLibraryJob;
    FImport, FOpening: TAudioJob;
    FImportTarget, FPlayingList: TTunePlaylist;
    FRequested: TTuneTrack;
    FReadError: string;
    FStorage: IStorage;
    FPath: string;
    FLibrary: TTuneLibrary;
    FRegistry: IAudioRegistry;
    FPlayer: TAudioPlayer;
    FExport: TAudioWavExport;
    FExportTarget: string;
    FTrack: TTuneTrack;
    FData: TBytes;
    FBands, FPeaks: TAudioSpectrum;
    FStereoBands: array[0..1] of TAudioSpectrum;
    FStereoPCM: TAudioStereoWindow;
    FStereoLevels: TAudioStereoLevels;
    FPeakHold: array[0..AudioSpectrumBands - 1] of Integer;
    FHistory: TBitmap;
    FOnBack, FOnSettings: TNotifyEvent;
    FUpdating, FReady, FHandled, FDrawer, FDialog, FIdle: Boolean;
    FDirtyAt: UInt64;
    FRows: TArray<TTuneRow>;
    FToggledFiles: TStringList;
    FFirstRow, FRowCount: Integer;
    FBindingRows: Boolean;
    FInvalidatePicker: TProc;
    procedure DrawSpectrum(Canvas: TCanvas; W, H: Single);
    procedure ResetSpectrum;
    procedure UpdateSpectrum;
    function CurrentList: TTunePlaylist;
    procedure SelectList(Index: Integer);
    procedure RefreshLists;
    procedure RefreshTracks;
    procedure RefreshButtons;
    procedure ArrangeRows(Force: Boolean = False);
    procedure ToggleFile(const Location: string);
    procedure RevealPlayingTrack;
    procedure ScrollToTrackRow(RowIndex: Integer);
    procedure ResetTrackScroll;
    procedure TrackClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure RemoveRow(Row: Integer);
    procedure ListClick(Sender: TObject);
    procedure Save;
    procedure MarkDirty;
    procedure PickFiles(Exporting: Boolean);
    procedure ImportFiles(const Locations: TArray<string>);
    procedure CheckJobs;
    procedure UpdatePlayingList;
    procedure CancelOpening;
    procedure FinishOpening(Job: TAudioJob);
    procedure FinishImport(Job: TAudioJob);
    procedure PlayRow(Index: Integer);
    procedure PlayTrack(const Track: TTuneTrack);
    procedure Advance(Direction: Integer; Automatic: Boolean);
    function CoverFile(const Track: TTuneTrack): string;
    procedure DeleteList(Index: Integer);
    procedure ToggleFavorite(const Track: TTuneTrack);
    procedure UpdateInfo(const Info: TAudioInfo);
    procedure StartExport(const Destination: string; Seconds: Double; const Track: TTuneTrack; const Data: TBytes);
    procedure CheckExport;
  protected
    procedure Resize; override;
  public
    OnFindCover: TTuneCoverLookup;
    constructor CreatePage(AOwner: TComponent; const Storage: IStorage; Back, Settings: TNotifyEvent);
    destructor Destroy; override;
    procedure PadCommand(Command: Integer);
    procedure RefreshLanguage;
    procedure EnterPage(Picture: Boolean = False; Gamepad: Boolean = False);
    function PictureActive: Boolean;
    function PictureKey(Key: Word; KeyChar: WideChar): Boolean;
    procedure LeavePage;
    procedure Back;
  end;

implementation

{$R *.fmx}

uses
  System.Math.Vectors, RM.LibraryView, RM.LibraryNavigation, RM.PictureAudio,
  RM.PictureMotion, System.Math, System.StrUtils, System.IOUtils,
  System.SyncObjs, FMX.OpenDialog, FMX.Utils, RetroTune.Formats, Audio.Decoder,
  RM.Dialogs, RM.Styles, RM.Controls.Lifetime, RM.Platforms.Presentation,
  FMX.Image, FMX.InertialMovement;

function TimeText(Seconds: Double): string;
begin
  if Seconds < 0 then
    Exit('--:--');
  Result := Format('%.2d:%.2d', [Trunc(Seconds) div 60, Trunc(Seconds) mod 60]);
end;

function LimitSeconds(Seconds: Double): Double;
begin
  if Seconds > 0 then
    Result := Seconds
  else
    Result := DefaultTuneSeconds;
end;

{$I RM.Tune.Picture.inc}

constructor TTuneView.CreatePage(AOwner: TComponent; const Storage: IStorage; Back, Settings: TNotifyEvent);
begin
  inherited Create(AOwner);
  FStorage := Storage;
  FOnBack := Back;
  FOnSettings := Settings;
  FToggledFiles := TStringList.Create;
  FToggledFiles.Sorted := True;
  {$IFNDEF MSWINDOWS}
  FToggledFiles.CaseSensitive := True;
  {$ENDIF}
  FRegistry := CreateRetroTuneFormats;
  FPath := TPath.Combine(Storage.Root, 'retrotune.json');
  FLibrary := TTuneLibrary.Create;
  if Storage.Exists(FPath) then
  begin
    FReading := TLibraryJob.Create(True);
    FReading.Storage := Storage;
    FReading.Path := FPath;
    FReading.Start;
  end;
  TrackBarVolume.Value := FLibrary.Volume;
  ComboBoxVisualization.ItemIndex := Ord(FLibrary.Visualization);
  for var Button in TArray<TButton>.Create(ButtonBack, ButtonQueue, ButtonRecent, ButtonFavorites, ButtonSettings, ButtonOpen, ButtonExport) do
  begin
    Button.TextSettings.HorzAlign := TTextAlign.Leading;
    Button.StylesData['text.Margins.Left'] := 44;
  end;
  PathExport.Fill.Color := ThemeBackgroundColor;
  PathCreatePlaylist.Fill.Color := ThemeAccentTextColor;
  PathArtwork.Fill.Color := ThemeAccentColor;
  PathLiked.Fill.Color := ThemeAccentColor;
  for var L in TArray<TLabel>.Create(LabelPlatformCaption, LabelGameCaption, LabelArtistCaption, LabelChipsCaption, LabelFileCaption, LabelYearCaption, LabelFormatCaption, LabelSubtitle, LabelNumber, LabelName, LabelAlbum, LabelExtension, LabelTime) do
  begin
    L.StyledSettings := L.StyledSettings - [TStyledSetting.FontColor];
    L.TextSettings.FontColor := ThemeSecondaryTextColor;
  end;
  FormStyles.RelocalizeUI(Self, 'en');
  FReady := True;
end;

destructor TTuneView.Destroy;
begin
  FReady := False;
  FreeAndNil(FPicture);
  if Assigned(FInvalidatePicker) then
    FInvalidatePicker();
  if TimerPlayer <> nil then
    TimerPlayer.Enabled := False;
  if ImageCover <> nil then
    TBitmap.RemoveCallback(ImageCover);
  if FExport <> nil then
    FExport.Cancel;
  if FImport <> nil then
    FImport.Terminate;
  CancelOpening;
  FOpening.Free;
  FImport.Free;
  FReading.Free;
  FToggledFiles.Free;
  FExport.Free;
  FPlayer.Free;
  FreeAndNil(FHistory);
  try
    // Finish the last atomic write before a newer snapshot can replace it.
    if FWriting <> nil then
      FWriting.WaitFor;
    FreeAndNil(FWriting);
    Save;
    if FWriting <> nil then
      FWriting.WaitFor;
    FreeAndNil(FWriting);
  finally
    FLibrary.Free;
    inherited;
  end;
end;

procedure TTuneView.MarkDirty;
begin
  if (FDirtyAt = 0) and (FReading = nil) and (FReadError = '') then
    FDirtyAt := TThread.GetTickCount64 + 400;
end;

procedure TTuneView.Save;
begin
  if (FDirtyAt = 0) or (FWriting <> nil) then
    Exit;
  var Snapshot := FLibrary.Snapshot;
  FWriting := TLibraryJob.Create(True);
  FWriting.Storage := FStorage;
  FWriting.Path := FPath;
  FWriting.Data := Snapshot;
  FWriting.Start;
  FDirtyAt := 0;
end;

procedure TTuneView.PadCommand(Command: Integer);
begin
  if PictureActive then
  begin
    TTunePicture(FPicture).Command(Command, True);
    Exit;
  end;
  if ((FReading <> nil) or (FReadError <> '')) and (Command <> 3) then
    Exit;
  case Command of
    0:
      if ButtonPrevious.Enabled then
        ActionClick(ButtonPrevious);
    1:
      if ButtonNext.Enabled then
        ActionClick(ButtonNext);
    2:
      if ButtonPlay.Enabled then
        ActionClick(ButtonPlay);
    3:
      Back;
    6:
      SelectList((FLibrary.Selected + FLibrary.Lists.Count - 1) mod FLibrary.Lists.Count);
    7:
      SelectList((FLibrary.Selected + 1) mod FLibrary.Lists.Count);
  end;
end;

procedure TTuneView.RefreshLanguage;
begin
  RefreshLists;
  RefreshTracks;
  if FPlayer <> nil then
  begin
    LabelTitle.Text := FTrack.Title;
    LabelGame.Text := FTrack.Game;
    LabelArtist.Text := FTrack.Artist;
  end;
end;

function TTuneView.PictureActive: Boolean;
begin
  Result := (FPicture <> nil) and PaintBoxPictureTune.Visible;
end;

function TTuneView.PictureKey(Key: Word; KeyChar: WideChar): Boolean;
begin
  Result := PictureActive and TTunePicture(FPicture).KeyDown(Key, KeyChar);
end;

procedure TTuneView.EnterPage(Picture, Gamepad: Boolean);
begin
  if Picture and (FPicture = nil) then
    FPicture := TTunePicture.Create(Self);
  PaintBoxPictureTune.Visible := Picture;
  if Picture then
    TTunePicture(FPicture).Enter(Gamepad);
  Visible := True;
  BringToFront;
  Resize;
  RefreshLists;
  RefreshTracks;
  TimerPlayer.Enabled := True;
end;

procedure TTuneView.LeavePage;
begin
  if PictureActive then
    TTunePicture(FPicture).Leave;
  CancelOpening;
  FPlayingList := nil;
  FreeAndNil(FPlayer);
  FData := nil;
  FTrack := Default(TTuneTrack);
  ResetSpectrum;
  TBitmap.RemoveCallback(ImageCover);
  ImageCover.Bitmap := nil;
  PathArtwork.Visible := True;
  PathDevice.Data.Clear;
  for var L in TArray<TLabel>.Create(LabelSubtitle, LabelPlatform, LabelGame, LabelArtist, LabelYear, LabelChips, LabelFormat, LabelFile) do
  begin
    L.Text := '';
    L.Hint := '';
  end;
  LabelTitle.Text := Translate('Open files');
  LabelTitle.Hint := '';
  TrackBarPosition.Value := 0;
  LabelElapsed.Text := '00:00';
  LabelTotal.Text := '--:--';
  FDrawer := False;
  LayoutCreate.Visible := False;
  LayoutExport.Visible := FExport <> nil;
  Visible := False;
  Save;
  TimerPlayer.Enabled := True;
end;

procedure TTuneView.Back;
begin
  if LayoutCreate.Visible then
  begin
    EditName.Text := '';
    LayoutCreate.Visible := False;
    Resize;
  end
  else if FDrawer then
  begin
    FDrawer := False;
    Resize;
  end
  else if LayoutExport.Visible then
    LayoutExport.Visible := False
  else
    FOnBack(Self);
end;

procedure TTuneView.Resize;
begin
  inherited;
  if not FReady or FUpdating then
    Exit;
  FUpdating := True;
  try
    if PictureActive then
    begin
      PanelSidebar.Visible := False;
      PanelInspector.Visible := False;
      LayoutBody.Visible := False;
      Exit;
    end;
    var Compact := Width < 930;
    if not Compact then
      FDrawer := False;
    PanelSidebar.Visible := not Compact or FDrawer;
    if FDrawer then
      PanelSidebar.Align := TAlignLayout.Client
    else
    begin
      PanelSidebar.Align := TAlignLayout.Left;
      PanelSidebar.Width := 264;
    end;
    PanelInspector.Visible := (Width >= 1200) and (Height >= 480);
    LayoutBody.Visible := not FDrawer;
    ButtonMenu.Visible := Compact;
    LayoutBrand.Visible := Height >= 530;
    ButtonOpen.Visible := Height >= 420;
    ButtonSettings.Visible := (Height >= 360) or not LayoutCreate.Visible;
    ButtonQueue.Height := IfThen(Height < 460, 32, 42);
    ButtonRecent.Height := ButtonQueue.Height;
    ButtonFavorites.Height := ButtonQueue.Height;
    Realign;
    var W := LayoutBody.Width - 36;
    LayoutCover.Visible := (W >= 760) and (Height >= 545);
    RectanglePlayer.Height := EnsureRange(Height * 0.35, 266.0, 320.0);
    LayoutCover.Width := EnsureRange(W - 550, 1.0, RectanglePlayer.Height - 32);
    LayoutVolume.Width := EnsureRange(W - LayoutCover.Width * Ord(LayoutCover.Visible) - 394, 118.0, 202.0);
    LayoutVolume.Visible := W >= 464;
    for var B in TArray<TButton>.Create(ButtonShuffle, ButtonPrevious, ButtonPlay, ButtonNext, ButtonStop, ButtonRepeat) do
      B.Width := EnsureRange((W - 34 - LayoutVolume.Width * Ord(LayoutVolume.Visible)) / 6 - 7, 28.0, 50.0);
    EditSearch.Width := EnsureRange(W * 0.24, 90.0, 300.0);
    ComboBoxVisualization.Visible := W >= 460;
    ComboBoxVisualization.Width := EnsureRange(W - 390, 142.0, 214.0);
    LabelAlbum.Visible := W >= 590;
    LabelAlbum.Width := Max(120, W * 0.25);
    LabelExtension.Visible := W >= 440;
    LayoutColumns.Visible := Height >= 540;

    if Height < 540 then
    begin
      LayoutBody.Padding.Rect := RectF(8, 4, 8, 4);
      RectanglePlayer.Padding.Rect := RectF(12, 6, 12, 6);
      RectanglePlayer.Height := 208;
      LayoutHeader.Height := 34;
      LayoutHeader.Margins.Bottom := 4;
      LayoutSong.Height := 34;
      LabelSubtitle.Visible := False;
    end
    else
    begin
      LayoutBody.Padding.Rect := RectF(18, 18, 18, 18);
      LayoutHeader.Height := 46;
      LayoutHeader.Margins.Bottom := 12;
      LayoutSong.Height := 42;
      LabelSubtitle.Visible := True;
      RectanglePlayer.Padding.Rect := RectF(16, 16, 16, 16);
    end;
    ArrangeRows(True);
  finally
    FUpdating := False;
  end;
end;

function TTuneView.CurrentList: TTunePlaylist;
begin
  Result := FLibrary.Lists[FLibrary.Selected];
end;

procedure TTuneView.SelectList(Index: Integer);
begin
  FRows := nil;
  ResetTrackScroll;
  FToggledFiles.Clear;
  FLibrary.Selected := Index;
  FDrawer := False;
  LayoutCreate.Visible := False;
  FUpdating := True;
  try
    EditSearch.Text := '';
  finally
    FUpdating := False;
  end;
  Resize;
  RefreshLists;
  RefreshTracks;
  MarkDirty;
end;

procedure TTuneView.ListClick(Sender: TObject);
begin
  SelectList(TControl(Sender).Tag);
end;

procedure TTuneView.RefreshLists;
begin
  var Host := VertScrollBoxLists.Content;
  // The speaker belongs to the page and follows the playback source.
  if PathPlayingList.Visible then
  begin
    PathPlayingList.Visible := False;
    PathPlayingList.Parent := Self;
  end;
  Host.BeginUpdate;
  try
    while Host.ControlsCount > FLibrary.Lists.Count - FirstUserPlaylist do
      RetireControl(Host.Controls[Host.ControlsCount - 1]);
    for var I := 0 to FLibrary.Lists.Count - 1 do
    begin
      var B: TButton;
      case I of
        TuneQueue:
          B := ButtonQueue;
        TuneRecent:
          B := ButtonRecent;
        TuneFavorites:
          B := ButtonFavorites;
      else
        if I - FirstUserPlaylist < Host.ControlsCount then
          B := Host.Controls[I - FirstUserPlaylist] as TButton
        else
        begin
          B := TButton.Create(Self);
          B.AutoTranslate := False;
          B.Align := TAlignLayout.Top;
          B.Position.Y := I * 44;
          B.Height := 40;
          B.Margins.Bottom := 4;
          B.TextSettings.HorzAlign := TTextAlign.Leading;
          B.OnClick := ListClick;
          B.Parent := VertScrollBoxLists;
          var Icon := FMX.Objects.TPath.Create(B);
          Icon.Parent := B;
          Icon.Align := TAlignLayout.Left;
          Icon.Width := 20;
          Icon.Margins.Rect := RectF(12, 9, 0, 9);
          Icon.Stroke.Kind := TBrushKind.None;
          Icon.Fill.Color := ThemeSecondaryTextColor;
          Icon.Data.Assign(PathQueue.Data);
          Icon.WrapMode := TPathWrapMode.Fit;
          Icon.HitTest := False;
        end;
        B.Tag := I;
        B.Text := FLibrary.Lists[I].Name;
      end;
      if I = FLibrary.Selected then
      begin
        B.StyleLookup := 'retromul_nav_active';
        LabelList.Text := B.Text;
      end
      else
        B.StyleLookup := 'buttonstyle_subtle';
      B.StylesData['text.Margins.Left'] := 44;
      B.StylesData['text.Margins.Right'] := 34;
    end;
    ButtonDelete.Enabled := FLibrary.Selected >= FirstUserPlaylist;
  finally
    Host.EndUpdate;
  end;
end;

const
  TuneRowHeight = 43;

type
  TTuneTrackRow = class(TRectangle)
  private
    Number, Duration, Extension, Album, Title: TText;
    Chevron: FMX.Objects.TPath;
    RemoveButton: TButton;
  public
    constructor CreateRow(Page: TTuneView);
    procedure Bind(Page: TTuneView; RowIndex: Integer);
  end;

constructor TTuneTrackRow.CreateRow(Page: TTuneView);
var
  Content: TControl;

  procedure InnerLayout;
  begin
    var Container := TLayout.Create(Self);
    Container.Align := TAlignLayout.Client;
    Container.Parent := Content;
    Content := Container;
  end;

  function Cell(Column: TLabel): TText;
  begin
    Result := TText.Create(Self);
    Result.HitTest := False;
    Result.Align := Column.Align;
    Result.Width := Column.Width;
    Result.TextSettings.WordWrap := False;
    Result.TextSettings.Trimming := TTextTrimming.Character;
    Result.TextSettings.HorzAlign := TTextAlign.Leading;
    Result.TextSettings.Font.Size := 15;
    Result.TextSettings.FontColor := ThemeTextColor;
    Result.Parent := Content;
  end;

begin
  inherited Create(Page.LayoutTrackRows);
  Content := Self;
  Align := TAlignLayout.Top;
  Height := TuneRowHeight - 1;
  Margins.Bottom := 1;
  Padding.Left := 8;
  Stroke.Kind := TBrushKind.None;
  Cursor := crHandPoint;
  OnClick := Page.TrackClick;

  RemoveButton := TButton.Create(Self);
  RemoveButton.Align := TAlignLayout.Right;
  RemoveButton.Width := 42;
  RemoveButton.StyleLookup := 'buttonstyle_subtle';
  RemoveButton.OnClick := Page.RemoveClick;
  RemoveButton.ShowHint := True;
  RemoveButton.Parent := Self;
  var Icon := FMX.Objects.TPath.Create(RemoveButton);
  Icon.Parent := RemoveButton;
  Icon.Align := TAlignLayout.Center;
  Icon.Width := 17;
  Icon.Height := 17;
  Icon.Data.Assign(Page.PathDelete.Data);
  Icon.Fill.Color := ThemeSecondaryTextColor;
  Icon.Stroke.Kind := TBrushKind.None;
  Icon.HitTest := False;

  Number := Cell(Page.LabelNumber);
  Chevron := FMX.Objects.TPath.Create(Number);
  Chevron.Align := TAlignLayout.Center;
  Chevron.Width := 16;
  Chevron.Height := 16;
  Chevron.WrapMode := TPathWrapMode.Fit;
  Chevron.Stroke.Kind := TBrushKind.None;
  Chevron.Fill.Color := ThemeAccentTextColor;
  Chevron.HitTest := False;
  Chevron.Parent := Number;
  // Each right-aligned cell has its own client area so that hiding a column
  // or reusing a group row cannot reorder the cells.
  InnerLayout;
  Duration := Cell(Page.LabelTime);
  InnerLayout;
  Extension := Cell(Page.LabelExtension);
  InnerLayout;
  Album := Cell(Page.LabelAlbum);
  Title := Cell(Page.LabelName);
  Title.Margins.Right := 8;
  Parent := Page.LayoutTrackRows;
end;

procedure TTuneTrackRow.Bind(Page: TTuneView; RowIndex: Integer);
begin
  var Entry := Page.FRows[RowIndex];
  var Item := Page.CurrentList[Entry.Index];
  var Group := Entry.Kind = TTuneRowKind.Group;
  Tag := RowIndex;
  RemoveButton.Tag := RowIndex;
  Album.Visible := Page.LabelAlbum.Visible;
  Album.Width := Page.LabelAlbum.Width;
  Extension.Visible := Page.LabelExtension.Visible;
  Extension.Text := Item.Extension.Substring(1).ToUpper;
  Chevron.Visible := Group;
  Title.Margins.Left := 20 * Ord(Entry.Kind = TTuneRowKind.Child);
  Fill.Color := ThemePanelColor;
  if Item.SameTrack(Page.FTrack) or (Group and SameFileName(Item.Location, Page.FTrack.Location)) then
    Fill.Color := (ThemeAccentColor and $00FFFFFF) or $55000000;
  if Group then
  begin
    if Entry.Expanded then
      Chevron.Data.Assign(Page.PathChevronDown.Data)
    else
      Chevron.Data.Assign(Page.PathChevronRight.Data);
    Number.Text := '';
    Title.Text := Item.FileName + ' (' + Entry.TrackCount.ToString + ')';
    Title.TextSettings.FontColor := ThemeAccentTextColor;
    Album.Text := Item.Game;
    Duration.Text := '';
  end
  else
  begin
    if Entry.Kind = TTuneRowKind.Child then
      Number.Text := (Item.Index + 1).ToString
    else
      Number.Text := (Entry.Index + 1).ToString;
    Title.Text := Item.Title;
    Title.TextSettings.FontColor := ThemeTextColor;
    Album.Text := Item.Game;
    Duration.Text := TimeText(Item.Seconds);
  end;
end;

procedure TTuneView.TracksScrolled(Sender: TObject; const OldViewportPosition, NewViewportPosition: TPointF; const ContentSizeChanged: Boolean);
begin
  if FReady then
    ArrangeRows;
end;

procedure TTuneView.ArrangeRows(Force: Boolean);
begin
  if PictureActive then
    Exit;
  if FBindingRows or not FReady then
    Exit;
  // Keep the full scroll extent, but only allocate controls for a viewport plus overscan.
  var Count := Min(Length(FRows), Ceil(Max(0, VertScrollBoxTracks.Height) / TuneRowHeight) + 4);
  var First := EnsureRange(Floor(VertScrollBoxTracks.ViewportPosition.Y / TuneRowHeight) - 2,
    0, Length(FRows) - Count);
  // A non-overlay scrollbar reduces the row width on desktop.
  LayoutColumns.Padding.Right := 42 + Max(0, VertScrollBoxTracks.Width - LayoutTrackRows.Width);
  if not Force and (First = FFirstRow) and (Count = FRowCount) then
    Exit;
  FBindingRows := True;
  LayoutTrackRows.BeginUpdate;
  try
    var RemoveTrackHint := Translate('Remove from playlist');
    var RemoveFileHint := Translate('Remove all tracks of this file from the playlist');
    LayoutTrackRows.Padding.Top := First * TuneRowHeight;
    while LayoutTrackRows.ControlsCount < Count do
      TTuneTrackRow.CreateRow(Self);
    for var I := 0 to LayoutTrackRows.ControlsCount - 1 do
    begin
      var Row := TTuneTrackRow(LayoutTrackRows.Controls[I]);
      Row.Visible := I < Count;
      if Row.Visible then
      begin
        if FRows[First + I].Kind = TTuneRowKind.Group then
          Row.RemoveButton.Hint := RemoveFileHint
        else
          Row.RemoveButton.Hint := RemoveTrackHint;
        Row.Position.Y := (First + I) * TuneRowHeight;
        Row.Bind(Self, First + I);
      end;
    end;
    FFirstRow := First;
    FRowCount := Count;
  finally
    LayoutTrackRows.EndUpdate;
    FBindingRows := False;
  end;
end;

procedure TTuneView.RefreshTracks;
begin
  var Query := EditSearch.Text.Trim;
  FRows := CurrentList.Rows(Query, FToggledFiles);
  if PictureActive then
    TTunePicture(FPicture).RowsChanged;
  LayoutTrackRows.Height := Max(1, Length(FRows) * TuneRowHeight);
  LabelEmpty.Visible := Length(FRows) = 0;
  LabelEmpty.Text := IfThen(Query = '', Translate('Open files'), Translate('No tracks found'));
  if FReading <> nil then
    LabelEmpty.Text := Translate('Loading...')
  else if FReadError <> '' then
    LabelEmpty.Text := FReadError;
  ArrangeRows(True);
  RefreshButtons;
end;

procedure TTuneView.UpdatePlayingList;
begin
  var Index := -1;
  if (FPlayer <> nil) and (FPlayingList <> nil) and
    (FPlayer.Status.State in [TAudioPlayerState.Playing, TAudioPlayerState.Paused]) then
    Index := FLibrary.Lists.IndexOf(FPlayingList);
  var Target: TControl := Self;
  case Index of
    TuneQueue:
      Target := ButtonQueue;
    TuneRecent:
      Target := ButtonRecent;
    TuneFavorites:
      Target := ButtonFavorites;
  else
    if Index >= FirstUserPlaylist then
      Target := VertScrollBoxLists.Content.Controls[Index - FirstUserPlaylist];
  end;
  PathPlayingList.Parent := Target;
  PathPlayingList.Visible := Target <> Self;
end;

procedure TTuneView.RefreshButtons;
begin
  ButtonLike.Enabled := FPlayer <> nil;
  ButtonAddCurrent.Enabled := FPlayer <> nil;
  ButtonExport.Enabled := (FPlayer <> nil) and not FDialog and (FExport = nil);
  var Ready := (FReading = nil) and (FReadError = '');
  ButtonQueue.Enabled := Ready;
  ButtonFavorites.Enabled := Ready;
  ButtonRecent.Enabled := Ready;
  LayoutPlaylists.Enabled := Ready;
  RectanglePlayer.Enabled := Ready;
  ComboBoxVisualization.Enabled := Ready;
  ButtonOpen.Enabled := Ready and not FDialog and (FImport = nil);
  ButtonAddFiles.Enabled := ButtonOpen.Enabled;
  TrackBarPosition.Enabled := FPlayer <> nil;
  ButtonStop.Enabled := (FPlayer <> nil) or (FRequested.Location <> '');
  ButtonPlay.Enabled := (FRequested.Location = '') and ((FPlayer <> nil) or (CurrentList.Count > 0));
  ButtonNext.Enabled := ButtonPlay.Enabled or (FRequested.Location <> '');
  ButtonPrevious.Enabled := ButtonNext.Enabled;
  UpdatePlayingList;
  PathLiked.Visible := (FPlayer <> nil) and (FLibrary.Lists[TuneFavorites].FindTrack(FTrack) >= 0);
  PathLike.Visible := not PathLiked.Visible;
  PathPlay.Visible := (FPlayer = nil) or (FPlayer.Status.State <> TAudioPlayerState.Playing);
  PathPause.Visible := not PathPlay.Visible;
  PathShuffle.Fill.Color := ThemeTextColor;
  if FLibrary.Shuffle then
    PathShuffle.Fill.Color := ThemeAccentTextColor;
  PathRepeatOne.Visible := FLibrary.RepeatMode = TTuneRepeat.One;
  PathRepeat.Visible := not PathRepeatOne.Visible;
  PathRepeat.Fill.Color := ThemeTextColor;
  if FLibrary.RepeatMode = TTuneRepeat.All then
    PathRepeat.Fill.Color := ThemeAccentTextColor;
  case FLibrary.RepeatMode of
    TTuneRepeat.Off:
      ButtonRepeat.Hint := Translate('Repeat off');
    TTuneRepeat.All:
      ButtonRepeat.Hint := Translate('Repeat playlist');
    TTuneRepeat.One:
      ButtonRepeat.Hint := Translate('Repeat track');
  end;
  LabelVolume.Text := FLibrary.Volume.ToString + '%';
end;

procedure TTuneView.DeleteList(Index: Integer);
begin
  var List := FLibrary.Lists[Index];
  if List = FImportTarget then
  begin
    FImportTarget := nil;
    FImport.Terminate;
  end;
  if List = FPlayingList then
    FPlayingList := nil;
  if List = FLibrary.Source then
    CancelOpening;
  FLibrary.DeletePlaylist(Index);
  SelectList(FLibrary.Selected);
end;

procedure TTuneView.ToggleFavorite(const Track: TTuneTrack);
begin
  if Track.Location = '' then
    Exit;
  var Favorites := FLibrary.Lists[TuneFavorites];
  var Index := Favorites.FindTrack(Track);
  if Index < 0 then
    Favorites.Add(Track)
  else
    Favorites.Delete(Index);
  FLibrary.Changed(Favorites);
  if CurrentList = Favorites then
    RefreshTracks
  else
    RefreshButtons;
  MarkDirty;
end;

procedure TTuneView.ActionClick(Sender: TObject);
begin
  if Sender = ButtonBack then
    FOnBack(Self)
  else if Sender = ButtonSettings then
    FOnSettings(Self)
  else if Sender = ButtonMenu then
  begin
    FDrawer := True;
    Resize;
  end
  else if Sender = ButtonQueue then
    SelectList(TuneQueue)
  else if Sender = ButtonRecent then
    SelectList(TuneRecent)
  else if Sender = ButtonFavorites then
    SelectList(TuneFavorites)
  else if Sender = ButtonNew then
  begin
    LayoutCreate.Visible := not LayoutCreate.Visible;
    Resize;
    if LayoutCreate.Visible then
    begin
      EditName.Text := '';
      EditName.SetFocus;
    end;
  end
  else if Sender = EditButtonCancelPlaylist then
    Back
  else if Sender = EditButtonCreatePlaylist then
  begin
    var Title := EditName.Text.Trim;
    if Title = '' then
      Exit;
    for var List in FLibrary.Lists do
      if SameText(List.Name, Title) then
      begin
        ShowRetroMessage(Self, Translate('Playlist already exists'));
        Exit;
      end;
    SelectList(FLibrary.AddPlaylist(Title));
  end
  else if Sender = ButtonDelete then
  begin
    var Index := FLibrary.Selected;
    if Index >= FirstUserPlaylist then
      ShowRetroConfirmation(Self, Format(Translate('Delete playlist "%s"?'), [CurrentList.Name]),
        procedure(Confirmed: Boolean)
        begin
          if Confirmed then
            DeleteList(Index);
        end);
  end
  else if (Sender = ButtonOpen) or (Sender = ButtonAddFiles) then
    PickFiles(False)
  else if Sender = ButtonAddCurrent then
  begin
    if FLibrary.Selected = TuneRecent then
      FLibrary.Remember(FTrack)
    else
      CurrentList.IncludeTrack(FTrack);
    FLibrary.Changed(CurrentList);
    RefreshTracks;
    MarkDirty;
  end
  else if Sender = ButtonLike then
    ToggleFavorite(FTrack)
  else if Sender = ButtonPlay then
  begin
    if (FPlayer = nil) or ((FPlayer.Status.State in [TAudioPlayerState.Stopped, TAudioPlayerState.Finished])
      and (CurrentList.Count > 0) and (FLibrary.Source <> CurrentList)) then
      PlayRow(0)
    else if FPlayer.Status.State = TAudioPlayerState.Playing then
      FPlayer.Pause
    else
    begin
      FHandled := False;
      FPlayer.Play;
    end;
    RefreshButtons;
  end
  else if Sender = ButtonStop then
  begin
    CancelOpening;
    if FPlayer <> nil then
      FPlayer.Stop;
    RefreshButtons;
  end
  else if Sender = ButtonPrevious then
    Advance(-1, False)
  else if Sender = ButtonNext then
    Advance(1, False)
  else if Sender = ButtonShuffle then
  begin
    FLibrary.Shuffle := not FLibrary.Shuffle;
    RefreshButtons;
    MarkDirty;
  end
  else if Sender = ButtonRepeat then
  begin
    FLibrary.RepeatMode := TTuneRepeat((Ord(FLibrary.RepeatMode) + 1) mod 3);
    RefreshButtons;
    MarkDirty;
  end
  else if Sender = ButtonExport then
  begin
    LayoutExport.Visible := not LayoutExport.Visible;
    EditDuration.Text := IntToStr(Ceil(LimitSeconds(FTrack.Seconds)));
  end
  else if Sender = ButtonCancel then
  begin
    if FExport <> nil then
      FExport.Cancel
    else
      LayoutExport.Visible := False;
  end
  else if Sender = ButtonSave then
    PickFiles(True);
end;

procedure TTuneView.NameKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
begin
  if Key = vkReturn then
  begin
    Key := 0;
    KeyChar := #0;
    ActionClick(EditButtonCreatePlaylist);
  end;
end;

procedure TTuneView.SearchChange(Sender: TObject);
begin
  if FReady and not FUpdating then
  begin
    ResetTrackScroll;
    FToggledFiles.Clear;
    RefreshTracks;
  end;
end;

procedure TTuneView.TrackClick(Sender: TObject);
begin
  var Entry := FRows[TControl(Sender).Tag];
  if Entry.Kind <> TTuneRowKind.Group then
  begin
    PlayRow(Entry.Index);
    Exit;
  end;
  ToggleFile(CurrentList[Entry.Index].Location);
end;

procedure TTuneView.ToggleFile(const Location: string);
begin
  var I := FToggledFiles.IndexOf(Location);
  if I < 0 then
    FToggledFiles.Add(Location)
  else
    FToggledFiles.Delete(I);
  RefreshTracks;
end;

procedure TTuneView.RevealPlayingTrack;
begin
  if CurrentList <> FPlayingList then
    Exit;
  var Index := CurrentList.FindTrack(FTrack);
  if (Index < 0) or not CurrentList[Index].Matches(EditSearch.Text.Trim) then
    Exit;

  // Expanding a file replaces FRows. Its first child follows the same header.
  var I := 0;
  while I < Length(FRows) do
  begin
    var Entry := FRows[I];
    if Entry.Kind = TTuneRowKind.Group then
    begin
      if not Entry.Expanded and SameFileName(CurrentList[Entry.Index].Location, FTrack.Location) then
        ToggleFile(CurrentList[Entry.Index].Location);
    end
    else if Entry.Index = Index then
    begin
      if PictureActive then
        TTunePicture(FPicture).Follow(I)
      else
        ScrollToTrackRow(I);
      Exit;
    end;
    Inc(I);
  end;
end;

procedure TTuneView.ResetTrackScroll;
begin
  // Setting the position alone leaves FMX's previous scroll velocity intact.
  VertScrollBoxTracks.AniCalculations.UpdatePosImmediately(True);
  VertScrollBoxTracks.ViewportPosition := TPointF.Zero;
end;

procedure TTuneView.ScrollToTrackRow(RowIndex: Integer);
begin
  VertScrollBoxTracks.RealignContent;
  var View := VertScrollBoxTracks.ViewportRect;
  if View.Height <= 0 then
    Exit;
  var Top := RowIndex * TuneRowHeight;
  var Scroll := VertScrollBoxTracks.AniCalculations;
  // MouseWheel adds to an unfinished animation's destination on rapid skips.
  var Origin := Scroll.ViewportPosition.Y;
  var Targets: TArray<TAniCalculations.TTarget>;
  SetLength(Targets, Scroll.TargetCount);
  Scroll.GetTargets(Targets);
  for var Target in Targets do
    if Target.TargetType = TAniCalculations.TTargetType.Other then
      Origin := Target.Point.Y;
  if (Top >= Origin) and (Top + TuneRowHeight <= Origin + View.Height) then
    Exit;
  var Destination := EnsureRange(Top + (TuneRowHeight - View.Height) / 2,
    0.0, Max(0.0, LayoutTrackRows.Height - View.Height));
  Scroll.MouseWheel(0, Destination - Origin);
end;

procedure TTuneView.RemoveClick(Sender: TObject);
begin
  RemoveRow(TControl(Sender).Tag);
end;

procedure TTuneView.RemoveRow(Row: Integer);
begin
  var Entry := FRows[Row];
  var Item := CurrentList[Entry.Index];
  var WholeFile := Entry.Kind = TTuneRowKind.Group;
  if (CurrentList = FLibrary.Source) and (FRequested.Location <> '') and
    SameFileName(FRequested.Location, Item.Location) and (WholeFile or (FRequested.Index = Item.Index)) then
    CancelOpening;
  if WholeFile then
  begin
    CurrentList.RemoveFileTracks(Item.Location);
    var I := FToggledFiles.IndexOf(Item.Location);
    if I >= 0 then
      FToggledFiles.Delete(I);
  end
  else
    CurrentList.Delete(Entry.Index);
  FLibrary.Changed(CurrentList);
  RefreshTracks;
  MarkDirty;
end;

procedure TTuneView.PickFiles(Exporting: Boolean);
begin
  if FDialog or (Exporting and (FExport <> nil)) then
    Exit;
  var Seconds: Double := 0;
  if Exporting and (not TryStrToFloat(EditDuration.Text, Seconds) or IsNan(Seconds) or
    IsInfinite(Seconds) or (Seconds <= 0) or (Seconds > 86400)) then
  begin
    ShowRetroMessage(Self, Translate('Enter a duration between 0 and 86400 seconds'));
    Exit;
  end;
  var Page := Self;
  FInvalidatePicker :=
    procedure
    begin
      Page := nil
    end;
  FDialog := True;
  RefreshButtons;
  // Hold a snapshot while the platform file picker is open. It can outlive the frame.
  var Snapshot := FTrack;
  var Data := FData;
  var Done: TFMXSelectionCallback :=
    procedure(const Selection: TFMXSelectionResult)
    begin
      if Page = nil then
        Exit;
      Page.FDialog := False;
      Page.FInvalidatePicker := nil;
      Page.RefreshButtons;
      try
        case Selection.Status of
          TFMXSelectionStatus.Failed:
            ShowRetroMessage(Page, Selection.Error);
          TFMXSelectionStatus.Selected:
            if Exporting then
              Page.StartExport(Selection.Locations[0], Seconds, Snapshot, Data)
            else if Page.Visible then
              Page.ImportFiles(Selection.Locations);
        end;
      except
        on E: Exception do
          ShowRetroMessage(Page, E.Message);
      end;
    end;
  var Dialog := TFMXOpenDialog.Create(nil);
  try
    if Exporting then
    begin
      Dialog.Title := Translate('Export WAV');
      Dialog.MimeType := 'audio/wav';
      Dialog.Filter := 'WAV|*.wav';
      Dialog.SaveFile(ChangeFileExt(Snapshot.FileName, '') + Format(' - %.2d.wav', [Snapshot.Index + 1]), Done);
    end
    else
    begin
      Dialog.Title := Translate('Open files');
      Dialog.Filter := FRegistry.DialogFilter.Replace('Supported formats|', Translate('Supported formats') + '|');
      Dialog.MultipleSelection := True;
      Dialog.SelectFiles(Done);
    end;
  finally
    Dialog.Free;
  end;
end;

{$I RM.Tune.Workers.inc}

procedure TTuneView.PlayRow(Index: Integer);
begin
  if (Index < 0) or (Index >= CurrentList.Count) then
    Exit;
  FLibrary.Start(CurrentList, Index);
  PlayTrack(CurrentList[Index]);
end;

procedure TTuneView.Advance(Direction: Integer; Automatic: Boolean);
begin
  var Track: TTuneTrack;
  if not Automatic and (FRequested.Location = '') and ((FPlayer = nil) or ((FPlayer.Status.State in [TAudioPlayerState.Stopped,
      TAudioPlayerState.Finished]) and (CurrentList.Count > 0) and (FLibrary.Source <> CurrentList))) then
    PlayRow(0)
  else if FLibrary.Step(Direction, Automatic, Track) then
    PlayTrack(Track)
  else if not Automatic then
    PlayRow(0)
  else
    RefreshButtons;
end;

function TunePlatformId(const Track: TTuneTrack): string;
begin
  var Id := Track.platform.ToLower;
  if Id.Contains('mega drive') or Id.Contains('genesis') then
    Id := 'md'
  else if Id.Contains('game boy') then
    Id := 'gb'
  else if Id.Contains('dreamcast') then
    Id := 'dc'
  else if Id.Contains('commodore 64') then
    Id := 'c64'
  else if Id.Contains('pc engine') then
    Id := 'pce';
  Result := Id;
end;

function TTuneView.CoverFile(const Track: TTuneTrack): string;
begin
  Result := '';
  if not Track.Location.StartsWith('content://') then
    for var Ext in ['.png', '.jpg', '.jpeg', ''] do
    begin
      var Cover := '';
      if Ext <> '' then
      begin
        Cover := ChangeFileExt(Track.Location, Ext);
        if not FStorage.Exists(Cover) then
          Cover := ExtractFilePath(Track.Location) + 'cover' + Ext;
      end
      else if Assigned(OnFindCover) then
        Cover := OnFindCover(IfThen(Track.Game <> '', Track.Game, Track.Title), TunePlatformId(Track));
      if (Cover <> '') and FStorage.Exists(Cover) then
      begin
        Exit(Cover);
      end;
    end;
end;

procedure TTuneView.UpdateInfo(const Info: TAudioInfo);

  procedure Put(L: TLabel; const Value: string);
  begin
    L.AutoTranslate := False;
    L.Text := IfThen(Value.IsEmpty, '—', Value);
    L.Hint := Value;
    L.ShowHint := True;
    L.HitTest := True;
  end;

begin
  Put(LabelTitle, FTrack.Title);
  LabelSubtitle.Text := FTrack.Game;
  if (FTrack.Game <> '') and (FTrack.Artist <> '') then
    LabelSubtitle.Text := LabelSubtitle.Text + ' · ';
  LabelSubtitle.Text := LabelSubtitle.Text + FTrack.Artist;
  Put(LabelPlatform, FTrack.platform);
  Put(LabelArtist, FTrack.Artist);
  Put(LabelGame, FTrack.Game);
  Put(LabelFile, FTrack.FileName);
  Put(LabelChips, Info.Details);
  Put(LabelFormat, Format('%s · %d Hz', [Info.FormatName, Info.SampleRate]));
  Put(LabelYear, '');
  if FTrack.Extension <> '.spc' then
    Put(LabelYear, Info.CopyrightText);
  var Id := TunePlatformId(FTrack);
  var Presentation: TPlatformPresentation;
  if TryPlatformPresentation(Id, Presentation) then
    PathDevice.Data.Data := Presentation.IconData
  else
    PathDevice.Data.Assign(PathArtwork.Data);
  TBitmap.RemoveCallback(ImageCover);
  ImageCover.Bitmap := nil;
  PathArtwork.Visible := True;
  if PictureActive then
    Exit;
  var Cover := CoverFile(FTrack);
  if Cover <> '' then
    ImageCover.Bitmap.LoadFromFileAsync(ImageCover, Cover, 384, 384,
      procedure(OK: Boolean)
      begin
        PathArtwork.Visible := not OK;
      end, FStorage);
end;

procedure TTuneView.VolumeChange(Sender: TObject);
begin
  if not FReady then
    Exit;
  FLibrary.Volume := Round(TrackBarVolume.Value);
  LabelVolume.Text := FLibrary.Volume.ToString + '%';
  if FPlayer <> nil then
    FPlayer.SetVolume(FLibrary.Volume);
  MarkDirty;
end;

procedure TTuneView.SeekChange(Sender: TObject);
begin
  if FReady and not FUpdating and (FPlayer <> nil) then
  begin
    FHandled := False;
    FPlayer.Seek(TrackBarPosition.Value);
    ResetSpectrum;
  end;
end;

procedure TTuneView.SeekTracking(Sender: TObject);
begin
  if FReady and not FUpdating then
    LabelElapsed.Text := TimeText(TrackBarPosition.Value);
end;

procedure TTuneView.Tick(Sender: TObject);
begin
  try
    CheckJobs;
    if (FDirtyAt <> 0) and (TThread.GetTickCount64 >= FDirtyAt) then
      Save;
    CheckExport;
    if Visible and PictureActive then
      TTunePicture(FPicture).Tick;
    TimerPlayer.Enabled := Visible or (FExport <> nil) or (FReading <> nil) or
      (FWriting <> nil) or (FDirtyAt <> 0) or (FImport <> nil) or (FOpening <> nil);
    if not Visible or (FPlayer = nil) then
      Exit;
    var State := FPlayer.Status;
    var Duration := LimitSeconds(State.DurationSeconds);
    if not TrackBarPosition.IsTracking then
    begin
      FUpdating := True;
      try
        TrackBarPosition.Max := Duration;
        TrackBarPosition.Value := State.Seconds;
      finally
        FUpdating := False;
      end;
      LabelElapsed.Text := TimeText(State.Seconds);
      LabelTotal.Text := TimeText(Duration);
    end;
    if (State.Error <> '') and not FHandled then
    begin
      FHandled := True;
      RefreshButtons;
      ShowRetroMessage(Self, State.Error);
    end;
    // Give finite sources a chance to drain their final PCM blocks. Looping
    // decoders can run past their advertised duration without signaling EOF.
    if not FHandled and not State.Seeking and ((State.State = TAudioPlayerState.Finished) or
      ((State.State = TAudioPlayerState.Playing) and (State.Seconds >= Duration) and
      ((State.DurationSeconds <= 0) or (State.Seconds > Duration + 0.25)))) then
    begin
      FHandled := True;
      if State.State = TAudioPlayerState.Playing then
        FPlayer.Stop;
      ResetSpectrum;
      Advance(1, True);
      Exit;
    end;
    if State.State = TAudioPlayerState.Paused then
      Exit;
    if (State.State <> TAudioPlayerState.Playing) and FIdle then
      Exit;
    FIdle := State.State <> TAudioPlayerState.Playing;
    if FIdle then
      ResetSpectrum
    else if LayoutBody.Visible or PictureActive then
      UpdateSpectrum;
  except
    on E: Exception do
      ShowRetroMessage(Self, E.Message);
  end;
end;

{$I RM.Tune.Visualization.inc}

procedure TTuneView.StartExport(const Destination: string; Seconds: Double; const Track: TTuneTrack; const Data: TBytes);
begin
  if SameFileName(Destination, Track.Location) or
    (not Destination.StartsWith('content://') and SameFileName(NativeStoragePath(Destination), NativeStoragePath(Track.Location))) then
    raise EArgumentException.Create(Translate('Choose a different file'));
  var Path := NativeStoragePath(Destination);
  if Destination.StartsWith('content://') then
    Path := FStorage.TemporaryFile('.wav')
  else if not SameText(ExtractFileExt(Path), '.wav') then
    raise EArgumentException.Create(Translate('Choose a WAV file'));
  FExportTarget := Destination;
  FExport := TAudioWavExport.Create(FRegistry, Data, Track.Extension, Path, Track.Index, Seconds);
  EditDuration.Visible := False;
  ButtonSave.Visible := False;
  LayoutExport.Visible := True;
  TimerPlayer.Enabled := True;
  RefreshButtons;
end;

procedure TTuneView.CheckExport;
begin
  if FExport = nil then
    Exit;
  var Status := FExport.Status;
  if Status.State = TAudioExportState.Rendering then
  begin
    LabelDuration.Text := Format('WAV · %d%%', [Round(Status.Frames * 100.0 / Max(Int64(1), Status.TotalFrames))]);
    Exit;
  end;
  FreeAndNil(FExport);
  LayoutExport.Visible := False;
  EditDuration.Visible := True;
  ButtonSave.Visible := True;
  LabelDuration.Text := Translate('Duration (seconds)');
  RefreshButtons;
  if Status.State = TAudioExportState.Failed then
    ShowRetroMessage(Self, Status.Error)
  else if (Status.State = TAudioExportState.Completed) and FExportTarget.StartsWith('content://') then
  begin
    var Input := FStorage.OpenRead(Status.Path);
    try
      var Output := FStorage.OpenWrite(FExportTarget);
      try
        Output.CopyFrom(Input, 0);
      finally
        Output.Free;
      end;
    finally
      Input.Free;
      FStorage.Delete(Status.Path);
    end;
  end;
end;

end.

