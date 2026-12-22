unit RM.Controllers.Settings;

{$I ..\RM.Mobile.inc}

interface

uses
  System.SysUtils, RM.Platforms.Presentation, RM.Controllers.Base,
  RM.Settings.Runtime, RM.ScreenScraper;

type
  TSettingsController = class(TMainController)
  private
    function RuntimeContext: TSettingsRuntimeContext;
    procedure SelectCurrentConfig;
    procedure ControlsApplied(Sender: TObject);
    procedure LibraryCatalogChanged(Sender: TObject);
    procedure LaunchHiddenGame(Sender: TObject; const Game: THiddenLibraryGame);
    procedure CloseSettings(const AfterClose: TProc = nil);
  public
    procedure Load;
    procedure Save;
    procedure SettingsClick(Sender: TObject);
    procedure SettingsApplied(Sender: TObject);
    procedure SettingsClose(Sender: TObject);
    procedure ControlsHelpClick(Sender: TObject);
    procedure ControlsHelpClose(Sender: TObject);
    procedure ControlsHelpSettings(Sender: TObject);
    procedure CloseControlsHelp(OpenSettings: Boolean = False);
  end;

implementation

uses
  RM.PictureAudio, RM.PictureMotion, System.Classes, System.Math, System.UITypes,
  FMX.Types, RM.Gamepad, RM.Controls.Lifetime, RM.Input.Runtime, RM.Settings,
  RM.ControlsHelp, RM.Styles, RM.Dialogs, RM.Gamepad.Base, RM.Main.State,
  Core.Emulation, Core.Storage, Core.Audio.Output, PCM.Audio.Backend, RA.Account,
  RA.Protocol;

function TSettingsController.RuntimeContext: TSettingsRuntimeContext;
begin
  Result := Default(TSettingsRuntimeContext);
  Result.Host := FPlatformHost;
end;

procedure TSettingsController.Load;
begin
  var Ini := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
  try
    var AccountSettings := TRAAccountSettings.Read(Ini);
    var Credentials := FState.AchievementAccount.Credentials;
    if (Credentials.Token = '') or not SameText(Credentials.UserName, AccountSettings.UserName) then
      FState.AchievementAccount.Credentials := ReadRAStoredCredentials(Ini);

    var PreviousLanguage := FormStyles.Lang.Lang;
    var FirstLaunch := not Ini.ValueExists('General', 'Language');
    var Language := Ini.ReadString('General', 'Language', 'en');
    if FirstLaunch then
      Language := FView.DetectSystemLanguage;
    var Translation: TStringList := nil;
    var TranslationError := '';
    try
      try
        Translation := FormStyles.LoadTranslation(FState.Session.Storage,
          Ini.ReadString('General', 'TranslationFile', '').Trim, Language);
      except
        on E: Exception do
          TranslationError := E.Message;
      end;
      FormStyles.SetLanguage(Language, Translation);
    finally
      Translation.Free;
    end;
    if FirstLaunch then
    begin
      Ini.WriteString('General', 'Language', FormStyles.SelectedLanguage);
      FState.Session.Storage.WriteConfig(Ini);
    end;
    if PreviousLanguage <> FormStyles.Lang.Lang then
    begin
      FormStyles.RelocalizeUI(FView.GameScreen, PreviousLanguage);
      FView.ApplyHelpLanguage(PreviousLanguage);
      FView.ApplyFeedbackLanguage(PreviousLanguage);
      if FState.Browser.View <> nil then
        if FState.Browser.ViewingLibrary then
          FState.Browser.View.ApplyLanguage(PreviousLanguage)
        else if FState.Browser.PendingLanguage = '' then
          FState.Browser.PendingLanguage := PreviousLanguage;
      if FState.Settings.View <> nil then
        FState.Settings.View.ApplyLanguage(PreviousLanguage);
      if FState.Session.Emulation = nil then
        FView.SetStatus(Translate('Open ROM'));
    end;
    SetPictureVolume(Ini.ReadInteger('Audio', PictureVolumeKey, DefaultPictureVolume));
    SetGameAudioBackend(Ini.ReadString('Audio', AUDIO_BACKEND_KEY, 'Auto'));
    SetPreferredAudioEndpoint(TAudioDeviceKind.Playback, Ini.ReadString('Audio', AUDIO_OUTPUT_DEVICE_KEY, ''));
    SetPreferredAudioEndpoint(TAudioDeviceKind.Capture, Ini.ReadString('Audio', AUDIO_MICROPHONE_DEVICE_KEY, ''));
    FState.Input.BottomInset := EnsureRange(Ini.ReadInteger('General', 'ControlBottomInset', 100), 0, 400);
    FView.ApplyControlInset;
    FState.Input.Gamepad.LayoutScale := EnsureRange(
      Ini.ReadInteger('General', 'GamepadScale', 100), 50, 200) / 100;
    TVirtualGamepadControl.TouchHapticsEnabled := Ini.ReadBool('General', 'TouchHaptics', True);
    FState.Preferences.PauseOnFocusLoss := Ini.ReadBool('General', 'PauseOnFocusLoss', True);
    {$IFDEF ISMOBILE}
    FState.Preferences.StartPaused := Ini.ReadBool('General', 'StartPaused', False);
    {$ELSE}
    FState.Preferences.StartFullscreen := Ini.ReadBool('General', 'StartFullscreen', False);
    {$ENDIF}
    FState.Preferences.HideVirtualPeripheral := Ini.ReadBool('General', 'HideVirtualPeripheral', False);
    var GamepadVisibility := Ini.ReadString('General', 'VirtualGamepadVisibility', 'auto').Trim.ToLower;
    FState.Preferences.VirtualGamepadVisibility := TVirtualGamepadVisibility.Automatic;
    if GamepadVisibility = 'show' then
      FState.Preferences.VirtualGamepadVisibility := TVirtualGamepadVisibility.Show
    else if GamepadVisibility = 'hide' then
      FState.Preferences.VirtualGamepadVisibility := TVirtualGamepadVisibility.Hide;
    FState.Autosave.OnExit := Ini.ReadBool('General', 'AutosaveOnExit', True);
    FState.Autosave.Periodic := Ini.ReadBool('General', 'AutosavePeriodic', False);
    FState.Autosave.Minutes := EnsureRange(Ini.ReadInteger('General', 'AutosaveMinutes',
        AUTOSAVE_DEFAULT_MINUTES), 1, AUTOSAVE_MAX_MINUTES);
    FState.Autosave.LastTick := FView.AutosaveClock;
    if TranslationError <> '' then
      FView.SetStatus(Translate('Unable to load translation: ') + TranslateCoreMessage(TranslationError));
  finally
    Ini.Free;
  end;
end;

procedure TSettingsController.Save;
begin
  var Ini := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
  try
    Ini.WriteInteger('General', 'ControlBottomInset', FState.Input.BottomInset);
    FState.Session.Storage.WriteConfig(Ini);
  finally
    Ini.Free;
  end;
end;

procedure TSettingsController.SettingsClick(Sender: TObject);
begin
  if FState.Help.View <> nil then
  begin
    FView.CloseControlsHelp(True);
    Exit;
  end;

  var Picture := (FState.Browser.View <> nil) and FState.Browser.View.GamepadMode;
  {$IFNDEF ISMOBILE}
  if FView.FullScreen and not Picture then
    FView.SwitchFullScreen;
  {$ENDIF}
  if FState.Session.SnapshotBusy or (FState.Settings.View <> nil) or FState.Session.OpeningRom then
    Exit;

  if Picture then
    PictureTransition(FView.ScreenTabs, ptEnter);
  FState.Settings.LibraryVisible := (FState.Browser.View <> nil) and FState.Browser.View.Visible;
  if FState.Browser.View <> nil then
    FState.Browser.View.Visible := False;
  FState.Settings.WasPaused := (FState.Session.Emulation <> nil) and FState.Session.Emulation.IsPaused;
  if FState.Browser.View <> nil then
    FState.Settings.WasPaused := FState.Settings.WasPaused or FState.Browser.ViewingLibrary or
      FState.Session.UserPaused or FState.Session.AutoPaused;
  FView.FormDeactivate(FView);
  if FState.Session.Emulation <> nil then
    FState.Session.Emulation.Pause;
  FState.Settings.ClientVisible := FView.LayoutClient.Visible;
  var GameName, GameLocation, GameSettingsId: string;
  var Completion: IEmulationCompletion;
  var Finished := Supports(FState.Session.Emulation, IEmulationCompletion, Completion) and Completion.IsFinished;
  if (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted and
    not FState.Browser.ViewingLibrary and not Finished then
  begin
    GameName := FState.Session.RomDisplayName;
    GameLocation := FState.Session.RomLocation;
    GameSettingsId := FState.Session.Emulation.SystemId;
  end;
  FState.Settings.View := TSettingsView.CreateSettings(FView, FState.Session.Storage, FState.Input.Manager,
    GameName, GameLocation, GameSettingsId, '', FState.AchievementAccount, Picture);
  // A paused library session has a live frame but is not a per-game settings editor.
  if FState.Session.HasPresentedFrame and (FState.Session.Emulation <> nil) and
    not FState.Session.EmulationFaulted and not Finished and ((GameSettingsId <> '') or Picture) then
    FState.Settings.View.SetGamePreview(PlatformPresentation(FState.Input.SystemId).SettingsPageId,
      FState.Session.RomDisplayName, FView.ImageCanvas);
  FState.Settings.View.OnLaunchHiddenGame := LaunchHiddenGame;
  if FState.Browser.View <> nil then
  begin
    FState.Settings.View.Scraping.Active := FState.Browser.View.ScrapingActive;
    FState.Settings.View.Scraping.Platforms := FState.Browser.View.GetScrapingPlatforms;
    FState.Settings.View.Scraping.Run := FState.Browser.View.RunScraping;
    FState.Settings.View.Scraping.Stop := FState.Browser.View.CancelScrapingClick;
  end;
  if (FState.Browser.View <> nil) and
    (Sender = FState.Browser.View.ButtonConfigureLibrary) then
    FState.Settings.View.SelectCategory(SETTINGS_CATEGORY_LIBRARY)
  else if FState.Session.Emulation <> nil then
    FState.Settings.View.SelectCore(PlatformPresentation(FState.Input.SystemId).SettingsPageId, True);
  FState.Settings.View.Parent := FView.SettingsScreen;
  FView.ScreenTabs.ActiveTab := FView.SettingsScreen;
  FState.Settings.View.Align := TAlignLayout.Client;
  FState.Settings.View.OnApply := FView.SettingsApplied;
  FState.Settings.View.OnLibraryCatalogChanged := LibraryCatalogChanged;
  FState.Settings.View.OnAchievementAccountChanged := FView.RefreshAchievements;
  FState.Settings.View.OnClose := FView.SettingsClose;
  FView.LayoutClient.Visible := False;
  FState.Settings.View.BringToFront;
  if Picture then
    FState.Settings.View.EnablePicture(FState.Browser.View);
  if (Sender <> nil) and (Sender = FState.Browser.View) then
    FState.Settings.View.FocusFirstSetting;
  FView.SyncActivity;

  {$IFDEF ISMOBILE}
  DetachSettingsPeripherals(RuntimeContext);
  {$ENDIF}
end;

procedure TSettingsController.LibraryCatalogChanged(Sender: TObject);
begin
  if FState.Browser.View = nil then
    Exit;
  if FState.Browser.ViewingLibrary then
    FState.Browser.View.Reload
  else
    FState.Browser.ReloadPending := True;
end;

procedure TSettingsController.SettingsApplied(Sender: TObject);
begin
  FState.Settings.ApplyPending := FState.Session.SnapshotBusy;
  if FState.Settings.ApplyPending then
    Exit;
  if FState.Session.Emulation <> nil then
  begin
    var Config := FState.Session.Emulation.Config;
    SelectCurrentConfig;
    var Ini := FState.Session.Storage.ReadConfig(Config.FileName);
    try
      PlatformSettingsHandler(FState.Input.SystemId).Apply(RuntimeContext, Ini);
      FView.ImageCanvas.LoadSettings(Ini);
      FView.ImageCanvas.DisableInterpolation := SameText(Config.Filter, 'nearest');
      FView.UpdateFrame;
      FView.ImageCanvas.Repaint;
    finally
      Ini.Free;
    end;
  end;
  FView.Load;
  FView.RefreshAchievements(Sender);
  if FState.Browser.View <> nil then
  begin
    FState.Browser.View.ApplyScrapingPreferences;
    FState.Browser.ReloadPending := True;
    if FState.Browser.ViewingLibrary then
    begin
      FState.Browser.View.ApplyPreferences;
      FState.Browser.View.Reload;
      FState.Browser.ReloadPending := False;
    end;
  end;
  FView.ReloadHostInputBindings;
  FView.SyncActivity;
end;

procedure TSettingsController.SettingsClose(Sender: TObject);
begin
  CloseSettings;
end;

procedure TSettingsController.LaunchHiddenGame(Sender: TObject; const Game: THiddenLibraryGame);
begin
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom then
    Exit;
  var Location := Game.Location;
  var Title := Game.Title;
  var SystemId := Game.SystemId;
  CloseSettings(
    procedure
    begin
      FState.Session.ReportLaunchSource := 'library';
      try
        FView.LoadRom(Location, Title, False, '', SystemId);
      except
        on E: Exception do
          ShowRetroMessage(FView, Translate('Unable to open game: ') + TranslateCoreMessage(E.Message));
      end;
    end);
end;

procedure TSettingsController.CloseSettings(const AfterClose: TProc);
begin
  if (FState.Settings.View = nil) or FState.Settings.Closing then
    Exit;

  if FState.Settings.View.PaintBoxSettings.Visible and (FState.Browser.View <> nil) then
  begin
    SetPictureAnimation(FView, FState.Browser.View.PictureMotion);
    PictureTransition(FState.Settings.View.PaintBoxSettings, ptReturn);
  end;
  FState.Settings.Closing := True;
  FState.Settings.View.Visible := False;
  // Release through the UI queue so the clicked button finishes its event first.
  var Alive: TFunc<Boolean> := FState.Session.CallbackAlive;
  var Completion := AfterClose;
  TThread.ForceQueue(nil,
    procedure
    begin
      if not Alive() then
        Exit;

      FreeAndNil(FState.Settings.View);
      FState.Settings.Closing := False;
      if FState.Settings.LibraryVisible then
        FView.ScreenTabs.ActiveTab := FView.LibraryScreen
      else
        FView.ScreenTabs.ActiveTab := FView.GameScreen;
      if FState.Browser.View <> nil then
        FState.Browser.View.Visible := FState.Settings.LibraryVisible;
      FView.LayoutClient.Visible := FState.Settings.ClientVisible;
      //LoadSystem(FSystemId);
      FView.ReloadHostInputBindings;
      FState.Input.SuppressInputUntilRelease := True;
      if (FState.Session.Emulation <> nil) and not FState.Settings.WasPaused and
        not FState.Session.UserPaused and not FState.Session.AutoPaused and
        not FState.Session.EmulationFaulted and not FState.Session.OpeningRom and
        not FState.Browser.ViewingLibrary and (FState.Help.View = nil) then
      begin
        if FState.Session.SnapshotBusy then
          FState.Session.AutoPaused := True
        else
        begin
          // A dialog opened by Apply inherited the settings pause.
          if RetroDialogVisible(FView) and (FState.Session.DialogCore = FState.Session.Emulation) then
            FState.Session.DialogWasPaused := False;
          {$IFNDEF ISMOBILE}
          if FState.Preferences.PauseOnFocusLoss and not FView.HostInputHasFocus and not RetroDialogVisible(FView) then
            FState.Session.AutoPaused := True
          else
          {$ENDIF}
            if not RetroDialogVisible(FView)
            {$IFDEF ISMOBILE} and not FState.Mobile.InBackground{$ENDIF} then
            FState.Session.Emulation.Resume;
        end;
      end;
      FView.SyncActivity;

      {$IFDEF ISMOBILE}
      FView.FormActivate(FView);
      {$ENDIF}

      if FView.LayoutClient.Visible then
        FView.LayoutClient.SetFocus;
      if Assigned(Completion) then
        Completion();
    end);
end;

procedure TSettingsController.SelectCurrentConfig;
begin
  var Core := FState.Session.Emulation;
  var Location: IEmulatorConfigLocation;
  if Supports(Core.Config, IEmulatorConfigLocation, Location) then
  begin
    var Path := GameConfigFile(FState.Session.Storage, Core.SystemId, FState.Session.RomLocation);
    if not FState.Session.Storage.Exists(Path) then
      Path := FState.Session.Storage.ConfigFile(Core.SystemId);
    Location.SetConfigFileName(Path);
  end;
end;

procedure TSettingsController.ControlsApplied(Sender: TObject);
begin
  SelectCurrentConfig;
  FView.ReloadHostInputBindings;
end;

procedure TSettingsController.ControlsHelpClick(Sender: TObject);
begin
  if FState.Help.View <> nil then
  begin
    FView.ControlsHelpClose(FView);
    Exit;
  end;

  if FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or FState.Browser.ViewingLibrary or
    (FState.Settings.View <> nil) or FState.Session.OpeningRom or FState.Help.Closing then
    Exit;

  FState.Help.WasPaused := FState.Session.Emulation.IsPaused or FState.Session.UserPaused or FState.Session.AutoPaused;
  FView.FormDeactivate(FView);
  FState.Session.Emulation.Pause;
  var HelpInfo := PlatformSettingsHandler(FState.Input.SystemId).HelpInfo(RuntimeContext);
  try
    FState.Help.View := TControlsHelpView.CreateHelp(FView, FState.Input.Manager, FState.Input.SystemId, FState.Input.Ports, HelpInfo.Players, HelpInfo.KeyboardPeripheral, FState.Session.Storage, FState.Session.Emulation.HasCoinAcceptor, FState.Session.Emulation.Config.FileName);
    FState.Help.View.Parent := FView;
    FState.Help.View.Align := TAlignLayout.Contents;
    FState.Help.View.OnClose := FView.ControlsHelpClose;
    FState.Help.View.OnSettings := FView.ControlsHelpSettings;
    if (FState.Browser.View <> nil) and FState.Browser.View.GamepadMode then
    begin
      var Context := Default(TInputRuntimeContext);
      Context.Host := FPlatformHost;
      FState.Help.View.EnablePicture(FState.Session.Emulation.SystemId, FState.Session.RomLocation,
        FState.Session.RomDisplayName, PlatformInputHandler(FState.Input.SystemId).KeyPolicy(Context).ControlsHelpKey,
        ControlsApplied, FState.Browser.View.PictureMotion);
    end;
    FState.Help.View.BringToFront;
    if FState.Help.View.PaintBoxPictureControls.Visible then
      PictureTransition(FView.ScreenTabs, ptEnter);
  except
    FreeAndNil(FState.Help.View);
    if not FState.Help.WasPaused then
      FState.Session.Emulation.Resume;
    raise;
  end;

  FState.Input.KeysDown[vkF1] := True;
  FView.SyncActivity;
end;

procedure TSettingsController.ControlsHelpClose(Sender: TObject);
begin
  FView.CloseControlsHelp;
end;

procedure TSettingsController.ControlsHelpSettings(Sender: TObject);
begin
  FView.CloseControlsHelp(True);
end;

procedure TSettingsController.CloseControlsHelp(OpenSettings: Boolean);
begin
  if (FState.Help.View = nil) or FState.Help.Closing then
    Exit;

  PictureTransition(FState.Help.View.PaintBoxPictureControls, ptReturn);
  FState.Help.Closing := True;
  var Alive: TFunc<Boolean> := FState.Session.CallbackAlive;
  TThread.ForceQueue(nil,
    procedure
    begin
      if not Alive() then
        Exit;

      var Help := FState.Help.View;
      FState.Help.View := nil;
      if Help <> nil then
      begin
        Help.DetachInput;
        RetireControl(Help);
      end;
      FState.Help.Closing := False;
      if (FState.Session.Emulation <> nil) and
        not FState.Help.WasPaused and
        not FState.Session.UserPaused and
        not FState.Session.AutoPaused and
        not FState.Session.EmulationFaulted and
        FView.HostInputHasFocus then
      begin
        if FState.Session.SnapshotBusy then
          FState.Session.AutoPaused := True
        else
          FState.Session.Emulation.Resume;
      end;
      FState.Input.SuppressInputUntilRelease := True;
      FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
      if OpenSettings then
      begin
        FView.SettingsClick(FView);
        if FState.Settings.View <> nil then
        begin
          FState.Settings.View.SelectCore(PlatformPresentation(FState.Input.SystemId).SettingsPageId);
          FState.Settings.View.SelectCategory(SETTINGS_CATEGORY_CONTROLS);
        end;
      end
      else
      begin
        FView.FormActivate(FView);
        FView.LayoutClient.SetFocus;
      end;
      FView.SyncActivity;
    end);
end;

end.

