unit Core.Emulation.Vulkan;

interface

uses
  System.UITypes, Core.Emulation.Types, RM.Vulkan.Compute;

type
  TVulkanFrameFallback = reference to function: TArray<TAlphaColor>;

  // Display keeps the buffer's Vulkan device alive for any cached presentation resources.
  // The buffer itself is only valid during the callback.
  TVulkanFrameConsumer = reference to function(const Display: IInterface; Buffer: TVulkanBuffer): Boolean;

  IEmulationVulkanOutput = interface
    ['{14C73AFF-87CF-4F91-A6AC-5B0DAE17281D}']
    function ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
    // A non-nil LoadPixels marks a direct frame and supplies its software fallback.
    function TryGetVulkanFrame(out Frame: TEmulatorFrame; out LoadPixels: TVulkanFrameFallback): Boolean;
    function TryPresentDirectFrame(const Frame: TEmulatorFrame; const Consumer: TVulkanFrameConsumer): Boolean;
  end;

implementation

end.
