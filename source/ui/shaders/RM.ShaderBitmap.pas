unit RM.ShaderBitmap;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.Classes, System.IniFiles, System.Types, System.Math.Vectors, FMX.Types,
  FMX.Controls, FMX.Objects, FMX.Graphics, FMX.Types3D, FMX.DisplayLink,
  {$IFDEF LINUX}
  Core.Emulation.Types, RM.Vulkan.Compute, RM.Vulkan.FMX.Cairo,
  {$ENDIF}
  {$IFDEF MSWINDOWS}
  RM.BitmapShaders.D2D,
  {$ENDIF}
  RM.BitmapShaders, RM.BitmapShaderSurface, RM.ShaderParameters;

const
  FRAME_SCALE_STRETCH = -1;
  VIDEO_BACKEND_KEY = 'GraphicsBackend';

type
  TVideoBackend = (vbAutomatic, vbVulkan, vbFMX);

function FMXBackendName: string;

function ReadVideoBackend(Ini: TCustomIniFile): TVideoBackend;

// Align the final blit in physical canvas pixels, including fractional parent
// offsets and DPI. PixelSize is also the exact shader render-target size.
function AlignBitmapOutput(const Bounds: TRectF; const Matrix: TMatrix; Scale: Single; out PixelSize: TSize): TRectF;

// Follow real 60/120 Hz cadence, including panel clock drift. Other refresh
// rates retain an average 60 FPS target through phase accumulation.
function BitmapFrameDue(const Time, DeltaTime: Double; var NextFrameTime: Double): Boolean;

type
  // Optional session renderer. FrameBitmap resolves the unfiltered original
  // on demand when Linux is displaying a mapped or device-local frame.
  IBitmapPostProcessor = interface
    ['{0426FB19-0FF2-47CC-ACF4-63A21A693D22}']
    procedure InvalidateInput;
    procedure ResetHistory;
    function TryDraw(Index: Integer; const Region: TRect; const Canvas: TCanvas; const Dest: TRectF; const Size: TSize; Mode: TBitmapShaderMode; const Settings: TBitmapShaderSettings; Opacity, DeltaMS: Single; Dirty: Boolean): Boolean;
  end;

  // Owns Bitmap; changing Bitmap or Settings invalidates the cached GPU output.
  TShaderBitmap = class(TImage)
  private
    {$IFDEF LINUX}
    FCairoFrames: TCairoVideoFrames;
    FOriginal: TEmulationVideoFrame;
    FOriginalPost: IBitmapPostProcessor;
    {$ENDIF}
    FBackend: TVideoBackend;
    FPostProcessor: IBitmapPostProcessor;
    FPostProcessed: Boolean;
    FCustomVulkan: Boolean;
    FShaderParameters: TArray<TShaderParameter>;
    FParameterSection: string;
    FFilter: TBitmapShaderRenderer;
    FCanvasRenderer: TBitmapShaderCanvasRenderer;
    {$IFDEF MSWINDOWS}
    FD2DRenderer: TD2DBitmapShaderRenderer;
    {$ENDIF}
    FMode: TBitmapShaderMode;
    FFrameScale: Integer;
    FSettings: TBitmapShaderSettings;
    FDirty: Boolean;
    FOutput: TBitmap;
    FOutputWidth, FOutputHeight: Integer;
    FResponseTimer: TTimer;
    FResponseLink: IFMXDisplayLinkService;
    FResponseSubscribed: Boolean;
    FNextResponseTime: Double;
    FLastPaintMS, FResponseDeadlineMS: Double;
    FScreenRegions: TArray<TRect>;
    FSurfaces: TArray<TBitmapShaderSurface>;
    {$IFDEF LINUX}
    procedure ClearDirectFrame;
    {$ENDIF}
    procedure SetScreenRegions(const Value: TArray<TRect>);
    procedure ReleaseSurfaces;
    function ValidScreenRegions: Boolean;
    function OutputScale: Single;
    function FrameBounds(Scale: Single): TRectF;
    function ScreenBounds(Index: Integer; const Frame: TRectF; Scale: Single; out PixelSize: TSize): TRectF;
    {$IFDEF VULKAN_POST}
    function ParameterValues(Ini: TCustomIniFile): TArray<Single>;
    {$ENDIF}
    function UseOriginalOnFailure: Boolean;
    function PaintScreens: Boolean;
    procedure SetResponseClock(Enabled: Boolean);
    procedure ResponseFrame(const Time, DeltaTime: Double);
    procedure ResponseTimerTick(Sender: TObject);
    procedure WakeResponse;
    procedure EnsureShaderResources;
    procedure ReleaseShaderResources;
    procedure SetBackend(Value: TVideoBackend);
    {$IFDEF VULKAN_POST}
    function TryLoadVulkanShader(const FileName: string): Boolean;
    {$ENDIF}
    procedure SetMode(Value: TBitmapShaderMode);
    procedure SetSettings(const Value: TBitmapShaderSettings);
  protected
    procedure Paint; override;
    procedure DoChanged; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function FrameBitmap: TBitmap;
    {$IFDEF LINUX}
    function PresentCairo(const Display: IInterface; Buffer: TVulkanBuffer; const Video: TEmulationVideoFrame): Boolean;
    {$ENDIF}
    procedure InvalidateFrame;
    procedure ResetHistory;
    procedure LoadShaderFromFile(const FileName: string);
    function TryLoadConfiguredShader(const FileName: string; out Error: string; Ini: TCustomIniFile = nil): Boolean;
    procedure RefreshShaderParameters(Ini: TCustomIniFile);
    property ShaderParameters: TArray<TShaderParameter> read FShaderParameters;
    property ParameterSection: string read FParameterSection;
    procedure LoadSettings(Ini: TCustomIniFile);
    function TryGetFramePixel(X, Y: Single; out PixelX, PixelY: Integer): Boolean;
    property ScreenRegions: TArray<TRect> read FScreenRegions write SetScreenRegions;
    procedure EnsurePostProcessor;
    property Backend: TVideoBackend read FBackend write SetBackend;
    property PostProcessor: IBitmapPostProcessor read FPostProcessor write FPostProcessor;
    property CustomVulkan: Boolean read FCustomVulkan;
    property PostProcessed: Boolean read FPostProcessed;
    property Mode: TBitmapShaderMode read FMode write SetMode;
    property Settings: TBitmapShaderSettings read FSettings write SetSettings;
  end;

function ResolveShaderFileName(const FileName: string): string;

implementation

uses
  System.SysUtils, System.IOUtils, System.UITypes, System.Math,
  System.Diagnostics, FMX.Platform
  {$IFDEF VULKAN_POST}, RM.BitmapShaders.Vulkan, RM.ShaderCompute,
  RM.ShaderCompiler{$ENDIF}
  {$IFDEF IOS}, Core.Storage{$ENDIF};

function FMXBackendName: string;
begin
  var CanvasClass: TClass := TCanvasManager.DefaultCanvas;
  if CanvasClass = nil then
    Exit('FMX');
  // Use the active canvas, not the OS. GPU canvases delegate to an FMX context.
  var C := CanvasClass;
  while C <> nil do
  begin
    if C.ClassNameIs('TCustomCanvasD2D') then
      Exit('Direct2D');
    if C.ClassNameIs('TCanvasGdiPlus') then
      Exit('GDI+');
    if C.ClassNameIs('TCanvasQuartz') then
      Exit('Quartz');
    if C.ClassNameIs('TLinuxCanvas') then
      Exit('Cairo');
    if C.ClassNameIs('TSkCanvasCustom') then
      Exit('Skia');
    if C.ClassNameIs('TCustomCanvasGpu') then
    begin
      var Context := TContextManager.DefaultContextClass;
      if Context = nil then
        Break;
      var Name := Context.ClassName;
      if Name.Contains('Metal') then
        Exit('Metal');
      if Name.Contains('Android') or Name.Contains('IOS') then
        Exit('OpenGL ES');
      if Name.Contains('OpenGL') then
        Exit('OpenGL');
      if Name.Contains('DX11') then
        Exit('Direct3D 11');
      if Name.Contains('DX9') then
        Exit('Direct3D 9');
      Exit(Name);
    end;
    C := C.ClassParent;
  end;
  Result := CanvasClass.ClassName;
end;

function ReadVideoBackend(Ini: TCustomIniFile): TVideoBackend;
begin
  var Value := Ini.ReadString('Video', VIDEO_BACKEND_KEY, 'auto').Trim;
  if SameText(Value, 'fmx') then
    Exit(vbFMX);
  {$IFDEF VULKAN_POST}
  if SameText(Value, 'vulkan') then
    Exit(vbVulkan);
  {$ENDIF}
  Result := vbAutomatic;
end;

function ResolveShaderFileName(const FileName: string): string;
begin
  {$IFDEF ANDROID}
  if FileName.StartsWith('content://', True) then
    Exit(FileName);
  {$ENDIF}
  Result := FileName;
  if not System.IOUtils.TPath.IsPathRooted(Result) then
    Result := System.IOUtils.TPath.Combine(System.IOUtils.TPath.GetDocumentsPath, Result);
  {$IFDEF IOS}
  Result := NativeStoragePath(Result);
  {$ENDIF}
end;

function ClockMilliseconds: Double;
begin
  Result := TStopwatch.GetTimeStamp * (1000.0 / TStopwatch.Frequency);
end;

function BitmapFrameDue(const Time, DeltaTime: Double; var NextFrameTime: Double): Boolean;
var
  Period: Double;
  Divisor: Integer;
begin
  Result := False;
  if DeltaTime <= 0 then
    Exit;
  if (NextFrameTime = 0) or (Time - NextFrameTime > 0.25) then
    NextFrameTime := Time;
  if Time + 0.001 < NextFrameTime then
    Exit;
  Divisor := Max(1, Round(1 / (60 * DeltaTime)));
  Period := DeltaTime * Divisor;
  if Abs(Period - 1 / 60) < 0.002 then
    NextFrameTime := Time + Period
  else
    repeat
      NextFrameTime := NextFrameTime + 1 / 60
    until NextFrameTime > Time + 0.001;
  Result := True;
end;

function AlignBitmapOutput(const Bounds: TRectF; const Matrix: TMatrix; Scale: Single; out PixelSize: TSize): TRectF;
var
  SX, SY: Single;
begin
  Result := Bounds;
  PixelSize := TSize.Create(Max(1, Round(Bounds.Width * Scale)),
    Max(1, Round(Bounds.Height * Scale)));
  // Rotated/sheared controls retain normal FMX geometry.
  if (Abs(Matrix.m12) > 0.00001) or (Abs(Matrix.m21) > 0.00001) or
    (Matrix.m11 <= 0) or (Matrix.m22 <= 0) or (Scale <= 0) then
    Exit;
  SX := Matrix.m11 * Scale;
  SY := Matrix.m22 * Scale;
  PixelSize := TSize.Create(Max(1, Round(Bounds.Width * SX)),
    Max(1, Round(Bounds.Height * SY)));
  Result.Left := (Round((Bounds.Left * Matrix.m11 + Matrix.m31) * Scale) /
    Scale - Matrix.m31) / Matrix.m11;
  Result.Top := (Round((Bounds.Top * Matrix.m22 + Matrix.m32) * Scale) /
    Scale - Matrix.m32) / Matrix.m22;
  Result.Right := Result.Left + PixelSize.Width / SX;
  Result.Bottom := Result.Top + PixelSize.Height / SY;
end;

constructor TShaderBitmap.Create(AOwner: TComponent);
begin
  inherited;
  FSettings := TBitmapShaderSettings.Default;
  DisableInterpolation := True;
  FLastPaintMS := ClockMilliseconds;
  FDirty := True;
  HitTest := False;
end;

destructor TShaderBitmap.Destroy;
begin
  {$IFDEF LINUX}
  ClearDirectFrame;
  {$ENDIF}
  ReleaseShaderResources;
  inherited;
end;

procedure TShaderBitmap.EnsureShaderResources;
begin
  if FResponseTimer = nil then
  begin
    FResponseTimer := TTimer.Create(Self);
    FResponseTimer.Enabled := False;
    FResponseTimer.Interval := 16;
    FResponseTimer.OnTimer := ResponseTimerTick;
    WakeResponse;
  end;
end;

procedure TShaderBitmap.ReleaseShaderResources;
begin
  FPostProcessor := nil;
  FCustomVulkan := False;
  FShaderParameters := nil;
  FParameterSection := '';
  FPostProcessed := False;
  ReleaseSurfaces;
  SetResponseClock(False);
  FResponseLink := nil;
  FreeAndNil(FResponseTimer);
  FOutput := nil;
  FreeAndNil(FFilter);
  FreeAndNil(FCanvasRenderer);
  {$IFDEF MSWINDOWS}
  FreeAndNil(FD2DRenderer);
  {$ENDIF}
  FOutputWidth := 0;
  FOutputHeight := 0;
end;

{$IFDEF VULKAN_POST}
function TShaderBitmap.ParameterValues(Ini: TCustomIniFile): TArray<Single>;
begin
  SetLength(Result, Length(FShaderParameters));
  for var I := 0 to High(FShaderParameters) do
    Result[I] := FShaderParameters[I].ReadValue(Ini, FParameterSection);
end;
{$ENDIF}

procedure TShaderBitmap.RefreshShaderParameters(Ini: TCustomIniFile);
begin
  {$IFDEF VULKAN_POST}
  if not FCustomVulkan or (Length(FShaderParameters) = 0) then
    Exit;
  (FPostProcessor as IVulkanBitmapPostProcessor).SetParameterValues(ParameterValues(Ini));
  InvalidateFrame;
  {$ENDIF}
end;

function TShaderBitmap.TryLoadConfiguredShader(const FileName: string; out Error: string; Ini: TCustomIniFile): Boolean;
begin
  Error := '';
  try
    LoadShaderFromFile(ResolveShaderFileName(FileName));
    if Ini <> nil then
      RefreshShaderParameters(Ini);
    Result := True;
  except
    on E: Exception do
    begin
      // The graphics backend can reject a shader after allocating resources,
      // even when the previous mode was already Original.
      Error := E.Message;
      if Mode = TBitmapShaderMode.Original then
        ReleaseShaderResources
      else
        Mode := TBitmapShaderMode.Original;
      Result := False;
    end;
  end;
end;

procedure TShaderBitmap.LoadSettings(Ini: TCustomIniFile);
var
  Value, FileName: string;
  NextMode: TBitmapShaderMode;
  Options: TBitmapShaderSettings;
begin
  Backend := ReadVideoBackend(Ini);
  FFrameScale := Ini.ReadInteger('Video', 'FrameScale', 0);
  if (FFrameScale < FRAME_SCALE_STRETCH) or (FFrameScale > 10) then
    FFrameScale := 0;
  Value := Ini.ReadString('Shaders', 'Mode', 'off');
  NextMode := TBitmapShaderMode.Original;
  if SameText(Value, 'scanlines') then
    NextMode := TBitmapShaderMode.Scanlines
  else if SameText(Value, 'crt') then
    NextMode := TBitmapShaderMode.CRT
  else if SameText(Value, 'lcd') then
    NextMode := TBitmapShaderMode.LCD
  else if SameText(Value, 'color') then
    NextMode := TBitmapShaderMode.ColorCorrection;
  Options := TBitmapShaderSettings.Default;
  Options.ScanlineStrength := EnsureRange(Ini.ReadInteger('Shaders', 'Scanlines', 35), 0, 100) / 100;
  Options.Curvature := EnsureRange(Ini.ReadInteger('Shaders', 'Curvature', 8), 0, 30) / 100;
  Options.MaskStrength := EnsureRange(Ini.ReadInteger('Shaders', 'Mask', 65), 0, 100) / 100;
  Options.Glow := EnsureRange(Ini.ReadInteger('Shaders', 'Glow', 20), 0, 100) / 100;
  Options.LCDGridStrength := EnsureRange(Ini.ReadInteger('Shaders', 'LCDGrid', 35), 0, 100) / 100;
  Options.LCDResponseMS := EnsureRange(Ini.ReadInteger('Shaders', 'LCDResponseMS', 65), 0, 500);
  Options.Gamma := EnsureRange(Ini.ReadInteger('Shaders', 'Gamma', 100), 25, 400) / 100;
  Options.Saturation := EnsureRange(Ini.ReadInteger('Shaders', 'Saturation', 100), 0, 200) / 100;
  Options.Temperature := EnsureRange(Ini.ReadInteger('Shaders', 'Temperature', 100), 0, 200) / 100 - 1;
  Settings := Options;
  if SameText(Value, 'custom') then
  begin
    FileName := Ini.ReadString('Shaders', 'File', '').Trim;
    if FileName <> '' then
    begin
      // Only the settings preview reports shader errors. A game can always
      // use the original frame without changing the saved preference.
      var ShaderError: string;
      if TryLoadConfiguredShader(FileName, ShaderError, Ini) then
        NextMode := TBitmapShaderMode.Custom;
    end;
  end;
  Mode := NextMode;
  ResetHistory;
end;

{$IFDEF LINUX}
procedure TShaderBitmap.ClearDirectFrame;
begin
  FreeAndNil(FCairoFrames);
  FOriginal := Default(TEmulationVideoFrame);
  FOriginalPost := nil;
end;

function TShaderBitmap.PresentCairo(const Display: IInterface; Buffer: TVulkanBuffer; const Video: TEmulationVideoFrame): Boolean;
begin
  Result := False;
  var Post: IVulkanBitmapPostProcessor;
  if Supports(FPostProcessor, IVulkanBitmapPostProcessor, Post) then
  begin
    if not Assigned(Video.LoadPixels) and (Video.Frame.Pixels = nil) then
      Exit;
    if not Post.CopyDirect(Display, Buffer, Video.Frame.Width, Video.Frame.Height, Video.DirectSurface) then
      Exit;
    FreeAndNil(FCairoFrames);
    FOriginal := Video;
    FOriginalPost := FPostProcessor;
  end
  else
  begin
    if FMode <> TBitmapShaderMode.Original then
      Exit;
    if FCairoFrames = nil then
      FCairoFrames := TCairoVideoFrames.Create;
    try
      FCairoFrames.Submit(Display, Buffer, Video.DirectSurface, Video.Frame.Width, Video.Frame.Height);
    except
      FreeAndNil(FCairoFrames);
      raise;
    end;
    FOriginal := Default(TEmulationVideoFrame);
    FOriginalPost := nil;
  end;
  Result := True;
end;
{$ENDIF}

function TShaderBitmap.FrameBitmap: TBitmap;
begin
  Result := Bitmap;
  {$IFDEF LINUX}
  if FCairoFrames <> nil then
  begin
    // Unmap can synchronously trigger DoChanged.
    var Frames := FCairoFrames;
    FCairoFrames := nil;
    try
      Frames.CopyTo(Result);
    finally
      Frames.Free;
    end;
  end
  else if FOriginalPost <> nil then
  begin
    FOriginal.ResolvePixels;
    var Pixels := FOriginal.Frame.Pixels;
    var Data: TBitmapData;
    if (Length(Pixels) < Result.Width * Result.Height) or not Result.Map(TMapAccess.Write, Data) then
      raise EInvalidOperation.Create('Cannot resolve original video frame');
    try
      for var Y := 0 to Result.Height - 1 do
        System.Move(Pixels[Y * Result.Width], Data.GetScanline(Y)^, Result.Width * 4);
    finally
      Result.Unmap(Data);
    end;
    ClearDirectFrame;
  end;
  {$ENDIF}
end;

procedure TShaderBitmap.InvalidateFrame;
begin
  FDirty := True;
  for var Surface in FSurfaces do
    Surface.Invalidate;
  if FCanvasRenderer <> nil then
    FCanvasRenderer.InvalidateInput;
  WakeResponse;
  Repaint;
end;

procedure TShaderBitmap.WakeResponse;
begin
  if FResponseTimer = nil then
    Exit;
  FResponseDeadlineMS := ClockMilliseconds + Min(FSettings.LCDResponseMS, 500) * 8;
  SetResponseClock((FMode = TBitmapShaderMode.LCD) and
    (FSettings.LCDResponseMS > 0) and not Bitmap.IsEmpty);
end;

procedure TShaderBitmap.SetResponseClock(Enabled: Boolean);
begin
  if FResponseSubscribed and not Enabled then
  begin
    FResponseLink.Unsubscribe(ResponseFrame);
    FResponseSubscribed := False;
  end;
  if FResponseTimer <> nil then
    FResponseTimer.Enabled := False;
  if not Enabled then
    Exit;
  if FResponseLink = nil then
    TPlatformServices.Current.SupportsPlatformService(IFMXDisplayLinkService, FResponseLink);
  if FResponseLink <> nil then
  begin
    if not FResponseSubscribed then
    begin
      FNextResponseTime := 0;
      FResponseLink.Subscribe(ResponseFrame);
      FResponseSubscribed := True;
    end;
  end
  else
    FResponseTimer.Enabled := True;
end;

procedure TShaderBitmap.ResponseFrame(const Time, DeltaTime: Double);
begin
  if BitmapFrameDue(Time, DeltaTime, FNextResponseTime) then
    ResponseTimerTick(nil);
end;

procedure TShaderBitmap.ResponseTimerTick(Sender: TObject);
begin
  if ClockMilliseconds >= FResponseDeadlineMS then
  begin
    SetResponseClock(False);
    if FPostProcessor <> nil then
      FPostProcessor.ResetHistory;
    if FFilter <> nil then
      FFilter.ResetHistory;
    if FCanvasRenderer <> nil then
      FCanvasRenderer.ResetHistory;
    {$IFDEF MSWINDOWS}
    if FD2DRenderer <> nil then
      FD2DRenderer.ResetHistory;
    {$ENDIF}
    for var Surface in FSurfaces do
      Surface.ResetHistory;
  end;
  FDirty := True;
  Repaint;
end;

procedure TShaderBitmap.ResetHistory;
begin
  if FPostProcessor <> nil then
    FPostProcessor.ResetHistory;
  for var Surface in FSurfaces do
    Surface.ResetHistory;
  if FFilter <> nil then
    FFilter.ResetHistory;
  if FCanvasRenderer <> nil then
    FCanvasRenderer.ResetHistory;
  {$IFDEF MSWINDOWS}
  if FD2DRenderer <> nil then
    FD2DRenderer.ResetHistory;
  {$ENDIF}
  FLastPaintMS := ClockMilliseconds;
  InvalidateFrame;
end;

procedure TShaderBitmap.SetBackend(Value: TVideoBackend);
begin
  if FBackend = Value then
    Exit;
  ReleaseShaderResources;
  FBackend := Value;
  FMode := TBitmapShaderMode.Original;
  InvalidateFrame;
end;

procedure TShaderBitmap.EnsurePostProcessor;
begin
  {$IFDEF VULKAN_POST}
  if (FPostProcessor = nil) and (FBackend <> vbFMX) and
    ((FMode in [TBitmapShaderMode.Scanlines..TBitmapShaderMode.ColorCorrection]) or
    ((FMode = TBitmapShaderMode.Original) and (FBackend = vbVulkan))) then
    FPostProcessor := CreateVulkanPostProcessor;
  {$ENDIF}
end;

{$IFDEF VULKAN_POST}
function TShaderBitmap.TryLoadVulkanShader(const FileName: string): Boolean;
begin
  var Code: TArray<Cardinal>;
  var Params: TArray<TShaderParameter>;
  Result := TryLoadPixelCode(FileName, Code, Params);
  if Result then
  begin
    var Values: TArray<Single>;
    SetLength(Values, Length(Params));
    for var I := 0 to High(Params) do
      Values[I] := Params[I].Initial;
    var Post := CreateCustomPostProcessor(Code, Values);
    ReleaseShaderResources;
    Mode := TBitmapShaderMode.Custom;
    FPostProcessor := Post;
    FCustomVulkan := True;
    FShaderParameters := Params;
    if Length(Params) > 0 then
      FParameterSection := ShaderParameterSection(FileName);
    InvalidateFrame;
  end;
end;
{$ENDIF}

procedure TShaderBitmap.LoadShaderFromFile(const FileName: string);
begin
  {$IFDEF VULKAN_POST}
  if FBackend <> vbFMX then
  try
    if TryLoadVulkanShader(FileName) then
      Exit;
    if FBackend = vbVulkan then
      raise EBitmapShaderCompileError.Create('This shader has no Vulkan variant.');
  except
    // A bundle may include a native FMX variant alongside its Vulkan shader.
    on E: Exception do
      if (FBackend <> vbAutomatic) or (ShaderExtension(FileName) <> '.json') then
        raise;
  end;
  {$ENDIF}
  if FCustomVulkan then
    ReleaseShaderResources;
  EnsureShaderResources;
  if FFilter = nil then
    FFilter := TBitmapShaderRenderer.Create;
  FFilter.LoadCustomShader(FileName);
  if FCanvasRenderer <> nil then
    FCanvasRenderer.LoadCanvasShader(FFilter.CustomShader);
  Mode := TBitmapShaderMode.Custom;
  InvalidateFrame;
end;

procedure TShaderBitmap.DoChanged;
begin
  {$IFDEF LINUX}
  ClearDirectFrame;
  {$ENDIF}
  if FPostProcessor <> nil then
    FPostProcessor.InvalidateInput;
  inherited;
  if (FMode <> TBitmapShaderMode.Original) or (Length(FScreenRegions) <> 0) then
    InvalidateFrame;
end;

procedure TShaderBitmap.SetMode(Value: TBitmapShaderMode);
begin
  if FMode <> Value then
  begin
    if FPostProcessor <> nil then
      FPostProcessor.ResetHistory;
    if FCustomVulkan or (Value = TBitmapShaderMode.Custom) then
    begin
      FPostProcessor := nil;
      FCustomVulkan := False;
      FShaderParameters := nil;
      FParameterSection := '';
    end;
    if Value = TBitmapShaderMode.Original then
      ReleaseShaderResources;
    FMode := Value;
    for var Surface in FSurfaces do
      Surface.ResetHistory;
    if FFilter <> nil then
      FFilter.ResetHistory;
    if FCanvasRenderer <> nil then
      FCanvasRenderer.ResetHistory;
    {$IFDEF MSWINDOWS}
    if FD2DRenderer <> nil then
      FD2DRenderer.ResetHistory;
    {$ENDIF}
    InvalidateFrame;
  end;
end;

procedure TShaderBitmap.SetSettings(const Value: TBitmapShaderSettings);
begin
  FSettings := Value;
  InvalidateFrame;
end;

procedure TShaderBitmap.ReleaseSurfaces;
begin
  for var Surface in FSurfaces do
    Surface.Free;
  FSurfaces := nil;
end;

procedure TShaderBitmap.SetScreenRegions(const Value: TArray<TRect>);
begin
  var Same := Length(Value) = Length(FScreenRegions);
  if Same then
    for var I := 0 to High(Value) do
      if Value[I] <> FScreenRegions[I] then
      begin
        Same := False;
        Break;
      end;
  if Same then
    Exit;
  ReleaseSurfaces;
  FScreenRegions := Copy(Value);
  ResetHistory;
end;

function TShaderBitmap.ValidScreenRegions: Boolean;
begin
  Result := False;
  if (Length(FScreenRegions) = 0) or Bitmap.IsEmpty or (Width <= 0) or (Height <= 0) then
    Exit;
  for var Bounds in FScreenRegions do
    if (Bounds.Left < 0) or (Bounds.Top < 0) or (Bounds.Right > Bitmap.Width) or
      (Bounds.Bottom > Bitmap.Height) or (Bounds.Width <= 0) or (Bounds.Height <= 0) then
      Exit;
  Result := True;
end;

function TShaderBitmap.OutputScale: Single;
begin
  Result := 1;
  if Scene <> nil then
    Result := Scene.GetSceneScale;
end;

function TShaderBitmap.FrameBounds(Scale: Single): TRectF;
begin
  if FFrameScale = FRAME_SCALE_STRETCH then
    Exit(LocalRect);

  var Fit := Min(Width / Bitmap.Width, Height / Bitmap.Height);
  if FFrameScale > 0 then
  begin
    // At 1x, one source pixel occupies one physical output pixel.
    var PixelFit := Fit * Scale;
    if PixelFit >= 1 then
      Fit := Min(FFrameScale, Floor(PixelFit)) / Scale;
  end;
  Result := RectF(0, 0, Bitmap.Width * Fit, Bitmap.Height * Fit);
  Result.Offset((Width - Result.Width) * 0.5, (Height - Result.Height) * 0.5);
end;

function TShaderBitmap.ScreenBounds(Index: Integer; const Frame: TRectF; Scale: Single; out PixelSize: TSize): TRectF;
begin
  var SX := Frame.Width / Bitmap.Width;
  var SY := Frame.Height / Bitmap.Height;
  var Bounds := FScreenRegions[Index];
  Result := RectF(Frame.Left + Bounds.Left * SX, Frame.Top + Bounds.Top * SY,
    Frame.Left + Bounds.Right * SX, Frame.Top + Bounds.Bottom * SY);
  Result := AlignBitmapOutput(Result, AbsoluteMatrix, Scale, PixelSize);
end;

function TShaderBitmap.TryGetFramePixel(X, Y: Single; out PixelX, PixelY: Integer): Boolean;
begin
  Result := False;
  PixelX := -1;
  PixelY := -1;
  if (X < 0) or (Y < 0) or (X >= Width) or (Y >= Height) or Bitmap.IsEmpty then
    Exit;
  var Scale := OutputScale;
  var Frame := FrameBounds(Scale);
  if Length(FScreenRegions) <> 0 then
  begin
    if not ValidScreenRegions then
      Exit;
    for var I := 0 to High(FScreenRegions) do
    begin
      var Size: TSize;
      var Bounds := ScreenBounds(I, Frame, Scale, Size);
      if (X < Bounds.Left) or (Y < Bounds.Top) or (X >= Bounds.Right) or (Y >= Bounds.Bottom) then
        Continue;
      var U := (X - Bounds.Left) / Bounds.Width;
      var V := (Y - Bounds.Top) / Bounds.Height;
      if FMode = TBitmapShaderMode.CRT then
      begin
        // Match the shader's output-to-source warp within this screen only.
        var PX := U * 2 - 1;
        var PY := V * 2 - 1;
        var Curve := EnsureRange(FSettings.Curvature, 0.0, 0.3);
        U := (PX * (1 + Curve * PY * PY) + 1) * 0.5;
        V := (PY * (1 + Curve * PX * PX) + 1) * 0.5;
        if (U < 0) or (V < 0) or (U >= 1) or (V >= 1) then
          Exit;
      end;
      PixelX := FScreenRegions[I].Left + Min(FScreenRegions[I].Width - 1, Floor(U * FScreenRegions[I].Width));
      PixelY := FScreenRegions[I].Top + Min(FScreenRegions[I].Height - 1, Floor(V * FScreenRegions[I].Height));
      Exit(True);
    end;
    Exit;
  end;
  if (FFrameScale <> 0) or (FMode <> TBitmapShaderMode.Original) {$IFDEF LINUX} or (FCairoFrames <> nil){$ENDIF} then
  begin
    var Size: TSize;
    Frame := AlignBitmapOutput(Frame, AbsoluteMatrix, Scale, Size);
  end;
  if not Frame.Contains(PointF(X, Y)) then
    Exit;
  PixelX := Min(Bitmap.Width - 1, Floor((X - Frame.Left) / Frame.Width * Bitmap.Width));
  PixelY := Min(Bitmap.Height - 1, Floor((Y - Frame.Top) / Frame.Height * Bitmap.Height));
  Result := True;
end;

function TShaderBitmap.UseOriginalOnFailure: Boolean;
begin
  Result := FCustomVulkan or (FBackend = vbVulkan);
end;

function TShaderBitmap.PaintScreens: Boolean;
begin
  Result := ValidScreenRegions;
  if not Result then
    Exit;
  if FMode <> TBitmapShaderMode.Original then
    EnsureShaderResources;
  Canvas.Fill.Color := TAlphaColors.Black;
  Canvas.FillRect(LocalRect, 0, 0, [], AbsoluteOpacity);
  if Length(FSurfaces) <> Length(FScreenRegions) then
  begin
    ReleaseSurfaces;
    SetLength(FSurfaces, Length(FScreenRegions));
    for var I := 0 to High(FSurfaces) do
      FSurfaces[I] := TBitmapShaderSurface.Create;
    FDirty := True;
  end;
  var NowMS := ClockMilliseconds;
  var Custom: TContextShader := nil;
  if FFilter <> nil then
    Custom := FFilter.CustomShader;
  var Scale := Canvas.Scale;
  var Frame := FrameBounds(Scale);
  var PreviousPost := FPostProcessed;
  FPostProcessed := False;
  for var I := 0 to High(FSurfaces) do
  begin
    var Size: TSize;
    var Bounds := ScreenBounds(I, Frame, Scale, Size);
    if (FPostProcessor <> nil) and FPostProcessor.TryDraw(I, FScreenRegions[I],
      Canvas, Bounds, Size, FMode, FSettings, AbsoluteOpacity, Max(0.0, NowMS - FLastPaintMS), FDirty) then
    begin
      FPostProcessed := True;
      Continue;
    end;
    {$IFDEF LINUX}
    if (FCairoFrames <> nil) and FCairoFrames.Draw(Canvas, TRectF.Create(FScreenRegions[I]),
      Bounds, AbsoluteOpacity, DisableInterpolation) then
      Continue;
    FrameBitmap;
    {$ENDIF}
    if UseOriginalOnFailure then
    begin
      Canvas.DrawBitmap(Bitmap, TRectF.Create(FScreenRegions[I]), Bounds, AbsoluteOpacity, DisableInterpolation);
      Continue;
    end;
    if FDirty or PreviousPost then
      FSurfaces[I].UpdateSource(Bitmap, FScreenRegions[I]);
    FSurfaces[I].Draw(Canvas, Bounds, Size, FMode, FSettings, AbsoluteOpacity,
        Max(0.0, NowMS - FLastPaintMS), Custom, DisableInterpolation);
  end;
  FLastPaintMS := NowMS;
  FDirty := False;
end;

procedure TShaderBitmap.Paint;
var
  Dest: TRectF;
  W, H: Integer;
  PixelSize: TSize;
  NowMS: Double;
begin
  {$IFDEF VULKAN_POST}
  // A settings preview and a paused game may have no fresh frame to upload.
  EnsurePostProcessor;
  {$IFDEF LINUX}
  if ((FOriginalPost <> nil) and (FOriginalPost <> FPostProcessor)) or
    ((FCairoFrames <> nil) and ((FPostProcessor <> nil) or (FMode <> TBitmapShaderMode.Original))) then
    FrameBitmap;
  {$ENDIF}
  var Post: IVulkanBitmapPostProcessor;
  if Supports(FPostProcessor, IVulkanBitmapPostProcessor, Post) then
    Post.PrepareBitmap(Bitmap, not DisableInterpolation);
  {$ENDIF}
  if PaintScreens then
    Exit;
  var PreviousPost := FPostProcessed;
  FPostProcessed := False;
  {$IFDEF LINUX}
  if FCairoFrames <> nil then
  begin
    if Bitmap.IsEmpty or (Width <= 0) or (Height <= 0) then
      Exit;
    Dest := AlignBitmapOutput(FrameBounds(Canvas.Scale), Canvas.Matrix, Canvas.Scale, PixelSize);
    if FCairoFrames.Draw(Canvas, Bitmap.BoundsF, Dest, AbsoluteOpacity, DisableInterpolation) then
      Exit;
    FrameBitmap;
  end;
  {$ENDIF}
  if (FMode = TBitmapShaderMode.Original) and (FFrameScale = 0) and (FPostProcessor = nil) then
  begin
    inherited;
    Exit;
  end;
  Canvas.Fill.Color := TAlphaColors.Black;
  Canvas.FillRect(LocalRect, 0, 0, [], AbsoluteOpacity);
  if Bitmap.IsEmpty or (Width <= 0) or (Height <= 0) then
    Exit;
  Dest := AlignBitmapOutput(FrameBounds(Canvas.Scale), Canvas.Matrix, Canvas.Scale, PixelSize);
  if (FMode = TBitmapShaderMode.Original) and (FPostProcessor = nil) then
  begin
    Canvas.DrawBitmap(Bitmap, RectF(0, 0, Bitmap.Width, Bitmap.Height), Dest,
      AbsoluteOpacity, DisableInterpolation);
    Exit;
  end;
  EnsureShaderResources;
  W := PixelSize.Width;
  H := PixelSize.Height;
  NowMS := ClockMilliseconds;

  if (FPostProcessor <> nil) and FPostProcessor.TryDraw(0, Bitmap.Bounds, Canvas,
    Dest, PixelSize, FMode, FSettings, AbsoluteOpacity, Max(0.0, NowMS - FLastPaintMS), FDirty) then
  begin
    FLastPaintMS := NowMS;
    FDirty := False;
    FPostProcessed := True;
    Exit;
  end;
  {$IFDEF LINUX}
  FrameBitmap;
  {$ENDIF}
  if UseOriginalOnFailure then
  begin
    Canvas.DrawBitmap(Bitmap, Bitmap.BoundsF, Dest, AbsoluteOpacity, DisableInterpolation);
    Exit;
  end;
  if PreviousPost then
    FDirty := True;

  if (FCanvasRenderer <> nil) and not FCanvasRenderer.SupportsCanvas(Canvas) then
    FreeAndNil(FCanvasRenderer);
  if FCanvasRenderer = nil then
  begin
    FCanvasRenderer := TBitmapShaderCanvasRenderer.CreateForCanvas(Canvas);
    if (FCanvasRenderer <> nil) and (FMode = TBitmapShaderMode.Custom) and
      (FFilter <> nil) and (FFilter.CustomShader <> nil) then
      FCanvasRenderer.LoadCanvasShader(FFilter.CustomShader);
  end;
  if (FCanvasRenderer <> nil) and FCanvasRenderer.DrawToCanvas(Bitmap, Canvas, Dest, PixelSize, FMode, FSettings,
    AbsoluteOpacity, Max(0.0, NowMS - FLastPaintMS)) then
  begin
    FLastPaintMS := NowMS;
    FDirty := False;
    Exit;
  end;
  if FFilter = nil then
    FFilter := TBitmapShaderRenderer.Create;
  if FFilter.Draw(Bitmap, Canvas, Dest, PixelSize, FMode, FSettings,
    AbsoluteOpacity, Max(0.0, NowMS - FLastPaintMS), FDirty) then
  begin
    FLastPaintMS := NowMS;
    FDirty := False;
    Exit;
  end;
  {$IFDEF MSWINDOWS}
  if FD2DRenderer = nil then
    FD2DRenderer := TD2DBitmapShaderRenderer.Create;
  if FD2DRenderer.Draw(Bitmap, Canvas, Dest, PixelSize, FMode, FSettings,
    AbsoluteOpacity, Max(0.0, NowMS - FLastPaintMS), FDirty, FFilter.CustomShader) then
  begin
    FLastPaintMS := NowMS;
    FDirty := False;
    Exit;
  end;
  {$ENDIF}
  // Raster/export canvases still require a bitmap result.
  if FDirty or (W <> FOutputWidth) or (H <> FOutputHeight) then
  begin
    NowMS := ClockMilliseconds;
    FOutput := FFilter.Render(Bitmap, W, H, FMode, FSettings,
      Max(0.0, NowMS - FLastPaintMS));
    FLastPaintMS := NowMS;
    FOutputWidth := W;
    FOutputHeight := H;
    FDirty := False;
  end;
  Canvas.DrawBitmap(FOutput, TRectF.Create(0, 0, FOutput.Width, FOutput.Height),
    Dest, AbsoluteOpacity, True);
end;

end.

