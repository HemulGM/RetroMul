unit PS1.GPU.Vulkan;

interface

uses
  PS1.GPU, PS1.GPU.Raster, PS1.Types;

function CreatePS1Renderer(AdapterLUID: UInt64; const VRAM: TPS1VRAM): IPS1RasterDevice;

procedure ConfigurePS1Video(GPU: TPS1GPU; AdapterLUID: UInt64);

const
  PS1ScanoutShader = '''
    var
      [Binding(0, 0), WriteOnly] Pixels: array of Cardinal;
      [Binding(0, 1), ReadOnly] Data: array of Cardinal;
      [PushConstant] P: record
        Width, Height, SourceWidth, Lines, PixelBytes: Cardinal;
      end;

    function ReadByte(I: Cardinal): Cardinal;
    begin
      Result := (Data[I shr 2] shr ((I and 3) * 8)) and 255;
    end;

    function Expand(V: Cardinal): Cardinal;
    begin
      Result := ((V and 31) shl 3) or ((V and 31) shr 2);
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := GlobalInvocationID.X;
      var Y := GlobalInvocationID.Y;
      if (X >= P.Width) or (Y >= P.Height) then Exit;
      var I := (Y div P.Lines) * P.SourceWidth + X * P.SourceWidth div P.Width;
      var RGB := Cardinal(0);
      if P.PixelBytes = 2 then
      begin
        var V := Data[I shr 1] shr ((I and 1) * 16);
        RGB := (Expand(V) shl 16) or (Expand(V shr 5) shl 8) or Expand(V shr 10);
      end;
      if P.PixelBytes = 3 then
        RGB := (ReadByte(I * 3) shl 16) or (ReadByte(I * 3 + 1) shl 8) or ReadByte(I * 3 + 2);
      Pixels[Y * P.Width + X] := $FF000000 or RGB;
    end;
    ''';
  PS1ResidentScanout = '''
    var
      [Binding(0, 0), WriteOnly] Pixels: array of Cardinal;
      [Binding(0, 1), ReadOnly] VRAM: array of Cardinal;
      [Binding(0, 2), WriteOnly] NativePixels: array of Cardinal;
      [PushConstant] P: record
        X, Y, PixelBytes, SourceWidth, Width, Height, Lines, YMask: Cardinal;
      end;

    function ReadByte(Row, Offset: Cardinal): Cardinal;
    begin
      Result := (VRAM[Row + ((Offset shr 2) and 511)] shr ((Offset and 3) * 8)) and 255;
    end;

    function Expand(V: Cardinal): Cardinal;
    begin
      Result := ((V and 31) shl 3) or ((V and 31) shr 2);
    end;

    function SamplePixel(X, Y: Cardinal): Cardinal;
    begin
      var Row := ((P.Y + Y) and P.YMask) * 512;
      var RGB := Cardinal(0);
      if P.PixelBytes = 2 then
      begin
        var I := (X + P.X) and 1023;
        var V := VRAM[Row + (I shr 1)] shr ((I and 1) * 16);
        RGB := (Expand(V) shl 16) or (Expand(V shr 5) shl 8) or Expand(V shr 10);
      end;
      if P.PixelBytes = 3 then
      begin
        var I := P.X * 2 + X * 3;
        RGB := (ReadByte(Row, I) shl 16) or (ReadByte(Row, I + 1) shl 8) or ReadByte(Row, I + 2);
      end;
      Result := $FF000000 or RGB;
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := GlobalInvocationID.X;
      var Y := GlobalInvocationID.Y;
      if Y >= P.Height then Exit;
      if X < P.Width then
        Pixels[Y * P.Width + X] := SamplePixel(X * P.SourceWidth div P.Width, Y div P.Lines);
      if (X < P.SourceWidth) and (Y < P.Height div P.Lines) then
        NativePixels[Y * P.SourceWidth + X] := SamplePixel(X, Y);
    end;
    ''';
  PS1RasterShader = '''
    var
      [Binding(0, 0)] VRAM: array of Cardinal;
      [Binding(0, 1), ReadOnly] Data: array of Cardinal;
      [PushConstant] P: record
        Tiles: Cardinal;
      end;

    // D addresses a TPS1RasterParams record, followed by its scanlines.
    function Texel(D, U, V: Cardinal): Cardinal;
    begin
      var Depth := Data[D + 9];
      var X := U shr (2 - Depth);
      var Y := V;
      if (Data[D + 7] and 32) <> 0 then
      begin
        if Depth = 0 then
        begin
          X := ((U shr 2) and 3) or ((V shl 2) and 60);
          Y := (V and 240) or (U shr 4);
        end;
        if Depth = 1 then
        begin
          X := ((U shr 1) and 7) or ((U shl 2) and 64) or ((V shl 3) and 56);
          Y := (V and 248) or (U shr 5);
        end;
      end;
      var I := (Data[D + 5] + Y) * 1024 + ((Data[D + 4] + X) and 1023);
      var T := (VRAM[I shr 1] shr ((I and 1) * 16)) and $FFFF;
      if Depth = 2 then Exit(T);
      if Depth = 0 then
        T := (T shr ((U and 3) * 4)) and 15
      else
        T := (T shr ((U and 1) * 8)) and 255;
      Result := (Data[Data[D + 6] + (T shr 1)] shr ((T and 1) * 16)) and $FFFF;
    end;

    function Unpack(C: Cardinal): Integer3;
    begin
      Result := Integer3(Integer(C and 31), Integer((C shr 5) and 31), Integer((C shr 10) and 31));
    end;

    function Colour(A: Cardinal): Integer;
    begin
      if (A and $80000000) <> 0 then Exit(0);
      Result := Min(255, Integer(A shr 12));
    end;

    function Shade(D, X, Y, Span, Old: Cardinal): Cardinal;
    begin
      if (X < Data[Span]) or (X >= Data[Span + 1]) then Exit(Old);
      if ((Data[D + 7] and 16) <> 0) and ((Old and $8000) <> 0) then Exit(Old);
      var DX := X - Data[Span];
      var Textured := (Data[D + 7] and 1) <> 0;
      var T := Cardinal(0);
      if Textured then
      begin
        var U := ((Data[Span + 5] + DX * Data[D + 18]) shr 12) and Data[D + 10];
        var V := ((Data[Span + 6] + DX * Data[D + 19]) shr 12) and Data[D + 12];
        T := Texel(D, U or Data[D + 11], V or Data[D + 13]);
        if T = 0 then Exit(Old);
      end;
      var C := Unpack(T);
      if (not Textured) or ((Data[D + 7] and 2) = 0) then
      begin
        var RGB := Integer3(Colour(Data[Span + 2] + DX * Data[D + 15]), Colour(Data[Span + 3] + DX * Data[D + 16]),
          Colour(Data[Span + 4] + DX * Data[D + 17]));
        if Textured then RGB := (RGB * C) div 16;
        if (Data[D + 7] and 4) <> 0 then RGB := RGB + Integer(Data[(Y and 3) * 4 + (X and 3)]);
        C := Clamp(RGB, 0, 255) div 8;
      end;
      if ((Data[D + 7] and 8) <> 0) and ((not Textured) or ((T and $8000) <> 0)) then
      begin
        var Back := Unpack(Old);
        if Data[D + 8] = 0 then C := (Back + C) div 2
        else if Data[D + 8] = 1 then C := Back + C
        else if Data[D + 8] = 2 then C := Back - C
        else C := Back + C div 4;
        C := Clamp(C, 0, 31);
      end;
      Result := Data[D + 14] or (T and $8000) or Cardinal(C.X) or (Cardinal(C.Y) shl 5) or (Cardinal(C.Z) shl 10);
    end;

    // Each workgroup owns a 16x8 tile. Each invocation owns both halves
    // of one VRAM word and evaluates its draws in guest order.
    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var Entry := P.Tiles + (GlobalInvocationID.X shr 3) * 2;
      var Tile := Data[Entry];
      var X := (Tile and 63) * 16 + (GlobalInvocationID.X and 7) * 2;
      var Y := (Tile shr 6) * 8 + GlobalInvocationID.Y;
      var I := Y * 512 + (X shr 1);
      var V := VRAM[I];
      var Node := Data[Entry + 1];
      while Node <> 0 do
      begin
        var D := Data[Node + 1];
        var Row := Y - Data[D + 1];
        if Row < Data[D + 3] then
        begin
          var Span := D + 20 + Row * 7;
          if (X + 1 >= Data[Span]) and (X < Data[Span + 1]) then
          begin
            var A := Shade(D, X, Y, Span, V and $FFFF);
            var B := Shade(D, X + 1, Y, Span, V shr 16);
            V := A or (B shl 16);
          end;
        end;
        Node := Data[Node];
      end;
      VRAM[I] := V;
    end;
    ''';

implementation

uses
  System.SysUtils, System.Math, System.UITypes, Core.Emulation.Types,
  Core.Emulation.Vulkan, RM.Vulkan.Bindings, RM.Vulkan.Compute,
  RM.Vulkan.Scanout;

type
  TDisplayParams = record
    X, Y, PixelBytes, SourceWidth, Width, Height, Lines, YMask: Cardinal;
  end;

  TPS1Vulkan = class(TInterfacedObject, IPS1RasterDevice)
  private
    const
      MaxWords = 512 * 1024;
      TileCount = 64 * 128;
  private
    type
      TSlot = record
        Commands: TVulkanCommands;
        Frame: IVulkanVideoSurface;
      end;

      TBlocks = array[0..127] of Word;
  private
    FHost: TPS1VRAM;
    FYMask: Integer;
    FPool: TVulkanScanout;
    FMemory, FStream, FNative, FReadback: TVulkanBuffer;
    FRaster, FScanout: TVulkanKernel;
    FSlots: array[0..2] of TSlot;
    FSlot: Integer;
    FCmd: TVulkanCommands;
    FStats: TPS1RenderStats;
    FCaptureSize: Integer;
    // Each bit represents a 64x8 block. A block can have at most one owner.
    FGPU, FCPU: TBlocks;
    FUpload: Boolean;
    FReadPages, FWritePages: UInt64;
    FRegions: TArray<VkBufferCopy>;
    FWords: TArray<Cardinal>;
    FFirst, FLast, FActive: array[0..TileCount - 1] of Integer;
    FCount, FUsed, FPalette, FPaletteSize: Integer;
    procedure Start;
    procedure Submit(Wait: Boolean);
    procedure Stage(Buffer: TVulkanBuffer; Offset: Integer; const Data; Bytes: Integer);
    procedure Upload;
    procedure Seal;
    procedure Download(First, Last: Integer; Mask: Word);
    procedure AddTile(Tile, DrawIndex: Integer); inline;
  public
    constructor Create(AdapterLUID: UInt64; const VRAM: TPS1VRAM);
    destructor Destroy; override;
    procedure Reset;
    procedure HostAccess(X, Y, Width, Height: Integer; Writing: Boolean);
    procedure Draw(const Params: TPS1RasterParams; Spans: PPS1Span; const Clut: array of Word);
    function Render(X, Y, PixelBytes, SourceWidth, Width, Height, Lines: Integer): IEmulationVideoSurface;
    procedure ReadCapture(var Pixels: TArray<TAlphaColor>);
    function Stats: TPS1RenderStats;
  end;

constructor TPS1Vulkan.Create(AdapterLUID: UInt64; const VRAM: TPS1VRAM);
begin
  inherited Create;
  FHost := VRAM;
  FYMask := Length(VRAM) div PS1VRAMWidth - 1;
  var Device := TVulkanCompute.CreateForPresentation(AdapterLUID);
  FPool := TVulkanScanout.Create(Device);
  FMemory := Device.CreateBuffer(Length(VRAM) * 2, vbkDevice);
  FStream := Device.CreateBuffer(MaxWords * 4, vbkDevice);
  FNative := Device.CreateBuffer(1024 * 1024 * 4, vbkDevice);
  FReadback := Device.CreateBuffer(FNative.Size, vbkReadback);
  FRaster := Device.CreateKernel(ScanoutCode(PS1RasterShader), 2, SizeOf(Cardinal));
  FRaster.Bind(0, FMemory);
  FRaster.Bind(1, FStream);
  FScanout := Device.CreateKernel(ScanoutCode(PS1ResidentScanout), 3, SizeOf(TDisplayParams), [], Length(FSlots));
  for var I := 0 to High(FSlots) do
  begin
    FSlots[I].Commands := Device.CreateCommands(0, True);
    FScanout.Bind(I, 1, FMemory);
    FScanout.Bind(I, 2, FNative);
  end;
  SetLength(FWords, MaxWords);
  Move(TPS1Rasterizer.DitherTable, FWords[0], 16 * 4);
  Reset;
end;

destructor TPS1Vulkan.Destroy;
begin
  for var I := 0 to High(FSlots) do
    FSlots[I].Commands.Free;
  FRaster.Free;
  FScanout.Free;
  FMemory.Free;
  FStream.Free;
  FNative.Free;
  FReadback.Free;
  FPool.Free;
  inherited;
end;

procedure TPS1Vulkan.Start;
begin
  if FCmd <> nil then
    Exit;
  FCmd := FSlots[FSlot].Commands;
  FCmd.Start(False);
  FSlots[FSlot].Frame := nil;
  FCmd.FullBarrier;
end;

procedure TPS1Vulkan.Submit(Wait: Boolean);
begin
  FCmd.FullBarrier;
  FCmd.Submit;
  Inc(FStats.Submissions);
  if Wait then
    FCmd.Wait;
  FCmd := nil;
  FSlot := (FSlot + 1) mod Length(FSlots);
end;

procedure TPS1Vulkan.Reset;
begin
  // A state restore replaces all VRAM. Discard unrecorded draws and
  // order the next full upload after any commands already recorded.
  if FCmd <> nil then
    Submit(False);
  FillChar(FLast, SizeOf(FLast), 0);
  FCount := 16;
  FUsed := 0;
  FPaletteSize := 0;
  FReadPages := 0;
  FWritePages := 0;
  FillChar(FGPU, SizeOf(FGPU), 0);
  FillChar(FCPU, SizeOf(FCPU), $FF);
  FUpload := True;
end;

procedure TPS1Vulkan.Stage(Buffer: TVulkanBuffer; Offset: Integer; const Data; Bytes: Integer);
begin
  if FCmd.TryStage(Buffer, Offset, Data, Bytes) then
    Exit;
  var Source := PByte(@Data);
  while Bytes > 0 do
  begin
    var Count := Min(Bytes, 65536);
    FCmd.Update(Buffer, Offset, Source^, Count);
    Inc(Source, Count);
    Inc(Offset, Count);
    Dec(Bytes, Count);
  end;
end;

procedure TPS1Vulkan.Upload;
begin
  if not FUpload then
    Exit;
  Start;
  var Block := 0;
  while Block <= FYMask shr 3 do
  begin
    var Bits := FCPU[Block];
    if Bits = $FFFF then
    begin
      var First := Block;
      repeat
        Inc(Block);
      until (Block > FYMask shr 3) or (FCPU[Block] <> $FFFF);
      var Bytes := (Block - First) * 16384;
      Stage(FMemory, First * 16384, FHost[First * 8192], Bytes);
      Inc(FStats.UploadedBytes, Bytes);
      Continue;
    end;
    var Col := 0;
    while Bits <> 0 do
    begin
      while (Bits and 1) = 0 do
      begin
        Bits := Bits shr 1;
        Inc(Col);
      end;
      var First := Col;
      repeat
        Bits := Bits shr 1;
        Inc(Col);
      until (Bits and 1) = 0;
      var Bytes := (Col - First) * 128;
      for var Row := Block * 8 to Block * 8 + 7 do
      begin
        var Offset := Row * 1024 + First * 64;
        Stage(FMemory, Offset * 2, FHost[Offset], Bytes);
      end;
      Inc(FStats.UploadedBytes, Bytes * 8);
    end;
    Inc(Block);
  end;
  FCmd.FullBarrier;
  FillChar(FCPU, SizeOf(FCPU), 0);
  FUpload := False;
end;

procedure TPS1Vulkan.Seal;
begin
  if FUsed = 0 then
    Exit;
  var Tiles := FCount;
  for var I := 0 to FUsed - 1 do
  begin
    var T := FActive[I];
    FWords[FCount] := T;
    FWords[FCount + 1] := FFirst[T];
    Inc(FCount, 2);
    FLast[T] := 0;
  end;
  Start;
  Stage(FStream, 0, FWords[0], FCount * 4);
  FCmd.FullBarrier;
  FCmd.Dispatch(FRaster, FUsed, 1, 1, Tiles, SizeOf(Tiles));
  FCmd.FullBarrier;
  Inc(FStats.Passes);
  FCount := 16;
  FUsed := 0;
  FPaletteSize := 0;
  FReadPages := 0;
  FWritePages := 0;
end;

// Pack only GPU-owned blocks into the readback buffer. Unrelated CPU
// writes can remain pending, even on the same scanline.
procedure TPS1Vulkan.Download(First, Last: Integer; Mask: Word);
var
  Count, Size: Integer;

  procedure AddRegion(Offset, Bytes: Integer);
  begin
    if (Count > 0) and (FRegions[Count - 1].srcOffset + FRegions[Count - 1].Size = UInt64(Offset)) then
      Inc(FRegions[Count - 1].Size, Bytes)
    else
    begin
      if Count = Length(FRegions) then
        SetLength(FRegions, Count * 2 + 32);
      FRegions[Count].srcOffset := Offset;
      FRegions[Count].dstOffset := Size;
      FRegions[Count].Size := Bytes;
      Inc(Count);
    end;
    Inc(Size, Bytes);
  end;

begin
  Seal;
  Count := 0;
  Size := 0;
  for var I := First to Last do
  begin
    var Block := I and (FYMask shr 3);
    var Bits := FGPU[Block] and Mask;
    FGPU[Block] := FGPU[Block] and not Mask;
    var Col := 0;
    while Bits <> 0 do
    begin
      while (Bits and 1) = 0 do
      begin
        Bits := Bits shr 1;
        Inc(Col);
      end;
      var StartCol := Col;
      repeat
        Bits := Bits shr 1;
        Inc(Col);
      until (Bits and 1) = 0;
      for var Row := Block * 8 to Block * 8 + 7 do
        AddRegion(Row * 2048 + StartCol * 128, (Col - StartCol) * 128);
    end;
  end;
  Start;
  FCmd.Copy(FMemory, FReadback, System.Copy(FRegions, 0, Count));
  Submit(True);
  FReadback.Invalidate(0, Size);
  for var I := 0 to Count - 1 do
  begin
    var Region := FRegions[I];
    Move(FReadback.Data[Region.dstOffset], FHost[Region.srcOffset div 2], Region.size);
  end;
  Inc(FStats.Readbacks);
  Inc(FStats.DownloadedBytes, Size);
end;

// Return the 64-word columns touched, including horizontal wrap.
function Columns(X, Width: Integer): Word; inline;
begin
  var Count := ((X and 63) + Width + 63) shr 6;
  var Bits := ((Cardinal(1) shl Count) - 1) shl ((X and 1023) shr 6);
  Result := Word(Bits or (Bits shr 16));
end;

procedure TPS1Vulkan.HostAccess(X, Y, Width, Height: Integer; Writing: Boolean);
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;
  var Mask := Columns(X, Width);
  var First := Y shr 3;
  var Last := (Y + Height - 1) shr 3;
  for var I := First to Last do
    if (FGPU[I and (FYMask shr 3)] and Mask) <> 0 then
    begin
      Download(First, Last, Mask);
      Break;
    end;
  if Writing then
  begin
    Seal;
    for var I := First to Last do
    begin
      var Block := I and (FYMask shr 3);
      FCPU[Block] := FCPU[Block] or Mask;
    end;
    FUpload := True;
  end;
end;

procedure TPS1Vulkan.AddTile(Tile, DrawIndex: Integer);
begin
  var Tail := FLast[Tile];
  if Tail = 0 then
  begin
    FActive[FUsed] := Tile;
    Inc(FUsed);
    FFirst[Tile] := FCount;
  end
  else
    FWords[Tail] := FCount;
  FLast[Tile] := FCount;
  FWords[FCount] := 0;
  FWords[FCount + 1] := DrawIndex;
  Inc(FCount, 2);
end;

procedure TPS1Vulkan.Draw(const Params: TPS1RasterParams; Spans: PPS1Span; const Clut: array of Word);
begin
  if FUpload then
    Upload;
  var Bottom := Params.Y + Params.Height - 1;
  var Mask := Columns(Params.X, Params.Width);
  var Writes: UInt64 := 0;
  for var Band := Params.Y shr 8 to Bottom shr 8 do
    Writes := Writes or (UInt64(Mask) shl (Band * 16));
  var Reads: UInt64 := 0;
  var PaletteSize := 0;
  if (Params.Flags and 1) <> 0 then
  begin
    Reads := UInt64(Columns(Params.PageX, 64 shl Params.Depth)) shl ((Params.PageY shr 8) * 16);
    if Params.Depth < 2 then
      PaletteSize := 8 shl (Params.Depth * 4);
  end;

  // Each dispatch may read any of its texture pages, but may never
  // write them. Destination overlap alone is safe within a tile list.
  var Left := Params.X shr 4;
  var Right := (Params.X + Params.Width - 1) shr 4;
  var First := Params.Y shr 3;
  var Last := Bottom shr 3;
  var Required := 20 + 7 * Params.Height + PaletteSize + (Right - Left + 1) * (Last - First + 1) * 2;
  if ((FReadPages and Writes) <> 0) or ((FWritePages and Reads) <> 0) or
    (FCount + Required + TileCount * 2 > MaxWords) then
    Seal;
  FReadPages := FReadPages or Reads;
  FWritePages := FWritePages or Writes;
  if (PaletteSize > 0) and ((FPaletteSize <> PaletteSize) or
    not CompareMem(@FWords[FPalette], @Clut[0], PaletteSize * 4)) then
  begin
    FPalette := FCount;
    FPaletteSize := PaletteSize;
    Move(Clut[0], FWords[FCount], PaletteSize * 4);
    Inc(FCount, PaletteSize);
  end;
  var D := FCount;
  Move(Params, FWords[D], SizeOf(Params));
  FWords[D + 6] := FPalette;
  Inc(FCount, 20);
  Move(Spans^, FWords[FCount], Params.Height * SizeOf(TPS1Span));
  Inc(FCount, Params.Height * 7);
  for var Row := First to Last do
  begin
    FGPU[Row] := FGPU[Row] or Mask;
    for var Col := Left to Right do
      AddTile(Row * 64 + Col, D);
  end;
  Inc(FStats.Draws);
end;

function TPS1Vulkan.Render(X, Y, PixelBytes, SourceWidth, Width, Height, Lines: Integer): IEmulationVideoSurface;
begin
  Seal;
  Upload;
  Start;
  var Frame := FPool.Reserve(Width * Height * 4);
  if Frame = nil then
  begin
    Submit(False);
    Exit(nil);
  end;
  FSlots[FSlot].Frame := Frame;
  var P: TDisplayParams;
  P.X := X;
  P.Y := Y;
  P.PixelBytes := PixelBytes;
  P.SourceWidth := SourceWidth;
  P.Width := Width;
  P.Height := Height;
  P.Lines := Lines;
  P.YMask := FYMask;
  FCaptureSize := SourceWidth * (Height div Lines);
  Frame.Present(
    function(const Display: IInterface; Buffer: TVulkanBuffer): Boolean
    begin
      FScanout.Bind(FSlot, 0, Buffer);
      Result := True;
    end);
  FCmd.DispatchSet(FScanout, FSlot, (Max(Width, SourceWidth) + 7) div 8, (Height + 7) div 8, 1, P, SizeOf(P));
  Submit(False);
  Result := Frame;
end;

procedure TPS1Vulkan.ReadCapture(var Pixels: TArray<TAlphaColor>);
begin
  SetLength(Pixels, FCaptureSize);
  if FCaptureSize = 0 then
    Exit;
  Start;
  FCmd.Copy(FNative, FReadback, 0, 0, FCaptureSize * 4);
  Submit(True);
  FReadback.Read(0, Pixels[0], FCaptureSize * 4);
end;

function TPS1Vulkan.Stats: TPS1RenderStats;
begin
  Result := FStats;
end;

function CreatePS1Renderer(AdapterLUID: UInt64; const VRAM: TPS1VRAM): IPS1RasterDevice;
begin
  Result := nil;
  if AdapterLUID = 0 then
    Exit;
  try
    Result := TPS1Vulkan.Create(AdapterLUID, VRAM);
  except
    // An unsupported device or kernel can still use packed scanout.
    on Exception do
      Exit;
  end;
end;

procedure ConfigurePS1Video(GPU: TPS1GPU; AdapterLUID: UInt64);
begin
  if AdapterLUID = 0 then
    Exit;
  var Device := CreatePS1Renderer(AdapterLUID, GPU.VRAM);
  if Device <> nil then
    GPU.SetRenderer(nil, Device)
  else
    GPU.SetRenderer(CreatePackedScanout(AdapterLUID, PS1ScanoutShader, SizeOf(TPS1ScanoutParams)), nil);
end;

end.

