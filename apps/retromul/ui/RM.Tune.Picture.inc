// Big Picture is a second presentation of TTuneView. Playback, jobs, persistence,
// the native file pickers and the playlist model are shared with the desktop UI.
type
  TTuneFocus = (tfBrand, tfVolume, tfHelp, tfArt, tfSpectrum, tfSeek, tfShuffle,
    tfPrevious, tfPlay, tfNext, tfRepeat, tfLists, tfSearch, tfFiles, tfMore, tfRows,
    tfListLeft, tfListRight, tfVisuals, tfBack, tfItem, tfKey, tfNone);
  TTuneAction = (taClose, taPlay, taInfo, taLike, taAdd, taInclude, taRemove,
    taConfirmRemove, taLists, taSelect, taNew, taRename, taDelete, taConfirmDelete,
    taModes, taMode, taFull, taStop, taHelp, taSettings, taExport, taCancelExport,
    taCurrent, taExit);
  TTuneEdit = (teNone, teSearch, teCreate, teRename, teDuration);
  TTuneItem = record
    Action: TTuneAction;
    Caption, Value: string;
    Glyph: FMX.Objects.TPath;
    Index: Integer;
  end;
  TTuneMenu = record
    Title, Subtitle: string;
    Items: TArray<TTuneItem>;
    Choice: Integer;
    VolumeSlider: Boolean;
  end;
  TTuneHit = record
    Focus: TTuneFocus;
    Index: Integer;
    Bounds: TRectF;
  end;
  TTuneArt = record
    Location: string;
    Owner: TComponent;
    Brush: TBrush;
    Stamp: UInt64;
  end;
  TTunePicture = class
  private
    V: TTuneView;
    Host: TLibraryView;
    Box: TPaintBox;
    Focus, LastTransport: TTuneFocus;
    Row, Hover, Pressed, TextOffset: Integer;
    Hits: TArray<TTuneHit>;
    Menus: TArray<TTuneMenu>;
    Editing: TTuneEdit;
    Keyboard: TPictureKeyboard;
    KeyRects: TArray<TRectF>;
    Scroll: TPictureScroll;
    Full, Pad, Portrait, Adding: Boolean;
    Target: TTuneTrack;
    WholeFile: Boolean;
    Art: array[0..9] of TTuneArt;
    ArtStamp, LastTick: UInt64;
    Backdrop, Disc: TBitmap;
    Glyph: TPathData;
    SeekRect, VolumeRect: TRectF;
    function Cover(const Track: TTuneTrack): TBrush;
    function ListName(Index: Integer): string;
    function TrackAtRow: TTuneTrack;
    function FindTarget: Integer;
    function LikeCaption(const Track: TTuneTrack): string;
    procedure SwitchList(Index: Integer);
    procedure SetFull(Value: Boolean);
    procedure Volume(Value: Integer);
    procedure Click(Button: TButton);
    procedure StartEdit(Kind: TTuneEdit; const Text: string);
    procedure TypeCommand(Code: Integer);
    procedure CaptureBackdrop;
    procedure Popup(const Title: string; const Subtitle: string = ''; Choice: Integer = 0);
    procedure Add(Action: TTuneAction; const Text: string; Icon: FMX.Objects.TPath;
      Index: Integer = 0; const Value: string = '');
    procedure Close(All: Boolean = False);
    procedure Options;
    procedure Actions;
    procedure MenuAction(Action: TTuneAction = taClose);
    procedure Activate;
    procedure Move(Code: Integer);
    procedure ScrollTick(Sender: TObject);
    procedure MouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure MouseMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure MouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure MouseLeave(Sender: TObject);
    procedure Wheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
    function Hit(X, Y: Single): Integer;
    procedure Drag(X: Single);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
  public
    constructor Create(Page: TTuneView);
    destructor Destroy; override;
    procedure Enter(Gamepad: Boolean);
    procedure Leave;
    procedure RowsChanged;
    procedure Follow(Index: Integer);
    procedure Tick;
    procedure Command(Code: Integer; Gamepad: Boolean);
    function KeyDown(Key: Word; KeyChar: WideChar): Boolean;
  end;

constructor TTunePicture.Create(Page: TTuneView);
begin
  inherited Create;
  V := Page;
  Host := Page.Owner as TLibraryView;
  Box := Page.PaintBoxPictureTune;
  Glyph := TPathData.Create;
  Scroll.Init(V, ScrollTick);
  Box.AutoCapture := True;
  Box.OnPaint := Paint;
  Box.OnMouseDown := MouseDown;
  Box.OnMouseMove := MouseMove;
  Box.OnMouseUp := MouseUp;
  Box.OnMouseLeave := MouseLeave;
  Box.OnMouseWheel := Wheel;
  LastTransport := tfPlay;
end;

destructor TTunePicture.Destroy;
begin
  Leave;
  Glyph.Free;
  Disc.Free;
  inherited;
end;

procedure TTunePicture.Enter(Gamepad: Boolean);
begin
  Pad := Gamepad;
  Row := 0;
  Focus := tfRows;
  Hover := -1;
  Pressed := -1;
  Full := False;
  Box.BringToFront;
end;

procedure TTunePicture.Leave;
begin
  Close(True);
  Hits := nil;
  Target := Default(TTuneTrack);
  for var I := Low(Art) to High(Art) do
  begin
    if Art[I].Owner <> nil then TBitmap.RemoveCallback(Art[I].Owner);
    Art[I].Owner.Free;
    Art[I].Brush.Free;
    Art[I] := Default(TTuneArt);
  end;
end;

procedure TTunePicture.Tick;
begin
  var NowTick := TThread.GetTickCount64;
  if (NowTick - LastTick >= 1000) or (V.FOpening <> nil) or (V.FImport <> nil) or
    (V.FExport <> nil) or ((V.FPlayer <> nil) and not V.PathPlay.Visible) then
  begin
    LastTick := NowTick;
    Box.Repaint;
  end;
end;

procedure TTunePicture.RowsChanged;
begin
  Scroll.Stop;
  Row := EnsureRange(Row, 0, Max(0, High(V.FRows)));
  Box.Repaint;
end;

procedure TTunePicture.Follow(Index: Integer);
begin
  if (Menus = nil) and (Editing = teNone) then Row := Index;
  Box.Repaint;
end;

function TTunePicture.Cover(const Track: TTuneTrack): TBrush;
begin
  Result := nil;
  if Track.Location = '' then Exit;
  Inc(ArtStamp);
  var Slot := 0;
  for var I := Low(Art) to High(Art) do
  begin
    if Art[I].Location = Track.Location then
    begin
      Art[I].Stamp := ArtStamp;
      Exit(Art[I].Brush);
    end;
    if Art[I].Stamp < Art[Slot].Stamp then Slot := I;
  end;
  // Each cache entry has a separate callback owner. A recycled slot must
  // never receive a completion from the previous file.
  var Item: ^TTuneArt;
  Item := @Art[Slot];
  if Item.Owner = nil then Item.Owner := TComponent.Create(nil)
  else TBitmap.RemoveCallback(Item.Owner);
  Item.Stamp := ArtStamp;
  Item.Location := Track.Location;
  if Item.Brush = nil then
  begin
    Item.Brush := TBrush.Create(TBrushKind.Bitmap, 0);
    Item.Brush.Bitmap.WrapMode := TWrapMode.TileStretch;
  end;
  Result := Item.Brush;
  Result.Bitmap.Bitmap.SetSize(0, 0);
  var FileName := V.CoverFile(Track);
  if FileName <> '' then
    Result.Bitmap.Bitmap.LoadFromFileAsync(Item.Owner, FileName, 384, 384,
      procedure(OK: Boolean)
      begin
        if OK then Box.Repaint;
      end, V.FStorage);
end;

function TTunePicture.ListName(Index: Integer): string;
begin
  case Index of
    TuneQueue: Result := Translate('Queue');
    TuneRecent: Result := V.ButtonRecent.Text;
    TuneFavorites: Result := V.ButtonFavorites.Text;
  else
    Result := V.FLibrary.Lists[Index].Name;
  end;
end;

function TTunePicture.TrackAtRow: TTuneTrack;
begin
  Result := Default(TTuneTrack);
  if Row < Length(V.FRows) then Result := V.CurrentList[V.FRows[Row].Index];
end;

function TTunePicture.FindTarget: Integer;
begin
  // Import and automatic playback can reorder the list while a dialog is open.
  for var I := 0 to High(V.FRows) do
    if ((V.FRows[I].Kind = TTuneRowKind.Group) = WholeFile) and
      V.CurrentList[V.FRows[I].Index].SameTrack(Target) then Exit(I);
  Result := -1;
end;

function TTunePicture.LikeCaption(const Track: TTuneTrack): string;
begin
  if V.FLibrary.Lists[TuneFavorites].FindTrack(Track) >= 0 then
    Result := Translate('Remove from favorites')
  else Result := Translate('Add to favorites');
end;

procedure TTunePicture.SetFull(Value: Boolean);
begin
  if Full = Value then Exit;
  if Value then PictureTransition(Box, ptEnter)
  else PictureTransition(Box, ptReturn);
  Full := Value;
end;

procedure TTunePicture.SwitchList(Index: Integer);
begin
  if (Menus = nil) and (Editing = teNone) and (Index <> V.FLibrary.Selected) then
    PictureTransition(Box, ptSection, Sign(Index-V.FLibrary.Selected));
  Close(True);
  Row := 0;
  Focus := tfRows;
  var Count := V.FLibrary.Lists.Count;
  V.SelectList((Index + Count) mod Count);
end;

procedure TTunePicture.Volume(Value: Integer);
begin
  V.TrackBarVolume.Value := EnsureRange(Value, 0, 100);
end;

procedure TTunePicture.Click(Button: TButton);
begin
  if Button.Enabled then V.ActionClick(Button);
  Box.Repaint;
end;

procedure TTunePicture.CaptureBackdrop;
begin
  if Menus = nil then PictureTransition(Box, ptOpen)
  else PictureTransition(Box, ptMenu);
  if (Menus = nil) and (Box.Width > 0) and (Box.Height > 0) then
  begin
    FreeAndNil(Backdrop);
    Backdrop := TBitmap.Create(320, EnsureRange(Round(320*Box.Height/Box.Width), 1, 768));
    PaintPictureBackdrop(Box, Backdrop);
    SoftenLibraryBackdrop(Backdrop);
  end;
end;

procedure TTunePicture.StartEdit(Kind: TTuneEdit; const Text: string);
begin
  Scroll.Stop;
  CaptureBackdrop;
  Editing := Kind;
  Keyboard.Init(Text);
  if Kind in [teRename,teDuration] then Keyboard.Selected := True;
  Hover := -1;
  Hits := nil;
end;

procedure TTunePicture.TypeCommand(Code: Integer);
begin
  case Keyboard.Command(Code) of
    3:
      begin
        if Menus = nil then PictureTransition(Box, ptClose)
        else PictureTransition(Box, ptMenu, -1);
        Editing := teNone;
        Hits := nil;
        if Menus = nil then FreeAndNil(Backdrop);
        Exit;
      end;
    2: ;
  else Exit;
  end;
  var Value := Keyboard.Text.Trim;
  case Editing of
    teSearch:
      begin
        Row := 0;
        V.EditSearch.Text := Value;
        Focus := tfRows;
      end;
    teCreate, teRename:
      begin
        if Value = '' then
        begin
          Keyboard.Error := Translate('Playlist name');
          Exit;
        end;
        for var List in V.FLibrary.Lists do
          if SameText(List.Name, Value) and ((Editing <> teRename) or (List <> V.CurrentList)) then
          begin
            Keyboard.Error := Translate('Playlist already exists');
            Exit;
          end;
        if Editing = teRename then
        begin
          V.CurrentList.Name := Value;
          V.RefreshLists;
          V.MarkDirty;
        end
        else
        begin
          var Index := V.FLibrary.AddPlaylist(Value);
          if Adding then V.FLibrary.Lists[Index].IncludeTrack(Target);
          SwitchList(Index);
        end;
      end;
    teDuration:
      begin
        var Seconds: Double;
        if not TryStrToFloat(Value, Seconds) or IsNan(Seconds) or IsInfinite(Seconds)
          or (Seconds <= 0) or (Seconds > 86400) then
        begin
          Keyboard.Error := Translate('Enter a duration between 0 and 86400 seconds');
          Exit;
        end;
        if V.ButtonExport.Enabled then
        begin
          V.EditDuration.Text := Value;
          Close(True);
          V.PickFiles(True);
        end;
      end;
  end;
  Close(True);
end;

procedure TTunePicture.Popup(const Title: string; const Subtitle: string; Choice: Integer);
begin
  Scroll.Stop;
  CaptureBackdrop;
  SetLength(Menus, Length(Menus)+1);
  Menus[High(Menus)].Title := Title;
  Menus[High(Menus)].Subtitle := Subtitle;
  Menus[High(Menus)].Choice := Choice;
  Hover := -1;
  Hits := nil;
end;

procedure TTunePicture.Add(Action: TTuneAction; const Text: string;
  Icon: FMX.Objects.TPath; Index: Integer; const Value: string);
begin
  var Item: TTuneItem;
  Item.Action := Action;
  Item.Caption := Text;
  Item.Glyph := Icon;
  Item.Index := Index;
  Item.Value := Value;
  var N := High(Menus);
  Menus[N].Items := Menus[N].Items + [Item];
end;

procedure TTunePicture.Close(All: Boolean);
begin
  if (Menus <> nil) or (Editing <> teNone) then
    if All or (Length(Menus) <= 1) then PictureTransition(Box, ptClose)
    else PictureTransition(Box, ptMenu, -1);
  Scroll.Stop;
  Editing := teNone;
  if All then Menus := nil
  else if Menus <> nil then SetLength(Menus, High(Menus));
  if Menus = nil then FreeAndNil(Backdrop);
  Hover := -1;
  Hits := nil;
end;

procedure TTunePicture.Options;
begin
  Popup('RetroTune');
  Add(taLists, Translate('My music'), V.PathQueue);
  Add(taNew, Translate('New playlist'), V.PathNew);
  if V.ButtonDelete.Enabled then
  begin
    Add(taRename, Translate('Rename playlist'), Host.PathPictureKeyboard);
    Add(taDelete, Translate('Delete playlist'), V.PathDelete);
  end;
  Add(taModes, Translate('Visualization'), V.PathArtwork, 0, V.ComboBoxVisualization.Items[Ord(V.FLibrary.Visualization)]);
  Add(taFull, Translate('Full screen'), Host.PathPictureFullscreen);
  if V.ButtonStop.Enabled then Add(taStop, Translate('Stop'), V.PathStop);
  if V.FPlayer <> nil then
  begin
    Add(taInfo, Translate('Track details'), Host.PathPictureInfo, 1);
    Add(taCurrent, Translate('Add current track to playlist'), V.PathAddCurrent);
    if V.ButtonExport.Enabled then Add(taExport, Translate('Export WAV'), V.PathExport);
  end;
  if V.FExport <> nil then Add(taCancelExport, Translate('Cancel')+' · WAV', Host.PathPictureClose);
  Add(taHelp, Translate('Controls'), Host.PathPictureKeyboard);
  Add(taSettings, Translate('Settings'), V.PathSettings);
end;

function TunePair(const A, B: string): string;
begin
  Result := A;
  if (A <> '') and (B <> '') then Result := Result + '  ·  ';
  Result := Result + B;
end;

procedure TTunePicture.Actions;
begin
  WholeFile := False;
  if Focus = tfRows then
  begin
    Target := TrackAtRow;
    if Target.Location <> '' then WholeFile := V.FRows[Row].Kind = TTuneRowKind.Group;
  end
  else Target := V.FTrack;
  if Target.Location = '' then
  begin
    Options;
    Exit;
  end;
  Popup(Target.Title, TunePair(Target.Artist, Target.Platform));
  Add(taPlay, Translate('Play from start'), V.PathPlay);
  Add(taInfo, Translate('Track details'), Host.PathPictureInfo);
  Add(taLike, LikeCaption(Target), V.PathLike);
  Add(taAdd, Translate('Add to playlist'), V.PathNew);
  if V.FLibrary.Lists[TuneQueue].FindTrack(Target) < 0 then
    Add(taInclude, Translate('Add to queue'), V.PathQueue, TuneQueue);
  if FindTarget >= 0 then Add(taRemove, Translate('Remove from list'), V.PathDelete);
end;

procedure TTunePicture.MenuAction(Action: TTuneAction);
var
  Item: TTuneItem;

  procedure Detail(const Name, Value: string);
  begin
    if Value <> '' then Add(taClose, Name, nil, 0, Value);
  end;

begin
  var N := High(Menus);
  if Action = taClose then Item := Menus[N].Items[Menus[N].Choice]
  else Item.Action := Action;
  case Item.Action of
    taClose: Close;
    taPlay:
      begin
        var I := FindTarget;
        Close(True);
        if I >= 0 then V.PlayRow(V.FRows[I].Index)
        else if Target.SameTrack(V.FTrack) then V.PlayTrack(Target);
      end;
    taInfo:
      begin
        if Item.Index = 1 then Target := V.FTrack;
        Popup(Translate('Track details'), Target.Title);
        Detail(V.LabelPlatformCaption.Text, Target.Platform);
        Detail(V.LabelGameCaption.Text, Target.Game);
        Detail(V.LabelArtistCaption.Text, Target.Artist);
        if Target.SameTrack(V.FTrack) then
        begin
          Detail(V.LabelYearCaption.Text, V.LabelYear.Hint);
          Detail(V.LabelChipsCaption.Text, V.LabelChips.Hint);
          Detail(V.LabelFormatCaption.Text, V.LabelFormat.Hint);
        end
        else Detail(V.LabelFormatCaption.Text, Target.Extension.ToUpper);
        Detail(V.LabelFileCaption.Text, Target.FileName);
        Detail(Translate('Time'), TimeText(Target.Seconds));
      end;
    taLike: begin V.ToggleFavorite(Target); Close(True); end;
    taAdd, taLists:
      begin
        if Item.Action = taAdd then Popup(Translate('Add to playlist'), Target.Title)
        else Popup(Translate('My music'), '', V.FLibrary.Selected);
        for var I := 0 to V.FLibrary.Lists.Count-1 do
        begin
          if (Item.Action = taAdd) and (I < FirstUserPlaylist) then Continue;
          var Icon := V.PathQueue;
          if I = TuneRecent then Icon := V.PathRecent;
          if I = TuneFavorites then Icon := V.PathFavorites;
          if Item.Action = taAdd then Add(taInclude, ListName(I), Icon, I)
          else Add(taSelect, ListName(I), Icon, I, V.FLibrary.Lists[I].Count.ToString);
        end;
        Add(taNew, Translate('New playlist'), V.PathNew, Ord(Item.Action = taAdd));
      end;
    taInclude:
      begin
        var List := V.FLibrary.Lists[Item.Index];
        List.IncludeTrack(Target);
        V.FLibrary.Changed(List);
        V.MarkDirty;
        V.RefreshTracks;
        Close(True);
      end;
    taRemove, taDelete:
      begin
        if Item.Action = taRemove then
        begin
          Popup(Translate('Remove from list')+'?', IfThen(WholeFile, Target.FileName, Target.Title), 1);
          Add(taConfirmRemove, Translate('Remove from list'), V.PathDelete);
        end
        else
        begin
          Popup(Format(Translate('Delete playlist "%s"?'), [V.CurrentList.Name]), '', 1);
          Add(taConfirmDelete, Translate('Delete playlist'), V.PathDelete);
        end;
        Add(taClose, Translate('Cancel'), V.PathBack);
      end;
    taConfirmRemove:
      begin
        var I := FindTarget;
        Close(True);
        if I >= 0 then V.RemoveRow(I);
      end;
    taConfirmDelete:
      begin
        Close(True);
        Row := 0;
        Focus := tfRows;
        V.DeleteList(V.FLibrary.Selected);
      end;
    taSelect: SwitchList(Item.Index);
    taNew: begin Adding := Item.Index = 1; StartEdit(teCreate, ''); end;
    taRename: StartEdit(teRename, V.CurrentList.Name);
    taModes:
      begin
        Popup(Translate('Visualization'), '', Ord(V.FLibrary.Visualization));
        for var I := 0 to V.ComboBoxVisualization.Count-1 do
          Add(taMode, V.ComboBoxVisualization.Items[I], V.PathArtwork, I);
      end;
    taMode: begin V.ComboBoxVisualization.ItemIndex := Item.Index; Close(True); end;
    taFull: begin Close(True); SetFull(True); end;
    taStop: begin Close(True); Click(V.ButtonStop); end;
    taCurrent: begin Close(True); Click(V.ButtonAddCurrent); end;
    taExport: StartEdit(teDuration, Ceil(LimitSeconds(V.FTrack.Seconds)).ToString);
    taCancelExport: begin Close(True); Click(V.ButtonCancel); end;
    taSettings: begin Close(True); Click(V.ButtonSettings); end;
    taExit: begin Close(True); Click(V.ButtonBack); end;
    taHelp:
      begin
        Popup(Translate('Controls'));
        Detail(Translate('Arrows'), Translate('Navigation'));
        Detail('A / Enter', Translate('Play'));
        Detail('B / Esc', Translate('Back'));
        Detail('X / Y', TunePair(Translate('Actions'), Translate('Favorites')));
        Detail('L1 R1 / Q E', Translate('Switch playlist'));
        Detail('L2 R2 / [ ]', TunePair(Translate('Previous track'), Translate('Next track')));
        Detail('R3 / '+Translate('Space'), Translate('Play / pause'));
        Detail('← →', Translate('Seek 5 seconds'));
        Detail('L3 / F', Translate('Full screen'));
        Detail('Select / F3', Translate('Search tracks'));
        Detail('− / +', Translate('Volume'));
        Detail('Start / F1', Translate('Controls'));
      end;
  end;
end;

procedure TTunePicture.Activate;
begin
  case Focus of
    tfBrand:
      begin
        Popup(Translate('Return to library')+'?', '', 1);
        Add(taExit, Translate('Return to library'), V.PathBack);
        Add(taClose, Translate('Cancel'), Host.PathPictureClose);
      end;
    tfVolume:
      begin
        Popup(Translate('Volume'), '← →');
        Menus[High(Menus)].VolumeSlider := True;
        Add(taClose, Translate('OK'), V.PathSpeaker);
      end;
    tfHelp: MenuAction(taHelp);
    tfArt: SetFull(True);
    tfSpectrum: MenuAction(taModes);
    tfShuffle: Click(V.ButtonShuffle);
    tfPrevious: Click(V.ButtonPrevious);
    tfPlay, tfSeek: Click(V.ButtonPlay);
    tfNext: Click(V.ButtonNext);
    tfRepeat: Click(V.ButtonRepeat);
    tfLists: MenuAction(taLists);
    tfSearch: StartEdit(teSearch, V.EditSearch.Text);
    tfFiles: Click(V.ButtonOpen);
    tfMore: Options;
    tfRows:
      if Length(V.FRows) = 0 then
      begin
        if V.EditSearch.Text <> '' then StartEdit(teSearch, V.EditSearch.Text)
        else Click(V.ButtonOpen);
      end
      else if V.FRows[Row].Kind = TTuneRowKind.Group then V.ToggleFile(TrackAtRow.Location)
      else if (V.FPlayer <> nil) and TrackAtRow.SameTrack(V.FTrack) then Click(V.ButtonPlay)
      else V.PlayRow(V.FRows[Row].Index);
  end;
end;

procedure TTunePicture.Move(Code: Integer);
begin
  var Delta := IfThen(Code in [0,10], -1, 1);
  case Focus of
    tfRows:
      case Code of
        0: Focus := LastTransport;
        1: if (Row < Length(V.FRows)) and (V.FRows[Row].Kind = TTuneRowKind.Group) then Activate;
        10: if Row > 0 then Dec(Row) else Focus := tfLists;
        11: if Row < High(V.FRows) then Inc(Row);
      end;
    tfLists..tfMore:
      case Code of
        0: if Focus > tfLists then Dec(Focus) else Focus := tfArt;
        1: if Focus < tfMore then Inc(Focus);
        10: if Portrait then Focus := tfPlay else Focus := tfVolume;
        11: Focus := tfRows;
      end;
    tfShuffle..tfRepeat:
      case Code of
        0: if Focus > tfShuffle then Dec(Focus);
        1: if Focus < tfRepeat then Inc(Focus) else begin LastTransport := Focus; Focus := tfRows; end;
        10: begin LastTransport := Focus; Focus := tfSeek; end;
        11: if Portrait then Focus := tfLists else Focus := tfHelp;
      end;
    tfSeek:
      case Code of
        0,1: if V.FPlayer <> nil then V.TrackBarPosition.Value := V.TrackBarPosition.Value + Delta*5;
        10: Focus := tfSpectrum;
        11: Focus := LastTransport;
      end;
    tfArt, tfSpectrum:
      case Code of
        0: Focus := tfArt;
        1: if Focus = tfArt then Focus := tfLists else Focus := tfRows;
        10: if Focus = tfArt then Focus := tfBrand else Focus := tfArt;
        11: if Focus = tfArt then Focus := tfSpectrum else Focus := tfSeek;
      end;
    tfBrand:
      if Code = 1 then Focus := tfVolume else if Code = 11 then Focus := tfArt;
    tfVolume:
      case Code of
        0,10: Focus := tfBrand;
        1,11: Focus := tfLists;
      end;
    tfHelp: if Code = 10 then Focus := tfRows else Focus := tfPlay;
  end;
end;

procedure TTunePicture.Command(Code: Integer; Gamepad: Boolean);
begin
  if (Code < 0) or V.FDialog then Exit;
  Pad := Gamepad;
  Hover := -1;
  Scroll.Stop;
  Box.Repaint;
  if Editing <> teNone then
  begin
    TypeCommand(Code);
    Exit;
  end;
  if Code <= 11 then PlayPictureCommand(Code);
  var N := High(Menus);
  if N >= 0 then
  begin
    if Menus[N].VolumeSlider and (Code in [0,1,10,11,16,17]) then
    begin
      Volume(V.FLibrary.Volume + IfThen(Code in [0,11,16],-4,4));
      Exit;
    end;
    case Code of
      0,10: if Menus[N].Choice > 0 then Dec(Menus[N].Choice);
      1,11: if Menus[N].Choice < High(Menus[N].Items) then Inc(Menus[N].Choice);
      2: MenuAction;
      3: Close;
    end;
    Exit;
  end;
  if (V.FReading <> nil) or (V.FReadError <> '') then
  begin
    if Code = 3 then Click(V.ButtonBack);
    Exit;
  end;
  case Code of
    3:
      if Full then SetFull(False)
      else if V.EditSearch.Text <> '' then V.EditSearch.Text := ''
      else if V.FLibrary.Selected <> TuneQueue then SwitchList(0)
      else if Focus <> tfRows then Focus := tfRows
      else begin Focus := tfBrand; Activate; Focus := tfRows; end;
    8: MenuAction(taHelp);
    12: Click(V.ButtonPrevious);
    13: Click(V.ButtonNext);
    14: SetFull(not Full);
    15: Click(V.ButtonPlay);
    16: Volume(V.FLibrary.Volume - 4);
    17: Volume(V.FLibrary.Volume + 4);
  else
    if Full then
      case Code of
        2: Click(V.ButtonPlay);
        4: MenuAction(taModes);
        5: V.ToggleFavorite(V.FTrack);
        0,6: Click(V.ButtonPrevious);
        1,7: Click(V.ButtonNext);
        10: Volume(V.FLibrary.Volume + 4);
        11: Volume(V.FLibrary.Volume - 4);
      end
    else
      case Code of
        0,1,10,11: Move(Code);
        2: Activate;
        4: Actions;
        5: if Focus = tfRows then V.ToggleFavorite(TrackAtRow) else V.ToggleFavorite(V.FTrack);
        6: SwitchList(V.FLibrary.Selected-1);
        7: SwitchList(V.FLibrary.Selected+1);
        9: StartEdit(teSearch, V.EditSearch.Text);
      end;
  end;
end;

function TTunePicture.KeyDown(Key: Word; KeyChar: WideChar): Boolean;
begin
  Result := True;
  Pad := False;
  if Editing <> teNone then
  begin
    var K := Keyboard.KeyCode(Key, KeyChar);
    if K >= 0 then TypeCommand(K);
    Box.Repaint;
    Exit;
  end;
  var Code := -1;
  case Key of
    vkLeft: Code := 0;
    vkRight: Code := 1;
    vkA, vkReturn: Code := 2;
    vkEscape, vkB, vkBack: Code := 3;
    vkX: Code := 4;
    vkY: Code := 5;
    vkQ, vkPrior: Code := 6;
    vkE, vkNext: Code := 7;
    vkF1: Code := 8;
    vkF3, vkF4, $BF: Code := 9;
    vkUp: Code := 10;
    vkDown: Code := 11;
    $DB: Code := 12;
    $DD: Code := 13;
    vkF: Code := 14;
    vkSpace: Code := 15;
    vkSubtract, $BD: Code := 16;
    vkAdd, $BB: Code := 17;
  else
    case KeyChar of
      '[': Code := 12;
      ']': Code := 13;
      '-': Code := 16;
      '+','=': Code := 17;
      '/': Code := 9;
    end;
  end;
  Result := Code >= 0;
  if Result then Command(Code, False);
end;

function TTunePicture.Hit(X,Y: Single): Integer;
begin
  for var I := High(Hits) downto 0 do
    if Hits[I].Bounds.Contains(PointF(X,Y)) then Exit(I);
  Result := -1;
end;

procedure TTunePicture.Drag(X: Single);
begin
  if (Pressed < 0) or (Pressed > High(Hits)) then Exit;
  case Hits[Pressed].Focus of
    tfVolume: Volume(Round(100*(X-VolumeRect.Left)/Max(1,VolumeRect.Width)));
    tfSeek: if V.FPlayer <> nil then
      V.TrackBarPosition.Value := V.TrackBarPosition.Max*EnsureRange((X-SeekRect.Left)/Max(1,SeekRect.Width),0.0,1.0);
  end;
end;

procedure TTunePicture.MouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Single);
begin
  if Button <> TMouseButton.mbLeft then Exit;
  Pressed := Hit(X,Y);
  if (Editing <> teNone) or (Full and (Menus = nil)) then
    Scroll.Layout(TRectF.Empty,TRectF.Empty,1,1,0,0,0,0,0);
  Scroll.Press(X,Y);
end;

procedure TTunePicture.ScrollTick(Sender: TObject);
begin
  if Menus <> nil then Scroll.Tick(Menus[High(Menus)].Choice, TextOffset)
  else Scroll.Tick(Row, TextOffset);
  Box.Repaint;
end;

procedure TTunePicture.MouseMove(Sender: TObject; Shift: TShiftState; X,Y: Single);
begin
  if Scroll.Active then
  begin
    if Menus <> nil then Scroll.Move(X,Y,Menus[High(Menus)].Choice,TextOffset)
    else Scroll.Move(X,Y,Row,TextOffset);
    if (Pressed >= 0) and (Pressed <= High(Hits)) and (Hits[Pressed].Focus = tfVolume)
      and ((Menus <> nil) or not Portrait) and (X >= VolumeRect.Left) and (X <= VolumeRect.Right) then Drag(X);
    Box.Repaint;
    Exit;
  end;
  var I := Hit(X,Y);
  if Hover <> I then
  begin
    Hover := I;
    Box.Repaint;
  end;
end;

procedure TTunePicture.MouseLeave(Sender: TObject);
begin
  Hover := -1;
  Box.Repaint;
end;

procedure TTunePicture.MouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Single);
begin
  if Button <> TMouseButton.mbLeft then Exit;
  var Scrolled := Scroll.Release(Host.PictureMotion);
  var I := Pressed;
  Pressed := -1;
  if (I < 0) or (I > High(Hits)) then Exit;
  var H := Hits[I];
  if (H.Focus = tfVolume) and (Menus = nil) and
    (Portrait or (X < VolumeRect.Left) or (X > VolumeRect.Right)) then
  begin
    Focus := tfVolume;
    Command(2, Pad);
    Exit;
  end;
  if H.Focus in [tfSeek,tfVolume] then
  begin
    Pressed := I;
    Drag(X);
    Pressed := -1;
    Box.Repaint;
    Exit;
  end;
  if Scrolled or (I <> Hit(X,Y)) then Exit;
  case H.Focus of
    tfItem: begin Menus[High(Menus)].Choice := H.Index; Command(2, Pad); end;
    tfKey: begin Keyboard.PointAt(H.Index); TypeCommand(2); end;
    tfListLeft: Command(6, Pad);
    tfListRight: Command(7, Pad);
    tfBack: Command(3, Pad);
    tfVisuals: Command(4, Pad);
    tfNone: Command(H.Index, Pad);
  else
    if Full then
    begin
      case H.Focus of
        tfPrevious: Command(12, Pad);
        tfNext: Command(13, Pad);
        tfPlay: Command(15, Pad);
      end;
    end
    else
    begin
      Focus := H.Focus;
      if Focus = tfRows then Row := H.Index;
      Command(2, Pad);
    end;
  end;
  Box.Repaint;
end;

procedure TTunePicture.Wheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  Handled := True;
  if Editing <> teNone then Exit;
  if (Menus = nil) and not Full then Focus := tfRows;
  Command(IfThen(WheelDelta > 0,10,11), Pad);
end;

function TuneTime(Seconds: Double): string;
begin
  Result := TimeText(Seconds);
  if Result.StartsWith('0') then Delete(Result,1,1);
end;

function TuneColor(A,B: TAlphaColor; Mix: Single): TAlphaColor;
begin
  Result := A;
  for var I := 0 to 3 do
    PByte(@Result)[I] := Round(PByte(@A)[I]*(1-Mix)+PByte(@B)[I]*Mix);
end;

function TuneSpectrumColor(T: Single): TAlphaColor;
const
  Stops: array[0..4] of TAlphaColor = ($FF68EEFF,$FF7AA6FF,$FFBC88FF,$FFFF94D5,$FFFFBB72);
begin
  var I := EnsureRange(Trunc(T*4),0,3);
  Result := TuneColor(Stops[I], Stops[I+1], T*4-I);
end;

function TuneVinyl: TBitmap;
begin
  Result := TBitmap.Create(512,512);
  var Data: TBitmapData;
  if not Result.Map(TMapAccess.Write,Data) then Exit;
  try
    for var Y := 0 to 511 do
      for var X := 0 to 511 do
      begin
        var R := Hypot(X-255.5,Y-255.5);
        var Color: TAlphaColor := 0;
        if R < 254 then
        begin
          var Shine := Power(Abs((X-255.5-(Y-255.5)*0.45)/Max(1,R)*0.91),12);
          var Groove := 0.14+0.33*Shine+0.14*Cos(R*1.02);
          Color := TuneColor($FF030416,$FF756482,Groove);
          if R > 250 then Color := $FF59536C
          else if R < 87 then Color := TuneColor($FF763579,$FFFF9562,Y/512)
          else if R < 93 then Color := $FF0A0915;
        end;
        Data.SetPixel(X,Y,Color);
      end;
  finally
    Result.Unmap(Data);
  end;
end;

procedure TTunePicture.Paint(Sender: TObject; Canvas: TCanvas);
const
  White = $FFF7F8FF;
  Soft = $FFC3C7DB;
  Ice = $FF98F5FF;
  Pink = $FFFF95AD;
  Dark = $FF101425;
  Radius = 0.9;
var
  W,H,U,Edge,Top,Bottom,Split,QueueLeft: Single;
  Playing: Boolean;
  Current: TTuneTrack;
  HitCount: Integer;

  function Rect(X,Y,Width,Height: Single): TRectF;
  begin
    Result := RectF(X,Y,X+Width,Y+Height);
  end;

  function Square(X,Y,D: Single): TRectF;
  begin
    Result := Rect(X-D/2,Y-D/2,D,D);
  end;

  procedure Surface(R: TRectF; Rad: Single; Color: TAlphaColor; Stroke: Single = 0);
  begin
    if Stroke > 0 then
    begin
      Canvas.Stroke.Color := Color;
      Canvas.Stroke.Thickness := Stroke;
      Canvas.DrawRect(R,Rad,Rad,AllCorners,1);
    end
    else
    begin
      Canvas.Fill.Color := Color;
      Canvas.FillRect(R,Rad,Rad,AllCorners,1);
    end;
  end;

  procedure Fade(R: TRectF; A,B: TAlphaColor; Vertical: Boolean; Rad: Single = 0);
  begin
    Canvas.Fill.Kind := TBrushKind.Gradient;
    Canvas.Fill.Gradient.Color := A;
    Canvas.Fill.Gradient.Color1 := B;
    Canvas.Fill.Gradient.StopPosition.Point := PointF(Ord(not Vertical),Ord(Vertical));
    Canvas.FillRect(R,Rad,Rad,AllCorners,1);
    Canvas.Fill.Kind := TBrushKind.Solid;
  end;

  procedure LabelText(R: TRectF; const S: string; Size: Single; Color: TAlphaColor = White;
    Align: TTextAlign = TTextAlign.Center; Bold: Boolean = True);
  begin
    if S.IsEmpty or (R.Width <= 0) then Exit;
    Canvas.Font.Size := Size*U;
    if Bold then Canvas.Font.Style := [TFontStyle.fsBold] else Canvas.Font.Style := [];
    Canvas.Fill.Color := Color;
    var Text := S;
    var Width := Canvas.TextWidth(Text);
    if Width > R.Width then
    begin
      Canvas.Font.Size := Max(0.82*Size*U, Size*U*R.Width/Width);
      if Canvas.TextWidth(Text) > R.Width then
      begin
        var L := 0;
        var N := Length(Text);
        while L < N do
        begin
          var M := (L+N+1) div 2;
          if Canvas.TextWidth(Copy(Text,1,M)+'…') <= R.Width then L := M else N := M-1;
        end;
        Text := Copy(Text,1,L)+'…';
      end;
    end;
    Canvas.FillText(R,Text,False,1,[],Align,TTextAlign.Center);
  end;

  procedure Icon(Path: FMX.Objects.TPath; R: TRectF; Color: TAlphaColor = White);
  begin
    if Path = nil then Exit;
    Glyph.Assign(Path.Data);
    Glyph.FitToRect(R);
    Canvas.Fill.Color := Color;
    Canvas.FillPath(Glyph,1);
  end;

  procedure Button(K: TTuneFocus; R: TRectF; Rad: Single; Index: Integer = 0);
  begin
    if HitCount >= Length(Hits) then SetLength(Hits,HitCount+24);
    Hits[HitCount].Bounds := R;
    Hits[HitCount].Focus := K;
    Hits[HitCount].Index := Index;
    if HitCount = Hover then
      if K in [tfNone,tfHelp] then Surface(R,Rad,$20FFFFFF)
      else Surface(R,Rad,$19FFFFFF);
    Inc(HitCount);
    var Active := not Full and (K = Focus) and ((K <> tfRows) or (Index = Row));
    if K = tfItem then Active := Index = Menus[High(Menus)].Choice;
    if Active then
    begin
      R := PictureFocus(Box, R);
      R.Inflate(U*0.29,U*0.29);
      Surface(R,Rad+U*0.29,$1469EBFF,U*0.43);
      Surface(R,Rad+U*0.29,$FFEEFCFF,Max(1.3,U*0.12));
    end;
  end;

  procedure Artwork(const Track: TTuneTrack; R: TRectF; Rad: Single);
  begin
    var Brush := Cover(Track);
    if (Brush <> nil) and not Brush.Bitmap.Bitmap.IsEmpty then
      Canvas.FillRect(R,Rad,Rad,AllCorners,1,Brush)
    else
    begin
      Fade(R,$FF514975,$FF192F51,True,Rad);
      Icon(V.PathArtwork,Square(R.CenterPoint.X,R.CenterPoint.Y,R.Width*0.5),Ice);
    end;
    Surface(R,Rad,$33FFFFFF,1);
  end;

  procedure Hint(X,Y,Width: Single; Code: Integer; const Text: string);
  const
    Keys: array[2..5] of string = ('A','B','X','Y');
    Colors: array[2..5] of TAlphaColor = ($FFB3F4DB,$FFFFADB6,$FF9CDAFA,$FFFFDA8B);
  begin
    Canvas.Font.Size := 0.88*U;
    Canvas.Font.Style := [TFontStyle.fsBold];
    var Content := Min(Width-0.5*U,Ceil(Canvas.TextWidth(Text))+1.98*U);
    var R := Square(X+0.64*U,Y,1.28*U);
    Canvas.Fill.Color := Colors[Code];
    Canvas.FillEllipse(R,1);
    LabelText(R,Keys[Code],0.84,$FF141729);
    var CaptionRect := Rect(X+1.84*U,Y-U,Content-1.84*U,2*U);
    Canvas.Font.Size := 0.74*U;
    if Portrait and (Canvas.TextWidth(Text) > CaptionRect.Width) then
    begin
      Canvas.Fill.Color := White;
      Canvas.FillText(CaptionRect,Text,True,1,[],TTextAlign.Leading,TTextAlign.Center);
    end
    else
      LabelText(CaptionRect,Text,0.88,White,TTextAlign.Leading);
    Button(tfNone,Rect(X-0.3*U,Y-U,Content+0.5*U,2*U),U,Code);
  end;

  procedure Background;
  begin
    var Sky := Host.PictureSky(0);
    var Saved := Canvas.SaveState;
    try
      Canvas.SetMatrix(TMatrix.CreateScaling(-1,1)*TMatrix.CreateTranslation(W,0)*Canvas.Matrix);
      Canvas.DrawBitmap(Sky,Sky.BoundsF,Rect(0,0,W,H),0.86);
    finally
      Canvas.RestoreState(Saved);
    end;
    Fade(Rect(0,0,W,H*0.36),$DC070A19,$2A100B21,True);
    Fade(Rect(0,H*0.36,W,H*0.4),$2A100B21,$E5090C1B,True);
    Fade(Rect(0,H*0.76,W,H*0.24),$E5090C1B,$FF080B19,True);
    Fade(Rect(0,0,W*0.32,H),$42090B1B,$800D0E21,False);
    Fade(Rect(W*0.32,0,W*0.21,H),$800D0E21,$EA0B0D1E,False);
    Fade(Rect(W*0.53,0,W*0.47,H),$EA0B0D1E,$F2090B1A,False);
  end;

  procedure Header;
  begin
    var Y := H*0.056;
    if Portrait then Y := U*2.7;
    var Brand := Host.ImagePictureBrand.Bitmap;
    Canvas.DrawBitmap(Brand,Brand.BoundsF,Square(Edge+U,Y,2*U),1);
    LabelText(Rect(Edge+2.55*U,Y-U,5.55*U,2*U),'RetroMul',1.25,White,TTextAlign.Leading);
    Surface(Rect(Edge+8.76*U,Y-0.67*U,1,1.34*U),0,$42FFFFFF);
    LabelText(Rect(Edge+9.9*U,Y-U,5.4*U,2*U),'RetroTune',1.07,White,TTextAlign.Leading);
    Button(tfBrand,Rect(Edge-0.3*U,Y-1.21*U,15.9*U,2.42*U),U);
    var X := W-Edge;
    LabelText(Rect(X-3.5*U,Y-U,3.5*U,2*U),FormatDateTime('hh:nn',Now),1.09,White,TTextAlign.Trailing,False);
    X := X-4.1*U;
    if not Portrait then
    begin
      X := X-7.6*U;
      if Pad then Icon(V.PathPictureGamepad,Square(X+1.8*U,Y,1.08*U),Soft)
      else Icon(Host.PathPictureKeyboard,Square(X+1.8*U,Y,1.08*U),Soft);
      LabelText(Rect(X+3.1*U,Y-U,4.7*U,2*U),IfThen(Pad,Translate('Gamepad'),Translate('Keyboard')),
        0.87,Soft,TTextAlign.Leading,False);
      Surface(Rect(X,Y-0.67*U,1,1.34*U),0,$42FFFFFF);
      X := X-1.3*U;
    end;
    LabelText(Rect(X-2.4*U,Y-U,2.4*U,2*U),V.LabelVolume.Text,0.86,Soft,TTextAlign.Trailing);
    X := X-2.8*U;
    if not Portrait then
    begin
      X := X-4.7*U;
      VolumeRect := Rect(X,Y-0.11*U,4.7*U,0.22*U);
      Surface(VolumeRect,0.11*U,$40FFFFFF);
      Surface(Rect(X,VolumeRect.Top,VolumeRect.Width*V.FLibrary.Volume/100,VolumeRect.Height),0.11*U,$FFE2E8FA);
    end
    else VolumeRect := Rect(X-1.6*U,Y-U,4.4*U,U*2);
    Icon(V.PathSpeaker,Square(X-1.25*U,Y,U),Soft);
    Button(tfVolume,Rect(X-2.2*U,Y-U,VolumeRect.Width+IfThen(Portrait,1.0,5.4)*U,2*U),0.7*U);

    // Background jobs must not change row positions or the active scroll gesture.
    var Status := V.LabelHeader.Text;
    if Status = 'RetroTune' then Status := '';
    if V.FExport <> nil then Status := TunePair(Status,V.LabelDuration.Text);
    if Status <> '' then
      if Portrait then
        LabelText(Rect(Edge,Y+1.85*U,W-2*Edge,1.4*U),Status,0.91,Ice)
      else
        LabelText(RectF(Edge+16.6*U,Y-U,X-3.2*U,Y+U),Status,0.91,Ice,TTextAlign.Leading);
  end;

  procedure Transport(CX,CY,Scale: Single; Mini: Boolean);
  const
    Offsets: array[tfShuffle..tfRepeat] of Single = (-8.05,-4.25,0,4.25,8.05);
  begin
    for var K := tfShuffle to tfRepeat do
    begin
      if Mini and (K in [tfShuffle,tfRepeat]) then Continue;
      var X := CX+Offsets[K]*Scale;
      var R := Square(X,CY,Scale*2.9);
      var Color: TAlphaColor := White;
      var Path: FMX.Objects.TPath := nil;
      case K of
        tfShuffle: begin Path := V.PathShuffle; if V.FLibrary.Shuffle then Color := Ice else Color := Soft; end;
        tfPrevious: Path := V.PathPrevious;
        tfPlay:
          begin
            if Playing then Path := V.PathPause else Path := V.PathPlay;
            if not Mini then
            begin
              Color := Dark;
              R := Square(X,CY,Scale*3.76);
              Surface(R,R.Width/2,$FFEFFAFF);
            end;
          end;
        tfNext: Path := V.PathNext;
        tfRepeat:
          begin
            if V.PathRepeatOne.Visible then Path := V.PathRepeatOne else Path := V.PathRepeat;
            if V.FLibrary.RepeatMode <> TTuneRepeat.Off then Color := Ice else Color := Soft;
          end;
      end;
      if Mini then Surface(R,R.Width/2,$19FFFFFF);
      Button(K,R,R.Width/2);
      Icon(Path,Square(X,CY,IfThen(K=tfPlay,1.38,1.12)*Scale),Color);
    end;
  end;

  procedure Spectrum(R: TRectF);
  begin
    var Mode := V.FLibrary.Visualization;
    if Mode in [TTuneVisualization.Bars, TTuneVisualization.Peaks, TTuneVisualization.Mirrored,
      TTuneVisualization.LED, TTuneVisualization.StereoBars, TTuneVisualization.Meters] then
    begin
      var Count := IfThen(Full,128,82);
      var Pitch := R.Width/Count;
      var BW := Pitch*0.68;
      for var I := 0 to Count-1 do
      begin
        var T := I/(Count-1);
        var X := R.Left+(I+0.16)*Pitch;
        var Color := TuneSpectrumColor(T);
        if Mode = TTuneVisualization.Meters then
        begin
          for var Channel := 0 to 1 do
          begin
            var Y := R.Top+R.Height*(0.12+0.45*Channel);
            var RMS := V.FStereoLevels.RMS[Channel];
            var Peak := V.FStereoLevels.Peak[Channel];
            if (T < (20*Log10(Max(RMS,0.000001))+60)/60) or
              (Abs(T-(20*Log10(Max(Peak,0.000001))+60)/60)<0.5/Count) then
              Surface(Rect(X,Y,BW,R.Height*0.31),0,Color);
          end;
          Continue;
        end;
        var Sample := T*High(V.FBands);
        var J := Trunc(Sample);
        var Level := V.FBands[J]+(Sample-J)*(V.FBands[Min(J+1,High(V.FBands))]-V.FBands[J]);
        if Mode = TTuneVisualization.StereoBars then
          Level := V.FStereoBands[Ord(T>=0.5)][Round(Abs(2*T-1)*High(V.FBands))];
        var Size := Max(BW,Level*(R.Height-Pitch));
        var Y := R.Bottom-Size;
        if Mode = TTuneVisualization.Mirrored then Y := R.CenterPoint.Y-Size/2;
        if Mode = TTuneVisualization.LED then
        begin
          for var Segment := 0 to Min(11,Floor(Level*12)) do
            Surface(Rect(X,R.Bottom-R.Height*(Segment/12+1/16),BW,R.Height/17),0,Color);
        end
        else
          Surface(Rect(X,Y,BW,Size),BW/2,Color);
        if (Mode = TTuneVisualization.Peaks) and (V.FPeaks[J] > 0) then
          Surface(Rect(X,R.Bottom-Max(Size,V.FPeaks[J]*R.Height)-1,BW,2),0,Color);
      end;
    end
    else if Mode in [TTuneVisualization.Curve, TTuneVisualization.StereoCurves] then
    begin
      var Channels := IfThen(Mode = TTuneVisualization.Curve,1,2);
      var Points := Min(AudioFFTSize,Max(2,Ceil(R.Width)));
      Canvas.Stroke.Thickness := Max(1.0,R.Width/550);
      for var Channel := 0 to Channels-1 do
      begin
        var Previous := PointF(R.Left,R.CenterPoint.Y);
        for var I := 0 to Points-1 do
        begin
          var T := I/(Points-1);
          var J := Round(T*(AudioFFTSize-1));
          var Level := V.FStereoPCM.Left[J];
          if Channel=1 then Level := V.FStereoPCM.Right[J];
          var P := PointF(R.Left+R.Width*T,R.Top+(Channel+0.5-0.44*EnsureRange(Level,-1.0,1.0))*R.Height/Channels);
          Canvas.Stroke.Color := TuneSpectrumColor(T);
          if I > 0 then Canvas.DrawLine(Previous,P,1);
          Previous := P;
        end;
      end;
    end
    else if Mode = TTuneVisualization.Radial then
    begin
      var D := Min(R.Width,R.Height);
      var Center := R.CenterPoint;
      var Count := IfThen(Full,144,48);
      Canvas.Stroke.Thickness := Max(1.0,D*0.009);
      for var I := 0 to Count-1 do
      begin
        var T := I/Count;
        var A := T*2*Pi;
        var P := PointF(Cos(A)*D,Sin(A)*D);
        var Level := V.FBands[Round(T*High(V.FBands))];
        Canvas.Stroke.Color := TuneSpectrumColor(T);
        Canvas.DrawLine(Center+P*0.235,Center+P*(0.255+0.235*Level),1);
      end;
      if Full then Artwork(Current,Square(Center.X,Center.Y,D*0.39),D*0.195);
    end
    else
    begin
      var Saved := Canvas.SaveState;
      try
        Canvas.IntersectClipRect(R);
        Canvas.SetMatrix(TMatrix.CreateTranslation(R.Left,R.Top)*Canvas.Matrix);
        V.DrawSpectrum(Canvas,R.Width,R.Height);
      finally
        Canvas.RestoreState(Saved);
      end;
    end;
  end;

  procedure Deck;
  begin
    var CX := (Edge+Split)/2;
    var D := Min((Bottom-Top)*0.48,(Split-Edge)/1.44);
    var X := CX-D*0.692;
    var Y := Top;
    var L := Edge+1.23*U;
    var Right := Split-1.23*U;
    var CtrlY := Bottom-2.2*U;
    if Portrait then
    begin
      D := Min(W*0.248,H*0.148);
      X := Edge;
      Y := Top+1.5*U;
      L := Edge+D*1.56;
      Right := W-Edge;
      CtrlY := Top+D+8.2*U;
    end;
    var R := Rect(X,Y,D,D);
    if Disc = nil then Disc := TuneVinyl;
    Canvas.DrawBitmap(Disc,Disc.BoundsF,Square(X+D*0.909,Y+D/2,D*0.95),1);
    Artwork(Current,R,0.8*U);
    Button(tfArt,R,0.8*U);
    var Title := Current.Title;
    if Title = '' then Title := Translate('Open files');
    var Artist := TunePair(Current.Artist,Current.Game);
    if Artist = '' then Artist := Current.Platform;
    if Portrait then
    begin
      LabelText(Rect(L,Top,Right-L,U*2.15),Title,1.56,White,TTextAlign.Leading);
      LabelText(Rect(L,Top+2.25*U,Right-L,U*1.35),Artist,1.0,Soft,TTextAlign.Leading,False);
      R := Rect(L,Top+4.4*U,Right-L,D-3.1*U);
    end
    else
    begin
      LabelText(Rect(Edge,Y+D+U*1.0,Split-Edge,U*2.6),Title,2.06);
      LabelText(Rect(Edge,Y+D+U*3.75,Split-Edge,U*1.5),Artist,1.05,Soft,TTextAlign.Center,False);
      R := RectF(L,CtrlY-7.75*U,Right,CtrlY-4.65*U);
    end;
    Spectrum(R);
    Button(tfSpectrum,R,0.35*U);
    Y := CtrlY-3.88*U;
    if Portrait then Y := CtrlY-5.8*U;
    SeekRect := Rect(L,Y-0.11*U,Right-L,U*0.22);
    Surface(SeekRect,0.11*U,$3FFFFFFF);
    var Pos := 0.0;
    var Duration := Current.Seconds;
    if V.FPlayer <> nil then
    begin
      Pos := V.TrackBarPosition.Value;
      Duration := V.TrackBarPosition.Max;
    end;
    var EndX := L+(Right-L)*Pos/Max(1.0,Duration);
    Surface(Rect(L,SeekRect.Top,EndX-L,SeekRect.Height),0.11*U,Ice);
    Surface(Square(EndX,Y,U*0.68),0.34*U,Ice);
    Button(tfSeek,Rect(L,Y-0.53*U,Right-L,1.06*U),0.53*U);
    R := Rect(L,Y+0.48*U,Right-L,1.13*U);
    LabelText(R,TuneTime(Pos),0.8,Soft,TTextAlign.Leading);
    LabelText(R,TuneTime(Duration),0.8,Soft,TTextAlign.Trailing);
    Transport(CX,CtrlY,U,False);
  end;

  procedure Queue;
  begin
    var L := QueueLeft;
    var Right := W-Edge;
    var Width := Right-L;
    var Y := Top+1.3*U;
    if Portrait then Y := Top+Min(W*0.248,H*0.148)+14.4*U;
    var R := Rect(L,Y-0.66*U,1.81*U,1.32*U);
    for var K := tfListLeft to tfListRight do
    begin
      Surface(R,0.36*U,$66FFFFFF,1);
      LabelText(R,IfThen(K=tfListLeft,'L1','R1'),0.78);
      Button(K,R,0.36*U);
      if K = tfListRight then Break;
      var Title := ListName(V.FLibrary.Selected);
      Canvas.Font.Style := [TFontStyle.fsBold];
      Canvas.Font.Size := 1.49*U;
      var TW := Min(Width-15*U,Canvas.TextWidth(Title)+0.25*U);
      R := Rect(R.Right+0.82*U,Y-1.15*U,TW+1.6*U,2.3*U);
      LabelText(Rect(R.Left,R.Top,TW,R.Height),Title,1.49,White,TTextAlign.Leading);
      Icon(V.PathChevronDown,Square(R.Right-0.65*U,Y+0.12*U,0.72*U),Soft);
      Button(tfLists,R,0.5*U);
      R := Rect(R.Right+0.66*U,Y-0.66*U,1.81*U,1.32*U);
    end;
    for var K := tfSearch to tfMore do
    begin
      var X := Right-(1.14+(Ord(tfMore)-Ord(K))*2.96)*U;
      R := Square(X,Y,2.3*U);
      Surface(R,1.15*U,$10FFFFFF);
      Surface(R,1.15*U,$18FFFFFF,1);
      Button(K,R,1.15*U);
      case K of
        tfSearch: Icon(Host.PathPictureSearch,Square(X,Y,1.03*U),IfThen(V.EditSearch.Text='',White,Ice));
        tfFiles: Icon(V.PathOpen,Square(X,Y,1.07*U));
        tfMore: for var J := -1 to 1 do Surface(Square(X+0.33*U*J,Y,0.18*U),0.09*U,White);
      end;
    end;
    var Query := V.EditSearch.Text;
    var Start := Y+2.42*U;
    if Query <> '' then
    begin
      LabelText(Rect(L,Y+1.45*U,Width,1.2*U),Query,0.91,Ice,TTextAlign.Leading);
      Start := Start+0.9*U;
    end;
    var Count := Length(V.FRows);
    var Shown := IfThen(Portrait,4,6);
    var Gap := 0.56*U;
    var Pitch := (Bottom-Start+Gap)/Shown;
    var First := EnsureRange(Row-Shown div 2,0,Max(0,Count-Shown));
    var Rows := RectF(L,Start,Right,Bottom);
    if Count = 0 then
    begin
      R := Rect(L,Start,Width,Pitch-Gap);
      Surface(R,U*Radius,$FF20243B);
      LabelText(R,V.LabelEmpty.Text,1.0,Soft);
      Button(tfRows,R,Radius*U);
    end;
    Scroll.Layout(Rows,TRectF.Empty,Pitch,U,Count,Shown,First,Shown div 2,0);
    var Shift := Scroll.RowFraction;
    var Saved := Canvas.SaveState;
    try
      var Clip := Rows;
      Clip.Inflate(U*0.48,U*0.48);
      Canvas.IntersectClipRect(Clip);
      for var I := Max(0,First-Ord(Shift<0)) to Min(Count-1,First+Shown-1+Ord(Shift>0)) do
      begin
        var Entry := V.FRows[I];
        var Track := V.CurrentList[Entry.Index];
        var Group := Entry.Kind = TTuneRowKind.Group;
        var Active := not Group and Current.SameTrack(Track);
        R := Rect(L,Start+(I-First-Shift)*Pitch,Width,Pitch-Gap);
        Y := R.CenterPoint.Y;
        var Color: TAlphaColor := White;
        if Active then
        begin
          Fade(R,$FF1E424F,$FF223147,False,U*Radius);
          Color := Ice;
        end
        else if (Focus=tfRows) and (I=Row) then Surface(R,U*Radius,$FF30354D)
        else if Odd(I) then Surface(R,U*Radius,$FF1E2237)
        else Surface(R,U*Radius,$FF1A1E33);
        Surface(R,U*Radius,$16FFFFFF,1);
        Button(tfRows,R,U*Radius,I);
        var X := L+1.5*U;
        if Group then
        begin
          if Entry.Expanded then Icon(V.PathChevronDown,Square(X,Y,U))
          else Icon(V.PathChevronRight,Square(X,Y,U));
        end
        else if Active then
          for var J := 0 to 3 do
          begin
            var Size := (0.5+0.45*Ord(Odd(J)))*U;
            if Playing then Size := U*(0.3+0.8*V.FBands[J*3]);
            Surface(Rect(X+(J-1.8)*0.26*U,Y-Size/2,0.16*U,Size),0.08*U,Ice);
          end
        else LabelText(Rect(L,Y-U,3*U,2*U),Format('%.2d',[I+1]),0.87,$FFA5ADC8,TTextAlign.Center,False);
        var D := Min(R.Height*0.72,Width*0.178);
        X := L+3.06*U;
        if Entry.Kind = TTuneRowKind.Child then X := X+U;
        Artwork(Track,Square(X+D/2,Y,D),Min(D*0.18,0.5*U));
        X := X+D+0.9*U;
        var Title := Track.Title;
        var Sub := TunePair(Track.Game,Track.Platform);
        if Sub = '' then Sub := TunePair(Track.Artist,Track.Extension.ToUpper);
        var Time := TuneTime(Track.Seconds);
        if Group then
        begin
          Title := Track.FileName;
          Time := '×'+Entry.TrackCount.ToString;
        end;
        LabelText(Rect(X,Y-1.28*U,Right-X-5.8*U,U*1.37),Title,1.0,Color,TTextAlign.Leading);
        LabelText(Rect(X,Y+0.14*U,Right-X-5.8*U,U*1.2),Sub,0.86,Soft,TTextAlign.Leading,False);
        if not Group and (V.FLibrary.Lists[TuneFavorites].FindTrack(Track) >= 0) then
          Icon(V.PathLiked,Square(Right-4.72*U,Y,0.85*U),Pink);
        if not Active then Color := Soft;
        LabelText(Rect(Right-3.95*U,Y-U,2.8*U,2*U),Time,0.83,Color,TTextAlign.Trailing,False);
      end;
    finally
      Canvas.RestoreState(Saved);
    end;
    if Count > Shown then
    begin
      Surface(Rect(Right+0.77*U,Start,0.15*U,Rows.Height),0.07*U,$26FFFFFF);
      Surface(Rect(Right+0.77*U,Start+Rows.Height*(First+Shift)/Count,0.15*U,
        Rows.Height*Shown/Count),0.07*U,$FFA5ADC8);
    end;
  end;

  procedure Footer;
  begin
    var Y := H*0.953;
    if Portrait then Y := H-2.4*U;
    Surface(Rect(Edge,(Bottom+Y)*0.5-0.25*U,W-2*Edge,1),0,$2BFFFFFF);
    var X := Edge+0.15*U;
    var Action := Translate('Select');
    var Track := V.FTrack;
    if Focus = tfRows then
    begin
      Track := TrackAtRow;
      if Track.Location = '' then Action := Translate('Open files')
      else if V.FRows[Row].Kind <> TTuneRowKind.Group then
      begin
        Action := Translate('Play');
        if Playing and Track.SameTrack(V.FTrack) then Action := Translate('Pause');
      end;
    end;
    if Focus = tfPlay then Action := Translate('Play / pause');
    if Focus = tfRepeat then Action := V.ButtonRepeat.Hint;
    if Focus = tfShuffle then Action := V.ButtonShuffle.Hint;
    if Focus = tfArt then Action := Translate('Full screen');
    if Focus = tfSpectrum then Action := Translate('Visualization');
    if Focus = tfSeek then Action := Translate('Seek 5 seconds');
    if Focus = tfVolume then Action := Translate('Volume');
    var Step := IfThen(Portrait,5.75,6.55)*U;
    if not Portrait then Step := Min(16*U,Max(Step,(Length(Action)*0.49+3)*U));
    Hint(X,Y,Step,2,Action);
    X := X+Step;
    Step := IfThen(Portrait,5.25,6.1)*U;
    Hint(X,Y,Step,3,Translate('Back'));
    X := X+Step;
    Step := IfThen(Portrait,6.7,7.56)*U;
    Hint(X,Y,Step,4,Translate('Actions'));
    X := X+Step;
    if Track.Location <> '' then Hint(X,Y,Min(W-Edge-X-1.64*U,15*U),5,LikeCaption(Track));
    X := W-Edge-IfThen(Pad,10.1,8.0)*U;
    if Portrait then X := W-Edge-1.6*U;
    Button(tfHelp,Rect(X-0.3*U,Y-U,W-Edge-X+0.6*U,U*2),0.7*U);
    Icon(Host.PathPictureKeyboard,Square(X+0.51*U,Y,0.94*U),Soft);
    if not Portrait then LabelText(Rect(X+1.5*U,Y-U,W-Edge-X-1.5*U,2*U),
      TunePair(Translate('Controls'),IfThen(Pad,'Start','F1')),0.82,Soft,TTextAlign.Leading);
  end;

  procedure Theatre;
  begin
    Fade(Rect(0,0,W,H),$FF0A2939,$FF1C1D31,False);
    Fade(Rect(0,0,W,H*0.24),$A5090B1A,$00090B1A,True);
    Fade(Rect(0,H*0.7,W,H*0.3),$00090B1A,$E3090B1A,True);
    var R := Rect(Edge,H*0.05,6.4*U,2.8*U);
    Surface(R,0.9*U,$14FFFFFF);
    Button(tfBack,R,0.9*U);
    Icon(V.PathBack,Square(R.Left+1.45*U,R.CenterPoint.Y,U));
    LabelText(Rect(R.Left+2.6*U,R.Top,3.8*U,R.Height),Translate('Back'),1,White,TTextAlign.Leading,False);
    LabelText(Rect(R.Right+U,R.Top,5.9*U,R.Height),'RetroTune',1);
    R := Rect(W-Edge-12*U,R.Top,12*U,R.Height);
    Surface(R,0.9*U,$14FFFFFF);
    Button(tfVisuals,R,0.9*U);
    LabelText(R,TunePair(V.ComboBoxVisualization.Items[Ord(V.FLibrary.Visualization)],'X'),1,White,TTextAlign.Center,False);
    Spectrum(Rect(Edge,H*0.15,W-Edge*2,H*0.6));
    var Y := H*0.885;
    if Portrait then Y := H*0.82;
    Artwork(Current,Square(Edge+2.7*U,Y,5.4*U),0.65*U);
    var L := Edge+6.5*U;
    var Width := W-Edge-L;
    if not Portrait then Width := Width-23*U;
    LabelText(Rect(L,Y-1.7*U,Width,2*U),Current.Title,1.46,White,TTextAlign.Leading);
    LabelText(Rect(L,Y+0.4*U,Width,1.4*U),TunePair(Current.Artist,Current.Game),0.97,Soft,TTextAlign.Leading,False);
    if Portrait then Y := H*0.93;
    LabelText(Rect(W-Edge-22*U,Y-U,10.6*U,2*U),V.LabelElapsed.Text+' / '+V.LabelTotal.Text,
      0.95,Soft,TTextAlign.Trailing,False);
    Transport(W-Edge-4.8*U,Y,U*0.84,True);
  end;

  procedure Overlay;
  begin
    if Backdrop <> nil then Canvas.DrawBitmap(Backdrop,Backdrop.BoundsF,Rect(0,0,W,H),1)
    else Background;
    Surface(Rect(0,0,W,H),0,$85050917);
    PictureTransform(Box, Canvas, plDialog);
    if Editing <> teNone then
    begin
      var Title := Translate('Playlist name');
      if Editing = teSearch then Title := Translate('Search tracks');
      if Editing = teDuration then Title := Translate('Duration (seconds)');
      Keyboard.Paint(Box,Canvas,W,H,Title,Hover,KeyRects);
      for var I := 0 to High(KeyRects) do Button(tfKey,KeyRects[I],0,I);
      Exit;
    end;
    var M := Menus[High(Menus)];
    var Count := Length(M.Items);
    var Info := (Count > 0) and (M.Items[0].Glyph = nil);
    var Pitch := IfThen(Info,1.93,3.6)*U;
    var Heading := IfThen(M.Subtitle='',4.98,7.3)*U;
    var Extra := IfThen(Info,3.4,0.0)*U;
    var Shown := EnsureRange(Floor((H*0.91-Heading-4.3*U-Extra)/Pitch),1,Count);
    var First := EnsureRange(M.Choice-Shown div 2,0,Count-Shown);
    var Height := Heading+Shown*Pitch+4.3*U+Extra;
    var Width := Min(W-2*Edge,32*U);
    var R := Rect((W-Width)/2,(H-Height)/2,Width,Height);
    Fade(R,$FF252940,$FF121629,True,1.7*U);
    Surface(R,1.7*U,$33FFFFFF,1);
    var X := R.Left+2*U;
    var Y := R.Top+Heading;
    Width := Width-4*U;
    LabelText(Rect(X,R.Top+1.57*U,Width,2.36*U),M.Title,1.49,White,TTextAlign.Leading);
    LabelText(Rect(X,R.Top+4.82*U,Width,1.55*U),M.Subtitle,0.98,Soft,TTextAlign.Leading,False);
    var Area := Rect(X,Y,Width,Shown*Pitch);
    Scroll.Layout(Area,TRectF.Empty,Pitch,U,Count,Shown,First,Shown div 2,0);
    var Shift := Scroll.RowFraction;
    var Saved := Canvas.SaveState;
    try
      var Clip := Area;
      Clip.Inflate(U*0.45,0.45*U);
      Canvas.IntersectClipRect(Clip);
      for var I := Max(0,First-Ord(Shift<0)) to Min(Count-1,First+Shown-1+Ord(Shift>0)) do
      begin
        var Item := M.Items[I];
        var Cell := Rect(X,Y+(I-First-Shift)*Pitch,Width,3*U);
        if Info then
        begin
          Cell.Height := Pitch;
          LabelText(Rect(X,Cell.Top,Width*0.35,Pitch),Item.Caption,0.93,White,TTextAlign.Leading);
          LabelText(Rect(X+Width*0.36,Cell.Top,Width*0.64,Pitch),Item.Value,0.93,Soft,TTextAlign.Leading,False);
          Continue;
        end;
        if M.VolumeSlider then
        begin
          Icon(V.PathSpeaker,Square(X+1.2*U,Cell.CenterPoint.Y,U));
          VolumeRect := Rect(X+2.6*U,Cell.CenterPoint.Y-0.18*U,Width-7*U,0.36*U);
          Surface(VolumeRect,0.18*U,$44FFFFFF);
          Surface(Rect(VolumeRect.Left,VolumeRect.Top,VolumeRect.Width*V.FLibrary.Volume/100,VolumeRect.Height),0.18*U,Ice);
          LabelText(Rect(X+Width-4*U,Cell.Top,4*U,Cell.Height),V.LabelVolume.Text,1.0,Ice);
          Button(tfVolume,Cell,U);
          Continue;
        end;
        if I=M.Choice then Surface(Cell,0.95*U,$1AFFFFFF) else Surface(Cell,0.95*U,$09FFFFFF);
        Button(tfItem,Cell,0.95*U,I);
        var Left := X+U;
        if Item.Glyph <> nil then
        begin
          Icon(Item.Glyph,Square(X+1.63*U,Cell.CenterPoint.Y,1.07*U));
          Left := Left+2.1*U;
        end;
        var Right := Cell.Right-U;
        if ((Item.Action=taSelect) and (Item.Index=V.FLibrary.Selected)) or
          ((Item.Action=taMode) and (Item.Index=Ord(V.FLibrary.Visualization))) then
        begin
          Icon(V.PathCreatePlaylist,Square(Right-U,Cell.CenterPoint.Y,U),Ice);
          Right := Right-2.2*U;
        end;
        if Item.Value <> '' then
        begin
          var Start := X+Width*0.44;
          if Item.Action=taSelect then Start := Right-3*U;
          LabelText(RectF(Start,Cell.Top,Right,Cell.Bottom),Item.Value,0.96,Soft,TTextAlign.Trailing,False);
          Right := Start-U*0.45;
        end;
        LabelText(RectF(Left,Cell.Top,Right,Cell.Bottom),Item.Caption,1,White,TTextAlign.Leading);
      end;
    finally
      Canvas.RestoreState(Saved);
    end;
    if Count > Shown then Surface(Rect(Area.Right+U,Area.Top+Area.Height*(First+Shift)/Count,
      U*0.15,Area.Height*Shown/Count),0.08*U,Soft);
    if Info then
    begin
      var Cell := Rect(X,Area.Bottom,Width,3*U);
      Surface(Cell,0.95*U,$1AFFFFFF);
      Button(tfItem,Cell,0.95*U,M.Choice);
      Icon(V.PathCreatePlaylist,Square(X+1.65*U,Cell.CenterPoint.Y,1.05*U));
      LabelText(Rect(X+3.1*U,Cell.Top,Width-4*U,Cell.Height),Translate('OK'),1,White,TTextAlign.Leading);
      Y := Y+Extra;
    end;
    Hint(X,Y+Pitch*Shown+1.88*U,6.6*U,2,Translate('Select'));
    Hint(X+6.6*U,Y+Pitch*Shown+1.88*U,7*U,3,Translate('Back'));
  end;

begin
  W := Box.Width;
  H := Box.Height;
  if (W < 1) or (H < 1) or not V.FReady then Exit;
  HitCount := 0;
  Portrait := W/H < 1.17;
  U := Min(W*0.0134,H*0.0238);
  Edge := W*0.06;
  Top := H*0.1375;
  Bottom := H*0.8685;
  Split := Edge+(W-2*Edge)*0.45;
  QueueLeft := Edge+(W-2*Edge)*0.514;
  if Portrait then
  begin
    U := Min(W/32,H/57);
    Edge := W*0.05;
    Split := W-Edge;
    QueueLeft := Edge;
    Top := 8*U;
    Bottom := H-6.4*U;
  end;
  Playing := (V.FPlayer <> nil) and not V.PathPlay.Visible;
  Current := V.FTrack;
  if (Current.Location='') and (Length(V.FRows)>0) then Current := V.CurrentList[V.FRows[0].Index];
  var Saved := Canvas.SaveState;
  try
    Canvas.Fill.Kind := TBrushKind.Solid;
    Canvas.Stroke.Kind := TBrushKind.Solid;
    if (Menus <> nil) or (Editing <> teNone) then Overlay
    else if Full then
    begin
      PictureTransform(Box, Canvas, plPage);
      Theatre;
    end
    else
    begin
      Background;
      PictureTransform(Box, Canvas, plPage);
      Header;
      Deck;
      var QueueState := Canvas.SaveState;
      try
        PictureTransform(Box, Canvas, plSection);
        Queue;
      finally
        Canvas.RestoreState(QueueState);
      end;
      Footer;
    end;
    SetLength(Hits,HitCount);
  finally
    Canvas.RestoreState(Saved);
  end;
end;
