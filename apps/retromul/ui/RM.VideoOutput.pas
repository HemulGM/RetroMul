unit RM.VideoOutput;

interface

{$I ..\..\..\source\Core.Definitions.Inc}

uses
  Core.Emulation.Types, RM.ShaderBitmap
  {$IFDEF VULKAN_POST}, RM.BitmapShaders.Vulkan, FMX.Graphics,
  Core.Emulation.Vulkan, RM.Vulkan.FMX.Presentation{$ENDIF};

type
  // One per emulation session. Acquire and present on the FMX thread.
  TVideoOutput = class
  private
    FCore: IEmulationCore;
    FRegions: IEmulationVideoRegions;
    {$IFDEF VULKAN_POST}
    FVulkan: IEmulationVulkanOutput;
    FDisplay: IInterface;
    FBridge: TVideoTexture;
    FBitmap: TBitmap;
    procedure ReleaseBridge;
    function TryCopyDirect(const Video: TEmulationVideoFrame; Target: TShaderBitmap; const Post: IVulkanBitmapPostProcessor): Boolean;
    {$ENDIF}
  public
    // Negotiate before starting the worker. Software cores need no GPU device.
    constructor Create(const Core: IEmulationCore; Backend: TVideoBackend = vbAutomatic);
    destructor Destroy; override;
    function TryAcquire(out Video: TEmulationVideoFrame): Boolean;
    function Present(var Video: TEmulationVideoFrame; Target: TShaderBitmap): Boolean;
  end;

implementation

uses
  System.SysUtils, System.UITypes, RM.FrameUpload,
  {$IFDEF VULKAN_POST}
  RM.Vulkan.Compute, RM.Vulkan.Loader,
  {$ELSE}
  FMX.Graphics,
  {$ENDIF}
  FMX.Types;

constructor TVideoOutput.Create(const Core: IEmulationCore; Backend: TVideoBackend);
begin
  inherited Create;
  FCore := Core;
  Supports(Core, IEmulationVideoRegions, FRegions);
  {$IFDEF VULKAN_POST}
  if Backend = vbFMX then
    Exit;
  var Output: IEmulationVulkanOutput;
  if Supports(Core, IEmulationVulkanOutput, Output) then
  try
    if Output.ConfigureDirectOutput(PresentationAdapter) then
      FVulkan := Output;
  except
    on EVulkanError do
      Exit;
    on EInvalidCast do
      Exit;
  end;
  {$ENDIF}
end;

destructor TVideoOutput.Destroy;
begin
  {$IFDEF VULKAN_POST}
  ReleaseBridge;
  {$ENDIF}
  inherited;
end;

function TVideoOutput.TryAcquire(out Video: TEmulationVideoFrame): Boolean;
begin
  Video := Default(TEmulationVideoFrame);
  {$IFDEF VULKAN_POST}
  if FVulkan <> nil then
    Result := FVulkan.TryGetVideoFrame(Video)
  else
  {$ENDIF}
    Result := FCore.TryGetFrame(Video.Frame);
  if Result and (FRegions <> nil) then
    Video.Regions := FRegions.GetVideoRegions;
end;

{$IFDEF VULKAN_POST}
procedure TVideoOutput.ReleaseBridge;
begin
  // The bridge borrows both the bitmap and the display's compute device.
  FreeAndNil(FBridge);
  FBitmap := nil;
  FDisplay := nil;
end;

function TVideoOutput.TryCopyDirect(const Video: TEmulationVideoFrame; Target: TShaderBitmap; const Post: IVulkanBitmapPostProcessor): Boolean;
begin
  Result := False;
  try
    var Bitmap := Target.Bitmap;
    Result := FVulkan.TryPresentDirectFrame(Video.DirectId,
      function(const Display: IInterface; Buffer: TVulkanBuffer): Boolean
      begin
        if (Display = nil) or (Buffer = nil) then
          Exit(False);
        {$IFDEF LINUX}
        if Buffer.Owner.PresentationId = VulkanMappedPresentation then
          Exit(Target.PresentCairo(Display, Buffer, Video));
        {$ENDIF}
        if (FDisplay <> Display) or (FBitmap <> Bitmap) then
          ReleaseBridge;
        if FBridge <> nil then
        try
          FBridge.CheckContext;
        except
          on EVulkanError do
            ReleaseBridge;
        end;
        if FBridge = nil then
        begin
          FBridge := CreateVideoTexture(Bitmap, Buffer.Owner);
          FBitmap := Bitmap;
          FDisplay := Display;
        end;
        FBridge.CopyFromComputeBuffer(Buffer);
        if Post <> nil then
          Post.CopyDirect(Display, Buffer, Bitmap.Width, Bitmap.Height);
        Result := True;
      end);
  except
    // A busy surface just skips one copy. A failed bridge uses the software
    // path for the rest of this session, including the frame in hand.
    on EVulkanError do
    begin
      ReleaseBridge;
      FVulkan := nil;
    end;
    on EInvalidCast do
    begin
      ReleaseBridge;
      FVulkan := nil;
    end;
  end;
end;
{$ENDIF}

function TVideoOutput.Present(var Video: TEmulationVideoFrame; Target: TShaderBitmap): Boolean;
begin
  var Bitmap := Target.Bitmap;
  var Width := Video.Frame.Width;
  var Height := Video.Frame.Height;
  if (Width <= 0) or (Height <= 0) or (Int64(Width) * Height > MaxInt div SizeOf(TAlphaColor)) then
    Exit(False);
  if (Bitmap.Width <> Width) or (Bitmap.Height <> Height) then
  begin
    {$IFDEF VULKAN_POST}
    ReleaseBridge;
    {$ENDIF}
    Bitmap.SetSize(Width, Height);
  end;
  Target.ScreenRegions := Video.Regions;
  {$IFDEF VULKAN_POST}
  Target.EnsurePostProcessor;
  var Post: IVulkanBitmapPostProcessor;
  Supports(Target.PostProcessor, IVulkanBitmapPostProcessor, Post);
  // A running core may have negotiated direct output before the user switched
  // to FMX. Resolve its current frame normally until the next session.
  if Target.Backend = vbFMX then
    ReleaseBridge
  else if (Video.DirectId <> 0) and (FVulkan <> nil) and TryCopyDirect(Video, Target, Post) then
  begin
    Target.InvalidateFrame;
    Exit(True);
  end;
  {$ENDIF}
  // Do not poll the core again: its next frame may have a different layout.
  Video.ResolvePixels;
  var Data: TBitmapData;
  Result := Bitmap.Map(TMapAccess.Write, Data);
  if Result then
  try
    UploadFramePixels(Video.Frame.Pixels, Width, Height, Data);
  finally
    Bitmap.Unmap(Data);
  end;
  if Result then
  begin
    {$IFDEF VULKAN_POST}
    if Post <> nil then
      Post.Upload(Video.Frame.Pixels, Width, Height);
    {$ENDIF}
    Target.Repaint;
  end;
end;

end.

