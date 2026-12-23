unit RM.Controllers.Session;

{$I ..\RM.Mobile.inc}

interface

uses
  RM.BitmapShaders, RM.Platforms.Presentation, System.Classes, System.SysUtils,
  FMX.Types, Core.Emulation, Core.EmulatorRegistry, RM.Controllers.Base,
  RM.Session.Runtime, RA.Connection, RA.Protocol, Core.Netplay,
  Core.Emulation.Types, RM.VideoOutput;

type
  TSessionController = class(TMainController)
  private
    FLoadingCore: Boolean;
    FVideoOutput: TVideoOutput;
    FSelectingPlatform: Boolean;
    FStopping, FStopPending, FCloseAfterStop: Boolean;
    FForceCloseTimer: TTimer;
    FForceCloseOwner: TComponent;
    FForceCloseOffered: Boolean;
    FLaunchPlatform: string;
    FFrameRateStatus: TEmulatorFrame;
    FFrameRateTime, FLastRateDisplay: Int64;
    FShowingFinished: Boolean;
    {$IFDEF ISMOBILE}
    FStartupMenuPending: Boolean;
    {$ELSE}
    FControlsHintUntil: UInt64;
    {$ENDIF}
    FLoadGeneration: Integer;
    FCancelLoad: TProc;
    FAchievementConnection: IRAConnection;
    FAchievementCredentials: TRACredentials;
    FAchievementDiscLocation: string;
    FAchievementGeneration: UInt64;
    FAchievementRichPresence, FAchievementNotifications, FAchievementRefreshPending: Boolean;
    FAchievementNoticeDuration: Integer;
    FDiscProgress: TBytes;
    FDiscProgressUser: string;
    FDiscProgressGame: Cardinal;
    procedure DisconnectAchievements(KeepDiscProgress: Boolean = False);
    procedure PollAchievements;
    procedure OpenAchievementSession;
    procedure ShowAchievementSessionError(const ReasonKey: string);
    procedure ShowAchievementNotice(const Text: string; const Caption: string = 'RetroAchievements'; const BadgeURL: string = '');
    function RuntimeContext: TSessionRuntimeContext;
    procedure UpdateVirtualButtons;
    procedure UpdateFrameRate(const Frame: TEmulatorFrame);
    procedure ExpireFrameRate;
    procedure ShowFrameRate(const Frame: TEmulatorFrame);
    function PresentFrame(var Video: TEmulationVideoFrame): Boolean;
    procedure EndCoreLoading;
    procedure CancelCoreLoading;
    procedure BeginGameLoading(const FileName, DisplayName: string; StartPaused: Boolean; const SnapshotName: string; const PlatformId: string = ''; const PreferredPlatformId: string = ''; OfferAutosave: Boolean = False; const ConfigureCore: TProc<IEmulationCore> = nil);
    procedure ConfirmMedia(const Virus: string; Proceed: TProc);
    procedure OfferAutosaveChoice(Core: IEmulationCore; FileName, DisplayName, Path, PlatformId: string; StartPaused: Boolean);
    procedure LaunchLoadedCore(const Core: IEmulationCore; const FileName, DisplayName, Snapshot, PlatformId: string; StartPaused: Boolean);
    procedure ChoosePlatform(const FileName, DisplayName: string; StartPaused: Boolean; const SnapshotName: string; const Platforms: TArray<TCorePlatformOption>; const FailedPlatformId, LoadError: string; OfferAutosave: Boolean);
    procedure InstallCore(const NewEmulation: IEmulationCore; const FileName, DisplayName: string; StartPaused: Boolean);
    procedure StopCurrentCore;
    procedure FinishStop;
    function IsNetplayActive: Boolean;
    procedure StartForceCloseTimer;
    procedure ForceCloseTimerTick(Sender: TObject);
    procedure ClearForceClosePrompt;
  public
    destructor Destroy; override;
    procedure DisconnectSession;
    procedure RefreshAchievements;
    procedure RunDiscAction(const Action: TProc);
    procedure FormActivate(Sender: TObject);
    procedure FormDeactivate(Sender: TObject);
    procedure ApplicationException(Sender: TObject; E: Exception);
    procedure DialogActivityChanged(Sender: TObject);
    procedure SyncActivity;
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormSaveState(Sender: TObject);
    procedure ButtonOpenClick(Sender: TObject);
    procedure ButtonOpenOpticalDiscClick(Sender: TObject);
    procedure OpenRom;
    procedure SelectDocument(const FileName: string = '');
    procedure FinishFileSelection;
    function CanAcceptRomDrop(const Data: TDragObject): Boolean;
    procedure StartLanFromCommandLine;
    procedure LoadRom(const FileName: string; const DisplayName: string = ''; StartPaused: Boolean = False; const SnapshotName: string = ''; const LibraryPlatformId: string = '');
    procedure ResetConsole(Hard: Boolean);
    procedure HardRestart;
    procedure ButtonCloseRomClick(Sender: TObject);
    procedure Stop;
    procedure StopOnError;
    procedure TimerUpdateTimer(Sender: TObject);
    {$IF Defined(LINUX)}
    procedure FramePollTick;
    {$ENDIF}
    function UpdateFrame: Boolean;
    procedure PauseClick(Sender: TObject);
    procedure SwitchPause;
    procedure UpdatePauseOverlay;
    procedure InsertCoinClick(Sender: TObject);
  end;

implementation

uses
  RM.PictureMotion, RM.Version, RM.Input.Runtime, System.SyncObjs,
  System.UITypes, RM.Input, System.IOUtils, System.Diagnostics,
  System.Net.URLClient, FMX.Forms, FMX.Objects, FMX.OpenDialog, Core.Storage,
  Core.EmulatorFactory, Core.InputConfig, Core.Platforms, Core.CD.Physical,
  RM.Gamepad, RM.Dialogs, RM.Styles, Core.SavePaths, Core.PlatformServices,
  NES.Types, RA.Account, RA.Console, RA.Hash, RA.Runtime, RA.Session,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ELSE}
  Posix.Unistd,
  {$ENDIF}
  System.Math, RM.ShaderBitmap;

function NewLoadCancellation(out CancelLoad: TProc): TProc;
begin
  // A separate closure frame contains only the shared flag. Read streams can
  // retain the check without retaining the form, worker or loaded core.
  var Cancelled: Integer := 0;
  CancelLoad :=
    procedure
    begin
      TInterlocked.Exchange(Cancelled, 1);
    end;
  Result :=
    procedure
    begin
      if TInterlocked.CompareExchange(Cancelled, 0, 0) <> 0 then
        raise EAbort.Create('Game loading cancelled');
    end;
end;

destructor TSessionController.Destroy;
begin
  FVideoOutput.Free;
  FForceCloseTimer.Free;
  if Assigned(FCancelLoad) then
    FCancelLoad();
  inherited;
end;

function TSessionController.RuntimeContext: TSessionRuntimeContext;
begin
  Result := Default(TSessionRuntimeContext);
  Result.Host := FPlatformHost;
end;

procedure ReleaseAchievementConnection(var Connection: IRAConnection);
begin
  if Connection = nil then
    Exit;
  var WorkerConnection := Connection;
  Connection := nil;
  TThread.CreateAnonymousThread(
    procedure
    begin
      // The observer may be waiting for an in-flight HTTP request.
      WorkerConnection := nil;
    end).Start;
end;

procedure TSessionController.DisconnectAchievements(KeepDiscProgress: Boolean);
begin
  if not KeepDiscProgress then
  begin
    FDiscProgress := nil;
    FDiscProgressUser := '';
    FDiscProgressGame := 0;
  end;
  Inc(FAchievementGeneration);
  FView.HideAchievementNotice;
  FAchievementCredentials := Default(TRACredentials);
  FAchievementDiscLocation := '';
  if FAchievementConnection <> nil then
  begin
    var Core: IEmulationAchievements;
    if Supports(FState.Session.Emulation, IEmulationAchievements, Core) then
      Core.SetAchievementObserver(nil);
    ReleaseAchievementConnection(FAchievementConnection);
  end;
end;

function AchievementSessionErrorReason(Error: Exception): string;
begin
  if Error is ERARomNotRecognized then
    Exit('ROM not recognized.');
  if Error is ERANoAchievementSets then
    Exit('No achievement sets found.');
  if Error is ENetException then
    Exit('Could not connect to RetroAchievements.');
  if Error is ERAServerError then
  begin
    var ServerError := ERAServerError(Error);
    if (ServerError.StatusCode = 401) or SameText(ServerError.Code, 'invalid_credentials') or
      SameText(ServerError.Code, 'expired_token') then
      Exit('Sign in to RetroAchievements again.');
    if ServerError.StatusCode >= 500 then
      Exit('RetroAchievements is temporarily unavailable.');
    Exit('Unexpected response from RetroAchievements.');
  end;
  if Error is ERAProtocolError then
    Exit('Unexpected response from RetroAchievements.');
  Result := 'Unexpected error.';
end;

procedure TSessionController.RefreshAchievements;
begin
  FAchievementRefreshPending := FState.Session.SnapshotBusy;
  if FAchievementRefreshPending then
    Exit;
  try
    OpenAchievementSession;
  except
    on E: Exception do
      ShowAchievementSessionError(AchievementSessionErrorReason(E));
  end;
end;

procedure TSessionController.RunDiscAction(const Action: TProc);
begin
  var RunningCore := FState.Session.Emulation;
  var Disc: IEmulationAchievementDisc;
  var Core: IEmulationAchievements;
  if not Supports(RunningCore, IEmulationAchievementDisc, Disc) or
    not Supports(RunningCore, IEmulationAchievements, Core) then
  begin
    Action();
    Exit;
  end;

  var Location := Disc.GetAchievementDiscLocation;
  Inc(FAchievementGeneration);
  Core.SetAchievementObserver(nil);
  try
    Action();
  finally
    if FState.Session.Emulation = RunningCore then
    begin
      // Failed requests and re-selecting the same disc preserve live progress.
      if (FAchievementConnection <> nil) and (Disc.GetAchievementDiscLocation = Location) then
        Core.SetAchievementObserver(FAchievementConnection)
      else
      begin
        if FAchievementConnection <> nil then
        begin
          FDiscProgress := FAchievementConnection.CaptureProgress;
          FDiscProgressGame := FAchievementConnection.GameData.ID;
          FDiscProgressUser := FAchievementCredentials.UserName;
        end;
        DisconnectAchievements(True);
        RefreshAchievements;
      end;
    end;
  end;
end;

function TSessionController.IsNetplayActive: Boolean;
begin
  var Netplay: INetplayCore;
  Result := Supports(FState.Session.Emulation, INetplayCore, Netplay) and Netplay.IsNetplayActive;
end;

procedure TSessionController.OpenAchievementSession;
begin
  var Core: IEmulationAchievements;
  if IsNetplayActive or (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted or
    not Supports(FState.Session.Emulation, IEmulationAchievements, Core) then
    Exit;

  var Ini := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
  var Settings: TRAAccountSettings;
  try
    Settings := TRAAccountSettings.Read(Ini);
  finally
    Ini.Free;
  end;
  FAchievementNotifications := Settings.Notifications;
  FAchievementNoticeDuration := Settings.NotificationDuration;
  FView.SetAchievementNoticeCorner(Settings.NotificationCorner);
  if not FAchievementNotifications then
    FView.HideAchievementNotice;

  var Credentials := FState.AchievementAccount.Credentials;
  if not Settings.Enabled or (Credentials.Token = '') or
    not SameText(Settings.UserName, Credentials.UserName) then
  begin
    DisconnectAchievements;
    Exit;
  end;
  FAchievementRichPresence := Settings.RichPresence;
  var Media := PlatformAchievementMedia(FState.Session.Emulation.SystemId);
  if Media = nil then
    Exit;
  var ConsoleId := Media.ConsoleId;
  var SystemId := FState.Session.Emulation.SystemId;
  var Location := FState.Session.RomLocation;
  var Storage := FState.Session.Storage;
  var IsDisc := Media.IsDisc;
  var CurrentDisc: IEmulationAchievementDisc;
  var DiscLocation := '';
  if Supports(FState.Session.Emulation, IEmulationAchievementDisc, CurrentDisc) then
  begin
    DiscLocation := CurrentDisc.GetAchievementDiscLocation;
    Location := DiscLocation;
    if DiscLocation = '' then
    begin
      DisconnectAchievements(True);
      Exit;
    end;
  end;
  if SameText(FAchievementCredentials.UserName, Credentials.UserName) and
    (FAchievementCredentials.Token = Credentials.Token) and
    (FAchievementDiscLocation = DiscLocation) then
  begin
    if FAchievementConnection <> nil then
      FAchievementConnection.SetShareRichPresence(FAchievementRichPresence);
    Exit;
  end;

  var RestoreDiscProgress := (CurrentDisc <> nil) and SameText(FDiscProgressUser, Credentials.UserName);
  var DiscProgressGame := FDiscProgressGame;
  var DiscProgress: TBytes;
  if RestoreDiscProgress then
    DiscProgress := FDiscProgress;
  DisconnectAchievements(RestoreDiscProgress);
  FAchievementCredentials := Credentials;
  FAchievementDiscLocation := DiscLocation;
  var ROM: TBytes;
  var ArcadeDigest := '';
  var HashFromFile := IsDisc;
  if ConsoleId = RAConsoleArcade then
  begin
    var Arcade: IEmulationArcadeAchievements;
    if not Supports(FState.Session.Emulation, IEmulationArcadeAchievements, Arcade) then
      Exit;
    var SetName := Arcade.AchievementSetName;
    if SetName <> '' then
    begin
      if not TryHashRAArcadeSet(SystemId, SetName, ArcadeDigest) then
        Exit;
    end
    else
    begin
      HashFromFile := (SystemId = 'neogeo') and SameText(ExtractFileExt(Location), '.neo');
      if not HashFromFile then
        Exit;
    end;
  end
  else if not IsDisc then
  begin
    ROM := Core.AchievementROM;
    if Length(ROM) = 0 then
      Exit;
  end;
  var Alive: TFunc<Boolean> := FState.Session.CallbackAlive;
  var Generation := FAchievementGeneration;
  var SharePresence := FAchievementRichPresence;

  TThread.CreateAnonymousThread(
    procedure
    var
      Connection: IRAConnection;
      ReasonKey: string;
    begin
      try
        if ArcadeDigest <> '' then
          Connection := OpenRAHashedConnection(ConsoleId, ArcadeDigest, Credentials, RetroMulUserAgent, SharePresence, Storage)
        else if HashFromFile then
        begin
          var Digest: string;
          if TryHashRAFile(Storage, SystemId, Location, Media, Digest) then
            Connection := OpenRAHashedConnection(ConsoleId, Digest, Credentials, RetroMulUserAgent, SharePresence, Storage)
          else
            ReasonKey := 'ROM not recognized.';
        end
        else
          Connection := OpenRAConnection(TRARomConsole(ConsoleId), ROM, Credentials, RetroMulUserAgent, SharePresence, Storage);
        if (Connection <> nil) and (Length(DiscProgress) > 0) and (Connection.GameData.ID = DiscProgressGame) then
          Connection.RestoreProgress(DiscProgress);
      except
        on E: Exception do
          ReasonKey := AchievementSessionErrorReason(E);
      end;
      TThread.ForceQueue(nil,
        procedure
        begin
          if not Alive() or (Generation <> FAchievementGeneration) then
          begin
            ReleaseAchievementConnection(Connection);
            Exit;
          end;
          if FState.Session.SnapshotBusy then
          begin
            FAchievementCredentials := Default(TRACredentials);
            FAchievementRefreshPending := True;
            ReleaseAchievementConnection(Connection);
            Exit;
          end;
          if Connection = nil then
          begin
            ShowAchievementSessionError(ReasonKey);
            Exit;
          end;
          var CurrentCore: IEmulationAchievements;
          if Supports(FState.Session.Emulation, IEmulationAchievements, CurrentCore) then
          begin
            Connection.SetShareRichPresence(FAchievementRichPresence);
            FDiscProgress := nil;
            FDiscProgressGame := 0;
            FDiscProgressUser := '';
            FAchievementConnection := Connection;
            Connection.CacheUnlockDates(FState.Session.Storage);
            CurrentCore.SetAchievementObserver(Connection);
            if FAchievementNotifications then
            begin
              var HasAchievements := False;
              for var GameSet in Connection.GameData.Sets do
                if Length(GameSet.Achievements) > 0 then
                begin
                  HasAchievements := True;
                  Break;
                end;
              if not HasAchievements then
                ShowAchievementNotice(Translate('This game has no achievements.'));
            end;
            Connection := nil;
          end
          else
            ReleaseAchievementConnection(Connection);
        end);
    end).Start;
end;

procedure TSessionController.ShowAchievementSessionError(const ReasonKey: string);
begin
  ShowAchievementNotice(Translate('Could not start the session.') + sLineBreak +
    Translate(ReasonKey));
end;

procedure TSessionController.ShowAchievementNotice(const Text, Caption, BadgeURL: string);
begin
  if not FAchievementNotifications then
    Exit;
  FView.QueueAchievementNotice(Caption, Text, FAchievementNoticeDuration, BadgeURL);
end;

procedure TSessionController.PollAchievements;
begin
  if FAchievementConnection = nil then
    Exit;

  var Events := FAchievementConnection.TakeRuntimeEvents;
  if FAchievementNotifications then
    for var Event in Events do
      if Event.Kind = TRARuntimeEventKind.AchievementTriggered then
      begin
        var Achievement: TRAClientAchievement;
        if FAchievementConnection.TryGetCoreAchievement(Event.ID, Achievement) then
          ShowAchievementNotice(Achievement.Title, Translate('Achievement unlocked'), Achievement.BadgeURL);
      end;
  var ConnectionError := FAchievementConnection.TakeError;
  if ConnectionError = RAPendingAwardsStorageError then
  begin
    FState.Session.LastReportError := ConnectionError;
    if FAchievementNotifications then
      ShowAchievementNotice(Translate(ConnectionError));
  end;
  var Submissions := FAchievementConnection.TakeSubmissions;
  for var Submission in Submissions do
  begin
    var IsAchievement := Submission.Event.Kind = TRARuntimeEventKind.AchievementTriggered;
    if IsAchievement and (Submission.State = TRASubmissionState.Confirmed) then
    begin
      if not Submission.Award.AlreadyAwarded then
        FAchievementConnection.CacheUnlockDates(FState.Session.Storage, Submission.Event.ID);
      if FState.Browser.View <> nil then
        FState.Browser.View.RecordAchievementUnlock(Submission.GameHash,
          FAchievementCredentials.UserName, Submission.Event.ID);
    end;
    if not FAchievementNotifications then
      Continue;
    if (Submission.State = TRASubmissionState.Rejected) and
      ((Submission.HTTPStatus = 401) or SameText(Submission.ServerCode, 'expired_token')) then
      ShowAchievementNotice(Translate('Sign in to RetroAchievements again.'));
  end;
end;

procedure TSessionController.DisconnectSession;
begin
  FState.Session.HasPresentedFrame := False;
  FreeAndNil(FVideoOutput);
  // Forced Vulkan also owns resources when the effect is off.
  FView.ImageCanvas.Backend := vbAutomatic;
  FAchievementRefreshPending := False;
  DisconnectAchievements;
  DetachSessionTouch(RuntimeContext);
  PlatformSessionHandler(FState.Input.SystemId).Disconnect(RuntimeContext);
end;

procedure TSessionController.FormActivate(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom or FState.Session.Reporting then
    Exit;

  if FState.Session.AutoPaused and FView.HostInputHasFocus and not FState.Session.UserPaused and not FState.Browser.ViewingLibrary and
    not FView.HelpPageActive and not RetroDialogVisible(FView) and (FState.Settings.View = nil) and (FState.Help.View = nil) then
  begin
    FState.Session.AutoPaused := False;
    if (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted then
      FState.Session.Emulation.Resume;
  end;

  FState.Input.SuppressInputUntilRelease := True;
  {$IFDEF ANDROID}
  ReattachSessionTouch(RuntimeContext);
  {$ENDIF}
  FView.SyncActivity;
end;

procedure TSessionController.FormDeactivate(Sender: TObject);
begin
  if FState.Input.Rumble <> nil then
    FState.Input.Rumble.Stop;
  if FState.Session.SnapshotBusy then
    Exit;

  {$IFNDEF ISMOBILE}
  if not IsNetplayActive and FState.Preferences.PauseOnFocusLoss and not FView.HostInputHasFocus and
    not FState.Browser.ViewingLibrary and not FState.Session.Reporting and
    not RetroDialogVisible(FView) and (FState.Settings.View = nil) and
    (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted and not FState.Session.Emulation.IsPaused then
  begin
    FState.Session.AutoPaused := True;
    try
      FState.Session.Emulation.Pause;
    except
      on E: Exception do
      begin
        FState.Session.LastReportError := E.Message;
        FState.Session.EmulationFaulted := True;
      end;
    end;
  end;
  {$ENDIF}

  // Release keys whose key-up may be lost. Mobile lifecycle controls pausing.
  FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
  FState.Input.SuppressInputUntilRelease := True;
  if FState.Input.Manager <> nil then
    FState.Input.Manager.Enabled := False;
  if FState.Settings.View <> nil then
    FState.Settings.View.CancelCapture;
  if FState.Input.Gamepad <> nil then
    FState.Input.Gamepad.ReleaseAll;
  ReleaseSessionInputs(RuntimeContext);
  if FState.Session.Emulation <> nil then
  try
    FState.Session.Emulation.ClearInput;
  except
    on E: Exception do
    begin
      FState.Session.LastReportError := E.Message;
      FState.Session.EmulationFaulted := True;
    end;
  end;
  FState.Input.GamepadInput := Default(TEmulatorInput);
  {$IFNDEF ISMOBILE}
  if not (csDestroying in FView.ComponentState) then
    FView.SyncActivity;
  {$ENDIF}
end;

procedure TSessionController.ApplicationException(Sender: TObject; E: Exception);
begin
  if not (E is EAbort) then
  begin
    FState.Session.LastReportError := E.ClassName + ': ' + E.Message;
    var MessageText := E.Message;
    if MessageText.Trim = '' then
      MessageText := E.ClassName;
    if FState.Session.EmulationFaulted and (FState.Session.Emulation <> nil) then
    begin
      var Generation := FLoadGeneration;
      ShowRetroMessage(FView, MessageText, TRetroDialogKind.Error, 'End emulation',
        procedure
        begin
          if (Generation = FLoadGeneration) and FState.Session.EmulationFaulted then
            FView.Stop;
        end);
    end
    else
      ShowRetroMessage(FView, MessageText);
  end;
end;

procedure TSessionController.DialogActivityChanged(Sender: TObject);
begin
  if FState.Session.SnapshotBusy then
  begin
    FView.SyncActivity;
    Exit;
  end;
  if RetroDialogVisible(FView) then
  begin
    FState.Session.DialogCore := FState.Session.Emulation;
    FState.Session.DialogWasPaused := (FState.Session.Emulation = nil) or FState.Session.Emulation.IsPaused;
    FView.FormDeactivate(FView);
    if (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted then
      FState.Session.Emulation.Pause;
  end
  else
  begin
    FState.Input.SuppressInputUntilRelease := True;
    FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
    if (FState.Session.DialogCore <> nil) and (FState.Session.DialogCore = FState.Session.Emulation) and
      not FState.Session.DialogWasPaused and not FState.Session.EmulationFaulted and not FState.Session.UserPaused and
      not FState.Session.AutoPaused and {$IFDEF ISMOBILE}not FState.Mobile.InBackground and {$ENDIF} not FState.Session.OpeningRom and
      not FState.Browser.ViewingLibrary and not FState.Session.Reporting and not FView.HelpPageActive and
      (FState.Settings.View = nil) and (FState.Help.View = nil) then
    begin
      {$IFNDEF ISMOBILE}
      if not IsNetplayActive and FState.Preferences.PauseOnFocusLoss and not FView.HostInputHasFocus then
        FState.Session.AutoPaused := True
      else
      {$ENDIF}
        FState.Session.Emulation.Resume;
    end;
    FState.Session.DialogCore := nil;
  end;
  FView.SyncActivity;
end;

procedure TSessionController.UpdateVirtualButtons;
begin
  if (FState.Input.Gamepad <> nil) and (FState.Session.Emulation <> nil) then
  begin
    var Controls: IEmulationVirtualControls;
    if Supports(FState.Session.Emulation, IEmulationVirtualControls, Controls) then
      FState.Input.Gamepad.ButtonMask := Controls.GetVirtualButtons;
  end;
end;

procedure TSessionController.SyncActivity;
begin
  if FState.Session.SnapshotBusy then
  begin
    {$IF Defined(LINUX)}
    FView.SetFramePollEnabled(False);
    {$ENDIF}
    FView.TimerUpdate.Enabled := False;
    // Keep polling host devices for the native snapshot's Cancel overlay.
    if RetroDialogVisible(FView) and (FState.Input.Manager <> nil) then
      FView.TimerUpdate.Enabled := True;
    FView.ButtonReset.Enabled := False;
    FView.GamePause.Enabled := False;
    if FState.Browser.Tools[1] <> nil then
      FState.Browser.Tools[1].Enabled := False;
    if FState.Browser.ScreenshotTool <> nil then
      FState.Browser.ScreenshotTool.Enabled := False;
    Exit;
  end;
  if FState.Settings.ApplyPending then
    FView.SettingsApplied(FView);
  if FAchievementRefreshPending then
    RefreshAchievements;
  UpdateVirtualButtons;
  if RetroDialogVisible(FView) and (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted and
    (FState.Session.DialogCore <> FState.Session.Emulation) then
  begin
    // A queued message may survive loading a new session.
    FState.Session.DialogCore := FState.Session.Emulation;
    FState.Session.DialogWasPaused := FState.Session.UserPaused;
    FState.Session.Emulation.Pause;
  end;
  FView.ButtonReset.Enabled := (FState.Session.Emulation <> nil) and not FState.Session.OpeningRom and
    not FState.Session.PendingLaunchChoice and not FState.Browser.ViewingLibrary and
    (FState.Settings.View = nil) and (FState.Help.View = nil);
  FView.GamePause.Enabled := (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted and not FState.Session.OpeningRom;
  var UserPaused := (FState.Session.Emulation <> nil) and (FState.Session.UserPaused or FState.Session.AutoPaused);
  FView.GamePauseIcon.Visible := not UserPaused;
  FView.GameResumeIcon.Visible := UserPaused;
  if UserPaused then
  begin
    FView.GamePause.Hint := Translate('Resume');
    FView.GamePause.StyleLookup := 'buttonstyle_accent';
    FView.GamePause.TextSettings.FontColor := ThemeBackgroundColor;
  end
  else
  begin
    FView.GamePause.Hint := Translate('Pause');
    FView.GamePause.StyleLookup := 'buttonstyle';
    FView.GamePause.TextSettings.FontColor := ThemeTextColor;
  end;
  {$IFNDEF ISMOBILE}
  if FView.GamePauseIcon.Align = TAlignLayout.Center then
    FView.GamePause.Text := ''
  else
    FView.GamePause.Text := FView.GamePause.Hint;
  if PlatformSessionHandler(FState.Input.SystemId).ShowPauseShortcut(RuntimeContext) then
    FView.GamePause.Hint := FView.GamePause.Hint + ' · P';
  // Changing the style recreates its text resource, including its margins.
  FView.GamePause.ApplyStyleLookup;
  FView.GamePause.StylesData['text.Margins.Left'] := 36;
  FView.GamePause.StylesData['text.Margins.Right'] := 10;
  {$ENDIF}
  if FState.Browser.Tools[0] <> nil then
  begin
    FState.Browser.Tools[1].Enabled := (FState.Session.Emulation <> nil) and FState.Session.Emulation.SupportsSnapshots and not FState.Session.OpeningRom;
    FState.Browser.Tools[4].Enabled := not FState.Session.OpeningRom;
  end;
  if FState.Browser.ScreenshotTool <> nil then
    FState.Browser.ScreenshotTool.Enabled := (FState.Session.Emulation <> nil) and not FState.Session.OpeningRom;
  {$IFNDEF ISMOBILE}
  var HadGamepad := (FState.Input.Gamepad <> nil) and FState.Input.Gamepad.Visible;
  {$ENDIF}
  PlatformSessionHandler(FState.Input.SystemId).SyncActivity(RuntimeContext);
  {$IFNDEF ISMOBILE}
  if HadGamepad or ((FState.Input.Gamepad <> nil) and FState.Input.Gamepad.Visible) then
  begin
    PlatformSessionHandler(FState.Input.SystemId).LayoutControls(RuntimeContext);
    PlatformSessionHandler(FState.Input.SystemId).ApplyActivityGate(RuntimeContext);
  end;
  {$ENDIF}
  {$IFDEF ISMOBILE}
  SyncSessionTouch(RuntimeContext);
  PlatformSessionHandler(FState.Input.SystemId).LayoutControls(RuntimeContext);
  PlatformSessionHandler(FState.Input.SystemId).ApplyActivityGate(RuntimeContext);
  var Paused := FState.Mobile.InBackground or FView.LayoutMobileMenuOverlay.Visible or FState.Session.OpeningRom or FState.Browser.ViewingLibrary or FState.Session.UserPaused or
    (FState.Settings.View <> nil) or (FState.Help.View <> nil) or FView.HelpPageActive or
    RetroDialogVisible(FView) or FState.Session.Reporting;
  if Paused <> FState.Mobile.ActivityPaused then
  begin
    FState.Mobile.ActivityPaused := Paused;
    if FState.Session.Emulation <> nil then
      if Paused then
      begin
        FView.FormDeactivate(FView);
        FState.Session.Emulation.Pause;
      end
      else if not FState.Session.EmulationFaulted then
        FState.Session.Emulation.Resume;
  end;
  var DialogInput := RetroDialogVisible(FView) and (FView.Active or FView.HostInputHasFocus);
  var LibraryInput := (FState.Input.Manager <> nil) and not FState.Input.PollingFailed and
    (FView.HostInputHasFocus or DialogInput) and not FState.Session.Reporting and
    (DialogInput or (not FView.HelpPageActive and (FState.Browser.ViewingLibrary or (FState.Settings.View <> nil))));
  FView.TimerUpdate.Enabled := not FState.Mobile.InBackground and
    (LibraryInput or FState.Session.OpeningRom or ((FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted));
  {$ELSE}

  // Library controllers and settings capture need polling even before a core
  // is started. Frame rendering remains limited to a running core.
  var DialogInput := RetroDialogVisible(FView) and (FView.Active or FView.HostInputHasFocus);
  var NeedsInput := (FState.Input.Manager <> nil) and not FState.Input.PollingFailed and
    (FView.HostInputHasFocus or DialogInput) and (not FState.Session.OpeningRom or DialogInput) and
    not FState.Session.Reporting and (DialogInput or (not FView.HelpPageActive and
    ((FState.Settings.View <> nil) or FState.Browser.ViewingLibrary or (FState.Session.Emulation <> nil))));
  var NeedsFrames := (FState.Session.Emulation <> nil) and
    not FState.Session.EmulationFaulted and not FState.Session.Emulation.IsPaused;
  FView.TimerUpdate.Enabled := NeedsInput or NeedsFrames;
  {$IF Defined(LINUX)}
  FView.SetFramePollEnabled(NeedsFrames and (FState.Settings.View = nil));
  {$ENDIF}
  {$ENDIF}
  FView.SyncMotionSensor;
  FView.PollRumble;
  FView.UpdateGameChrome;
  {$IFDEF ISMOBILE}
  if FStartupMenuPending and not FState.Session.OpeningRom and not RetroDialogVisible(FView) and
    not FState.Mobile.InBackground then
  begin
    FStartupMenuPending := False;
    if FState.Session.UserPaused and not FState.Session.EmulationFaulted then
      FView.OpenGameMenu;
  end;
  {$ENDIF}
end;

procedure TSessionController.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  if not CanClose then
    Exit;
  {$IFNDEF ISMOBILE}
  if not FState.Session.SnapshotBusy then
  begin
    FState.Window.WindowStateSaveAttempted := True;
    try
      FView.SaveWindowState;
    except
      on E: Exception do
      begin
        FState.Window.WindowStateSaved := False;
        FState.Session.LastReportError := E.Message;
        ShowRetroMessage(FView, E.Message);
      end;
    end;
  end;
  {$ENDIF}
  // A preferences write must not bypass joining the emulation worker.
  try
    FView.Stop;
    if FStopPending then
    begin
      FCloseAfterStop := True;
      CanClose := False;
      StartForceCloseTimer;
    end;
  except
    on E: Exception do
    begin
      CanClose := FState.Session.Emulation = nil;
      FState.Session.LastReportError := E.Message;
      ShowRetroMessage(FView, E.Message);
    end;
  end;
end;

procedure TSessionController.StartForceCloseTimer;
const
  SnapshotCloseGraceMS = 5000;
begin
  if FForceCloseOffered or not FState.Session.SnapshotBusy then
    Exit;
  if FForceCloseTimer = nil then
  begin
    FForceCloseTimer := TTimer.Create(nil);
    FForceCloseTimer.Enabled := False;
    FForceCloseTimer.Interval := SnapshotCloseGraceMS;
    FForceCloseTimer.OnTimer := ForceCloseTimerTick;
  end;
  FForceCloseTimer.Enabled := True;
end;

procedure TSessionController.ForceCloseTimerTick(Sender: TObject);
begin
  FForceCloseTimer.Enabled := False;
  if not (FCloseAfterStop and FStopPending and FState.Session.SnapshotBusy) then
    Exit;
  if FForceCloseOwner = nil then
    FForceCloseOwner := TComponent.Create(FView);

  FForceCloseOffered := True;
  ShowRetroConfirmation(FForceCloseOwner,
    Translate('The snapshot operation is still running. If you force RetroMul to close, unsaved progress may be lost.'),
    procedure(Confirmed: Boolean)
    begin
      FForceCloseOffered := False;
      if not Confirmed or not (FCloseAfterStop and FStopPending and FState.Session.SnapshotBusy) then
        Exit;
      // RTL finalization and destroying the form can both join the stuck core.
      // Only the OS can end the process without those waits.
      {$IFDEF MSWINDOWS}
      if not Winapi.Windows.TerminateProcess(Winapi.Windows.GetCurrentProcess, 1) then
        RaiseLastOSError;
      {$ELSE}
      Posix.Unistd._exit(1);
      {$ENDIF}
    end, 'Force close', 'Keep waiting', True);
end;

procedure TSessionController.ClearForceClosePrompt;
begin
  if FForceCloseTimer <> nil then
    FForceCloseTimer.Enabled := False;
  if FForceCloseOffered then
  begin
    FForceCloseOffered := False;
    CloseRetroConfirmation(FForceCloseOwner);
  end;
end;

procedure TSessionController.FormSaveState(Sender: TObject);
begin
  try
    FView.Save;
  except
    on E: Exception do
      ShowRetroMessage(FView, E.Message);
  end;
end;

procedure TSessionController.ButtonOpenClick(Sender: TObject);
begin
  try
    OpenRom;
  except
    on E: Exception do
      ShowRetroMessage(FView, E.Message);
  end;
end;

procedure TSessionController.ButtonOpenOpticalDiscClick(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom then
    Exit;

  var Drives := OpticalCDDrives;
  if Length(Drives) = 0 then
  begin
    ShowRetroMessage(FView, Translate('No optical drives found.'));
    Exit;
  end;
  var IsAlive := FState.Session.CallbackAlive;
  var OpenDrive: TProc<Integer> :=
    procedure(Index: Integer)
    begin
      if not IsAlive() or (Index < 0) or (Index >= Length(Drives)) then
        Exit;
      FState.Session.ReportLaunchSource := 'optical_drive';
      try
        SelectDocument(OpticalCDLocation(Drives[Index]));
      except
        on E: Exception do
          ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
      end;
    end;
  if Length(Drives) = 1 then
    OpenDrive(0)
  else
    ShowRetroOpticalDriveChoice(FView, Drives, OpenDrive);
end;

procedure TSessionController.OpenRom;
begin
  FState.Session.ReportLaunchSource := 'file_picker';
  SelectDocument;
end;

procedure TSessionController.SelectDocument(const FileName: string);
begin
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom then
    Exit;

  if (FState.Help.View <> nil) then
    FView.CloseControlsHelp;
  FState.Session.OpeningRom := True;
  FView.FormDeactivate(FView);
  FView.SyncActivity;
  var IsAlive: TFunc<Boolean> := FState.Session.CallbackAlive;
  var Completion: TStorageSelectionCallback :=
    procedure(const Selection: TStorageSelection)
    begin
      if not IsAlive() then
        Exit;

      try
        try
          if Selection.Error <> '' then
            raise Exception.Create(Selection.Error);
          if not Selection.Cancelled then
            FView.LoadRom(Selection.Location, FState.Session.Storage.Describe(Selection.Location).Name);
        except
          on E: Exception do
            ShowRetroMessage(FView, E.Message);
        end;
      finally
        FinishFileSelection;
      end;
    end;
  try
    if FileName <> '' then
    begin
      var Selection := Default(TStorageSelection);
      Selection.Location := FileName;
      Completion(Selection);
    end
    else
    begin
      FView.ImageLogo.Visible := False;
      FState.Session.Storage.SelectRom(Completion);
    end;
  except
    FinishFileSelection;
    raise;
  end;
end;

procedure TSessionController.FinishFileSelection;
begin
  if FLoadingCore or FSelectingPlatform or FState.Session.PendingLaunchChoice then
    Exit;

  {$IFDEF ANDROID}
  FState.Mobile.Transfer.Finish;
  FState.Mobile.PlatformDocumentSelected := nil;
  FState.Mobile.PlatformDocumentFolder := '';
  FState.Mobile.PlatformDocumentExtension := '';
  FState.Mobile.PlatformDocumentCore := nil;
  {$ENDIF}
  FState.Session.OpeningRom := False;
  FView.FormActivate(FView);
end;

function TSessionController.CanAcceptRomDrop(const Data: TDragObject): Boolean;
begin
  Result := not (csDestroying in FView.ComponentState) and not FState.Session.SnapshotBusy and not FState.Session.OpeningRom and
    not FState.Help.Closing and (FState.Settings.View = nil) and
    (FView.ScreenTabs.ActiveTab <> FView.SettingsScreen) and not FView.HelpPageActive and (Length(Data.Files) = 1);
  if Result then
    // Like the file picker, accept renamed ROMs and validate their contents on load.
    Result := TFile.Exists(Data.Files[0]);
end;

procedure TSessionController.EndCoreLoading;
begin
  FCancelLoad := nil;
  FState.Session.PreserveOpeningAutosave := False;
  FLoadingCore := False;
  FState.Session.OpeningRom := FState.Session.PendingLaunchChoice or FSelectingPlatform;
  CloseRetroLoading(FView);
  FinishFileSelection;
end;

procedure TSessionController.CancelCoreLoading;
begin
  if not FLoadingCore then
    Exit;

  if Assigned(FCancelLoad) then
    FCancelLoad();
  Inc(FLoadGeneration);
  EndCoreLoading;
end;

procedure TSessionController.StartLanFromCommandLine;
begin
  var Options: TNetplayOptions;
  var RomIndex: Integer;
  if SameText(ParamStr(1), '--netplay-host') then
  begin
    Options.Role := TNetplayRole.Host;
    RomIndex := 2;
  end
  else if SameText(ParamStr(1), '--netplay-join') then
  begin
    Options.Role := TNetplayRole.Guest;
    Options.Address := ParamStr(2);
    RomIndex := 3;
  end
  else
    Exit;

  var Port := NETPLAY_DEFAULT_PORT;
  if (ParamCount < RomIndex) or (ParamCount > RomIndex + 1) or
    ((ParamCount = RomIndex + 1) and not TryStrToInt(ParamStr(RomIndex + 1), Port)) or
    (Port < 1) or (Port > High(Word)) then
  begin
    ShowRetroMessage(FView, '--netplay-host <ROM> [port]' + sLineBreak +
      '--netplay-join <host IPv4> <ROM> [port]');
    Exit;
  end;
  Options.Port := Port;
  Inc(FLoadGeneration);
  BeginGameLoading(ExpandFileName(ParamStr(RomIndex)), '', False, '', 'nes', '', False,
    procedure(Core: IEmulationCore)
    begin
      var Netplay: INetplayCore;
      if not Supports(Core, INetplayCore, Netplay) then
        raise ENetplay.Create('The selected core does not support LAN netplay');
      Netplay.ConfigureNetplay(Options);
    end);
end;

procedure TSessionController.LoadRom(const FileName: string; const DisplayName: string; StartPaused: Boolean; const SnapshotName, LibraryPlatformId: string);
begin
  if FState.Session.SnapshotBusy or FLoadingCore or FSelectingPlatform or FState.Session.PendingLaunchChoice then
    Exit;
  Inc(FLoadGeneration);
  BeginGameLoading(FileName, DisplayName, StartPaused, SnapshotName, '', LibraryPlatformId, SnapshotName = '');
end;

procedure TSessionController.ConfirmMedia(const Virus: string; Proceed: TProc);
begin
  if Virus = '' then
  begin
    Proceed();
    Exit;
  end;

  var IsAlive := FState.Session.CallbackAlive;
  var Generation := FLoadGeneration;
  FState.Session.PendingLaunchChoice := True;
  try
    ShowRetroConfirmation(FView, Format(Translate('The %s virus was detected on the boot disk. Launch the game anyway?'), [Virus]),
      procedure(Confirmed: Boolean)
      begin
        if not IsAlive() or (Generation <> FLoadGeneration) then
          Exit;
        FState.Session.PendingLaunchChoice := False;
        try
          if Confirmed then
            Proceed();
        finally
          FinishFileSelection;
          FView.SyncActivity;
        end;
      end, 'Launch game', 'Cancel launch');
  except
    FState.Session.PendingLaunchChoice := False;
    raise;
  end;
end;

procedure TSessionController.OfferAutosaveChoice(Core: IEmulationCore; FileName, DisplayName, Path, PlatformId: string; StartPaused: Boolean);
begin
  var Text := Translate('An autosave was found for this game. Load it?') + sLineBreak + sLineBreak;
  if FState.Autosave.OnExit then
    Text := Text + Translate('The autosave will be overwritten when you exit the game.')
  else
    Text := Text + Translate('Autosave on exit is disabled.');
  if FState.Autosave.Periodic then
    Text := Text + sLineBreak + Translate('Periodic autosaving will also overwrite this autosave.');

  var IsAlive := FState.Session.CallbackAlive;
  var Generation := FLoadGeneration;
  FState.Session.PendingLaunchChoice := True;
  FState.Session.OpeningRom := True;
  // Queue the choice before closing loading so the previous game stays paused
  // until the whole modal sequence ends.
  try
    ShowRetroChoice(FView, Text,
      procedure(Choice: TRetroDialogChoice)
      begin
        if not IsAlive() or (Generation <> FLoadGeneration) then
          Exit;
        FState.Session.PendingLaunchChoice := False;
        try
          if Choice <> TRetroDialogChoice.Cancel then
          begin
            var Snapshot := '';
            if Choice = TRetroDialogChoice.Accept then
            begin
              Snapshot := Path;
              var PreviousDirectory := FView.GameSnapshotDirectory;
              FState.Session.PreserveOpeningAutosave :=
                SameFileName(ExcludeTrailingPathDelimiter(PreviousDirectory), ExtractFileDir(Path));
              FState.Session.LastReportLaunchState := 'snapshot';
            end;
            LaunchLoadedCore(Core, FileName, DisplayName, Snapshot, PlatformId,
              StartPaused or (Choice = TRetroDialogChoice.Accept));
          end;
        finally
          FState.Session.PreserveOpeningAutosave := False;
          FinishFileSelection;
          FView.SyncActivity;
        end;
      end, 'Load autosave', 'Start new game', 'Cancel launch');
  except
    FState.Session.PendingLaunchChoice := False;
    raise;
  end;
end;

procedure TSessionController.LaunchLoadedCore(const Core: IEmulationCore; const FileName, DisplayName, Snapshot, PlatformId: string; StartPaused: Boolean);
begin
  var NewCore := Core;
  var Location := FileName;
  var Title := DisplayName;
  var SnapshotName := Snapshot;
  {$IFDEF ISMOBILE}
  // The autosave choice and explicit snapshot selection converge here.
  StartPaused := (SnapshotName <> '') and FState.Preferences.StartPaused;
  {$ELSE}
  if (FState.Browser.View <> nil) and FState.Browser.View.GamepadMode then
    StartPaused := False;
  {$ENDIF}
  var platform := PlatformId;
  var Generation := FLoadGeneration;
  var Install: TProc :=
    procedure
    begin
      if Generation <> FLoadGeneration then
        Exit;
      try
        InstallCore(NewCore, Location, Title, StartPaused);
        FLaunchPlatform := platform;
        if FLaunchPlatform = '' then
          FLaunchPlatform := NewCore.SystemId;
        if SnapshotName <> '' then
          FView.LoadSnapshot(SnapshotName);
        {$IFDEF ISMOBILE}
        if StartPaused then
        begin
          FStartupMenuPending := True;
          FView.SyncActivity;
        end;
        {$ENDIF}
          except
        on E: Exception do
        begin
          FState.Session.LastReportError := E.Message;
          ShowRetroMessage(FView, Translate('Unable to open game: ') + TranslateCoreMessage(E.Message));
        end;
      end;
    end;
  if not FView.DeferSessionTransition(not FState.Session.PreserveOpeningAutosave, Install) then
    Install();
end;

procedure TSessionController.ResetConsole(Hard: Boolean);
begin
  if (Hard and IsNetplayActive) or FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or FState.Session.OpeningRom or
    FLoadingCore or FSelectingPlatform or FState.Session.PendingLaunchChoice or FState.Browser.ViewingLibrary or
    (FState.Settings.View <> nil) or (FState.Help.View <> nil) then
    Exit;
  if Hard then
  begin
    HardRestart;
    Exit;
  end;
  FView.TimerUpdate.Enabled := False;
  try
    if FState.Input.Rumble <> nil then
      FState.Input.Rumble.Reset;
    FState.Session.Emulation.Reset;
    FState.Session.UserPaused := False;
    FState.Session.EmulationFaulted := False;
    {$IFDEF ISMOBILE}
    if FState.Mobile.ActivityPaused then
      FState.Session.Emulation.Pause;
    {$ENDIF}
    FView.SyncActivity;
    FView.SetStatus(FState.Session.RomDisplayName);
  except
    FView.StopOnError;
    raise;
  end;
end;

procedure TSessionController.HardRestart;
begin
  if IsNetplayActive or FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or FState.Session.OpeningRom or
    FLoadingCore or FSelectingPlatform or FState.Session.PendingLaunchChoice then
    Exit;

  // Use the normal replacement path to preserve battery RAM and rebuild
  // peripherals, video and timing. Bypass the autosave prompt/restoration:
  // a hard restart must start a fresh machine with the saved configuration.
  BeginGameLoading(FState.Session.RomLocation, FState.Session.RomDisplayName, False, '', FLaunchPlatform);
  FState.Input.SuppressInputUntilRelease := True;
end;

procedure TSessionController.ChoosePlatform(const FileName, DisplayName: string; StartPaused: Boolean; const SnapshotName: string; const Platforms: TArray<TCorePlatformOption>; const FailedPlatformId, LoadError: string; OfferAutosave: Boolean);
begin
  var IsAlive := FState.Session.CallbackAlive;
  var Generation := FLoadGeneration;
  var Choices := Copy(Platforms);
  var Names: TArray<string>;
  SetLength(Names, Length(Choices));
  for var I := 0 to High(Choices) do
    Names[I] := Translate(Choices[I].Name);
  var PreserveAutosave := FState.Session.PreserveOpeningAutosave;
  FSelectingPlatform := True;
  EndCoreLoading;
  FState.Session.PreserveOpeningAutosave := PreserveAutosave;
  var Text := Translate('This image matches more than one platform. Select the target platform to continue.');
  if LoadError <> '' then
  begin
    var Info: TPlatformInfo;
    var PlatformName := FailedPlatformId;
    if TPlatformRegistry.Find(FailedPlatformId, Info) then
      PlatformName := Translate(Info.Name);
    Text := PlatformName + ': ' + TranslateCoreMessage(LoadError) + sLineBreak + sLineBreak +
      Translate('Select the target platform to continue.');
  end;
  var Title := DisplayName;
  if Title = '' then
    Title := ExtractFileName(FileName);
  try
    ShowRetroPlatformChoice(FView, Text + sLineBreak + sLineBreak + Title, Names,
      procedure(Index: Integer)
      begin
        if not IsAlive() then
          Exit;
        if Generation <> FLoadGeneration then
          Exit;
        FSelectingPlatform := False;
        try
          if (Index >= 0) and (Index < Length(Choices)) then
            BeginGameLoading(FileName, DisplayName, StartPaused, SnapshotName, Choices[Index].Id, '', OfferAutosave)
          else
            FState.Session.PreserveOpeningAutosave := False;
        except
          on E: Exception do
            ShowRetroMessage(FView, Translate('Unable to open game: ') + TranslateCoreMessage(E.Message));
        end;
        FinishFileSelection;
        FView.SyncActivity;
      end);
  except
    FSelectingPlatform := False;
    FState.Session.PreserveOpeningAutosave := False;
    FinishFileSelection;
    raise;
  end;
end;

procedure TSessionController.BeginGameLoading(const FileName, DisplayName: string; StartPaused: Boolean; const SnapshotName: string; const PlatformId, PreferredPlatformId: string; OfferAutosave: Boolean; const ConfigureCore: TProc<IEmulationCore>);
begin
  FState.Session.LastReportRom := FileName;
  FState.Session.LastReportFilename := FState.Session.Storage.Describe(FileName).Name;
  FState.Session.LastReportPlatform := PlatformId;
  if PlatformId = '' then
    FState.Session.LastReportPlatform := PreferredPlatformId;
  FState.Session.LastReportLaunch := FState.Session.ReportLaunchSource;
  if FState.Session.LastReportLaunch = '' then
    FState.Session.LastReportLaunch := 'direct';
  FState.Session.ReportLaunchSource := '';
  FState.Session.LastReportLaunchState := 'rom';
  if SnapshotName <> '' then
    FState.Session.LastReportLaunchState := 'snapshot';
  FState.Session.LastReportError := '';
  var SourceName := FileName;
  if FileName.StartsWith('content://', True) then
    SourceName := FState.Session.Storage.Describe(FileName).Name;
  if IsOpticalCDLocation(FileName) then
    SourceName := FState.Session.LastReportFilename;
  // Recognition can open large discs or unpack archives regardless of the
  // filename extension. Keep the entire load off the UI thread for every core.
  // Capture only immutable arguments and storage for the worker. All form/core
  // replacement and lifetime checks run on the main thread.
  var Storage := FState.Session.Storage;
  var IsAlive := FState.Session.CallbackAlive;
  var Path := FileName;
  var Title := DisplayName;
  if (Title = '') and IsOpticalCDLocation(Path) then
    Title := SourceName;
  var Snapshot := SnapshotName;
  var Paused := StartPaused;
  var TargetPlatform := PlatformId;
  var PreferredPlatform := PreferredPlatformId;
  var Configure := ConfigureCore;
  var Generation := FLoadGeneration;
  var CheckCancelled := NewLoadCancellation(FCancelLoad);
  FLoadingCore := True;
  FState.Session.OpeningRom := True;
  FView.FormDeactivate(FView);
  ShowRetroLoading(FView, SourceName,
    procedure
    begin
      CancelCoreLoading;
    end);
  FView.SyncActivity;
  try
    TThread.CreateAnonymousThread(
      procedure
      var
        Core: IEmulationCore;
        ErrorText: string;
        Platforms: TArray<TCorePlatformOption>;
        FailedPlatformId, LoadError: string;
        Autosave, Virus: string;
      begin
        var Scope := TStorage.BeginReadCancellation(CheckCancelled);
        try
          CheckCancelled();
          var Stream := Storage.OpenRead(Path);
          try
            if Stream is TPhysicalCDSource then
            begin
              var Source := TPhysicalCDSource(Stream);
              if not SameText(Path, Source.Location) then
              begin
                Path := Source.Location;
                if Source.DisplayName <> '' then
                  Title := Source.DisplayName;
              end;
            end;
            Core := LoadEmulationCore(Stream, Storage, Path, TargetPlatform, PreferredPlatform, ErrorText);
            CheckCancelled();
            if (Core <> nil) and Assigned(Configure) then
              Configure(Core);
          finally
            Stream.Free;
          end;
          var Media: IEmulationMediaCheck;
          if Supports(Core, IEmulationMediaCheck, Media) then
            Virus := Media.BootVirusName;
          var Info: IEmulationSnapshotLocation;
          if (Core <> nil) and OfferAutosave and Core.SupportsSnapshots and Supports(Core, IEmulationSnapshotLocation, Info) then
            Autosave := FindAutosave(Storage, Info.GetSnapshotDirectory);
        except
          on E: ECoreSelectionRequired do
          begin
            if Assigned(Configure) then
              ErrorText := E.Message
            else
            begin
              Platforms := Copy(E.Platforms);
              FailedPlatformId := E.FailedPlatformId;
              LoadError := E.LoadError;
            end;
          end;
          on E: Exception do
            ErrorText := E.Message;
        end;
        Scope := nil;
        try
          CheckCancelled();
        except
          on E: EAbort do
            Exit;
        end;
        TThread.ForceQueue(nil,
          procedure
          begin
            if not IsAlive() then
              Exit;

            if Generation <> FLoadGeneration then
              Exit;

            if IsOpticalCDLocation(Path) then
            begin
              FState.Session.LastReportRom := Path;
              FState.Session.LastReportFilename := Title;
            end;
            if Length(Platforms) > 0 then
            begin
              ChoosePlatform(Path, Title, Paused, Snapshot, Platforms, FailedPlatformId, LoadError, OfferAutosave);
              Exit;
            end;
            try
              if ErrorText <> '' then
              begin
                FState.Session.LastReportError := ErrorText;
                ShowRetroMessage(FView, Translate('Unable to open game: ') + TranslateCoreMessage(ErrorText));
              end
              else
                ConfirmMedia(Virus,
                  procedure
                  begin
                    if Autosave <> '' then
                      OfferAutosaveChoice(Core, Path, Title, Autosave, TargetPlatform, Paused)
                    else
                      LaunchLoadedCore(Core, Path, Title, Snapshot, TargetPlatform, Paused);
                  end);
            finally
              EndCoreLoading;
            end;
          end);
      end).Start;
  except
    EndCoreLoading;
    raise;
  end;
end;

procedure TSessionController.InstallCore(const NewEmulation: IEmulationCore; const FileName, DisplayName: string; StartPaused: Boolean);
begin
  {$IFDEF ISMOBILE}
  FStartupMenuPending := False;
  {$ENDIF}
  FView.ImageLogo.Visible := False;
  // Construct first: an invalid ROM leaves the current worker running.
  if FState.Session.Emulation <> nil then
    StopCurrentCore;

  if FState.Input.Gamepad <> nil then
    FState.Input.Gamepad.ReleaseAll;
  ReleaseSessionInputs(RuntimeContext);
  FView.TimerUpdate.Enabled := False;
  if FState.Input.Rumble <> nil then
    FState.Input.Rumble.Reset;
  DisconnectSession;
  FState.Session.Emulation := nil; // Join before replacing the session.
  FView.SyncMotionSensor;
  FState.Session.Emulation := NewEmulation;
  FState.Session.PlatformTitle := Translate(NewEmulation.Name);
  FState.Session.PausedTitle := Translate('Paused');
  FState.Session.FinishedTitle := Translate('Emulation finished');
  FShowingFinished := False;
  FView.LabelPaused.Text := FState.Session.PausedTitle;
  FLastRateDisplay := 0;
  FFrameRateStatus := Default(TEmulatorFrame);
  FState.Session.LastReportPlatform := NewEmulation.SystemId;
  FState.Session.PreserveOpeningAutosave := False;
  FState.Session.PendingLaunchChoice := False;

  var platform := TPlatformRegistry.Require(FState.Session.Emulation.SystemId);
  var InputSystem := platform.Id;
  FView.LoadHostInput(InputSystem);
  PlatformSessionHandler(InputSystem).Connect(RuntimeContext);

  FState.Session.UserPaused := StartPaused;
  FState.Session.AutoPaused := False;
  FState.Session.AutoPaused := False;

  var VideoIni := FState.Session.Storage.ReadConfig(FState.Session.Emulation.Config.FileName);
  try
    FView.ImageCanvas.LoadSettings(VideoIni);
  finally
    VideoIni.Free;
  end;
  FView.ImageCanvas.DisableInterpolation := SameText(FState.Session.Emulation.Config.Filter, 'nearest');
  FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
  FState.Session.RomLocation := FileName;
  FState.Session.RomMetadata := nil;
  var MetadataCore: IEmulationRomMetadata;
  if Supports(FState.Session.Emulation, IEmulationRomMetadata, MetadataCore) then
    FState.Session.RomMetadata := MetadataCore.RomMetadata;
  FState.Session.RomDisplayName := DisplayName;
  if FState.Session.RomDisplayName = '' then
    FState.Session.RomDisplayName := ExtractFileName(FileName);
  FState.Session.SoundErrorShown := False;
  try
    FView.ImageCanvas.Bitmap.Clear(TAlphaColors.Black);
    FState.Session.EmulationFaulted := False;
    if FState.Session.UserPaused then
      FState.Session.Emulation.Pause;
    {$IFDEF ISMOBILE}
    if FState.Mobile.ActivityPaused then
      FState.Session.Emulation.Pause;
    {$ENDIF}
    FVideoOutput := TVideoOutput.Create(NewEmulation, FView.ImageCanvas.Backend);
    FState.Session.Emulation.Start;
    RefreshAchievements;
    FState.Autosave.LastTick := FView.AutosaveClock;
    var Info: IEmulationSnapshotLocation;
    var Directory := '';
    if FState.Session.Emulation.SupportsSnapshots and
      Supports(FState.Session.Emulation, IEmulationSnapshotLocation, Info) then
      Directory := Info.GetSnapshotDirectory;
    if FState.Browser.View <> nil then
    begin
      FState.Browser.View.RecordSession(FileName, Directory, platform.Id, DisplayName, FState.Session.RomMetadata);
      if FState.Browser.View.GamepadMode then
        PictureTransition(FState.Browser.View, ptScreen);
      FState.Browser.View.Visible := False;
      FView.ScreenTabs.ActiveTab := FView.GameScreen;
      FView.LayoutClient.Visible := True;
      FState.Browser.ViewingLibrary := False;
      FView.LayoutClient.SetFocus;
      {$IFNDEF ISMOBILE}
      if FState.Preferences.StartFullscreen and not FView.FullScreen then
        FView.SwitchFullScreen;
      {$ENDIF}
    end;
    FView.SyncActivity;
    FView.SetStatus(FState.Session.PlatformTitle + ' - ' + FState.Session.RomDisplayName);
  except
    FView.StopOnError;
    raise;
  end;
end;

procedure TSessionController.ButtonCloseRomClick(Sender: TObject);
begin
  FView.Stop;
end;

procedure TSessionController.StopCurrentCore;
begin
  try
    FState.Session.Emulation.Stop;
  except
    // The worker has joined, but a failed battery write still belongs to this
    // session. Skip autosaving the stopped worker on a subsequent close/retry.
    FState.Session.EmulationFaulted := True;
    FView.TimerUpdate.Enabled := False;
    raise;
  end;
end;

procedure TSessionController.Stop;
begin
  if FStopping or FStopPending then
    Exit;
  {$IFDEF ISMOBILE}
  FStartupMenuPending := False;
  {$ENDIF}
  CancelCoreLoading;
  Inc(FLoadGeneration);
  FStopPending := FView.DeferSessionTransition(True,
    procedure
    begin
      FStopPending := False;
      ClearForceClosePrompt;
      FinishStop;
      if FCloseAfterStop then
      begin
        FCloseAfterStop := False;
        FView.Close;
      end;
    end);
  if not FStopPending then
    FinishStop;
end;

procedure TSessionController.FinishStop;
var
  ErrorText: string;

  procedure RememberError(E: Exception);
  begin
    if ErrorText <> '' then
      ErrorText := ErrorText + sLineBreak;
    ErrorText := ErrorText + E.Message;
  end;

begin
  if FStopping then
    Exit;
  FStopping := True;
  try
    // Closing may be synchronous or resumed after the autosave callback.
    var Closing := FCloseAfterStop or (TFmxFormState.Closing in FView.FormState);

    try
      FView.FormDeactivate(FView);
    except
      on E: Exception do
        RememberError(E);
    end;
    if FState.Session.Emulation <> nil then
    begin
      FView.TimerUpdate.Enabled := False;
      try
        StopCurrentCore;
      except
        on E: Exception do
          RememberError(E);
      end;
      try
        DisconnectSession;
      except
        on E: Exception do
          RememberError(E);
      end;
      FView.ImageCanvas.Mode := TBitmapShaderMode.Original;
      FView.ImageCanvas.Bitmap := nil;
      FView.ImageLogo.Visible := True;
      try
        FState.Session.Emulation := nil;
      except
        on E: Exception do
          RememberError(E);
      end;
    end;
    if not Closing and (FState.Browser.View <> nil) then
      FView.LibraryBack(FView);
    FState.Session.PendingLaunchChoice := False;
    FState.Session.OpeningRom := False;
    FState.Session.RomLocation := '';
    FState.Session.RomMetadata := nil;
    FState.Session.EmulationFaulted := False;
    FState.Session.UserPaused := False;
    FState.Session.AutoPaused := False;
    try
      FState.Session.DialogCore := nil;
    except
      on E: Exception do
        RememberError(E);
    end;
    FView.SyncActivity;
    if ErrorText <> '' then
    begin
      FState.Session.LastReportError := ErrorText;
      ShowRetroMessage(FView, TranslateCoreMessage(ErrorText));
    end;
  finally
    FStopping := False;
  end;
end;

procedure TSessionController.StopOnError;
begin
  FState.Session.EmulationFaulted := True;
  FView.TimerUpdate.Enabled := False;
  if FState.Session.SnapshotBusy then
    Exit;
  if FState.Session.Emulation <> nil then
  try
    FState.Session.Emulation.Pause;
  except
    on E: Exception do
      FState.Session.LastReportError := E.Message;
  end;
  FView.FormDeactivate(FView);
  FView.SetStatus(Translate('Stopped after error - ') + FState.Session.RomDisplayName);
  FView.SyncActivity;
end;

procedure TSessionController.TimerUpdateTimer(Sender: TObject);
begin
  if FState.Session.SnapshotBusy then
  begin
    if RetroDialogVisible(FView) and not FState.Input.PollingFailed then
    try
      FView.PollHostInput;
    except
      on E: Exception do
      begin
        FState.Input.PollingFailed := True;
        FState.Session.LastReportError := E.Message;
      end;
    end;
    Exit;
  end;
  if (FState.Input.Manager <> nil) and not FState.Input.PollingFailed then
  try
    FView.PollHostInput;
  except
    on E: Exception do
    begin
      FState.Session.LastReportError := E.Message;
      FState.Input.PollingFailed := True;
      FState.Input.Manager.Enabled := False;
      FView.FormDeactivate(FView);
      if FState.Session.Emulation <> nil then
      begin
        FState.Session.UserPaused := True;
        FState.Session.Emulation.Pause;
      end;
      FView.SyncActivity;
      FView.SetStatus(Translate('Input error: ') + TranslateCoreMessage(E.Message));
      ShowRetroMessage(FView, Translate('Input error: ') + TranslateCoreMessage(E.Message));
      Exit;
    end;
  end;

  FView.PollRumble;
  if FState.Settings.View <> nil then
    Exit;

  {$IFDEF ANDROID}
  FView.PollDocumentTransfer;
  {$ENDIF}

  {$IFDEF ISMOBILE}
  if FState.Session.OpeningRom then
    Exit;
  {$ENDIF}

  if FState.Session.EmulationFaulted or not FView.TimerUpdate.Enabled or (FState.Session.Emulation = nil) then
    Exit;

  FView.UpdatePauseOverlay;
  try
    FView.PollMotionSensor;
    FView.UpdatePeripheralFeedback;
    FView.UpdateFrame;
    FView.PollAutosave;
  except
    FView.StopOnError;
    raise;
  end;
end;

{$IF Defined(LINUX)}
procedure TSessionController.FramePollTick;
begin
  if not FView.TimerUpdate.Enabled or FState.Session.SnapshotBusy or
    FState.Session.EmulationFaulted or (FState.Session.Emulation = nil) or
    (FState.Settings.View <> nil) then
    Exit;
  try
    var Video: TEmulationVideoFrame;
    if (FVideoOutput <> nil) and FVideoOutput.TryAcquire(Video) then
    begin
      UpdateFrameRate(Video.Frame);
      PresentFrame(Video);
    end
    else
      ExpireFrameRate;
  except
    FView.StopOnError;
    raise;
  end;
end;
{$ENDIF}

function TSessionController.UpdateFrame: Boolean;
begin
  Result := False;
  if FState.Session.SnapshotBusy then
    Exit;
  UpdateVirtualButtons;
  if FState.Session.Emulation = nil then
    Exit;

  var Video: TEmulationVideoFrame;
  var NewFrame: Boolean;
  {$IF Defined(LINUX)}
  // The dedicated platform timer owns frame retrieval while it is active.
  if FView.HasFramePoll then
    NewFrame := False
  else
  {$ENDIF}
    NewFrame := (FVideoOutput <> nil) and FVideoOutput.TryAcquire(Video);
  var AudioDiagnostics: IEmulationAudioDiagnostics;
  if Supports(FState.Session.Emulation, IEmulationAudioDiagnostics, AudioDiagnostics) then
  begin
    var AudioError := AudioDiagnostics.TakeAudioError;
    if (AudioError <> '') and not FState.Session.SoundErrorShown then
    begin
      FState.Session.SoundErrorShown := True;
      FView.ReportAudioError(AudioError);
    end;
  end;

  var ErrorText := FState.Session.Emulation.TakeError;
  if (ErrorText <> '') and not FState.Session.EmulationFaulted then
  begin
    FView.StopOnError;
    raise Exception.Create(ErrorText);
  end;

  var ExternalLinks: IEmulationExternalLinks;
  if not FState.Session.EmulationFaulted and
    Supports(FState.Session.Emulation, IEmulationExternalLinks, ExternalLinks) and not RetroDialogVisible(FView) then
  begin
    var URL := ExternalLinks.TakeExternalLink;
    if URL <> '' then
      ShowRetroMessage(FView, URL, TRetroDialogKind.Information);
  end;

  if not FState.Session.EmulationFaulted then
    if NewFrame then
      UpdateFrameRate(Video.Frame)
    else
      ExpireFrameRate;
  PollAchievements;
  PlatformSessionHandler(FState.Input.SystemId).FrameStatus(RuntimeContext);
  if NewFrame then
    Result := PresentFrame(Video);
end;

procedure TSessionController.UpdateFrameRate(const Frame: TEmulatorFrame);
begin
  // Stall detection needs every frame. Only refresh the caption four times
  // per second, except for a new resolution or a resumed stream.
  FFrameRateTime := TStopwatch.GetTimeStamp;
  var Refresh := (FLastRateDisplay = 0) or (FFrameRateTime - FLastRateDisplay >= TStopwatch.Frequency div 4) or
    (FFrameRateStatus.Width <> Frame.Width) or (FFrameRateStatus.Height <> Frame.Height) or
    ((FFrameRateStatus.FramesPerSecond <= 0) and (Frame.FramesPerSecond > 0));
  FFrameRateStatus.Width := Frame.Width;
  FFrameRateStatus.Height := Frame.Height;
  FFrameRateStatus.FramesPerSecond := Frame.FramesPerSecond;
  if Refresh then
  begin
    FLastRateDisplay := FFrameRateTime;
    ShowFrameRate(FFrameRateStatus);
  end;
end;

procedure TSessionController.ExpireFrameRate;
begin
  if FFrameRateStatus.FramesPerSecond <= 0 then
    Exit;
  // Allow slow producers two frame periods before clearing a stalled count.
  var Timeout := Max(1, 2 / FFrameRateStatus.FramesPerSecond);
  if TStopwatch.GetTimeStamp - FFrameRateTime < Timeout * TStopwatch.Frequency then
    Exit;
  FFrameRateStatus.FramesPerSecond := 0;
  ShowFrameRate(FFrameRateStatus);
end;

procedure TSessionController.ShowFrameRate(const Frame: TEmulatorFrame);
begin
  if FState.Browser.GameFPS <> nil then
    FState.Browser.GameFPS.Text := Format('%.1f FPS   ·   %s   ·   %d × %d',
      [Frame.FramesPerSecond, UpperCase(FState.Input.SystemId), Frame.Width, Frame.Height]);
  {$IFDEF ISMOBILE}
  var FrameStatus := Format('%s - %.1f FPS', [FState.Session.PlatformTitle, Frame.FramesPerSecond]);
  if FView.LabelStatus.Text <> FrameStatus then
    FView.SetStatus(FrameStatus);
  {$ENDIF}
end;

function TSessionController.PresentFrame(var Video: TEmulationVideoFrame): Boolean;
begin
  Result := (FVideoOutput <> nil) and FVideoOutput.Present(Video, FView.ImageCanvas);
  if Result then
  begin
    FState.Session.HasPresentedFrame := True;
    PlatformSessionHandler(FState.Input.SystemId).FramePresented(RuntimeContext);
  end;
end;

procedure TSessionController.PauseClick(Sender: TObject);
begin
  FView.SwitchPause;
end;

procedure TSessionController.SwitchPause;
begin
  if IsNetplayActive or FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted then
    Exit;

  FState.Session.UserPaused := not (FState.Session.UserPaused or FState.Session.AutoPaused);
  FState.Session.AutoPaused := False;
  if FState.Session.UserPaused then
  begin
    FView.FormDeactivate(FView);
    FState.Session.Emulation.Pause;
  end
  else
  begin
    {$IFNDEF ISMOBILE}
    FState.Session.Emulation.Resume;
    {$ENDIF}
  end;
  FView.SyncActivity;
  // SyncActivity can release input again when the mobile pause state changes.
  FState.Input.KeysDown[vkP] := True;
end;

procedure TSessionController.UpdatePauseOverlay;
begin
  var Paused := (FState.Session.Emulation <> nil) and (FState.Session.UserPaused or FState.Session.AutoPaused or FState.Session.Emulation.IsPaused);
  var Completion: IEmulationCompletion;
  var Finished := Supports(FState.Session.Emulation, IEmulationCompletion, Completion) and Completion.IsFinished;
  if Finished <> FShowingFinished then
  begin
    FShowingFinished := Finished;
    if Finished then
      FView.LabelPaused.Text := FState.Session.FinishedTitle
    else
      FView.LabelPaused.Text := FState.Session.PausedTitle;
  end;
  Paused := Paused or Finished;
  {$IFNDEF ISMOBILE}
  if (FControlsHintUntil = 0) and not Paused and (FState.Session.Emulation <> nil) and
    not FState.Session.OpeningRom and not FState.Browser.ViewingLibrary and
    (FState.Browser.View <> nil) and FState.Browser.View.GamepadMode then
  begin
    var Context := Default(TInputRuntimeContext);
    Context.Host := FPlatformHost;
    var HelpKey := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(Context).ControlsHelpKey;
    FView.LabelControlsHint.Text := Translate('Hold Start 1 s') + '  ·  ' + Translate('Game menu') + sLineBreak +
      HelpKey + '  ·  ' + Translate('Controls') + '       Home  ·  ' + Translate('Library');
    FView.LayoutControlsHint.Visible := True;
    FView.LayoutControlsHint.BringToFront;
    FControlsHintUntil := TThread.GetTickCount64 + 5000;
  end;
  if FView.LayoutControlsHint.Visible and (Paused or FState.Browser.ViewingLibrary or
    (FState.Session.Emulation = nil) or (TThread.GetTickCount64 >= FControlsHintUntil)) then
    FView.LayoutControlsHint.Visible := False;
  {$ENDIF}
  Paused := Paused and not FView.LayoutMobileMenuOverlay.Visible;
  FView.ImageCanvas.Opacity := IfThen(Paused, 0.5, 1);
  var ShowOverlay := Paused and not FState.Browser.ViewingLibrary and (FState.Help.View = nil) and (FState.Settings.View = nil);
  if FView.LabelPaused.Visible <> ShowOverlay then
  begin
    FView.LabelPaused.Visible := ShowOverlay;
    if ShowOverlay then
      FView.LabelPaused.BringToFront;
  end;
end;

procedure TSessionController.InsertCoinClick(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted or FState.Session.OpeningRom or FState.Browser.ViewingLibrary or
    (FState.Settings.View <> nil) or (FState.Help.View <> nil) or not FState.Session.Emulation.HasCoinAcceptor then
    Exit;

  FState.Session.Emulation.InsertCoin1;
end;

end.

