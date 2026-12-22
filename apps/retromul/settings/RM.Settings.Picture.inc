// Big Picture presents the same page, draft bindings and device handlers as
// the desktop editor. Never retain a row or control across a page rebuild.
const
  PictureCategories: array[0..8] of Integer = (0,1,2,2,2,3,4,5,6);
  PicturePages: array[0..6] of Integer = (0,1,3,5,6,7,8);
  PicturePageNames: array[0..8] of string = ('General','Library','Platform',
    'Video and audio','Shaders','Controls','Peripherals','ScreenScraper','Achievements');
  PictureSkyNames: array[0..14] of string = ('Sunset','Ocean','Amber','Aurora','Ember',
    'Lagoon','Forest','Rose','Indigo','Gold','Iris','Azure','Cobalt','Apricot','Violet');

procedure TSettingsView.EnablePicture(LibraryView: TLibraryView);
begin
  if FPicture = nil then
    FPicture := TPictureSettings.Create(Self, LibraryView);
end;

constructor TPictureSettings.Create(View: TSettingsView; LibraryView: TLibraryView);
begin
  inherited Create;
  V := View;
  L := LibraryView;
  Changes := TDictionary<string,Integer>.Create;
  Initial := TDictionary<string,string>.Create;
  Platforms := SettingsPlatforms.Matching('');
  Page := PicturePages[V.FCategory];
  if (V.FGameName = '') and (V.FGameFrame = nil) and (L.Selected <> nil) then
    for var P in SettingsPlatforms.Items do
      if SameText(P.CoreId,L.Selected.SystemId) then
      begin
        V.SelectCore(P.PageId,True);
        Break;
      end;
  SkyIndex := L.SettingsSky;
  Motion := L.PictureMotion;
  Remember := L.PictureRemember;
  Surface := V.PaintBoxSettings;
  Surface.OnPaint := Paint;
  Surface.AutoCapture := True;
  Surface.OnMouseDown := Press;
  Surface.OnMouseMove := Move;
  Surface.OnMouseLeave := Leave;
  Surface.OnMouseUp := Click;
  Surface.OnMouseWheel := Wheel;
  V.TimerSettingsPicture.OnTimer := Tick;
  Hover := -1;
  IgnorePad := True;
  Clock := FormatDateTime('hh:nn', Now);
  LastStatus := V.LabelStatus.Text;
  ToggleEditor;
end;

destructor TPictureSettings.Destroy;
begin
  V.TimerSettingsPicture.Enabled := False;
  V.TimerSettingsPicture.OnTimer := nil;
  Surface.OnPaint := nil;
  Surface.OnMouseDown := nil;
  Surface.OnMouseMove := nil;
  Surface.OnMouseLeave := nil;
  Surface.OnMouseUp := nil;
  Surface.OnMouseWheel := nil;
  Backdrop.Free;
  Initial.Free;
  Changes.Free;
  inherited;
end;

procedure TPictureSettings.ToggleEditor;
begin
  Pressed := False;
  StopScroll;
  var ShowPicture := not V.LayoutPictureSettings.Visible;
  Popup := TSettingsPopup.None;
  Keyboard := Default(TPictureKeyboard);
  V.CancelCapture;
  V.FPictureMode := ShowPicture;
  if not ShowPicture then
  begin
    UsedDesktopEditor := True;
    if V.FPlatformListPending then V.RefreshPlatformList;
    if Length(V.FFolderOptions) > 0 then
    begin
      V.StorePage;
      V.BuildPage;
    end;
  end;
  V.ScaledLayoutSettings.Visible := not ShowPicture;
  V.LayoutPictureSettings.Visible := ShowPicture;
  V.TimerSettingsPicture.Enabled := ShowPicture;
  if ShowPicture then
  begin
    V.SettingsSearch.Text := '';
    if V.FCategory <> PictureCategories[Page] then
      Page := PicturePages[V.FCategory];
    V.LayoutPictureSettings.BringToFront;
    if V.Root <> nil then
    begin
      var Form := V.Root.GetObject as TCustomForm;
      Form.Focused := nil;
      if Form is TWinUIForm then TWinUIForm(Form).FocusMode := False;
    end;
    Surface.Repaint;
  end
  else
  begin
    V.Resize;
    V.Navigate(11);
  end;
end;

function PictureFieldValue(D: TSettingsFieldDefinition): string;
begin
  if D is TBooleanSetting then Exit(BoolToStr(TBooleanSetting(D).Value,True));
  if D is TIntegerSetting then Exit(IntToStr(TIntegerSetting(D).Value));
  if D is TSliderSetting then Exit(FloatToStr(TSliderSetting(D).Value));
  if D is TChoiceSetting then Exit(TChoiceSetting(D).Value);
  Result := TTextSetting(D).Value;
end;

procedure TPictureSettings.RememberField(Field: TSettingsFieldDefinition);
begin
  var Key := V.FPage + ':' + Field.Section + ':' + Field.Key;
  if not Initial.ContainsKey(Key) then Initial.Add(Key, PictureFieldValue(Field));
end;

procedure TPictureSettings.TrackField(Field: TSettingsFieldDefinition);
begin
  var Key := V.FPage + ':' + Field.Section + ':' + Field.Key;
  if Initial[Key] <> PictureFieldValue(Field) then Mark(Key)
  else
  begin
    Changes.Remove(Key);
    Surface.Repaint;
  end;
end;

procedure TPictureSettings.ChangeSky(Index: Integer);
begin
  if Index=SkyIndex then Exit;
  PreviousSky := SkyIndex;
  SkyIndex := Index;
  if Motion then
  begin
    FadeStarted := TThread.GetTickCount64;
    V.TimerSettingsPicture.Interval := 16;
  end;
end;

function TPictureSettings.PageTitle(Index: Integer): string;
begin
  if Index=3 then Exit(Translate('Video & audio'));
  Result := Translate(PicturePageNames[Index]);
end;

function TPictureSettings.PlatformIndex: Integer;
begin
  for var I := 0 to High(Platforms) do
    if Platforms[I].PageId = V.FCorePage then Exit(I);
  Result := -1;
end;

function TPictureSettings.CoreName: string;
begin
  var P := SettingsPlatforms.Find(V.FCorePage);
  if P = nil then Exit(Translate('Platform'));
  Result := PlatformCaption(P.Name);
end;

function TPictureSettings.Items: TArray<TPictureOption>;
var
  Rows: TList<TPictureOption>;
  procedure Add(const Id, Title, Detail: string; Editor: TControl = nil; Binding: TSettingsField = nil;
    Row: TSettingsRowView = nil; Destination: Integer = -1);
  begin
    var A := Default(TPictureOption);
    A.Id := Id;
    A.Title := Title;
    A.Detail := Detail;
    A.Editor := Editor;
    A.Binding := Binding;
    A.Row := Row;
    A.Destination := Destination;
    Rows.Add(A);
  end;

  function Belongs(const Id: string): Boolean;
  begin
    if V.FCategory <> SETTINGS_CATEGORY_VIDEO_AUDIO then Exit(True);
    if Id.StartsWith('RowShader') or (Id = 'RowResetShaderParameters') then
      Exit(Page = 4);
    if MatchStr(Id,['RowGraphicsBackend','RowFrameScale','RowImagescaling',
      'RowAudioBackend','RowAudioOutputDevice','RowMicrophoneDevice','RowVolume','RowPictureVolume']) then
      Exit(Page = 3);
    Result := Page = 2;
  end;

  procedure Place(const Id: string; Index: Integer);
  begin
    for var I := 0 to Rows.Count-1 do
      if Rows[I].Id=Id then
      begin
        Rows.Move(I,Min(Index,Rows.Count-1));
        Break;
      end;
  end;

  procedure Links;
  const
    LinkDetails: array[3..6] of string = ('Frame scale, filtering and volume.',
      'Effect parameters and preview.', 'Players and button assignments.', 'Connected devices and ports.');
  begin
    for var J := 3 to 6 do
      if (Page = 2) or (J = 4) then
        Add('Link'+IntToStr(J), PageTitle(J), Translate(LinkDetails[J]), nil, nil, nil, J);
  end;
begin
  Rows := TList<TPictureOption>.Create;
  try
    for var R in V.FRows do
    begin
      if R.Folder and (Length(V.FFolderOptions) > 0) then Continue;
      if (R.Panel = V.FPreviewRow) or not R.Panel.Visible or (R.Panel.Parent = nil) or
        not TControl(R.Panel.Parent).Visible or not Belongs(R.Id) then Continue;
      var Found := False;
      for var F in V.FFields do
        if F.RowView = R then
        begin
          Found := True;
          var Caption := R.Title.Text;
          var Detail := R.Detail.Text;
          if F.Control = V.FAutosaveMinutes then
          begin
            Caption := Translate('Save interval');
            Detail := Translate('How often to update the same slot.');
          end
          else if F.Definition.Id='RowAutosaveeveryNminutes' then
          begin
            Caption := Translate('Periodic saving');
            Detail := Translate('Update the autosave during play.');
          end
          else if F.Definition.Id='RowLanguage' then
          begin
            Caption := Translate('Interface language');
            Detail := Translate('Language of menus and dialogs.');
          end
          else if F.Definition.Id='RowShaderMode' then Detail := Translate('Output effect for the selected platform.');
          if (Page=6) and (F.Section='Ports') and F.Key.StartsWith('Port') then
            Caption := Translate('Port ')+Copy(F.Key,5,MaxInt)+' · '+Caption;
          if Page=4 then Caption := Caption.Replace(' (%)','');
          Add(F.Definition.Id,Caption,Detail,F.Control,F,R);
        end;
      if Found then Continue;
      if R.Template is TSettingsBindingTemplate then
      begin
        var B := TSettingsBindingTemplate(R.Template);
        Add(R.Id,R.Title.Text,R.Detail.Text,B.ButtonBindingEditorsCapture,nil,R);
        Continue;
      end;
      if R.Template is TSettingsDeviceTemplate then
      begin
        for var D in V.FDevices do
          if (D.RowView = R) and (D.AssignmentList <> nil) then
            for var I := 0 to D.AssignmentList.ChildrenCount-1 do
              if D.AssignmentList.Children[I] is TButton then
              begin
                var Button := TButton(D.AssignmentList.Children[I]);
                Add('Binding'+IntToStr(Button.Tag),Translate('Button ')+Translate(Button.TagString),
                  Translate('Press to assign'),Button,nil,R);
                Found := True;
              end;
        if not Found then Add('Desktop',R.Title.Text,R.Detail.Text);
        Continue;
      end;
      Add(R.Id,R.Title.Text,R.Detail.Text,R.Editor,nil,R);
    end;
    if Page=0 then
      for var I := Rows.Count-1 downto 0 do
        if MatchStr(Rows[I].Id,['RowTranslationfile','RowTranslationtemplate','RowTheme']) then
          Rows.Move(I,Rows.Count-1);
    if Page=0 then Place('RowStartinfullscreen',1);
    if Page in [2,3] then Links;
    if Page=3 then
    begin
      Place('RowVolume',0);
      Place('RowPictureVolume',1);
      Place('Link4',2);
      Place('RowAudioBackend',Rows.Count-1);
    end;
    if (Page=4) and (Rows.Count>1) then
    begin
      Place('RowResetShaderParameters',Rows.Count-1);
      for var J := High(V.FShaderParameterFields) downto 0 do
        Place(V.FShaderParameterFields[J].Definition.Id,2);
      if Length(V.FShaderParameterFields)=0 then
        Add('Defaults',Translate('Reset parameters'),Translate('For this effect and platform.'));
    end;
    if Page = 1 then
    begin
      Rows.AddRange(V.FFolderOptions);
      Place('RowCardsize',1);
      var InsertAt := Min(4,Rows.Count);
      Add('Sky',Translate('Settings background'),Translate('Big Picture landscapes. Changes immediately.'));
      Add('Motion',Translate('Smooth transitions'),Translate('Animate navigation and background changes.'));
      Add('Remember',Translate('Remember platform selection'),Translate('Keep the selected library filter.'));
      for var J := 1 to 3 do Rows.Move(Rows.Count-1,InsertAt);
    end;
    if Page = 5 then Add('Refresh',V.ButtonRefresh.Text,'',V.ButtonRefresh);
    if V.PanelGameSettings.Visible then
    begin
      if V.CheckBoxSaveForGame.Visible then Add('ForGame',V.CheckBoxSaveForGame.Text,'',V.CheckBoxSaveForGame);
      if V.ButtonResetGameSettings.Visible then Add('ResetGame',V.ButtonResetGameSettings.Text,'',V.ButtonResetGameSettings);
    end;
    if Rows.Count = 0 then Add('Desktop',Translate('Standard settings'),V.LabelStatus.Text);
    if (V.LabelConfigurationNotice.Text <> '') and (Page = 2) then
      Add('Notice',Translate('Information'),V.LabelConfigurationNotice.Text);
    Result := Rows.ToArray;
  finally
    Rows.Free;
  end;
end;

function TPictureSettings.Value(const Item: TPictureOption): string;
begin
  Result := '';
  var C := Item.Editor;
  if Item.Folder <> nil then
  begin
    Result := Item.Folder.Value;
    if Result = '' then Exit(Translate('Browse'));
    Exit(ExtractFileName(ExcludeTrailingPathDelimiter(Result)));
  end;
  if Item.Id='AutosaveMinutes' then Exit(TSpinBox(C).Text+' '+Translate('min'));
  if (Item.Row<>nil) and (Item.Row.Browse<>nil) and (C is TEdit) and (TEdit(C).Text='') then Exit(Translate('Browse'));
  if Item.Id = 'Sky' then Exit(Translate(PictureSkyNames[SkyIndex]));
  if Item.Id = 'Defaults' then Exit(Translate('Reset'));
  if Item.Destination = 3 then
    for var F in V.FFields do
      if (F.Definition.Id = 'RowVolume') and (F.RowView.ValueLabel<>nil) then Exit(F.RowView.ValueLabel.Text.TrimRight(['%'])+' %');
  if Item.Destination = 4 then
    for var F in V.FFields do
      if F.Definition.Id = 'RowShaderMode' then C := F.Control;
  if C is TComboBox then
  begin
    var Combo := TComboBox(C);
    if Combo.ItemIndex >= 0 then Result := Combo.Items[Combo.ItemIndex];
  end
  else if C is TSpinBox then Result := TSpinBox(C).Text
  else if C is TTrackBar then
  begin
    if (Item.Row <> nil) and (Item.Row.ValueLabel <> nil) then
      Result := Item.Row.ValueLabel.Text;
    if Result = '' then Result := FormatFloat('0.###',TTrackBar(C).Value);
    if MatchStr(Item.Id,['RowVolume','RowPictureVolume']) then Result := Result.TrimRight(['%'])+' %';
  end
  else if C is TEdit then
  begin
    if TEdit(C).Password then
      Result := StringOfChar(WideChar($2022),Min(8,TEdit(C).Text.Length))
    else Result := TEdit(C).Text;
    if (Item.Binding <> nil) and (Item.Binding.Definition is TPathSetting) and (Result <> '') then
      Result := ExtractFileName(ExcludeTrailingPathDelimiter(Result));
  end
  else if C is TButton then
  begin
    if V.FBindingDevices.ContainsKey(TButton(C)) or ((Item.Row <> nil) and
      (Item.Row.Template is TSettingsBindingTemplate)) then
      Result := BindingCaption(V.FInput,C.Tag,V.CurrentCoreId)
    else Result := TButton(C).Text;
  end
  else if C is TLabel then Result := TLabel(C).Text;
end;

function TPictureSettings.CanEdit(const Item: TPictureOption): Boolean;
begin
  Result := (Item.Editor = nil) or Item.Editor.Enabled;
end;

function TPictureSettings.FieldKey(const Item: TPictureOption): string;
begin
  if MatchStr(Item.Id, ['Motion','Sky','Remember']) then Exit('main:'+Item.Id);
  if Item.Folder <> nil then
    Exit(V.FPage+':'+Item.Folder.Section+':'+Item.Folder.Key);
  if Item.Binding <> nil then
    Exit(V.FPage+':'+Item.Binding.Section+':'+Item.Binding.Key);
  if (Item.Editor is TButton) and (V.FBindingDevices.ContainsKey(TButton(Item.Editor)) or
    ((Item.Row <> nil) and (Item.Row.Template is TSettingsBindingTemplate))) then
    Exit(V.FPage+':binding:'+IntToStr(Item.Editor.Tag));
  Result := V.FPage+':'+Item.Id;
end;

procedure TPictureSettings.Mark(const Id: string);
begin
  if (Id.EndsWith(':Sky') and (SkyIndex=L.SettingsSky)) or
    (Id.EndsWith(':Motion') and (Motion=L.PictureMotion)) or
    (Id.EndsWith(':Remember') and (Remember=L.PictureRemember)) then Changes.Remove(Id)
  else Changes.AddOrSetValue(Id,Page);
  Surface.Repaint;
end;

procedure TPictureSettings.Apply;
begin
  // These preferences live in library.ini. Any other changes, including
  // possible edits outside Big Picture, need the complete validation path.
  var LibraryOnly := (Changes.Count > 0) and not UsedDesktopEditor and
    not V.FDetectingFolders and (V.FPageBuildError = '');
  for var Id in Changes.Keys do
    if not MatchStr(Id, ['main:Motion', 'main:Sky', 'main:Remember']) then
    begin
      LibraryOnly := False;
      Break;
    end;
  if not LibraryOnly then
  begin
    V.ApplyClick(V);
    Exit;
  end;
  try
    L.SavePictureOptions(SkyIndex, Motion, Remember);
    Changes.Clear;
    Notify(Translate('Settings saved'));
  except
    on E: Exception do Notify(Translate('Unable to save settings: ') + E.Message);
  end;
end;

procedure TPictureSettings.Notify(const S: string);
begin
  Notice := S;
  NoticeUntil := TThread.GetTickCount64 + 3200;
  Surface.Repaint;
end;

procedure TPictureSettings.ShowPage(Index: Integer);
begin
  StopScroll;
  var Count := Length(PictureCategories) - Ord(V.FAchievementAccount = nil);
  var Previous := Page;
  Page := (Index + Count) mod Count;
  Line := 0;
  Top := 0;
  V.SelectCategory(PictureCategories[Page]);
  LastStatus := V.LabelStatus.Text;
  if Page <> Previous then SlidePictureContent(Surface, Sign(Index-Previous));
  Notice := '';
  Surface.Repaint;
end;

procedure TPictureSettings.ChangePlatform(Index: Integer);
begin
  var N := Length(Platforms);
  if N = 0 then Exit;
  var Previous := PlatformIndex;
  var P := Platforms[(Index+N) mod N];
  if not V.IsPlatformCategory(V.Category) and (Zone<>2) then Page := 2;
  V.SelectCore(P.PageId,Zone=2);
  if Previous <> PlatformIndex then SlidePictureContent(Surface, Sign(Index-Previous));
  LastStatus := V.LabelStatus.Text;
  Line := 0;
  Top := 0;
  Surface.Repaint;
end;

procedure TPictureSettings.ShowMenu(Kind: TSettingsPopup; const Title, Detail: string;
  const Entries: TArray<string>; Index: Integer);
begin
  StopScroll;
  if Popup = TSettingsPopup.None then PictureTransition(Surface, ptOpen)
  else PictureTransition(Surface, ptMenu);
  if Popup=TSettingsPopup.None then
  begin
    FreeAndNil(Backdrop);
    Backdrop := TBitmap.Create(320,EnsureRange(Round(320*Surface.Height/Max(1,Surface.Width)),1,512));
    PaintPictureBackdrop(Surface, Backdrop);
    SoftenLibraryBackdrop(Backdrop);
  end;
  Hits := nil;
  Commands := nil;
  Popup := Kind;
  PopupTitle := Title;
  PopupDetail := Detail;
  DetailOffset := 0;
  DetailMax := 0;
  Choices := Entries;
  Selection := Max(0,Index);
  Hover := -1;
  Notice := '';
  Surface.Repaint;
end;

procedure TPictureSettings.Adjust(const Item: TPictureOption; Delta: Integer);
begin
  var C := Item.Editor;
  if not CanEdit(Item) then Exit;
  if Item.Id = 'Sky' then
    ChangeSky((SkyIndex + Delta + Length(PictureSkyNames)) mod Length(PictureSkyNames))
  else if Item.Id = 'Motion' then
  begin
    Motion := Delta > 0;
    SetPictureAnimation(Surface, Motion);
    if not Motion then
    begin
      FadeStarted := 0;
      V.TimerSettingsPicture.Interval := 200;
    end;
  end
  else if Item.Id = 'Remember' then Remember := Delta > 0
  else if C is TComboBox then
  begin
    var Combo := TComboBox(C);
    if Combo.Count > 0 then Combo.ItemIndex := (Combo.ItemIndex + Delta + Combo.Count) mod Combo.Count;
    Exit;
  end
  else if C is TCheckBox then
    TCheckBox(C).IsChecked := Delta > 0
  else if C is TTrackBar then
  begin
    var Track := TTrackBar(C);
    var Step: Single := 1;
    if (Item.Binding <> nil) and (Item.Binding.Definition is TSliderSetting) and
      (TSliderSetting(Item.Binding.Definition).Step > 0) then
      Step := TSliderSetting(Item.Binding.Definition).Step;
    Track.Value := Track.Value + Step * Delta;
  end
  else if C is TSpinBox then TSpinBox(C).Value := TSpinBox(C).Value + Delta
  else Exit;
  if Item.Binding = nil then Mark(FieldKey(Item));
end;

procedure TPictureSettings.EnsureFolderEditor(var Item: TPictureOption);
begin
  // Reuse the desktop binding for browsing, keyboard entry and reset. The
  // options retain their display order regardless of the order of edits.
  V.RenderField(Item.Folder);
  Item.Binding := V.FFields.Last;
  Item.Row := Item.Binding.RowView;
  Item.Editor := Item.Binding.Control;
  for var I := 0 to High(V.FFolderOptions) do
    if V.FFolderOptions[I].Folder = Item.Folder then
    begin
      V.FFolderOptions[I] := Item;
      Break;
    end;
end;

procedure TPictureSettings.Activate(const Item: TPictureOption);
begin
  if not CanEdit(Item) then Exit;
  var C := Item.Editor;
  if Item.Destination >= 0 then ShowPage(Item.Destination)
  else if Item.Id = 'Desktop' then ToggleEditor
  else if Item.Id = 'Defaults' then
  begin
    V.StorePage;
    for var A in Items do
      if (A.Binding<>nil) and (A.Editor is TTrackBar) then
      begin
        RememberField(A.Binding.Definition);
        A.Binding.Definition.Reset;
        TrackField(A.Binding.Definition);
      end;
    V.BuildPage(True);
  end
  else if Item.Id = 'Motion' then Adjust(Item,IfThen(Motion,-1,1))
  else if Item.Id = 'Remember' then Adjust(Item,IfThen(Remember,-1,1))
  else if Item.Id = 'Sky' then
  begin
    var Names: TArray<string> := nil;
    for var S in PictureSkyNames do Names := Names + [Translate(S)];
    ShowMenu(TSettingsPopup.Choice,Item.Title,Item.Detail,Names,SkyIndex);
  end
  else if C is TComboBox then
  begin
    var Combo := TComboBox(C);
    if Combo.Count > 0 then
      ShowMenu(TSettingsPopup.Choice,Item.Title,Item.Detail,Combo.Items.ToStringArray,Combo.ItemIndex);
  end
  else if C is TCheckBox then Adjust(Item,IfThen(TCheckBox(C).IsChecked,-1,1))
  else if (C is TTrackBar) or (C is TSpinBox) then
  begin
    if C is TTrackBar then OriginalValue := TTrackBar(C).Value
    else OriginalValue := TSpinBox(C).Value;
    RangeMarked := Changes.ContainsKey(FieldKey(Item));
    ShowMenu(TSettingsPopup.Range,Item.Title,Item.Detail,[Translate('OK')]);
  end
  else if (Item.Row <> nil) and (Item.Row.Browse <> nil) then
    ShowMenu(TSettingsPopup.Path,Item.Title,TEdit(C).Text,[Item.Row.Browse.Hint,Translate('Edit'),Translate('Clear')])
  else if C is TEdit then
  begin
    Keyboard.Init(TEdit(C).Text,TEdit(C).Password);
    ShowMenu(TSettingsPopup.Text,Item.Title,'',nil);
  end
  else if C is TButton then
    TSettingsButtonAccess(C).Click
  else
    ShowMenu(TSettingsPopup.MessageInfo,Item.Title,Item.Detail+sLineBreak+Value(Item),[Translate('OK')]);
end;

procedure TPictureSettings.ResetItem(const Item: TPictureOption);
begin
  if not CanEdit(Item) then Exit;
  if Item.Binding <> nil then
  begin
    V.StorePage;
    RememberField(Item.Binding.Definition);
    Item.Binding.Definition.Reset;
    TrackField(Item.Binding.Definition);
    V.BuildPage(True);
  end
  else if Item.Id = 'Defaults' then Activate(Item)
  else if Item.Id = 'Sky' then begin ChangeSky(0); Mark(FieldKey(Item)); end
  else if MatchStr(Item.Id,['Motion','Remember']) then Adjust(Item,1)
  else if (Item.Editor is TButton) and (V.FBindingDevices.ContainsKey(TButton(Item.Editor)) or
    ((Item.Row <> nil) and (Item.Row.Template is TSettingsBindingTemplate))) then
  begin
    V.ClearBindingClick(Item.Editor);
  end;
end;

procedure TPictureSettings.MenuCommand(Code: Integer; const Item: TPictureOption);
begin
  var Kind := Popup;
  var C := Item.Editor;
  if Code = 3 then
  begin
    if Kind = TSettingsPopup.Range then
    begin
      if C is TTrackBar then TTrackBar(C).Value := OriginalValue
      else if C is TSpinBox then TSpinBox(C).Value := OriginalValue;
      if not RangeMarked then Changes.Remove(FieldKey(Item));
    end;
    PictureTransition(Surface, ptClose);
    Popup := TSettingsPopup.None;
    Keyboard := Default(TPictureKeyboard);
    Exit;
  end;
  if Kind = TSettingsPopup.Text then
  begin
    var Action := Keyboard.Command(Code);
    if Action in [2,3] then
    begin
      PictureTransition(Surface, ptClose);
      Popup := TSettingsPopup.None;
      if (Action=2) and (C is TEdit) and (TEdit(C).Text <> Keyboard.Text) then
      begin
        TEdit(C).Text := Keyboard.Text;
        if Item.Binding=nil then Mark(FieldKey(Item));
      end;
      Keyboard := Default(TPictureKeyboard);
    end;
    Exit;
  end;
  if (DetailMax>0) and (Code in [6,7,13,14]) then
  begin
    DetailOffset := EnsureRange(DetailOffset+IfThen(Code in [6,13],-2,2),0,DetailMax);
    Exit;
  end;
  if (Kind = TSettingsPopup.Range) and (Code in [0,1,6,7]) then
  begin
    Adjust(Item,IfThen(Code in [0,6],-1,1)*IfThen(Code in [6,7],10,1));
    Exit;
  end;
  if Code in [0,1,6,7,10,11] then
  begin
    var N := Length(Choices);
    if N=0 then Exit;
    var Step := IfThen((Code in [6,7]) and (N>6),6,1);
    Selection := (Selection + N + IfThen(Code in [0,6,10],-Step,Step)) mod N;
    Exit;
  end;
  if not (Code in [2,8]) then Exit;
  PictureTransition(Surface, ptClose);
  Popup := TSettingsPopup.None;
  case Kind of
    TSettingsPopup.Choice:
      if Item.Id = 'Sky' then
      begin
        ChangeSky(Selection);
        Mark(FieldKey(Item));
      end
      else if (C is TComboBox) and (Selection < TComboBox(C).Count) then
        TComboBox(C).ItemIndex := Selection;
    TSettingsPopup.ScrapePlatforms:
      if (Selection>=0) and (Selection<Length(ScrapeIDs)) then
        V.RunScraping(ScrapeIDs[Selection]);
    TSettingsPopup.Platforms:
      begin
        Zone := 0;
        ChangePlatform(Selection);
      end;
    TSettingsPopup.Path:
      if (Item.Row <> nil) and (C is TEdit) then
        case Selection of
          0: V.PathClick(Item.Row.Browse);
          1:
            begin
              Keyboard.Init(TEdit(C).Text);
              ShowMenu(TSettingsPopup.Text,Item.Title,'',nil);
            end;
          2: TEdit(C).Text := '';
        end;
    TSettingsPopup.Quit:
      begin
        if Selection=1 then Apply;
        if (Selection=2) or ((Selection=1) and (Changes.Count=0)) then V.BackClick(V);
      end;
    TSettingsPopup.Help: if Selection=1 then ToggleEditor;
    TSettingsPopup.Reset:
      if Selection=1 then
      begin
        if Page in [2,3,4] then
        begin
          V.StorePage;
          for var A in Items do
            if A.Binding <> nil then
            begin
              RememberField(A.Binding.Definition);
              A.Binding.Definition.Reset;
              TrackField(A.Binding.Definition);
            end;
          V.BuildPage(True);
        end
        else V.ResetClick(V);
        if Page=5 then Mark('page'+IntToStr(Page)+V.FPage);
        if Page=1 then
        begin
          ChangeSky(0);
          Motion := True;
          SetPictureAnimation(Surface, Motion);
          Remember := True;
          Mark('main:Sky');
          Mark('main:Motion');
          Mark('main:Remember');
        end;
        Line := 0;
      end;
  end;
end;

procedure TPictureSettings.Command(Code: Integer);
begin
  StopScroll;
  if V.FBuilding or V.FRebuildPending or not V.Visible or (V.FCaptureButton <> nil) then Exit;
  Hover := -1;
  if (Popup = TSettingsPopup.None) and
    ((Code in [6,7]) or ((Zone in [1,2]) and (Code in [10,11]))) then
  begin
    var Next := Page + IfThen(Code in [6,10], -1, 1);
    // The platform selector sits between the last and first sidebar entries.
    // Shoulder buttons still cycle through sections directly.
    if Code in [10,11] then
    begin
      var Last := High(PictureCategories) - Ord(V.FAchievementAccount = nil);
      if Zone = 2 then
      begin
        Zone := 1;
        Next := IfThen(Code = 10, Last, 0);
      end
      else if (Length(Platforms) > 0) and ((Next < 0) or (Next > Last)) then
        Zone := 2;
      if (Zone = 2) or (Next = Page) then
      begin
        PlayPictureCommand(Code);
        Surface.Repaint;
        Exit;
      end;
    end;
    PlayPictureSound(TPictureSound.Section);
    ShowPage(Next);
    Exit;
  end;
  var Rows := Items;
  Line := EnsureRange(Line,0,High(Rows));
  var A := Rows[Line];
  if (A.Folder <> nil) and (A.Binding = nil) and (Zone = 0) and
    (Popup = TSettingsPopup.None) and (Code in [1,2,4]) then
    EnsureFolderEditor(A);
  Surface.Repaint;
  if Popup <> TSettingsPopup.None then
  begin
    if (Popup <> TSettingsPopup.Text) or (Code = 3) then PlayPictureCommand(Code);
    MenuCommand(Code,A);
    if Popup=TSettingsPopup.None then
    begin
      Hits := nil;
      Commands := nil;
      FreeAndNil(Backdrop);
    end;
    Exit;
  end;
  // Nested commands for help and platform selection provide their own feedback.
  if Code = 5 then
    PlayPictureSound(TPictureSound.Confirm)
  else if (Zone = 0) and (Code in [0,1,2]) and
    ((A.Editor is TCheckBox) or MatchStr(A.Id,['Motion','Remember'])) then
    PlayPictureSound(TPictureSound.Toggle)
  else if not (((Zone = 1) and (Code = 0)) or ((Zone = 2) and (Code = 2))) then
    PlayPictureCommand(Code);
  var Delta := IfThen(Code in [0,10],-1,1);
  case Code of
    9:
      if Length(Platforms)>0 then
      begin
        var Names: TArray<string>;
        SetLength(Names,Length(Platforms));
        for var I := 0 to High(Platforms) do Names[I] := PlatformCaption(Platforms[I].Name);
        ShowMenu(TSettingsPopup.Platforms,Translate('Platform'),Translate('This selection applies to emulation, video, shaders, controls and peripherals.'),
          Names,PlatformIndex);
      end;
    12:
      ShowMenu(TSettingsPopup.Help,Translate('Controls'),
        '↑ ↓   '+Translate('Move between rows')+sLineBreak+'← →   '+Translate('Change value')+sLineBreak+
        'L1 / R1 · Q / E   '+Translate('Choose a section')+sLineBreak+'Select · F3   '+Translate('Platform')+
        sLineBreak+'Start / Y   '+Translate('Apply')+sLineBreak+'F2   '+Translate('Standard settings'),
        [Translate('OK'),Translate('Standard settings')]);
    3:
      if Zone in [0,2] then Zone := 1
      else if Changes.Count=0 then V.BackClick(V)
      else ShowMenu(TSettingsPopup.Quit,Translate('Apply changes?'),Translate('Unsaved changes'),
        [Translate('Stay'),Translate('Apply and exit'),Translate('Discard and exit')]);
    4:
      if Zone=1 then
        ShowMenu(TSettingsPopup.Reset,Translate('Reset section?'),PageTitle(Page),[Translate('Cancel'),Translate('Reset')])
      else if Zone=0 then ResetItem(A);
    5,8: Apply;
    0,1,2,10,11:
      if Zone=1 then
      begin
        if Code=0 then Command(12)
        else Zone := 0;
      end
      else if Zone=2 then
      begin
        if Code=2 then Command(9)
        else if Code in [0,1] then ChangePlatform(PlatformIndex+Delta);
      end
      else if Code in [10,11] then
      begin
        var Next := Line;
        for var I := 1 to Length(Rows) do
        begin
          Next := (Next + Delta + Length(Rows)) mod Length(Rows);
          if CanEdit(Rows[Next]) then
          begin
            Line := Next;
            Break;
          end;
        end;
      end
      else if Code=2 then Activate(A)
      else if (A.Folder<>nil) or (A.Destination>=0) or (A.Editor is TButton) or (A.Editor is TEdit) and not (A.Editor is TSpinBox) then
      begin
        if Code=0 then Zone := 1 else Activate(A);
      end
      else Adjust(A,Delta);
  end;
end;

function TPictureSettings.Key(KeyCode: Word; KeyChar: WideChar; Shift: TShiftState): Boolean;
begin
  Result := True;
  PadUsed := False;
  if Popup = TSettingsPopup.Text then
  begin
    if (ssCtrl in Shift) and (KeyCode=vkV) then
    begin
      var Clipboard: IFMXClipboardService;
      if TPlatformServices.Current.SupportsPlatformService(IFMXClipboardService,Clipboard) then
        Keyboard.Edit(Clipboard.GetClipboard.ToString);
    end
    else
    begin
      var Code := Keyboard.KeyCode(KeyCode,KeyChar);
      if Code>=0 then Command(Code);
    end;
    Surface.Repaint;
    Exit;
  end;
  case KeyCode of
    vkF2: if Popup=TSettingsPopup.None then ToggleEditor;
    vkF3: Command(9);
    vkF1,vkH: Command(12);
    vkQ,vkPrior,vk1: Command(6);
    vkE,vkNext,vk2: Command(7);
    vkUp: Command(10);
    vkDown: Command(11);
    vkTab: Command(IfThen(ssShift in Shift,10,11));
    vkLeft: Command(0);
    vkRight: Command(1);
    vkReturn,vkSpace,vkA: Command(IfThen(ssCtrl in Shift,8,2));
    vkB,vkBack,vkEscape {$IFDEF ANDROID},vkHardwareBack{$ENDIF}: Command(3);
    vkX: Command(4);
    vkY: Command(5);
    vkF11: Result := False;
  end;
end;

procedure TPictureSettings.Tick(Sender: TObject);
begin
  if Gliding then
  begin
    var Pitch, Maximum: Double;
    if ScrollMetrics(Pitch,Maximum) then
    begin
      var NowTick := TThread.GetTickCount64;
      var DT := Min(0.05,(NowTick-ScrollTick)/1000.0);
      ScrollTick := NowTick;
      ScrollTarget := EnsureRange(ScrollTarget,0,Maximum);
      var Done := AdvanceLibraryScroll(ScrollPosition,ScrollSpeed,ScrollTarget,Snapping,DT,Pitch,Maximum);
      ApplyScroll;
      if Done then StopScroll;
    end
    else StopScroll;
  end;
  if FadeStarted<>0 then
  begin
    if TThread.GetTickCount64-FadeStarted>=380 then
    begin
      FadeStarted := 0;
      if not Gliding then V.TimerSettingsPicture.Interval := 200;
    end;
    Surface.Repaint;
  end;
  var Stamp := FormatDateTime('hh:nn', Now);
  if (V.LabelStatus.Text <> LastStatus) and not V.FBuilding then
  begin
    LastStatus := V.LabelStatus.Text;
    if (LastStatus <> '') and (V.FCaptureButton = nil) then
    begin
      if LastStatus=Translate('Saved. Runtime settings applied. Hardware and boot options apply when you next open a ROM.') then
        Notify(Translate('Settings saved'))
      else Notify(LastStatus);
    end;
  end;
  if (Stamp<>Clock) or ((Notice<>'') and (TThread.GetTickCount64>=NoticeUntil)) then
  begin
    Clock := Stamp;
    Notice := '';
    Surface.Repaint;
  end;
  if (Page=7) or ((Page=8) and V.FSigningIn) or (V.FCaptureButton<>nil) then Surface.Repaint;
end;

function TPictureSettings.Hit(X,Y: Single): Integer;
begin
  for var I := High(Hits) downto 0 do
    if Hits[I].Contains(PointF(X,Y)) then Exit(Commands[I]);
  Result := -1;
end;

function TPictureSettings.ScrollMetrics(out Pitch, Maximum: Double): Boolean;
begin
  Pitch := 0;
  Maximum := 0;
  case ScrollPart of
    TSettingsScroll.Rows:
      begin
        Pitch := RowPitch;
        Maximum := RowCount-VisibleRows;
      end;
    TSettingsScroll.Choices:
      begin
        Pitch := ChoicePitch;
        Maximum := Length(Choices)-ChoiceCount;
      end;
    TSettingsScroll.Detail:
      begin
        Pitch := DetailPitch;
        Maximum := DetailMax;
      end;
  end;
  Result := (Pitch > 0) and (Maximum > 0);
end;

procedure TPictureSettings.ApplyScroll;
begin
  var First := Round(ScrollPosition);
  DragFraction := ScrollPosition-First;
  case ScrollPart of
    TSettingsScroll.Rows:
      begin
        Top := First;
        Zone := 0;
        Line := EnsureRange(DragLine,Top,Top+VisibleRows-1);
      end;
    TSettingsScroll.Choices: Selection := First+ChoiceCount div 2;
    TSettingsScroll.Detail: DetailOffset := First;
  end;
  Surface.Repaint;
end;

procedure TPictureSettings.StopScroll;
begin
  ScrollPart := TSettingsScroll.None;
  Gliding := False;
  DragFraction := 0;
  ScrollSpeed := 0;
  if FadeStarted=0 then V.TimerSettingsPicture.Interval := 200;
end;

procedure TPictureSettings.Press(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Single);
begin
  if Button <> TMouseButton.mbLeft then Exit;
  Interrupted := Gliding;
  var PreviousPart := ScrollPart;
  var PreviousPosition := ScrollPosition;
  StopScroll;
  Pressed := True;
  Dragged := False;
  PressPoint := PointF(X,Y);
  PressedCode := Hit(X,Y);
  DragLine := Line;
  LastDragY := Y;
  ScrollTick := TThread.GetTickCount64;
  if (Popup=TSettingsPopup.Text) or (V.FCaptureButton<>nil) then Exit;
  if Popup=TSettingsPopup.None then
  begin
    if not RowArea.Contains(PressPoint) then Exit;
    ScrollPart := TSettingsScroll.Rows;
    DragOrigin := Top;
  end
  else if DetailArea.Contains(PressPoint) then
  begin
    ScrollPart := TSettingsScroll.Detail;
    DragOrigin := DetailOffset;
  end
  else if ChoiceArea.Contains(PressPoint) then
  begin
    ScrollPart := TSettingsScroll.Choices;
    DragOrigin := EnsureRange(Selection-ChoiceCount div 2,0,Max(0,Length(Choices)-ChoiceCount));
  end;
  if Interrupted and (PreviousPart=ScrollPart) then DragOrigin := PreviousPosition;
  ScrollPosition := DragOrigin;
end;

procedure TPictureSettings.Move(Sender: TObject; Shift: TShiftState; X,Y: Single);
begin
  if Pressed then
  begin
    var DY := PressPoint.Y-Y;
    if not Dragged and (Max(Abs(DY),Abs(PressPoint.X-X)) < 7) then Exit;
    Dragged := True;
    Hover := -1;
    PadUsed := False;
    var Pitch, Maximum: Double;
    if not ScrollMetrics(Pitch,Maximum) then Exit;
    TrackScrollVelocity(Y, LastDragY, ScrollTick, ScrollSpeed);
    ScrollPosition := EnsureRange(DragOrigin+DY/Pitch,0,Maximum);
    if (ScrollPosition=0) or (ScrollPosition=Maximum) then ScrollSpeed := 0;
    ApplyScroll;
    Exit;
  end;
  var Index := Hit(X,Y);
  if Hover = Index then Exit;
  Hover := Index;
  if Hover >= 0 then Surface.Cursor := crHandPoint else Surface.Cursor := crDefault;
  Surface.Repaint;
end;

procedure TPictureSettings.Leave(Sender: TObject);
begin
  if not Pressed then Move(Sender,[],-1,-1);
end;

procedure TPictureSettings.Click(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Single);
begin
  if (Button <> TMouseButton.mbLeft) or not Pressed then Exit;
  Move(Sender,Shift,X,Y);
  Pressed := False;
  var Pitch, Maximum: Double;
  if Dragged and Motion and ScrollMetrics(Pitch,Maximum) then
  begin
    var Stamp := TThread.GetTickCount64;
    if Stamp-ScrollTick>100 then ScrollSpeed := 0;
    Snapping := Abs(ScrollSpeed)<70;
    ScrollTarget := Round(ScrollPosition);
    ScrollTick := Stamp;
    Gliding := True;
    V.TimerSettingsPicture.Interval := 8;
    Exit;
  end;
  StopScroll;
  if Dragged or Interrupted then
  begin
    Surface.Repaint;
    Exit;
  end;
  PadUsed := False;
  var Code := Hit(X,Y);
  if (Code < 0) or (Code <> PressedCode) then Exit;
  if V.FCaptureButton <> nil then
  begin
    V.CancelCaptureClick(V);
    Exit;
  end;
  if Code >= 1000 then
  begin
    if Popup=TSettingsPopup.Text then Keyboard.PointAt(Code-1000)
    else if Popup<>TSettingsPopup.None then Selection := Code-1000
    else begin Zone := 0; Line := Code-1000; end;
    Command(2);
  end
  else if Code >= 100 then
  begin
    Zone := 0;
    ShowPage(Code-100);
  end
  else Command(Code);
end;

procedure TPictureSettings.Wheel(Sender: TObject; Shift: TShiftState; Delta: Integer; var Handled: Boolean);
begin
  Handled := True;
  if Delta=0 then Exit;
  if Popup=TSettingsPopup.None then Zone := 0;
  Command(IfThen(Delta<0,11,10));
end;

procedure TPictureSettings.Paint(Sender: TObject; Canvas: TCanvas);
const
  White = $FFF8F9FF;
  Soft = $FFC1C6DC;
  Ice = $FF98F5FF;
  Amber = $FFFFDB91;
  HintColors: array[0..3] of TAlphaColor = ($FFB3F4DB,$FFFFADB6,$FF9CDAFA,$FFFFDA8B);
var
  W,H,U,Edge,ContentX,ContentW,ContentY,BodyBottom: Single;
  Portrait, FX, Modal: Boolean;
  FocusRect: TRectF;
  FocusRadius, FocusY: Single;
  Rows: TArray<TPictureOption>;
  Active: TPictureOption;

  function Box(X,Y,Width,Height: Single): TRectF;
  begin
    Result := RectF(X,Y,X+Width,Y+Height);
  end;

  procedure Fill(const R: TRectF; Radius: Single; Color: TAlphaColor; Stroke: Single=0);
  begin
    if (R.Width<=0) or (R.Height<=0) then Exit;
    Radius := Min(Radius,Min(R.Width,R.Height)/2);
    if Stroke>0 then
    begin
      Canvas.Stroke.Color := Color;
      Canvas.Stroke.Thickness := Stroke;
      Canvas.DrawRect(R,Radius,Radius,AllCorners,1);
    end
    else
    begin
      Canvas.Fill.Color := Color;
      if SameValue(R.Width,R.Height,0.01) and (Radius>=R.Height/2) then
        Canvas.FillEllipse(R,1)
      else
        Canvas.FillRect(R,Radius,Radius,AllCorners,1);
    end;
  end;

  procedure Gradient(const R: TRectF; FromColor,ToColor: TAlphaColor; Radius: Single=0);
  begin
    Canvas.Fill.Kind := TBrushKind.Gradient;
    Canvas.Fill.Gradient.Color := FromColor;
    Canvas.Fill.Gradient.Color1 := ToColor;
    Canvas.Fill.Gradient.StartPosition.Point := PointF(0,0);
    Canvas.Fill.Gradient.StopPosition.Point := PointF(1,Ord(Radius>0));
    Canvas.FillRect(R,Radius,Radius,AllCorners,1);
    Canvas.Fill.Kind := TBrushKind.Solid;
  end;

  procedure Touch(Code: Integer; const R: TRectF; Radius: Single; Focus: Boolean=False);
  begin
    Hits := Hits + [R];
    Commands := Commands + [Code];
    if Code=Hover then Fill(R,Radius,$20FFFFFF);
    if not Focus then Exit;
    FocusRect := R;
    if FocusY >= 0 then FocusRect.SetLocation(R.Left,FocusY);
    FocusRadius := Radius+0.29*U;
  end;

  // Paint once above every row, outside the list's clip. The outline can
  // cross the gap between the sidebar, platform selector and option list.
  procedure DrawFocus;
  begin
    if FocusRect.IsEmpty then Exit;
    var Border := PictureFocus(Surface, FocusRect, IfThen(ScrollPart=TSettingsScroll.None, 150, 0));
    Border.Inflate(0.29*U,0.29*U);
    for var I := 1 to 5 do
      Fill(Border,FocusRadius,$0472DEFF,U*I*0.14);
    Fill(Border,FocusRadius,$FFF1FBFF,Max(1.4,U*0.113));
  end;

  procedure Font(Size: Single; Bold: Boolean);
  begin
    Canvas.Font.Size := Size*U;
    if Bold then Canvas.Font.Style := [TFontStyle.fsBold] else Canvas.Font.Style := [];
  end;

  function Measure(const S: string; Size: Single): Single;
  begin
    Font(Size,True);
    Result := Ceil(Canvas.TextWidth(S));
  end;

  procedure Caption(const R: TRectF; const S: string; Size: Single; Color: TAlphaColor;
    Bold: Boolean=True; Align: TTextAlign=TTextAlign.Leading; Wrap: Boolean=False);
  begin
    if (S='') or (R.Width<=0) or (R.Height<=0) then Exit;
    Font(Size,Bold);
    var Text := S;
    if not Wrap then
    begin
      var Width := Canvas.TextWidth(Text);
      if Width>R.Width then
        Canvas.Font.Size := Size*U*Max(0.77,R.Width/Width);
      if Canvas.TextWidth(Text)>R.Width then
      begin
        var Last := Length(Text);
        while (Last>1) and (Canvas.TextWidth(Copy(Text,1,Last)+'…')>R.Width) do Dec(Last);
        Text := Copy(Text,1,Last)+'…';
      end;
    end;
    Canvas.Fill.Color := Color;
    Canvas.FillText(R,Text,Wrap,1,[],Align,TTextAlign.Center);
  end;

  procedure Icon(Path: FMX.Objects.TPath; X,Y,Size: Single; Color: TAlphaColor);
  begin
    var Data := TPathData.Create;
    try
      Data.Assign(Path.Data);
      Data.FitToRect(Box(X,Y-Size/2,Size,Size));
      Canvas.Fill.Color := Color;
      Canvas.FillPath(Data,1);
    finally
      Data.Free;
    end;
  end;

  function PageIcon(Index: Integer): FMX.Objects.TPath;
  begin
    case Index of
      0: Result := V.PathSettingsSettings;
      1: Result := V.PathSettingsLibrary;
      2: Result := V.PathSettingsDesktop;
      3: Result := V.PathSettingsSpeaker2;
      4: Result := V.PathSettingsPaintBrush;
      5: Result := V.PathSettingsGames;
      6: Result := V.PathSettingsPlugConnected;
      7: Result := V.PathSettingsCloudArrowDown;
    else Result := V.PathSettingsTrophy;
    end;
  end;

  function Glyph(const A: TPictureOption): FMX.Objects.TPath;
  begin
    var Id := A.Id.ToLower;
    if A.Destination>=0 then Result := PageIcon(A.Destination)
    else if (A.Folder<>nil) or ((A.Row<>nil) and (A.Row.Browse<>nil)) then Result := V.PathSettingsFolder
    else if Id='rowgraphicsbackend' then Result := V.PathSettingsDesktop
    else if Id.Contains('language') or Id.Contains('region') then Result := V.PathSettingsGlobe
    else if Id.Contains('fullscreen') or Id.Contains('scale') then Result := V.PathSettingsFullScreenMaximize
    else if Id.Contains('pausewhen') then Result := V.PathSettingsPauseCircle
    else if Id.Contains('pause') then Result := V.PathSettingsPlayCircle
    else if Id.Contains('periodic') or Id.Contains('everyn') then Result := V.PathSettingsTimer
    else if Id.Contains('minutes') then Result := V.PathSettingsClock
    else if Id.Contains('save') then Result := V.PathSettingsSave
    else if Id.Contains('volume') then Result := V.PathSettingsSpeaker2
    else if Id.Contains('audio') then Result := V.PathSettingsSoundSource
    else if Id.Contains('player') or Id.Contains('user') then Result := V.PathSettingsPerson
    else if Id.Contains('hidden') or Id.Contains('solar') then Result := V.PathSettingsEye
    else if Id.Contains('motion') or Id.Contains('sync') then Result := V.PathSettingsArrowSync
    else if Id.Contains('remember') then Result := V.PathSettingsHistory
    else if Id.Contains('size') or Id.Contains('image') then Result := V.PathSettingsImage
    else if Id.Contains('gamepad') or Id.Contains('core') then Result := V.PathSettingsGames
    else if Id.Contains('sky') or Id.Contains('palette') then Result := V.PathSettingsPaintBrush
    else if Id.Contains('refresh') then Result := V.PathSettingsArrowClockwise
    else if Id.Contains('defaults') or Id.Contains('reset') then Result := V.PathSettingsArrowReset
    else if (A.Editor is TLabel) then Result := V.PathSettingsInfo
    else if A.Editor is TComboBox then Result := V.PathSettingsOptions
    else Result := PageIcon(Page);
  end;

  procedure Header;
  begin
    var Y := H*IfThen(Portrait,0.045,0.055);
    var Logo := L.ImagePictureBrand.Bitmap;
    Canvas.DrawBitmap(Logo,Logo.BoundsF,Box(Edge,Y-1.025*U,2.05*U,2.05*U),1);
    Caption(Box(Edge+2.6*U,Y-U,6.1*U,2*U),'RetroMul',1.25,White);
    if not Portrait then
    begin
      Fill(Box(Edge+9*U,Y-0.7*U,1,1.4*U),0,$46FFFFFF);
      Caption(Box(Edge+10.1*U,Y-U,8.5*U,2*U),Translate('Settings'),1.1,White);
    end;
    var X := W-Edge-2.7*U;
    Caption(Box(X,Y-U,2.7*U,2*U),Clock,1.07,White,False,TTextAlign.Trailing);
    if not Portrait then
    begin
      X := X-7.9*U;
      var Device := Translate('Keyboard');
      if PadUsed then Device := Translate('Gamepad');
      if PadUsed then Icon(V.PathSettingsGames,X,Y,1.32*U,Ice)
      else Icon(V.PathSettingsKeyboard,X,Y,1.32*U,Soft);
      Caption(Box(X+1.8*U,Y-U,5.3*U,2*U),Device,0.85,Soft,False);
      X := X-1.85*U;
    end
    else X := X-U;
    var Width := EnsureRange(Measure(CoreName,0.92)+8.1*U,14*U,20*U);
    if Portrait then Width := 12*U;
    var R := Box(X-Width,Y-1.48*U,Width,2.96*U);
    Fill(R,U,$A4242940);
    Fill(R,U,$2ED5E5FF,1);
    Touch(9,R,U,Zone=2);
    if not Portrait then
    begin
      Icon(V.PathSettingsGames,R.Left+0.85*U,Y,1.55*U,Ice);
      Caption(Box(R.Left+3.1*U,R.Top+0.3*U,Width-7.9*U,0.93*U),Translate('Platform'),0.68,Soft,False);
      Caption(Box(R.Left+3.1*U,Y-0.22*U,Width-7.9*U,1.23*U),CoreName,0.92,White);
      var Cap := Box(X-3.1*U,Y-0.64*U,2.5*U,1.28*U);
      Fill(Cap,0.35*U,$66FFFFFF,1);
      Caption(Cap,IfThen(PadUsed,'Select','F3'),0.71,White,True,TTextAlign.Center);
      Icon(V.PathSettingsChevronDown,X-4.25*U,Y,0.65*U,Soft);
    end
    else
    begin
      Caption(Box(R.Left+U,R.Top,R.Width-3*U,R.Height),CoreName,0.94,White);
      Icon(V.PathSettingsChevronDown,X-1.5*U,Y,0.74*U,Soft);
    end;
  end;

  procedure Navigation;
  begin
    var Width := W*0.19;
    if W/H<1.45 then Width := W*0.216;
    var Count := Length(PictureCategories)-Ord(V.FAchievementAccount=nil);
    var First := 0;
    var Last := Count-1;
    var Y := ContentY;
    if Portrait then
    begin
      Width := (W-2*Edge)/3-0.55*U;
      First := EnsureRange(Page-1,0,Count-3);
      Last := First+2;
      Y := H*0.105;
    end
    else
    begin
      Caption(Box(Edge+0.5*U,Y-4.15*U,Width-6*U,4.15*U),Translate('Sections'),0.86,Soft);
      for var I := 0 to 1 do
      begin
        var R := Box(Edge+Width-(4.6-I*2.35)*U,Y-2.73*U,1.75*U,1.31*U);
        Fill(R,0.34*U,$78FFFFFF,1);
        Caption(R,IfThen(I=0,'L1','R1'),0.76,White,True,TTextAlign.Center);
        Touch(6+I,R,0.34*U);
      end;
    end;
    for var I := First to Last do
    begin
      var X := Edge;
      if Portrait then X := X+(I-First)*(Width+0.73*U);
      var R := Box(X,Y,Width,2.68*U);
      var Color: TAlphaColor := $FFD4D7E9;
      if I=Page then
      begin
        Color := Ice;
        Gradient(R,$2879EAFF,$10A7D8FF,0.75*U);
        Fill(R,0.75*U,$2998EEFF,1);
        Fill(Box(X,Y+0.63*U,0.17*U,1.42*U),0.09*U,Ice);
      end;
      Touch(100+I,R,0.75*U,(Zone=1) and (I=Page));
      Icon(PageIcon(I),X+0.97*U,R.CenterPoint.Y,1.24*U,Color);
      Caption(Box(X+3.05*U,Y,Width-3.94*U,R.Height),PageTitle(I),IfThen(Portrait,0.82,1),Color);
      if Changes.ContainsValue(I) then Fill(Box(R.Right-0.8*U,R.CenterPoint.Y-0.19*U,0.38*U,0.38*U),U,Amber);
      if not Portrait then Y := Y+2.99*U;
    end;
  end;

  procedure Slider(const A: TPictureOption; R: TRectF);
  var Fraction: Single;
  begin
    if A.Editor is TTrackBar then
    begin
      var T := TTrackBar(A.Editor);
      Fraction := (T.Value-T.Min)/Max(0.00001,T.Max-T.Min);
    end
    else
    begin
      var S := TSpinBox(A.Editor);
      Fraction := (S.Value-S.Min)/Max(1,S.Max-S.Min);
    end;
    var Width := Min(R.Width*0.53,R.Width-3.7*U);
    var Y := R.CenterPoint.Y;
    Fill(Box(R.Left,Y-0.15*U,Width,0.3*U),U,$35FFFFFF);
    Fill(Box(R.Left,Y-0.15*U,Width*Fraction,0.3*U),U,Ice);
    Fill(Box(R.Left+Width*Fraction-0.32*U,Y-0.32*U,0.64*U,0.64*U),U,White);
    Caption(Box(R.Left+Width+0.4*U,R.Top,R.Width-Width-0.4*U,R.Height),Value(A),0.88,IfThen((Line>=0) and (A.Id=Active.Id),Ice,White),True,TTextAlign.Trailing);
  end;

  procedure DrawRow(Index: Integer; const R: TRectF);
  begin
    var A := Rows[Index];
    var C := A.Editor;
    var Focus := (Index=Line) and (Zone=0);
    var Color: TAlphaColor := $ED1A1E35;
    if Odd(Index) then Color := $ED22253C;
    if Focus then Color := $F6333850;
    Fill(R,U,Color);
    Fill(R,U,$14FFFFFF,1);
    var X := R.Left+U;
    var Y := R.CenterPoint.Y;
    if not FX and not Portrait then
    begin
      Icon(Glyph(A),X,Y,1.3*U,IfThen(Focus,Ice,Soft));
      X := X+2.25*U;
    end;
    var Right := R.Right-U;
    if (C is TCheckBox) or MatchStr(A.Id,['Motion','Remember']) then
    begin
      var Enabled := (A.Id='Motion') and Motion or (A.Id='Remember') and Remember or
        (C is TCheckBox) and TCheckBox(C).IsChecked;
      Right := Right-2.56*U;
      var Toggle := Box(Right,Y-0.7*U,2.56*U,1.4*U);
      if Enabled then
      begin
        Fill(Toggle,U,Ice);
        Fill(Box(Right+1.33*U,Y-0.53*U,1.06*U,1.06*U),U,$FF102436);
      end
      else
      begin
        Fill(Toggle,U,$4CFFFFFF);
        Fill(Box(Right+0.17*U,Y-0.53*U,1.06*U,1.06*U),U,White);
      end;
    end
    else if (C is TTrackBar) or (C is TSpinBox) then
    begin
      var Width := Min(R.Width*0.39,IfThen(FX,7.8,10)*U);
      Right := Right-Width;
      Slider(A,Box(Right,R.Top,Width,R.Height));
    end
    else
    begin
      var S := Value(A);
      if not (C is TLabel) then
      begin
        Icon(V.PathSettingsChevronRight,Right-0.6*U,Y,0.6*U,Soft);
        Right := Right-1.12*U;
      end;
      var Width := Min(Measure(S,0.9),R.Width*0.39);
      Right := Right-Width;
      Caption(Box(Right,R.Top,Width,R.Height),S,0.9,IfThen(Focus,Ice,White),True,TTextAlign.Trailing);
    end;
    var Width := Right-X-0.7*U;
    var Size := IfThen(FX,0.96,1.02);
    var Shift := IfThen(A.Detail='',0,0.63)*U;
    if Changes.ContainsKey(FieldKey(A)) then
    begin
      Width := Width-0.8*U;
      Fill(Box(X+Min(Width,Measure(A.Title,Size))+0.5*U,Y-Shift-0.16*U,0.32*U,0.32*U),U,Amber);
    end;
    Caption(Box(X,Y-Shift-0.73*U,Width,1.46*U),A.Title,Size,White);
    Caption(Box(X,Y+0.12*U,Width,1.36*U),A.Detail,0.82,Soft,False);
    if CanEdit(A) then Touch(1000+Index,R,U,Focus)
    else Fill(R,U,$85090B1A);
  end;

  procedure Body;
  begin
    var S := PageTitle(Page);
    if Page=2 then S := CoreName;
    var Y := ContentY-4.15*U;
    Caption(Box(ContentX,Y,ContentW-8*U,4.15*U),S,2,White);
    if Changes.Count>0 then
      Caption(Box(ContentX+ContentW-8*U,Y,8*U,4.15*U),
        Translate('Changed')+' · '+IntToStr(Changes.Count),0.84,Amber,False,TTextAlign.Trailing);
    var Space := BodyBottom-ContentY+0.62*U;
    VisibleRows := Max(2,Floor(Space/(4.56*U)));
    RowPitch := Space/VisibleRows;
    RowCount := Length(Rows);
    RowArea := RectF(ContentX-U,ContentY-U,ContentX+ContentW+2*U,BodyBottom+U);
    Top := EnsureRange(Top,Max(0,Line-VisibleRows+1),Min(Line,Max(0,RowCount-VisibleRows)));
    var Fraction: Single := 0;
    if ScrollPart=TSettingsScroll.Rows then Fraction := DragFraction;
    if not Modal then
      Fraction := PictureListPosition(Surface, Top+Fraction, ScrollPart=TSettingsScroll.Rows)-Top;
    // The logical row, not its animated position, is the focus destination.
    if ScrollPart<>TSettingsScroll.Rows then FocusY := ContentY+(Line-Top)*RowPitch;
    var Clip := Canvas.SaveState;
    try
      Canvas.IntersectClipRect(RowArea);
      for var I := Max(0,Top+Min(0,Floor(Fraction))) to
        Min(High(Rows),Top+VisibleRows-1+Max(0,Ceil(Fraction))) do
        DrawRow(I,Box(ContentX,ContentY+(I-Top-Fraction)*RowPitch,ContentW,RowPitch-0.62*U));
    finally
      Canvas.RestoreState(Clip);
    end;
    if Length(Rows)>=VisibleRows then
    begin
      var X := ContentX+ContentW+U;
      var Height := BodyBottom-ContentY;
      Fill(Box(X,ContentY,0.18*U,Height),U,$30FFFFFF);
      Fill(Box(X,ContentY+Height*(Top+Fraction)/Length(Rows),0.18*U,Height*VisibleRows/Length(Rows)),U,$B0FFFFFF);
    end;
  end;

  procedure DrawSample(const Image: TRectF);
  begin
    Fill(Image,0.76*U,$FF000000);
    if not (V.FPreview is TShaderBitmap) then Exit;
    var Source := TShaderBitmap(V.FPreview);
    if Source.Bitmap.IsEmpty or (Source.Width<=0) or (Source.Height<=0) then Exit;
    // PaintTo scales the whole desktop control, including its letterboxing.
    // Keep a uniform scale based on the visible pixels even after a layout change.
    var Fit := Min(Image.Width/Source.Bitmap.Width,Image.Height/Source.Bitmap.Height) /
      Min(Source.Width/Source.Bitmap.Width,Source.Height/Source.Bitmap.Height);
    var Dest := Box(0,0,Source.Width*Fit,Source.Height*Fit);
    Dest.Offset(Image.CenterPoint.X-Dest.Width/2,Image.CenterPoint.Y-Dest.Height/2);
    var State := Canvas.SaveState;
    try
      Canvas.IntersectClipRect(Image);
      Source.PaintTo(Canvas,Dest);
    finally
      Canvas.RestoreState(State);
    end;
  end;

  procedure Preview;
  begin
    var X := ContentX+ContentW+0.033*W;
    var Width := W-Edge-X;
    var Y := ContentY;
    if Portrait then
    begin
      X := Edge;
      Width := ContentW;
      Y := H*0.105+3.45*U;
    end
    else Caption(Box(X,Y-4.15*U,Width,4.15*U),Translate('Preview'),0.96,Soft);
    var Height := Min(Width*0.76,BodyBottom-Y-8*U);
    if Portrait then Height := H*0.19-U;
    var Frame := Box(X,Y,Width,Height+3.9*U);
    if Portrait then Frame.Height := Height;
    Gradient(Frame,$FB181C32,$FB262239,1.1*U);
    Fill(Frame,1.1*U,$38FFFFFF,1);
    var Image := Box(X+0.5*U,Y+0.5*U,Width-U,Height-U);
    if Portrait then Image.Width := Min(Width*0.48,Height*1.5);
    DrawSample(Image);
    var S := CoreName;
    if (V.FGameFrame<>nil) and SameText(V.FGameFramePage,V.FPage) then S := V.FGameFrameName+' · '+S;
    if Portrait then X := Image.Right else Y := Y+Height;
    var Effect := Value(Rows[0]);
    if (V.FShaderFileField<>nil) and V.FPreviewShaderLoaded then
      Effect := ExtractFileName(V.FPreviewShaderFile);
    Caption(Box(X+U,Y+0.25*U,Frame.Right-X-2*U,1.5*U),Effect,1,Ice);
    Caption(Box(X+U,Y+1.8*U,Frame.Right-X-2*U,1.35*U),S,0.84,Soft,False);
    var Info := Translate('Changes appear in the preview immediately. Press Y to save.');
    if (V.FShaderStatus<>nil) and V.FShaderStatus.Visible and (V.FShaderStatus.Text<>'') then Info := V.FShaderStatus.Text;
    if not Portrait then
    begin
      var R := Box(X,Frame.Bottom+0.85*U,Width,Min(5*U,BodyBottom-Frame.Bottom-U));
      Fill(R,0.76*U,$AF0E1026);
      R.Inflate(-0.76*U,-0.2*U);
      Caption(R,Info,0.82,White,False,TTextAlign.Leading,True);
    end
    else Caption(Box(X+U,Y+3.3*U,Frame.Right-X-2*U,Frame.Height-3.5*U),Info,0.75,White,False,TTextAlign.Leading,True);
  end;

  procedure Footer(X,Y,Right: Single; Dialog: Boolean);
  begin
    for var I := 0 to 3 do
    begin
      var S := '';
      case I of
        0: if Dialog and (Popup=TSettingsPopup.ScrapePlatforms) then S := Translate('Start scan')
           else S := Translate('Choose item');
        1: S := Translate('Back');
        2: S := Translate('Reset option');
        3: S := Translate('Apply');
      end;
      var Width := Min(Measure(S,0.88)+1.98*U,(Right-X)/IfThen(Dialog,2-I,4-I));
      var R := Box(X,Y-0.64*U,1.28*U,1.28*U);
      Fill(R,U,HintColors[I]);
      Caption(R,Copy('ABXY',I+1,1),0.84,$FF141729,True,TTextAlign.Center);
      Caption(Box(X+1.84*U,Y-U,Width-1.84*U,2*U),S,0.88,White);
      Touch(2+I,Box(X-0.3*U,Y-U,Width+0.5*U,2*U),U);
      X := X+Width+IfThen(Portrait,0.5,1.65)*U;
      if Dialog and (I=1) then Break;
    end;
    if not Dialog and (Right-X>8*U) then
    begin
      var R := Box(Right-8.55*U,Y-U,8.55*U,2*U);
      Icon(V.PathSettingsKeyboard,R.Left+0.24*U,Y,U,Soft);
      Caption(Box(R.Left+1.9*U,Y-U,6.6*U,2*U),Translate('Controls')+' · F1',0.84,Soft);
      Touch(12,R,0.7*U);
    end;
  end;

  procedure DialogBox;
  begin
    FocusRect := TRectF.Empty;
    FocusY := -1;
    Hits := nil;
    Commands := nil;
    if (Backdrop<>nil) and (V.FCaptureButton=nil) then
      Canvas.DrawBitmap(Backdrop,Backdrop.BoundsF,Box(0,0,W,H),1);
    Fill(Box(0,0,W,H),0,$A7060916);
    PictureTransform(Surface, Canvas, plDialog);
    DetailArea := TRectF.Empty;
    ChoiceArea := TRectF.Empty;
    var Capture := V.FCaptureButton<>nil;
    if Popup=TSettingsPopup.Text then
    begin
      Keyboard.Paint(Surface,Canvas,W,H,PopupTitle,Hover-1000,Hits);
      SetLength(Commands,Length(Hits));
      for var I := 0 to High(Commands) do Commands[I] := 1000+I;
      Exit;
    end;
    var Title := PopupTitle;
    var Detail := PopupDetail;
    var Count := Min(6,Length(Choices));
    if Capture then
    begin
      Title := Active.Title;
      Detail := V.LabelStatus.Text;
      Count := 0;
    end;
    var Width := Min(W-2*Edge,34*U);
    var TextWidth := Width-4.16*U;
    Font(1.58,True);
    var Heading := PictureTextLines(Canvas,Title,TextWidth);
    var HeadRows := EnsureRange(Length(Heading),1,2);
    if Length(Heading)>2 then
      Heading[1] := string.Join(' ',Copy(Heading,1,Length(Heading)-1));
    var ExtraHead := (HeadRows-1)*1.95;
    Font(0.92,False);
    var Lines := PictureTextLines(Canvas,Detail,TextWidth);
    // Reserve room for the header, footer and margins before choosing a list viewport.
    var Available := H/U-12.5-ExtraHead;
    var Desired := Min(9,Length(Lines))*1.36+0.65;
    Count := Min(Count,Max(2,Floor((Available-Desired)/3.4)));
    var ListHeight := Count*3.4;
    var Zoom := 0.0;
    if Popup=TSettingsPopup.Range then
    begin
      if FX then Zoom := Min(14,H*0.32/U);
      ListHeight := 7.6+Zoom;
    end;
    var MaxLines := Max(1,Floor((Available-ListHeight-0.65)/1.36));
    if Length(Lines)>MaxLines then
      Lines := PictureTextLines(Canvas,Detail,TextWidth-2*U);
    var LineCount := Min(MaxLines,Length(Lines));
    DetailMax := Length(Lines)-LineCount;
    DetailOffset := Min(DetailMax,DetailOffset);
    var Description := LineCount*1.36+0.65;
    var Height := (8.5+ExtraHead+Description+ListHeight)*U;
    var R := Box((W-Width)/2,(H-Height)/2,Width,Height);
    Gradient(R,$FF272A41,$FF101425,1.65*U);
    Fill(R,1.65*U,$35FFFFFF,1);
    var X := R.Left+2.08*U;
    Width := Width-4.16*U;
    var Y := R.Top+1.6*U;
    for var I := 0 to Min(High(Heading),HeadRows-1) do
      Caption(Box(X,Y+I*1.95*U,Width,2.4*U),Heading[I],1.58,White);
    Y := Y+(2.72+ExtraHead)*U;
    var TextShift: Single := 0;
    if ScrollPart=TSettingsScroll.Detail then TextShift := DragFraction;
    var TextClip := Canvas.SaveState;
    try
      Canvas.IntersectClipRect(Box(X,Y,Width,LineCount*1.36*U));
      for var I := Max(0,DetailOffset-Ord(TextShift<0)) to
        Min(High(Lines),DetailOffset+LineCount-1+Ord(TextShift>0)) do
        Caption(Box(X,Y+(I-DetailOffset-TextShift)*1.36*U,Width-Ord(DetailMax>0)*2*U,1.36*U),
          Lines[I],0.92,Soft,False);
    finally
      Canvas.RestoreState(TextClip);
    end;
    if DetailMax>0 then
    begin
      DetailPitch := 1.36*U;
      DetailArea := Box(X,Y,Width,Description*U);
      var Right := X+Width-1.6*U;
      var Bottom := Y+(LineCount*1.36-1.6)*U;
      if DetailOffset>0 then
      begin
        Icon(V.PathSettingsArrowUp,Right+0.3*U,Y+0.8*U,U,Ice);
        Touch(13,Box(Right,Y,1.6*U,1.6*U),0.4*U);
      end;
      if DetailOffset<DetailMax then
      begin
        Icon(V.PathSettingsArrowDown,Right+0.3*U,Bottom+0.8*U,U,Ice);
        Touch(14,Box(Right,Bottom,1.6*U,1.6*U),0.4*U);
      end;
    end;
    Y := Y+(Description+0.1)*U;
    if Capture then
    begin
      var Cancel := Box(X,Y,Width,2.8*U);
      Fill(Cancel,0.75*U,$20FFFFFF);
      Caption(Cancel,Translate('Cancel'),1,White,True,TTextAlign.Center);
      Touch(3,Cancel,0.75*U,True);
      Exit;
    end;
    if Popup=TSettingsPopup.Range then
    begin
      if Zoom>0 then
      begin
        var SampleWidth := Min(Width,Zoom*U*4/3);
        DrawSample(Box(X+(Width-SampleWidth)/2,Y,SampleWidth,Zoom*U));
        Y := Y+(Zoom+0.55)*U;
      end;
      for var I := 0 to 1 do
      begin
        var Key := Box(X+I*(Width-3*U),Y,3*U,3*U);
        Fill(Key,0.75*U,$20FFFFFF);
        Caption(Key,IfThen(I=0,'−','+'),1.6,White,True,TTextAlign.Center);
        Touch(I,Key,0.75*U);
      end;
      Slider(Active,Box(X+4*U,Y,Width-8*U,3*U));
      var Done := Box(X,Y+3.7*U,Width,2.85*U);
      Fill(Done,0.76*U,$20FFFFFF);
      Caption(Done,Translate('Done'),1,White,True,TTextAlign.Center);
      Touch(2,Done,0.76*U,True);
    end
    else
    begin
      ChoiceCount := Count;
      ChoicePitch := 3.4*U;
      ChoiceArea := Box(X,Y,Width,Count*ChoicePitch);
      var First := EnsureRange(Selection-Count div 2,0,Length(Choices)-Count);
      var Fraction: Single := 0;
      if ScrollPart=TSettingsScroll.Choices then Fraction := DragFraction;
      Fraction := PictureListPosition(Surface, First+Fraction, ScrollPart=TSettingsScroll.Choices)-First;
      if ScrollPart<>TSettingsScroll.Choices then FocusY := Y+(Selection-First)*ChoicePitch;
      var Clip := Canvas.SaveState;
      try
        var Bounds := ChoiceArea;
        Bounds.Bottom := Bounds.Bottom-0.55*U;
        Bounds.Inflate(0.52*U,0.42*U);
        Canvas.IntersectClipRect(Bounds);
        for var I := Max(0,First+Min(0,Floor(Fraction))) to
          Min(High(Choices),First+Count-1+Max(0,Ceil(Fraction))) do
        begin
          var Option := Box(X,Y+(I-First-Fraction)*ChoicePitch,Width,2.85*U);
          Fill(Option,0.78*U,$0FFFFFFF);
          if I=Selection then Fill(Option,0.78*U,$12FFFFFF);
          Touch(1000+I,Option,0.78*U,I=Selection);
          var Selected := ((Popup=TSettingsPopup.Platforms) and (Platforms[I].PageId=V.FCorePage)) or
            ((Popup=TSettingsPopup.Choice) and (Choices[I]=Value(Active)));
          var Offset := U;
          var Name := Choices[I];
          if Popup=TSettingsPopup.ScrapePlatforms then
          begin
            var Platform := TPlatformRegistry.Require(ScrapeIDs[I]);
            Caption(Box(X+U,Option.Top,5*U,Option.Height),Translate(Platform.Manufacturer),0.81,Soft,False);
            Offset := 6.25*U;
          end
          else if Popup=TSettingsPopup.Platforms then
          begin
            var Platform := Platforms[I];
            Caption(Box(X+U,Option.Top,5*U,Option.Height),PlatformCaption(Platform.Brand),0.81,Soft,False);
            Offset := 6.25*U;
          end;
          Caption(Box(X+Offset,Option.Top,Width-Offset-2.5*U,Option.Height),Name,1,IfThen(Selected,Ice,White));
          if Selected then
            Icon(V.PathSettingsCheckmark,Option.Right-2*U,Option.CenterPoint.Y,1.1*U,Ice);
        end;
      finally
        Canvas.RestoreState(Clip);
      end;
      if Length(Choices)>Count then
        Caption(Box(R.Right-7*U,R.Bottom-3.5*U,5*U,2.5*U),IntToStr(Selection+1)+' / '+IntToStr(Length(Choices)),0.9,Soft,False,TTextAlign.Trailing);
    end;
    Footer(X,R.Bottom-2.22*U,R.Right-2*U,True);
  end;

begin
  W := Surface.Width;
  H := Surface.Height;
  if (W<1) or (H<1) then Exit;
  U := Min(W*0.0134,H*0.0238);
  Edge := W*0.06;
  Portrait := W<=H;
  FX := Page=4;
  ContentX := W*0.2833;
  ContentW := W*0.5067;
  if W/H<1.45 then
  begin
    U := W*0.0157;
    ContentX := W*0.314;
    ContentW := W*0.596;
  end;
  if FX then ContentW := W-Edge-W*0.269-ContentX;
  ContentY := H*0.136+4.15*U;
  BodyBottom := H*0.88;
  if Portrait then
  begin
    U := Min(W*0.032,H*0.02);
    Edge := W*0.04;
    ContentX := Edge;
    ContentW := W-2*Edge;
    ContentY := H*0.105+7.4*U;
    if FX then ContentY := ContentY+H*0.19;
  end;
  Hits := nil;
  Commands := nil;
  Rows := Items;
  Line := EnsureRange(Line,0,High(Rows));
  Active := Rows[Line];
  var State := Canvas.SaveState;
  try
    Canvas.Fill.Kind := TBrushKind.Solid;
    Canvas.Stroke.Kind := TBrushKind.Solid;
    Canvas.Font.Family := 'Segoe UI';
    Fill(Box(0,0,W,H),0,$FF090B1A);
    var Sky := L.PictureSky(SkyIndex);
    if (Sky<>nil) and not Sky.IsEmpty then
    begin
      var SkyWidth := Max(W,H*Sky.Width/Sky.Height);
      var SkyHeight := Max(H,W*Sky.Height/Sky.Width);
      var Area := Box(W*0.12-(SkyWidth-W)*0.72,(H-SkyHeight)/2,SkyWidth,SkyHeight);
      var Opacity: Single := 1;
      if FadeStarted<>0 then
      begin
        var Old := L.PictureSky(PreviousSky);
        Canvas.DrawBitmap(Old,Old.BoundsF,Area,1);
        Opacity := Min(1,(TThread.GetTickCount64-FadeStarted)/380);
      end;
      Canvas.DrawBitmap(Sky,Sky.BoundsF,Area,Opacity);
    end;
    if Portrait then Fill(Box(0,0,W,H),0,$77090B1A)
    else Gradient(Box(0.12*W,0,0.2*W,H),$FF090B1A,$00090B1A);
    Modal := (Popup<>TSettingsPopup.None) or (V.FCaptureButton<>nil);
    FocusRect := TRectF.Empty;
    FocusY := -1;
    FocusRadius := 0;
    PictureTransform(Surface, Canvas, plPage);
    Header;
    Navigation;
    var SectionState := Canvas.SaveState;
    try
      TransformPictureContent(Surface, Canvas);
      Body;
      if FX then Preview;
    finally
      Canvas.RestoreState(SectionState);
    end;
    Fill(Box(Edge,H*0.906,W-2*Edge,1),0,$33FFFFFF);
    Footer(Edge,H*0.954,W-Edge,False);
    if Modal then DialogBox;
    DrawFocus;
    if not Modal and (Notice<>'') then
    begin
      var Width := Min(W-2*Edge,Measure(Notice,0.96)+3*U);
      var Lines := EnsureRange(Ceil(Measure(Notice,0.96)/Max(1,Width-2*U)),1,5);
      var Height := (1.45*Lines+1.35)*U;
      var R := Box((W-Width)/2,H*0.9-Height,Width,Height);
      Fill(R,1.4*U,$FC262C46);
      Fill(R,1.4*U,$8098F5FF,1);
      R.Inflate(-U,0);
      Caption(R,Notice,0.96,Ice,True,TTextAlign.Center,True);
    end;
  finally
    Canvas.RestoreState(State);
  end;
end;
