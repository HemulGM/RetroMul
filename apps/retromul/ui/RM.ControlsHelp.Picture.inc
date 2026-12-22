// The help view owns only a draft. The live input manager keeps polling the
// physical devices, including the controller that opened the menu.
procedure TControlsHelpView.EnablePicture(const SystemId, Rom, Title, HelpKey: string; OnApply: TNotifyEvent; Motion: Boolean);
begin
  FPictureMotion := Motion;
  FBindingGesture.Init(Self, BindingScrollTick);
  FPlatformPath := FStorage.ConfigFile(SystemId);
  FGamePath := GameConfigFile(FStorage, SystemId, Rom);
  FGameTitle := Title;
  FHelpKey := HelpKey;
  FOnApply := OnApply;
  FCapture := -1;
  FHeldKey := vkF1;
  FHover := -1;
  FNavigation := TLibraryNavigation.Create(True);
  RectangleSurface.Visible := False;
  PaintBoxPictureControls.OnPaint := PicturePaint;
  PaintBoxPictureControls.AutoCapture := True;
  PaintBoxPictureControls.OnMouseDown := PictureDown;
  PaintBoxPictureControls.OnMouseMove := PictureMove;
  PaintBoxPictureControls.OnMouseLeave := PictureLeave;
  PaintBoxPictureControls.OnMouseUp := PictureClick;
  PaintBoxPictureControls.OnMouseWheel := PictureWheel;
  PaintBoxPictureControls.Visible := True;
  PaintBoxPictureControls.BringToFront;
  ReadPicturePlayer;
end;

procedure TControlsHelpView.DetachInput;
begin
  FBindingGesture.Stop;
  if (FNavigation <> nil) and (FCapture >= 0) then FinishCapture;
  FOnApply := nil;
  FOnClose := nil;
  FOnSettings := nil;
  // RetireControl clears the named FMX fields before deferred destruction.
  if PaintBoxPictureControls <> nil then
  begin
    PaintBoxPictureControls.OnMouseLeave := nil;
    PaintBoxPictureControls.OnPaint := nil;
  end;
end;

procedure TControlsHelpView.ReadPicturePlayer;
begin
  if FDiagram <> nil then FDiagram.ShowAnnotations(False);
  FRows := FContent.Assignments(HelpContext);
  FShortcuts := [TControlsHelpShortcut.Create('menu', Translate('Game menu'), Translate('Hold Start 1 s'))];
  if not FKeyboardPeripheral then FShortcuts[0].Keys := FShortcuts[0].Keys + ' / Esc';
  {$IFNDEF ISMOBILE}
  FShortcuts := FShortcuts + [TControlsHelpShortcut.Create('home', Translate('Library'), 'Home')];
  {$ENDIF}
  // Use the same localized shortcut labels and availability as desktop help.
  for var Row in [LayoutFunction0, LayoutFunction1, LayoutFunction2, LayoutFunction3,
    LayoutFunction4, LayoutFunction5, LayoutFunction6, LayoutFunctionHardRestart,
    LayoutFunction7, LayoutFunction9] do
  begin
    if (Row = LayoutFunction9) and not FHasCoinAcceptor then Continue;
    if not FContent.StandardShortcutAvailable(HelpContext, Row.TagString) then Continue;
    var Caption := '';
    var Keys := '';
    for var Child in Row.Controls do
      if Child is TLabel then Caption := TLabel(Child).Text
      else if Child is TRectangle then Keys := TLabel(Child.Controls[0]).Text;
    if Row = LayoutFunction0 then Keys := FHelpKey;
    FShortcuts := FShortcuts + [TControlsHelpShortcut.Create(Row.TagString, Caption, Keys)];
  end;
  FShortcuts := FShortcuts + FContent.Shortcuts(HelpContext);
  FChoice := 0;
  FRects := nil;
  PaintBoxPictureControls.Repaint;
end;

function BindingGroup(const B: TInputBinding): Integer;
begin
  if B.Kind = TInputElementKind.Key then Exit(0);
  if B.DeviceId = SystemMouseId then Exit(2);
  Result := 1;
end;

function SameSlot(const A, B: TInputBinding): Boolean;
begin
  Result := (A.Action = B.Action) and (BindingGroup(A) = BindingGroup(B));
end;

procedure TControlsHelpView.FinishCapture;
begin
  if FCapture >= 0 then PictureTransition(PaintBoxPictureControls, ptClose);
  FCapture := -1;
  FInput.CancelCapture;
  FNavigation.Reset;
  PaintBoxPictureControls.Repaint;
end;

procedure TControlsHelpView.SetBinding(const Binding: TInputBinding);
begin
  FinishCapture;
  if Binding.Kind = TInputElementKind.Key then
  begin
    var Key := HidToHostKey(Binding.Code);
    if Key = vkEscape then Exit;
    if (Key in [vkF1{$IFNDEF ISMOBILE}, vkF11{$ENDIF}]) or (not FKeyboardPeripheral and (Key in [vkR,vkP,vkF5,vkF6,vkF8,vkF9])) then
    begin
      FStatus := Translate('This key is reserved for an emulator shortcut.');
      Exit;
    end;
  end;
  PlayPictureSound(TPictureSound.Confirm);
  for var I := 0 to High(FChanges) do
    if SameSlot(FChanges[I], Binding) then
    begin
      FChanges[I] := Binding;
      Exit;
    end;
  FChanges := FChanges + [Binding];
end;

procedure TControlsHelpView.SavePictureControls;

  function PrepareProfile(const Path: string): TMemIniFile;
  begin
    var Source := Path;
    if not FStorage.Exists(Source) then Source := FPlatformPath;
    var Ini := FStorage.ReadConfig(Source);
    try
      if Source <> Path then Ini.Rename(Path, False);
      var Draft := TInputManager.Create(THelpInputBackend.Create);
      try
        // Load unfiltered bindings: inactive ports and other device types
        // must survive editing a single button.
        LoadInputBindings(Draft, Ini, FSystemId);
        for var Change in FChanges do
        begin
          var Old := Draft.Bindings;
          Draft.RemoveBindings(Change.Action);
          for var B in Old do
            if (B.Action = Change.Action) and not SameSlot(Change, B) then
              Draft.AddBinding(B);
          Draft.AddBinding(Change);
        end;
        SaveInputBindings(Draft, Ini);
        FilterInputBindings(Draft, Ini, FSystemId);
        for var Change in FChanges do
        begin
          var Allowed := False;
          for var B in Draft.Bindings do
            if SameSlot(Change, B) and (Change.DeviceId = B.DeviceId) then
              Allowed := True;
          if not Allowed then
            raise EInvalidOperation.Create(Translate('Choose an active input source in Controls settings.'));
        end;
        Result := Ini;
      finally
        Draft.Free;
      end;
    except
      Ini.Free;
      raise;
    end;
  end;

begin
  if Length(FChanges) > 0 then
  try
    var Shared: TMemIniFile := nil;
    var Game: TMemIniFile := nil;
    try
      // Per-game files are complete profiles. Validate both targets before
      // writing, and synchronize only edited slots in an existing game copy.
      if not FGameOnly then Shared := PrepareProfile(FPlatformPath);
      if FGameOnly or FStorage.Exists(FGamePath) then Game := PrepareProfile(FGamePath);
      if Shared <> nil then FStorage.WriteConfig(Shared);
      if Game <> nil then FStorage.WriteConfig(Game);
    finally
      Game.Free;
      Shared.Free;
    end;
    FOnApply(Self);
  except
    on E: Exception do
    begin
      FStatus := E.Message;
      Exit;
    end;
  end;
  CloseClick(Self);
end;

procedure TControlsHelpView.PictureCommand(Code: Integer);
begin
  FBindingGesture.Stop;
  var N := Length(FRows);
  FStatus := '';
  FHover := -1;
  var Previous := FChoice;
  if (Code = 2) and (FChoice = N) then PlayPictureSound(TPictureSound.Toggle)
  else if (Code = 2) and (FChoice = N+2) then PlayPictureSound(TPictureSound.Back)
  else if (Code in [2,3,5,8]) or ((Code in [6,7]) and (FPlayers > 1)) or
    ((Code = 9) and (Length(FChanges) = 0)) then PlayPictureCommand(Code);
  case Code of
    0, 1:
      if FChoice >= N then FChoice := EnsureRange(FChoice + Code*2-1, N, N+2)
      else FChoice := N + Code;
    10: FChoice := Max(0, Min(FChoice,N)-1);
    11: FChoice := Min(N+2, FChoice+1);
    2:
      if FChoice = N then FGameOnly := not FGameOnly
      else if FChoice = N+1 then SavePictureControls
      else if FChoice = N+2 then CloseClick(Self)
      else
      begin
        PictureTransition(PaintBoxPictureControls, ptOpen);
        FCapture := FRows[FChoice].Action;
        FNavigation.Reset;
        if FInput.Enabled then FInput.BeginCapture(FCapture);
        FDeadline := TThread.GetTickCount64 + 10000;
      end;
    3: CloseClick(Self);
    5: FGameOnly := not FGameOnly;
    6, 7:
      if FPlayers > 1 then
      begin
        if FPlayers > 1 then PictureTransition(PaintBoxPictureControls, ptSection, IfThen(Code=6,-1,1));
        FPlayer := (FPlayers + FPlayer + IfThen(Code=6,-1,1)) mod FPlayers;
        BuildPlayer;
        ReadPicturePlayer;
      end;
    8: SavePictureControls;
    9: if Length(FChanges) = 0 then SettingsClick(Self);
  end;
  if (Code in [0,1,10,11]) and (Previous <> FChoice) then PlayPictureSound(TPictureSound.Move);
  PaintBoxPictureControls.Repaint;
end;

function TControlsHelpView.PollPicture: Boolean;
begin
  Result := FNavigation <> nil;
  if not Result then Exit;
  var Tick := TThread.GetTickCount64;
  if FCapture >= 0 then
  begin
    var Binding: TInputBinding;
    if FInput.TakeCaptured(Binding) then SetBinding(Binding)
    else if Tick >= FDeadline then FinishCapture
    else if FInput.Enabled and not FInput.Capturing then FInput.BeginCapture(FCapture);
    Exit;
  end;
  var Command := FNavigation.Poll(FInput.Devices, FInput.Values, Tick);
  if Command >= 0 then PictureCommand(Command);
end;

function TControlsHelpView.PictureKey(Key: Word; Down: Boolean): Boolean;
begin
  Result := FNavigation <> nil;
  if not Result then Exit;
  if not Down then
  begin
    if FHeldKey = Key then FHeldKey := 0;
    Exit;
  end;
  if (Key = FHeldKey) and not (Key in [vkUp, vkDown, vkLeft, vkRight]) then Exit;
  FHeldKey := Key;
  if FCapture >= 0 then
  begin
    if Key = vkEscape then
    begin
      PlayPictureSound(TPictureSound.Back);
      FinishCapture;
    end
    else
    begin
      var Hid := HostKeyToHid(Key);
      if Hid > 0 then
        SetBinding(TInputBinding.Create(FCapture,TInputValue.Create(SystemKeyboardId,TInputElementKind.Key,Hid,1)));
    end;
    Exit;
  end;
  case Key of
    vkLeft: PictureCommand(0);
    vkRight: PictureCommand(1);
    vkReturn, vkSpace: PictureCommand(2);
    vkEscape, vkF1: PictureCommand(3);
    vkY: PictureCommand(5);
    vkPrior, vkQ: PictureCommand(6);
    vkNext, vkE: PictureCommand(7);
    vkF2: PictureCommand(9);
    vkUp: PictureCommand(10);
    vkDown, vkTab: PictureCommand(11);
  end;
end;

procedure TControlsHelpView.BindingScrollTick(Sender: TObject);
begin
  var Offset := 0;
  FBindingGesture.Tick(FChoice, Offset);
  PaintBoxPictureControls.Repaint;
end;

procedure TControlsHelpView.PictureDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button = TMouseButton.mbLeft) and (FCapture < 0) then
    FBindingGesture.Press(X, Y);
end;

procedure TControlsHelpView.PictureMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  var Offset := 0;
  if FBindingGesture.Move(X, Y, FChoice, Offset) then
  begin
    FHover := -1;
    PaintBoxPictureControls.Repaint;
  end;
  if FBindingGesture.Active then Exit;
  var Index := -1;
  for var I := 0 to High(FRects) do
    if FRects[I].Contains(PointF(X,Y)) then Index := I;
  if FHover = Index then Exit;
  FHover := Index;
  PaintBoxPictureControls.Repaint;
end;

procedure TControlsHelpView.PictureLeave(Sender: TObject);
begin
  FHover := -1;
  PaintBoxPictureControls.Repaint;
end;

procedure TControlsHelpView.PictureClick(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if FCapture >= 0 then
  begin
    FinishCapture;
    Exit;
  end;
  if Button <> TMouseButton.mbLeft then Exit;
  if FBindingGesture.Active then
  begin
    PictureMove(Sender, Shift, X, Y);
    if FBindingGesture.Release(FPictureMotion) then
    begin
      PaintBoxPictureControls.Repaint;
      Exit;
    end;
  end;
  PictureMove(Sender, Shift, X, Y);
  if FHover < 0 then Exit;
  if FHover >= Length(FRows)+3 then
    PictureCommand(FHover - Length(FRows) + 3)
  else
  begin
    FChoice := FHover;
    PictureCommand(2);
  end;
end;

procedure TControlsHelpView.PictureWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; var Handled: Boolean);
begin
  if FCapture < 0 then PictureCommand(IfThen(WheelDelta > 0,10,11));
  Handled := True;
end;

procedure TControlsHelpView.PicturePaint(Sender: TObject; Canvas: TCanvas);
const
  White = $FFF5F6FF;
  Muted = $FFB8BFD8;
  Ice = $FF94EFFF;
  Shown = 8;
var
  U, X, Y: Single;

  function Box(L,T,W,H: Single): TRectF;
  begin
    Result := RectF(X+L*U,Y+T*U,X+(L+W)*U,Y+(T+H)*U);
  end;

  procedure TextAt(R: TRectF; const S: string; Size: Single; Color: TAlphaColor;
    Align: TTextAlign = TTextAlign.Leading; Bold: Boolean = False);
  begin
    if S = '' then Exit;
    Canvas.Font.Size := Size*U;
    if Bold then Canvas.Font.Style := [TFontStyle.fsBold] else Canvas.Font.Style := [];
    Canvas.Font.Size := Max(0.78*U, Min(Size*U, Size*U*R.Width/Max(1,Canvas.TextWidth(S))));
    Canvas.Fill.Color := Color;
    Canvas.FillText(R,S,False,1,[],Align,TTextAlign.Center);
  end;

  procedure Tile(R: TRectF; Color: TAlphaColor; Radius: Single = 0.8);
  begin
    Canvas.Fill.Color := Color;
    Canvas.FillRect(R,U*Radius,U*Radius,AllCorners,1);
  end;

  procedure Button(Index: Integer; R: TRectF; const S: string);
  begin
    FRects[Index] := R;
    if Index = FChoice then
    begin
      Tile(R,$345FCFEE);
      var Border := PictureFocus(PaintBoxPictureControls, R);
      Border.Inflate(0.23*U,0.23*U);
      Canvas.Stroke.Color := $FFE0FBFF;
      Canvas.Stroke.Thickness := Max(1.5,U*0.12);
      Canvas.DrawRect(Border,U,U,AllCorners,1);
    end
    else if Index = FHover then Tile(R,$36FFFFFF)
    else Tile(R,$14FFFFFF);
    TextAt(R,S,1.08,White,TTextAlign.Center,True);
  end;

  procedure ShowPad(const Area: TRectF);
  begin
    if FDiagram = nil then Exit;
    var Action := -1;
    if FChoice < Length(FRows) then Action := FRows[FChoice].Action;
    var R := FDiagram.PaintDevice(Canvas, Area, Action);
    if R.IsEmpty then Exit;
    R.Inflate(0.18*U,0.18*U);
    var Radius := Min(R.Width,R.Height)*0.48;
    Canvas.Stroke.Color := $D0051023;
    Canvas.Stroke.Thickness := Max(3,0.36*U);
    Canvas.DrawRect(R,Radius,Radius,AllCorners,1);
    Canvas.Fill.Color := $4894EFFF;
    Canvas.FillRect(R,Radius,Radius,AllCorners,1);
    Canvas.Stroke.Color := Ice;
    Canvas.Stroke.Thickness := Max(1.6,0.19*U);
    Canvas.DrawRect(R,Radius,Radius,AllCorners,1);
  end;

  procedure DrawBinding(Index: Integer; Top: Single; const Current: TArray<TInputBinding>);
  var
    Values: array[0..2] of string;
  begin
    var Action := FRows[Index].Action;
    var Changed := False;
    for var B in Current do
      if (Action = B.Action) and (Values[BindingGroup(B)] = '') then
        Values[BindingGroup(B)] := InputElementCaption(FInput, B);
    for var B in FChanges do
      if Action = B.Action then
      begin
        Values[BindingGroup(B)] := InputElementCaption(FInput, B);
        Changed := True;
      end;
    var S := '';
    for var V in Values do
      if V <> '' then
      begin
        if S <> '' then S := S + '   /   ';
        S := S + V;
      end;
    if S = '' then S := Translate('Unassigned');
    Button(Index,Box(0,Top,37,2.52),'');
    var Color: TAlphaColor := White;
    if Changed then Color := Ice;
    TextAt(Box(1.1,Top,14,2.52),Translate(FRows[Index].Caption),1.08,Color,TTextAlign.Leading,True);
    TextAt(Box(15.7,Top,20.2,2.52),S,1.04,Color,TTextAlign.Trailing);
  end;

begin
  var W := PaintBoxPictureControls.Width;
  var H := PaintBoxPictureControls.Height;
  U := Min(W/70,H/41);
  if U <= 0 then Exit;
  X := W/2-32*U;
  Y := H/2-19*U;
  var State := Canvas.SaveState;
  try
    Canvas.Font.Family := 'Segoe UI';
    Canvas.Stroke.Kind := TBrushKind.Solid;
    Canvas.Fill.Kind := TBrushKind.Gradient;
    Canvas.Fill.Gradient.Color := $F31D233E;
    Canvas.Fill.Gradient.Color1 := $FA080B18;
    Canvas.FillRect(RectF(0,0,W,H),0,0,AllCorners,1);
    Canvas.Fill.Kind := TBrushKind.Solid;
    PictureTransform(PaintBoxPictureControls, Canvas, plPage);
    PictureTransform(PaintBoxPictureControls, Canvas, plSection);
    var N := Length(FRows);
    FRects := nil;
    SetLength(FRects,N+5);
    TextAt(Box(0,0,35,2.7),Translate('Controls'),2.1,White,TTextAlign.Leading,True);
    if not FGameOnly and (Length(FChanges) > 0) then
      TextAt(Box(19,0.5,27,2.2),Translate('Controls for this platform'),1.05,Ice);
    TextAt(Box(0,2.8,45,1.6),LibrarySystemName(FSystemId)+'   ·   '+FGameTitle,1.06,Muted);
    if FPlayers > 1 then
    begin
      Button(N+3,Box(48.5,0.8,3.2,2.2),'L1');
      Button(N+4,Box(60.8,0.8,3.2,2.2),'R1');
    end;
    TextAt(Box(52,0.8,8.5,2.2),Translate('Player ')+IntToStr(FPlayer+1),1.16,Ice,TTextAlign.Center,True);
    TextAt(Box(0,5,29,1.7),FContent.Info(HelpContext).ControllerTitle,1.16,Ice,TTextAlign.Leading,True);
    if N > 0 then
      TextAt(Box(30,5,7,1.7),Format('%d / %d',[Min(N,FChoice+1),N]),0.97,Muted,TTextAlign.Trailing)
    else
      TextAt(Box(0,9,37,3),Translate('Unassigned'),1.1,Muted);
    var First := Max(0,Min(N-Shown,FChoice-3));
    FBindingGesture.Layout(Box(0,7.3,38,Shown*3.06), TRectF.Empty, 3.06*U, 0, N, Shown, First, 3, 0);
    var Current := FInput.Bindings;
    var Shift := FBindingGesture.RowFraction;
    var Clip := Canvas.SaveState;
    try
      if Shift <> 0 then Canvas.IntersectClipRect(Box(-0.4,7,38,24.54));
      for var I := Max(0, First-Ord(Shift < 0)) to Min(N, First+Shown+Ord(Shift > 0))-1 do
        DrawBinding(I,7.3+3.06*(I-First-Shift),Current);
    finally
      Canvas.RestoreState(Clip);
    end;
    if N > Shown then
      Tile(Box(37.72,7.3+23.94*(First+Shift)/N,0.16,23.94*Shown/N),Ice,0.08);
    Tile(Box(39,5,25,26.35),$10FFFFFF,1.25);
    var PadHeight: Single := 0;
    if FDiagram <> nil then
    begin
      PadHeight := EnsureRange(22.7-1.19*Length(FShortcuts),6.2,10.4);
      ShowPad(Box(40,5.35,23,PadHeight-0.35));
    end;
    TextAt(Box(40.4,5.55+PadHeight,22,2.1),Translate('Emulator shortcuts'),1.1,Ice,TTextAlign.Leading,True);
    var Step := Min(2.15,(22.7-PadHeight)/Max(1,Length(FShortcuts)));
    for var I := 0 to High(FShortcuts) do
    begin
      var Item := FShortcuts[I];
      var Top := 7.85+PadHeight+Step*I;
      var Color: TAlphaColor := White;
      if not Item.Available then Color := $77B8BFD8;
      var KeyWidth: Single := 7.4;
      if I = 0 then KeyWidth := 13;
      TextAt(Box(40.4,Top,21.8-KeyWidth,Step),Item.Caption,1,Color);
      TextAt(Box(62.65-KeyWidth,Top,KeyWidth,Step),Item.Keys,1,Color,TTextAlign.Trailing,True);
    end;
    Button(N,Box(0,32.6,37,2.95),'');
    var Check := Box(1.1,33.42,1.35,1.35);
    Tile(Check,$40FFFFFF,0.32);
    if FGameOnly then
    begin
      Tile(Check,Ice,0.32);
      TextAt(Check,'✓',1.04,$FF121629,TTextAlign.Center,True);
    end;
    TextAt(Box(3.35,32.6,29.9,2.95),Translate('Save only for the current game'),1.07,White);
    TextAt(Box(33.8,32.6,2.5,2.95),FNavigation.Hint(5),1.08,$FFFFD384,TTextAlign.Center,True);
    Button(N+1,Box(39,32.6,13,2.95),Translate('Save'));
    Button(N+2,Box(53,32.6,11,2.95),Translate('Cancel'));
    var Action := Translate('Select');
    if FChoice < N then Action := Translate('Remap');
    var Hints := FNavigation.Hint(2)+' / Enter   '+Action+'       '+FNavigation.Hint(3)+
      ' / Esc   '+Translate('Cancel')+'       '+FNavigation.Hint(8)+'   '+Translate('Save');
    if FPlayers > 1 then Hints := Hints+'       PgUp / PgDn   '+Translate('Player ');
    if Length(FChanges)=0 then Hints := Hints+'       F2 / '+FNavigation.Hint(9)+'   '+Translate('Settings');
    if FStatus <> '' then TextAt(Box(0,36.1,64,1.9),FStatus,1.05,$FFFFA8B5)
    else TextAt(Box(0,36.1,64,1.9),Hints,0.94,Muted);
    if FCapture >= 0 then
    begin
      Tile(RectF(0,0,W,H),$B3060815,0);
      PictureTransform(PaintBoxPictureControls, Canvas, plDialog);
      var Extra: Single := 0;
      if FDiagram <> nil then Extra := 7.2;
      Tile(Box(11,13.4-Extra,42,11.2+2*Extra),$FF22283F,1.6);
      if FDiagram <> nil then ShowPad(Box(13,17.7-Extra,38,2*Extra));
      TextAt(Box(13,14.4-Extra,38,3),Translate(FRows[FChoice].Caption),1.65,White,TTextAlign.Center,True);
      TextAt(Box(13,17.7+Extra,38,2.4),Translate('Press a key, button or direction'),1.22,Ice,TTextAlign.Center,True);
      TextAt(Box(13,21+Extra,38,2),'Esc   '+Translate('Cancel')+'    ·    10 s',1,Muted,TTextAlign.Center);
    end;
  finally
    Canvas.RestoreState(State);
  end;
end;
