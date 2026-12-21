unit RM.Controllers.Window;

{$I ..\RM.Mobile.inc}

interface

uses
  System.Types, FMX.Forms, RM.Controllers.Base, RM.Window.Layout;

type
  TWindowController = class(TMainController)
  private
    FApplyingSystemUI: Boolean;
    {$IFDEF ISMOBILE}
    FSafeAreaInsets: TRectF;
    function UsesFullDisplay: Boolean;
    procedure ApplySafeAreaInsets;
    {$ENDIF}
    function LayoutContext: TWindowLayoutContext;
  public
    procedure FormResize(Sender: TObject);
    procedure SyncLibrarySystemUI;
    procedure ApplyControlInset;
    procedure FormSafeAreaChanged(Sender: TObject; const AInsets: TRectF);
    {$IFNDEF ISMOBILE}
    procedure RestoreWindowState;
    procedure SaveWindowState;
    procedure FullscreenClick(Sender: TObject);
    procedure SwitchFullScreen;
    {$ENDIF}
  end;

implementation

{$IF Defined(LINUX)}
// FMX.Platform.Linux reads MAINICON as PNG RCDATA when creating each window.
{$R '..\RetroMul.dres'}
{$ENDIF}

uses
  System.SysUtils, System.Classes, System.IniFiles, System.Math, System.UITypes,
  FMX.Types, FMX.Objects, FMX.StdCtrls, FMX.Layouts, FMX.Platform, RM.Toolbar,
  RM.Styles, RM.Input.Runtime
  {$IFDEF IOS}
    , FMX.Helpers.iOS, iOSapi.UIKit
  {$ENDIF}
  {$IFDEF ISMOBILE}
    , RM.Settings
  {$ENDIF}
  {$IFDEF ANDROID}
    , Androidapi.Helpers, Androidapi.JNI.App, Androidapi.JNI.Embarcadero,
    Androidapi.JNI.GraphicsContentViewText, Androidapi.JNI.Os,
    FMX.Helpers.Android
  {$ENDIF}
  {$IFDEF MSWINDOWS}
    , Winapi.Windows, Winapi.MultiMon, FMX.Platform.Win, FMX.Helpers.Win
  {$ENDIF};

function TWindowController.LayoutContext: TWindowLayoutContext;
begin
  Result := Default(TWindowLayoutContext);
  Result.Host := FPlatformHost;
end;

{$IFDEF ANDROID}
procedure ApplyAndroidDisplayCutout(FullDisplay: Boolean);
begin
  if TJBuild_VERSION.JavaClass.SDK_INT < 28 then
    Exit;
  CallInUIThread(
    procedure
    begin
      var Window := TAndroidHelper.Activity.getWindow;
      var Attributes := Window.getAttributes;
      var CutoutMode := TJWindowManager_LayoutParams.JavaClass.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT;
      if FullDisplay then
        if TJBuild_VERSION.JavaClass.SDK_INT >= 30 then
          CutoutMode := TJWindowManager_LayoutParams.JavaClass.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        else
          CutoutMode := TJWindowManager_LayoutParams.JavaClass.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
      if Attributes.layoutInDisplayCutoutMode <> CutoutMode then
      begin
        Attributes.layoutInDisplayCutoutMode := CutoutMode;
        Window.setAttributes(Attributes);
      end;
    end);
end;
{$ENDIF}

{$IFDEF ISMOBILE}

function TWindowController.UsesFullDisplay: Boolean;
begin
  var ActiveTab := FView.ScreenTabs.ActiveTab;
  Result := (ActiveTab = FView.GameScreen) or (ActiveTab = FView.LibraryScreen) or
    (ActiveTab = FView.SettingsScreen);
end;

procedure TWindowController.ApplySafeAreaInsets;
begin
  if (FView.ScreenTabs.ActiveTab = FView.SettingsScreen) and (FState.Settings.View <> nil) then
    FState.Settings.View.SetSidebarInset(FSafeAreaInsets.Left);
  var Insets := FSafeAreaInsets;
  if UsesFullDisplay then
    Insets := TRectF.Empty;
  if FView.Padding.Rect = Insets then
    Exit;
  FView.Padding.Rect := Insets;
  FView.FormResize(FView);
end;
{$ENDIF}

{$IFDEF IOS}

procedure ApplyIOSOrientations(const Orientations: TFormOrientations);
begin
  if not TOSVersion.Check(16) then
  begin
    // FMX checks the old mask before requesting rotation. Call the screen
    // service before the FormFactor setter has already stored the new mask.
    var ScreenService: IFMXScreenService;
    if TPlatformServices.Current.SupportsPlatformService(IFMXScreenService, ScreenService) then
    begin
      ScreenService.SetSupportedScreenOrientations(Orientations);
      Exit;
    end;
  end;
  Application.FormFactor.Orientations := Orientations;
  if not TOSVersion.Check(16) then
    Exit;
  var Window := SharedApplication.keyWindow;
  if (Window = nil) or (Window.rootViewController = nil) then
    Exit;
  Window.rootViewController.setNeedsUpdateOfSupportedInterfaceOrientations;
  if (Window.windowScene <> nil) and not (TFormOrientation.Portrait in Orientations) then
  begin
    var Prefs := TUIWindowSceneGeometryPreferencesIOS.Create;
    try
      Prefs.setInterfaceOrientations(UIInterfaceOrientationMaskLandscape);
      Window.windowScene.requestGeometryUpdateWithPreferences(Prefs, nil);
    finally
      Prefs.release;
    end;
  end;
end;
{$ENDIF}

procedure TWindowController.SyncLibrarySystemUI;
begin
  if FApplyingSystemUI or (csDestroying in FView.ComponentState) then
    Exit;
  {$IFDEF ISMOBILE}
  FApplyingSystemUI := True;
  try
    var SettingsActive := FView.ScreenTabs.ActiveTab = FView.SettingsScreen;
    var Playing := (FState.Session.Emulation <> nil) and
      not FState.Session.EmulationFaulted and not FState.Session.OpeningRom and
      not FState.Browser.ViewingLibrary and (FState.Settings.View = nil) and
      (FState.Help.View = nil) and not FView.HelpPageActive and not FState.Session.Reporting;
    var Orientations: TFormOrientations;
    if Playing or SettingsActive then
      Orientations := [TFormOrientation.Portrait, TFormOrientation.Landscape,
          TFormOrientation.InvertedPortrait, TFormOrientation.InvertedLandscape]
    else
      Orientations := [TFormOrientation.Landscape, TFormOrientation.InvertedLandscape];
    if Application.FormFactor.Orientations <> Orientations then
      {$IFDEF IOS}
      ApplyIOSOrientations(Orientations);
      {$ELSE}
    Application.FormFactor.Orientations := Orientations;
      {$ENDIF}
    if not FView.Visible or not FView.IsHandleAllocated then
      Exit;
    // Mobile screens share a single fullscreen form across tab changes.
    FView.FullScreen := True;
    {$IFDEF ANDROID}
    var Manager := TJFMXNativeActivity.Wrap(TAndroidHelper.Activity).getFullScreenManager;
    if Manager.getStatusBarVisibility then
      Manager.setStatusBarVisibility(False);
    ApplyAndroidDisplayCutout(UsesFullDisplay);
    {$ENDIF}
    var SafeArea: IFMXWindowSafeAreaService;
    if TPlatformServices.Current.SupportsPlatformService(IFMXWindowSafeAreaService, SafeArea) then
      FSafeAreaInsets := SafeArea.GetSafeAreaInsets(FView);
    ApplySafeAreaInsets;
  finally
    FApplyingSystemUI := False;
  end;
  {$ENDIF}
end;

procedure TWindowController.FormResize(Sender: TObject);
begin
  if csDestroying in FView.ComponentState then
    Exit;
  SyncLibrarySystemUI;

  if (FState.Browser.BackTool <> nil) and (FState.Browser.HelpTool <> nil) then
  begin
    var HasCoin := (FState.Browser.CoinTool <> nil) and FState.Browser.CoinTool.Visible;
    var Narrow := FView.LayoutHead.Width < IfThen(HasCoin, 1420, 1220);
    var Compact := FView.LayoutHead.Width < IfThen(HasCoin, 820, 740);
    var ActionLayout := FView.LayoutGameActions;
    var Identity := FView.LayoutGameIdentity;
    ActionLayout.BeginUpdate;
    var Actions: TArray<TButton> := [
        FState.Browser.Tools[0], FView.ButtonReset, FState.Browser.Tools[1],
        FState.Browser.Tools[3], FState.Browser.Tools[4], FState.Browser.HelpTool, FView.GameActionsButton];
    var Widths: TArray<Single> := [130, 130, 164, 44, 44, 88, 60];
    if HasCoin then
    begin
      Actions := [
          FState.Browser.Tools[0], FView.ButtonReset, FState.Browser.CoinTool, FState.Browser.Tools[1],
          FState.Browser.Tools[3], FState.Browser.Tools[4], FState.Browser.HelpTool, FView.GameActionsButton];
      Widths := [130, 130, 188, 164, 44, 44, 88, 60];
    end;
    if Narrow and Compact then
    begin
      var Minimum: Single := 0;
      for var i := 0 to High(Actions) do
      begin
        Widths[i] := 32;
        if Actions[i] is TToolbarSplitButton then
          Widths[i] := 48;
        if i = 0 then
          Widths[i] := 58;
        Minimum := Minimum + Widths[i];
      end;
      var Extra := Max(0, (FView.LayoutHead.Width - 16 - (Length(Actions) - 1) * 6 - Minimum) / Length(Actions));
      for var i := 0 to High(Widths) do
        Widths[i] := Widths[i] + Extra;
    end;
    var Total: Single := (Length(Actions) - 1) * 8;
    for var W in Widths do
      Total := Total + W;
    FView.LayoutHead.Padding.Rect := TRectF.Create(8, 8, 8, 8);
    FView.LayoutHead.Height := IfThen(Narrow, 112, 64);
    ActionLayout.Align := TAlignLayout.Right;
    ActionLayout.Width := Total;
    ActionLayout.Margins.Rect := TRectF.Create(16, 4, 0, 4);
    if Narrow then
    begin
      ActionLayout.Align := TAlignLayout.Bottom;
      ActionLayout.Height := 40;
      ActionLayout.Margins.Rect := TRectF.Create(0, 8, 0, 0);
    end;
    Identity.Align := TAlignLayout.Client;
    FState.Browser.BackTool.Align := TAlignLayout.Left;
    FState.Browser.BackTool.Width := 156;
    FState.Browser.BackTool.Margins.Rect := TRectF.Create(0, 4, 20, 4);
    FView.LabelStatus.Align := TAlignLayout.Top;
    FView.LabelStatus.Height := 26;
    FState.Browser.GamePlatform.Align := TAlignLayout.Client;
    for var i := 0 to High(Actions) do
    begin
      var W := Widths[i];
      if Narrow and not Compact then
      begin
        W := (FView.LayoutHead.Width - 16 - (Length(Actions) - 1) * 6) / Length(Actions);
        if i = 0 then
          W := Max(32, W) + 26
        else
          W := Max(32, W - 26 / (Length(Actions) - 1));
      end;
      Actions[i].Parent := ActionLayout;
      Actions[i].Align := TAlignLayout.Left;
      Actions[i].Width := W;
      Actions[i].Margins.Rect := TRectF.Create(0, 0, IfThen(Narrow, 6, 8), 0);
      if I = High(Actions) then
        Actions[I].Margins.Right := 0;
      Actions[i].Position.X := I * 200; // Left-alignment ordering key.
    end;
    ActionLayout.EndUpdate;
    if (FState.Session.Emulation <> nil) and (FState.Session.UserPaused or FState.Session.AutoPaused) then
      FState.Browser.Tools[0].Text := Translate('Resume')
    else
      FState.Browser.Tools[0].Text := Translate('Pause');
    FView.ButtonReset.Text := Translate('Reset');
    FState.Browser.Tools[1].Text := Translate('Save');
    if HasCoin then
      FState.Browser.CoinTool.Text := Translate('Insert coin');
    FState.Browser.Tools[3].Text := '';
    FState.Browser.Tools[4].Text := '';
    var InputContext := Default(TInputRuntimeContext);
    InputContext.Host := FPlatformHost;
    FState.Browser.HelpTool.Text := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(InputContext).ControlsHelpKey;
    for var i := 0 to High(Actions) do
    begin
      if Compact or ((Actions[i] = FState.Browser.CoinTool) and (Actions[i].Width < 180)) then
        Actions[i].Text := '';
      if Actions[i].Children <> nil then
        for var Child in Actions[i].Children do
          if Child is FMX.Objects.TPath then
          begin
            var Icon := FMX.Objects.TPath(Child);
            Icon.BeginUpdate;
            try
              Icon.Margins.Rect := TRectF.Empty;
              if Actions[i].Text = '' then
                // Right-aligned menu arrows already reserve their own width.
                Icon.Align := TAlignLayout.Center
              else
              begin
                Icon.Align := TAlignLayout.LeftCenter;
                Icon.Margins.Left := 12;
              end;
              Icon.Width := 20;
              Icon.Height := 20;
            finally
              Icon.EndUpdate;
            end;
          end;
    end;
  end;
  ResizePlatformControls(LayoutContext);
  {$IFNDEF ISMOBILE}
  if PlatformWindowLayout(FState.Input.SystemId).UseDesktopViewport or
    ((FState.Input.Gamepad <> nil) and FState.Input.Gamepad.Visible) then
    PlatformWindowLayout(FState.Input.SystemId).Arrange(LayoutContext);
  {$ENDIF}
  {$IFDEF ISMOBILE}
  PlatformWindowLayout(FState.Input.SystemId).Arrange(LayoutContext);
  if FView.LayoutMobileMenuOverlay.Visible then
    FView.UpdateGameChrome;
  {$ENDIF}
end;

procedure TWindowController.ApplyControlInset;
begin
  ApplyPlatformControlInset(LayoutContext);
end;

procedure TWindowController.FormSafeAreaChanged(Sender: TObject; const AInsets: TRectF);
begin
  {$IFDEF ISMOBILE}
  FSafeAreaInsets := AInsets;
  if not FApplyingSystemUI then
    ApplySafeAreaInsets;
  {$ELSE}
  FView.Padding.Rect := AInsets;
  FView.FormResize(FView);
  {$ENDIF}
end;

{$IFNDEF ISMOBILE}
procedure TWindowController.RestoreWindowState;
  {$IFDEF MSWINDOWS}

  procedure RestorePlacement(Ini: TMemIniFile; Maximized: Boolean);
  begin
    if not (Ini.ValueExists('Window', 'Left') and Ini.ValueExists('Window', 'Top') and
      Ini.ValueExists('Window', 'Width') and Ini.ValueExists('Window', 'Height')) then
      Exit;

    var X := Ini.ReadInteger('Window', 'Left', 0);
    var Y := Ini.ReadInteger('Window', 'Top', 0);
    var W := Ini.ReadInteger('Window', 'Width', 0);
    var H := Ini.ReadInteger('Window', 'Height', 0);

    if (W <= 0) or (H <= 0) or (W > 1000000) or (H > 1000000) or
      (Abs(Int64(X)) > 1000000) or (Abs(Int64(Y)) > 1000000) then
      Exit;

    var Bounds := TRect.Create(X, Y, X + W, Y + H);
    var Monitor := Default(TMonitorInfo);
    Monitor.cbSize := SizeOf(Monitor);
    if not GetMonitorInfo(MonitorFromRect(@Bounds, MONITOR_DEFAULTTONEAREST), @Monitor) then
      Exit;

    var Wnd := WindowHandleToPlatform(FView.Handle).Wnd;
    var Scale := FMX.Helpers.Win.GetWndScale(Wnd);
    if Scale <= 0 then
      Scale := 1;
    W := Min(Max(W, Round(FView.Constraints.MinWidth * Scale)), Monitor.rcWork.Width);
    H := Min(Max(H, Round(FView.Constraints.MinHeight * Scale)), Monitor.rcWork.Height);
    X := EnsureRange(X, Monitor.rcWork.Left, Monitor.rcWork.Right - W);
    Y := EnsureRange(Y, Monitor.rcWork.Top, Monitor.rcWork.Bottom - H);
    Bounds := TRect.Create(X, Y, X + W, Y + H);

    // WINDOWPLACEMENT uses workspace coordinates, not screen coordinates.
    OffsetRect(Bounds, Monitor.rcMonitor.Left - Monitor.rcWork.Left, Monitor.rcMonitor.Top - Monitor.rcWork.Top);
    var Placement := Default(TWindowPlacement);
    Placement.length := SizeOf(Placement);
    Placement.rcNormalPosition := Bounds;
    if Maximized then
      Placement.showCmd := SW_SHOWMAXIMIZED
    else
      Placement.showCmd := SW_SHOWNORMAL;
    FView.Position := TFormPosition.Designed;
    SetWindowPlacement(Wnd, @Placement);
  end;
  {$ENDIF}

begin
  var Ini := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
  try
    var Picture := FState.Browser.ViewingLibrary and (FState.Browser.View <> nil) and
      FState.Browser.View.GamepadMode;
    FState.Window.PictureFullScreen := Ini.ReadBool('Window', 'BigPictureFullScreen',
      Picture and Ini.ReadBool('Window', 'FullScreen', False));
    var FullScreen := Picture and FState.Window.PictureFullScreen;
    {$IFDEF MSWINDOWS}
    // Maximizing during the initial Show would keep fullscreen inside
    // the work area. Restore that state only when leaving fullscreen.
    var Maximized := Ini.ReadBool('Window', 'Maximized', False);
    RestorePlacement(Ini, Maximized and not FullScreen);
    {$ENDIF}
    if FullScreen and not FView.FullScreen then
    begin
      FView.SwitchFullScreen;
      {$IFDEF MSWINDOWS}
      if FView.FullScreen and Maximized then
      begin
        FState.Window.FullScreenWindowState := TWindowState.wsMaximized;
        FState.Window.FullScreenPlacement.showCmd := SW_SHOWMAXIMIZED;
      end;
      {$ENDIF}
    end;
  finally
    Ini.Free;
  end;
end;

procedure TWindowController.SaveWindowState;
  {$IFDEF MSWINDOWS}

  procedure SavePlacement(Ini: TMemIniFile);
  begin
    var Placement := Default(TWindowPlacement);
    Placement.length := SizeOf(Placement);
    // Keep the normal restore rectangle independent of the fullscreen flag.
    if FView.FullScreen then
    begin
      Placement := FState.Window.FullScreenPlacement;
      if Placement.length = 0 then
        Exit;
    end
    else if not GetWindowPlacement(WindowHandleToPlatform(FView.Handle).Wnd, @Placement) then
      Exit;

    var Bounds := Placement.rcNormalPosition;
    if (Bounds.Width <= 0) or (Bounds.Height <= 0) then
      Exit;

    var Monitor := Default(TMonitorInfo);
    Monitor.cbSize := SizeOf(Monitor);
    if GetMonitorInfo(MonitorFromRect(@Bounds, MONITOR_DEFAULTTONEAREST), @Monitor) then
      OffsetRect(Bounds, Monitor.rcWork.Left - Monitor.rcMonitor.Left,
        Monitor.rcWork.Top - Monitor.rcMonitor.Top);
    var Maximized := (Placement.showCmd = SW_SHOWMAXIMIZED) or
      ((Placement.showCmd = SW_SHOWMINIMIZED) and ((Placement.flags and WPF_RESTORETOMAXIMIZED) <> 0));
    Ini.WriteInteger('Window', 'Left', Bounds.Left);
    Ini.WriteInteger('Window', 'Top', Bounds.Top);
    Ini.WriteInteger('Window', 'Width', Bounds.Width);
    Ini.WriteInteger('Window', 'Height', Bounds.Height);
    Ini.WriteBool('Window', 'Maximized', Maximized);
  end;
  {$ENDIF}

begin
  if not FState.Window.WindowStateRestored or (FState.Session.Storage = nil) then
    Exit;

  var Ini := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
  try
    {$IFDEF MSWINDOWS}
    SavePlacement(Ini);
    {$ENDIF}
    Ini.DeleteKey('Window', 'FullScreen');
    if FState.Window.PictureFullScreen or Ini.ValueExists('Window', 'BigPictureFullScreen') then
      Ini.WriteBool('Window', 'BigPictureFullScreen', FState.Window.PictureFullScreen);
    FState.Session.Storage.WriteConfig(Ini);
    FState.Window.WindowStateSaved := True;
  finally
    Ini.Free;
  end;
end;

procedure TWindowController.FullscreenClick(Sender: TObject);
begin
  FView.SwitchFullScreen;
end;

procedure TWindowController.SwitchFullScreen;
begin
  if (not FState.Browser.ViewingLibrary and (FState.Session.Emulation = nil)) or
    (FState.Settings.View <> nil) or (FState.Help.View <> nil) then
    Exit;
  var Picture := FState.Browser.ViewingLibrary and (FState.Browser.View <> nil) and
    FState.Browser.View.GamepadMode;
  // The standard library may leave fullscreen when returning from a game.
  if FState.Browser.ViewingLibrary and not Picture and not FView.FullScreen then
    Exit;
  if not FView.FullScreen then
    FState.Browser.FullScreenPadding := FView.Padding.Rect;

  {$IFDEF MSWINDOWS}
  if not FView.FullScreen then
  begin
    FState.Window.FullScreenBorderStyle := FView.BorderStyle;
    FState.Window.FullScreenWindowState := FView.WindowState;
    FState.Window.FullScreenPlacement := Default(TWindowPlacement);
    FState.Window.FullScreenPlacement.length := SizeOf(FState.Window.FullScreenPlacement);
    if not GetWindowPlacement(WindowHandleToPlatform(FView.Handle).Wnd, @FState.Window.FullScreenPlacement) then
      FState.Window.FullScreenPlacement.length := 0;
  end;
  {$ENDIF}

  FView.FullScreen := not FView.FullScreen;

  {$IFDEF MSWINDOWS}
  if not FView.FullScreen then
  begin
    // FMX skips restoring the frame when the first fullscreen entry is from
    // a maximized window, because its saved normal size is still empty.
    FView.BorderStyle := FState.Window.FullScreenBorderStyle;
    FView.WindowState := FState.Window.FullScreenWindowState;
    // Restoring BorderStyle recreates the HWND. Preserve its normal restore
    // rectangle too, including when fullscreen was entered while maximized.
    if FState.Window.FullScreenPlacement.length <> 0 then
      SetWindowPlacement(WindowHandleToPlatform(FView.Handle).Wnd, @FState.Window.FullScreenPlacement);
    FView.UpdateSystemBackdropType;
  end;
  {$ENDIF}

  if Picture then
    FState.Window.PictureFullScreen := FView.FullScreen;
  if FView.FullScreen then
    FView.Padding.Rect := TRectF.Empty
  else
    FView.Padding.Rect := FState.Browser.FullScreenPadding;

  if FView.FullScreen and not FState.Browser.ViewingLibrary then
  begin
    FView.LayoutClient.Cursor := crNone;
    FView.LayoutClient.SetFocus;
  end
  else
    FView.LayoutClient.Cursor := crDefault;
  FView.SyncActivity;
  FState.Input.SuppressInputUntilRelease := True;
end;
{$ENDIF}

end.

