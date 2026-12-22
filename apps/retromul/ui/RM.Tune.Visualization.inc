procedure TTuneView.NextVisualization(Sender: TObject);
begin
  if FReady then
    ComboBoxVisualization.ItemIndex := (ComboBoxVisualization.ItemIndex + 1) mod ComboBoxVisualization.Count;
end;

procedure TTuneView.VisualizationChange(Sender: TObject);
begin
  if not FReady or (ComboBoxVisualization.ItemIndex < 0) then
    Exit;
  var Mode := TTuneVisualization(ComboBoxVisualization.ItemIndex);
  if Mode = FLibrary.Visualization then
    Exit;
  FLibrary.Visualization := Mode;
  MarkDirty;
  ResetSpectrum;
  if (FPlayer <> nil) and (FPlayer.Status.State in [TAudioPlayerState.Playing, TAudioPlayerState.Paused]) then
    UpdateSpectrum;
end;

procedure TTuneView.ResetSpectrum;
begin
  FBands := Default(TAudioSpectrum);
  FillChar(FStereoBands, SizeOf(FStereoBands), 0);
  FStereoPCM := Default(TAudioStereoWindow);
  FStereoLevels := Default(TAudioStereoLevels);
  FPeaks := Default(TAudioSpectrum);
  FillChar(FPeakHold, SizeOf(FPeakHold), 0);
  if FHistory <> nil then
    FHistory.Clear(ThemePanelColor);
  PaintBoxSpectrum.Repaint;
end;

procedure TTuneView.UpdateSpectrum;
var
  Target: TAudioSpectrum;
  Rate: Integer;
begin
  var Mode := FLibrary.Visualization;
  case Mode of
    TTuneVisualization.StereoBars, TTuneVisualization.StereoCurves:
      begin
        FPlayer.GetStereoVisualization(FStereoPCM, Rate);
        for var Channel := 0 to 1 do
        begin
          if Channel = 0 then
            AnalyzeSpectrum(FStereoPCM.Left, Rate, Target)
          else
            AnalyzeSpectrum(FStereoPCM.Right, Rate, Target);
          for var I := 0 to High(Target) do
            FStereoBands[Channel][I] := Max(Target[I], FStereoBands[Channel][I] * 0.78);
        end;
      end;
    TTuneVisualization.Phase, TTuneVisualization.Meters:
      begin
        FPlayer.GetStereoVisualization(FStereoPCM, Rate);
        AnalyzeStereo(FStereoPCM, FStereoLevels);
      end;
  else
    var Samples: TAudioPCMWindow;
    FPlayer.GetVisualization(Samples, Rate);
    if PictureActive and (Mode = TTuneVisualization.Curve) then FStereoPCM.Left := Samples;
    AnalyzeSpectrum(Samples, Rate, Target);
    for var I := 0 to High(Target) do
    begin
      FBands[I] := Max(Target[I], FBands[I] * 0.78);
      if Mode in [TTuneVisualization.Peaks, TTuneVisualization.Radial] then
      begin
        if FBands[I] >= FPeaks[I] then
        begin
          FPeaks[I] := FBands[I];
          FPeakHold[I] := 12;
        end
        else if FPeakHold[I] > 0 then
          Dec(FPeakHold[I])
        else
          FPeaks[I] := Max(FBands[I], FPeaks[I] - 0.015);
      end;
    end;
    if Mode = TTuneVisualization.Spectrogram then
    begin
      if FHistory = nil then
      begin
        FHistory := TBitmap.Create(AudioSpectrumBands, 128);
        FHistory.Clear(ThemePanelColor);
      end;
      var Pixels: TBitmapData;
      if FHistory.Map(TMapAccess.ReadWrite, Pixels) then
      try
        for var Y := FHistory.Height - 1 downto 1 do
          for var X := 0 to High(Target) do
            Pixels.SetPixel(X, Y, Pixels.GetPixel(X, Y - 1));
        for var X := 0 to High(Target) do
          Pixels.SetPixel(X, 0, InterpolateColor(ThemePanelColor, ThemeAccentColor, Target[X]));
      finally
        FHistory.Unmap(Pixels);
      end;
    end;
  end;
  PaintBoxSpectrum.Repaint;
end;

procedure TTuneView.SpectrumPaint(Sender: TObject; Canvas: TCanvas);
begin
  DrawSpectrum(Canvas, PaintBoxSpectrum.Width, PaintBoxSpectrum.Height);
end;

procedure TTuneView.DrawSpectrum(Canvas: TCanvas; W, H: Single);
var
  Step, X, Y, Level, CenterX, CenterY, Radius, Reach, Angle, Gain, Mid, Side: Single;
  I, Segment, Channel: Integer;
  Area, Curve: TPathData;
  Saved: TCanvasSaveState;

  function ChannelColor(Index: Integer): TAlphaColor;
  begin
    if Index = 0 then
      Result := ThemeAccentColor
    else
      Result := $FF61CBB7;
  end;

  function MeterLevel(Value: Single): Single;
  begin
    Result := EnsureRange((20 * Log10(Max(Value, 0.000001)) + 60) / 60, 0.0, 1.0);
  end;

  procedure Text(const Bounds: TRectF; const Caption: string; Color: TAlphaColor);
  begin
    Canvas.Fill.Color := Color;
    Canvas.Font.Size := 11;
    Canvas.FillText(Bounds, Caption, False, 1, [], TTextAlign.Leading, TTextAlign.Center);
  end;

begin
  if not FReady then
    Exit;
  var Mode := FLibrary.Visualization;
  if (W <= 0) or (H <= 0) then
    Exit;
  Saved := Canvas.SaveState;
  try
    if (Mode = TTuneVisualization.Spectrogram) and (FHistory <> nil) then
    begin
      Canvas.DrawBitmap(FHistory, RectF(0, 0, FHistory.Width, FHistory.Height),
        RectF(0, 0, W, H), 1);
      Exit;
    end;
    Canvas.Stroke.Kind := TBrushKind.Solid;
    Canvas.Stroke.Color := $20909090;
    Canvas.Stroke.Thickness := 1;
    Canvas.Fill.Kind := TBrushKind.Solid;
    if Mode = TTuneVisualization.StereoBars then
    begin
      Step := W / AudioSpectrumBands;
      for Channel := 0 to 1 do
      begin
        Canvas.Fill.Color := ChannelColor(Channel);
        for I := 0 to AudioSpectrumBands - 1 do
        begin
          X := I * Step;
          Level := FStereoBands[Channel][I] * Max(0.0, H / 2 - 14);
          Y := (Channel + 1) * H / 2;
          Canvas.FillRect(RectF(X + Step * 0.1, Y - Level,
              X + Step * 0.9, Y), 0, 0, AllCorners, 1);
        end;
        Text(RectF(4, Channel * H / 2, 90, Channel * H / 2 + 14),
          IfThen(Channel = 0, Translate('L · left'), Translate('R · right')), ChannelColor(Channel));
      end;
      Canvas.Stroke.Color := ThemeRaisedColor;
      Canvas.DrawLine(PointF(0, H / 2), PointF(W, H / 2), 1);
      Exit;
    end;
    if Mode = TTuneVisualization.StereoCurves then
    begin
      for I := 1 to 4 do
        Canvas.DrawLine(PointF(0, H * I / 4), PointF(W, H * I / 4), 1);
      Curve := TPathData.Create;
      try
        for Channel := 0 to 1 do
        begin
          Curve.Clear;
          for I := 0 to AudioSpectrumBands - 1 do
          begin
            X := I * W / (AudioSpectrumBands - 1);
            Y := H - FStereoBands[Channel][I] * Max(0.0, H - 18) - 2;
            if I = 0 then
              Curve.MoveTo(PointF(X, Y))
            else
              Curve.LineTo(PointF(X, Y));
          end;
          Canvas.Stroke.Color := ChannelColor(Channel);
          Canvas.Stroke.Thickness := 2;
          Canvas.DrawPath(Curve, 0.8);
        end;
      finally
        Curve.Free;
      end;
      Text(RectF(4, 0, 110, 16), Translate('L · left'), ChannelColor(0));
      Text(RectF(110, 0, 220, 16), Translate('R · right'), ChannelColor(1));
      Exit;
    end;
    if Mode = TTuneVisualization.Phase then
    begin
      CenterX := W * 0.3;
      CenterY := H / 2;
      Radius := Min(W * 0.27, H * 0.43);
      Canvas.Stroke.Color := ThemeRaisedColor;
      Canvas.DrawEllipse(RectF(CenterX - Radius, CenterY - Radius, CenterX + Radius, CenterY + Radius), 1);
      Canvas.DrawLine(PointF(CenterX - Radius, CenterY), PointF(CenterX + Radius, CenterY), 1);
      Canvas.DrawLine(PointF(CenterX, CenterY - Radius), PointF(CenterX, CenterY + Radius), 1);
      Gain := Max(FStereoLevels.Peak[0], FStereoLevels.Peak[1]);
      if Gain > 0.000001 then
        Gain := Radius / Gain
      else
        Gain := 0;
      Curve := TPathData.Create;
      try
        for I := 0 to AudioFFTSize - 1 do
        begin
          Mid := (FStereoPCM.Left[I] + FStereoPCM.Right[I]) * 0.5;
          Side := (FStereoPCM.Right[I] - FStereoPCM.Left[I]) * 0.5;
          X := CenterX + Side * Gain;
          Y := CenterY - Mid * Gain;
          if I = 0 then
            Curve.MoveTo(PointF(X, Y))
          else
            Curve.LineTo(PointF(X, Y));
        end;
        Canvas.Stroke.Color := $FF61CBB7;
        Canvas.Stroke.Thickness := 1;
        Canvas.DrawPath(Curve, 0.65);
      finally
        Curve.Free;
      end;
      Text(RectF(W * 0.58, 0, W, H * 0.25), Format(Translate('Correlation: %.2f'), [FStereoLevels.Correlation]), ThemeTextColor);
      X := W * 0.58;
      Reach := W * 0.39;
      Y := H * 0.4;
      Canvas.Stroke.Color := ThemeSecondaryTextColor;
      Canvas.DrawLine(PointF(X, Y), PointF(X + Reach, Y), 1);
      Level := X + (FStereoLevels.Correlation + 1) * 0.5 * Reach;
      Canvas.Fill.Color := $FF61CBB7;
      Canvas.FillEllipse(RectF(Level - 3, Y - 3, Level + 3, Y + 3), 1);
      Text(RectF(X, H * 0.45, X + 20, H * 0.65), '-1', ThemeSecondaryTextColor);
      Text(RectF(X + Reach * 0.5 - 3, H * 0.45, X + Reach * 0.5 + 15, H * 0.65), '0', ThemeSecondaryTextColor);
      Text(RectF(X + Reach - 15, H * 0.45, X + Reach, H * 0.65), '+1', ThemeSecondaryTextColor);
      Text(RectF(X, H * 0.68, W, H), Translate('Mono ↑  ·  antiphase ↔'), ThemeSecondaryTextColor);
      Exit;
    end;
    if Mode = TTuneVisualization.Meters then
    begin
      for Channel := 0 to 1 do
      begin
        X := W * 0.05;
        Reach := W * 0.9;
        Y := Channel * H / 2 + H * 0.22;
        Canvas.Fill.Color := ThemeRaisedColor;
        Canvas.FillRect(RectF(X, Y, X + Reach, Y + H * 0.16), 2, 2, AllCorners, 1);
        Canvas.Fill.Color := ChannelColor(Channel);
        Canvas.FillRect(RectF(X, Y, X + Reach * MeterLevel(FStereoLevels.RMS[Channel]), Y + H * 0.16), 2, 2, AllCorners, 1);
        Level := X + Reach * MeterLevel(FStereoLevels.Peak[Channel]);
        Canvas.Stroke.Color := $FFFFC45C;
        Canvas.Stroke.Thickness := 2;
        Canvas.DrawLine(PointF(Level, Y), PointF(Level, Y + H * 0.16), 1);
        Text(RectF(X, Channel * H / 2, W, Y), Format(Translate('%s   RMS %.1f dBFS   ·   peak %.1f dBFS'),
            [IfThen(Channel = 0, 'L', 'R'), 20 * Log10(Max(FStereoLevels.RMS[Channel], 0.000001)),
              20 * Log10(Max(FStereoLevels.Peak[Channel], 0.000001))]), ChannelColor(Channel));
      end;
      Exit;
    end;
    if Mode = TTuneVisualization.Radial then
    begin
      // Low frequencies start at twelve o'clock and advance clockwise.
      CenterX := W / 2;
      CenterY := H / 2;
      Radius := Min(W, H) * 0.18;
      Reach := Min(W, H) * 0.46 - Radius;
      Canvas.Stroke.Color := (ThemeAccentColor and $00FFFFFF) or $30000000;
      Canvas.DrawEllipse(RectF(CenterX - Radius, CenterY - Radius,
          CenterX + Radius, CenterY + Radius), 1);
      Canvas.Stroke.Thickness := Max(1.0, Min(4.0, Radius * 0.09));
      for I := 0 to AudioSpectrumBands - 1 do
      begin
        Angle := -Pi / 2 + I * 2 * Pi / AudioSpectrumBands;
        Level := FBands[I];
        Canvas.Stroke.Color := ThemeAccentColor;
        Canvas.DrawLine(PointF(CenterX + Cos(Angle) * Radius, CenterY + Sin(Angle) * Radius),
          PointF(CenterX + Cos(Angle) * (Radius + Max(1.0, Level * Reach)),
            CenterY + Sin(Angle) * (Radius + Max(1.0, Level * Reach))), 0.4 + Level * 0.6);
        Canvas.Fill.Color := ThemeTextColor;
        X := CenterX + Cos(Angle) * (Radius + FPeaks[I] * Reach);
        Y := CenterY + Sin(Angle) * (Radius + FPeaks[I] * Reach);
        if FPeaks[I] > 0 then
          Canvas.FillEllipse(RectF(X - 1, Y - 1, X + 1, Y + 1), 1);
      end;
      Exit;
    end;
    if Mode = TTuneVisualization.LED then
    begin
      // Two FFT bands per column; lit cells show the stronger of the pair.
      Step := W / (AudioSpectrumBands div 2);
      for I := 0 to AudioSpectrumBands div 2 - 1 do
      begin
        Level := Max(FBands[I * 2], FBands[I * 2 + 1]);
        X := I * Step;
        for Segment := 0 to 23 do
        begin
          Y := H - (Segment + 1) * H / 24;
          if (Segment + 1) / 24 > Level then
            Canvas.Fill.Color := ThemeRaisedColor
          else if Segment >= 21 then
            Canvas.Fill.Color := $FFFF7085
          else if Segment >= 17 then
            Canvas.Fill.Color := $FFFFC45C
          else
            Canvas.Fill.Color := $FF61CBB7;
          Canvas.FillRect(RectF(X + Step * 0.12, Y + H / 240,
              X + Step * 0.88, Y + H / 24 - H / 240), 0, 0, AllCorners, 1);
        end;
      end;
      Exit;
    end;
    if Mode <> TTuneVisualization.Bars then
      for I := 1 to 4 do
        Canvas.DrawLine(PointF(0, H * I / 4), PointF(W, H * I / 4), 1);
    Step := W / AudioSpectrumBands;
    Canvas.Fill.Kind := TBrushKind.Solid;
    Canvas.Fill.Color := ThemeAccentColor;
    if Mode = TTuneVisualization.Mirrored then
    begin
      Canvas.Stroke.Color := ThemeSecondaryTextColor;
      Canvas.DrawLine(PointF(0, H / 2), PointF(W, H / 2), 1);
      for I := 0 to AudioSpectrumBands - 1 do
      begin
        X := I * Step;
        Level := FBands[I] * Max(0.0, H / 2 - 2);
        Canvas.Fill.Color := ThemeAccentColor;
        Canvas.FillRect(RectF(X + Step * 0.1, H / 2 - Level,
            X + Step * 0.9, H / 2), 0, 0, AllCorners, 1);
        Canvas.Fill.Color := $FF61CBB7;
        Canvas.FillRect(RectF(X + Step * 0.1, H / 2,
            X + Step * 0.9, H / 2 + Level), 0, 0, AllCorners, 0.7);
      end;
      Exit;
    end;
    if Mode <> TTuneVisualization.Curve then
    begin
      for I := 0 to AudioSpectrumBands - 1 do
      begin
        X := I * Step;
        Y := H - Max(1.0, FBands[I] * (H - 4));
        Canvas.Fill.Color := ThemeAccentColor;
        Canvas.FillRect(RectF(X + Step * 0.1, Y, X + Step * 0.9, H), 0, 0, AllCorners, 1);
        if (Mode = TTuneVisualization.Peaks) and (FPeaks[I] > 0) then
        begin
          Y := Max(0.0, H - FPeaks[I] * (H - 4) - 2);
          Canvas.Fill.Color := ThemeTextColor;
          Canvas.FillRect(RectF(X + Step * 0.1, Y, X + Step * 0.9, Y + 2), 0, 0, AllCorners, 1);
        end;
      end;
    end
    else
    begin
      Area := TPathData.Create;
      Curve := TPathData.Create;
      try
        Area.MoveTo(PointF(0, H));
        for I := 0 to AudioSpectrumBands - 1 do
        begin
          X := I * W / (AudioSpectrumBands - 1);
          Y := H - Max(1.0, FBands[I] * (H - 4));
          Area.LineTo(PointF(X, Y));
          if I = 0 then
            Curve.MoveTo(PointF(X, Y))
          else
            Curve.LineTo(PointF(X, Y));
        end;
        Area.LineTo(PointF(W, H));
        Area.ClosePath;
        Canvas.Fill.Color := (ThemeAccentColor and $00FFFFFF) or $30000000;
        Canvas.FillPath(Area, 1);
        Canvas.Stroke.Color := ThemeAccentColor;
        Canvas.Stroke.Thickness := 2;
        Canvas.DrawPath(Curve, 1);
      finally
        Curve.Free;
        Area.Free;
      end;
    end;
  finally
    Canvas.RestoreState(Saved);
  end;
end;
