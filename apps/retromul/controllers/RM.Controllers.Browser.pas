unit RM.Controllers.Browser;

{$I ..\RM.Mobile.inc}

interface

uses
  System.Classes, System.SysUtils, System.UITypes, FMX.Menus, FMX.Graphics,
  Core.Storage.Types, RM.Controllers.Base
  {$IFDEF ISMOBILE}
    , FMX.StdCtrls, RM.LibraryNavigation
  {$ENDIF};

type
  TDiscActionHandler = procedure(const Action: TProc) of object;

  TBrowserController = class(TMainController)
  private
    FDiscActionHandler: TDiscActionHandler;
    {$IFDEF ISMOBILE}
    FMenuParent: TMenuItem;
    FMenuNavigation: TLibraryNavigation;
    FMenuButtons: array[0..1] of TArray<TButton>;
    FMenuFocus: TButton;
    FMenuTab: Integer;
    FMenuPortrait: Boolean;
    FMenuPointerDown, FMenuDragged: Boolean;
    FMenuPointerY, FMenuScrollY: Single;
    {$ENDIF}
    function VirtualDeviceState(out Exclusive, Shown: Boolean): Boolean;
    procedure ToggleVirtualDevice(Sender: TObject);
    procedure LibraryPresentationChanged(Sender: TObject);
    procedure CoreGameActionClick(Sender: TObject);
    procedure DiscMenuClick(Sender: TObject);
    procedure OpenDiscClick(Sender: TObject);
    procedure RunDiscAction(const Action: TProc);
    {$IFDEF ISMOBILE}
    procedure MobileMenuDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure MobileMenuMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure MobileMenuUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure RenderMobileMenu(Parent: TMenuItem; Preferred: TMenuItem = nil);
    procedure SizeMobileMenu;
    procedure SetMobileMenuFocus(Button: TButton; ScrollIntoView: Boolean = True);
    procedure MoveMobileMenuFocus(Direction: Integer);
    procedure UpdateMobileMenuHints;
    procedure MobileMenuClick(Sender: TObject);
    procedure MobileMenuTabClick(Sender: TObject);
    procedure CloseMobileMenu(Sender: TObject);
    {$ENDIF}
    procedure ResumeGame(Sender: TObject);
    procedure HardResetGame(Sender: TObject);
    function CurrentGameFrame: TBitmap;
    function StoreCurrentSnapshot(const Snapshot: TStorageSnapshot; Execute: Boolean): Boolean;
    procedure ExpandSnapshot(Sender: TObject);
    procedure BuildGameActions(Picture: Boolean);
  public
    destructor Destroy; override;
    {$IFDEF ISMOBILE}
    procedure InitializeMobileGameMenu;
    procedure MobileMenuBack(Sender: TObject);
    procedure PollMobileMenu;
    procedure MobileMenuKey(Key: Word);
    {$ENDIF}
    property DiscActionHandler: TDiscActionHandler read FDiscActionHandler write FDiscActionHandler;
    procedure InitializeScreenshotTool;
    procedure PrepareGameActionsMenu(Sender: TObject);
    procedure ShowGameActionsMenu(Sender: TObject);
    procedure InitializeLibrary;
    {$IFNDEF ISMOBILE}
    procedure InitializeDesktopViews;
    {$ENDIF}
    procedure LibraryPlay(Sender: TObject);
    procedure ResumeLibraryGame(Sender: TObject);
    procedure CloseLibraryGame(Sender: TObject);
    procedure LibraryBack(Sender: TObject);
    procedure UpdateGameChrome;
    procedure SetStatus(const Text: string);
    procedure LayoutClientClick(Sender: TObject);
    procedure LayoutClientDblClick(Sender: TObject);
  end;

implementation

uses
  RM.PictureAudio, RM.PictureMotion, RM.Input.Runtime, System.Types, System.Math,
  System.StrUtils, FMX.Types, FMX.Controls,
  {$IFNDEF ISMOBILE}
  FMX.StdCtrls,
  {$ENDIF}
  FMX.Objects, FMX.Layouts, RM.Main, RM.Toolbar, RM.LibraryView, RM.Dialogs,
  RM.Styles, RM.Icons, RM.Main.State, RM.Session.Runtime, Core.Emulation,
  Core.Storage, Core.SavePaths;

procedure TBrowserController.InitializeScreenshotTool;
begin
  FView.ButtonReset.OnClick := FView.ResetClick;
  // Split buttons and hardware views have no installed design-time components.
  {$IFDEF ISMOBILE}
  InitializeMobileGameMenu;
  {$ELSE}
  FView.ButtonCloseRom.Hint := Translate('Close game');
  {$ENDIF}
end;

destructor TBrowserController.Destroy;
begin
  {$IFDEF ISMOBILE}
  FMenuNavigation.Free;
  {$ENDIF}
  inherited;
end;

{$IFDEF ISMOBILE}
procedure TBrowserController.InitializeMobileGameMenu;
begin
  FMenuNavigation := TLibraryNavigation.Create(True);
  FState.Browser.ScreenshotMenu := FView.ScreenshotMenu;
  FState.Browser.SaveMenu := FView.SaveSnapshotMenu;
  FState.Browser.LoadMenu := FView.LoadSnapshotMenu;
  FView.ButtonMobileMenu.Hint := Translate('More actions');
  FView.ButtonMobileMenu.OnClick := ShowGameActionsMenu;
  FView.ButtonMobileMenuClose.Text := Translate('Close');
  FView.ButtonMobileMenuClose.OnClick := CloseMobileMenu;
  FView.ButtonMobileMenuBack.Text := Translate('Back');
  FView.ButtonMobileMenuBack.OnClick := MobileMenuBack;
  FView.RectangleMobileMenuShade.OnClick := CloseMobileMenu;
  FView.ButtonMobileMenuGame.Text := Translate('Game');
  FView.ButtonMobileMenuSaves.Text := Translate('Save states');
  FView.ButtonMobileMenuOptions.Text := Translate('Settings');
  var Tabs: TArray<TButton> := [FView.ButtonMobileMenuGame, FView.ButtonMobileMenuSaves, FView.ButtonMobileMenuOptions];
  for var I := 0 to High(Tabs) do
  begin
    Tabs[I].Tag := I;
    Tabs[I].OnClick := MobileMenuTabClick;
  end;
end;
{$ENDIF}

function TBrowserController.CurrentGameFrame: TBitmap;
begin
  Result := nil;
  if FState.Session.HasPresentedFrame then
  try
    Result := FView.ImageCanvas.FrameBitmap;
  except
    // Session actions must remain accessible if the video surface was lost.
    on E: Exception do
      Result := nil;
  end;
end;

procedure TBrowserController.ShowGameActionsMenu(Sender: TObject);
begin
  if FView.LayoutMobileMenuOverlay.Visible or FState.Browser.ViewingLibrary or
    (FView.ScreenTabs.ActiveTab <> FView.GameScreen) or (FState.Session.Emulation = nil) or
    FState.Session.OpeningRom or FState.Session.SnapshotBusy or FState.Session.Reporting or
    FState.Help.Closing or (FState.Help.View <> nil) or (FState.Settings.View <> nil) or RetroDialogVisible(FView) then
    Exit;
  if (FState.Browser.View <> nil) and ((Sender = FView) or FState.Browser.View.GamepadMode)
    {$IFDEF ISMOBILE} and (FView.Width >= FView.Height){$ENDIF} then
  begin
    BuildGameActions(True);
    ShowRetroGameMenu(FView, FView.GameActionsMenu, CurrentGameFrame, FState.Session.RomDisplayName);
    Exit;
  end;
  {$IFDEF ISMOBILE}
  FMenuNavigation.PointerUsed;
  FMenuTab := 0;
  FMenuPortrait := FView.LayoutClient.Height >= FView.LayoutClient.Width;
  PrepareGameActionsMenu(nil);
  PlayPictureSound(TPictureSound.Menu);
  FView.LayoutMobileMenuOverlay.Visible := True;
  FView.LayoutMobileMenuOverlay.BringToFront;
  RenderMobileMenu(nil);
  FView.SyncActivity;
  {$ELSE}
  var P := FView.GameActionsButton.LocalToScreen(PointF(0, FView.GameActionsButton.Height));
  FView.GameActionsMenu.Popup(P.X, P.Y);
  {$ENDIF}
end;

{$IFDEF ISMOBILE}
procedure TBrowserController.SizeMobileMenu;
begin
  var Panel := FView.LayoutMobileMenuPanel;
  var Available := FView.LayoutClient.Size.Size;
  if FMenuPortrait then
  begin
    Panel.Align := TAlignLayout.Bottom;
    Panel.Height := Min(Available.Height, Max(292, Available.Height * 0.72));
  end
  else
  begin
    Panel.Align := TAlignLayout.Right;
    Panel.Width := Min(Available.Width, Min(620, Max(310, Available.Width * 0.58)));
  end;
  FView.ButtonMobileMenuGame.Width := FView.LayoutMobileMenuTabs.Width / 3;
  FView.ButtonMobileMenuSaves.Width := FView.ButtonMobileMenuGame.Width;
  FView.LayoutMobileMenuLeft.Width := Max(0, (FView.VertScrollBoxMobileMenu.ViewportRect.Width - 8) / 2);
end;

procedure TBrowserController.UpdateMobileMenuHints;
begin
  var Hints := '↑ ↓ ← →     ' + FMenuNavigation.Hint(2) + '  ' + Translate('Select') + '     ' +
    FMenuNavigation.Hint(3) + '  ' + Translate('Back');
  if FView.LayoutMobileMenuTabs.Visible then
    Hints := Hints + '     ' + FMenuNavigation.Hint(6) + '/' + FMenuNavigation.Hint(7);
  FView.LabelMobileMenuHints.Text := Hints;
end;

procedure TBrowserController.RenderMobileMenu(Parent: TMenuItem; Preferred: TMenuItem);
const
  // Microsoft Fluent UI Chevron Right 16 Regular, in absolute path commands.
  ChevronRight = 'M5.64645 3.14645 C5.45118 3.34171 5.45118 3.65829 5.64645 3.85355 ' +
    'L9.79289 8 L5.64645 12.1464 C5.45118 12.3417 5.45118 12.6583 5.64645 12.8536 ' +
    'C5.84171 13.0488 6.15829 13.0488 6.35355 12.8536 L10.8536 8.35355 ' +
    'C11.0488 8.15829 11.0488 7.84171 10.8536 7.64645 L6.35355 3.14645 ' +
    'C6.15829 2.95118 5.84171 2.95118 5.64645 3.14645 Z';

  procedure DetachMenuControl(Control: TControl);
  begin
    if (Control.Root <> nil) and (Control.Root.Captured <> nil) and
      (Control.Root.Captured.GetObject = Control) then
      Control.Root.SetCaptured(nil);
    Control.OnClick := nil;
    Control.OnDblClick := nil;
    Control.OnMouseDown := nil;
    Control.OnMouseMove := nil;
    Control.OnMouseUp := nil;
    Control.OnTap := nil;
    Control.TagObject := nil;
    for var I := 0 to Control.ControlsCount - 1 do
      DetachMenuControl(Control.Controls[I]);
  end;

begin
  FMenuParent := Parent;
  FMenuFocus := nil;
  FMenuPointerDown := False;
  FMenuDragged := False;
  FView.ButtonMobileMenuBack.Visible := Parent <> nil;
  FView.LayoutMobileMenuTabs.Visible := FMenuPortrait and (Parent = nil);
  var Tabs: TArray<TButton> := [FView.ButtonMobileMenuGame, FView.ButtonMobileMenuSaves, FView.ButtonMobileMenuOptions];
  for var Tab in Tabs do
    if Tab.Tag = FMenuTab then
      Tab.StyleLookup := 'buttonstyle_accent'
    else
      Tab.StyleLookup := 'buttonstyle';
  FView.LabelMobileMenuTitle.Text := FState.Session.RomDisplayName;
  if FView.LabelMobileMenuTitle.Text = '' then
    FView.LabelMobileMenuTitle.Text := Translate('Game');
  if Parent <> nil then
    FView.LabelMobileMenuTitle.Text := Parent.Text;
  FView.LabelMobileMenuStatus.Text := FState.Session.PausedTitle + ' · ' + FState.Session.PlatformTitle;
  var TwoColumns := not FMenuPortrait and (Parent = nil);
  var Left := FView.LayoutMobileMenuLeft;
  var Right := FView.LayoutMobileMenuRight;
  Left.Visible := TwoColumns;
  var Columns: TArray<TLayout> := [Left, Right];
  for var I := 0 to High(Columns) do
  begin
    FMenuButtons[I] := nil;
    var Column := Columns[I];
    while Column.ControlsCount > 0 do
    begin
      var Control := Column.Controls[Column.ControlsCount - 1];
      DetachMenuControl(Control);
      Control.Parent := nil;
      Control.Release;
    end;
  end;

  var Count := FView.GameActionsMenu.ItemsCount;
  if Parent <> nil then
    Count := Parent.ItemsCount;
  var Top: array[0..1] of Single;
  Top[0] := 0;
  Top[1] := 0;
  var Initial: TButton := nil;
  for var I := 0 to Count - 1 do
  begin
    var Item: TMenuItem;
    if Parent <> nil then
      Item := Parent.Items[I]
    else
      Item := FView.GameActionsMenu.Items[I];
    if not Item.Visible or (Item.Text = '-') or
      ((Parent = nil) and FMenuPortrait and (Item.Tag <> FMenuTab)) then
      Continue;
    var Side := Ord(not TwoColumns or (Item.Tag <> 0));
    var Button := TButton.Create(Columns[Side]);
    Button.Position.Y := Top[Side];
    Button.Height := 44;
    Button.Margins.Bottom := 5;
    Button.Align := TAlignLayout.Top;
    Button.CanFocus := False;
    Button.Text := Item.Text;
    Button.StyledSettings := [TStyledSetting.Family, TStyledSetting.Style, TStyledSetting.FontColor];
    Button.TextSettings.Font.Size := 14;
    Button.TextSettings.HorzAlign := TTextAlign.Leading;
    Button.TextSettings.Trimming := TTextTrimming.Character;
    Button.StyleLookup := 'buttonstyle';
    Button.Enabled := Item.Enabled;
    Button.Tag := Side;
    Button.TagObject := Item;
    Button.OnClick := MobileMenuClick;
    Button.OnMouseDown := MobileMenuDown;
    Button.OnMouseMove := MobileMenuMove;
    Button.OnMouseUp := MobileMenuUp;
    Button.Touch.InteractiveGestures := [TInteractiveGesture.Pan];
    Button.Parent := Columns[Side];
    if Item.ItemsCount > 0 then
    begin
      var Chevron := TPath.Create(Button);
      Chevron.Name := 'PathSubmenuChevron';
      Chevron.Align := TAlignLayout.RightCenter;
      Chevron.Width := 14;
      Chevron.Height := 14;
      Chevron.Margins.Right := 10;
      Chevron.Data.Data := ChevronRight;
      Chevron.Fill.Color := ThemeTextColor;
      Chevron.Stroke.Kind := TBrushKind.None;
      Chevron.WrapMode := TPathWrapMode.Fit;
      Chevron.HitTest := False;
      Chevron.Parent := Button;
      Button.StylesData['text.Margins.Right'] := 30;
    end;
    FMenuButtons[Side] := FMenuButtons[Side] + [Button];
    if Button.Enabled and ((Initial = nil) or (Item = Preferred)) then
      Initial := Button;
    Top[Side] := Top[Side] + Button.Height + Button.Margins.Bottom;
  end;
  FView.LayoutMobileMenuItems.Height := Max(Top[0], Top[1]);
  SizeMobileMenu;
  var Scroll := FView.VertScrollBoxMobileMenu;
  Scroll.RealignContent;
  Scroll.ViewportPosition := TPointF.Zero;
  SetMobileMenuFocus(Initial);
  UpdateMobileMenuHints;
end;

procedure TBrowserController.SetMobileMenuFocus(Button: TButton; ScrollIntoView: Boolean);

  procedure SetButtonStyle(Target: TButton; const Style: string; ChevronColor: TAlphaColor);
  begin
    Target.StyleLookup := Style;
    var Chevron := Target.FindComponent('PathSubmenuChevron') as TPath;
    if Chevron <> nil then
      Chevron.Fill.Color := ChevronColor;
  end;

begin
  if (Button = nil) or not Button.Enabled then
    Exit;
  if FMenuFocus <> Button then
  begin
    if FMenuFocus <> nil then
      SetButtonStyle(FMenuFocus, 'buttonstyle', ThemeTextColor);
    FMenuFocus := Button;
    SetButtonStyle(Button, 'buttonstyle_accent', ThemeBackgroundColor);
  end;
  if not ScrollIntoView then
    Exit;
  var Scroll := FView.VertScrollBoxMobileMenu;
  var Y := Scroll.ViewportPosition.Y;
  if Button.Position.Y < Y then
    Y := Button.Position.Y
  else if Button.Position.Y + Button.Height > Y + Scroll.ViewportRect.Height then
    Y := Button.Position.Y + Button.Height - Scroll.ViewportRect.Height;
  Scroll.ViewportPosition := PointF(0, EnsureRange(Y, 0.0,
      Max(0.0, Scroll.ContentBounds.Bottom - Scroll.ViewportRect.Height)));
end;

procedure TBrowserController.MoveMobileMenuFocus(Direction: Integer);
begin
  if FMenuFocus = nil then
    Exit;
  var Column := FMenuFocus.Tag;
  var Horizontal := Direction in [0, 1];
  if Horizontal then
  begin
    if Direction = Column then
      Exit;
    Column := Direction;
  end;
  var Target: TButton := nil;
  var Distance := MaxSingle;
  for var Button in FMenuButtons[Column] do
    if Button.Enabled and (Button <> FMenuFocus) then
    begin
      var Delta := Button.Position.Y - FMenuFocus.Position.Y;
      if (Horizontal or ((Direction = 10) and (Delta < 0)) or ((Direction = 11) and (Delta > 0))) and
        (Abs(Delta) < Distance) then
      begin
        Distance := Abs(Delta);
        Target := Button;
      end;
    end;
  if Target <> nil then
    PlayPictureSound(TPictureSound.Move);
  SetMobileMenuFocus(Target);
end;

procedure TBrowserController.MobileMenuTabClick(Sender: TObject);
begin
  var Tab := TButton(Sender).Tag;
  if Tab = FMenuTab then
    Exit;
  FMenuTab := Tab;
  RenderMobileMenu(nil);
end;

procedure TBrowserController.CloseMobileMenu(Sender: TObject);
begin
  if not FView.LayoutMobileMenuOverlay.Visible then
    Exit;
  FView.LayoutMobileMenuOverlay.Visible := False;
  FState.Input.SuppressInputUntilRelease := True;
  FView.SyncActivity;
end;

{$ENDIF}

procedure TBrowserController.ResumeGame(Sender: TObject);
begin
  if FState.Session.UserPaused or FState.Session.AutoPaused then
    FView.SwitchPause;
end;

procedure TBrowserController.HardResetGame(Sender: TObject);
begin
  FView.ResetConsole(True);
end;

{$IFDEF ISMOBILE}
procedure TBrowserController.MobileMenuClick(Sender: TObject);
begin
  if FMenuDragged or FState.Session.SnapshotBusy or not FView.LayoutMobileMenuOverlay.Visible then
    Exit;
  var Button := TButton(Sender);
  var Item := Button.TagObject as TMenuItem;
  if (Item = nil) or not Item.Enabled then
    Exit;
  if Item.ItemsCount > 0 then
  begin
    PlayPictureSound(TPictureSound.Confirm);
    RenderMobileMenu(Item);
  end
  else
  begin
    var Back: TNotifyEvent := MobileMenuBack;
    if TMethod(Item.OnClick) = TMethod(Back) then
      MobileMenuBack(Sender)
    else
    begin
      PlayPictureSound(TPictureSound.Confirm);
      try
        if Assigned(Item.OnClick) then
          Item.OnClick(Item);
      finally
        CloseMobileMenu(Sender);
      end;
    end;
  end;
end;

procedure TBrowserController.PollMobileMenu;
begin
  var Manager := FState.Input.Manager;
  if not FView.LayoutMobileMenuOverlay.Visible or (Manager = nil) then
    Exit;
  var Command := FMenuNavigation.Poll(Manager.Devices, Manager.Values, TThread.GetTickCount64);
  if Command < 0 then
    Exit;
  UpdateMobileMenuHints;
  case Command of
    0, 1, 10, 11:
      MoveMobileMenuFocus(Command);
    2:
      if FMenuFocus <> nil then
      begin
        FMenuDragged := False;
        MobileMenuClick(FMenuFocus);
      end;
    3:
      MobileMenuBack(FView);
    6, 7:
      if FView.LayoutMobileMenuTabs.Visible then
      begin
        PlayPictureSound(TPictureSound.Section);
        FMenuTab := (FMenuTab + IfThen(Command = 6, 2, 1)) mod 3;
        RenderMobileMenu(nil);
      end;
  end;
end;

procedure TBrowserController.MobileMenuKey(Key: Word);
begin
  case Key of
    vkUp:
      MoveMobileMenuFocus(10);
    vkDown:
      MoveMobileMenuFocus(11);
    vkLeft:
      MoveMobileMenuFocus(0);
    vkRight:
      MoveMobileMenuFocus(1);
    vkReturn, vkSpace:
      if FMenuFocus <> nil then
      begin
        FMenuDragged := False;
        MobileMenuClick(FMenuFocus);
      end;
    vkEscape:
      MobileMenuBack(FView);
  end;
end;

procedure TBrowserController.MobileMenuDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  FMenuPointerDown := Button = TMouseButton.mbLeft;
  FMenuDragged := False;
  FMenuPointerY := TControl(Sender).LocalToAbsolute(PointF(X, Y)).Y;
  FMenuScrollY := FView.VertScrollBoxMobileMenu.ViewportPosition.Y;
  SetMobileMenuFocus(TButton(Sender), False);
end;

procedure TBrowserController.MobileMenuMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  if not FMenuPointerDown then
    Exit;
  var Delta := FMenuPointerY - TControl(Sender).LocalToAbsolute(PointF(X, Y)).Y;
  if Abs(Delta) > 6 then
    FMenuDragged := True;
  if FMenuDragged then
    FView.VertScrollBoxMobileMenu.ViewportPosition := PointF(0, EnsureRange(FMenuScrollY + Delta, 0.0,
        Max(0.0, FView.VertScrollBoxMobileMenu.ContentBounds.Bottom - FView.VertScrollBoxMobileMenu.ViewportRect.Height)));
end;

procedure TBrowserController.MobileMenuUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  FMenuPointerDown := False;
end;

procedure TBrowserController.MobileMenuBack(Sender: TObject);
begin
  PlayPictureSound(TPictureSound.Back);
  if FMenuParent = nil then
    CloseMobileMenu(Sender)
  else if FMenuParent.Parent is TMenuItem then
    RenderMobileMenu(TMenuItem(FMenuParent.Parent), FMenuParent)
  else
    RenderMobileMenu(nil, FMenuParent);
end;
{$ENDIF}

procedure TBrowserController.PrepareGameActionsMenu(Sender: TObject);
begin
  BuildGameActions(False);
end;

function AddSnapshotCommand(Parent: TMenuItem; const Snapshot: TStorageSnapshot; Command: TSnapshotCommand; const Caption: string; Click: TNotifyEvent): TSnapshotMenuItem;
begin
  Result := TSnapshotMenuItem.Create(Parent.Owner);
  Result.Command := Command;
  Result.Snapshot := Snapshot;
  Result.Text := Translate(Caption);
  Result.TagString := Snapshot.Location;
  Result.OnClick := Click;
  Parent.AddObject(Result);
end;

procedure AddSnapshotConfirmation(Parent: TMenuItem; const Snapshot: TStorageSnapshot; Command: TSnapshotCommand; Click: TNotifyEvent);
begin
  AddSnapshotCommand(Parent, Snapshot, TSnapshotCommand.Cancel, 'Cancel', nil);
  if Command = TSnapshotCommand.ConfirmDelete then
    AddSnapshotCommand(Parent, Snapshot, Command, 'Delete', Click)
  else
    AddSnapshotCommand(Parent, Snapshot, Command, 'Overwrite', Click);
end;

function TBrowserController.StoreCurrentSnapshot(const Snapshot: TStorageSnapshot; Execute: Boolean): Boolean;
begin
  var Game := FState.Browser.View.Selected;
  var Core := FState.Session.Emulation;
  Result := FState.Browser.ViewingLibrary and (Game <> nil) and (Core <> nil) and
    not FState.Session.SnapshotBusy and not FState.Session.OpeningRom and not FState.Session.EmulationFaulted and
    SameFileName(Game.FileInfo.Location, FState.Session.RomLocation) and Core.SupportsSnapshots and Core.IsPaused and
    SnapshotUnchanged(FState.Session.Storage, FView.GameSnapshotDirectory, Snapshot);
  if Result and Execute then
    FView.SaveSnapshot(Snapshot.Location);
end;

procedure TBrowserController.ExpandSnapshot(Sender: TObject);
begin
  // Build actions only for slots actually opened during this pause.
  var Entry := TSnapshotMenuItem(Sender);
  var Snapshot := Entry.Snapshot;
  AddSnapshotCommand(Entry, Snapshot, TSnapshotCommand.Load, 'Load', FView.RecentSnapshotClick);
  var Overwrite := AddSnapshotCommand(Entry, Snapshot, TSnapshotCommand.Overwrite, 'Overwrite', nil);
  AddSnapshotConfirmation(Overwrite, Snapshot, TSnapshotCommand.ConfirmOverwrite, FView.ChangeSnapshotClick);
  AddSnapshotCommand(Entry, Snapshot, TSnapshotCommand.Rename, 'Rename', nil);
  var Remove := AddSnapshotCommand(Entry, Snapshot, TSnapshotCommand.Delete, 'Delete', nil);
  AddSnapshotConfirmation(Remove, Snapshot, TSnapshotCommand.ConfirmDelete, FView.ChangeSnapshotClick);
end;

procedure TBrowserController.BuildGameActions(Picture: Boolean);

  function Add(Parent: TFmxObject; const Caption: string; Click: TNotifyEvent; Enabled: Boolean = True): TMenuItem;
  begin
    Result := TMenuItem.Create(FView.GameActionsMenu);
    Result.Text := Translate(Caption);
    Result.OnClick := Click;
    Result.Enabled := Enabled;
    Parent.AddObject(Result);
  end;

  {$IFDEF ISMOBILE}
  procedure AddConfirmation(const Caption, ConfirmCaption: string; Action: TNotifyEvent; Enabled: Boolean);
  begin
    var Item := Add(FView.GameActionsMenu, Caption, nil, Enabled);
    Add(Item, 'Cancel', MobileMenuBack);
    Add(Item, ConfirmCaption, Action);
  end;
  {$ENDIF}

  procedure CopyItem(Source: TMenuItem; Parent: TFmxObject);
  begin
    var Item := Add(Parent, Source.Text, Source.OnClick, Source.Enabled);
    Item.Text := Source.Text;
    Item.TagString := Source.TagString;
    Item.Visible := Source.Visible;
    for var I := 0 to Source.ItemsCount - 1 do
      CopyItem(Source.Items[I], Item);
  end;

  procedure AddOptions(Parent: TMenuItem; Source: TPopupMenu);
  begin
    FView.PrepareGameplayMenu(Source);
    var OpenSnapshot: TNotifyEvent := FView.OpenSnapshotClick;
    for var I := 0 to Source.ItemsCount - 1 do
    begin
      if Source.Items[I].Text = '-' then
        Continue;
      {$IFDEF ISMOBILE}
      if (Source = FState.Browser.LoadMenu) and
        (TMethod(Source.Items[I].OnClick) = TMethod(OpenSnapshot)) then
        Continue;
      {$ENDIF}
      CopyItem(Source.Items[I], Parent);
    end;
  end;

  function GameActionParent(Game: TMenuItem; const GroupCaption: string): TMenuItem;
  begin
    if GroupCaption = '' then
      Exit(Game);
    for var I := 0 to Game.ItemsCount - 1 do
      if (Game.Items[I].ItemsCount > 0) and (Game.Items[I].TagString = GroupCaption) then
        Exit(Game.Items[I]);
    Result := Add(Game, GroupCaption, nil);
    Result.Name := 'MenuItemCoreActionGroup' + IntToStr(Game.ItemsCount);
    Result.TagString := GroupCaption;
  end;

begin
  var Menu := FView.GameActionsMenu;
  {$IFDEF ISMOBILE}
  FMenuParent := nil;
  {$ENDIF}
  Menu.Clear;
  var Ready := not FState.Session.SnapshotBusy and (FState.Session.Emulation <> nil) and not FState.Session.OpeningRom
    and not FState.Session.EmulationFaulted;
  var Snapshots := Ready and FState.Session.Emulation.SupportsSnapshots;
  if Picture then
  begin
    Add(Menu, 'Resume', ResumeGame, Ready).Name := 'MenuItemResume';
    var States := Add(Menu, 'Save states', nil, Snapshots);
    States.Name := 'MenuItemStates';
    Add(Menu, 'Controls', FView.ControlsHelpClick, Ready and not FState.Help.Closing).Name := 'MenuItemControls';
    if Snapshots then
    begin
      Add(States, 'New save', FView.NewSaveClick).Name := 'MenuItemNewSave';
      {$IFDEF ISMOBILE}
      var QuickSave := Add(States, 'Save state', FView.SaveStateClick);
      Add(States, 'Load state', FView.LoadStateClick).Name := 'MenuItemQuickLoad';
      {$ELSE}
      var QuickSave := Add(States, 'Quick save · F5', FView.SaveStateClick);
      Add(States, 'Quick load · F6', FView.LoadStateClick).Name := 'MenuItemQuickLoad';
      Add(States, 'Save as...', FView.SaveSnapshotAsClick).Name := 'MenuItemSaveAs';
      {$ENDIF}
      QuickSave.Name := 'MenuItemQuickSave';
      var LoadOptions := Add(States, 'Load or manage saves', nil);
      LoadOptions.Name := 'MenuItemLoadFrom';
      try
        var Directory := FView.GameSnapshotDirectory;
        var QuickPath := ResolveSnapshotPath(Directory, 'Quick');
        for var Snapshot in FState.Browser.View.SnapshotFiles(Directory) do
        begin
          var Entry := TSnapshotMenuItem.Create(Menu);
          Entry.Command := TSnapshotCommand.Slot;
          Entry.Snapshot := Snapshot;
          Entry.Text := SnapshotCaption(Snapshot.Name);
          Entry.OnExpand := ExpandSnapshot;
          LoadOptions.AddObject(Entry);
          if SameFileName(Snapshot.Location, QuickPath) then
            AddSnapshotConfirmation(QuickSave, Snapshot, TSnapshotCommand.ConfirmOverwrite, FView.ChangeSnapshotClick);
        end;
      except
        on E: Exception do
        begin
          QuickSave.Enabled := False;
          ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
        end;
      end;
      {$IFNDEF ISMOBILE}
      Add(LoadOptions, 'Open snapshot...', FView.OpenSnapshotClick).Name := 'MenuItemOpenSnapshot';
      {$ENDIF}
      LoadOptions.Enabled := LoadOptions.ItemsCount > 0;
    end;
  end;
  {$IFDEF ISMOBILE}
  if not Picture then
  begin
    Add(Menu, 'Resume', ResumeGame, Ready);
    if not (FState.Session.UserPaused or FState.Session.AutoPaused) then
      Add(Menu, 'Pause', FView.PauseClick, Ready);
    var Reset := Add(Menu, 'Reset', nil, Ready);
    Add(Reset, 'Cancel', MobileMenuBack);
    Add(Reset, 'Reset', FView.ResetClick);
    Add(Reset, 'Hard reset', HardResetGame);
  end;
  {$ENDIF}
  var Actions: IEmulationGameActions;
  var Commands: TArray<TEmulationGameAction>;
  if Ready and Supports(FState.Session.Emulation, IEmulationGameActions, Actions) then
    Commands := Actions.GetGameActions;
  {$IFDEF ISMOBILE}
  var Game := Add(Menu, 'More actions', nil, Ready);
  {$ELSE}
  var Game := Add(Menu, IfThen(Picture, 'More actions', 'Game'), nil, Ready);
  {$ENDIF}
  Game.Name := 'MenuItemGame';
  if Ready then
  begin
    var Exclusive, Shown: Boolean;
    if VirtualDeviceState(Exclusive, Shown) then
    begin
      {$IFDEF ISMOBILE}
      var Parent := Menu;
      {$ELSE}
      var Parent := Game;
     {$ENDIF}
      var Item := Add(Parent, 'Show virtual device', ToggleVirtualDevice);
      Item.Name := 'MenuItemVirtualDevice';
      if Shown then
        Item.Text := '✓ ' + Item.Text;
    end;
  end;
  for var I := 0 to High(Commands) do
  begin
    var Command := Commands[I];
    var Parent := GameActionParent(Game, Command.GroupCaption);
    var Item := Add(Parent, Command.Caption, CoreGameActionClick, Command.Enabled);
    Item.Name := 'MenuItemCoreAction' + IntToStr(I + 1);
    Item.TagString := Command.Id;
    if Command.Checked then
      Item.Text := '✓ ' + Item.Text;
  end;
  if Ready and FState.Session.Emulation.HasCoinAcceptor then
    Add(Game, 'Insert coin', FView.InsertCoinClick, Ready and not FState.Browser.ViewingLibrary
      and (FState.Settings.View = nil) and (FState.Help.View = nil)).Name := 'MenuItemInsertCoin';
  var Discs: IEmulationDiscControl;
  if Ready and Supports(FState.Session.Emulation, IEmulationDiscControl, Discs) and (Discs.GetDiscCount > 0) then
  begin
    var DiscMenu := Add(Game, 'Change disc', nil);
    DiscMenu.Name := 'MenuItemChangeDisc';
    for var I := 0 to Discs.GetDiscCount - 1 do
    begin
      var Caption := Format('%d. %s', [I + 1, TranslateCoreMessage(Discs.GetDiscName(I))]);
      if I = Discs.GetDiscIndex then
        Caption := '✓ ' + Caption;
      var DiscItem := Add(DiscMenu, Caption, DiscMenuClick);
      DiscItem.Name := 'MenuItemDisc' + IntToStr(I + 1);
      DiscItem.Tag := I;
    end;
    Add(DiscMenu, 'Open disc image...', OpenDiscClick).Name := 'MenuItemOpenDiscImage';
    var Eject := Add(DiscMenu, 'Eject disc', DiscMenuClick, Discs.GetDiscIndex >= 0);
    Eject.Name := 'MenuItemEjectDisc';
    Eject.Tag := -1;
  end;
  if Picture then
  begin
    if not (FState.Session.UserPaused or FState.Session.AutoPaused) then
      Add(Game, 'Pause', FView.PauseClick, Ready);
    var Restart := Add(Game, 'Reset', nil, Ready);
    Restart.Name := 'MenuItemRestart';
    Add(Restart, 'Cancel', nil);
    Add(Restart, 'Reset', FView.ResetClick);
    Add(Restart, 'Hard reset', HardResetGame);
    var Capture := Add(Game, 'Screenshot', nil, Ready);
    Capture.Name := 'MenuItemCapture';
    Add(Capture, 'Take screenshot', FView.ScreenshotClick);
    {$IFNDEF ISMOBILE}
    AddOptions(Capture, FState.Browser.ScreenshotMenu);
    {$ENDIF}
    Add(Game, 'Help', FView.OpenHelpClick).Name := 'MenuItemHelp';
    Add(Game, 'Report a bug', FView.ReportBugClick).Name := 'MenuItemReportBug';
    Add(Menu, 'Settings', FView.SettingsClick).Name := 'MenuItemSettings';
    {$IFNDEF ISMOBILE}
    Add(Menu, 'Full screen', FView.FullscreenClick, Ready).Name := 'MenuItemFullScreen';
    {$ENDIF}
    Add(Menu, 'Library', FView.LibraryBack).Name := 'MenuItemLibrary';
    var StopGame := Add(Menu, 'Close game', nil);
    StopGame.Name := 'MenuItemCloseGame';
    Add(StopGame, 'Cancel', nil);
    Add(StopGame, 'Close game', FView.ButtonCloseRomClick).Name := 'MenuItemConfirmClose';
    Exit;
  end;
  Game.Enabled := Ready and (Game.ItemsCount > 0);
  {$IFDEF ISMOBILE}
  Add(Menu, 'Save state', FView.SaveStateClick, Snapshots).Tag := 1;
  Add(Menu, 'Load state', FView.LoadStateClick, Snapshots).Tag := 1;
  var Load := Add(Menu, 'Save states', nil, Snapshots);
  Load.Tag := 1;
  if Snapshots then
    AddOptions(Load, FState.Browser.LoadMenu);
  Load.Enabled := Load.ItemsCount > 0;
  Add(Menu, 'Take screenshot', FView.ScreenshotClick, Ready);
  {$ELSE}
  var Save := Add(Menu, 'Save', nil, Snapshots);
  Add(Save, 'Quick save · F5', FView.SaveStateClick);
  AddOptions(Save, FState.Browser.SaveMenu);
  var Load := Add(Menu, 'Load', nil, Snapshots);
  Add(Load, 'Quick load · F6', FView.LoadStateClick);
  AddOptions(Load, FState.Browser.LoadMenu);
  var Screenshot := Add(Menu, 'Screenshot', nil, Ready);
  Add(Screenshot, 'Take screenshot', FView.ScreenshotClick);
  AddOptions(Screenshot, FState.Browser.ScreenshotMenu);
  {$ENDIF}
  {$IFDEF ISMOBILE}
  AddConfirmation('Close game', 'Close game', FView.ButtonCloseRomClick, not FState.Session.OpeningRom);
  var FirstOption := Menu.ItemsCount;
  {$ENDIF}
  Add(Menu, 'Settings', FView.SettingsClick, not FState.Session.OpeningRom);
  {$IFDEF ISMOBILE}
  Add(Menu, 'Controls', FView.ControlsHelpClick, Ready and not FState.Help.Closing);
  {$ENDIF}
  Add(Menu, 'Help', FView.OpenHelpClick, not FState.Session.OpeningRom).Name := 'MenuItemHelp';
  Add(Menu, 'Report a bug', FView.ReportBugClick, not FState.Session.OpeningRom).Name := 'MenuItemReportBug';
  {$IFDEF ISMOBILE}
  for var I := FirstOption to Menu.ItemsCount - 1 do
    Menu.Items[I].Tag := 2;
  {$ENDIF}
end;

function TBrowserController.VirtualDeviceState(out Exclusive, Shown: Boolean): Boolean;
begin
  var Context := Default(TSessionRuntimeContext);
  Context.Host := FPlatformHost;
  var Handler := PlatformSessionHandler(FState.Input.SystemId);
  Exclusive := Handler.VirtualToggleTargetsPeripheral(Context);
  Shown := False;
  if not Handler.CanToggleVirtualDevice(Context) then
    Exit(False);
  if not Exclusive then
  begin
    Result := Context.Gamepad <> nil;
    Shown := Result and Context.Gamepad.Visible;
    Exit;
  end;
  Result := False;
  for var Device in Handler.InputControls(Context) do
    if Device.Control <> nil then
    begin
      Result := True;
      Shown := Shown or Device.Control.Visible;
    end;
end;

procedure TBrowserController.ToggleVirtualDevice(Sender: TObject);
begin
  var Exclusive, Shown: Boolean;
  if not VirtualDeviceState(Exclusive, Shown) then
    Exit;
  var ShowDevice := not Shown;
  var Visibility := TVirtualGamepadVisibility.Hide;
  var VisibilityName := 'hide';
  if ShowDevice then
  begin
    Visibility := TVirtualGamepadVisibility.Show;
    VisibilityName := 'show';
  end;
  var Storage := FState.Session.Storage;
  try
    var Ini := Storage.ReadConfig(Storage.ConfigFile('config'));
    try
      if Exclusive then
        Ini.WriteBool('General', 'HideVirtualPeripheral', not ShowDevice)
      else
        Ini.WriteString('General', 'VirtualGamepadVisibility', VisibilityName);
      Storage.WriteConfig(Ini);
    finally
      Ini.Free;
    end;
  except
    on E: Exception do
    begin
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
      Exit;
    end;
  end;
  if Exclusive then
    FState.Preferences.HideVirtualPeripheral := not ShowDevice
  else
    FState.Preferences.VirtualGamepadVisibility := Visibility;
  FView.SyncActivity;
  {$IFNDEF ISMOBILE}
  if Exclusive then
  begin
    var Context := Default(TSessionRuntimeContext);
    Context.Host := FPlatformHost;
    PlatformSessionHandler(FState.Input.SystemId).LayoutControls(Context);
  end;
  {$ENDIF}
end;

procedure TBrowserController.CoreGameActionClick(Sender: TObject);
begin
  var Actions: IEmulationGameActions;
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom or FState.Session.EmulationFaulted or
    not Supports(FState.Session.Emulation, IEmulationGameActions, Actions) then
    Exit;
  var Id := TMenuItem(Sender).TagString;
  for var Command in Actions.GetGameActions do
    if (Command.Id = Id) and Command.Enabled then
    begin
      try
        FState.Session.Emulation.ClearInput;
        Actions.ExecuteGameAction(Id);
        FView.UpdateFrame;
        FView.SyncActivity;
      except
        on E: Exception do
          ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
      end;
      Exit;
    end;
end;

procedure TBrowserController.RunDiscAction(const Action: TProc);
begin
  if Assigned(FDiscActionHandler) then
    FDiscActionHandler(Action)
  else
    Action();
end;

procedure TBrowserController.DiscMenuClick(Sender: TObject);
begin
  var Discs: IEmulationDiscControl;
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom or FState.Session.EmulationFaulted or
    not Supports(FState.Session.Emulation, IEmulationDiscControl, Discs) then
    Exit;
  try
    FState.Session.Emulation.ClearInput;
    var Index := TMenuItem(Sender).Tag;
    RunDiscAction(
      procedure
      begin
        if Index < 0 then
          Discs.EjectDisc
        else
          Discs.ChangeDisc(Index);
      end);
    FView.SyncActivity;
  except
    on E: Exception do
      ShowRetroMessage(FView, E.Message);
  end;
end;

procedure TBrowserController.OpenDiscClick(Sender: TObject);
begin
  var Discs: IEmulationDiscControl;
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom or FState.Session.EmulationFaulted or
    not Supports(FState.Session.Emulation, IEmulationDiscControl, Discs) then
    Exit;
  var Core := FState.Session.Emulation;
  var IsAlive := FState.Session.CallbackAlive;
  FState.Session.OpeningRom := True;
  FView.FormDeactivate(FView);
  FView.SyncActivity;
  try
    FState.Session.Storage.SelectRom(
      procedure(const Selection: TStorageSelection)
      begin
        if not IsAlive() then
          Exit;
        try
          try
            if Selection.Error <> '' then
              raise Exception.Create(Selection.Error);
            if not Selection.Cancelled and not FState.Session.SnapshotBusy and (FState.Session.Emulation = Core) then
            begin
              var Location := Selection.Location;
              RunDiscAction(
                procedure
                begin
                  Discs.OpenDisc(Location);
                end);
            end;
          except
            on E: Exception do
              ShowRetroMessage(FView, E.Message);
          end;
        finally
          FView.FinishFileSelection;
        end;
      end);
  except
    FView.FinishFileSelection;
    raise;
  end;
end;

procedure TBrowserController.LibraryPresentationChanged(Sender: TObject);
begin
  {$IFDEF MSWINDOWS}
  SetPictureAudioActive(FState.Browser.ViewingLibrary and FState.Browser.View.GamepadMode);
  {$ENDIF}
  {$IFNDEF ISMOBILE}
  if FState.Browser.ViewingLibrary and
    (FView.FullScreen <> (FState.Browser.View.GamepadMode and FState.Window.PictureFullScreen)) then
    FView.SwitchFullScreen;
  {$ENDIF}
  FView.FormResize(Sender);
end;

procedure TBrowserController.InitializeLibrary;
begin
  FState.Browser.View := TLibraryView.CreateLibrary(FView, FState.Session.Storage, FState.AchievementAccount);
  FState.Browser.View.Parent := FView.LibraryScreen;
  FState.Browser.View.Align := TAlignLayout.Client;
  FState.Browser.View.OnPresentationChanged := LibraryPresentationChanged;
  FState.Browser.View.OnPlay := FView.LibraryPlay;
  FState.Browser.View.OnStoreCurrentSnapshot := StoreCurrentSnapshot;
  {$IFNDEF ISMOBILE}
  FState.Browser.View.OnFullscreen := FView.FullscreenClick;
  {$ENDIF}
  FState.Browser.View.OnSettings := FView.SettingsClick;
  FState.Browser.View.OnOpen := FView.ButtonOpenClick;
  FState.Browser.View.OnOpenOpticalDisc := FView.ButtonOpenOpticalDiscClick;
  FView.LayoutClient.Visible := False;
  FState.Browser.ViewingLibrary := True;
  FView.ScreenTabs.ActiveTab := FView.LibraryScreen;
  FView.FormResize(FView);
end;

{$IFNDEF ISMOBILE}
procedure TBrowserController.InitializeDesktopViews;
begin
  FView.GameActionsButton.Visible := True;
  FView.GameActionsButton.OnClick := ShowGameActionsMenu;
  FView.GameActionsMenu.OnPopup := PrepareGameActionsMenu;
  FState.Browser.BackTool := FView.ButtonLibrary;
  FState.Browser.BackTool.OnClick := FView.LibraryBack;
  FView.ButtonCloseRom.Visible := False;
  FState.Browser.Tools[0] := FView.GamePause;
  FState.Browser.Tools[1] := TToolbarSplitButton.Create(FView);
  FState.Browser.Tools[1].Name := 'ToolbarSplitButtonSave';
  FState.Browser.Tools[3] := FView.GameFullscreen;
  FState.Browser.Tools[4] := FView.GameSettings;
  FState.Browser.Tools[1].Parent := FView.LayoutGameActions;
  FState.Browser.Tools[1].Width := 104;
  FState.Browser.Tools[0].OnClick := FView.PauseClick;
  FState.Browser.Tools[1].OnClick := FView.SaveStateClick;
  FState.Browser.Tools[3].OnClick := FView.FullscreenClick;
  FState.Browser.Tools[4].OnClick := FView.SettingsClick;
  GameplayButton(FState.Browser.Tools[1], Translate('Save'), IconSave, Translate('Quick save · F5'));
  FState.Browser.Tools[1].StylesData['text.Margins.Right'] := 32;
  FState.Browser.ScreenshotMenu := FView.ScreenshotMenu;
  FState.Browser.SaveMenu := FView.SaveSnapshotMenu;
  FState.Browser.LoadMenu := FView.LoadSnapshotMenu;
  for var Menu in [FState.Browser.ScreenshotMenu, FState.Browser.SaveMenu, FState.Browser.LoadMenu] do
    Menu.OnPopup := FView.PrepareGameplayMenu;
  FState.Browser.Tools[1].PopupMenu := FState.Browser.SaveMenu;
  FState.Browser.CoinTool := FView.GameInsertCoin;
  FState.Browser.CoinTool.OnClick := FView.InsertCoinClick;
  FState.Browser.HelpTool := FView.GameControlsHelp;
  FState.Browser.HelpTool.OnClick := FView.ControlsHelpClick;
  FState.Browser.GamePlatform := FView.GamePlatform;
  FState.Browser.GameStatus := FView.GameStatus;
  FState.Browser.GameFPS := FView.GameFPS;
  FState.Browser.GameAudio := FView.GameAudio;
  for var Tool in [FView.ButtonLibrary, FView.GamePause, FView.ButtonReset, FView.GameFullscreen, FView.GameSettings, FView.GameInsertCoin, FView.GameControlsHelp] do
  begin
    Tool.StylesData['text.Margins.Left'] := 36;
    Tool.StylesData['text.Margins.Right'] := 10;
  end;
  FormStyles.RelocalizeUI(FView.GameScreen, 'en');
  FView.LayoutHead.OnResize := FView.FormResize;
  FView.FormResize(FView);
end;
{$ENDIF}

procedure TBrowserController.LibraryPlay(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or (FState.Browser.View.Selected = nil) or FState.Session.OpeningRom then
    Exit;

  FState.Session.ReportLaunchSource := 'library';
  var Game := FState.Browser.View.Selected;
  var Snapshot := FState.Browser.View.SnapshotName;
  try
    FView.LoadRom(Game.FileInfo.Location, Game.Title, Snapshot <> '', Snapshot, Game.SystemId);
  except
    on E: Exception do
      ShowRetroMessage(FView, Translate('Unable to open game: ') + TranslateCoreMessage(E.Message));
  end;
end;

procedure TBrowserController.ResumeLibraryGame(Sender: TObject);
begin
  if not FState.Browser.ViewingLibrary or (FState.Session.Emulation = nil) or
    FState.Session.OpeningRom or FState.Session.SnapshotBusy or FState.Session.EmulationFaulted or
    (FState.Settings.View <> nil) or RetroDialogVisible(FView) then
    Exit;

  // Return to the paused core, even if a different library card is selected.
  FState.Input.SuppressInputUntilRelease := True;
  if FState.Browser.View.GamepadMode then
    PictureTransition(FState.Browser.View, ptScreen);
  FState.Browser.View.Visible := False;
  FState.Browser.ViewingLibrary := False;
  FView.ScreenTabs.ActiveTab := FView.GameScreen;
  FView.LayoutClient.Visible := True;
  FView.LayoutClient.SetFocus;
  FState.Session.UserPaused := False;
  FState.Session.AutoPaused := False;
  {$IFNDEF ISMOBILE}
  if FView.FullScreen <> FState.Window.PausedGameFullScreen then
    FView.SwitchFullScreen;
  try
    FState.Session.Emulation.Resume;
  except
    on E: Exception do
    begin
      FView.StopOnError;
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
      Exit;
    end;
  end;
  {$ENDIF}
  FView.SyncActivity;
end;

procedure TBrowserController.CloseLibraryGame(Sender: TObject);
begin
  if FState.Browser.ViewingLibrary and (FState.Session.Emulation <> nil) and
    not FState.Session.OpeningRom and not FState.Session.SnapshotBusy then
    FView.ButtonCloseRomClick(FView);
end;

procedure TBrowserController.LibraryBack(Sender: TObject);
var
  PauseError: string;
begin
  if (FState.Browser.View = nil) or FState.Session.SnapshotBusy then
    Exit;

  var LeavingGame := not FState.Browser.ViewingLibrary;
  {$IFNDEF ISMOBILE}
  if LeavingGame then
    FState.Window.PausedGameFullScreen := FView.FullScreen;
  {$ENDIF}
  FView.FormDeactivate(FView);
  if FState.Session.Emulation <> nil then
  begin
    if not FState.Session.EmulationFaulted then
    try
      FState.Session.Emulation.Pause;
    except
      on E: Exception do
      begin
        PauseError := E.Message;
        FState.Session.LastReportError := E.Message;
        FState.Session.EmulationFaulted := True;
      end;
    end;
  end;
  if LeavingGame and FState.Browser.View.GamepadMode then
    PictureTransition(FView.ScreenTabs, ptScreen, -1);
  FView.LayoutClient.Visible := False;
  FView.ScreenTabs.ActiveTab := FView.LibraryScreen;
  FState.Browser.View.Visible := True;
  if FState.Session.Emulation <> nil then
  begin
    var ResumeAction: TNotifyEvent := nil;
    var Completion: IEmulationCompletion;
    if not FState.Session.EmulationFaulted and
      not (Supports(FState.Session.Emulation, IEmulationCompletion, Completion) and Completion.IsFinished) then
      ResumeAction := ResumeLibraryGame;
    FState.Browser.View.SetRunningGame(FState.Session.RomDisplayName, CurrentGameFrame, ResumeAction, CloseLibraryGame);
  end
  else
    FState.Browser.View.SetRunningGame('', nil, nil, nil);
  FState.Browser.View.CloseDetails;
  if LeavingGame then
    FState.Browser.View.PictureReturned;
  var LanguageRefreshed := FState.Browser.PendingLanguage <> '';
  if LanguageRefreshed then
  begin
    FState.Browser.View.ApplyLanguage(FState.Browser.PendingLanguage);
    FState.Browser.PendingLanguage := '';
  end;
  if FState.Browser.ReloadPending then
  begin
    FState.Browser.View.ApplyPreferences;
    FState.Browser.View.Reload;
    FState.Browser.ReloadPending := False;
  end
  else if not LanguageRefreshed then
    FState.Browser.View.RefreshSnapshots;
  FState.Browser.View.BringToFront;
  FState.Browser.ViewingLibrary := True;
  if LeavingGame then
    LibraryPresentationChanged(FState.Browser.View);
  FView.SyncActivity;
  if PauseError <> '' then
    ShowRetroMessage(FView, TranslateCoreMessage(PauseError));
  if LeavingGame then
    FView.AutosaveOnExit;
end;

procedure TBrowserController.UpdateGameChrome;
begin
  if FState.Session.SnapshotBusy or (csDestroying in FView.ComponentState) then
    Exit;
  if (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted then
    FView.StatusDot.Fill.Color := $FFFF6B6B
  else if FState.Session.UserPaused or FState.Session.AutoPaused or FState.Session.Emulation.IsPaused then
    FView.StatusDot.Fill.Color := $FFFFB43B
  else
    FView.StatusDot.Fill.Color := $FF7ED94C;

  if FState.Browser.GamePlatform <> nil then
  begin
    if FState.Session.Emulation <> nil then
      FState.Browser.GamePlatform.Text := FState.Session.PlatformTitle
    else
      FState.Browser.GamePlatform.Text := LibrarySystemName(FState.Input.SystemId);
  end;
  if FState.Browser.GameStatus <> nil then
  begin
    FState.Browser.GameStatus.Visible := not FView.FullScreen;
    if FState.Session.Emulation <> nil then
      if FState.Session.Emulation.Config.AudioEnabled and (FState.Session.Emulation.Config.AudioVolume > 0) and not FState.Session.SoundErrorShown then
        FState.Browser.GameAudio.Text := Translate('Audio on')
      else
        FState.Browser.GameAudio.Text := Translate('Audio off');
  end;

  {$IFNDEF ISMOBILE}
  FView.LayoutHead.Visible := (FState.Browser.View <> nil) and not FView.FullScreen;
  {$ENDIF}

  {$IFDEF ISMOBILE}
  var Overlay := FView.LayoutMobileMenuOverlay;
  if FView.ScreenTabs.ActiveTab <> FView.GameScreen then
    Overlay.Visible := False;
  FView.LayoutMobileMenuTrigger.Visible := not Overlay.Visible and
    (FState.Session.Emulation <> nil) and not FState.Browser.ViewingLibrary and
    not FState.Session.OpeningRom and (FState.Help.View = nil) and (FState.Settings.View = nil);
  if Overlay.Visible then
  begin
    var Portrait := FView.LayoutClient.Height >= FView.LayoutClient.Width;
    if Portrait <> FMenuPortrait then
    begin
      FMenuPortrait := Portrait;
      var Item: TMenuItem := nil;
      if FMenuFocus <> nil then
        Item := FMenuFocus.TagObject as TMenuItem;
      if FMenuPortrait and (FMenuParent = nil) and (Item <> nil) then
        FMenuTab := Item.Tag;
      RenderMobileMenu(FMenuParent, Item);
    end
    else
      SizeMobileMenu;
  end;
  {$ENDIF}

  if FState.Browser.CoinTool <> nil then
  begin
    var WasVisible := FState.Browser.CoinTool.Visible;
    FState.Browser.CoinTool.Visible := (FState.Session.Emulation <> nil) and FState.Session.Emulation.HasCoinAcceptor;
    FState.Browser.CoinTool.Enabled := FState.Browser.CoinTool.Visible and not FState.Session.EmulationFaulted and not FState.Session.OpeningRom and
      not FState.Browser.ViewingLibrary and (FState.Settings.View = nil) and (FState.Help.View = nil);
    if WasVisible <> FState.Browser.CoinTool.Visible then
      FView.FormResize(FView);
  end;
  if FState.Browser.ScreenshotTool <> nil then
  begin
    var InputContext := Default(TInputRuntimeContext);
    InputContext.Host := FPlatformHost;
    if PlatformInputHandler(FState.Input.SystemId).KeyPolicy(InputContext).ReserveCaptureShortcuts then
      FState.Browser.ScreenshotTool.Hint := Translate('Take screenshot')
    else
      FState.Browser.ScreenshotTool.Hint := Translate('Take screenshot · F8');
  end;
  if FState.Browser.HelpTool <> nil then
  begin
    var InputContext := Default(TInputRuntimeContext);
    InputContext.Host := FPlatformHost;
    var Policy := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(InputContext);
    FState.Browser.HelpTool.Hint := Translate('Controls and shortcuts') + ' · ' + Policy.ControlsHelpKey;
    if FState.Browser.HelpTool.Text <> '' then
      FState.Browser.HelpTool.Text := Policy.ControlsHelpKey;
    FState.Browser.HelpTool.Enabled := (FState.Session.Emulation <> nil) and not FState.Session.OpeningRom and not FState.Help.Closing;
    if FState.Help.View <> nil then
      FState.Browser.HelpTool.StyleLookup := 'buttonstyle_accent'
    else
      FState.Browser.HelpTool.StyleLookup := 'buttonstyle';
    var Color: TAlphaColor := ThemeAccentTextColor;
    if FState.Help.View <> nil then
      Color := ThemeBackgroundColor;
    FState.Browser.HelpTool.TextSettings.FontColor := Color;
    if FState.Browser.HelpTool.Children <> nil then
      for var Child in FState.Browser.HelpTool.Children do
        if Child is FMX.Objects.TPath then
          FMX.Objects.TPath(Child).Stroke.Color := Color;
  end;

  {$IFNDEF ISMOBILE}
  if FView.FullScreen then
  begin
    // SyncActivity and frame/status updates can make controls visible again.
    // Hide game chrome while retaining the pause overlay.
    if FView.LayoutClient.Children <> nil then
      for var Child in FView.LayoutClient.Children do
        if (Child is TControl) and (Child <> FView.ImageCanvas) and (Child <> FView.RectangleBG) and (Child <> FView.LabelPaused) then
          TControl(Child).Visible := False;
    FView.ImageLogo.Visible := False;
  end;
  {$ENDIF}

  FView.UpdatePauseOverlay;
end;

procedure TBrowserController.SetStatus(const Text: string);
begin
  FView.Caption := AppName;

  {$IFDEF ISMOBILE}
  FView.LabelStatus.Text := Text;
  {$ELSE}

  FView.LabelStatus.Text := Text;
  if not FState.Session.SnapshotBusy and (FState.Session.Emulation <> nil) then
    FView.LabelStatus.Text := FState.Session.RomDisplayName;
  FView.UpdateGameChrome;
  if FState.Browser.View <> nil then
    FView.FormResize(FView);
  {$ENDIF}
end;

procedure TBrowserController.LayoutClientClick(Sender: TObject);
begin
  FView.LayoutClient.SetFocus;
end;

procedure TBrowserController.LayoutClientDblClick(Sender: TObject);
begin
  var Touch: IEmulationTouchInput;
  if Supports(FState.Session.Emulation, IEmulationTouchInput, Touch) and Touch.UsesTouch then
    Exit;
  {$IFNDEF ISMOBILE}
  FView.SwitchFullScreen;
  {$ENDIF}
end;

end.

