unit RM.Vulkan.FMX.Cairo;

interface

uses
  System.Types, FMX.Graphics, Core.Emulation.Types, RM.Vulkan.Compute;

type
  // The UI thread owns both submission and painting. A skipped paint may leave
  // a copy in flight, so each slot has its own command pool, fence and lease.
  TCairoVideoFrames = class
  private
    type
      TSlot = class
        Display: IInterface;
        Source: IEmulationVideoSurface;
        Commands: TVulkanCommands;
        Output: TVulkanBuffer;
        destructor Destroy; override;
        procedure Finish;
      end;
  private
    FSlots: array[0..2] of TSlot;
    FCurrent: TSlot;
    FNext, FWidth, FHeight: Integer;
  public
    destructor Destroy; override;
    procedure Submit(const Display: IInterface; Buffer: TVulkanBuffer; const Source: IEmulationVideoSurface; Width, Height: Integer);
    function Draw(Canvas: TCanvas; const Src, Dest: TRectF; Opacity: Single; Nearest: Boolean): Boolean;
    procedure CopyTo(Bitmap: TBitmap);
  end;

// Pixels must already be visible to the CPU, tightly packed premultiplied BGRA.
function DrawCairoFrame(Canvas: TCanvas; Pixels: Pointer; Width, Height: Integer; const Src, Dest: TRectF; Opacity: Single; Nearest: Boolean): Boolean;

implementation

uses
  System.SysUtils, System.UITypes, FMX.Types, FMX.Canvas.Linux, FMUX.Api,
  RM.Vulkan.Loader;

function DrawCairoFrame(Canvas: TCanvas; Pixels: Pointer; Width, Height: Integer; const Src, Dest: TRectF; Opacity: Single; Nearest: Boolean): Boolean;
begin
  Result := False;
  if not (Canvas is TLinuxCanvas) or (Pixels = nil) then
    Exit;
  var Context := TLinuxCanvas(Canvas).Ctx;
  if Context = nil then
    Exit;
  // FmuxBitmapCreate wraps caller memory. Scope the image to one draw so
  // Cairo never caches a previous generation across Vulkan writes.
  var Image := FmuxBitmapCreate(Width, Height, Pixels);
  if Image = nil then
    Exit;
  try
    FmuxSave(Context);
    try
      FmuxCanvasDrawBitmap(Context, Image, Src, Dest, Opacity, Nearest);
    finally
      FmuxRestore(Context);
    end;
    Result := True;
  finally
    FmuxBitmapDestroy(Image);
  end;
end;

destructor TCairoVideoFrames.TSlot.Destroy;
begin
  // Destroying dedicated commands drains their fence before either buffer
  // or the display owning the device can be released.
  Commands.Free;
  Output.Free;
  inherited;
end;

procedure TCairoVideoFrames.TSlot.Finish;
begin
  if Commands.Pending then
  begin
    Commands.Wait;
    Output.Invalidate;
  end;
  Source := nil;
end;

destructor TCairoVideoFrames.Destroy;
begin
  for var Slot in FSlots do
    Slot.Free;
  inherited;
end;

procedure TCairoVideoFrames.Submit(const Display: IInterface; Buffer: TVulkanBuffer; const Source: IEmulationVideoSurface; Width, Height: Integer);
begin
  if (Display = nil) or (Buffer = nil) or (Width <= 0) or (Height <= 0) or
    (Int64(Width) * Height > MaxInt div 4) or (Buffer.Size < UInt64(Width * Height * 4)) then
    raise EVulkanError.Create('Invalid Vulkan video frame');
  var Bytes := Width * Height * 4;
  // Retire skipped frames too, otherwise their leases can pin the producer's
  // surface pool indefinitely. Only the new submission will be painted.
  for var I := 0 to High(FSlots) do
    if FSlots[I] <> nil then
    begin
      if (FSlots[I].Display <> Display) or (FSlots[I].Output.Owner <> Buffer.Owner) or
        (FSlots[I].Output.Size <> UInt64(Bytes)) then
        FreeAndNil(FSlots[I])
      else if FSlots[I].Commands.Done then
      begin
        FSlots[I].Source := nil;
        FNext := I;
      end;
    end;
  var Slot := FSlots[FNext];
  if Slot = nil then
  begin
    Slot := TSlot.Create;
    try
      Slot.Display := Display;
      Slot.Output := Buffer.Owner.CreateBuffer(Bytes, vbkReadback);
      Slot.Commands := Buffer.Owner.CreateCommands(0, True);
    except
      Slot.Free;
      raise;
    end;
    FSlots[FNext] := Slot;
  end;
  Slot.Commands.Start;
  Slot.Source := Source;
  Slot.Commands.FullBarrier;
  Slot.Commands.Copy(Buffer, Slot.Output, 0, 0, Bytes);
  Slot.Commands.FullBarrier;
  Slot.Commands.Submit;
  // GameCube can lend a transient XFB only for the producer callback.
  if Source = nil then
    Slot.Finish;
  FCurrent := Slot;
  FWidth := Width;
  FHeight := Height;
  FNext := (FNext + 1) mod Length(FSlots);
end;

function TCairoVideoFrames.Draw(Canvas: TCanvas; const Src, Dest: TRectF; Opacity: Single; Nearest: Boolean): Boolean;
begin
  FCurrent.Finish;
  Result := DrawCairoFrame(Canvas, FCurrent.Output.Data, FWidth, FHeight, Src, Dest, Opacity, Nearest);
end;

procedure TCairoVideoFrames.CopyTo(Bitmap: TBitmap);
begin
  FCurrent.Finish;
  var Data: TBitmapData;
  if (Bitmap.Width <> FWidth) or (Bitmap.Height <> FHeight) or not Bitmap.Map(TMapAccess.Write, Data) then
    raise EVulkanError.Create('Cannot map the original video bitmap');
  try
    for var Y := 0 to FHeight - 1 do
      Move(FCurrent.Output.Data[Y * FWidth * 4], Data.GetScanline(Y)^, FWidth * 4);
  finally
    Bitmap.Unmap(Data);
  end;
end;

end.

