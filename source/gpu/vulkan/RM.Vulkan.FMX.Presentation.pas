unit RM.Vulkan.FMX.Presentation;

interface

uses
  FMX.Graphics,
  {$IFDEF MSWINDOWS}
  RM.Vulkan.FMX.Windows,
  {$ELSEIF Defined(ANDROID)}
  RM.Vulkan.FMX.Android,
  {$ELSE}
  RM.Vulkan.FMX.Linux,
  {$ENDIF}
  RM.Vulkan.Compute;

type
  TVideoTexture = TVulkanFMXTexture;

function PresentationAdapter: UInt64;

function CreateVideoTexture(Bitmap: TBitmap; Device: TVulkanCompute): TVideoTexture;

implementation

{$IFDEF LINUX}
uses
  FMX.Canvas.Linux, RM.ShaderPixel;

// OpenGL framebuffer blits cannot swizzle the two channels. Convert on the
// producer GPU before copying to the exportable RGBA8 image.
const
  SwapSource = '''
    var
      [Binding(0,0), ReadOnly] Input: array of Cardinal;
      [Binding(0,1), WriteOnly] Output: array of Cardinal;
      [PushConstant] Size: record Width, Height: Cardinal; end;
    [Vulkan11, LocalSize(8,8,1)]
    procedure Main;
    begin
      var X := GlobalInvocationID.X;
      var Y := GlobalInvocationID.Y;
      if (X >= Size.Width) or (Y >= Size.Height) then Exit;
      var I := Y*Size.Width+X;
      var C := Input[I];
      Output[I] := (C and $FF00FF00) or ((C and 255) shl 16) or ((C shr 16) and 255);
    end;
    ''';

var
  SwapCode: TArray<Cardinal>;
{$ENDIF}

function PresentationAdapter: UInt64;
begin
  {$IFDEF MSWINDOWS}
  Result := TVideoTexture.Direct2DAdapterLUID;
  {$ELSE}
  {$IFDEF LINUX}
  if TCanvasManager.DefaultCanvas.InheritsFrom(TLinuxCanvas) then
    Exit(VulkanMappedPresentation);
  {$ENDIF}
  Result := TVideoTexture.PresentationAdapter;
  {$ENDIF}
end;

function CreateVideoTexture(Bitmap: TBitmap; Device: TVulkanCompute): TVideoTexture;
begin
  {$IFDEF LINUX}
  if Length(SwapCode) = 0 then
    SwapCode := CompilePixelSource(SwapSource, 'DisplayRGBA.pasm');
  Result := TVideoTexture.Create(Bitmap, Bitmap.Width, Bitmap.Height, Device, SwapCode);
  {$ELSE}
  Result := TVideoTexture.Create(Bitmap, Bitmap.Width, Bitmap.Height, Device);
  {$ENDIF}
end;

end.

