function PictureTextLines(Canvas: TCanvas; const Text: string; MaxWidth: Single): TArray<string>;
begin
  if Text = '' then Exit(nil);
  Result := nil;
  for var Paragraph in Text.Replace(#13, '').Split([#10]) do
  begin
    var Start := 1;
    repeat
      var Count := Min(Paragraph.Length-Start+1, 200);
      if Canvas.TextWidth(Copy(Paragraph, Start, Count)) > MaxWidth then
      begin
        var Low := 1;
        while Low < Count do
        begin
          var Mid := (Low+Count+1) div 2;
          if Canvas.TextWidth(Copy(Paragraph, Start, Mid)) > MaxWidth then
            Count := Mid-1
          else
            Low := Mid;
        end;
        var Space := LastDelimiter(' ', Copy(Paragraph, Start, Count+1));
        if Space > 1 then Count := Space-1;
      end;
      Result := Result + [Copy(Paragraph, Start, Count).TrimRight];
      Inc(Start, Count);
      while (Start <= Paragraph.Length) and (Paragraph[Start] = ' ') do Inc(Start);
    until Start > Paragraph.Length;
  end;
end;

// The four focus rows are header, platforms, carousel and game actions.
// The footer mirrors shortcuts. Paint and pointer input share the same rectangles.
procedure TLibraryView.PictureClock(Sender: TObject);
begin
  var Stamp := FormatDateTime('hh:nn', Now);
  if FPadClock <> Stamp then
  begin
    FPadClock := Stamp;
    PaintBoxPictureHeader.Repaint;
  end;
  if FPadMode and not FPadTouchScrolling and not FBuilding and
    (FLoadThread = nil) and ParentedVisible and
    (FSelected <> nil) and (FSelected.AchievementHash <> '') and FAchievementsEnabled and
    (FAchievementDetailsKey <> FSelected.SystemId + ':' + FSelected.AchievementHash) then
    RefreshAchievementDetails;
end;

function TLibraryView.SearchSummary(const Query: string): string;
begin
  var Count := 0;
  var Needle := Query.ToLower;
  if FLoadThread <> nil then Exit(Translate('Loading...'));
  for var Game in FGames do
    if Game.InLibrary and (FShowHiddenGames or not Game.Hidden) and
      ((Needle = '') or Game.Title.ToLower.Contains(Needle)) then
      Inc(Count);
  Result := Translate('Library') + '  ·  ' + Format(Translate('Matches: %d'), [Count]);
end;

procedure TLibraryView.ApplyPictureSearch(const Query: string);
begin
  FPictureQuery := Query;
  FMode := 0;
  SelectPadTab('');
  if FSelected <> nil then
    PictureFocus(2)
  else
  begin
    PictureFocus(0);
    PictureSection(PictureSearchIndex);
  end;
end;

function TLibraryView.PictureSearchIndex: Integer;
begin
  Result := 3 + Ord(PanelLibraryScan.Visible) + Ord(Assigned(FOnCloseGame)) + Ord(ButtonRetroTune.Visible);
end;

function TLibraryView.PictureHeaderCount: Integer;
begin
  Result := PictureSearchIndex + 2;
  {$IFNDEF ISMOBILE}
  Inc(Result);
  {$ENDIF}
end;

function TLibraryView.PicturePlatform: Integer;
begin
  for var I := 0 to High(FPadSystems) do
    if FPadSystems[I] = FSystemFilter then
      Exit(I);
  Result := 0;
end;

// TLang scans its strings for each lookup. Only cache fixed UI keys here.
function TLibraryView.PictureLabel(const Key: string): string;
begin
  if not FPadLabels.TryGetValue(Key, Result) then
  begin
    Result := Translate(Key);
    FPadLabels.Add(Key, Result);
  end;
end;

function TLibraryView.PictureActionCaption(Index: Integer): string;
begin
  case Index of
    0:
      if (FSelected <> nil) and (FSelected.LastPlayed > 0) then
        Result := PictureLabel('Resume')
      else
        Result := PictureLabel('Play');
    1: Result := PictureLabel('About game');
    2:
      if (FSelected <> nil) and FSelected.Favorite then
        Result := PictureLabel('Remove from favorites')
      else
        Result := PictureLabel('Add to favorites');
    3: Result := PictureLabel('Save states');
    4: Result := PictureLabel('Achievements');
  else
    Result := PictureLabel('Selection');
  end;
end;

procedure TLibraryView.PictureHelp;
begin
  SetPicturePanel(TPicturePanel.Help);
end;

procedure TLibraryView.PictureFocus(Row: Integer);
begin
  FPadRow := EnsureRange(Row, 0, IfThen(FSelected = nil, 1, 3));
  if FPadRow = 0 then
    FPadHeader := FMode;
  UpdatePadHints;
  PaintBoxPictureShelf.Repaint;
  PaintBoxPictureHero.Repaint;
end;

procedure TLibraryView.PictureSection(Index: Integer);
begin
  FPadHeader := Index;
  if (Index < 3) and (Index <> FMode) then
  begin
    FPadStartPending := False;
    FMode := Index;
    FPadAction := 0;
    FLetterFilter := '';
    UpdatePadView;
  end;
  UpdatePadHints;
end;

procedure TLibraryView.SetRunningGame(const Title: string; Frame: TBitmap; ResumeAction, CloseAction: TNotifyEvent);
const
  Size = 128;
  Radius = Size div 2;
begin
  if FPicturePanel = TPicturePanel.RunningGame then
    SetPicturePanel(TPicturePanel.None);
  FRunningTitle := Title;
  FOnResumeGame := ResumeAction;
  FOnCloseGame := CloseAction;
  FPadHeader := Min(FPadHeader, PictureHeaderCount - 1);
  FreeAndNil(FRunningFrame);
  PaintBoxPictureHeader.Repaint;
  UpdatePadHints;
  if (Frame = nil) or Frame.IsEmpty then Exit;

  // Copy only the circular thumbnail. The renderer owns the live frame.
  var Pixels, Target: TBitmapData;
  if not Frame.Map(TMapAccess.Read, Pixels) then Exit;
  try
    var Image := TBitmap.Create(Size,Size);
    try
      if not Image.Map(TMapAccess.Write, Target) then Exit;
      try
        var Scale := Min(Pixels.Width, Pixels.Height) / Size;
        for var Y := 0 to Size-1 do
        begin
          var DY := Y + 0.5 - Radius;
          var SY := Trunc(Pixels.Height/2 + DY*Scale);
          for var X := 0 to Size-1 do
          begin
            var DX := X + 0.5 - Radius;
            var Coverage := EnsureRange(Radius + 0.5 - Sqrt(DX*DX + DY*DY), 0.0, 1.0);
            if Coverage = 0 then
            begin
              Target.SetPixel(X,Y,0);
              Continue;
            end;
            var SX := Trunc(Pixels.Width/2 + DX*Scale);
            var Color := TAlphaColorRec(Pixels.GetPixel(SX,SY));
            Color.A := Round(255*Coverage);
            Color.R := Round(Color.R*Coverage);
            Color.G := Round(Color.G*Coverage);
            Color.B := Round(Color.B*Coverage);
            Target.SetPixel(X,Y,Color.Color);
          end;
        end;
      finally
        Image.Unmap(Target);
      end;
      FRunningFrame := Image;
      Image := nil;
    finally
      Image.Free;
    end;
  finally
    Frame.Unmap(Pixels);
  end;
end;

procedure TLibraryView.PictureReturned;
begin
  if not FPadMode then
    Exit;
  if not FPictureRemember and (FSystemFilter <> '') then
    SelectPadTab('');
  PictureFocus(2);
end;

function TLibraryView.PictureBackground: TBitmap;
begin
  Result := TBitmap.Create(320, EnsureRange(Round(320*Height/Max(1,Width)), 1, 512));
  try
    if (FTune <> nil) and FTune.Visible and FTune.PictureActive then
      PaintPictureBackdrop(FTune, Result)
    else
      PaintPictureBackdrop(LayoutGamepadLibrary, Result);
    SoftenLibraryBackdrop(Result);
  except
    Result.Free;
    raise;
  end;
end;

procedure TLibraryView.UpdatePictureSky;
begin
  FPictureSkyPending := 0;
  var Sky := Max(0, FPadAppearanceIndex) mod Length(FPictureSkies);
  if Sky = FPictureSky then Exit;
  FPicturePreviousSky := FPictureSky;
  FPictureSky := Sky;
  if FPictureMotion then
  begin
    FPictureSkyTick := TThread.GetTickCount64;
    TimerPictureEffects.Enabled := True;
  end
  else
    FPictureSkyTick := 0;
  UpdatePadFrameClock;
  PaintBoxPictureSky.Repaint;
end;

procedure TLibraryView.AdvancePictureSky(Tick: UInt64);
begin
  if Tick - FPictureSkyTick >= 380 then
  begin
    FPictureSkyTick := 0;
    UpdatePadFrameClock;
  end;
  PaintBoxPictureSky.Repaint;
end;

procedure TLibraryView.PictureEffects(Sender: TObject);
begin
  var Tick := TThread.GetTickCount64;
  if (FPictureHover <> nil) and (Tick - FPictureHoverTick < 200) then
    FPictureHover.Repaint
  else
    FPictureHoverTick := 0;
  if (FPictureSkyTick <> 0) and not FPadSubscribed then
    AdvancePictureSky(Tick);
  if (FPictureSkyPending <> 0) and (FPictureSkyTick = 0) and
    (Tick - FPictureSkyPending >= 100) then
    UpdatePictureSky;
  var Scanning := FPadMode and PanelLibraryScan.Visible and ParentedVisible;
  if Scanning then
    PaintBoxPictureHeader.Repaint;
  TimerPictureEffects.Enabled := Scanning or ((FPictureSkyTick <> 0) and not FPadSubscribed) or (FPictureSkyPending <> 0) or (FPictureHoverTick <> 0);
end;

procedure TLibraryView.PictureMouseLeave(Sender: TObject);
begin
  if (FPictureHover = nil) or (FPictureHover <> Sender) then
    Exit;
  if (FPictureHover = PaintBoxPicturePanel) and (FPicturePanel in [TPicturePanel.SaveList, TPicturePanel.CopySave]) and
    (FPictureHoverIndex <> FPictureChoice) then
    PreviewPictureSave(FPictureChoice);
  FPictureHover.Cursor := crDefault;
  FPictureHover.Repaint;
  FPictureHover := nil;
  FPictureHoverIndex := -1;
  FPictureHoverTick := 0;
end;

procedure TLibraryView.PanelScrollChanged(Previous: Integer);
begin
  if Previous <> FPictureChoice then
  begin
    if FPicturePanel in [TPicturePanel.SaveList, TPicturePanel.CopySave] then
      PreviewPictureSave(FPictureChoice);
    UpdatePictureAwards;
  end;
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.PanelScrollTick(Sender: TObject);
begin
  var Previous := FPictureChoice;
  FPanelGesture.Tick(FPictureChoice, FPictureScroll);
  PanelScrollChanged(Previous);
end;

procedure TLibraryView.PicturePanelDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if Button = TMouseButton.mbLeft then
    FPanelGesture.Press(X, Y, FPictureScroll);
end;

procedure TLibraryView.PictureMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  var Target := TPaintBox(Sender);
  var Index := -1;
  var Rects: TArray<TRectF>;
  if Target = PaintBoxPicturePanel then
  begin
    var Previous := FPictureChoice;
    if FPanelGesture.Move(X, Y, FPictureChoice, FPictureScroll) then
    begin
      PictureMouseLeave(Target);
      PanelScrollChanged(Previous);
    end;
    if FPanelGesture.Active then Exit;
    Rects := FPictureChoices;
    if FPictureScrollUp.Contains(PointF(X,Y)) then Index := Length(Rects);
    if FPictureScrollDown.Contains(PointF(X,Y)) then Index := Length(Rects)+1;
    for var I := 0 to High(FPictureHints) do
      if FPictureHints[I].Contains(PointF(X,Y)) then Index := Length(Rects)+2+I;
  end
  else if Target = PaintBoxPictureShelf then
    Rects := FPadRects[2]
  else if Target = PaintBoxPictureHeader then
    Rects := FPadRects[0]
  else if Target = PaintBoxPicturePlatforms then
    Rects := FPadRects[1]
  else if Target = PaintBoxPictureHero then
    Rects := FPadRects[3]
  else if Target = PaintBoxPictureHints then
    Rects := FPadRects[4]
  else
    Exit;
  for var I := 0 to High(Rects) do
    if Rects[I].Contains(PointF(X,Y)) then
    begin
      Index := I;
      Break;
    end;
  if (Target = FPictureHover) and (FPictureHoverIndex = Index) then
    Exit;
  PictureMouseLeave(FPictureHover);
  if Index < 0 then
    Exit;
  FPictureHover := Target;
  FPictureHoverIndex := Index;
  if (Target = PaintBoxPicturePanel) and (FPicturePanel in [TPicturePanel.SaveList, TPicturePanel.CopySave]) and
    (Index < Length(FPictureSaves)) then
    PreviewPictureSave(Index);
  if FPictureMotion then FPictureHoverTick := TThread.GetTickCount64;
  Target.Cursor := crHandPoint;
  Target.Repaint;
  TimerPictureEffects.Enabled := True;
end;

type
  TPicturePreference = (Motion, RememberPlatform, FullScreen, Controls, AllSettings, ExitPicture);

const
  {$IFDEF ISMOBILE}
  PicturePreferences: array[0..3] of TPicturePreference = (TPicturePreference.Motion,
    TPicturePreference.RememberPlatform, TPicturePreference.Controls, TPicturePreference.AllSettings);
  {$ELSE}
  PicturePreferences: array[0..5] of TPicturePreference = (TPicturePreference.Motion,
    TPicturePreference.RememberPlatform, TPicturePreference.FullScreen, TPicturePreference.Controls,
    TPicturePreference.AllSettings, TPicturePreference.ExitPicture);
  {$ENDIF}

function TLibraryView.PictureChoiceCount: Integer;
begin
  case FPicturePanel of
    TPicturePanel.SaveList, TPicturePanel.CopySave: Result := Max(1, Length(FPictureSaves));
    TPicturePanel.SaveActions: Result := 4 + Ord(FPictureCanStore);
    TPicturePanel.ConfirmCopy, TPicturePanel.ConfirmCurrent, TPicturePanel.ConfirmDelete: Result := 2;
    TPicturePanel.Awards: Result := Max(1, Length(FAchievementDefinitions));
    TPicturePanel.Help, TPicturePanel.Award: Result := 1;
    TPicturePanel.Details: Result := 4;
    TPicturePanel.RunningGame: Result := 1 + Ord(Assigned(FOnResumeGame));
    TPicturePanel.Preferences: Result := Length(PicturePreferences);
  else
    Result := 5;
  end;
end;

procedure TLibraryView.UpdatePictureAwards;
begin
  if not (FPicturePanel in [TPicturePanel.Awards, TPicturePanel.Award]) then
    Exit;
  if FPicturePanel = TPicturePanel.Awards then
  begin
    FPictureChoice := Min(FPictureChoice, PictureChoiceCount - 1);
    RequestAchievementBadges(Max(0, FPictureChoice - 6), 13);
  end;
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.LoadPicturePreview(const Location: string; Target: TControl);
begin
  // LoadImage cancels the previous request and clears the old frame.
  LoadImage(ImagePictureSnapshot, Location,
    procedure(Loaded: Boolean)
    begin
      if not FClosing and Target.Visible then
        Target.Repaint;
    end, 640, 480);
end;

function TLibraryView.RenamePictureSave(const Source: TStorageSnapshot; const NewName: string; InGame: Boolean): TStorageSnapshot;
begin
  var Directory := ExtractFileDir(Source.Location);
  if not InGame then Directory := SnapshotDirectory(FSelected);
  if not SnapshotUnchanged(FStorage, Directory, Source) then
    raise Exception.Create(Translate('This save has changed or is no longer available.'));
  if (Length(NewName)>TPictureKeyboard.NameLimit) or not ValidSnapshotFileName(NewName) then
    raise Exception.Create(Translate('Enter a valid save name.'));
  // These names are resolved by the emulator or translated as numbered slots.
  if SameText(NewName, 'Quick') or SameText(NewName, SNAPSHOT_AUTOSAVE) or
    (SnapshotCaption(NewName) <> NewName) or SameText(NewName, Translate('Quick save')) or
    SameText(NewName, Translate('Autosave')) then
    raise Exception.Create(Translate('This name is reserved. Choose another name.'));
  for var Slot in SnapshotFiles(Directory) do
    if (Slot.Location <> Source.Location) and SameText(SnapshotCaption(Slot.Name), NewName) then
      raise Exception.Create(Translate('A save with this name already exists.'));
  Result := RenameSnapshotFiles(FStorage, Source, NewName);
  if not InGame then PictureBack;
  RefreshSnapshots(Result.Location);
end;

function TLibraryView.PictureSaveSlot(Index: Integer): Integer;
begin
  case FPicturePanel of
    TPicturePanel.SaveList: Result := Index;
    TPicturePanel.CopySave:
      // Row zero creates a new slot. Skip the source in the remaining rows.
      Result := Index - Ord(Index <= FPictureSave);
    TPicturePanel.ConfirmCopy: Result := FPictureDestination;
  else
    Result := FPictureSave;
  end;
end;

procedure TLibraryView.PreviewPictureSave(Index: Integer);
begin
  var Slot := PictureSaveSlot(Index);
  if Slot < 0 then Slot := FPictureSave;
  var Location := '';
  if Slot < Length(FPictureSaves) then
    Location := FPictureSaves[Slot].PreviewLocation;
  LoadPicturePreview(Location, PaintBoxPicturePanel);
end;

procedure TLibraryView.ReloadPictureSaves(const Preferred: string);
begin
  PictureMouseLeave(FPictureHover);
  FPictureSaves := Snapshots(FSelected);
  FPictureChoice := Min(FPictureChoice, Max(0, High(FPictureSaves)));
  for var I := 0 to High(FPictureSaves) do
    if FPictureSaves[I].Location = Preferred then
    begin
      FPictureChoice := I;
      Break;
    end;
  FPictureChoices := nil;
  PreviewPictureSave(FPictureChoice);
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.PictureSaveCommand;

  procedure ReturnToList;
  begin
    while (FPicturePanel <> TPicturePanel.SaveList) and (Length(FPictureHistory) > 0) do
      PictureBack;
  end;

begin
  if Length(FPictureSaves) = 0 then
  begin
    PictureBack;
    Exit;
  end;
  if FPicturePanel = TPicturePanel.SaveList then
    FPictureSave := FPictureChoice;
  var Source := FPictureSaves[FPictureSave];
  try
    case FPicturePanel of
      TPicturePanel.SaveList:
        begin
          FPictureCanStore := Assigned(FOnResumeGame) and Assigned(FOnStoreCurrentSnapshot) and
            FOnStoreCurrentSnapshot(Source, False);
          SetPicturePanel(TPicturePanel.SaveActions);
          Exit;
        end;
      TPicturePanel.SaveActions:
        begin
          case FPictureChoice of
            0:
              begin
                SetPicturePanel(TPicturePanel.None);
                PlaySnapshot(Source.Location);
              end;
            1: SetPicturePanel(TPicturePanel.CopySave);
            2: ShowSnapshotKeyboard(Self, Source);
            3: if FPictureCanStore then SetPicturePanel(TPicturePanel.ConfirmCurrent)
               else SetPicturePanel(TPicturePanel.ConfirmDelete);
            4: SetPicturePanel(TPicturePanel.ConfirmDelete);
          end;
          Exit;
        end;
      TPicturePanel.CopySave:
        begin
          FPictureDestination := PictureSaveSlot(FPictureChoice);
          if FPictureDestination >= 0 then
          begin
            SetPicturePanel(TPicturePanel.ConfirmCopy);
            Exit;
          end;
        end;
    else
      if FPictureChoice = 0 then
      begin
        PictureBack;
        Exit;
      end;
    end;

    var Directory := SnapshotDirectory(FSelected);
    if not SnapshotUnchanged(FStorage, Directory, Source) then
      raise Exception.Create(Translate('This save has changed or is no longer available.'));
    var Target := '';
    case FPicturePanel of
      TPicturePanel.CopySave:
        Target := ResolveSnapshotPath(Directory, NextSnapshotName(FStorage, Directory));
      TPicturePanel.ConfirmCopy:
        begin
          var Destination := FPictureSaves[FPictureDestination];
          if not SnapshotUnchanged(FStorage, Directory, Destination) then
            raise Exception.Create(Translate('This save has changed or is no longer available.'));
          Target := Destination.Location;
        end;
      TPicturePanel.ConfirmCurrent:
        begin
          if not Assigned(FOnStoreCurrentSnapshot) or not FOnStoreCurrentSnapshot(Source, True) then
            raise Exception.Create(Translate('This save has changed or is no longer available.'));
          ReturnToList;
          Exit;
        end;
      TPicturePanel.ConfirmDelete: DeleteSnapshotFiles(FStorage, Source.Location);
    end;
    if Target <> '' then
      CopySnapshotFiles(FStorage, Source, Target);
    ReturnToList;
    RefreshSnapshots(Target);
  except
    on E: Exception do
    begin
      ReturnToList;
      RefreshSnapshots;
      ShowRetroMessage(Self, TranslateCoreMessage(E.Message));
    end;
  end;
end;

procedure TLibraryView.SetPicturePanel(Panel: TPicturePanel);
begin
  if (Panel in [TPicturePanel.Details, TPicturePanel.SaveList..TPicturePanel.ConfirmDelete,
    TPicturePanel.Awards, TPicturePanel.Award]) and (FSelected = nil) then
    Exit;
  FinishPadSelection;
  if Panel <> FPicturePanel then
    if FPicturePanel = TPicturePanel.None then PictureTransition(LayoutGamepadLibrary, ptOpen)
    else if Panel = TPicturePanel.None then PictureTransition(PaintBoxPicturePanel, ptClose)
    else PictureTransition(PaintBoxPicturePanel, ptMenu);
  PictureMouseLeave(FPictureHover);
  if Panel = TPicturePanel.None then
  begin
    FPictureHistory := nil;
    FreeAndNil(FPictureBackdrop);
  end
  else if FPicturePanel = TPicturePanel.None then
    FPictureBackdrop := PictureBackground
  else if Panel <> FPicturePanel then
  begin
    SetLength(FPictureHistory, Length(FPictureHistory) + 1);
    var I := High(FPictureHistory);
    FPictureHistory[I].Panel := FPicturePanel;
    FPictureHistory[I].Choice := FPictureChoice;
    FPictureHistory[I].Scroll := FPictureScroll;
  end
  else
    Exit;
  FPicturePanel := Panel;
  FPanelGesture.Stop;
  FPictureChoice := 0;
  FPictureScroll := 0;
  FPictureScrollMax := 0;
  FPictureChoices := nil;
  PaintBoxPicturePanel.Visible := Panel <> TPicturePanel.None;
  if not PaintBoxPicturePanel.Visible then
  begin
    FPictureSaves := nil;
    Exit;
  end;
  PaintBoxPicturePanel.BringToFront;
  case Panel of
    TPicturePanel.Details:
      LoadPadCover(ImagePadPageCover, FSelected, PreviewSize(12 * FPadUnit, 12 * FPadUnit));
    TPicturePanel.SaveList: ReloadPictureSaves('');
    TPicturePanel.SaveActions..TPicturePanel.ConfirmDelete: PreviewPictureSave(0);
    TPicturePanel.Awards:
      begin
        if FPictureBadgeIcons[0].Image = nil then
          for var I := 0 to High(FPictureBadgeIcons) do
          begin
            var Host := TLayout.Create(LayoutPictureAssets);
            Host.Name := 'LayoutPictureBadge' + IntToStr(I);
            Host.Parent := LayoutPictureAssets;
            Host.Align := TAlignLayout.Contents;
            FPictureBadgeIcons[I] := CreateAchievementIcon(Host);
          end;
        RefreshAchievementDetails;
        if FAchievementDetailsKey <> '' then
          ReadAchievementUnlockDates;
        UpdatePictureAwards;
      end;
  end;
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.PictureBack;
begin
  if Length(FPictureHistory) = 0 then
  begin
    SetPicturePanel(TPicturePanel.None);
    Exit;
  end;
  PictureMouseLeave(FPictureHover);
  PictureTransition(PaintBoxPicturePanel, ptMenu, -1);
  var Last := FPictureHistory[High(FPictureHistory)];
  SetLength(FPictureHistory, High(FPictureHistory));
  FPanelGesture.Stop;
  FPicturePanel := Last.Panel;
  FPictureChoice := Last.Choice;
  FPictureScroll := Last.Scroll;
  FPictureScrollMax := 0;
  FPictureChoices := nil;
  if FPicturePanel in [TPicturePanel.SaveList..TPicturePanel.ConfirmDelete] then
    PreviewPictureSave(FPictureChoice);
  UpdatePictureAwards;
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.ScrollPicture(Delta: Integer);
begin
  FPanelGesture.Stop;
  FPictureScroll := EnsureRange(FPictureScroll + Delta, 0, FPictureScrollMax);
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.PicturePanelCommand(Command: Integer);
begin
  FPanelGesture.Stop;
  var Count := PictureChoiceCount;
  if (Command in [6, 7]) or ((Count = 1) and (FPictureScrollMax > 0) and (Command in [10,11])) then
  begin
    var Previous := FPictureScroll;
    ScrollPicture(IfThen(Command in [6,10], -3, 3));
    if Previous <> FPictureScroll then PlayPictureSound(TPictureSound.Move);
    Exit;
  end;
  if (Command in [0,1,10,11]) and (Count > 1) then
    PlayPictureSound(TPictureSound.Move)
  else if Command in [3,9] then
    PlayPictureCommand(Command)
  else if (Command = 2) and not (FPicturePanel in [TPicturePanel.Details, TPicturePanel.Preferences]) then
    PlayPictureSound(TPictureSound.Confirm);
  case Command of
    0, 1, 10, 11:
      begin
        FPictureChoice := (FPictureChoice + Count + IfThen(Command in [0,10], -1, 1)) mod Count;
        if FPicturePanel in [TPicturePanel.SaveList, TPicturePanel.CopySave] then
          PreviewPictureSave(FPictureChoice);
        UpdatePictureAwards;
      end;
    3: PictureBack;
    9:
      begin
        SetPicturePanel(TPicturePanel.None);
        SettingsClick(Self);
      end;
    2, 5, 8:
      case FPicturePanel of
        TPicturePanel.RunningGame:
          if Command = 2 then
          begin
            var Action := FOnCloseGame;
            if (FPictureChoice = 0) and Assigned(FOnResumeGame) then Action := FOnResumeGame;
            SetPicturePanel(TPicturePanel.None);
            if Assigned(Action) then Action(Self);
            Exit;
          end;
        TPicturePanel.Help, TPicturePanel.Award: if Command = 2 then PictureBack;
        TPicturePanel.SaveList..TPicturePanel.ConfirmDelete:
          if Command = 2 then PictureSaveCommand;
        TPicturePanel.Awards:
          if Command = 2 then
          begin
            if Length(FAchievementDefinitions) = 0 then
              PictureBack
            else
            begin
              FPictureAward := FPictureChoice;
              SetPicturePanel(TPicturePanel.Award);
            end;
          end;
        TPicturePanel.Details:
          begin
            var Action := FPictureChoice;
            if Command = 5 then Action := 1;
            if Command = 8 then Action := 0;
            if Action = 1 then PlayPictureSound(TPictureSound.Toggle)
            else if Action > 1 then PlayPictureSound(TPictureSound.Confirm);
            case Action of
              0:
                begin
                  SetPicturePanel(TPicturePanel.None);
                  PlayClick(Self);
                end;
              1:
                begin
                  if FMode = 2 then
                    SetPicturePanel(TPicturePanel.None);
                  FavoriteClick(Self);
                  UpdatePadHints;
                  PaintBoxPictureHero.Repaint;
                  PaintBoxPictureShelf.Repaint;
                end;
              2: SetPicturePanel(TPicturePanel.SaveList);
              3: SetPicturePanel(TPicturePanel.Awards);
            end;
          end;
        TPicturePanel.Preferences:
          if Command = 2 then
          begin
            var Preference := PicturePreferences[FPictureChoice];
            if Preference in [TPicturePreference.Motion, TPicturePreference.RememberPlatform, TPicturePreference.FullScreen] then
              PlayPictureSound(TPictureSound.Toggle)
            else if Preference <> TPicturePreference.AllSettings then
              PlayPictureSound(TPictureSound.Menu);
            case Preference of
              TPicturePreference.Motion:
                begin
                  FPictureMotion := not FPictureMotion;
                  SetPictureAnimation(Self, FPictureMotion);
                  if not FPictureMotion then
                  begin
                    FPictureSkyTick := 0;
                    UpdatePadFrameClock;
                    PaintBoxPictureSky.Repaint;
                  end;
                  FState.WriteBool('View', 'PictureMotion', FPictureMotion);
                  SaveState;
                end;
              TPicturePreference.RememberPlatform:
                begin
                  FPictureRemember := not FPictureRemember;
                  FState.WriteBool('View', 'PictureRemember', FPictureRemember);
                  SaveState;
                end;
              TPicturePreference.FullScreen: if Assigned(FOnFullscreen) then FOnFullscreen(Self);
              TPicturePreference.Controls: PictureHelp;
              TPicturePreference.AllSettings: PicturePanelCommand(9);
              TPicturePreference.ExitPicture: TogglePadView(nil);
            end;
          end;
      end;
  end;
  PaintBoxPicturePanel.Repaint;
end;

procedure TLibraryView.PictureActivate;
begin
  if FPadRow in [0,1] then PlayPictureSound(TPictureSound.Confirm);
  case FPadRow of
    0:
      if FPadHeader < 3 then
        PictureFocus(1)
      else if PanelLibraryScan.Visible and (FPadHeader = 3) then
        ShowRetroConfirmation(Self, Translate('Stop ScreenScraper?'),
          procedure(Confirmed: Boolean)
          begin
            if Confirmed and PanelLibraryScan.Visible then
              CancelScrapingClick(Self);
          end)
      else if (FPadHeader = 3 + Ord(PanelLibraryScan.Visible)) and Assigned(FOnCloseGame) then
        SetPicturePanel(TPicturePanel.RunningGame)
      else if ButtonRetroTune.Visible and (FPadHeader = PictureSearchIndex - 1) then
        TuneClick(Self)
      else if FPadHeader = PictureSearchIndex then
        ShowGameSearch(Self, FPictureQuery)
      else if FPadHeader = PictureSearchIndex + 1 then
        SetPicturePanel(TPicturePanel.Preferences)
      else
        TogglePadView(nil);
    1: if Length(FPadSystems) <= 1 then
         SettingsClick(Self)
       else
         PictureFocus(2);
    2: PlayClick(Self);
    3: PictureGameAction(FPadAction);
  end;
end;

procedure TLibraryView.PictureGameAction(Action: Integer);
begin
  if Action in [1,3,4] then PlayPictureSound(TPictureSound.Menu);
  case Action of
    0: PlayClick(Self);
    1: SetPicturePanel(TPicturePanel.Details);
    2: PadCommand(5);
    3: SetPicturePanel(TPicturePanel.SaveList);
    4: SetPicturePanel(TPicturePanel.Awards);
  end;
end;

procedure TLibraryView.PictureMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not FPadMode or FClosing or (FLoadThread <> nil) then
    Exit;
  if Sender = PaintBoxPicturePanel then
  begin
    if FPanelGesture.Active then
    begin
      PictureMouseMove(Sender, Shift, X, Y);
      if FPanelGesture.Release(FPictureMotion) then
      begin
        PaintBoxPicturePanel.Repaint;
        Exit;
      end;
    end;
    if FPictureScrollUp.Contains(PointF(X,Y)) then
    begin
      ScrollPicture(-3);
      Exit;
    end;
    if FPictureScrollDown.Contains(PointF(X,Y)) then
    begin
      ScrollPicture(3);
      Exit;
    end;
    for var I := 0 to High(FPictureChoices) do
      if FPictureChoices[I].Contains(PointF(X, Y)) then
      begin
        FPictureChoice := I;
        PicturePanelCommand(2);
        Exit;
      end;
    for var I := 0 to High(FPictureHints) do
      if FPictureHints[I].Contains(PointF(X,Y)) then
      begin
        PicturePanelCommand(2+I);
        Exit;
      end;
    Exit;
  end;
  var Row := 4;
  if Sender = PaintBoxPictureHeader then
    Row := 0
  else if Sender = PaintBoxPictureHero then
    Row := 3;
  for var I := 0 to High(FPadRects[Row]) do
    if FPadRects[Row][I].Contains(PointF(X,Y)) then
    begin
      FinishPadSelection;
      FNavigation.PointerUsed;
      case Row of
        0:
          begin
            PictureFocus(0);
            PictureSection(I);
            if I > 2 then
              PictureActivate;
          end;
        3:
          begin
            FPadAction := I;
            PictureFocus(3);
            PictureActivate;
          end;
        4:
          if (I = 4) and (FPictureQuery <> '') then
            ShowGameSearch(Self, FPictureQuery)
          else if I = 4 then
            PictureHelp
          else
            PadCommand(I + 2);
      end;
      Exit;
    end;
end;

procedure TLibraryView.EnsurePadSlots(Count: Integer);
begin
  var Old := Length(FPadCovers);
  if Count <= Old then
    Exit;
  SetLength(FPadCovers, Count);
  SetLength(FPadLogos, Count);
  for var I := Old to Count - 1 do
  begin
    FPadCovers[I] := TImage.Create(Self);
    FPadLogos[I] := TImage.Create(Self);
  end;
  FPadScrollFirst := -1;
end;

// Runs on the decoder worker. Keep the original framing and rounded corners
// without mapping a UI bitmap or uploading the unprocessed cover.
procedure PreparePictureTile(Bitmap: TBitmapSurface);
const
  MaxSide = 512;
var
  Columns: array[0..MaxSide-1] of Integer;
begin
  var Size := Min(MaxSide, Min(Bitmap.Width, Bitmap.Height));
  if Size <= 0 then Exit;
  var Tile := TBitmapSurface.Create;
  try
    Tile.SetSize(Size, Size, TPixelFormat.BGRA);
    var Scale := Min(Bitmap.Width/1.46, Bitmap.Height/1.55)/Size;
    var Radius := Size * 0.143;
    for var X := 0 to Size - 1 do
      Columns[X] := Trunc(Bitmap.Width/2 + (X - Size*0.5)*Scale);
    for var Y := 0 to Size - 1 do
    begin
      var Row: PAlphaColor := Tile.Scanline[Y];
      var SY := Trunc(Bitmap.Height/2 + (Y - Size*0.695)*Scale);
      var DY := Max(0.0, Radius - Min(Y, Size - 1 - Y));
      var Inset := Radius - Sqrt(Max(0.0, Sqr(Radius) - Sqr(DY)));
      var Shade := 0.85 - 0.62*Sqr(Y / Size);
      for var X := 0 to Size - 1 do
      begin
        var Pixel := TAlphaColorRec(Bitmap.Pixels[Columns[X], SY]);
        if Inset > 0 then
          Pixel.A := Round(Pixel.A * EnsureRange(Min(X, Size - 1 - X) + 1 - Inset, 0.0, 1.0));
        Pixel.R := Round(Pixel.R * Shade + 6*(1-Shade));
        Pixel.G := Round(Pixel.G * Shade + 8*(1-Shade));
        Pixel.B := Round(Pixel.B * Shade + 26*(1-Shade));
        if Pixel.A = 0 then Row^ := 0 else Row^ := Pixel.Color;
        Inc(Row);
      end;
    end;
    Bitmap.Assign(Tile);
  finally
    Tile.Free;
  end;
end;

procedure TLibraryView.LoadPictureArt(Image: TImage; const Location, Fallback: string; const Size: TSize; Tile: Boolean);
begin
  if (Image.TagString = Location) and (Image.Tag = Size.cx) then
    Exit;
  var Keep := Image.TagString = Location;
  Image.TagString := Location;
  Image.Tag := Size.cx;
  var Done: TProc<Boolean> :=
    procedure(Success: Boolean)
    begin
      if FClosing or (Image.TagString <> Location) then
        Exit;
      if not Success then Exit;
      PaintBoxPictureShelf.Repaint;
      var Active := FPadAppearanceIndex-FPadScrollFirst;
      if (Active >= 0) and (Active < Length(FPadLogos)) and (FPadLogos[Active] = Image) then
        PaintBoxPictureHero.Repaint;
      if PaintBoxPicturePanel.Visible then
        PaintBoxPicturePanel.Repaint;
    end;
  LoadImage(Image, Location,
    procedure(Success: Boolean)
    begin
      if FClosing or (Image.TagString <> Location) then
        Exit;
      if not Success and (Fallback <> '') and (Fallback <> Location) then
        LoadImage(Image, Fallback, Done, Size.cx, Size.cy, False, Tile)
      else
        Done(Success);
    end, Size.cx, Size.cy, Keep, Tile);
end;

procedure TLibraryView.LoadPadCover(Image: TImage; Game: TLibraryGame; const Size: TSize);
begin
  LoadPictureArt(Image, Game.GamepadCover, Game.Cover, Size);
end;

procedure TLibraryView.UpdatePadCoverSize(AfterResize: Boolean);
begin
  var Size := PreviewSize(15 * FPadUnit, 15 * FPadUnit);
  if Size = FPadCoverSize then
    Exit;
  if not AfterResize and not FPadCoverSize.IsZero then
  begin
    FTimerCoverResize.Enabled := True;
    Exit;
  end;
  FPadCoverSize := Size;
  FPadScrollFirst := -1;
  if AfterResize then
    LayoutPadScroll;
end;

procedure TLibraryView.ResizePadView;
begin
  if (FPadGames = nil) or FPadArranging or (Width < 1) or (Height < 1) then
    Exit;
  FPadArranging := True;
  try
    FPadUnit := Max(1, Min(Width * 0.0134, Height * 0.0238));

    LayoutGamepadLibrary.BeginUpdate;
    try
      PaintBoxPictureHeader.Height := Height * 0.11;
      PaintBoxPicturePlatforms.Height := Height * 0.08;
      PaintBoxPictureShelf.Height := Height * 0.26;
      LayoutPictureFooter.Height := Height * 0.094;
    finally
      LayoutGamepadLibrary.EndUpdate;
    end;
    // Retain three more thumbnails behind the visible left edge for reverse scrolling.
    EnsurePadSlots(Ceil(Width / PadTouchStep) + 8);
    UpdatePadCoverSize(False);
    if FPadTouchScrolling then
      LayoutPadScroll
    else
      LayoutPadSlots;
    UpdatePadPlatforms;
    LayoutGamepadLibrary.Repaint;
  finally
    FPadArranging := False;
  end;
end;

const
  PictureShoulderWidth = 1.77;
  PictureShoulderGap = 0.75;
  PicturePlatformInset = PictureShoulderWidth + PictureShoulderGap;
  PicturePlatformGap = 0.5;

procedure TLibraryView.UpdatePadPlatforms(KeepActiveVisible: Boolean);
begin
  var Signature := FSystemFilter + '|' + string.Join(',', FConfiguredPlatforms.ToArray) + '|' +
    IntToStr(Round(Width)) + '|' + IntToStr(Round(Height));
  if (FPadSystemSignature = Signature) and not KeepActiveVisible then
    Exit;
  FPadSystemSignature := Signature;
  CancelPadPlatformTouch;
  FPadSystems := TArray<string>.Create('') + FConfiguredPlatforms.ToArray;
  // Reserve both shoulders before fitting whole tabs. The last tab has no trailing gap.
  var Available := Width * 0.88 - (2 * PicturePlatformInset - PicturePlatformGap) * FPadUnit;
  var Count := Max(1, Floor(Available / Max(1, 7.1 * FPadUnit)));
  FPadPlatformPitch := Max(1, Available / Min(Count, Length(FPadSystems)));
  FPadPlatformMaximum := Max(0, Length(FPadSystems) - Count);
  FPadPlatformTarget := EnsureRange(Double(PicturePlatform - Min(2,Count - 1)), 0, FPadPlatformMaximum);
  if KeepActiveVisible or not FPictureMotion then
    FPadPlatformPosition := FPadPlatformTarget;
  FPadPlatformPosition := EnsureRange(FPadPlatformPosition, 0, FPadPlatformMaximum);
  FPadPlatformMoving := Abs(FPadPlatformPosition - FPadPlatformTarget) > 0.001;
  FPadPlatformSnapping := True;
  FPadPlatformVelocity := 0;
  FPadPlatformTick := TThread.GetTickCount64;
  ArrangePadPlatforms;
  TimerPadPlatforms.Enabled := FPadPlatformMoving;
end;

procedure TLibraryView.ArrangePadPlatforms;
begin
  PaintBoxPicturePlatforms.Repaint;
end;

function TLibraryView.PadTouchStep: Single;
begin
  Result := Max(1, 7.5 * FPadUnit);
end;

procedure TLibraryView.BindPadScrollSlots(First: Integer);
begin
  // Rotate the pool instead of cancelling in-flight requests on every step.
  var Old := FPadScrollFirst;
  var Count := Length(FPadCovers);
  if (Old >= 0) and (First <> Old) and (Abs(First - Old) < Count) then
  begin
    var Covers := Copy(FPadCovers);
    var Logos := Copy(FPadLogos);
    for var I := 0 to Count - 1 do
    begin
      var Source := (I + First - Old + Count) mod Count;
      FPadCovers[I] := Covers[Source];
      FPadLogos[I] := Logos[Source];
    end;
  end;
  // Start with the focused game, then the visible shelf, then the margins.
  var Slots := Min(Count, FPadGames.Count - First);
  var Focus := EnsureRange(Round(FPadScrollPosition)-First,0,Max(0,Slots-1));
  for var Step := 0 to Slots - 1 do
  begin
    var I := (Focus+Step) mod Slots;
    var Game := FPadGames[First + I];
    LoadPictureArt(FPadCovers[I], Game.Cover, Game.BoxCover, FPadCoverSize, True);
    LoadPictureArt(FPadLogos[I], Game.Logo, '', TSize.Create(512, 256));
  end;
end;

procedure TLibraryView.LayoutPadScroll;
begin
  if FPadScrollArranging or FClosing or (FLoadThread <> nil) then
    Exit;
  FPadScrollArranging := True;
  try
    var First := Max(0, Floor(FPadScrollPosition) - 5);
    if FPadScrollFirst <> First then
    begin
      BindPadScrollSlots(First);
      FPadScrollFirst := First;
    end;
    var Selected: Integer := Round(FPadScrollPosition);
    if FPadKeyScrolling then Selected := Round(FPadScrollTarget);
    if (Selected < 0) or (Selected >= FPadGames.Count) or (FPadGames[Selected] <> FSelected) then
      Selected := FPadGames.IndexOf(FSelected);
    if Selected <> FPadAppearanceIndex then
    begin
      FPadAppearanceIndex := Selected;
      // Avoid flashing through intermediate full-screen backgrounds on a fling.
      if FPictureMotion and FPadTouchScrolling then
      begin
        FPictureSkyPending := TThread.GetTickCount64;
        TimerPictureEffects.Enabled := True;
      end
      else
        UpdatePictureSky;
      PaintBoxPictureHero.Repaint;
      PaintBoxPictureHints.Repaint;
      ScheduleAchievementScan;
    end;
    PaintBoxPictureShelf.Repaint;
  finally
    FPadScrollArranging := False;
  end;
end;

procedure TLibraryView.PicturePaint(Sender: TObject; Canvas: TCanvas);
const
  White = $FFF6F7FF;
  Muted = $FFC4C6D6;
  Accent = $FF93F7FF;
  Pink = $FFFFADC6;
var
  U, W, H, Edge: Single;
  Game: TLibraryGame;
  Dialog: TRetroDialog;
  TextPool: TObjectList<TTextLayout>;
  TextIndex: Integer;

  function SystemCaption(const Id: string): string;
  begin
    if not FPadSystemNames.TryGetValue(Id, Result) then
    begin
      Result := LibrarySystemName(Id);
      FPadSystemNames.Add(Id, Result);
    end;
  end;

  // Android repaints every region of the form for each frame of the shelf.
  // Keep the shaped text for each draw slot, bounded by the visible controls.
  function LayoutText(const S: string; const R: TRectF; Color: TAlphaColor;
    Align: TTextAlign; Wrap: Boolean): TTextLayout;
  begin
    if TextIndex = TextPool.Count then
      TextPool.Add(TTextLayoutManager.TextLayoutByCanvas(Canvas.ClassType).Create(Canvas));
    Result := TextPool[TextIndex];
    Inc(TextIndex);
    Result.BeginUpdate;
    try
      Result.LayoutCanvas := Canvas;
      Result.TopLeft := R.TopLeft;
      Result.MaxSize := PointF(R.Width, R.Height);
      Result.Text := S;
      Result.WordWrap := Wrap;
      Result.HorizontalAlign := Align;
      Result.VerticalAlign := TTextAlign.Center;
      Result.Font := Canvas.Font;
      Result.Color := Color;
    finally
      Result.EndUpdate;
    end;
  end;

  function CaptionWidth(const S: string): Single;
  begin
    if TextPool = nil then Exit(Canvas.TextWidth(S));
    Result := LayoutText(S, RectF(0,0,10000,20), White, TTextAlign.Leading, False).TextRect.Right;
  end;

  function Box(X, Y, AWidth, AHeight: Single): TRectF;
  begin
    Result := RectF(X, Y, X + AWidth, Y + AHeight);
  end;

  procedure Surface(const R: TRectF; Radius: Single; Color: TAlphaColor; Stroke: Single = 0);
  begin
    if Stroke = 0 then
    begin
      Canvas.Fill.Color := Color;
      Canvas.FillRect(R, Radius, Radius, AllCorners, 1);
    end
    else
    begin
      Canvas.Stroke.Color := Color;
      Canvas.Stroke.Thickness := Stroke;
      Canvas.DrawRect(R, Radius, Radius, AllCorners, 1);
    end;
  end;

  procedure Ring(R: TRectF; Radius: Single);
  begin
    // The shelf owns its focus geometry even after the scroll settles.
    // A separate focus tween would restart at the previous card.
    if Sender <> PaintBoxPictureShelf then
      R := RM.PictureMotion.PictureFocus(TControl(Sender), R);
    R.Inflate(U * 0.29, U * 0.29);
    for var I := 1 to 8 do
      Surface(R, Radius + U*0.29, $0366EFFF, U*I*0.125);
    Surface(R, Radius + U*0.29, $FFF0FFFF, Max(1.4, U*0.105));
  end;

  function Hovered(Index: Integer): Boolean;
  begin
    if Dialog <> nil then
      Result := Dialog.PictureHover = Index
    else
      Result := (Sender = FPictureHover) and (FPictureHoverIndex = Index);
  end;

  procedure Hover(Index: Integer; R: TRectF; Radius: Single);
  begin
    if not Hovered(Index) then
      Exit;
    var Alpha := 32;
    if (Dialog = nil) and FPictureMotion and (FPictureHoverTick <> 0) then
      Alpha := Min(32, 8 + Round((TThread.GetTickCount64 - FPictureHoverTick)*0.16));
    Surface(R, Radius, TAlphaColor((Cardinal(Alpha) shl 24) or $FFFFFF));
  end;

  procedure Font(Size: Single; Bold: Boolean);
  begin
    Canvas.Font.Size := Size * U;
    if Bold then
      Canvas.Font.Style := [TFontStyle.fsBold]
    else
      Canvas.Font.Style := [];
  end;

  function Measure(const S: string; Size: Single): Single;
  begin
    Font(Size, True);
    Result := Ceil(CaptionWidth(S));
  end;

  procedure Caption(const R: TRectF; const S: string; Size: Single; Color: TAlphaColor;
    Left: Boolean = False; Bold: Boolean = True; Wrap: Boolean = False);
  begin
    if S = '' then
      Exit;
    Font(Size, Bold);
    if not Wrap then
    begin
      var Width := CaptionWidth(S);
      if Width > R.Width then
        Canvas.Font.Size := Max(0.66 * Size * U, R.Width * Size * U / Max(1, Width));
    end;
    Canvas.Fill.Color := Color;
    var Align := TTextAlign.Center;
    if Left then
      Align := TTextAlign.Leading;
    if TextPool <> nil then
      LayoutText(S, R, Color, Align, Wrap).RenderLayout(Canvas)
    else
      Canvas.FillText(R, S, Wrap, 1, [], Align, TTextAlign.Center);
  end;

  procedure Icon(Path: FMX.Objects.TPath; const R: TRectF; Color: TAlphaColor);
  begin
    var Data: TPictureGlyph;
    if not FPadGlyphs.TryGetValue(Path, Data) then
    begin
      Data := TPictureGlyph.Create;
      FPadGlyphs.Add(Path, Data);
    end;
    if Data.Destination <> R then
    begin
      Data.Assign(Path.Data);
      Data.FitToRect(R);
      Data.Destination := R;
    end;
    Canvas.Fill.Color := Color;
    Canvas.FillPath(Data, 1);
  end;

  procedure DrawImage(Image: TImage; R: TRectF; Left: Boolean = False);
  begin
    var B := Image.Bitmap;
    if B.IsEmpty then
      Exit;
    var Target := B.BoundsF.FitInto(R);
    if Left then
      Target.Offset(R.Left - Target.Left, 0);
    Canvas.DrawBitmap(B, B.BoundsF, Target, 1);
  end;

  procedure Header;
  const
    Tabs: array[0..2] of string = ('Library', 'Recent', 'Favorites');
  begin
    SetLength(FPadRects[0], PictureHeaderCount);
    var Settings := PictureSearchIndex + 1;
    var Mid := H / 2;
    DrawImage(ImagePictureBrand, Box(Edge, Mid - 1.03*U, 2.06*U, 2.06*U));
    Caption(Box(Edge + 2.57*U, 0, 5.2*U, H), 'RetroMul', 1.27, White, True);
    var X := Edge + 10.96*U;
    var SearchExtra: Single := 0;
    var QueryText := FPictureQuery;
    for var I := 0 to High(FPadRects[0]) do
    begin
      var Scan := (I = 3) and PanelLibraryScan.Visible;
      var Text := '';
      var Color: TAlphaColor := White;
      var Size := 2.3*U;
      if I < 3 then
      begin
        Text := PictureLabel(Tabs[I]);
        Size := Min(8.9*U, Measure(Text, 0.93) + 1.5*U);
        if I <> FMode then
          Color := Muted;
      end
      else
      begin
        var AvailableLeft := X;
        X := W - Edge - (5.75 + (High(FPadRects[0]) - I)*2.85)*U;
        if (I = 3) and (QueryText <> '') then
        begin
          // Expand left, moving the game thumbnail and scan indicator as a group.
          var Room := X - AvailableLeft;
          if Scan then Room := Room - 4.65*U;
          SearchExtra := Min(Max(0, Room), Measure(QueryText, 0.91) + 0.65*U);
          if Measure(QueryText,0.91) > SearchExtra - 0.6*U then
          begin
            var Lo := 0;
            var Hi := Length(QueryText);
            while Lo < Hi do
            begin
              var Cut := (Lo + Hi + 1) div 2;
              if Measure(Copy(QueryText,1,Cut)+'…',0.91) <= SearchExtra-0.6*U then
                Lo := Cut
              else
                Hi := Cut-1;
            end;
            if (Lo>0) and (Ord(QueryText[Lo]) >= $D800) and (Ord(QueryText[Lo]) <= $DBFF) then Dec(Lo);
            QueryText := Copy(QueryText,1,Lo)+'…';
          end;
        end;
        if I < Settings then X := X - SearchExtra;
        if I = Settings-1 then Size := Size + SearchExtra;
        if Scan then
        begin
          Text := 'ScreenScraper';
          if FScrapeSystemId <> '' then
            Text := Text + ' · ' + LibrarySystemName(FScrapeSystemId);
          Size := Min(12.9*U, Measure(Text, 0.81) + 4.65*U);
          Size := Min(Size, Max(4.65*U, X + U*2.15 - AvailableLeft));
          X := X - Size + U*2.15;
        end;
      end;
      var R := Box(X, Mid - 1.15*U, Size, 2.3*U);
      FPadRects[0][I] := R;
      Hover(I, R, 1.15*U);
      if (FPadRow = 0) and (I = FPadHeader) then
      begin
        Ring(R, 1.15*U);
        Color := White;
      end;
      if I = FMode then
        Surface(Box(X + Size * 0.3, R.Bottom + 0.14*U, Size * 0.4, Max(2, 0.15*U)), 2, Accent);
      if Scan then
      begin
        Surface(R, 1.15*U, $160ED4EF);
        Surface(R, 1.15*U, $4693F7FF, 1);
        for var K := 0 to 11 do
        begin
          var Angle := K*Pi/6;
          Angle := Angle + (TThread.GetTickCount64 mod 1200)*Pi/600;
          var Dot := U * (0.09 + 0.011*K);
          Surface(Box(X + 1.2*U + Cos(Angle)*0.45*U - Dot/2, Mid + Sin(Angle)*0.45*U - Dot/2,
            Dot, Dot), Dot/2, TAlphaColor((Cardinal(42+K*19) shl 24) or $93F7FF));
        end;
        if Size > 7.5*U then
          Caption(Box(X+2.25*U, R.Top, Size-4.4*U, R.Height), Text, 0.81, Accent)
        else if Size > 5.7*U then
          Caption(Box(X+2.25*U, R.Top, Size-4.4*U, R.Height), 'SS', 0.81, Accent);
        Icon(PathPictureClose, Box(R.Right-1.42*U, Mid-0.34*U, 0.68*U, 0.68*U), White);
      end
      else if I < 3 then
      begin
        R.Inflate(-0.74*U, 0);
        Caption(R, Text, 0.93, Color);
      end
      else
      begin
        if ButtonRetroTune.Visible and (I = Settings - 2) then
        begin
          R.Inflate(-0.49*U, -0.49*U);
          Icon(PathRetroTune, R, Color);
          Continue;
        end;
        if I < Settings - 1 then
        begin
          if FRunningFrame <> nil then
            Canvas.DrawBitmap(FRunningFrame, FRunningFrame.BoundsF, R, 1)
          else
          begin
            Surface(R, R.Height/2, $342B8099);
            Icon(PathPicturePlay, Box(R.Left+0.7*U,Mid-0.5*U,U,U), Accent);
          end;
          Canvas.Stroke.Color := Accent;
          Canvas.Stroke.Thickness := Max(1, U*0.09);
          Canvas.DrawEllipse(R, 1);
          Continue;
        end;
        if (I = Settings-1) and (QueryText <> '') then
        begin
          Surface(R, 1.15*U, $1894EFFF);
          Surface(R, 1.15*U, $5094EFFF, 1);
          if SearchExtra > 0.6*U then
            Caption(Box(X+2.17*U, R.Top, SearchExtra-0.5*U, R.Height), QueryText, 0.91, White, True);
          Color := Accent;
        end;
        R.Right := R.Left + 2.3*U;
        R.Inflate(-0.61*U, -0.61*U);
        if I = Settings - 1 then
          Icon(PathPictureSearch, R, Color)
        else if I = Settings then
          Icon(PathPictureSettings, R, White)
        else
          Icon(PathPicturePower, R, White);
      end;
      X := X + Size + 0.8*U;
    end;
    Caption(Box(W - Edge - 2.62*U, 0, 2.62*U, H), FPadClock, 1.08, White, False, False);
  end;

  procedure Platforms;
    procedure Shoulder(Index: Integer; X: Single; const Text: string);
    begin
      var R := Box(X, (H - U*1.28)/2, U*PictureShoulderWidth, U*1.28);
      FPadRects[1][Index] := R;
      Hover(Index, R, U*0.36);
      Surface(R, U*0.36, $78FFFFFF, 1);
      Caption(R, Text, 0.76, White);
    end;
  begin
    var N := Length(FPadSystems);
    FPadRects[1] := nil;
    SetLength(FPadRects[1], N + 2);
    var StartX := Edge + PicturePlatformInset*U;
    var Limit := W - StartX;
    var X := StartX;
    var EndX := Limit + PictureShoulderGap*U;
    var Active := PicturePlatform;
    var Fixed := FPadPlatformMaximum > 0;
    var Saved := Canvas.SaveState;
    try
      Canvas.IntersectClipRect(RectF(StartX - 0.45*U, 0, Limit + 0.45*U, H));
      if Fixed then
        X := X - FPadPlatformPitch * FPadPlatformPosition;
      for var I := 0 to N - 1 do
      begin
        if Fixed and (X >= Limit) then Break;
        if Fixed and (X + FPadPlatformPitch <= StartX) then
        begin
          X := X + FPadPlatformPitch;
          Continue;
        end;
        var Text := SystemCaption(FPadSystems[I]);
        var Size := FPadPlatformPitch - PicturePlatformGap*U;
        if not Fixed then
          Size := Min(Size, Measure(Text, 0.86) + U*1.64);
        var R := Box(X, H/2 - U*0.9, Size, 1.8*U);
        if (R.Right > StartX) and (R.Left < Limit) then
        begin
          // During a drag, only the visible portion of a tab accepts pointer input.
          FPadRects[1][I] := RectF(Max(StartX, R.Left), R.Top, Min(Limit, R.Right), R.Bottom);
          Hover(I, R, U);
          if I = Active then
          begin
            Surface(R, U, $24FFFFFF);
            Surface(R, U, $38FFFFFF, 1);
            if FPadRow = 1 then
              Ring(R, U);
          end;
          R.Inflate(-U*0.38, 0);
          Caption(R, Text, 0.86, White);
        end;
        X := X + Size + PicturePlatformGap*U;
      end;
      if not Fixed then
        EndX := Min(EndX, X + (PictureShoulderGap - PicturePlatformGap)*U);
    finally
      Canvas.RestoreState(Saved);
    end;
    Shoulder(N, Edge, 'L1');
    Shoulder(N + 1, EndX, 'R1');
  end;

  procedure Shelf;
  const
    CardSize = 6.36;
    FocusGrowth = 1.9;
  begin
    FPadRects[2] := nil;
    if (Game = nil) or (FPadScrollFirst < 0) then
    begin
      var Message := FPadError;
      if FLoadThread <> nil then
        Message := PictureLabel('Loading...')
      else if Message = '' then
        Message := PictureLabel('No games found');
      Caption(Box(Edge, 0, W - 2*Edge, H), Message, 1.4, White, True, True, True);
      Exit;
    end;
    var Position := FPadScrollPosition;
    if FPadTouchDown and (FPadTouchPreview <> 0) then
      Position := EnsureRange(Position + FPadTouchPreview / PadTouchStep, 0, FPadGames.Count - 1);
    // Only the first step moves the focus slot itself. Use the same
    // fractional position as the covers, including a mid-step reversal.
    var MovingSlot := FPadKeyScrolling and (Position <= 1) and (FPadScrollTarget <= 1);
    SetLength(FPadRects[2], Length(FPadCovers));
    for var I := 0 to Min(High(FPadCovers), FPadGames.Count - FPadScrollFirst - 1) do
    begin
      var Index := I + FPadScrollFirst;
      var Delta := Index - Position;
      var X := Edge + (Index - Max(0.0, Position - 1))*PadTouchStep +
        U*FocusGrowth*EnsureRange(Delta, 0.0, 1.0);
      var Size := U * (CardSize + FocusGrowth * Max(0.0, 1 - Abs(Delta)));
      if (X + Size <= 0) or (X > W) then
        Continue;
      var Item := FPadGames[Index];
      var R := Box(X, H * 0.127, Size, Size);
      FPadRects[2][I] := R;
      var Radius := U;
      if (Item = Game) and (FPadRow = 2) and not MovingSlot then
        Ring(R, Radius);
      var B := FPadCovers[I].Bitmap;
      Surface(R, Radius, $FF1F2336);
      if not B.IsEmpty then
        Canvas.DrawBitmap(B, B.BoundsF, R, 1);
      Hover(I, R, Radius);
      Surface(R, Radius, $36FFFFFF, 1);
      if not FPadLogos[I].Bitmap.IsEmpty then
      begin
        var Logo := R;
        Logo.Inflate(-0.045*Size, -0.195*Size);
        DrawImage(FPadLogos[I], Logo);
      end
      else
      begin
        Surface(R, Radius, $67050818);
        Caption(Box(X + U*0.25, R.Top + U*0.7, Size - U*0.5, Size - U*1.4),
          Item.Title, 0.88, White, False, True, True);
      end;
      if FAchievementsEnabled and (Item.AchievementHash <> '') then
        Icon(PathPictureTrophy, Box(R.Left + 0.37*U, R.Top + 0.37*U, 0.84*U, 0.84*U), $FFFFDC91);
      if Item.Favorite then
        Icon(PathPictureFavorite, Box(R.Right - 1.22*U, R.Top + 0.37*U, 0.84*U, 0.84*U), Pink);
      if (X < Edge * 0.5) or (X + Size > W - Edge * 0.5) then
        Surface(R, Radius, $70090B1A);
    end;
    if MovingSlot and (FPadRow = 2) then
    begin
      var Size := U * (CardSize + FocusGrowth);
      Ring(Box(Edge + Position*PadTouchStep, H*0.127, Size, Size), U);
    end;
  end;

  procedure Progress;
  begin
    var Total := Length(FAchievementDefinitions);
    if not FAchievementsEnabled or (Total = 0) or
      (FAchievementDetailsKey <> Game.SystemId + ':' + Game.AchievementHash) then
      Exit;
    var X := W - Edge - 12.95*U;
    var Y := H - Height*0.051 - 4.65*U;
    Surface(Box(X, Y, 12.95*U, 4.65*U), U, $CD0B0C1C);
    Icon(PathPictureTrophy, Box(X+1.15*U, Y+1.7*U, 1.2*U, 1.2*U), $FFFFDC91);
    X := X + 3.15*U;
    Caption(Box(X, Y+0.63*U, 8.8*U, 1.2*U), PictureLabel('Achievements'), 0.76, White, True);
    var Count := FAchievementEarnedCount;
    var S := IntToStr(Total);
    if FAchievementProgressKnown then
      S := Format(PictureLabel('%d of %d'), [Count, Total]);
    Caption(Box(X, Y+1.92*U, 8.8*U, 1.3*U), S, 0.88, White, True);
    Surface(Box(X, Y+3.55*U, 8.8*U, 0.32*U), U*0.16, $40FFFFFF);
    if Count > 0 then
      Surface(Box(X, Y+3.55*U, 8.8*U*Count/Total, 0.32*U), U*0.16, $FFFFD47C);
  end;

  procedure Hero;
  var
    X, Y: Single;

    procedure Detail(const Value: string);
    begin
      if (Value = '') or (X > Edge + 29*U) then
        Exit;
      Surface(Box(X + U*0.72, Y + U*0.61, U*0.21, U*0.21), U*0.11, $FFA7AABE);
      X := X + 1.65*U;
      var Size := Min(Measure(Value, 0.88) + 1, Edge + 34*U - X);
      Caption(Box(X, Y, Size, 1.44*U), Value, 0.88, $FFF1F3FF, True);
      X := X + Size;
    end;

  begin
    FPadRects[3] := nil;
    if Game = nil then
      Exit;
    var I := FPadAppearanceIndex - FPadScrollFirst;
    var WordBox := Box(Edge, 0.008*Height, U*21, U*6.12);
    if (I >= 0) and (I < Length(FPadLogos)) and not FPadLogos[I].Bitmap.IsEmpty then
      DrawImage(FPadLogos[I], WordBox, True)
    else
      Caption(Box(Edge, WordBox.Top, 32*U, WordBox.Height), Game.Title, 2.45, White, True, True, True);
    Y := WordBox.Bottom + U*1.12;
    var Platform := SystemCaption(Game.SystemId);
    var Badge := Box(Edge, Y, Measure(Platform, 0.78) + U, 1.44*U);
    Surface(Badge, 0.28*U, $1CE3DDFF);
    Surface(Badge, 0.28*U, $52E1E4FF, 1);
    Caption(Badge, Platform, 0.78, White);
    X := Badge.Right;
    Detail(Game.Year);
    Detail(Game.Genre);
    Detail(Game.Developer);
    // Match the precision of FPictureDescriptionWidth or the line cache
    // misses on every frame at fractional display scales.
    var TextWidth: Single := 30.72*U;
    var Lines := Box(Edge, Badge.Bottom + 0.78*U, TextWidth, 2.93*U);
    // Background animation and incoming thumbnails can repaint this text many times.
    if (FPictureDescription <> Game.Description) or (FPictureDescriptionWidth <> TextWidth) then
    begin
      FPictureDescription := Game.Description;
      FPictureDescriptionWidth := TextWidth;
      FPictureLines[1] := '';
      var Description := Game.Description.Replace(#13, ' ').Replace(#10, ' ').Trim;
      Font(0.96, False);
      // Shape each visible line once and hit-test its right edge. Do not
      // repeatedly shape a long description as selection changes mid-swipe.
      var Layout := TTextLayoutManager.TextLayoutByCanvas(Canvas.ClassType).Create(Canvas);
      try
        Layout.BeginUpdate;
        Layout.Font := Canvas.Font;
        Layout.MaxSize := PointF(10000, 4*U);
        Layout.EndUpdate;
        for var Line := 0 to 1 do
        begin
          var S := Description;
          var Sample := Copy(S, 1, 256);
          if (Sample <> '') and Sample[Length(Sample)].IsHighSurrogate then
            SetLength(Sample, Length(Sample)-1);
          Layout.Text := Sample;
          if (Length(Sample) < Length(S)) or (Layout.TextRect.Width > TextWidth) then
          begin
            var L := Min(Length(Sample), Layout.PositionAtPoint(PointF(TextWidth - U*Line, U*0.5)));
            if L <= 0 then
            begin
              // Some text backends do not support hit testing.
              L := 1;
              var Last := Length(Sample);
              while L < Last do
              begin
                var M := (L+Last+1) div 2;
                if Canvas.TextWidth(Copy(Sample,1,M)) <= TextWidth - U*Line then L := M
                else Last := M-1;
              end;
            end;
            if (L < Length(S)) and S[L].IsHighSurrogate then Inc(L);
            var Space := LastDelimiter(' ', Copy(S, 1, L + 1));
            if Space > 1 then
              L := Space - 1;
            S := Copy(S, 1, L);
            Description := Copy(Description, L + 1).TrimLeft;
            if Line = 1 then
              S := S + '…';
          end
          else
            Description := '';
          FPictureLines[Line] := S;
          if Description = '' then
            Break;
        end;
      finally
        Layout.Free;
      end;
    end;
    for var Line := 0 to 1 do
      if FPictureLines[Line] <> '' then
        Caption(Box(Edge, Lines.Top + Line*1.46*U, TextWidth, 1.46*U), FPictureLines[Line], 0.96, $FFD0D4E4, True, False);
    Y := Lines.Bottom + 1.46*U;
    X := Edge;
    SetLength(FPadRects[3], 5);
    for var Action := 0 to 4 do
    begin
      var Glyph := PathPicturePlay;
      var Color: TAlphaColor := White;
      var Size := 2.85*U;
      var Fill: TAlphaColor := $1AFFFFFF;
      case Action of
        0:
          begin
            Fill := White;
            Color := $FF111426;
            Size := Max(9.9*U, Measure(PictureActionCaption(0), 0.96) + U*4.4);
          end;
        1:
          begin
            Glyph := PathPictureInfo;
            Size := Measure(PictureActionCaption(1), 0.96) + U*4.4;
          end;
        2:
          if Game.Favorite then
          begin
            Glyph := PathPictureFavorite;
            Color := Pink;
          end
          else
            Glyph := PathPictureHeart;
        3: Glyph := PathPictureSave;
        4: Glyph := PathPictureTrophy;
      end;
      var R := Box(X, Y, Size, 2.85*U);
      FPadRects[3][Action] := R;
      if (Action = 0) and (Hovered(Action) or ((FPadRow = 3) and (FPadAction = 0))) then
        Fill := $FFD6FBFF;
      Surface(R, U*1.43, Fill);
      if Action > 0 then
        Hover(Action, R, U*1.43);
      Surface(R, U*1.43, $12FFFFFF, 1);
      if (FPadRow = 3) and (FPadAction = Action) then
        Ring(R, U*1.43);
      var GX := R.CenterPoint.X - U*0.52;
      if Action < 2 then
      begin
        GX := X + U*1.54;
        Caption(Box(X+U*3.22, Y, Size-U*4.54, R.Height), PictureActionCaption(Action), 0.96, Color, True);
      end;
      Icon(Glyph, Box(GX, Y + U*0.9, U*1.04, U*1.04), Color);
      X := R.Right + U*0.97;
    end;
    Progress;
  end;


  function LinesFor(const Text: string; MaxWidth, Size: Single; Bold: Boolean): TArray<string>;
  begin
    Font(Size, Bold);
    Result := PictureTextLines(Canvas,Text,MaxWidth);
  end;

  procedure Panel;
  const
    SettingsItems: array[TPicturePreference] of string = ('Smooth transitions', 'Remember platform selection',
      'Full screen', 'Controls', 'All settings', 'Exit Big Picture');
  var
    Title, Body, Meta: string;
    Count, Choice, Offset, Maximum: Integer;

    procedure AddMeta(const Text: string);
    begin
      if Text = '' then Exit;
      if Meta <> '' then Meta := Meta + '  ·  ';
      Meta := Meta + Text;
    end;

    function AwardStatus(Index: Integer): string;
    begin
      var ID := FAchievementDefinitions[Index].ID;
      var Awarded: Int64;
      Result := '';
      if FAchievementUnlocks.Contains(ID) then
      begin
        if FAchievementUnlockDates.TryGetValue(ID, Awarded) then
          Result := DateToStr(UnixToDateTime(Awarded, False))
        else
          Result := Translate('Achievement unlocked');
      end
      else if FAchievementProgressKnown then
        Result := Translate('Not earned');
    end;

  begin
    var Kind := FPicturePanel;
    var Background := FPictureBackdrop;
    if Dialog <> nil then
    begin
      Kind := TPicturePanel.None;
      Background := Dialog.ImageDialogBackground.Bitmap;
      Count := Dialog.PictureCount;
      Choice := Dialog.PictureChoice;
      Offset := Dialog.PictureScroll;
      Title := Dialog.LabelTitle.Text;
      Body := Dialog.LabelMessage.Text;
      if (Length(Dialog.PictureItems) > 0) and (Dialog.PictureItems[0] is TSnapshotMenuItem) and
        (TSnapshotMenuItem(Dialog.PictureItems[0]).Command <> TSnapshotCommand.Slot) then
      begin
        var Entry := TSnapshotMenuItem(Dialog.PictureItems[0]);
        if Entry.Command = TSnapshotCommand.Cancel then
          Body := SnapshotCaption(Entry.Snapshot.Name) + ' · ' + LibraryDate(Entry.Snapshot.Modified)
        else
          Body := Body + ' · ' + LibraryDate(Entry.Snapshot.Modified);
      end
      else if Dialog.PictureExit then
        Title := Translate('Exit options')
      else if Body.StartsWith(Translate('Close game') + ' · ') then
      begin
        Title := Translate('Close game') + '?';
        Body := Copy(Body, Length(Translate('Close game') + ' · ')+1).TrimRight(['?']);
      end
      else if Body.StartsWith(Translate('An autosave was found for this game. Load it?')) then
        Title := Translate('Save states')
      else if Body = Translate('Stop ScreenScraper?') then
        Title := 'ScreenScraper';
      Dialog.PictureRects := nil;
      SetLength(Dialog.PictureRects, Count + 4);
    end
    else
    begin
      if (Game = nil) and not (Kind in [TPicturePanel.Preferences, TPicturePanel.Help, TPicturePanel.RunningGame]) then Exit;
      Count := PictureChoiceCount;
      Choice := EnsureRange(FPictureChoice, 0, Count - 1);
      Offset := FPictureScroll;
      FPictureChoices := nil;
      SetLength(FPictureChoices, Count);
      FPictureScrollUp := TRectF.Empty;
      FPictureScrollDown := TRectF.Empty;
      case Kind of
        TPicturePanel.RunningGame:
          begin
            Title := Translate('Current game');
            Body := FRunningTitle;
          end;
        TPicturePanel.Details:
          begin
            Title := Game.Title;
            Body := Game.Description.Trim;
            AddMeta(Game.Developer);
            AddMeta(Game.Year);
            AddMeta(Game.Genre);
            AddMeta(LibrarySystemFullName(Game.SystemId));
            if Game.Players <> '' then AddMeta(Translate('Players: ') + Game.Players);
          end;
        TPicturePanel.SaveList:
          begin
            Title := Translate('Save states');
            Body := Game.Title;
          end;
        TPicturePanel.SaveActions..TPicturePanel.ConfirmDelete:
          begin
            var Slot := FPictureSaves[IfThen(Kind = TPicturePanel.ConfirmCopy, FPictureDestination, FPictureSave)];
            Body := SnapshotCaption(Slot.Name) + ' · ' + LibraryDate(Slot.Modified);
            case Kind of
              TPicturePanel.SaveActions:
                begin
                  Title := SnapshotCaption(Slot.Name);
                  Body := Game.Title + ' · ' + LibraryDate(Slot.Modified);
                end;
              TPicturePanel.CopySave:
                begin
                  Title := Translate('Copy to...');
                  Body := Format(Translate('Source save: %s'), [SnapshotCaption(FPictureSaves[FPictureSave].Name)]);
                end;
              TPicturePanel.ConfirmCopy:
                begin
                  Title := Translate('Overwrite save?');
                  AddMeta(Format(Translate('Source save: %s'), [SnapshotCaption(FPictureSaves[FPictureSave].Name)]));
                end;
              TPicturePanel.ConfirmCurrent: Title := Translate('Overwrite with current state?');
              TPicturePanel.ConfirmDelete: Title := Translate('Delete save?');
            end;
          end;
        TPicturePanel.Awards:
          begin
            Title := Translate('Achievements');
            Body := Game.Title;
            if Length(FAchievementDefinitions) = 0 then
            begin
              if FAchievementStatus <> '' then AddMeta(Translate(FAchievementStatus))
              else if FAchievementProgressLoading then AddMeta(Translate('Loading...'))
              else AddMeta(Translate('No achievements available for this game.'));
            end
            else if FAchievementProgressKnown then
              Body := Body + ' · ' + Format(Translate('%d of %d'), [FAchievementEarnedCount,
                Length(FAchievementDefinitions)]);
          end;
        TPicturePanel.Award:
          begin
            if FPictureAward >= Length(FAchievementDefinitions) then Exit;
            Title := FAchievementDefinitions[FPictureAward].Title;
            Body := FAchievementDefinitions[FPictureAward].Description;
            AddMeta(AwardStatus(FPictureAward));
          end;
        TPicturePanel.Help:
          begin
            Title := Translate('Controls');
            Body := '↑ ↓   ' + Translate('Move between rows') + sLineBreak +
              '← →   ' + Translate('Choose a section, platform or game') + sLineBreak + sLineBreak +
              'A / Enter    ' + Translate('Select') + sLineBreak +
              'B / Esc    ' + Translate('Back') + sLineBreak +
              'X    ' + Translate('About game') + sLineBreak +
              'Y    ' + Translate('Favorites') + sLineBreak + sLineBreak +
              'L1 / Q / PgUp    ' + Translate('Previous platform') + sLineBreak +
              'R1 / E / PgDn    ' + Translate('Next platform') + sLineBreak +
              'Select / F2    ' + Translate('Settings') + sLineBreak +
              'F4 / Ctrl+F    ' + Translate('Search games') + sLineBreak +
              'Start / Space    ' + Translate('Play') + sLineBreak + sLineBreak +
              Translate('In game') + '  ·  F1   ' + Translate('Controls') + sLineBreak +
              Translate('Hold Start 1 s') + '   ' + Translate('Game menu')
              {$IFNDEF ISMOBILE} + sLineBreak + 'Home    ' + Translate('Library'){$ENDIF};
          end;
        TPicturePanel.Preferences:
          begin
            Title := Translate('Settings');
            Body := 'Big Picture';
          end;
      end;
    end;
    if (Background <> nil) and not Background.IsEmpty then
      Canvas.DrawBitmap(Background, Background.BoundsF, Box(0,0,W,H), 1);
    Surface(Box(0,0,W,H), 0, $AA070917);
    PictureTransform(TControl(Sender), Canvas, plDialog);
    if (Dialog <> nil) and Dialog.KeyboardActive then
    begin
      var KeyboardTitle := Translate('Rename save');
      if Dialog.GameSearch then KeyboardTitle := Translate('Search games');
      Dialog.Keyboard.Paint(TControl(Sender),Canvas,W,H,KeyboardTitle,Dialog.PictureHover,Dialog.PictureRects);
      Exit;
    end;

    var Details := Kind = TPicturePanel.Details;
    var Saves := Kind in [TPicturePanel.SaveList..TPicturePanel.ConfirmDelete];
    var Preview := (Saves and (Length(FPictureSaves) > 0)) or
      ((Dialog <> nil) and (Length(Dialog.PictureItems) > 0) and (Dialog.PictureItems[0] is TSnapshotMenuItem));
    var Awards := Kind = TPicturePanel.Awards;
    var First := Max(0, Min(Count-7, Choice-3));
    var Shown := Min(7, Count);
    var PanelW := IfThen(Details, 46, 34)*U;
    var PreviewW: Single := 0;
    if Preview then
    begin
      PreviewW := 18*U;
      PanelW := PanelW + PreviewW + 1.5*U;
    end;
    var ContentW := PanelW - 4.3*U;
    var CoverW := 11*U;
    var TextW := ContentW;
    if Details then TextW := TextW - CoverW - U;
    var Head := LinesFor(Title, TextW, 1.64, True);
    var HeadCount := Min(2, Length(Head));
    var HeadH := 2.08*HeadCount*U;
    if Length(Head) > HeadCount then
      Body := string.Join(' ', Copy(Head, HeadCount, Length(Head)-HeadCount)) + sLineBreak + Body;
    var MetaLines: TArray<string> := nil;
    if Meta <> '' then MetaLines := LinesFor(Meta, ContentW, 0.88, False);
    if Length(MetaLines) > 2 then
    begin
      Body := Body + sLineBreak + Meta;
      MetaLines := nil;
    end;
    var MetaCount := Length(MetaLines);
    var RowsH := Max(Shown*3.68*U, PreviewW*0.75);
    var Lines := LinesFor(Body, TextW, 0.96, False);
    var LineH := 1.5*U;
    var Limit := 15;
    if Details then Limit := 7
    else if Count > 4 then Limit := 2;
    // Keep all actions and the footer inside the window even for long errors.
    Limit := Min(Limit, Max(2, Floor((H - HeadH - RowsH - (10.4 + MetaCount*1.38)*U) / LineH)));
    if Length(Lines) > Limit then
      Lines := LinesFor(Body, TextW - 1.85*U, 0.96, False);
    var VisibleLines := Min(Limit, Length(Lines));
    Maximum := Max(0, Length(Lines) - VisibleLines);
    Offset := EnsureRange(Offset, 0, Maximum);
    if Dialog <> nil then
    begin
      Dialog.PictureScrollMax := Maximum;
      Dialog.PictureScroll := Offset;
    end
    else
    begin
      FPictureScrollMax := Maximum;
      FPictureScroll := Offset;
    end;
    var Top := 3.05*U + HeadH + VisibleLines*LineH;
    if Details then Top := Max(Top, CoverW+2.35*U);
    Top := Top + (1.38*MetaCount + 1.35)*U;
    var Size := Top + RowsH + 4.65*U;
    var R := Box((W-PanelW)/2, (H-Size)/2, PanelW, Size);
    Canvas.Fill.Kind := TBrushKind.Gradient;
    Canvas.Fill.Gradient.Color := $FF25283E;
    Canvas.Fill.Gradient.Color1 := $FF101425;
    Canvas.Fill.Gradient.StartPosition.Point := PointF(0,0);
    Canvas.Fill.Gradient.StopPosition.Point := PointF(1,1);
    Canvas.FillRect(R, U*1.6, U*1.6, AllCorners, 1);
    Canvas.Fill.Kind := TBrushKind.Solid;
    Surface(R, U*1.6, $27FFFFFF, 1);
    var X := R.Left + 2.15*U;
    var Y := R.Top + 2.05*U;
    if Details then DrawImage(ImagePadPageCover, Box(R.Right-2.15*U-CoverW, Y, CoverW, CoverW));
    for var I := 0 to HeadCount-1 do
    begin
      var S := Head[I];
      if (I = HeadCount-1) and (HeadCount < Length(Head)) then S := S + '…';
      Caption(Box(X, Y, TextW, U*2.08), S, 1.64, White, True);
      Y := Y + 2.08*U;
    end;
    Y := Y + 0.65*U;
    var TextArea := Box(X, Y, TextW, VisibleLines*LineH);
    var RowArea := Box(X, R.Top+Top, ContentW, Shown*3.68*U);
    var Gesture: ^TPictureScroll := @FPanelGesture;
    if Dialog <> nil then Gesture := @Dialog.PictureGesture;
    Gesture^.Layout(RowArea, TextArea, 3.68*U, LineH, Count, Shown, First, 3, Maximum);
    var TextShift := Gesture^.TextFraction;
    var RowShift := Gesture^.RowFraction;
    if Maximum > 0 then
    begin
      var Up := Box(X+TextW-1.6*U, Y, 1.6*U, 1.5*U);
      var Down := Box(Up.Left, Y+LineH*(VisibleLines-1), Up.Width, Up.Height);
      if Dialog <> nil then
      begin
        Dialog.PictureRects[Count] := Up;
        Dialog.PictureRects[Count+1] := Down;
      end
      else
      begin
        FPictureScrollUp := Up;
        FPictureScrollDown := Down;
      end;
      Hover(Count, Up, U*0.4);
      Hover(Count+1, Down, U*0.4);
      Up.Inflate(-0.4*U,-0.4*U);
      Down.Inflate(-0.4*U,-0.4*U);
      Icon(PathPictureUp, Up, Accent);
      Icon(PathPictureDown, Down, Accent);
      TextW := TextW - 1.85*U;
    end;
    if VisibleLines > 0 then
    begin
      var Clip := Canvas.SaveState;
      try
        Canvas.IntersectClipRect(TextArea);
        for var I := Max(0, Offset-Ord(TextShift < 0)) to
          Min(High(Lines), Offset+VisibleLines-1+Ord(TextShift > 0)) do
          Caption(Box(X, Y+(I-Offset-TextShift)*LineH, TextW, LineH),
            Lines[I], 0.96, $FFC2C7DC, True, False);
      finally
        Canvas.RestoreState(Clip);
      end;
    end;
    Y := R.Top + Top;
    for var I := 0 to MetaCount-1 do
      Caption(Box(X,Y-(1.35+1.38*(MetaCount-I))*U, ContentW, 1.38*U),
        MetaLines[I], 0.88, Muted, True, False);
    if Preview then
    begin
      var Frame := Box(X+ContentW-PreviewW, Y, PreviewW, PreviewW*0.75);
      Surface(Frame, 0.78*U, $B3070917);
      Surface(Frame, 0.78*U, $26FFFFFF, 1);
      Frame.Inflate(-0.4*U, -0.4*U);
      if ImagePictureSnapshot.Bitmap.IsEmpty then
        Caption(Frame, Translate('Preview unavailable'), 0.92, Muted)
      else
        DrawImage(ImagePictureSnapshot, Frame);
      ContentW := ContentW - PreviewW - 1.5*U;
    end;
    if Count > Shown then
    begin
      var Track := Box(R.Right-1.08*U, Y, 0.18*U, (Shown*3.68-0.65)*U);
      Surface(Track, 0.09*U, $24FFFFFF);
      Surface(Box(Track.Left, Y + (First+RowShift)*Track.Height/Count, Track.Width, Shown*Track.Height/Count),
        0.09*U, Accent);
    end;
    var ListClip := Canvas.SaveState;
    try
      if RowShift <> 0 then
      begin
        var Bounds := RowArea;
        Bounds.Bottom := Bounds.Bottom - 0.65*U;
        Bounds.Inflate(0.52*U, 0.42*U);
        Canvas.IntersectClipRect(Bounds);
      end;
      for var I := Max(0, First-Ord(RowShift < 0)) to
        Min(Count-1, First+Shown-1+Ord(RowShift > 0)) do
      begin
        Y := RowArea.Top + (I-First-RowShift)*3.68*U;
        var Glyph := PathPictureSettings;
        var Text := '';
        var Value := '';
        var GlyphColor: TAlphaColor := White;
        var Badge: TImage := nil;
        if (Dialog <> nil) and (Dialog.PictureItems <> nil) then
        begin
          var Item := Dialog.PictureItems[I];
          Text := Item.Text;
          if Item.ItemsCount > 0 then Value := '›';
          if Item is TSnapshotMenuItem then
          begin
            var Entry := TSnapshotMenuItem(Item);
            case Entry.Command of
              TSnapshotCommand.Slot:
                begin
                  Glyph := PathPictureHistory;
                  Value := LibraryDate(Entry.Snapshot.Modified);
                end;
              TSnapshotCommand.Load: Glyph := PathPicturePlay;
              TSnapshotCommand.Rename: Glyph := PathPictureKeyboard;
              TSnapshotCommand.Overwrite, TSnapshotCommand.ConfirmOverwrite: Glyph := PathPictureSave;
              TSnapshotCommand.Delete, TSnapshotCommand.ConfirmDelete:
                begin
                  Glyph := PathPictureClose;
                  GlyphColor := Pink;
                end;
              TSnapshotCommand.Cancel: Glyph := PathPictureBack;
            end;
          end
          else if Item.Name = 'MenuItemResume' then
          begin
            Glyph := PathPicturePlay;
            GlyphColor := Accent;
          end
          else if (Item.Name = 'MenuItemStates') or (Item.Name = 'MenuItemQuickSave') or
            (Item.Name = 'MenuItemNewSave') then Glyph := PathPictureSave
          else if (Item.Name = 'MenuItemQuickLoad') or (Item.Name = 'MenuItemLoadFrom') then Glyph := PathPictureHistory
          else if (Item.Name = 'MenuItemSaveAs') or (Item.Name = 'MenuItemOpenSnapshot') then Glyph := PathPictureCopy
          else if Item.Name = 'MenuItemFullScreen' then Glyph := PathPictureFullscreen
          else if Item.Name = 'MenuItemLibrary' then Glyph := PathPictureDesktop
          else if Item.Name = 'MenuItemControls' then Glyph := PathPictureKeyboard
          else if Item.Name = 'MenuItemRestart' then Glyph := PathPictureRestart
          else if Item.Name = 'MenuItemCapture' then Glyph := PathPictureCopy
          else if Item.Name = 'MenuItemGame' then Glyph := PathPictureMotion
          else if (Item.Name = 'MenuItemCloseGame') or (Item.Name = 'MenuItemConfirmClose') then
          begin
            Glyph := PathPictureClose;
            GlyphColor := Pink;
          end
          else if (Item.Name = 'MenuItemHelp') or (Item.Name = 'MenuItemReportBug') then Glyph := PathPictureInfo
          else if (Item.ItemsCount = 0) and not Assigned(Item.OnClick) then Glyph := PathPictureBack
          else if Item.Name = '' then Glyph := PathPictureConfirm;
        end
        else if Dialog <> nil then
        begin
          var Action := Dialog.PictureButtons[I];
          Text := Action.Text;
          if Dialog.LayoutPlatform.Visible and (Action = Dialog.ButtonAccept) then
          begin
            Glyph := PathPictureDesktop;
            Text := Dialog.ComboBoxPlatform.Items[I];
          end
          else if Action = Dialog.ButtonCopyError then
          begin
            Glyph := PathPictureCopy;
            Text := Action.Hint;
          end
          else if Dialog.PictureExit then
          begin
            if Action = Dialog.ButtonCancel then Glyph := PathPictureMotion
            else if Action = Dialog.ButtonAlternative then
            begin
              Glyph := PathPicturePower;
              GlyphColor := Pink;
            end
            else Glyph := PathPictureDesktop;
          end
          else if Action = Dialog.ButtonCancel then Glyph := PathPictureBack
          else if Action = Dialog.ButtonAlternative then Glyph := PathPictureRestart
          else if Dialog.ButtonAlternative.Visible then Glyph := PathPicturePlay
          else Glyph := PathPictureConfirm;
        end
        else if Kind = TPicturePanel.RunningGame then
        begin
          if (I=0) and Assigned(FOnResumeGame) then
          begin
            Glyph := PathPicturePlay;
            Text := Translate('Resume');
            GlyphColor := Accent;
          end
          else
          begin
            Glyph := PathPictureClose;
            Text := Translate('Close game');
            GlyphColor := Pink;
          end;
        end
        else if Awards and (I < Length(FAchievementDefinitions)) then
        begin
          var Entry := FAchievementDefinitions[I];
          Glyph := PathPictureTrophy;
          if FAchievementUnlocks.Contains(Entry.ID) then GlyphColor := $FFFFD47C;
          Text := Entry.Title;
          Value := AwardStatus(I);
          var Tile := FPictureBadgeIcons[I-First];
          if Tile.Image <> nil then
          begin
            SetAchievementIcon(Tile, Entry.BadgeURL,
              FAchievementProgressKnown and not FAchievementUnlocks.Contains(Entry.ID));
            if Tile.Image.Visible then Badge := Tile.Image;
          end;
        end
        else if Awards or (Kind = TPicturePanel.Award) then
        begin
          Glyph := PathPictureBack;
          Text := Translate('Back');
        end
        else if Kind = TPicturePanel.Help then
        begin
          Glyph := PathPictureConfirm;
          Text := Translate('OK');
        end
        else if Saves then
        begin
          case Kind of
            TPicturePanel.SaveList, TPicturePanel.CopySave:
              begin
                Glyph := PathPictureHistory;
                var Slot := PictureSaveSlot(I);
                if Slot < 0 then
                begin
                  Glyph := PathPictureSave;
                  Text := Translate('New save');
                end
                else if Slot < Length(FPictureSaves) then
                begin
                  Text := SnapshotCaption(FPictureSaves[Slot].Name);
                  Value := LibraryDate(FPictureSaves[Slot].Modified);
                end
                else
                  Text := Translate('No save states yet.');
              end;
            TPicturePanel.SaveActions:
              begin
                if I > 0 then Value := '›';
                if I = 0 then
                begin
                  Glyph := PathPicturePlay;
                  Text := Translate('Load');
                end
                else if I = 1 then
                begin
                  Glyph := PathPictureCopy;
                  Text := Translate('Copy to...');
                end
                else if I = 2 then
                begin
                  Glyph := PathPictureKeyboard;
                  Text := Translate('Rename');
                end
                else if (I = 3) and FPictureCanStore then
                begin
                  Glyph := PathPictureSave;
                  Text := Translate('Save current state');
                end
                else
                begin
                  Glyph := PathPictureClose;
                  GlyphColor := Pink;
                  Text := Translate('Delete');
                end;
              end;
          else
            if I = 0 then
            begin
              Glyph := PathPictureBack;
              Text := Translate('Cancel');
            end
            else if Kind = TPicturePanel.ConfirmDelete then
            begin
              Glyph := PathPictureClose;
              GlyphColor := Pink;
              Text := Translate('Delete');
            end
            else
            begin
              Glyph := PathPictureSave;
              Text := Translate('Overwrite');
            end;
          end;
        end
        else if Details then
        begin
          case I of
            0: Glyph := PathPicturePlay;
            1: if Game.Favorite then
              begin
                Glyph := PathPictureFavorite;
                GlyphColor := Pink;
              end
              else Glyph := PathPictureHeart;
            2: Glyph := PathPictureSave;
            3: Glyph := PathPictureTrophy;
          end;
          if I = 0 then
            Text := PictureActionCaption(0)
          else
            Text := PictureActionCaption(I + 1);
        end
        else
        begin
          var Preference := PicturePreferences[I];
          Text := Translate(SettingsItems[Preference]);
          case Preference of
            TPicturePreference.Motion: Glyph := PathPictureMotion;
            TPicturePreference.RememberPlatform: Glyph := PathPictureHistory;
            TPicturePreference.FullScreen: Glyph := PathPictureFullscreen;
            TPicturePreference.Controls: Glyph := PathPictureKeyboard;
            TPicturePreference.ExitPicture: Glyph := PathPicturePower;
          end;
          if Preference in [TPicturePreference.Motion, TPicturePreference.RememberPlatform] then
            if ((Preference = TPicturePreference.Motion) and FPictureMotion) or
              ((Preference = TPicturePreference.RememberPlatform) and FPictureRemember) then
              Value := Translate('On')
            else
              Value := Translate('Off');
        end;
        var Button := Box(X, Y, ContentW, 3.03*U);
        if Dialog <> nil then Dialog.PictureRects[I] := Button
        else FPictureChoices[I] := Button;
        if I = Choice then
        begin
          Surface(Button, U*0.78, $19FFFFFF);
          Ring(Button, U*0.78);
        end
        else
          Surface(Button, U*0.78, $0BFFFFFF);
        Hover(I, Button, U*0.78);
        if Badge <> nil then
          DrawImage(Badge, Box(X+0.6*U,Y+0.55*U,1.9*U,1.9*U))
        else
          Icon(Glyph, Box(X+U, Y+U, U, U), GlyphColor);
        var ValueWidth: Single := 0;
        if Value <> '' then ValueWidth := Min(10*U, Measure(Value, 0.88) + U*0.25);
        var TextBox := Box(X+2.8*U,Y,ContentW-4.3*U-ValueWidth,Button.Height);
        Caption(TextBox, Text, 1, White, True, True, Measure(Text, 1) > TextBox.Width);
        if Value <> '' then
          Caption(Box(Button.Right-U-ValueWidth, Y, ValueWidth, Button.Height), Value, 0.88, Accent);
      end;
    finally
      Canvas.RestoreState(ListClip);
    end;
    Y := R.Top + Top + RowsH + U;
    for var I := 0 to 1 do
    begin
      var S := Translate('Select');
      if I = 0 then
        Canvas.Fill.Color := $FFB3F4DB
      else
      begin
        Canvas.Fill.Color := $FFFFADB6;
        S := Translate('Back');
      end;
      var Badge := Box(X,Y,1.28*U,1.28*U);
      Canvas.FillEllipse(Badge,1);
      var HintRect := Box(X-0.3*U,Y-0.36*U,2.48*U+Measure(S,0.85),2*U);
      if Dialog <> nil then
        Dialog.PictureRects[Count+2+I] := HintRect
      else
        FPictureHints[I] := HintRect;
      Caption(Badge, Chr(65 + I), 0.84, $FF141729);
      Caption(Box(X+1.84*U, Y, 8*U, 1.28*U), S, 0.85, Muted, True);
      Hover(Count+2+I, HintRect, U);
      X := X + 3.4*U + Measure(S, 0.85);
    end;
    var Counter := '';
    if Maximum > 0 then
      Counter := 'L1 / R1   ·   ' + IntToStr(Offset+1) + '–' + IntToStr(Offset+VisibleLines) +
        ' / ' + IntToStr(Length(Lines))
    else if Count > Shown then
      Counter := IntToStr(Choice+1) + ' / ' + IntToStr(Count);
    if Counter <> '' then
      Caption(Box(R.Right-12.15*U,Y,10*U,U*1.3), Counter, 0.78, Muted)
    else
      Caption(Box(R.Right-4.1*U,Y,2*U,U*1.3), '↑ ↓', 0.85, Muted);
  end;

  procedure Hints;
  const
    Colors: array[0..3] of TAlphaColor = ($FFB3F4DB, $FFFFADB6, $FF9CDAFA, $FFFFDA8B);
    Keys: array[0..3] of string = ('A','B','X','Y');
  begin
    Surface(Box(Edge, 0, W - 2*Edge, 1), 0, $26FFFFFF);
    var X := Edge;
    var Y := H/2;
    FPadRects[4] := nil;
    SetLength(FPadRects[4], 5);
    for var I := 0 to 3 do
    begin
      var S := '';
      case I of
        0:
          if (FPadRow = 0) and (FPadHeader = 3) and PanelLibraryScan.Visible then
            S := PictureLabel('Stop scanning')
          else if (FPadRow = 0) and (FPadHeader = 3 + Ord(PanelLibraryScan.Visible)) and Assigned(FOnCloseGame) then
            S := PictureLabel('Current game')
          else if (FPadRow = 0) and ButtonRetroTune.Visible and (FPadHeader = PictureSearchIndex - 1) then
            S := 'RetroTune'
          else if (FPadRow = 0) and (FPadHeader = PictureSearchIndex) then
            S := PictureLabel('Search games')
          else if (FPadRow < 2) then
            S := PictureLabel('Select')
          else if FPadRow = 3 then
            S := PictureActionCaption(FPadAction)
          else
            S := PictureActionCaption(0);
        1:
          if FPictureQuery <> '' then
            S := PictureLabel('Clear search')
          else if ((FPadRow <> 2) and (Game <> nil)) then
            S := PictureLabel('Back')
          else
            S := PictureLabel('Exit');
        2: S := PictureActionCaption(1);
        3: S := PictureActionCaption(2);
      end;
      if (S = '') or ((Game = nil) and (I > 1)) then
        Continue;
      var Key := Keys[I];
      if FNavigation.Device.Kind = TInputDeviceKind.Controller then
        Key := FNavigation.Hint(I + 2);
      var KeyW := 1.28*U;
      if Length(Key) > 1 then KeyW := Max(KeyW, Measure(Key, 0.84) + 0.44*U);
      var R := Box(X, Y-0.64*U, KeyW, 1.28*U);
      if Length(Key) = 1 then
      begin
        Canvas.Fill.Color := Colors[I];
        Canvas.FillEllipse(R,1);
      end
      else
        Surface(R, 0.64*U, Colors[I]);
      Caption(R, Key, 0.84, $FF141729);
      var Size := Measure(S, 0.86);
      Caption(Box(R.Right + 0.56*U, 0, Size+1, H), S, 0.86, $FFE5E6F4, True);
      FPadRects[4][I] := Box(X-0.3*U, Y-U, KeyW + 1.2*U + Size, 2*U);
      Hover(I, FPadRects[4][I], U);
      X := FPadRects[4][I].Right + U*1.2;
    end;
    var Text := PictureLabel('Controls') + ' · F1';
    if FPictureQuery <> '' then
      Text := Format(PictureLabel('Matches: %d'), [FPadGames.Count]);
    var TX := Max(X+1.55*U, W - Edge - Measure(Text, 0.85));
    if TX < W - Edge then
    begin
      FPadRects[4][4] := RectF(TX-1.85*U, Y-U, W-Edge+0.3*U, Y+U);
      Hover(4, FPadRects[4][4], 0.7*U);
      var HintGlyph := PathPictureKeyboard;
      if FPictureQuery <> '' then HintGlyph := PathPictureSearch;
      Icon(HintGlyph, Box(TX - 1.55*U, Y-0.5*U, U, U), $FFB1BAD4);
      Caption(RectF(TX, 0, W - Edge, H), Text, 0.85, $FFB1BAD4);
    end;
  end;

begin
  if FClosing or (not FPadMode and not (TPaintBox(Sender).Owner is TRetroDialog)) then
    Exit;
  W := TPaintBox(Sender).Width;
  H := TPaintBox(Sender).Height;
  Dialog := nil;
  if TPaintBox(Sender).Owner is TRetroDialog then
    Dialog := TRetroDialog(TPaintBox(Sender).Owner);
  U := Min(W*0.0134,H*0.0238);
  if Dialog = nil then
    U := FPadUnit;
  if U <= 0 then Exit;
  Edge := W*0.06;
  TextPool := nil;
  TextIndex := 0;
  var Region := -1;
  if Sender = PaintBoxPictureHeader then Region := 0
  else if Sender = PaintBoxPicturePlatforms then Region := 1
  else if Sender = PaintBoxPictureShelf then Region := 2
  else if Sender = PaintBoxPictureHero then Region := 3
  else if Sender = PaintBoxPictureHints then Region := 4;
  if Region >= 0 then
  begin
    if FPadText[Region] = nil then FPadText[Region] := TObjectList<TTextLayout>.Create;
    TextPool := FPadText[Region];
  end;
  Game := nil;
  if FLoadThread = nil then
    Game := FSelected;
  var State := Canvas.SaveState;
  try
    Canvas.Fill.Kind := TBrushKind.Solid;
    Canvas.Stroke.Kind := TBrushKind.Solid;
    Canvas.Font.Family := 'Segoe UI';
    if Sender = PaintBoxPictureSky then
    begin
      var Sky := FPictureSkies[FPictureSky].Bitmap;
      var Mix: Single := 1;
      if FPictureSkyTick <> 0 then
      begin
        var Previous := FPictureSkies[FPicturePreviousSky].Bitmap;
        Canvas.DrawBitmap(Previous, Previous.BoundsF, Box(0,0,W,H), 1);
        Mix := Min(1.0, (TThread.GetTickCount64 - FPictureSkyTick)/380);
      end;
      Canvas.DrawBitmap(Sky, Sky.BoundsF, Box(0, 0, W, H), Mix);
    end
    else if (Sender = PaintBoxPicturePanel) or (Dialog <> nil) then
      Panel
    else if Sender = PaintBoxPictureHeader then
      Header
    else if Sender = PaintBoxPicturePlatforms then
      Platforms
    else if Sender = PaintBoxPictureShelf then
      Shelf
    else if Sender = PaintBoxPictureHero then
      Hero
    else
      Hints;
  finally
    Canvas.RestoreState(State);
  end;
end;
