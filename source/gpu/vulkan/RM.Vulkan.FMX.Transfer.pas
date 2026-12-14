unit RM.Vulkan.FMX.Transfer;

// One private command pool per FMX target. The display owns the device.
// The producer lends the source only until the submission has completed.
interface

uses
  RM.Vulkan.Bindings, RM.Vulkan.Compute, RM.Vulkan.Device;

type
  TVulkanBitmapTransfer = class
  private
    FCompute: TVulkanCompute;
    FCommands: TVulkanCommands;
    FSwap: TVulkanKernel;
    FRGBA: TVulkanBuffer;
    FWidth, FHeight: Cardinal;
  public
    constructor Create(Compute: TVulkanCompute; Width, Height: Integer; const SwapCode: TArray<Cardinal>);
    destructor Destroy; override;
    function BorrowDevice: TVulkanDevice;
    procedure Copy(Source: TVulkanBuffer; Image: VkImage; InitialFamily, ExternalFamily: Cardinal; Ready, Done: VkSemaphore; Submitted: Boolean);
  end;

implementation

uses
  RM.Vulkan.Loader;

constructor TVulkanBitmapTransfer.Create(Compute: TVulkanCompute; Width, Height: Integer; const SwapCode: TArray<Cardinal>);
begin
  inherited Create;
  if not Compute.Presentation then
    raise EVulkanError.Create('Vulkan external memory was not enabled');
  FCompute := Compute;
  FWidth := Width;
  FHeight := Height;
  FCommands := Compute.CreateCommands(0, True);
  if Length(SwapCode) > 0 then
  begin
    FSwap := Compute.CreateKernel(SwapCode, 2, SizeOf(Cardinal) * 2);
    FRGBA := Compute.CreateBuffer(UInt64(FWidth) * FHeight * 4, vbkDevice);
  end;
end;

destructor TVulkanBitmapTransfer.Destroy;
begin
  FCommands.Free;
  FSwap.Free;
  FRGBA.Free;
  inherited;
end;

function TVulkanBitmapTransfer.BorrowDevice: TVulkanDevice;
begin
  Result := TVulkanDevice.Borrow(FCompute.API, FCompute.PhysicalDevice, FCompute.Device,
    FCompute.Queue, FCompute.QueueFamily);
end;

procedure TVulkanBitmapTransfer.Copy(Source: TVulkanBuffer; Image: VkImage; InitialFamily, ExternalFamily: Cardinal; Ready, Done: VkSemaphore; Submitted: Boolean);
begin
  if (Source = nil) or (Source.Owner <> FCompute) or
    (Source.Size < UInt64(FWidth) * FHeight * 4) or
    (Source.Usage and VK_BUFFER_USAGE_TRANSFER_SRC_BIT = 0) then
    raise EVulkanError.Create('Invalid Vulkan display buffer');
  FCommands.Start(False);
  FCommands.FullBarrier;
  if FSwap <> nil then
  begin
    if Source.Usage and VK_BUFFER_USAGE_STORAGE_BUFFER_BIT = 0 then
      raise EVulkanError.Create('The display buffer does not support channel conversion');
    FSwap.Bind(0, Source);
    FSwap.Bind(1, FRGBA);
    var Size: array[0..1] of Cardinal;
    Size[0] := FWidth;
    Size[1] := FHeight;
    FCommands.Dispatch(FSwap, (FWidth + 7) div 8, (FHeight + 7) div 8, 1, Size, SizeOf(Size));
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
    Source := FRGBA;
  end;

  var B := Default(VkImageMemoryBarrier);
  B.sType := VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
  B.image := Image;
  B.subresourceRange.aspectMask := VK_IMAGE_ASPECT_COLOR_BIT;
  B.subresourceRange.levelCount := 1;
  B.subresourceRange.layerCount := 1;
  B.dstQueueFamilyIndex := FCompute.QueueFamily;
  if Submitted then
  begin
    B.srcQueueFamilyIndex := ExternalFamily;
    B.oldLayout := VK_IMAGE_LAYOUT_GENERAL;
  end
  else
  begin
    Done := 0;
    B.srcQueueFamilyIndex := InitialFamily;
    if InitialFamily = VK_QUEUE_FAMILY_IGNORED then
      B.dstQueueFamilyIndex := InitialFamily;
    B.oldLayout := VK_IMAGE_LAYOUT_UNDEFINED;
  end;
  B.newLayout := VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
  B.dstAccessMask := VK_ACCESS_TRANSFER_WRITE_BIT;
  FCompute.API.vkCmdPipelineBarrier(FCommands.Handle, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nil, 0, nil, 1, @B);
  var Region := Default(VkBufferImageCopy);
  Region.imageSubresource.aspectMask := VK_IMAGE_ASPECT_COLOR_BIT;
  Region.imageSubresource.layerCount := 1;
  Region.imageExtent.width := FWidth;
  Region.imageExtent.height := FHeight;
  Region.imageExtent.depth := 1;
  FCompute.API.vkCmdCopyBufferToImage(FCommands.Handle, Source.Handle, Image,
    VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, @Region);
  B.oldLayout := VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
  B.newLayout := VK_IMAGE_LAYOUT_GENERAL;
  B.srcQueueFamilyIndex := FCompute.QueueFamily;
  B.dstQueueFamilyIndex := ExternalFamily;
  B.srcAccessMask := VK_ACCESS_TRANSFER_WRITE_BIT;
  B.dstAccessMask := 0;
  FCompute.API.vkCmdPipelineBarrier(FCommands.Handle, VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nil, 0, nil, 1, @B);
  FCommands.RunInterop(Done, Ready);
end;

end.

