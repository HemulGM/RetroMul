// Both the dialog host and settings use these exact key bounds for drawing,
// pointer hit testing and vertical movement.
const
  KeyShift = 0;
  KeyLetters = 1;
  KeySymbols = 2;
  KeyAccents = 3;
  KeySpace = 4;
  KeyErase = 5;
  KeyPrevious = 6;
  KeyNext = 7;
  KeyLanguage = 8;
  KeyCancel = 9;
  KeyDone = 10;

procedure TPictureKeyboard.Init(const Value: string; Masked: Boolean);
begin
  Self := Default(TPictureKeyboard);
  Text := Value;
  Password := Masked;
  Cursor := Length(Text);
  // Start in English on every opening. Keep Cyrillic available in English UI too.
  Portuguese := (FormStyles <> nil) and SameText(FormStyles.SelectedLanguage,'pt');
  Focus := Columns;
  Aim := -1;
end;

function TPictureKeyboard.Columns: Integer;
begin
  Result := 11 + Ord(Alternate and not Portuguese and (Layer = 0));
end;

function TPictureKeyboard.KeyLabel(Index: Integer): string;
const
  English = '1234567890@' + 'QWERTYUIOP#' + 'ASDFGHJKL"/' + 'ZXCVBNM-_?!';
  Brazilian = '1234567890@' + 'QWERTYUIOP#' + 'ASDFGHJKLÇ/' + 'ZXCVBNM-_?!';
  Cyrillic = 'Ё1234567890@' + 'ЙЦУКЕНГШЩЗХЪ' + 'ФЫВАПРОЛДЖЭ/' + 'ЯЧСМИТЬБЮ.?!';
  Symbols = '1234567890@' + '!#$%^&*()_+' + '-=[]{}:;,.?' + '/\|~''"<>%&$';
  Accents = 'ÁÀÂÃÄÅÆÇÉÈÊ' + 'ËÍÌÎÏÑÓÒÔÕÖ' + 'ØÚÙÛÜÝŸŠŽŒß' + '€£¥°·…,.-_!';
begin
  if Index < 4*Columns then
  begin
    case Layer of
      1: Result := Copy(Symbols,Index+1,1);
      2: Result := Copy(Accents,Index+1,1);
    else
      if Alternate and Portuguese then Result := Copy(Brazilian,Index+1,1)
      else if Alternate then Result := Copy(Cyrillic,Index+1,1)
      else Result := Copy(English,Index+1,1);
    end;
    if not Upper then Result := Result.ToLower;
    Exit;
  end;
  case Index - 4*Columns of
    KeyShift: Result := '⇧';
    KeyLetters: Result := IfThen(Alternate and not Portuguese,'АБВ','ABC');
    KeySymbols: Result := '@#:';
    KeyAccents: Result := 'à';
    KeySpace: Result := Translate('Space');
    KeyErase: Result := '⌫';
    KeyPrevious: Result := '◀';
    KeyNext: Result := '▶';
    KeyLanguage:
      if Portuguese then Result := IfThen(Alternate,'PT → EN','EN → PT')
      else Result := IfThen(Alternate,'РУ → EN','EN → РУ');
    KeyCancel: Result := Translate('Cancel');
    KeyDone: Result := Translate('Done');
  end;
end;

function TPictureKeyboard.Cell(Index: Integer): TRectF;
const
  // Widths in 24ths of the keyboard. The last two rows have independent stops.
  UpperStops: array[0..6] of Integer = (0,6,9,12,15,20,24);
  LowerStops: array[0..5] of Integer = (0,3,6,11,16,24);
begin
  var N := Columns;
  var K := Index-4*N;
  if K < 0 then
    Exit(RectF((Index mod N)/N, Index div N, (Index mod N+1)/N, Index div N+1));
  if K < KeyPrevious then
    Exit(RectF(UpperStops[K]/24,4,UpperStops[K+1]/24,5));
  Dec(K,KeyPrevious);
  Result := RectF(LowerStops[K]/24,5,LowerStops[K+1]/24,6);
end;

procedure TPictureKeyboard.Navigate(Code: Integer);
begin
  var R := Cell(Focus);
  var Row := Round(R.Top);
  var N := Columns;
  var First: array[0..6] of Integer;
  for var I := 0 to 4 do First[I] := I*N;
  First[5] := 4*N+KeyPrevious;
  First[6] := 4*N+KeyDone+1;
  if Code in [0,1] then
  begin
    var Count := First[Row+1]-First[Row];
    Focus := First[Row]+(Focus-First[Row]+Count+IfThen(Code=0,-1,1)) mod Count;
    Aim := -1;
    Exit;
  end;
  // Keep the original column through broad keys. Prefer the key directly
  // under the column, breaking boundary ties by distance to its centre.
  if Aim < 0 then Aim := R.CenterPoint.X;
  Row := (Row+IfThen(Code=10,5,1)) mod 6;
  var Best: Single := MaxSingle;
  for var I := First[Row] to First[Row+1]-1 do
  begin
    R := Cell(I);
    var Distance := Abs(Aim-R.CenterPoint.X);
    if (Aim < R.Left) or (Aim > R.Right) then Distance := Distance+1;
    if Distance < Best then
    begin
      Best := Distance;
      Focus := I;
    end;
  end;
end;

procedure TPictureKeyboard.SwitchLayer(Value: Integer);
begin
  var N := Columns;
  if Value = 3 then
  begin
    Alternate := not Alternate;
    Layer := 0;
  end
  else Layer := Value;
  if Focus >= 4*N then
    Inc(Focus,4*(Columns-N))
  else
    Focus := (Focus div N)*Columns+Min(Columns-1,Focus mod N);
  Aim := -1;
end;

procedure TPictureKeyboard.MoveCursor(Delta: Integer);
begin
  if Selected then
    Cursor := IfThen(Delta<0,0,Length(Text))
  else
  begin
    Cursor := EnsureRange(Cursor+Delta,0,Length(Text));
    if (Cursor>0) and (Cursor<Length(Text)) and (Ord(Text[Cursor]) >= $D800) and
      (Ord(Text[Cursor]) <= $DBFF) then Inc(Cursor,Delta);
  end;
  Selected := False;
end;

procedure TPictureKeyboard.PointAt(Index: Integer);
begin
  Focus := Index;
  Aim := -1;
end;

procedure TPictureKeyboard.Edit(const Value: string);
begin
  Error := '';
  if (Source.Location <> '') and (Length(Value)+IfThen(Selected,0,Length(Text))>NameLimit) then
  begin
    Error := Format(Translate('Maximum length is %d characters.'),[NameLimit]);
    Exit;
  end;
  if Selected then
  begin
    Text := '';
    Cursor := 0;
    Selected := False;
  end;
  PlayPictureSound(TPictureSound.Key);
  Insert(Value,Text,Cursor+1);
  Inc(Cursor,Length(Value));
end;

// Return 2 for commit, 3 for cancel and -1 while editing.
function TPictureKeyboard.Command(Code: Integer): Integer;
begin
  Result := -1;
  if not (Code in [4,6,7]) then Typing := False;
  if Code in [0,1,10,11] then
  begin
    var Previous := Focus;
    Navigate(Code);
    if Previous <> Focus then PlayPictureSound(TPictureSound.Move);
    Exit;
  end;
  var K := Focus-4*Columns;
  case Code of
    2: ;
    3,8:
      begin
        PlayPictureCommand(Code);
        Exit(IfThen(Code=3,3,2));
      end;
    4: K := KeyErase;
    5: K := KeySpace;
    6: K := KeyPrevious;
    7: K := KeyNext;
    9: K := KeyLanguage;
  else
    Exit;
  end;
  case K of
    KeyShift, KeyLetters..KeyAccents, KeyLanguage: PlayPictureSound(TPictureSound.Toggle);
    KeyPrevious, KeyNext: PlayPictureSound(TPictureSound.Move);
    KeyCancel: PlayPictureSound(TPictureSound.Back);
    KeyDone: PlayPictureSound(TPictureSound.Confirm);
  end;
  case K of
    KeyShift: Upper := not Upper;
    KeyLetters..KeyAccents: SwitchLayer(K-KeyLetters);
    KeySpace: Edit(' ');
    KeyErase:
      begin
        Error := '';
        if Selected then Edit('')
        else if Cursor>0 then
        begin
          PlayPictureSound(TPictureSound.Key);
          var Last := Cursor;
          MoveCursor(-1);
          Delete(Text,Cursor+1,Last-Cursor);
        end;
      end;
    KeyPrevious: MoveCursor(-1);
    KeyNext: MoveCursor(1);
    KeyLanguage: SwitchLayer(3);
    KeyCancel: Exit(3);
    KeyDone: Exit(2);
  else
    Edit(KeyLabel(Focus));
  end;
end;

function TPictureKeyboard.KeyCode(Key: Word; KeyChar: WideChar): Integer;
begin
  Result := -1;
  case Key of
    vkLeft: Result := 0;
    vkRight: Result := 1;
    vkUp: Result := 10;
    vkDown: Result := 11;
    vkBack: Result := 4;
    vkSpace: begin Edit(' '); Typing := True; end;
    vkEscape {$IFDEF ANDROID},vkHardwareBack{$ENDIF}: Result := 3;
    vkReturn: Result := IfThen(Typing,8,2);
    vkPrior: Result := 6;
    vkNext: Result := 7;
    vkTab: Result := 9;
    vkHome: begin Selected := False; Cursor := 0; end;
    vkEnd: begin Selected := False; Cursor := Length(Text); end;
    vkDelete:
      begin
        if Selected then Edit('')
        else if Cursor < Length(Text) then
        begin
          MoveCursor(1);
          Command(4);
        end;
      end;
  else
    if (KeyChar >= #32) and (KeyChar <> #127) then
    begin
      Edit(KeyChar);
      Typing := True;
    end;
  end;
end;

procedure TPictureKeyboard.Paint(Control: TControl; Canvas: TCanvas; W,H: Single; const Title: string; Hover: Integer; out Rects: TArray<TRectF>);
const
  White = $FFF6F7FF;
  Muted = $FFC4C6D6;
  Ice = $FF93F7FF;
var
  U: Single;

  procedure LabelText(const R: TRectF; const S: string; Size: Single; Color: TAlphaColor;
    Left: Boolean = False; Bold: Boolean = False);
  begin
    if S = '' then Exit;
    Canvas.Font.Size := Size*U;
    if Bold then Canvas.Font.Style := [TFontStyle.fsBold] else Canvas.Font.Style := [];
    Canvas.Font.Size := Min(Size*U, Size*U*R.Width/Max(1,Canvas.TextWidth(S)));
    Canvas.Fill.Color := Color;
    var Align := TTextAlign.Center;
    if Left then Align := TTextAlign.Leading;
    Canvas.FillText(R,S,False,1,[],Align,TTextAlign.Center);
  end;

  procedure Tile(const R: TRectF; Radius: Single; Color: TAlphaColor);
  begin
    Canvas.Fill.Color := Color;
    Canvas.FillRect(R,Radius*U,Radius*U,AllCorners,1);
  end;

begin
  U := Min(W/62,H/39);
  if U<=0 then Exit;
  var Saved := Canvas.SaveState;
  try
    Canvas.Font.Family := 'Segoe UI';
    Canvas.Stroke.Kind := TBrushKind.Solid;
    Canvas.Fill.Kind := TBrushKind.Gradient;
    Canvas.Fill.Gradient.Color := $FF25283E;
    Canvas.Fill.Gradient.Color1 := $FF101425;
    var Panel := RectF(W/2-28*U,H/2-16.5*U,W/2+28*U,H/2+16.5*U);
    Canvas.FillRect(Panel,1.65*U,1.65*U,AllCorners,1);
    Canvas.Fill.Kind := TBrushKind.Solid;
    Canvas.Stroke.Color := $36FFFFFF;
    Canvas.Stroke.Thickness := 1;
    Canvas.DrawRect(Panel,1.65*U,1.65*U,AllCorners,1);
    var X := Panel.Left+2*U;
    var Y := Panel.Top+1.35*U;
    var Width := 52*U;
    LabelText(RectF(X,Y,X+Width-6*U,Y+2.2*U),Title,1.63,White,True,True);
    if Source.Location <> '' then
      LabelText(RectF(X+Width-5*U,Y,X+Width,Y+2.2*U),Format('%d / %d',[Length(Text),NameLimit]),0.88,Muted);
    Y := Y+2.92*U;
    var Field := RectF(X,Y,X+Width,Y+3.3*U);
    Tile(Field,0.65,$92050816);
    Field.Inflate(-0.88*U,-0.36*U);
    var Value := Text;
    if Password then Value := StringOfChar(WideChar($2022),Length(Value));
    Canvas.Font.Style := [];
    Canvas.Font.Size := 1.28*U;
    var Prefix := Canvas.TextWidth(Copy(Value,1,Cursor));
    var Offset := Max(0,Prefix-Field.Width+0.2*U);
    var Clip := Canvas.SaveState;
    try
      Canvas.IntersectClipRect(Field);
      if Selected then
        Tile(RectF(Field.Left,Field.Top,Field.Left+Canvas.TextWidth(Value),Field.Bottom),0.24,$5D77CCFF);
      Field.Offset(-Offset,0);
      Field.Right := Field.Left+Max(Field.Width,Canvas.TextWidth(Value)+U);
      LabelText(Field,Value,1.28,Ice,True);
      if not Selected then
        Tile(RectF(Field.Left+Prefix,Field.Top+0.32*U,Field.Left+Prefix+0.1*U,Field.Bottom-0.32*U),0,Ice);
    finally
      Canvas.RestoreState(Clip);
    end;
    Y := Y+3.42*U;
    var Note := Error;
    var Color: TAlphaColor := $FFFFADB6;
    if Note = '' then
    begin
      Color := Muted;
      if SameText(Source.Name,'Quick') or SameText(Source.Name,SNAPSHOT_AUTOSAVE) then
        Note := Translate('Renaming makes this a regular save.')
      else if Source.Location <> '' then
        Note := Translate('Save name')
      else
        Note := Hint;
    end;
    LabelText(RectF(X,Y,X+Width,Y+1.52*U),Note,0.91,Color,True);
    Y := Y+1.99*U;
    SetLength(Rects,4*Columns+KeyDone+1);
    for var I := 0 to High(Rects) do
    begin
      var CellBox := Cell(I);
      var R := RectF(X+CellBox.Left*Width,Y+CellBox.Top*3.22*U,
        X+CellBox.Right*Width,Y+CellBox.Bottom*3.22*U);
      Rects[I] := R;
      R.Inflate(-0.14*U,-0.16*U);
      var K := I-4*Columns;
      if K = KeyDone then Tile(R,0.53,$386CE4EF)
      else if K>=0 then Tile(R,0.53,$1CFFFFFF)
      else Tile(R,0.53,$0EFFFFFF);
      if Hover=I then Tile(R,0.53,$24FFFFFF);
      if Focus=I then
      begin
        Tile(R,0.53,$24FFFFFF);
        Canvas.Stroke.Color := $FFE0FBFF;
        Canvas.Stroke.Thickness := Max(1,0.12*U);
        Canvas.DrawRect(PictureFocus(Control,R),0.53*U,0.53*U,AllCorners,1);
      end;
      Color := White;
      if (K=KeyDone) or ((K=KeyShift) and Upper) or (K=KeyLetters+Layer) then Color := Ice;
      var Size: Single := 1.25;
      if K>=0 then Size := 1.04;
      if K in [KeyShift,KeyErase] then Size := 1.42;
      R.Inflate(-0.26*U,0);
      LabelText(R,KeyLabel(I),Size,Color,False,(Focus=I) or (K>=0));
    end;
    Y := Y+20.1*U;
    var Hints := 'A  '+Translate('Select')+'      B  '+Translate('Back')+
      '      X  '+Translate('Backspace')+'      Y  '+Translate('Space')+
      '      L1 / R1  '+Translate('Cursor')+'      Start  '+Translate('Done');
    LabelText(RectF(X,Y,X+Width,Y+1.85*U),Hints,0.88,Muted,False,True);
  finally
    Canvas.RestoreState(Saved);
  end;
end;
