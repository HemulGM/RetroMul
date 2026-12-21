unit RM.Dialogs;

interface

uses
  System.SysUtils, System.Classes, System.Types, System.UITypes, FMX.Types,
  FMX.Controls, FMX.Forms, FMX.Layouts, FMX.Objects, FMX.StdCtrls,
  FMX.Controls.Presentation, FMX.Edit, FMX.ListBox, FMXInput, RM.ScreenScraper;

type
  TRetroDialogKind = (Information, Warning, Error, Confirmation, Loading, PlatformChoice, OpticalDriveChoice, HiddenGames);

  TRetroDialogChoice = (Accept, Alternative, Cancel);

  TRetroDialog = class(TFrame)
    RectangleBackdrop: TRectangle;
    PanelCard: TPanel;
    RectangleAccent: TRectangle;
    CircleBadge: TCircle;
    LabelBadge, LabelTitle, LabelMessage: TLabel;
    VertScrollBoxMessage: TVertScrollBox;
    LayoutPlatform: TLayout;
    LayoutHiddenGames, LayoutHiddenGameResults: TLayout;
    EditHiddenGameSearch: TEdit;
    ListBoxHiddenGames: TListBox;
    LabelHiddenGamesEmpty, LabelHiddenGameError: TLabel;
    LabelPlatform: TLabel;
    ComboBoxPlatform: TComboBox;
    ButtonClose, ButtonCancel, ButtonAccept, ButtonAlternative: TButton;
    ButtonCopyError: TButton;
    PathCopyErrorIcon: TPath;
  private
    FReady, FConfirmation, FLoading, FCustomActions, FArranging: Boolean;
    FBusyIndicator: TAniIndicator;
    FHiddenGames: TArray<THiddenLibraryGame>;
    FOnUnhideGame, FOnPlayHiddenGame: TProc<THiddenLibraryGame>;
    FOnResult: TProc<Boolean>;
    FOnAlternative: TProc;
    procedure HiddenGameSearchChange(Sender: TObject);
    procedure HiddenGameSelectionChange(Sender: TObject);
    procedure ClearHiddenGames;
    procedure MoveHiddenGameSelection(Delta: Integer);
    procedure RunHiddenGameAction(Play: Boolean);
    procedure PlatformChanged(Sender: TObject);
    procedure AcceptClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure AlternativeClick(Sender: TObject);
    procedure CopyErrorClick(Sender: TObject);
    procedure Arrange;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(const Text: string; Kind: TRetroDialogKind; const OnResult: TProc<Boolean>; const AcceptText: string = ''; const CancelText: string = ''; const AlternativeText: string = ''; const OnAlternative: TProc = nil);
    procedure ConfigurePlatforms(const Names: TArray<string>);
    procedure ConfigureHiddenGames(const Games: TArray<THiddenLibraryGame>; const OnUnhide, OnPlay: TProc<THiddenLibraryGame>);
    procedure FocusDefault;
    procedure HandleKey(var Key: Word; var KeyChar: WideChar);
    procedure HandleGamepad(Command: Integer);
  end;

// All dialogs are asynchronous and belong to the host form. Call on the UI thread.
procedure ShowRetroMessage(Owner: TComponent; const Text: string; Kind: TRetroDialogKind = TRetroDialogKind.Error; const AlternativeText: string = ''; const OnAlternative: TProc = nil);

// Core messages remain language-neutral on the worker. Translate their
// parameters on the UI thread, preserving filenames and side letters.
function TranslateCoreMessage(const Text: string): string;

procedure ShowRetroConfirmation(Owner: TComponent; const Text: string; const OnResult: TProc<Boolean>; const AcceptText: string = ''; const CancelText: string = ''; HighPriority: Boolean = False);

procedure CloseRetroConfirmation(Owner: TComponent);

procedure ShowRetroChoice(Owner: TComponent; const Text: string; const OnResult: TProc<TRetroDialogChoice>; const AcceptText, AlternativeText, CancelText: string);

procedure ShowRetroPlatformChoice(Owner: TComponent; const Text: string; const Platforms: TArray<string>; const OnResult: TProc<Integer>; const AcceptText: string = 'Continue'; const CancelText: string = 'Cancel launch');

procedure ShowRetroOpticalDriveChoice(Owner: TComponent; const Drives: TArray<string>; const OnResult: TProc<Integer>);

procedure ShowRetroHiddenGames(Owner: TComponent; const Games: TArray<THiddenLibraryGame>; const OnUnhide: TProc<THiddenLibraryGame>; const OnPlay: TProc<THiddenLibraryGame> = nil);

procedure ShowRetroLoading(Owner: TComponent; const Text: string; const OnCancel: TProc);

procedure CloseRetroLoading(Owner: TComponent);

procedure SetRetroDialogActivity(Owner: TCustomForm; OnActivity: TNotifyEvent);

function RetroDialogVisible(Owner: TCustomForm): Boolean;

function HandleRetroDialogKey(Owner: TCustomForm; var Key: Word; var KeyChar: WideChar): Boolean;

function PollRetroDialogInput(Owner: TCustomForm; Input: TInputManager; Active: Boolean = True): Boolean;

implementation

uses
  System.Math, System.StrUtils, System.Generics.Collections,
  System.Generics.Defaults, FMX.TextLayout, FMX.Graphics, FMX.Platform, RM.Icons,
  WinUI3.Form, RM.Styles, System.RegularExpressions, RM.LibraryNavigation,
  RM.Controls.Lifetime;

{$R *.fmx}

type
  TDialogRequest = class
    Requester: TComponent;
    Text: string;
    AcceptText, CancelText, AlternativeText: string;
    OnAlternative: TProc;
    Platforms: TArray<string>;
    PlatformIndices: TArray<Integer>;
    HiddenGames: TArray<THiddenLibraryGame>;
    OnUnhideGame, OnPlayHiddenGame: TProc<THiddenLibraryGame>;
    OnPlatform: TProc<Integer>;
    Kind: TRetroDialogKind;
    OnResult: TProc<Boolean>;
  end;

  TRetroDialogHost = class(TComponent)
  private
    FForm: TCustomForm;
    FDialog: TRetroDialog;
    FNavigation: TLibraryNavigation;
    FQueue: TObjectList<TDialogRequest>;
    FActive: TDialogRequest;
    FBlocked: TList<TControl>;
    FPreviousFocus: TControl;
    FCompleting, FModal: Boolean;
    FOnActivity: TNotifyEvent;
    procedure BeginModal;
    procedure EndModal;
    procedure ShowNext;
    procedure RemoveRequests(Requester: TComponent; Kind: TRetroDialogKind);
    procedure Complete(Confirmed: Boolean; InvokeCallback: Boolean = True; Alternative: Boolean = False);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Enqueue(Requester: TComponent; const Text: string; Kind: TRetroDialogKind; const OnResult: TProc<Boolean>; const AcceptText: string = ''; const CancelText: string = ''; const AlternativeText: string = ''; const OnAlternative: TProc = nil; const Platforms: TArray<string> = nil; const OnPlatform: TProc<Integer> = nil; HighPriority: Boolean = False);
  end;

function FindHost(Form: TCustomForm; CreateIfMissing: Boolean): TRetroDialogHost;
begin
  Result := nil;
  if (Form = nil) or (csDestroying in Form.ComponentState) then
    Exit;

  for var i := 0 to Form.ComponentCount - 1 do
    if Form.Components[i] is TRetroDialogHost then
      Exit(TRetroDialogHost(Form.Components[i]));

  if CreateIfMissing then
    Result := TRetroDialogHost.Create(Form);
end;

function OwnerForm(Owner: TComponent): TCustomForm;
begin
  while Owner <> nil do
  begin
    if Owner is TCustomForm then
      Exit(TCustomForm(Owner));

    if (Owner is TControl) and (TControl(Owner).Root <> nil) and (TControl(Owner).Root.GetObject is TCustomForm) then
      Exit(TCustomForm(TControl(Owner).Root.GetObject));

    Owner := Owner.Owner;
  end;
  Result := nil;
  if Application.MainForm is TCustomForm then
    Result := TCustomForm(Application.MainForm);
end;

// Match only complete dictionary templates. Substitutions are already formatted by
// the core: keep their text verbatim (Unicode paths, hex addresses, large numbers).
function TryTranslateCoreFormat(const Text, Key: string; out Value: string): Boolean;
const
  TokenPattern = '%(?:(\d+):)?[-]?[0-9]*(?:\.[0-9]+)?[sSdDuUxX]|%%';
begin
  Result := False;
  var Tokens := TRegEx.Matches(Key, TokenPattern);
  if Tokens.Count = 0 then
    Exit;
  var Pattern := '\A';
  var Position := 0;
  var Count := 0;
  for var Token in Tokens do
  begin
    Pattern := Pattern + TRegEx.Escape(Key.Substring(Position, Token.Index - 1 - Position));
    if Token.Value = '%%' then
      Pattern := Pattern + '%'
    else
    begin
      Inc(Count);
      case UpCase(Token.Value[Length(Token.Value)]) of
        'D', 'U':
          Pattern := Pattern + '( *[+-]?[0-9]+)';
        'X':
          Pattern := Pattern + '( *[0-9A-Fa-f]+)';
      else
        Pattern := Pattern + '([^\r\n]*)';
      end;
    end;
    Position := Token.Index - 1 + Token.Length;
  end;
  if Count = 0 then
    Exit;
  Pattern := Pattern + TRegEx.Escape(Key.Substring(Position)) + '\z';
  var Match := TRegEx.Match(Text, Pattern);
  if not Match.Success then
    Exit;

  var Arguments := TDictionary<Integer, string>.Create;
  var Used := TDictionary<Integer, Boolean>.Create;
  try
    var Index := 0;
    var Group := 1;
    for var Token in Tokens do
      if Token.Value <> '%%' then
      begin
        if (Token.Groups.Count > 1) and Token.Groups[1].Success then
          if not TryStrToInt(Token.Groups[1].Value, Index) then
            Exit;
        var Argument := Match.Groups[Group].Value;
        var Previous: string;
        if Arguments.TryGetValue(Index, Previous) and (Previous <> Argument) then
          Exit;
        Arguments.AddOrSetValue(Index, Argument);
        Inc(Index);
        Inc(Group);
      end;

    var Localized := FormStyles.TranslateKey(Key);
    Value := '';
    Position := 0;
    Index := 0;
    for var Token in TRegEx.Matches(Localized, TokenPattern) do
    begin
      Value := Value + Localized.Substring(Position, Token.Index - 1 - Position);
      if Token.Value = '%%' then
        Value := Value + '%'
      else
      begin
        if (Token.Groups.Count > 1) and Token.Groups[1].Success then
          if not TryStrToInt(Token.Groups[1].Value, Index) then
            Exit;
        var Argument: string;
        if not Arguments.TryGetValue(Index, Argument) then
          Exit;
        Used.AddOrSetValue(Index, True);
        Value := Value + Argument;
        Inc(Index);
      end;
      Position := Token.Index - 1 + Token.Length;
    end;
    Value := Value + Localized.Substring(Position);
    // A malformed custom translation must not silently drop error details.
    Result := Used.Count = Arguments.Count;
  finally
    Used.Free;
    Arguments.Free;
  end;
end;

function TranslateCoreMessage(const Text: string): string;
begin
  if FormStyles <> nil then
    Result := FormStyles.TranslateKey(Text)
  else
    Result := Translate(Text);
  if (Result <> Text) or (Text = '') then
    Exit;
  if FormStyles <> nil then
    for var Key in FormStyles.Lang.Original do
      if Key.Contains('%') and TryTranslateCoreFormat(Text, Key, Result) then
        Exit;

  // These prefixes wrap another error, rather than a filename or other data.
  for var Prefix in TArray<string>.Create('Uncaught ', 'Unable to open game: ', 'Autosave failed: ', 'Input error: ', 'Snapshot: ', 'CPS audio: ', 'CPS save: ', 'System 16 audio: ', 'System 16 save: ', 'System 32 audio: ', 'System 32 save: ', 'Atomiswave audio: ', 'Atomiswave save: ', 'NAOMI audio: ', 'NAOMI save: ', 'N64 save: ', 'PS1 audio: ', 'PS1 save: ', 'Dreamcast audio: ', 'Dreamcast save: ', 'NDS raster: ', 'A7800: ', 'ATARI800: ', 'ATARI800 audio: ', 'JAGUAR: ', 'A7800 audio: ', 'JAGUAR audio: ', 'Jaguar EEPROM: ', 'BK: ', 'BK floppy save: ') do
    if Text.StartsWith(Prefix) then
      Exit(Translate(Prefix) + TranslateCoreMessage(Text.Substring(Prefix.Length)));

  // Workers may preserve the exception class before the actual message.
  var ExceptionText := TRegEx.Match(Text, '\A(E[A-Za-z][A-Za-z0-9_.]*): ([\s\S]+)\z');
  if ExceptionText.Success then
    Exit(ExceptionText.Groups[1].Value + ': ' + TranslateCoreMessage(ExceptionText.Groups[2].Value));

  // Preserve the Java exception class and stack frames; translate the reason at
  // the presentation boundary, without changing messages seen by MIDlet code.
  var JavaException := TRegEx.Match(Text, '\A([A-Za-z_$][A-Za-z0-9_$/]*/[A-Za-z0-9_$]+): ([\s\S]+)\z');
  if JavaException.Success then
    Exit(JavaException.Groups[1].Value + ': ' + TranslateCoreMessage(JavaException.Groups[2].Value));

  var BreakAt := Text.IndexOf(#10);
  if BreakAt >= 0 then
  begin
    var LineEnd := BreakAt;
    if (LineEnd > 0) and (Text[LineEnd] = #13) then
      Dec(LineEnd);
    Exit(TranslateCoreMessage(Text.Substring(0, LineEnd)) +
      Text.Substring(LineEnd, BreakAt + 1 - LineEnd) + TranslateCoreMessage(Text.Substring(BreakAt + 1)));
  end;
  Result := Text;
end;

procedure ShowRetroMessage(Owner: TComponent; const Text: string; Kind: TRetroDialogKind; const AlternativeText: string; const OnAlternative: TProc);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, TranslateCoreMessage(Text), Kind, nil, '', '', AlternativeText, OnAlternative);
end;

procedure ShowRetroConfirmation(Owner: TComponent; const Text: string; const OnResult: TProc<Boolean>; const AcceptText, CancelText: string; HighPriority: Boolean);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, Text, TRetroDialogKind.Confirmation, OnResult, AcceptText, CancelText,
      '', nil, nil, nil, HighPriority);
end;

procedure CloseRetroConfirmation(Owner: TComponent);
begin
  var Host := FindHost(OwnerForm(Owner), False);
  if Host <> nil then
    Host.RemoveRequests(Owner, TRetroDialogKind.Confirmation);
end;

procedure ShowRetroChoice(Owner: TComponent; const Text: string; const OnResult: TProc<TRetroDialogChoice>; const AcceptText, AlternativeText, CancelText: string);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, Text, TRetroDialogKind.Confirmation,
      procedure(Confirmed: Boolean)
      begin
        if not Assigned(OnResult) then
          Exit;
        if Confirmed then
          OnResult(TRetroDialogChoice.Accept)
        else
          OnResult(TRetroDialogChoice.Cancel);
      end, AcceptText, CancelText, AlternativeText,
      procedure
      begin
        if Assigned(OnResult) then
          OnResult(TRetroDialogChoice.Alternative);
      end);
end;

procedure SetRetroDialogActivity(Owner: TCustomForm; OnActivity: TNotifyEvent);
begin
  var Host := FindHost(Owner, True);
  if Host <> nil then
    Host.FOnActivity := OnActivity;
end;

procedure ShowRetroPlatformChoice(Owner: TComponent; const Text: string; const Platforms: TArray<string>; const OnResult: TProc<Integer>; const AcceptText, CancelText: string);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, Text, TRetroDialogKind.PlatformChoice, nil,
      AcceptText, CancelText, '', nil, Platforms, OnResult);
end;

procedure ShowRetroOpticalDriveChoice(Owner: TComponent; const Drives: TArray<string>; const OnResult: TProc<Integer>);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, Translate('Select the drive containing the game disc.'), TRetroDialogKind.OpticalDriveChoice,
      nil, 'Continue', 'Cancel', '', nil, Drives, OnResult);
end;

procedure ShowRetroHiddenGames(Owner: TComponent; const Games: TArray<THiddenLibraryGame>; const OnUnhide, OnPlay: TProc<THiddenLibraryGame>);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host = nil then
    Exit;
  var Request := TDialogRequest.Create;
  Request.Requester := Owner;
  Request.Kind := TRetroDialogKind.HiddenGames;
  Request.AcceptText := 'Unhide';
  Request.CancelText := 'Close';
  if Assigned(OnPlay) then
    Request.AlternativeText := 'Play';
  Request.HiddenGames := Copy(Games);
  Request.OnUnhideGame := OnUnhide;
  Request.OnPlayHiddenGame := OnPlay;
  if Owner <> nil then
    Owner.FreeNotification(Host);
  Host.FQueue.Add(Request);
  Host.ShowNext;
end;

procedure ShowRetroLoading(Owner: TComponent; const Text: string; const OnCancel: TProc);
begin
  var Host := FindHost(OwnerForm(Owner), True);
  if Host <> nil then
    Host.Enqueue(Owner, Text, TRetroDialogKind.Loading,
      procedure(Confirmed: Boolean)
      begin
        if Assigned(OnCancel) then
          OnCancel();
      end);
end;

procedure CloseRetroLoading(Owner: TComponent);
begin
  var Host := FindHost(OwnerForm(Owner), False);
  if Host <> nil then
    Host.RemoveRequests(Owner, TRetroDialogKind.Loading);
end;

function RetroDialogVisible(Owner: TCustomForm): Boolean;
begin
  var Host := FindHost(Owner, False);
  Result := (Host <> nil) and Host.FModal;
end;

function HandleRetroDialogKey(Owner: TCustomForm; var Key: Word; var KeyChar: WideChar): Boolean;
begin
  var Host := FindHost(Owner, False);
  Result := (Host <> nil) and (Host.FActive <> nil);
  if Result then
  begin
    if Owner is TWinUIForm then
      TWinUIForm(Owner).FocusMode := True;
    Host.FDialog.HandleKey(Key, KeyChar);
  end;
end;

function PollRetroDialogInput(Owner: TCustomForm; Input: TInputManager; Active: Boolean): Boolean;
begin
  var Host := FindHost(Owner, False);
  Result := (Host <> nil) and (Host.FActive <> nil);
  if not Result then
    Exit;
  if not Active or (Input = nil) then
  begin
    Host.FNavigation.Reset;
    Exit;
  end;
  var Command := Host.FNavigation.Poll(Input.Devices, Input.Values, TThread.GetTickCount64);
  if Command >= 0 then
  begin
    if Owner is TWinUIForm then
      TWinUIForm(Owner).FocusMode := True;
    Host.FDialog.HandleGamepad(Command);
  end;
end;

constructor TRetroDialog.Create(AOwner: TComponent);
begin
  inherited;
  Visible := False;
  ButtonAccept.OnClick := AcceptClick;
  ButtonCancel.OnClick := CancelClick;
  ButtonAlternative.OnClick := AlternativeClick;
  ButtonClose.OnClick := CancelClick;
  ButtonCopyError.OnClick := CopyErrorClick;
  LabelMessage.PrefixStyle := TPrefixStyle.NoPrefix;
  AddButtonIcon(ButtonClose, IconClose, 16);

  FBusyIndicator := TAniIndicator.Create(Self);
  FBusyIndicator.Name := 'LoadingIndicator';
  FBusyIndicator.Parent := CircleBadge;
  FBusyIndicator.Align := TAlignLayout.Client;
  FBusyIndicator.HitTest := False;
  FBusyIndicator.Visible := False;
  FBusyIndicator.Margins.Rect := RectF(-6, -6, 0, 0);

  FReady := True;
end;

procedure TRetroDialog.Configure(const Text: string; Kind: TRetroDialogKind; const OnResult: TProc<Boolean>; const AcceptText, CancelText, AlternativeText: string; const OnAlternative: TProc);
const
  Titles: array[TRetroDialogKind] of string = ('Information', 'Warning', 'Error', 'Confirmation', 'Loading...',
    'Choose target platform', 'Open optical disc', 'Hidden games');
  Symbols: array[TRetroDialogKind] of string = ('i', '!', '!', '?', '', '?', '?', '');
begin
  FOnResult := OnResult;
  FOnAlternative := OnAlternative;
  LayoutPlatform.Visible := Kind in [TRetroDialogKind.PlatformChoice, TRetroDialogKind.OpticalDriveChoice];
  if LayoutHiddenGames.Visible then
    ClearHiddenGames;
  LayoutHiddenGames.Visible := Kind = TRetroDialogKind.HiddenGames;
  VertScrollBoxMessage.Visible := not LayoutHiddenGames.Visible;
  CircleBadge.Visible := not LayoutHiddenGames.Visible;
  FConfirmation := (Kind = TRetroDialogKind.Confirmation) or LayoutPlatform.Visible or LayoutHiddenGames.Visible;
  ComboBoxPlatform.Items.Clear;
  ComboBoxPlatform.ItemIndex := -1;
  ComboBoxPlatform.OnChange := PlatformChanged;
  LabelPlatform.Text := Translate('Target platform');
  if Kind = TRetroDialogKind.OpticalDriveChoice then
    LabelPlatform.Text := Translate('Optical drive');
  ButtonAccept.Enabled := not LayoutPlatform.Visible;
  FLoading := Kind = TRetroDialogKind.Loading;
  FCustomActions := (AcceptText <> '') or (CancelText <> '');
  FBusyIndicator.Visible := FLoading;
  FBusyIndicator.Enabled := FLoading;
  LabelBadge.Visible := not FLoading;
  ButtonAccept.Visible := not FLoading;
  LabelTitle.Text := Translate(Titles[Kind]);
  LabelBadge.Text := Symbols[Kind];
  LabelMessage.Text := Text;
  ButtonCopyError.Visible := Kind = TRetroDialogKind.Error;
  ButtonCopyError.Hint := Translate('Copy');
  var Clipboard: IFMXClipboardService;
  ButtonCopyError.Enabled := TPlatformServices.Current.SupportsPlatformService(IFMXClipboardService, Clipboard);
  ButtonClose.Hint := Translate('Close');
  ButtonCancel.Text := Translate('Cancel');
  if FConfirmation then
    ButtonAccept.Text := Translate('Confirm')
  else
    ButtonAccept.Text := Translate('OK');
  if AcceptText <> '' then
    ButtonAccept.Text := Translate(AcceptText);
  if CancelText <> '' then
    ButtonCancel.Text := Translate(CancelText);
  ButtonAlternative.Visible := AlternativeText <> '';
  ButtonAlternative.Enabled := True;
  ButtonAlternative.Text := Translate(AlternativeText);
  ButtonAlternative.TextSettings.WordWrap := True;
  ButtonAccept.TextSettings.WordWrap := FCustomActions;
  ButtonCancel.TextSettings.WordWrap := FCustomActions;
  ButtonCancel.Visible := FConfirmation or FLoading;
  VertScrollBoxMessage.ViewportPosition := TPointF.Zero;
  Arrange;
end;

procedure TRetroDialog.ConfigurePlatforms(const Names: TArray<string>);
begin
  for var Name in Names do
    ComboBoxPlatform.Items.Add(Name);
  ComboBoxPlatform.ItemIndex := -1;
  ButtonAccept.Enabled := False;
  Arrange;
end;

procedure TRetroDialog.ConfigureHiddenGames(const Games: TArray<THiddenLibraryGame>; const OnUnhide, OnPlay: TProc<THiddenLibraryGame>);
begin
  FHiddenGames := Games;
  FOnUnhideGame := OnUnhide;
  FOnPlayHiddenGame := OnPlay;
  EditHiddenGameSearch.Text := '';
  EditHiddenGameSearch.TextPrompt := Translate('Search games');
  ListBoxHiddenGames.BeginUpdate;
  try
    for var I := 0 to High(Games) do
      if Games[I].Location <> '' then
      begin
        var Item := TListBoxItem.Create(ListBoxHiddenGames);
        Item.Text := Games[I].Title + ' · ' + Games[I].PlatformName;
        Item.Hint := Item.Text;
        Item.ShowHint := True;
        Item.Tag := I;
        Item.Parent := ListBoxHiddenGames;
      end;
  finally
    ListBoxHiddenGames.EndUpdate;
  end;
  ListBoxHiddenGames.OnChange := HiddenGameSelectionChange;
  EditHiddenGameSearch.OnChangeTracking := HiddenGameSearchChange;
  HiddenGameSearchChange(EditHiddenGameSearch);
end;

procedure TRetroDialog.ClearHiddenGames;
begin
  EditHiddenGameSearch.OnChangeTracking := nil;
  ListBoxHiddenGames.OnChange := nil;
  ListBoxHiddenGames.ItemDown := nil;
  ListBoxHiddenGames.FilterPredicate := nil;
  ListBoxHiddenGames.BeginUpdate;
  try
    while ListBoxHiddenGames.Count > 0 do
      RetireControl(ListBoxHiddenGames.ListItems[ListBoxHiddenGames.Count - 1]);
  finally
    ListBoxHiddenGames.EndUpdate;
  end;
  FOnUnhideGame := nil;
  FOnPlayHiddenGame := nil;
  FHiddenGames := nil;
end;

procedure TRetroDialog.HiddenGameSearchChange(Sender: TObject);
begin
  LabelHiddenGameError.Visible := False;
  var Query := EditHiddenGameSearch.Text.Trim;
  if Query = '' then
    ListBoxHiddenGames.FilterPredicate := nil
  else
    ListBoxHiddenGames.FilterPredicate :=
      function(Text: string): Boolean
      begin
        Result := ContainsText(Text, Query);
      end;
  ListBoxHiddenGames.ItemIndex := -1;
  ListBoxHiddenGames.ViewportPosition := TPointF.Zero;
  HiddenGameSelectionChange(ListBoxHiddenGames);
end;

procedure TRetroDialog.HiddenGameSelectionChange(Sender: TObject);
begin
  var HasSelection := ListBoxHiddenGames.Selected <> nil;
  ButtonAccept.Enabled := HasSelection and Assigned(FOnUnhideGame);
  ButtonAlternative.Enabled := HasSelection and Assigned(FOnPlayHiddenGame);
  LabelHiddenGamesEmpty.Visible := ListBoxHiddenGames.Count = 0;
  if LabelHiddenGamesEmpty.Visible then
    if EditHiddenGameSearch.Text.Trim = '' then
      LabelHiddenGamesEmpty.Text := Translate('No hidden games')
    else
      LabelHiddenGamesEmpty.Text := Translate('No matching hidden games');
end;

procedure TRetroDialog.MoveHiddenGameSelection(Delta: Integer);
begin
  if ListBoxHiddenGames.Count = 0 then
    Exit;
  ListBoxHiddenGames.ItemIndex := EnsureRange(ListBoxHiddenGames.ItemIndex + Delta, 0,
    ListBoxHiddenGames.Count - 1);
  ListBoxHiddenGames.ScrollToItem(ListBoxHiddenGames.Selected);
end;

procedure TRetroDialog.RunHiddenGameAction(Play: Boolean);
begin
  var Item := ListBoxHiddenGames.Selected;
  if Item = nil then
    Exit;
  var Index := Item.Tag;
  var Game := FHiddenGames[Index];
  LabelHiddenGameError.Visible := False;
  try
    if Play then
    begin
      if not Assigned(FOnPlayHiddenGame) then
        Exit;
      FOnPlayHiddenGame(Game);
      CancelClick(Self);
    end
    else
    begin
      if not Assigned(FOnUnhideGame) then
        Exit;
      FOnUnhideGame(Game);
      // The request shares this snapshot and can be resumed after a priority dialog.
      FHiddenGames[Index] := Default(THiddenLibraryGame);
      ListBoxHiddenGames.ItemIndex := -1;
      if ListBoxHiddenGames.ItemDown = Item then
        ListBoxHiddenGames.ItemDown := nil;
      RetireControl(Item);
      HiddenGameSelectionChange(ListBoxHiddenGames);
      if ListBoxHiddenGames.Count > 0 then
        ListBoxHiddenGames.SetFocus
      else
        EditHiddenGameSearch.SetFocus;
    end;
  except
    on E: Exception do
    begin
      if Play then
        LabelHiddenGameError.Text := Translate('Unable to open game: ') + TranslateCoreMessage(E.Message)
      else
        LabelHiddenGameError.Text := Translate('Unable to unhide the game: ') + TranslateCoreMessage(E.Message);
      LabelHiddenGameError.Hint := LabelHiddenGameError.Text;
      LabelHiddenGameError.ShowHint := True;
      LabelHiddenGameError.Visible := True;
    end;
  end;
end;

procedure TRetroDialog.PlatformChanged(Sender: TObject);
begin
  ButtonAccept.Enabled := not LayoutPlatform.Visible or (ComboBoxPlatform.ItemIndex >= 0);
end;

procedure TRetroDialog.CopyErrorClick(Sender: TObject);
begin
  var Clipboard: IFMXClipboardService;
  if TPlatformServices.Current.SupportsPlatformService(IFMXClipboardService, Clipboard) then
    Clipboard.SetClipboard(LabelMessage.Text);
end;

procedure TRetroDialog.FocusDefault;
begin
  if LayoutHiddenGames.Visible then
  begin
    if ListBoxHiddenGames.Count > 0 then
      ListBoxHiddenGames.SetFocus
    else
      ButtonCancel.SetFocus;
    Exit;
  end;
  if LayoutPlatform.Visible then
  begin
    ComboBoxPlatform.SetFocus;
    Exit;
  end;
  if FConfirmation or FLoading then
    ButtonCancel.SetFocus
  else
    ButtonAccept.SetFocus;
end;

procedure TRetroDialog.AcceptClick(Sender: TObject);
begin
  if not ButtonAccept.Enabled then
    Exit;
  if LayoutHiddenGames.Visible then
  begin
    RunHiddenGameAction(False);
    Exit;
  end;
  var Callback := FOnResult;
  if Assigned(Callback) then
    Callback(True);
end;

procedure TRetroDialog.CancelClick(Sender: TObject);
begin
  var Callback := FOnResult;
  if Assigned(Callback) then
    Callback(False);
end;

procedure TRetroDialog.AlternativeClick(Sender: TObject);
begin
  if LayoutHiddenGames.Visible then
  begin
    RunHiddenGameAction(True);
    Exit;
  end;
  var Callback := FOnAlternative;
  if Assigned(Callback) then
    Callback();
end;

procedure TRetroDialog.HandleKey(var Key: Word; var KeyChar: WideChar);
begin
  if (Key = vkEscape) {$IFDEF ANDROID} or (Key = vkHardwareBack){$ENDIF} then
    CancelClick(Self)
  else if (Key in [vkLeft, vkRight, vkUp, vkDown]) and not EditHiddenGameSearch.IsFocused then
  begin
    case Key of
      vkLeft: HandleGamepad(0);
      vkRight: HandleGamepad(1);
      vkUp: HandleGamepad(10);
      vkDown: HandleGamepad(11);
    end;
  end
  else if LayoutHiddenGames.Visible then
  begin
    if Key = vkReturn then
    begin
      if ButtonAccept.IsFocused then
        AcceptClick(Self)
      else if ButtonAlternative.IsFocused then
        AlternativeClick(Self)
      else if ButtonCancel.IsFocused or ButtonClose.IsFocused then
        CancelClick(Self)
      else if EditHiddenGameSearch.IsFocused and (ListBoxHiddenGames.Count > 0) then
      begin
        ListBoxHiddenGames.SetFocus;
        MoveHiddenGameSelection(1);
      end;
    end
    else if EditHiddenGameSearch.IsFocused or ListBoxHiddenGames.IsFocused then
      Exit;
  end
  else if LayoutPlatform.Visible and ComboBoxPlatform.IsFocused and
    (Key in [vkUp, vkDown, vkHome, vkEnd]) then
  begin
    case Key of
      vkUp:
        ComboBoxPlatform.ItemIndex := Max(0, ComboBoxPlatform.ItemIndex - 1);
      vkDown:
        ComboBoxPlatform.ItemIndex := Min(ComboBoxPlatform.Count - 1, ComboBoxPlatform.ItemIndex + 1);
      vkHome:
        ComboBoxPlatform.ItemIndex := 0;
      vkEnd:
        ComboBoxPlatform.ItemIndex := ComboBoxPlatform.Count - 1;
    end;
  end
  else if (Key = vkReturn) and LayoutPlatform.Visible then
  begin
    if ButtonCancel.IsFocused or ButtonClose.IsFocused then
      CancelClick(Self)
    else
      AcceptClick(Self);
  end
  else if Key = vkReturn then
  begin
    if ButtonCopyError.Visible and ButtonCopyError.IsFocused then
      CopyErrorClick(Self)
    else if ButtonAlternative.Visible and ButtonAlternative.IsFocused then
      AlternativeClick(Self)
    else if FLoading or (FConfirmation and not ButtonAccept.IsFocused) or ButtonClose.IsFocused then
      CancelClick(Self)
    else
      AcceptClick(Self);
  end;

  // Tab is handled by FMX; the rest must never reach game shortcuts.
  if Key <> vkTab then
  begin
    Key := 0;
    KeyChar := #0;
  end;
end;

procedure TRetroDialog.HandleGamepad(Command: Integer);

  procedure ScrollMessage(Direction: Integer);
  begin
    VertScrollBoxMessage.ViewportPosition := PointF(0, Max(0,
        VertScrollBoxMessage.ViewportPosition.Y + Direction * VertScrollBoxMessage.Height * 0.7));
  end;

begin
  if Command = 3 then
  begin
    CancelClick(Self);
    Exit;
  end;
  if Command in [2, 8] then
  begin
    var Key: Word := vkReturn;
    var Ch: WideChar := #0;
    HandleKey(Key, Ch);
    Exit;
  end;
  if Command in [6, 7] then
  begin
    var Direction := IfThen(Command = 6, -1, 1);
    if LayoutHiddenGames.Visible then
    begin
      if ListBoxHiddenGames.Count > 0 then
      begin
        ListBoxHiddenGames.SetFocus;
        MoveHiddenGameSelection(Direction * Max(1, Trunc(ListBoxHiddenGames.Height / ListBoxHiddenGames.ItemHeight) - 1));
      end;
    end
    else
      ScrollMessage(Direction);
    Exit;
  end;
  if not (Command in [0, 1, 10, 11]) then
    Exit;
  var Delta := IfThen(Command in [0, 10], -1, 1);
  if LayoutPlatform.Visible and ComboBoxPlatform.IsFocused and (Command in [10, 11]) then
  begin
    ComboBoxPlatform.ItemIndex := EnsureRange(ComboBoxPlatform.ItemIndex + Delta, 0, ComboBoxPlatform.Count - 1);
    Exit;
  end;
  var Controls: TArray<TControl> := nil;
  if LayoutHiddenGames.Visible and (ListBoxHiddenGames.Count > 0) then
  begin
    if ListBoxHiddenGames.IsFocused and (Command in [10, 11]) then
    begin
      MoveHiddenGameSelection(Delta);
      Exit;
    end;
    Controls := [ListBoxHiddenGames];
  end;
  if LayoutPlatform.Visible and ComboBoxPlatform.Enabled then
    Controls := Controls + [ComboBoxPlatform];
  for var Button in [ButtonAccept, ButtonAlternative, ButtonCancel, ButtonCopyError] do
    if Button.Visible and Button.Enabled then
      Controls := Controls + [Button];
  if Length(Controls) = 0 then
    Exit;
  if (Length(Controls) = 1) and (Command in [10, 11]) then
  begin
    ScrollMessage(Delta);
    Exit;
  end;
  var Index := -1;
  for var I := 0 to High(Controls) do
    if Controls[I].IsFocused then
      Index := I;
  if Index < 0 then
    Index := 0
  else
    Index := (Index + Delta + Length(Controls)) mod Length(Controls);
  if Controls[Index].CanFocus then
    Controls[Index].SetFocus;
end;

procedure TRetroDialog.Resize;
begin
  inherited;
  if FReady and not (csLoading in ComponentState) then
    Arrange;
end;

procedure TRetroDialog.Arrange;
begin
  if FArranging then
    Exit;
  FArranging := True;
  try
    var W := Max(1, Min(560, Width - 32));
    var Padding := Min(24, Max(8, W / 12));
    var TextWidth := Max(1, W - Padding * 2 - 16);
    var TextHeight: Single;

    var Layout := TTextLayoutManager.DefaultTextLayout.Create;
    try
      Layout.BeginUpdate;
      Layout.Font.Assign(LabelMessage.TextSettings.Font);
      Layout.MaxSize := TPointF.Create(TextWidth, 100000);
      Layout.WordWrap := True;
      Layout.Text := LabelMessage.Text;
      Layout.EndUpdate;
      TextHeight := Max(24, Ceil(Layout.TextHeight) + 8);
    finally
      Layout.Free;
    end;

    var ActionHeight: Single := 42;
    if FCustomActions then
      ActionHeight := 56;
    var TwoActions := ButtonAlternative.Visible and not ButtonCancel.Visible;
    var Stacked := ButtonAlternative.Visible and not TwoActions and (W < 480) and not LayoutHiddenGames.Visible;
    if Stacked then
      ActionHeight := 160;
    var HeaderHeight: Single := 44;
    LabelTitle.TextSettings.WordWrap := LayoutPlatform.Visible and (W < 480);
    if LabelTitle.TextSettings.WordWrap then
    begin
      HeaderHeight := 64;
      LabelTitle.TextSettings.Font.Size := 18;
    end
    else
      LabelTitle.TextSettings.Font.Size := 21;
    TControl(LabelTitle.Parent).Height := HeaderHeight;
    var FixedHeight := Padding * 2 + HeaderHeight + 16 + 16 + ActionHeight;
    var ContentHeight := TextHeight;
    if LayoutHiddenGames.Visible then
      ContentHeight := 360
    else if LayoutPlatform.Visible then
      ContentHeight := ContentHeight + LayoutPlatform.Height;
    var BodyHeight := Min(ContentHeight, Max(0, Height - 32 - FixedHeight));
    var H := FixedHeight + BodyHeight;
    // Center alignment places the card; its rows own all child geometry.
    PanelCard.BeginUpdate;
    try
      PanelCard.Width := W;
      PanelCard.Height := H;
      PanelCard.Padding.Rect := TRectF.Create(Padding, Padding, Padding, Padding);
      VertScrollBoxMessage.Height := BodyHeight;
      LabelMessage.Height := TextHeight;
      var ButtonWidth := Min(148, W - Padding * 2);
      if FConfirmation then
        if FCustomActions then
          if ButtonAlternative.Visible then
            ButtonWidth := Max(1, (W - Padding * 2 - 24) / 3)
          else
            ButtonWidth := Max(1, (W - Padding * 2 - 12) / 2)
        else
          ButtonWidth := Min(ButtonWidth, (W - Padding * 2 - 12) / 2);
      if TwoActions then
        ButtonWidth := Max(1, Min(ButtonWidth, (W - Padding * 2 - 12) / 2));
      var Actions := TControl(ButtonAccept.Parent);
      Actions.BeginUpdate;
      try
        Actions.Height := ActionHeight;
        ButtonAccept.Height := ActionHeight;
        ButtonCancel.Height := ActionHeight;
        ButtonAccept.Width := ButtonWidth;
        ButtonCancel.Width := ButtonWidth;
        var Buttons: TArray<TButton> := [ButtonAccept, ButtonAlternative, ButtonCancel];
        if TwoActions then
          Buttons := [ButtonAlternative, ButtonAccept];
        for var I := 0 to High(Buttons) do
        begin
          var Button := Buttons[I];
          Button.Margins.Left := 0;
          Button.Margins.Top := 0;
          Button.Margins.Bottom := 0;
          if Stacked then
          begin
            Button.Align := TAlignLayout.Top;
            Button.Position.Y := I * 56;
            Button.Height := 48;
            Button.Margins.Right := 0;
            if I < High(Buttons) then
              Button.Margins.Bottom := 8;
          end
          else
          begin
            Button.Align := TAlignLayout.Right;
            Button.Position.X := I * 200;
            Button.Width := ButtonWidth;
            Button.Height := ActionHeight;
            // Right-aligned controls are ordered from cancel back to accept.
            // Reserve space after the left/middle actions, never at the outer edge.
            if ((Button <> ButtonCancel) and ButtonCancel.Visible) or
              (TwoActions and (Button = ButtonAlternative)) then
              Button.Margins.Right := 12
            else
              Button.Margins.Right := 0;
          end;
        end;
      finally
        Actions.EndUpdate;
      end;
    finally
      PanelCard.EndUpdate;
    end;
    // TVertScrollBox can retain the previous content width after shrinking.
    VertScrollBoxMessage.Content.BeginUpdate;
    try
      LabelMessage.Width := TextWidth;
      LayoutPlatform.Width := TextWidth;
      VertScrollBoxMessage.Content.Width := Max(1, W - Padding * 2);
    finally
      VertScrollBoxMessage.Content.EndUpdate;
    end;
    VertScrollBoxMessage.RealignContent;
  finally
    FArranging := False;
    // Centering moves the card while BeginUpdate suppresses invalidation of its
    // old bounds. Repaint the backdrop too, so no previous card pixels remain.
    Repaint;
  end;
end;

constructor TRetroDialogHost.Create(AOwner: TComponent);
begin
  inherited;
  FForm := AOwner as TCustomForm;
  FQueue := TObjectList<TDialogRequest>.Create;
  FNavigation := TLibraryNavigation.Create;
  FBlocked := TList<TControl>.Create;
  FDialog := TRetroDialog.Create(Self);
  FDialog.Parent := FForm;
  FDialog.Align := TAlignLayout.Contents;
end;

destructor TRetroDialogHost.Destroy;
begin
  FOnActivity := nil;
  FNavigation.Free;
  FDialog.Free;
  FActive.Free;
  FQueue.Free;
  FBlocked.Free;
  inherited;
end;

procedure TRetroDialogHost.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if Operation <> TOperation.opRemove then
    Exit;

  if AComponent = FDialog then
    FDialog := nil;
  if AComponent = FPreviousFocus then
    FPreviousFocus := nil;
  if (FBlocked <> nil) and (AComponent is TControl) then
    FBlocked.Remove(TControl(AComponent));
  if FQueue <> nil then
    for var i := FQueue.Count - 1 downto 0 do
      if FQueue[i].Requester = AComponent then
        FQueue.Delete(i);

  if (FActive <> nil) and (FActive.Requester = AComponent) and
    not (csDestroying in ComponentState) and not (csDestroying in FForm.ComponentState) then
    Complete(False, False);
end;

procedure TRetroDialogHost.BeginModal;
begin
  if FModal then
    Exit;

  FModal := True;
  if (FForm.Focused <> nil) and (FForm.Focused.GetObject is TControl) then
  begin
    FPreviousFocus := TControl(FForm.Focused.GetObject);
    FPreviousFocus.FreeNotification(Self);
  end;

  // Disable only controls that were enabled, preserving their original state.
  for var i := 0 to FForm.ChildrenCount - 1 do
    if (FForm.Children[i] is TControl) and (FForm.Children[i] <> FDialog) then
    begin
      var Control := TControl(FForm.Children[i]);
      if Control.Enabled then
      begin
        FBlocked.Add(Control);
        Control.FreeNotification(Self);
        Control.Enabled := False;
      end;
    end;

  if Assigned(FOnActivity) then
    FOnActivity(Self);
end;

procedure TRetroDialogHost.EndModal;
begin
  FModal := False;
  if FForm is TWinUIForm then
    TWinUIForm(FForm).FocusMode := False;
  FDialog.Visible := False;
  FDialog.FBusyIndicator.Enabled := False;
  if FDialog.LayoutHiddenGames.Visible then
  begin
    FDialog.ClearHiddenGames;
    FDialog.LayoutHiddenGames.Visible := False;
  end;
  for var Control in FBlocked do
    Control.Enabled := True;
  FBlocked.Clear;
  if (FPreviousFocus <> nil) and FPreviousFocus.CanFocus and FPreviousFocus.IsVisible and FPreviousFocus.Enabled then
    FPreviousFocus.SetFocus;
  FPreviousFocus := nil;
  if Assigned(FOnActivity) then
    FOnActivity(Self);
end;

procedure TRetroDialogHost.ShowNext;
begin
  if FCompleting or (FActive <> nil) or (csDestroying in FForm.ComponentState) then
    Exit;

  if FQueue.Count = 0 then
  begin
    if FModal then
      EndModal;
    Exit;
  end;

  FActive := FQueue.Extract(FQueue[0]);
  FNavigation.Reset;
  BeginModal;
  FDialog.Configure(FActive.Text, FActive.Kind,
    procedure(Confirmed: Boolean)
    begin
      Complete(Confirmed);
    end, FActive.AcceptText, FActive.CancelText, FActive.AlternativeText,
    procedure
    begin
      Complete(False, True, True);
    end);
  if FActive.Kind in [TRetroDialogKind.PlatformChoice, TRetroDialogKind.OpticalDriveChoice] then
    FDialog.ConfigurePlatforms(FActive.Platforms)
  else if FActive.Kind = TRetroDialogKind.HiddenGames then
    FDialog.ConfigureHiddenGames(FActive.HiddenGames, FActive.OnUnhideGame, FActive.OnPlayHiddenGame);
  FDialog.Visible := True;
  FDialog.BringToFront;
  FDialog.FocusDefault;
  if FForm is TWinUIForm then
    TWinUIForm(FForm).FocusMode := True;
end;

procedure TRetroDialogHost.Complete(Confirmed: Boolean; InvokeCallback, Alternative: Boolean);
begin
  if (FActive = nil) or FCompleting then
    Exit;

  var Callback := FActive.OnResult;
  var AlternativeCallback := FActive.OnAlternative;
  var PlatformCallback := FActive.OnPlatform;
  var PlatformIndex := -1;
  if Confirmed then
  begin
    PlatformIndex := FDialog.ComboBoxPlatform.ItemIndex;
    if (FActive.Kind = TRetroDialogKind.PlatformChoice) and (PlatformIndex >= 0) then
      PlatformIndex := FActive.PlatformIndices[PlatformIndex];
  end;
  FreeAndNil(FActive);
  FCompleting := True;
  try
    if InvokeCallback then
      if Assigned(PlatformCallback) then
        PlatformCallback(PlatformIndex)
      else if Alternative then
      begin
        if Assigned(AlternativeCallback) then
          AlternativeCallback();
      end
      else if Assigned(Callback) then
        Callback(Confirmed);
  finally
    FCompleting := False;
    ShowNext;
  end;
end;

procedure TRetroDialogHost.RemoveRequests(Requester: TComponent; Kind: TRetroDialogKind);
begin
  for var Index := FQueue.Count - 1 downto 0 do
    if (FQueue[Index].Requester = Requester) and (FQueue[Index].Kind = Kind) then
      FQueue.Delete(Index);
  if (FActive <> nil) and (FActive.Requester = Requester) and (FActive.Kind = Kind) then
    Complete(False, False);
end;

procedure TRetroDialogHost.Enqueue(Requester: TComponent; const Text: string; Kind: TRetroDialogKind; const OnResult: TProc<Boolean>; const AcceptText, CancelText, AlternativeText: string; const OnAlternative: TProc; const Platforms: TArray<string>; const OnPlatform: TProc<Integer>; HighPriority: Boolean);
begin
  if not Assigned(OnResult) and not Assigned(OnPlatform) then
  begin
    if (FActive <> nil) and (FActive.Text = Text) and (FActive.Kind = Kind) and
      (FActive.AlternativeText = AlternativeText) then
      Exit;

    for var Queued in FQueue do
      if (Queued.Text = Text) and (Queued.Kind = Kind) and
        (Queued.AlternativeText = AlternativeText) then
        Exit;
  end;

  var Request := TDialogRequest.Create;
  Request.Requester := Requester;
  Request.Text := Text;
  Request.Kind := Kind;
  Request.OnResult := OnResult;
  Request.AcceptText := AcceptText;
  Request.CancelText := CancelText;
  Request.AlternativeText := AlternativeText;
  Request.OnAlternative := OnAlternative;
  Request.Platforms := Copy(Platforms);
  if Kind = TRetroDialogKind.PlatformChoice then
  begin
    // Keep callbacks indexed by the caller's original array, including duplicate captions.
    SetLength(Request.PlatformIndices, Length(Platforms));
    for var I := 0 to High(Platforms) do
      Request.PlatformIndices[I] := I;
    TArray.Sort<Integer>(Request.PlatformIndices, TComparer<Integer>.Construct(
      function(const Left, Right: Integer): Integer
      begin
        Result := CompareText(Platforms[Left], Platforms[Right]);
        if Result = 0 then
          Result := Left - Right;
      end));
    for var I := 0 to High(Platforms) do
      Request.Platforms[I] := Platforms[Request.PlatformIndices[I]];
  end;
  Request.OnPlatform := OnPlatform;
  if Requester <> nil then
    Requester.FreeNotification(Self);
  if HighPriority then
  begin
    if FActive <> nil then
    begin
      FQueue.Insert(0, FActive);
      FActive := nil;
    end;
    FQueue.Insert(0, Request);
  end
  else
    FQueue.Add(Request);
  ShowNext;
end;

end.

