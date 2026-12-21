unit RM.Controllers.Snapshots;

{$I ..\RM.Mobile.inc}

interface

uses
  RM.Controllers.Base, Core.Emulation, System.Classes, System.SysUtils,
  FMX.Types;

type
  TSnapshotsController = class(TMainController)
  private
    FSnapshotOperation: IEmulationSnapshotOperation;
    FSnapshotCore: IEmulationCore;
    FFinishedAutosaveCore: IEmulationCore;
    FSnapshotTimer: TTimer;
    FSnapshotOwner: TComponent;
    FSnapshotLoading, FSnapshotCancelled, FSnapshotInteractive: Boolean;
    FSnapshotName: string;
    FAfterSnapshot: TProc;
    procedure StartSnapshot(const Name: string; Loading: Boolean; Interactive: Boolean = True);
    function StartAutosaveOnExit: Boolean;
    procedure SnapshotTick(Sender: TObject);
    procedure RecordCompletedSnapshot;
  public
    destructor Destroy; override;
    function GameSnapshotDirectory: string;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function BeginAttachmentSnapshot(const Name: string): IEmulationSnapshotOperation;
    procedure LoadSnapshotPreview(const Name: string);
    procedure SaveStateClick(Sender: TObject);
    procedure NewSaveClick(Sender: TObject);
    procedure LoadStateClick(Sender: TObject);
    procedure PrepareGameplayMenu(Sender: TObject);
    procedure SaveSnapshotAsClick(Sender: TObject);
    procedure OpenSnapshotClick(Sender: TObject);
    procedure ChangeSnapshotClick(Sender: TObject);
    procedure RecentSnapshotClick(Sender: TObject);
    procedure ScreenshotClick(Sender: TObject);
    function SaveScreenshot: string;
    procedure OpenScreenshotFolderClick(Sender: TObject);
    procedure AutosaveOnExit;
    function DeferSessionTransition(Autosave: Boolean; const Completed: TProc): Boolean;
    function DetachForDestruction: Boolean;
    procedure PollAutosave;
  end;

implementation

uses
  System.UITypes, System.IOUtils, System.Math, System.Generics.Collections,
  System.Generics.Defaults, FMX.Graphics, FMX.Dialogs, FMX.Menus, Core.Storage,
  Core.Emulation.Types, Core.SavePaths, FMX.Image, RM.Dialogs, RM.Styles,
  System.SyncObjs;

type
  TSnapshotTask = class(TInterfacedObject, IEmulationSnapshotOperation)
  private
    FCore: IEmulationCore;
    FNative: IEmulationSnapshotOperation;
    FLock: TCriticalSection;
    FBusy, FCancel: Boolean;
    FDone, FTotal: UInt64;
    FError: string;
    procedure Execute(const Name: string; Loading: Boolean);
  public
    constructor Create(const Core: IEmulationCore);
    destructor Destroy; override;
    procedure BeginSnapshot(const Name: string; Loading: Boolean);
    function SnapshotStatus(out Done, Total: UInt64; out Error: string): Boolean;
    procedure CancelSnapshot;
  end;

constructor TSnapshotTask.Create(const Core: IEmulationCore);
begin
  inherited Create;
  FCore := Core;
  Supports(Core, IEmulationSnapshotOperation, FNative);
  FLock := TCriticalSection.Create;
end;

destructor TSnapshotTask.Destroy;
begin
  FLock.Free;
  inherited;
end;

procedure TSnapshotTask.BeginSnapshot(const Name: string; Loading: Boolean);
begin
  ValidateSnapshotName(Name);
  var SnapshotName := Name;
  // The executor owns the task and the core until the operation returns.
  var KeepAlive: IEmulationSnapshotOperation := Self;
  FBusy := True;
  var Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      Execute(SnapshotName, Loading);
      KeepAlive := nil;
    end);
  Worker.Start;
end;

procedure TSnapshotTask.Execute(const Name: string; Loading: Boolean);
begin
  var ErrorText := '';
  try
    if FNative <> nil then
    begin
      FNative.BeginSnapshot(Name, Loading);
      var CancelSent := False;
      var Done, Total: UInt64;
      while FNative.SnapshotStatus(Done, Total, ErrorText) do
      begin
        FLock.Acquire;
        var Cancel: Boolean;
        try
          FDone := Done;
          FTotal := Total;
          Cancel := FCancel;
        finally
          FLock.Release;
        end;
        if Cancel and not CancelSent then
        begin
          CancelSent := True;
          FNative.CancelSnapshot;
        end;
        TThread.Sleep(25);
      end;
    end
    else if Loading then
      FCore.LoadSnapshot(Name)
    else
      FCore.SaveSnapshot(Name);
  except
    on E: Exception do
    begin
      ErrorText := E.Message;
      if ErrorText = '' then
        ErrorText := E.ClassName;
    end;
  end;
  FLock.Acquire;
  try
    FError := ErrorText;
    FBusy := False;
  finally
    FLock.Release;
  end;
end;

function TSnapshotTask.SnapshotStatus(out Done, Total: UInt64; out Error: string): Boolean;
begin
  FLock.Acquire;
  try
    Result := FBusy;
    Done := FDone;
    Total := FTotal;
    Error := FError;
  finally
    FLock.Release;
  end;
end;

procedure TSnapshotTask.CancelSnapshot;
begin
  FLock.Acquire;
  try
    FCancel := True;
  finally
    FLock.Release;
  end;
end;

destructor TSnapshotsController.Destroy;
begin
  FSnapshotTimer.Free;
  if FSnapshotOwner <> nil then
    CloseRetroLoading(FSnapshotOwner);
  FSnapshotOwner.Free;
  FSnapshotOperation := nil;
  FSnapshotCore := nil;
  inherited;
end;

procedure TSnapshotsController.StartSnapshot(const Name: string; Loading, Interactive: Boolean);
begin
  if FSnapshotOperation <> nil then
    raise EInvalidOpException.Create(Translate('A snapshot operation is already running'));
  var Core := FState.Session.Emulation;
  if Core = nil then
    raise Exception.Create(Translate('No game loaded'));
  if not Core.SupportsSnapshots then
    raise ENotSupportedException.Create(Translate('Snapshots are not implemented by this core'));
  if FSnapshotTimer = nil then
  begin
    FSnapshotTimer := TTimer.Create(nil);
    FSnapshotTimer.Interval := 50;
    FSnapshotTimer.OnTimer := SnapshotTick;
  end;

  var Operation: IEmulationSnapshotOperation := TSnapshotTask.Create(Core);
  Operation.BeginSnapshot(Name, Loading);
  FSnapshotOperation := Operation;
  FSnapshotCore := Core;
  FSnapshotName := Name;
  FSnapshotLoading := Loading;
  FSnapshotInteractive := Interactive;
  FSnapshotCancelled := False;
  FState.Session.SnapshotBusy := True;
  FSnapshotTimer.Enabled := True;
  if csDestroying in FView.ComponentState then
    Exit;

  FView.SyncActivity;
  if not Interactive then
    Exit;
  var Status := Translate('Saving snapshot');
  if Loading then
    Status := Translate('Loading snapshot');
  FView.SetStatus(Status);
  // Some cores provide cooperative cancellation and progress. The other cores
  // use the status bar so the window can still receive a close request.
  if Supports(Core, IEmulationSnapshotOperation) then
  begin
    if FSnapshotOwner = nil then
      FSnapshotOwner := TComponent.Create(nil);
    ShowRetroLoading(FSnapshotOwner, Status,
      procedure
      begin
        FSnapshotCancelled := True;
        Operation.CancelSnapshot;
      end);
  end;
end;

procedure TSnapshotsController.SnapshotTick(Sender: TObject);
begin
  if FSnapshotOperation = nil then
    Exit;
  var Done, Total: UInt64;
  var Error: string;
  var SameSession := FState.Session.Emulation = FSnapshotCore;
  if not SameSession then
    FSnapshotOperation.CancelSnapshot;
  if FSnapshotOperation.SnapshotStatus(Done, Total, Error) then
  begin
    if SameSession and FSnapshotInteractive and (Total > 0) then
      FView.SetStatus(Translate('Loading snapshot') + Format(' %d%%', [Done * 100 div Total]));
    Exit;
  end;

  FSnapshotTimer.Enabled := False;
  FSnapshotOperation := nil;
  FSnapshotCore := nil;
  if FSnapshotOwner <> nil then
    CloseRetroLoading(FSnapshotOwner);
  FState.Session.SnapshotBusy := False;
  var Completed := FAfterSnapshot;
  FAfterSnapshot := nil;
  try
    if not SameSession then
      Exit;
    if Assigned(Completed) then
      FView.SetStatus(FState.Session.PlatformTitle)
    else
    begin
      // The launch dialog can close while the snapshot worker owns the
      // core. Finish its deferred pause handling only after the join.
      if FSnapshotLoading and (FState.Session.DialogCore = FState.Session.Emulation) and
        not RetroDialogVisible(FView) then
        FView.DialogActivityChanged(FView);
      FView.FormDeactivate(FView);
      FView.FormActivate(FView);
      FView.SetStatus(FState.Session.PlatformTitle);
    end;
    if FSnapshotCancelled then
      Exit;
    if Error <> '' then
    begin
      FState.Session.LastReportError := Error;
      if SameText(FSnapshotName, SNAPSHOT_AUTOSAVE) and not FSnapshotLoading then
        Error := Translate('Autosave failed: ') + TranslateCoreMessage(Error)
      else
        Error := TranslateCoreMessage(Error);
      if FSnapshotInteractive then
        ShowRetroMessage(FView, Error);
    end
    else if FSnapshotLoading then
    begin
      FFinishedAutosaveCore := nil;
      FState.Session.EmulationFaulted := False;
      if Supports(FState.Session.Emulation, IEmulationAchievementDisc) then
        FView.RefreshAchievements(FView);
      if not Assigned(Completed) and not FView.UpdateFrame then
        FView.LoadSnapshotPreview(FSnapshotName);
    end
    else
      RecordCompletedSnapshot;
  finally
    if Assigned(Completed) then
      Completed()
    else
      FView.SyncActivity;
  end;
end;

function TSnapshotsController.GameSnapshotDirectory: string;
begin
  Result := '';
  var Location: IEmulationSnapshotLocation;
  if not FState.Session.SnapshotBusy and Supports(FState.Session.Emulation, IEmulationSnapshotLocation, Location) then
    Result := Location.GetSnapshotDirectory;
end;

procedure TSnapshotsController.SaveSnapshot(const Name: string);
begin
  StartSnapshot(Name, False);
end;

procedure TSnapshotsController.RecordCompletedSnapshot;
begin
  if FState.Browser.View <> nil then
  begin
    FState.Browser.View.RecordSnapshotDirectory(FState.Session.RomLocation, GameSnapshotDirectory);
    FState.Browser.View.RefreshSnapshots;
  end;
end;

procedure TSnapshotsController.LoadSnapshot(const Name: string);
begin
  StartSnapshot(Name, True);
end;

function TSnapshotsController.BeginAttachmentSnapshot(const Name: string): IEmulationSnapshotOperation;
begin
  StartSnapshot(Name, False, False);
  Result := FSnapshotOperation;
end;

procedure TSnapshotsController.LoadSnapshotPreview(const Name: string);
begin
  var Location: IEmulationSnapshotLocation;
  if FState.Session.SnapshotBusy or not Supports(FState.Session.Emulation, IEmulationSnapshotLocation, Location) then
    Exit;

  var Directory := Location.GetSnapshotDirectory;
  if Directory = '' then
    Exit;

  var Bitmap := FMX.Graphics.TBitmap.Create;
  try
    for var Extension in ['.png', '.bmp'] do
    try
      var Path := ChangeFileExt(ResolveSnapshotPath(Directory, Name), Extension);
      if not FState.Session.Storage.Exists(Path) then
        Continue;

      var Stream := FState.Session.Storage.OpenRead(Path);
      try
        Bitmap.LoadFromStream(Stream);
      finally
        Stream.Free;
      end;
      if Bitmap.IsEmpty then
        Continue;
      FView.ImageCanvas.Bitmap.Assign(Bitmap);
      FView.ImageCanvas.ResetHistory;
      FView.ImageCanvas.Repaint;
      Exit;
    except
      // Optional artwork must not prevent a valid game state from loading.
      on E: Exception do
        Continue;
    end;
  finally
    Bitmap.Free;
  end;
end;

procedure TSnapshotsController.SaveStateClick(Sender: TObject);
begin
  if (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots then
    Exit;

  try
    // Existing quick saves go through ChangeSnapshotClick. A new file may
    // have appeared since the gamepad menu was opened.
    if (Sender is TMenuItem) and (TMenuItem(Sender).Name = 'MenuItemQuickSave') then
    begin
      var Directory := GameSnapshotDirectory;
      if (Directory <> '') and FState.Session.Storage.Exists(ResolveSnapshotPath(Directory, 'Quick')) then
        raise Exception.Create(Translate('This save has changed or is no longer available.'));
    end;
    FView.SaveSnapshot('Quick');
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.NewSaveClick(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) or
    not FState.Session.Emulation.SupportsSnapshots then
    Exit;
  try
    var Directory := GameSnapshotDirectory;
    var Name := FormatDateTime('yyyy-mm-dd_hh-nn-ss-zzz', Now);
    if Directory <> '' then
      Name := NextSnapshotName(FState.Session.Storage, Directory);
    FView.SaveSnapshot(Name);
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.LoadStateClick(Sender: TObject);
begin
  if (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots then
    Exit;

  try
    FView.LoadSnapshot('Quick');
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.PrepareGameplayMenu(Sender: TObject);

  procedure AddItem(const ItemCaption: string; Click: TNotifyEvent; const Path: string = '');
  begin
    var Item := TMenuItem.Create(TPopupMenu(Sender));
    Item.Text := ItemCaption;
    Item.TagString := Path;
    Item.OnClick := Click;
    TPopupMenu(Sender).AddObject(Item);
  end;

begin
  var Menu := TPopupMenu(Sender);
  Menu.Clear;
  if FState.Session.SnapshotBusy and (Menu <> FState.Browser.ScreenshotMenu) then
    Exit;
  try
    if Menu = FState.Browser.ScreenshotMenu then
    begin
      {$IFNDEF ISMOBILE}
      AddItem(Translate('Open screenshot folder'), FView.OpenScreenshotFolderClick)
      {$ENDIF}
    end
    else if Menu = FState.Browser.SaveMenu then
      AddItem(Translate('Save as...'), FView.SaveSnapshotAsClick)
    else if Menu = FState.Browser.LoadMenu then
    begin
      var Directory := FView.GameSnapshotDirectory;
      var Saves := TList<TStorageSnapshot>.Create;
      try
        if Directory <> '' then
          for var Path in FState.Session.Storage.Files(Directory) do
            if SameText(ExtractFileExt(Path), SNAPSHOT_EXTENSION) then
            begin
              var SnapshotInfo := Default(TStorageSnapshot);
              SnapshotInfo.Location := Path;
              SnapshotInfo.Name := ChangeFileExt(ExtractFileName(Path), '');
              SnapshotInfo.Modified := FState.Session.Storage.ModifiedTime(Path);
              Saves.Add(SnapshotInfo);
            end;
        Saves.Sort(TComparer<TStorageSnapshot>.Construct(
          function(const A, B: TStorageSnapshot): Integer
          begin
            Result := CompareValue(B.Modified, A.Modified);
            if Result = 0 then
              Result := CompareText(A.Location, B.Location);
          end));
        for var i := 0 to Min(8, Saves.Count) - 1 do
          AddItem(SnapshotCaption(Saves[i].Name), FView.RecentSnapshotClick, Saves[i].Location);
        if Saves.Count > 0 then
          AddItem('-', nil);
      finally
        Saves.Free;
      end;
      AddItem(Translate('Open snapshot...'), FView.OpenSnapshotClick);
    end;
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.SaveSnapshotAsClick(Sender: TObject);
begin
  if (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots or FState.Session.OpeningRom then
    Exit;

  var Directory := FView.GameSnapshotDirectory;
  if Directory = '' then
    Exit;

  var Dialog := TSaveDialog.Create(FView);
  FView.FormDeactivate(FView);
  FState.Session.OpeningRom := True;
  FView.SyncActivity;
  try
    try
      FState.Session.Storage.EnsureFolder(Directory);
      Dialog.Title := Translate('Save as...');
      Dialog.Filter := Translate('Snapshots (*.snapshot)|*.snapshot');
      Dialog.DefaultExt := 'snapshot';
      Dialog.InitialDir := Directory;
      Dialog.FileName := FormatDateTime('yyyy-mm-dd_hh-nn-ss-zzz', Now) + SNAPSHOT_EXTENSION;
      Dialog.Options := [TOpenOption.ofPathMustExist, TOpenOption.ofOverwritePrompt];
      if FView.ExecuteSnapshotDialog(Dialog) then
        FView.SaveSnapshot(TPath.GetFullPath(Dialog.FileName));
    except
      on E: Exception do
        ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
    end;
  finally
    Dialog.Free;
    FState.Session.OpeningRom := False;
    FView.FormActivate(FView);
    FView.SyncActivity;
  end;
end;

procedure TSnapshotsController.OpenSnapshotClick(Sender: TObject);
begin
  if (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots or FState.Session.OpeningRom then
    Exit;

  var Directory := FView.GameSnapshotDirectory;
  if Directory = '' then
    Exit;

  var Dialog := TOpenDialog.Create(FView);
  FView.FormDeactivate(FView);
  FState.Session.OpeningRom := True;
  FView.SyncActivity;
  try
    try
      FState.Session.Storage.EnsureFolder(Directory);
      Dialog.Title := Translate('Open snapshot...');
      Dialog.Filter := Translate('Snapshots (*.snapshot)|*.snapshot');
      Dialog.DefaultExt := 'snapshot';
      Dialog.InitialDir := Directory;
      Dialog.Options := [TOpenOption.ofPathMustExist, TOpenOption.ofFileMustExist];
      if FView.ExecuteSnapshotDialog(Dialog) then
        FView.LoadSnapshot(TPath.GetFullPath(Dialog.FileName));
    except
      on E: Exception do
        ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
    end;
  finally
    Dialog.Free;
    FState.Session.OpeningRom := False;
    FView.FormActivate(FView);
    FView.SyncActivity;
  end;
end;

procedure TSnapshotsController.ChangeSnapshotClick(Sender: TObject);
begin
  if FState.Session.SnapshotBusy or FState.Session.OpeningRom or FState.Session.EmulationFaulted or
    (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots then
    Exit;
  var Item := Sender as TSnapshotMenuItem;
  if not (Item.Command in [TSnapshotCommand.ConfirmOverwrite, TSnapshotCommand.ConfirmDelete]) then
    Exit;
  try
    // Recheck the exact slot shown in the confirmation, even if the list has changed.
    var Snapshot := Item.Snapshot;
    var Directory := GameSnapshotDirectory;
    var Storage := FState.Session.Storage;
    if not SnapshotUnchanged(Storage, Directory, Snapshot) then
      raise Exception.Create(Translate('This save has changed or is no longer available.'));
    if Item.Command = TSnapshotCommand.ConfirmOverwrite then
      FView.SaveSnapshot(Snapshot.Location)
    else
    begin
      try
        DeleteSnapshotFiles(Storage, Snapshot.Location);
      finally
        RecordCompletedSnapshot;
      end;
    end;
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.RecentSnapshotClick(Sender: TObject);
begin
  if (FState.Session.Emulation = nil) or not FState.Session.Emulation.SupportsSnapshots or FState.Session.OpeningRom then
    Exit;

  try
    FView.LoadSnapshot(TMenuItem(Sender).TagString);
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

procedure TSnapshotsController.ScreenshotClick(Sender: TObject);
begin
  if FState.Session.Emulation = nil then
    Exit;

  try
    FView.SetStatus(Translate('Screenshot: ') + FView.SaveScreenshot);
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

function TSnapshotsController.SaveScreenshot: string;
begin
  if FState.Session.Emulation = nil then
    raise EInvalidOperation.Create(Translate('No game loaded'));

  Result := FState.Session.Storage.ScreenshotFile(FState.Session.RomDisplayName);
  var Stream := TMemoryStream.Create;
  try
    FView.ImageCanvas.FrameBitmap.SaveToStream(Stream);
    FState.Session.Storage.WriteAtomic(Result, Stream);
  finally
    Stream.Free;
  end;
end;

procedure TSnapshotsController.OpenScreenshotFolderClick(Sender: TObject);
begin
  try
    var Directory := TPath.Combine(FState.Session.Storage.Root, 'screenshots');
    FState.Session.Storage.EnsureFolder(Directory);
    FView.OpenDirectory(Directory);
  except
    on E: Exception do
      ShowRetroMessage(FView, TranslateCoreMessage(E.Message));
  end;
end;

function TSnapshotsController.StartAutosaveOnExit: Boolean;
begin
  Result := (FSnapshotOperation = nil) and FState.Autosave.OnExit and
    (FState.Session.Emulation <> nil) and not FState.Session.PendingLaunchChoice and
    not FState.Session.PreserveOpeningAutosave and not FState.Session.EmulationFaulted and
    FState.Session.Emulation.SupportsSnapshots;
  if Result then
  try
    StartSnapshot(SNAPSHOT_AUTOSAVE, False);
  except
    on E: Exception do
    begin
      Result := FSnapshotOperation <> nil;
      FState.Session.LastReportError := E.Message;
      if not (csDestroying in FView.ComponentState) then
        ShowRetroMessage(FView, Translate('Autosave failed: ') + TranslateCoreMessage(E.Message));
    end;
  end;
end;

procedure TSnapshotsController.AutosaveOnExit;
begin
  StartAutosaveOnExit;
end;

function TSnapshotsController.DeferSessionTransition(Autosave: Boolean; const Completed: TProc): Boolean;
begin
  Result := (FSnapshotOperation <> nil) or (Autosave and StartAutosaveOnExit);
  if Result then
    FAfterSnapshot := Completed;
end;

function TSnapshotsController.DetachForDestruction: Boolean;
begin
  Result := DeferSessionTransition(True, nil);
  if not Result then
    Exit;
  FSnapshotTimer.Enabled := False;
  var Operation := FSnapshotOperation;
  var Core := FSnapshotCore;
  TThread.CreateAnonymousThread(
    procedure
    begin
      var Done, Total: UInt64;
      var Error: string;
      while Operation.SnapshotStatus(Done, Total, Error) do
        TThread.Sleep(50);
      try
        Core.Stop;
      except
        // Form destruction has already detached UI callbacks.
      end;
    end).Start;
end;

procedure TSnapshotsController.PollAutosave;
begin
  if FSnapshotOperation <> nil then
    Exit;
  var Completion: IEmulationCompletion;
  var Finished := Supports(FState.Session.Emulation, IEmulationCompletion, Completion) and Completion.IsFinished;
  if not Finished then
    FFinishedAutosaveCore := nil;
  if Finished and (FFinishedAutosaveCore <> FState.Session.Emulation) and
    (FState.Autosave.OnExit or FState.Autosave.Periodic) and
    not FState.Session.EmulationFaulted and not FState.Session.OpeningRom and
    not FState.Session.PendingLaunchChoice and not FState.Session.PreserveOpeningAutosave then
  begin
    // Save once at guest exit, even though the completed core is paused.
    // Remember the attempt so a storage error does not open a dialog every tick.
    FFinishedAutosaveCore := FState.Session.Emulation;
    try
      FView.SaveSnapshot(SNAPSHOT_AUTOSAVE);
    except
      on E: Exception do
        ShowRetroMessage(FView, Translate('Autosave failed: ') + TranslateCoreMessage(E.Message));
    end;
    Exit;
  end;
  if not FState.Autosave.Periodic or (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted or
    FState.Session.OpeningRom or FState.Session.PendingLaunchChoice or FState.Browser.ViewingLibrary or
    (FState.Settings.View <> nil) or (FState.Help.View <> nil) or
    FState.Session.Emulation.IsPaused or not FState.Session.Emulation.SupportsSnapshots then
    Exit;

  var Tick := FView.AutosaveClock;
  if (Tick < FState.Autosave.LastTick) or
    (Tick - FState.Autosave.LastTick < UInt64(FState.Autosave.Minutes) * 60000) then
    Exit;

  // Retry on the next interval, rather than on every display update after an error.
  FState.Autosave.LastTick := Tick;
  try
    FView.SaveSnapshot(SNAPSHOT_AUTOSAVE);
  except
    on E: Exception do
      ShowRetroMessage(FView, Translate('Autosave failed: ') + TranslateCoreMessage(E.Message));
  end;
end;

end.

