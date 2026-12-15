unit Core.Emulation.Vulkan;

interface

uses
  Core.Emulation.Types, RM.Vulkan.Compute;

type
  // Optional gate on Display for later submissions from the presentation
  // thread. Retain the immutable surface or copy transient buffers in the callback.
  IEmulationVulkanQueue = interface
    ['{41362E2E-7160-42C6-B17A-54C4250C1409}']
    function TryEnter: Boolean;
    procedure Leave;
  end;

  // Display keeps the buffer's Vulkan device alive for any cached presentation resources.
  // Buffer contains tightly packed premultiplied BGRA8, transfer-source capable.
  // The producer lends the buffer only during the call unless the exact
  // immutable DirectSurface from TVulkanFrameSlot.Acquire is retained.
  TVulkanFrameConsumer = reference to function(const Display: IInterface; Buffer: TVulkanBuffer): Boolean;

  IVulkanVideoSurface = interface(IEmulationVideoSurface)
    ['{7BC18D34-9D67-4526-B663-D37FE340A6A7}']
    function Present(const Consumer: TVulkanFrameConsumer): Boolean;
  end;

  // Used on the presentation thread. The decoder owns the acquired frame
  // independently of the most recent direct presentation token.
  TVulkanFrameSlot = record
  private
    FSerial: UInt64;
    FSurface: IVulkanVideoSurface;
  public
    procedure Clear;
    procedure Acquire(const Surface: IEmulationVideoSurface; var Video: TEmulationVideoFrame);
    function Present(Id: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
  end;

  IEmulationVulkanOutput = interface
    ['{5A6CBBFB-3BA1-49C6-B53B-06A1B1815582}']
    // Called before Start. On rejection the host uses IEmulationCore.TryGetFrame.
    function ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
    // A producer can alternate CPU and direct frames without reconfiguration.
    function TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
    // Return False for a busy or replaced surface. Never substitute a newer one.
    function TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
  end;

implementation

uses
  System.SysUtils, System.UITypes;

procedure TVulkanFrameSlot.Clear;
begin
  FSurface := nil;
end;

procedure TVulkanFrameSlot.Acquire(const Surface: IEmulationVideoSurface; var Video: TEmulationVideoFrame);
begin
  Clear;
  Video.DirectSurface := nil;
  if Surface = nil then
    Exit;
  if not Supports(Surface, IVulkanVideoSurface, FSurface) then
  begin
    Video.Frame.Pixels := Surface.ReadPixels;
    Exit;
  end;
  Inc(FSerial);
  if FSerial = 0 then
    Inc(FSerial);
  Video.DirectId := FSerial;
  Video.DirectSurface := Surface;
  var Held := Surface;
  Video.LoadPixels :=
    function: TArray<TAlphaColor>
    begin
      Result := Held.ReadPixels;
    end;
end;

function TVulkanFrameSlot.Present(Id: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
begin
  Result := (Id <> 0) and (Id = FSerial) and (FSurface <> nil) and FSurface.Present(Consumer);
end;

end.

