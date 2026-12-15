unit RM.BitmapShaders.Vulkan;

interface

uses
  System.Types, System.UITypes, FMX.Graphics, RM.BitmapShaders, RM.ShaderBitmap,
  Core.Emulation.Types, Core.Emulation.Vulkan, RM.Vulkan.Compute;

type
  IVulkanBitmapPostProcessor = interface(IBitmapPostProcessor)
    ['{BB01FE41-5254-48CC-9398-942B1645138C}']
    procedure Upload(const Pixels: TArray<TAlphaColor>; Width, Height: Integer);
    function CopyDirect(const Display: IInterface; Buffer: TVulkanBuffer; Width, Height: Integer; const Surface: IEmulationVideoSurface = nil): Boolean;
    function LastError: string;
    function IsCustom: Boolean;
    function UsesSharedTexture: Boolean;
    procedure SetParameterValues(const Values: TArray<Single>);
    procedure PrepareBitmap(Bitmap: TBitmap; Linear: Boolean);
  end;

function CreateVulkanPostProcessor: IVulkanBitmapPostProcessor;

function CreateCustomPostProcessor(const Code: TArray<Cardinal>; const Values: TArray<Single>): IVulkanBitmapPostProcessor;

implementation

uses
  System.SysUtils, System.Math, FMX.Types, RM.BitmapShaders.Compute,
  {$IFDEF LINUX}RM.Vulkan.FMX.Cairo, {$ENDIF}
  RM.Vulkan.Loader, RM.Vulkan.Bindings, RM.Vulkan.FMX.Presentation;

type
  // Scalar fields match the shader's push block in declaration order.
  TParameters = record
    Base, Stride, Width, Height, OutWidth, OutHeight, Mode, Pass: Integer;
    Lines, Curve, Mask, Glow, Grid, Weight, InverseGamma, Saturation, Temperature: Single;
  end;

  TScreen = class
    Region: TRect;
    History, Output: TVulkanBuffer;
    HistoryValid, Valid: Boolean;
    Bitmap: TBitmap;
    Bridge: TVideoTexture;
    destructor Destroy; override;
    procedure Resize(Device: TVulkanCompute; const Size: TSize);
    procedure Publish(Commands: TVulkanCommands);
    procedure CopyToBitmap;
  end;

  // One device, pipeline and unscaled input per session, even for an atlas.
  // The host serializes calls on the UI thread. No borrowed frame survives Upload/CopyDirect.
  TVulkanPostProcessor = class(TInterfacedObject, IVulkanBitmapPostProcessor)
  private
    FDevice: TVulkanCompute;
    FQueue: IEmulationVulkanQueue;
    FCommands: TVulkanCommands;
    FKernel: TVulkanKernel;
    FInput, FParameterBuffer: TVulkanBuffer;
    FDirectBuffer: TVulkanBuffer;
    FSurface: IEmulationVideoSurface;
    FValues: TArray<Single>;
    FValuesDirty: Boolean;
    FWidth, FHeight: Integer;
    FReady, FLinear: Boolean;
    FCode: TArray<Cardinal>;
    FScreens: TArray<TScreen>;
    FError: string;
    procedure EnsureKernel;
    procedure ReleaseDevice;
    procedure Disable(const E: Exception);
    procedure Prepare(Width, Height: Integer; NeedInput: Boolean = True);
    procedure Render(Screen: TScreen; const Size: TSize; Mode: TBitmapShaderMode; const Settings: TBitmapShaderSettings; DeltaMS: Single);
  public
    destructor Destroy; override;
    procedure InvalidateInput;
    procedure ResetHistory;
    procedure Upload(const Pixels: TArray<TAlphaColor>; Width, Height: Integer);
    function CopyDirect(const Display: IInterface; Buffer: TVulkanBuffer; Width, Height: Integer; const Surface: IEmulationVideoSurface = nil): Boolean;
    function TryDraw(Index: Integer; const Region: TRect; const Canvas: TCanvas; const Dest: TRectF; const Size: TSize; Mode: TBitmapShaderMode; const Settings: TBitmapShaderSettings; Opacity, DeltaMS: Single; Dirty: Boolean): Boolean;
    function LastError: string;
    function IsCustom: Boolean;
    function UsesSharedTexture: Boolean;
    procedure SetParameterValues(const Values: TArray<Single>);
    procedure PrepareBitmap(Bitmap: TBitmap; Linear: Boolean);
  end;

function CreateVulkanPostProcessor: IVulkanBitmapPostProcessor;
begin
  Result := TVulkanPostProcessor.Create;
end;

function CreateCustomPostProcessor(const Code: TArray<Cardinal>; const Values: TArray<Single>): IVulkanBitmapPostProcessor;
begin
  var Post := TVulkanPostProcessor.Create;
  Result := Post;
  Post.FCode := Code;
  Post.FValues := Values;
  // Validate the pipeline while the settings preview can still report errors.
  Post.Prepare(1, 1);
  Post.EnsureKernel;
end;

function TVulkanPostProcessor.UsesSharedTexture: Boolean;
begin
  Result := False;
  for var Screen in FScreens do
    if Screen <> nil then
    begin
      if Screen.Bridge = nil then
        Exit(False);
      Result := True;
    end;
end;

function TVulkanPostProcessor.IsCustom: Boolean;
begin
  Result := Length(FCode) <> 0;
end;

procedure TVulkanPostProcessor.SetParameterValues(const Values: TArray<Single>);
begin
  if Length(Values) <> Length(FValues) then
    raise EArgumentException.Create('Shader parameter count changed');
  FValues := Values;
  FValuesDirty := True;
  ResetHistory;
end;

procedure TVulkanPostProcessor.EnsureKernel;
begin
  if FKernel <> nil then
    Exit;
  if IsCustom then
  begin
    if Length(FValues) <> 0 then
    begin
      FParameterBuffer := FDevice.CreateBuffer(Length(FValues) * SizeOf(Single), vbkShared);
      FValuesDirty := True;
    end;
    FKernel := FDevice.CreateKernel(FCode, 2 + Ord(FParameterBuffer <> nil), SizeOf(TParameters));
  end
  else
    FKernel := FDevice.CreateKernel(BitmapShaderCode, 3, SizeOf(TParameters));
end;

function BufferSize(Device: TVulkanCompute; Width, Height: Integer): Cardinal;
begin
  if (Width <= 0) or (Height <= 0) or
    (Int64(Width) * Height > Min(Cardinal(MaxInt), Device.Properties.limits.maxStorageBufferRange) div 4) then
    raise EVulkanError.Create('Video surface exceeds the device storage buffer limit');
  Result := Width * Height * 4;
end;

destructor TScreen.Destroy;
begin
  Bridge.Free;
  Bitmap.Free;
  Output.Free;
  History.Free;
  inherited;
end;

procedure TScreen.Resize(Device: TVulkanCompute; const Size: TSize);
begin
  var Bytes := BufferSize(Device, Size.Width, Size.Height);
  Valid := False;
  FreeAndNil(Bridge);
  FreeAndNil(Output);
  if Bitmap = nil then
    Bitmap := TBitmap.Create;
  Bitmap.SetSize(Size.Width, Size.Height);
  if Device.Presentation {$IFDEF LINUX} and (Device.PresentationId <> VulkanMappedPresentation){$ENDIF} then
  try
    Bridge := CreateVideoTexture(Bitmap, Device);
  except
    on EVulkanError do
      Bridge := nil;
    on EInvalidCast do
      Bridge := nil;
  end;
  if Bridge <> nil then
    Output := Device.CreateBuffer(Bytes, vbkDevice)
  else
    Output := Device.CreateBuffer(Bytes, vbkReadback);
end;

procedure TScreen.Publish(Commands: TVulkanCommands);
begin
  if Bridge <> nil then
  try
    Bridge.CopyFromComputeBuffer(Output);
    Valid := True;
    Exit;
  except
    on EVulkanError do
    begin
      // An import or fence can fail after creation. Preserve this result
      // and render directly into mapped memory for subsequent frames.
      FreeAndNil(Bridge);
      var Readback := Output.Owner.CreateBuffer(Output.Size, vbkReadback);
      try
        Commands.Start;
        Commands.FullBarrier;
        Commands.Copy(Output, Readback, 0, 0, Output.Size);
        Commands.FullBarrier;
        Commands.Run;
      except
        Readback.Free;
        raise;
      end;
      Output.Free;
      Output := Readback;
    end;
  end;
  // Unavailable external memory or incompatible canvas. Read only the result.
  Output.Invalidate;
  {$IFDEF LINUX}
  Valid := True;
  {$ELSE}
  CopyToBitmap;
  {$ENDIF}
end;

procedure TScreen.CopyToBitmap;
begin
  var Data: TBitmapData;
  if not Bitmap.Map(TMapAccess.Write, Data) then
    raise EVulkanError.Create('Cannot map the filtered bitmap');
  try
    for var Y := 0 to Bitmap.Height - 1 do
      AlphaColorToScanline(PAlphaColor(Output.Data + Y * Bitmap.Width * 4),
        Data.GetScanline(Y), Bitmap.Width, Data.PixelFormat);
  finally
    Bitmap.Unmap(Data);
  end;
  Valid := True;
end;

destructor TVulkanPostProcessor.Destroy;
begin
  ReleaseDevice;
  inherited;
end;

procedure TVulkanPostProcessor.ReleaseDevice;
begin
  InvalidateInput;
  FreeAndNil(FCommands);
  FreeAndNil(FKernel);
  FreeAndNil(FParameterBuffer);
  for var Screen in FScreens do
    Screen.Free;
  FScreens := nil;
  FreeAndNil(FInput);
  // A direct display owns its device and outlives all of our GPU objects.
  if FQueue = nil then
    FDevice.Free;
  FDevice := nil;
  FQueue := nil;
end;

procedure TVulkanPostProcessor.Disable(const E: Exception);
begin
  FError := E.ClassName + ' ' + E.Message;
  ReleaseDevice;
end;

function TVulkanPostProcessor.LastError: string;
begin
  Result := FError;
end;

procedure TVulkanPostProcessor.InvalidateInput;
begin
  FReady := False;
  FDirectBuffer := nil;
  FSurface := nil;
  for var Screen in FScreens do
    if Screen <> nil then
      Screen.Valid := False;
end;

procedure TVulkanPostProcessor.ResetHistory;
begin
  for var Screen in FScreens do
    if Screen <> nil then
    begin
      Screen.HistoryValid := False;
      Screen.Valid := False;
    end;
end;

procedure TVulkanPostProcessor.Prepare(Width, Height: Integer; NeedInput: Boolean);
begin
  InvalidateInput;
  if FDevice = nil then
  begin
    try
      FDevice := TVulkanCompute.CreateForPresentation(PresentationAdapter);
    except
      on EVulkanError do
        FDevice := TVulkanCompute.Create;
      on EInvalidCast do
        FDevice := TVulkanCompute.Create;
    end;
    // On Linux a software Vulkan ICD can still run the selected effect
    // through mapped output when the window driver cannot share images.
    {$IFNDEF LINUX}
    if FDevice.Properties.deviceType = VK_PHYSICAL_DEVICE_TYPE_CPU then
      raise EVulkanError.Create('Only software Vulkan is available');
    {$ENDIF}
  end;
  if FCommands = nil then
    FCommands := FDevice.CreateCommands(0, True);
  if (FWidth <> Width) or (FHeight <> Height) then
  begin
    ResetHistory;
    FreeAndNil(FInput);
    FWidth := Width;
    FHeight := Height;
  end;
  if NeedInput and (FInput = nil) then
    FInput := FDevice.CreateBuffer(BufferSize(FDevice, Width, Height), vbkShared);
end;

// A standalone preview or paused frame has no TVideoOutput producer.
procedure TVulkanPostProcessor.PrepareBitmap(Bitmap: TBitmap; Linear: Boolean);
begin
  if FLinear <> Linear then
    ResetHistory;
  FLinear := Linear;
  if FReady or (FError <> '') or Bitmap.IsEmpty then
    Exit;
  try
    var Data: TBitmapData;
    if not Bitmap.Map(TMapAccess.Read, Data) then
      Exit;
    try
      Prepare(Bitmap.Width, Bitmap.Height);
      for var Y := 0 to FHeight - 1 do
        ScanlineToAlphaColor(Data.GetScanline(Y), PAlphaColor(FInput.Data + Y * FWidth * 4),
          FWidth, Data.PixelFormat);
      FInput.Flush;
      FReady := True;
    finally
      Bitmap.Unmap(Data);
    end;
  except
    on E: Exception do
      Disable(E);
  end;
end;

procedure TVulkanPostProcessor.Upload(const Pixels: TArray<TAlphaColor>; Width, Height: Integer);
begin
  if FError <> '' then
    Exit;
  try
    Prepare(Width, Height);
    if Length(Pixels) < Width * Height then
      Exit;
    FInput.Write(0, Pixels[0], Width * Height * 4);
    FReady := True;
  except
    on E: Exception do
      Disable(E);
  end;
end;

function TVulkanPostProcessor.CopyDirect(const Display: IInterface; Buffer: TVulkanBuffer; Width, Height: Integer; const Surface: IEmulationVideoSurface): Boolean;
begin
  Result := False;
  if FError <> '' then
    Exit;
  try
    InvalidateInput;
    var Queue: IEmulationVulkanQueue;
    if not Supports(Display, IEmulationVulkanQueue, Queue) then
      Exit;
    if (FDevice <> Buffer.Owner) or (FQueue <> Queue) then
    begin
      ReleaseDevice;
      FQueue := Queue;
      FDevice := Buffer.Owner;
    end;
    if Buffer.Size < BufferSize(FDevice, Width, Height) then
      Exit;
    // Immutable scanout surfaces keep their storage alive across repaints.
    // Bind them directly. Transient callbacks still need a private snapshot.
    if (Surface <> nil) and (Buffer.Usage and VK_BUFFER_USAGE_STORAGE_BUFFER_BIT <> 0) and
      (Buffer.Size <= FDevice.Properties.limits.maxStorageBufferRange) then
    begin
      Prepare(Width, Height, False);
      FSurface := Surface;
      FDirectBuffer := Buffer;
      FReady := True;
      Exit(True);
    end;
    Prepare(Width, Height);
    // The producer holds its queue gate only for this callback. Snapshot
    // into private storage so resize and LCD repaints need no borrowed frame.
    FCommands.Start;
    FCommands.FullBarrier;
    FCommands.Copy(Buffer, FInput, 0, 0, FInput.Size);
    FCommands.FullBarrier;
    FCommands.Run;
    FReady := True;
    Result := True;
  except
    on E: Exception do
      Disable(E);
  end;
end;

procedure TVulkanPostProcessor.Render(Screen: TScreen; const Size: TSize; Mode: TBitmapShaderMode; const Settings: TBitmapShaderSettings; DeltaMS: Single);
begin
  var P := Default(TParameters);
  P.Base := Screen.Region.Top * FWidth + Screen.Region.Left;
  P.Stride := FWidth;
  P.Width := Screen.Region.Width;
  P.Height := Screen.Region.Height;
  P.OutWidth := Size.Width;
  P.OutHeight := Size.Height;
  P.Mode := Ord(Mode);
  P.Lines := EnsureRange(Settings.ScanlineStrength, 0.0, 1.0);
  P.Curve := EnsureRange(Settings.Curvature, 0.0, 0.3);
  P.Mask := EnsureRange(Settings.MaskStrength, 0.0, 1.0);
  P.Glow := EnsureRange(Settings.Glow, 0.0, 1.0);
  P.Grid := EnsureRange(Settings.LCDGridStrength, 0.0, 1.0);
  P.InverseGamma := 1 / EnsureRange(Settings.Gamma, 0.25, 4.0);
  P.Saturation := EnsureRange(Settings.Saturation, 0.0, 2.0);
  P.Temperature := EnsureRange(Settings.Temperature, -1.0, 1.0);
  var Response := (Mode = TBitmapShaderMode.LCD) and (Settings.LCDResponseMS > 0);
  if FDirectBuffer <> nil then
    FKernel.Bind(0, FDirectBuffer)
  else
    FKernel.Bind(0, FInput);
  if IsCustom then
  begin
    P.Pass := Ord(FLinear);
    FKernel.Bind(1, Screen.Output);
    if FParameterBuffer <> nil then
    begin
      if FValuesDirty then
      begin
        FParameterBuffer.Write(0, FValues[0], Length(FValues) * SizeOf(Single));
        FValuesDirty := False;
      end;
      FKernel.Bind(2, FParameterBuffer);
    end;
  end
  else
  begin
    // Binding 1 must always be valid. Only an active LCD response needs a full panel.
    var HistoryBytes := Cardinal(SizeOf(Cardinal));
    if Response then
      HistoryBytes := BufferSize(FDevice, P.Width, P.Height);
    if (Screen.History = nil) or (Screen.History.Size <> HistoryBytes) then
    begin
      FreeAndNil(Screen.History);
      Screen.HistoryValid := False;
      Screen.History := FDevice.CreateBuffer(HistoryBytes, vbkDevice);
    end;
    FKernel.Bind(1, Screen.History);
    FKernel.Bind(2, Screen.Output);
  end;
  if Mode = TBitmapShaderMode.Original then
    P.Pass := Ord(FLinear);
  FCommands.Start;
  if FDirectBuffer <> nil then
    FCommands.FullBarrier;
  if Response then
  begin
    if not Screen.HistoryValid or (DeltaMS > 0) then
    begin
      if Screen.HistoryValid then
        P.Weight := Exp(-DeltaMS / Min(Settings.LCDResponseMS, 500));
      P.Pass := 1;
      FCommands.Dispatch(FKernel, (P.Width + 7) div 8, (P.Height + 7) div 8, 1, P, SizeOf(P));
      FCommands.FullBarrier;
    end;
    P.Pass := 2;
  end;
  FCommands.Dispatch(FKernel, (P.OutWidth + 7) div 8, (P.OutHeight + 7) div 8, 1, P, SizeOf(P));
  FCommands.FullBarrier;
  FCommands.Run;
  Screen.HistoryValid := Response;
  Screen.Publish(FCommands);
end;

function TVulkanPostProcessor.TryDraw(Index: Integer; const Region: TRect; const Canvas: TCanvas; const Dest: TRectF; const Size: TSize; Mode: TBitmapShaderMode; const Settings: TBitmapShaderSettings; Opacity, DeltaMS: Single; Dirty: Boolean): Boolean;
begin
  Result := False;
  if not FReady or (IsCustom <> (Mode = TBitmapShaderMode.Custom)) or
    (Index < 0) or (Region.Left < 0) or (Region.Top < 0) or (Region.Right > FWidth) or
    (Region.Bottom > FHeight) or Region.IsEmpty or (Size.Width <= 0) or (Size.Height <= 0) then
    Exit;
  try
    EnsureKernel;
    if Index >= Length(FScreens) then
      SetLength(FScreens, Index + 1);
    if (FScreens[Index] = nil) or (FScreens[Index].Region <> Region) then
    begin
      FreeAndNil(FScreens[Index]);
      FScreens[Index] := TScreen.Create;
      FScreens[Index].Region := Region;
    end;
    var Screen := FScreens[Index];
    if (Screen.Bitmap = nil) or (Screen.Bitmap.Width <> Size.Width) or (Screen.Bitmap.Height <> Size.Height) then
      Screen.Resize(FDevice, Size);
    if Screen.Bridge <> nil then
    try
      Screen.Bridge.CheckContext;
    except
      on EVulkanError do
        Screen.Resize(FDevice, Size);
    end;
    if Dirty or not Screen.Valid then
    begin
      if (FQueue <> nil) and not FQueue.TryEnter then
      begin
        Screen.HistoryValid := False;
        Screen.Valid := False;
        Exit;
      end;
      try
        Render(Screen, Size, Mode, Settings, DeltaMS);
      finally
        if FQueue <> nil then
          FQueue.Leave;
      end;
    end;
    {$IFDEF LINUX}
    if Screen.Bridge = nil then
    begin
      if DrawCairoFrame(Canvas, Screen.Output.Data, Size.Width, Size.Height, Screen.Bitmap.BoundsF,
        Dest, Opacity, True) then
        Exit(True);
      Screen.CopyToBitmap;
    end;
    {$ENDIF}
    Canvas.DrawBitmap(Screen.Bitmap, Screen.Bitmap.BoundsF, Dest, Opacity, True);
    Result := True;
  except
    // A missing feature or device loss must not prevent emulation. Do not
    // retry a failing driver on every repaint in the same session.
    on E: Exception do
      Disable(E);
  end;
end;

end.

