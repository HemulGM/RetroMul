// Jobs own their input and output. Only the page timer transfers completed results
// into the live library and player. Workers never access controls or queue callbacks.
procedure TTuneView.TLibraryJob.Execute;
begin
  if Data = nil then
  begin
    Data := TTuneLibrary.Create;
    Data.Load(Storage.ReadText(Path));
    Exit;
  end;
  var Stream := TStringStream.Create(Data.Serialize, TEncoding.UTF8);
  try
    Storage.WriteAtomic(Path, Stream);
  finally
    Stream.Free;
  end;
end;

destructor TTuneView.TLibraryJob.Destroy;
begin
  inherited;
  Data.Free;
end;

function TTuneView.TAudioJob.ReadTune(const Location, Name: string; out Bytes: TBytes): IAudioSource;
begin
  if Location.StartsWith('content://') then
    Bytes := Storage.ReadBytes(Location)
  else
    Bytes := Registry.ReadData(NativeStoragePath(Location));
  Result := Registry.OpenData(Bytes, ExtractFileExt(Name));
end;

procedure TTuneView.TAudioJob.Execute;
begin
  if Length(Locations) = 0 then
  begin
    // Joining the old decoder can take time during a seek.
    FreeAndNil(Previous);
    var Decoder := ReadTune(Track.Location, Track.FileName, Data);
    if Terminated then
      Exit;
    Info := GetAudioInfo(Decoder);
    if not InRange(Track.Index, 0, Info.TrackCount - 1) then
    begin
      Errors := 'Track not found';
      Exit;
    end;
    Player := TAudioPlayer.Create(Decoder);
    if Track.Index <> Info.DefaultTrack then
      Player.SelectTrack(Track.Index);
    Exit;
  end;

  Tracks := TList<TTuneTrack>.Create;
  for var Location in Locations do
  begin
    if Terminated then
      Exit;
    try
      var Name := Storage.Describe(Location).Name;
      var Bytes: TBytes;
      var Metadata := GetAudioInfo(ReadTune(Location, Name, Bytes));
      for var I := 0 to Metadata.TrackCount - 1 do
        Tracks.Add(TTuneTrack.FromInfo(Location, Name, Metadata, I));
    except
      on E: Exception do
        Errors := Errors + ExtractFileName(Location) + ': ' + E.Message + sLineBreak;
    end;
    TInterlocked.Increment(Processed);
  end;
end;

destructor TTuneView.TAudioJob.Destroy;
begin
  inherited;
  Previous.Free;
  Player.Free;
  Tracks.Free;
end;

procedure TTuneView.ImportFiles(const Locations: TArray<string>);
begin
  if (Length(Locations) = 0) or (FImport <> nil) or (FReading <> nil) or (FReadError <> '') then
    Exit;
  FImportTarget := CurrentList;
  FImport := TAudioJob.Create(True);
  FImport.Storage := FStorage;
  FImport.Registry := FRegistry;
  FImport.Locations := Copy(Locations);
  FImport.Start;
  RefreshButtons;
end;

procedure TTuneView.FinishImport(Job: TAudioJob);
begin
  var Target := FImportTarget;
  FImportTarget := nil;
  if Target = nil then
    Exit;
  if Job.FatalException <> nil then
    raise Exception.Create(Exception(Job.FatalException).Message);
  if Job.Tracks.Count > 0 then
  begin
    if Target = FLibrary.Lists[TuneRecent] then
    begin
      for var Track in Job.Tracks do
        FLibrary.Remember(Track);
    end
    else
    begin
      Target.Merge(Job.Tracks);
      FLibrary.Changed(Target);
    end;
    MarkDirty;
    if Target = CurrentList then
      RefreshTracks;
  end;
  if Job.Errors <> '' then
    ShowRetroMessage(Self, Job.Errors.Trim);
end;

procedure TTuneView.CancelOpening;
begin
  FRequested := Default(TTuneTrack);
  if FOpening <> nil then
    FOpening.Terminate;
end;

procedure TTuneView.PlayTrack(const Track: TTuneTrack);
begin
  // Coalesce rapid next/previous commands. Only the most recent request may start.
  FRequested := Track;
  if FOpening <> nil then
    Exit;
  if FPlayer <> nil then
    FPlayer.Stop;
  FHandled := True;
  FOpening := TAudioJob.Create(True);
  FOpening.Previous := FPlayer;
  FPlayer := nil;
  FOpening.Storage := FStorage;
  FOpening.Registry := FRegistry;
  FOpening.Track := Track;
  FOpening.Start;
  RefreshButtons;
end;

procedure TTuneView.FinishOpening(Job: TAudioJob);
begin
  if FRequested.Location = '' then
    Exit;
  if not Job.Track.SameTrack(FRequested) or
    ((Job.Player = nil) and (Job.Errors = '') and (Job.FatalException = nil)) then
  begin
    PlayTrack(FRequested);
    Exit;
  end;
  FRequested := Default(TTuneTrack);
  if Job.FatalException <> nil then
    raise Exception.Create(Job.Track.FileName + sLineBreak + Exception(Job.FatalException).Message);
  if Job.Errors <> '' then
    raise Exception.Create(Job.Track.FileName + sLineBreak + Translate(Job.Errors));
  FPlayer := Job.Player;
  Job.Player := nil;
  FPlayingList := FLibrary.Source;
  FData := Job.Data;
  FTrack := TTuneTrack.FromInfo(Job.Track.Location, Job.Track.FileName, Job.Info, Job.Track.Index);
  // Some decoders provide no tags on reopen. Keep the metadata used by
  // the playlist so that the playing track and its artwork stay in sync.
  if (Job.Info.Title = '') and (Job.Track.Title <> '') then FTrack.Title := Job.Track.Title;
  if FTrack.Game = '' then FTrack.Game := Job.Track.Game;
  if FTrack.Artist = '' then FTrack.Artist := Job.Track.Artist;
  if FTrack.Platform = '' then FTrack.Platform := Job.Track.Platform;
  FPlayer.SetVolume(FLibrary.Volume);
  FPlayer.Play;
  FHandled := False;
  FIdle := False;
  ResetSpectrum;
  LabelElapsed.Text := '00:00';
  LabelTotal.Text := TimeText(LimitSeconds(FTrack.Seconds));
  FLibrary.Remember(FTrack);
  MarkDirty;
  UpdateInfo(Job.Info);
  if FLibrary.Selected = TuneRecent then
    RefreshTracks
  else
    ArrangeRows(True);
  RevealPlayingTrack;
end;

procedure TTuneView.CheckJobs;
begin
  if (FReading <> nil) and FReading.Finished then
  begin
    var Reader := FReading;
    FReading := nil;
    try
      if Reader.FatalException <> nil then
      begin
        FReadError := Exception(Reader.FatalException).Message;
        LabelEmpty.Text := FReadError;
        Exit;
      end;
      FLibrary.Free;
      FLibrary := Reader.Data;
      Reader.Data := nil;
      FReady := False;
      try
        TrackBarVolume.Value := FLibrary.Volume;
        ComboBoxVisualization.ItemIndex := Ord(FLibrary.Visualization);
      finally
        FReady := True;
      end;
      RefreshLists;
      RefreshTracks;
    finally
      Reader.Free;
    end;
  end;
  if (FWriting <> nil) and FWriting.Finished then
  begin
    var Writer := FWriting;
    FWriting := nil;
    try
      if Writer.FatalException <> nil then
        raise Exception.Create(Exception(Writer.FatalException).Message);
    finally
      Writer.Free;
    end;
  end;
  if (FImport <> nil) and FImport.Finished then
  begin
    var Job := FImport;
    FImport := nil;
    try
      FinishImport(Job);
    finally
      Job.Free;
      RefreshButtons;
    end;
  end;
  if (FOpening <> nil) and FOpening.Finished then
  begin
    var Job := FOpening;
    FOpening := nil;
    try
      FinishOpening(Job);
    finally
      Job.Free;
      RefreshButtons;
    end;
  end;
  if FImport <> nil then
    LabelHeader.Text := Format('%s %d/%d', [Translate('Loading...'),
      TInterlocked.CompareExchange(FImport.Processed, 0, 0), Length(FImport.Locations)])
  else if FRequested.Location <> '' then
    LabelHeader.Text := Translate('Loading...')
  else
    LabelHeader.Text := 'RetroTune';
end;
