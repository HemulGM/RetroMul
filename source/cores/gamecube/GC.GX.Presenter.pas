unit GC.GX.Presenter;

interface

uses
  System.SysUtils, GC.GX.Backend, GC.Memory.Types, GC.Video;

function BuildGXScanout(const RAM: TGameCubeRAM; const Layout: TGameCubeScanout; Device: TGXDevice; Pending: PGameCubeRAMRange = nil; EnsureRAM: TGameCubeRAMAccess = nil): TGXScanoutFrame;

implementation

function BuildGXScanout(const RAM: TGameCubeRAM; const Layout: TGameCubeScanout; Device: TGXDevice; Pending: PGameCubeRAMRange; EnsureRAM: TGameCubeRAMAccess): TGXScanoutFrame;
begin
  Result := Default(TGXScanoutFrame);
  if Device <> nil then
    Result.Surface := Device.BuildDisplayFrame(Layout, RAM);

  if (Pending <> nil) and (Pending^.Limit <> 0) and Assigned(EnsureRAM) then
  begin
    var Offset := (Layout.XOffset and not 1) * 2;
    var RowBytes := (Layout.Width + (Layout.XOffset and 1)) * 2;
    for var Y := 0 to Layout.Height - 1 do
    begin
      EnsureRAM(Layout.RowAddress(Y) + Offset, RowBytes);
      if Pending^.Limit = 0 then
        Break;
    end;
  end;

  if Device <> nil then
  begin
    // A restored or CPU-written XFB has no valid device copy. Only capture
    // after outstanding GX writes to the visible rows have reached RAM.
    Result.PackedXFB := TGameCubeXFBFrame.Capture(RAM, Layout);
    if Result.Surface = nil then
      Result.Surface := Device.UploadDisplayFrame(Result.PackedXFB);
    if Result.Surface = nil then
    begin
      Result.Pixels := Result.PackedXFB.DecodePixels;
      Result.PackedXFB := Default(TGameCubeXFBFrame);
    end;
  end
  else
    TGameCubeVideo.DecodeScanout(RAM, Layout, Result.Pixels);
end;

end.

