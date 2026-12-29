unit NDS.Vulkan;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, Core.Emulation.Types,
  NDS.Video, NDS.Geometry, RM.Vulkan.Compute, RM.Vulkan.TexScale;

type
  // The host surfaces never replace VRAM, capture data or snapshot pixels.
  // VBlank composites the layer built at line 214 of the preceding frame.
  TNDSVulkan = class
  private
    type
      TTextureKey = record
        Texture, Palette, Mask, MaskPalette: Cardinal;
      end;
      TTexture = record
        Source: TArray<Cardinal>;
        Offset, Factor, Epoch: Integer;
      end;
      TTriangle = packed record
        Vertex: array[0..2, 0..8] of Single;
        Inverse: Single;
        Attributes, Texture, Offset, Factor: Cardinal;
      end;
      TLayerState = record
        Scale, Clear, Control, AlphaTest, WBuffer: Cardinal;
        ClearZ: Single;
      end;
    var
      FDevice: TVulkanCompute;
      FDisplay, FGeometry: TVulkanKernel;
      FDraw, FCompose: TVulkanCommands;
      FScanlines, FOutput, FLayer, FTriangles, FBins, FAtlas: TVulkanBuffer;
      FScale, FTextureScale, FUsed: Integer;
      FValidLayers: Cardinal;
      FFilter: TTexScaleFilter;
      FTextures: TDictionary<TTextureKey, TTexture>;
      FVideo: TNDSVideo;
      FPrevious: TBytes;
      FTextureEpoch: Integer;
      FScratch, FMask: TArray<Cardinal>;
      FPending, FValid, FReady, FComposing: Boolean;
      FError: string;
      FDraws, FScaled, FFallbacks: UInt64;
    procedure VBlank(Sender: TObject);
    procedure Prepare(Sender: TObject);
    function Build(G: TNDSGeometry): Boolean;
    function TextureFor(G: TNDSGeometry; const P: TNDSPolygon; Mask: PNDSPolygon; out Item: TTexture): Boolean;
    procedure ScaleMasked(const Item: TTexture; W, H: Integer; Dst: PCardinal);
    procedure WaitLayer;
    procedure WaitDisplay;
  public
    constructor Create(HLE: Boolean; Scale, TextureScale: Integer; Filter: TTexScaleFilter);
    destructor Destroy; override;
    procedure Attach(Video: TNDSVideo);
    procedure Reset;
    function ReadFrame(var Frame: TEmulatorFrame): Boolean;
    property Error: string read FError;
    property Draws: UInt64 read FDraws;
    property Scaled: UInt64 read FScaled;
    property Fallbacks: UInt64 read FFallbacks;
  end;

implementation

uses
  System.Math, System.SyncObjs, PTS.Component, PTS.Compiler, PTS.Diagnostics, RM.Vulkan.Loader;

{$R 'NDS.Pascal.res' '..\..\gpu\shaders\NDS.Pascal.rc'}

const
  NativePixels = 256 * 192;
  TileCount = 16 * 12;
  ShadingWords = 34;
  MaxTriangles = 8192;
  AtlasTexels = 8 * 1024 * 1024;
  OpaqueBacking = $100;

var
  ShaderLock: TCriticalSection;
  Modules: array[Boolean] of TArray<Cardinal>;

function Shader(Geometry: Boolean): TArray<Cardinal>;
begin
  ShaderLock.Acquire;
  try
    if Length(Modules[Geometry]) <> 0 then
      Exit(Modules[Geometry]);
    var Name := 'NDS_DISPLAY';
    if Geometry then
      Name := 'NDS_GEOMETRY';
    var Input := TResourceStream.Create(HInstance, Name, PChar(10));
    try
      var Bytes: TBytes;
      SetLength(Bytes, Input.Size);
      Input.ReadBuffer(Bytes[0], Length(Bytes));
      var Compiler := TShaderCompilerComponent.Create(nil);
      try
        Compiler.SourceName := Name + '.pasm';
        Compiler.EntryPointName := 'main';
        Compiler.Optimize := True;
        var Compiled: TCompilationResult;
        try
          Compiled := Compiler.Compile(TEncoding.UTF8.GetString(Bytes), []);
        except
          on E: EShaderError do
            raise EVulkanError.CreateFmt('%s(%d,%d): %s', [Name, E.Position.Line, E.Position.Column, E.Message]);
        end;
        if (Length(Compiled.SPIRV) < 20) or (Length(Compiled.SPIRV) mod 4 <> 0) then
          raise EVulkanError.Create('Invalid Nintendo DS shader');
        SetLength(Result, Length(Compiled.SPIRV) div 4);
        Move(Compiled.SPIRV[0], Result[0], Length(Compiled.SPIRV));
        Modules[Geometry] := Result;
      finally
        Compiler.Free;
      end;
    finally
      Input.Free;
    end;
  finally
    ShaderLock.Release;
  end;
end;

constructor TNDSVulkan.Create(HLE: Boolean; Scale, TextureScale: Integer; Filter: TTexScaleFilter);
begin
  inherited Create;
  FScale := 1;
  if HLE and (Scale in [2, 3, 4, 6, 8]) then
    FScale := Scale;
  if (FScale > 1) and (TextureScale in [2..TexScaleMax]) then
    FTextureScale := TextureScale;
  FFilter := Filter;
  FDevice := TVulkanCompute.Create;
  FCompose := FDevice.CreateCommands;
  FScanlines := FDevice.CreateBuffer(NativePixels * 2 * SizeOf(TNDSDisplayPixel), vbkUpload);
  FOutput := FDevice.CreateBuffer(NativePixels * 2 * FScale * FScale * 4, vbkReadback);
  // Layer zero is the render result. Banks A-D can each retain a capture
  // while either display engine reads it, even with alternating 3D screens.
  FLayer := FDevice.CreateBuffer(NativePixels * FScale * FScale * 4 * (1 + 4 * Ord(HLE)), vbkDevice);
  FDisplay := FDevice.CreateKernel(Shader(False), 3, 8);
  FDisplay.Bind(0, FScanlines);
  FDisplay.Bind(1, FLayer);
  FDisplay.Bind(2, FOutput);
  if not HLE then
    Exit;
  FDraw := FDevice.CreateCommands;
  FTextures := TDictionary<TTextureKey, TTexture>.Create;
  FTriangles := FDevice.CreateBuffer(MaxTriangles * SizeOf(TTriangle), vbkUpload);
  FBins := FDevice.CreateBuffer((MaxTriangles * TileCount + TileCount + 1 + ShadingWords) * 4, vbkUpload);
  // Alternating screens can evict each other's textures on every draw.
  // Grow with the texture scale while keeping the atlas within 128 MiB.
  var Capacity := Max(AtlasTexels, Min(32, Sqr(FTextureScale)) * 1024 * 1024);
  FAtlas := FDevice.CreateBuffer(Capacity * 4, vbkShared);
  FGeometry := FDevice.CreateKernel(Shader(True), 4, SizeOf(TLayerState));
  FGeometry.Bind(0, FTriangles);
  FGeometry.Bind(1, FBins);
  FGeometry.Bind(2, FAtlas);
  FGeometry.Bind(3, FLayer);
end;

destructor TNDSVulkan.Destroy;
begin
  FDraw.Free;
  FCompose.Free;
  FGeometry.Free;
  FDisplay.Free;
  FAtlas.Free;
  FBins.Free;
  FTriangles.Free;
  FLayer.Free;
  FOutput.Free;
  FScanlines.Free;
  FTextures.Free;
  FDevice.Free;
  inherited;
end;

procedure TNDSVulkan.WaitLayer;
begin
  if FPending then
  begin
    FPending := False;
    FDraw.Wait;
  end;
end;

procedure TNDSVulkan.WaitDisplay;
begin
  if FComposing then
  begin
    FComposing := False;
    FCompose.Wait;
  end;
end;

procedure TNDSVulkan.Reset;
begin
  FReady := False;
  FValid := False;
  FValidLayers := 0;
  FPrevious := nil;
  FUsed := 0;
  if FTextures <> nil then
    FTextures.Clear;
end;

procedure TNDSVulkan.Attach(Video: TNDSVideo);
begin
  SetLength(Video.Display, NativePixels * 2);
  if FGeometry <> nil then
  begin
    SetLength(Video.CaptureMap, 4 * $10000);
    Video.Geometry.OnPrepared := Prepare;
  end;
  Video.OnVBlank := VBlank;
  FVideo := Video;
  Reset;
end;

procedure TNDSVulkan.ScaleMasked(const Item: TTexture; W, H: Integer; Dst: PCardinal);
begin
  // Filter visible colours together, then restore binary coverage so the
  // two original triangles still write depth at their respective planes.
  for var I := 0 to W * H - 1 do
    FScratch[I] := Item.Source[I] or $FF000000;
  ScaleTexture(@FScratch[0], W, H, Item.Factor, Dst, FFilter);
  for var Y := 0 to H * Item.Factor - 1 do
  begin
    var Row := (Y div Item.Factor) * W;
    for var X := 0 to W - 1 do
    begin
      if Item.Source[Row + X] shr 24 = 0 then
        for var K := 0 to Item.Factor - 1 do
        begin
          // Avoid reading back from write-combined upload memory.
          (PByte(Dst) + 3)^ := 0;
          Inc(Dst);
        end
      else
        Inc(Dst, Item.Factor);
    end;
  end;
end;

function TNDSVulkan.TextureFor(G: TNDSGeometry; const P: TNDSPolygon; Mask: PNDSPolygon; out Item: TTexture): Boolean;
begin
  // Addressing and coordinate generation do not change the decoded texels.
  var Key := Default(TTextureKey);
  Key.Texture := P.Texture and $3FF0FFFF;
  Key.Palette := P.Palette;
  if Mask <> nil then
  begin
    Key.Mask := Mask.Texture and $3FF0FFFF;
    Key.MaskPalette := Mask.Palette;
  end;
  var Found := FTextures.TryGetValue(Key, Item);
  // Alternating screens often use disjoint textures. A cached entry stays
  // valid across any number of draws until texture or palette VRAM changes.
  if Found and (Item.Epoch = FTextureEpoch) then
    Exit(True);
  var W := 8 shl ((P.Texture shr 20) and 7);
  var H := 8 shl ((P.Texture shr 23) and 7);
  G.DecodeTexture(P.Texture, P.Palette, FScratch);
  if Mask <> nil then
  begin
    G.DecodeTexture(Mask.Texture, Mask.Palette, FMask);
    for var I := 0 to W * H - 1 do
      if FMask[I] shr 24 <> 0 then
        FScratch[I] := FMask[I]
      else
        FScratch[I] := FScratch[I] and $FFFFFF;
  end;
  if Found and NDSBuffersEqual(@FScratch[0], @Item.Source[0], W * H * 4) then
  begin
    Item.Epoch := FTextureEpoch;
    FTextures.AddOrSetValue(Key, Item);
    Exit(True);
  end;
  if not Found then
  begin
    Item.Factor := 1;
    if (FTextureScale > 1) and (W * H * Sqr(FTextureScale) <= AtlasTexels div 2) then
      Item.Factor := FTextureScale;
    var Size := W * H * Sqr(Item.Factor);
    if UInt64(FUsed + Size) * 4 > FAtlas.Size then
      Exit(False);
    Item.Offset := FUsed;
    Inc(FUsed, Size);
  end
  else
    // Keep dynamic textures native without relocating any live atlas entries.
    Item.Factor := 1;
  Item.Source := Copy(FScratch, 0, W * H);
  Item.Epoch := FTextureEpoch;
  if Item.Factor > 1 then
  begin
    var Dest := PCardinal(FAtlas.Data + Item.Offset * 4);
    if Mask <> nil then
      ScaleMasked(Item, W, H, Dest)
    else
      ScaleTexture(@Item.Source[0], W, H, Item.Factor, Dest, FFilter);
    FAtlas.Flush(Item.Offset * 4, W * H * Sqr(Item.Factor) * 4);
    Inc(FScaled);
  end
  else
    FAtlas.Write(Item.Offset * 4, Item.Source[0], W * H * 4);
  FTextures.AddOrSetValue(Key, Item);
  Result := True;
end;

function MatchingMask(const Front, Back: TNDSPolygon): Boolean;
begin
  Result := False;
  // Only fully opaque, modulated indexed layers with matching sampling
  // coordinates can share a filtered image. The front uses colour key zero.
  if (Front.Attributes <> Back.Attributes) or (Front.Attributes and $1F4030 <> $1F0000) or
    (Front.Texture and $20000000 = 0) or (Back.Texture and $20000000 <> 0) or
    not (((Front.Texture shr 26) and 7) in [2, 3, 4]) or not (((Back.Texture shr 26) and 7) in [2, 3, 4]) or
    ((Front.Texture xor Back.Texture) and $03FF0000 <> 0) then
    Exit;
  for var K := 0 to 2 do
  begin
    var A := Front.V[K];
    var B := Back.V[K];
    if (A.Z >= B.Z) or (A.X <> B.X) or (A.Y <> B.Y) or (A.W <> B.W) or
      (A.U <> B.U) or (A.V <> B.V) or (A.R <> B.R) or (A.G <> B.G) or (A.B <> B.B) then
      Exit;
  end;
  Result := True;
end;

function TNDSVulkan.Build(G: TNDSGeometry): Boolean;
type
  PTriangle = ^TTriangle;
  TIndices = array[0..TileCount * MaxTriangles + TileCount + ShadingWords] of Cardinal;
  PIndices = ^TIndices;
var
  Cursor: array[0..TileCount - 1] of Integer;
begin
  Result := False;
  // Edge marking and rear-plane images use the native layer.
  if (G.PreparedCount = 0) or (G.PreparedCount > MaxTriangles) or (G.Control and $4020 <> 0) then
    Exit;
  if not FVideo.UpdateTextureSnapshot(FPrevious) then
    Inc(FTextureEpoch);
  FillChar(Cursor, SizeOf(Cursor), 0);
  var Target := PTriangle(FTriangles.Data);
  for var I := 0 to G.PreparedCount - 1 do
  begin
    var T: PNDSPreparedTriangle := @G.Prepared[I];
    var P: PNDSPolygon := @T.Polygon;
    for var K := 0 to 2 do
    begin
      var V := P.V[K];
      Target.Vertex[K, 0] := V.X;
      Target.Vertex[K, 1] := V.Y;
      Target.Vertex[K, 2] := V.Z;
      Target.Vertex[K, 3] := 1 / V.W;
      Target.Vertex[K, 4] := V.U / V.W;
      Target.Vertex[K, 5] := V.V / V.W;
      Target.Vertex[K, 6] := V.R;
      Target.Vertex[K, 7] := V.G;
      Target.Vertex[K, 8] := V.B;
    end;
    Target.Inverse := 1 / T.Area;
    Target.Attributes := P.Attributes;
    Target.Texture := P.Texture;
    Target.Offset := 0;
    Target.Factor := 0;
    if (G.Control and 1 <> 0) and (P.Texture and $1C000000 <> 0) then
    begin
      var Mask: PNDSPolygon := nil;
      var Front: PTriangle := nil;
      // Triangle pairs and quads can draw a cutout before its backing at
      // the same UVs. Filtering separately would reveal hidden colours.
      if (FTextureScale > 1) and (G.RenderFlags and 2 = 0) and (P.Texture and $20000000 = 0) then
        for var Distance := 1 to Min(I, 2) do
          if MatchingMask(G.Prepared[I - Distance].Polygon, P^) then
          begin
            Mask := @G.Prepared[I - Distance].Polygon;
            Front := Target;
            Dec(Front, Distance);
            Break;
          end;
      var Item: TTexture;
      if not TextureFor(G, P^, Mask, Item) then
      begin
        FTextures.Clear;
        FUsed := 0;
        Exit;
      end;
      Target.Offset := Item.Offset;
      Target.Factor := Item.Factor;
      if Front <> nil then
      begin
        Front.Offset := Item.Offset;
        Front.Factor := Item.Factor;
        // The shared alpha channel controls only the front layer.
        Target.Factor := Target.Factor or OpaqueBacking;
      end;
    end;
    Inc(Target);
    for var Y := T.Y0 shr 4 to T.Y1 shr 4 do
      for var X := T.X0 shr 4 to T.X1 shr 4 do
        Inc(Cursor[Y * 16 + X]);
  end;
  // Prefix offsets keep draw order inside every 16x16 native tile.
  var Bins := PIndices(FBins.Data);
  G.WriteShadingTables(@Bins[TileCount + 1]);
  var Used := TileCount + 1 + ShadingWords;
  for var I := 0 to TileCount - 1 do
  begin
    Bins[I] := Used;
    Inc(Used, Cursor[I]);
    Cursor[I] := Bins[I];
  end;
  Bins[TileCount] := Used;
  for var I := 0 to G.PreparedCount - 1 do
  begin
    var T: PNDSPreparedTriangle := @G.Prepared[I];
    for var Y := T.Y0 shr 4 to T.Y1 shr 4 do
      for var X := T.X0 shr 4 to T.X1 shr 4 do
      begin
        var Tile := Y * 16 + X;
        Bins[Cursor[Tile]] := I;
        Inc(Cursor[Tile]);
      end;
  end;
  FBins.Flush(0, Used * 4);
  FTriangles.Flush(0, G.PreparedCount * SizeOf(TTriangle));
  var State: TLayerState;
  State.Scale := FScale;
  State.Clear := G.ClearColor;
  State.ClearZ := NDSClearZ(G.ClearDepth);
  State.Control := G.Control;
  State.AlphaTest := G.AlphaTest;
  State.WBuffer := G.RenderFlags and 2;
  FDraw.Start;
  FDraw.Dispatch(FGeometry, 32 * FScale, 24 * FScale, 1, State, SizeOf(State));
  FDraw.FullBarrier;
  FDraw.Submit;
  FPending := True;
  Inc(FDraws);
  Result := True;
end;

procedure TNDSVulkan.Prepare(Sender: TObject);
begin
  if FError <> '' then
    Exit;
  try
    WaitLayer;
    FValid := Build(TNDSGeometry(Sender));
    if not FValid then
      Inc(FFallbacks);
  except
    on E: Exception do
      FError := E.Message;
  end;
end;

procedure TNDSVulkan.VBlank(Sender: TObject);
begin
  FReady := False;
  if FError <> '' then
    Exit;
  try
    // Both passes use the same queue. The geometry barrier orders the
    // display read; only the previous scanline upload needs a host wait.
    WaitDisplay;
    var Video := TNDSVideo(Sender);
    FScanlines.Write(0, Video.Display[0], FScanlines.Size);
    var Push: array[0..1] of Cardinal;
    Push[0] := FScale;
    Push[1] := FValidLayers or Cardinal(Ord(FValid));
    FCompose.Start;
    FCompose.Dispatch(FDisplay, 16 * FScale, 48 * FScale, 1, Push, SizeOf(Push));
    FCompose.FullBarrier;
    if (FGeometry <> nil) and (Video.CaptureBank >= 0) then
    begin
      var Layer := Video.CaptureBank + 1;
      var Bytes := NativePixels * FScale * FScale * 4;
      if FValid then
      begin
        FCompose.Copy(FLayer, FLayer, 0, Layer * Bytes, Bytes);
        FCompose.FullBarrier;
        FValidLayers := FValidLayers or (Cardinal(1) shl Layer);
      end
      else
        FValidLayers := FValidLayers and not (Cardinal(1) shl Layer);
    end;
    // Let the CPUs run the remaining blanking lines during composition.
    FCompose.Submit;
    FComposing := True;
    FReady := True;
  except
    on E: Exception do
      FError := E.Message;
  end;
end;

function TNDSVulkan.ReadFrame(var Frame: TEmulatorFrame): Boolean;
begin
  Result := FReady and (FError = '');
  if not Result then
    Exit;
  try
    Frame.Width := 256 * FScale;
    Frame.Height := 384 * FScale;
    SetLength(Frame.Pixels, Frame.Width * Frame.Height);
    WaitDisplay;
    FOutput.Read(0, Frame.Pixels[0], FOutput.Size);
  except
    on E: Exception do
    begin
      FError := E.Message;
      Result := False;
    end;
  end;
end;

initialization
  ShaderLock := TCriticalSection.Create;

finalization
  ShaderLock.Free;

end.
