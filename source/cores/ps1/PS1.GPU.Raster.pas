unit PS1.GPU.Raster;

interface

uses
  System.SysUtils, System.Classes, System.SyncObjs, System.UITypes,
  Core.Snapshots, Core.Emulation.Types, PS1.Types;

type
  TPS1RasterParams = record
    X, Y, Width, Height, PageX, PageY, Palette: Integer;
    Flags, Blend, Depth: Cardinal;
    AndU, OrU, AndV, OrV, Mask: Cardinal;
    Step: array[0..4] of Cardinal;
  end;

  TPS1Span = record
    Left, Right: Integer;
    A: array[0..4] of Cardinal;
  end;

  PPS1Span = ^TPS1Span;

  TPS1RenderStats = record
    Draws, Passes, Submissions, Readbacks, UploadedBytes, DownloadedBytes: UInt64;
  end;

  // CPU access is explicit. Between these calls the device owns the
  // affected VRAM blocks and may still have queued draws for them.
  IPS1RasterDevice = interface
    procedure Reset;
    procedure HostAccess(X, Y, Width, Height: Integer; Writing: Boolean);
    procedure Draw(const Params: TPS1RasterParams; Spans: PPS1Span; const Clut: array of Word);
    function Render(X, Y, PixelBytes, SourceWidth, Width, Height, Lines: Integer): IEmulationVideoSurface;
    procedure ReadCapture(var Pixels: TArray<TAlphaColor>);
    function Stats: TPS1RenderStats;
  end;

  // Drawing environment set by GP0(E1h..E6h) and GP1(09h).
  TPS1DrawEnvironment = record
    DrawMode, TextureWindow, AreaTopLeft, AreaBottomRight, Offset: Cardinal;
    MaskSet, MaskCheck, TextureDisableAllowed: Boolean;
  end;

  PPS1DrawEnvironment = ^TPS1DrawEnvironment;

  // Draws GP0 polygons, lines and rectangles into VRAM.
  TPS1Rasterizer = class
  public
    const
    // 4x4 dither offsets added to 8-bit colors before truncation to 5 bits
    // (here so that the inline Shade can use them).
      DitherTable: array[0..3, 0..3] of Integer = ((-4, 0, -3, 1), (2, -2, 3, -1), (-3, 1, -4, 0), (3, -1, 2, -2));
  private
    type
      TVertex = record
        X, Y, R, G, B, U, V: Integer;
      end;

      TMode = record
        Textured, Raw, Shaded, SemiTransparent, Dither, Interleaved: Boolean;
        Blend, Depth, PageX, PageY: Integer;
        WindowAndU, WindowOrU, WindowAndV, WindowOrV: Integer;
        MaskOut: Word;
        PixelWork: Integer;
      end;
  private
    FParams: TPS1RasterParams;
    FSpans: array[0..1023] of TPS1Span;
    FVRAM: TPS1VRAM;
    FYMask, FYShift, FOffsetShift: Integer;
    FType1: Boolean;
    FMeasureOnly: Boolean;
    FEnv: PPS1DrawEnvironment;
    FClut: array[0..255] of Word;
    FClutCount: Integer;
    FClutAttribute: Cardinal;
    FLeft, FTop, FRight, FBottom: Integer;
    FOffsetX, FOffsetY: Integer;
    function BeginDraw(const Mode: TMode; Left, Top, Right, Bottom: Integer): Boolean;
    function DrawSpan(Y: Integer): PPS1Span; inline;
    procedure FinishDraw;
    procedure PrepareArea;
    procedure PrepareMode(var Mode: TMode; DrawMode: Cardinal);
    procedure PrepareWork(var Mode: TMode);
    procedure LoadClut(const Mode: TMode; Attribute: Cardinal);
    function Texel(const Mode: TMode; U, V: Integer): Word; inline;
    function TintTexel(Texture: Word; R, G, B, Dither: Integer): Word; inline;
    procedure Shade(const Mode: TMode; X, Y, R, G, B: Integer; Texture: Word); inline;
    procedure Triangle(const V0, V1, V2: TVertex; const Mode: TMode);
  public
    // Rows of this parity are left alone (interlaced output with drawing to
    // the displayed field prohibited); -1 draws every row.
    SkipParity: Integer;
    Device: IPS1RasterDevice;
    // Drawing time of the primitives so far, in 1/256 CPU cycles; the GPU
    // collects and clears it.
    Work: Int64;
    constructor Create(const VRAM: TPS1VRAM; Environment: PPS1DrawEnvironment; MeasureOnly: Boolean = False; Type1: Boolean = False);
    procedure Reset;
    procedure InvalidateClut;
    procedure Polygon(const Words: array of Cardinal);
    procedure Line(Color0, Vertex0, Color1, Vertex1: Cardinal; Shaded, SemiTransparent: Boolean); overload;
    procedure Line(const Words: array of Cardinal); overload;
    procedure Rectangle(const Words: array of Cardinal);
    procedure Fill(const Words: array of Cardinal);
    procedure CopyRect(const Words: array of Cardinal);
    procedure SerializeState(State: TStateArchive);
  end;

  // The GPU thread consumes one batch at a time in GP0 order. The producer
  // calculates guest draw timing without touching VRAM. VRAM access on the
  // producer and state serialization call Flush before observing the drawing.
  TPS1RasterWorker = class(TThread)
  private
    const
      BatchSize = 32;
      QueueSize = 32;
      QueueMask = QueueSize - 1;
    type
      TCommand = record
        Env: TPS1DrawEnvironment;
        Count, SkipParity: Integer;
        Words: array[0..15] of Cardinal;
      end;
    var
      FBatches: array[0..QueueMask, 0..BatchSize - 1] of TCommand;
      FCounts: array[0..QueueMask] of Integer;
      FWriteCount: Integer;
      FWriteSeq, FPublished, FConsumed: Int64;
      FFailed: Integer;
      FInitialize: TProc;
      FReady, FDone: TEvent;
      FEnv: TPS1DrawEnvironment;
      FRaster: TPS1Rasterizer;
      FError: string;
    procedure WaitForProgress;
    procedure CheckError;
    procedure SubmitBatch;
  protected
    procedure Execute; override;
  public
    constructor Create(const VRAM: TPS1VRAM; const Initialize: TProc; Type1: Boolean = False);
    destructor Destroy; override;
    procedure Queue(const Env: TPS1DrawEnvironment; SkipParity: Integer; const Words: array of Cardinal);
    procedure Flush;
    // Safe to access only on the emulation thread after Flush.
    property Raster: TPS1Rasterizer read FRaster;
  end;

implementation

uses
  System.Math;

const
  // Drawing time in 1/256 CPU cycles, fitted to ps1-tests gpu/bandwidth: per
  // primitive, per drawn row and per pixel (untextured opaque and
  // semi-transparent, textured by texel depth).
  PrimitiveWork = 16 * 256;
  RowWork = 2 * 256;
  OpaquePixelWork = 133;
  BlendPixelWork = 202;
  TexturePixelWork: array[0..2] of Integer = (268, 420, 712);
  FillPixelWork = 21;
  CopyPixelWork = 343;

  // Interpolated attributes have 12 fraction bits: per-pixel steps are the
  // plane gradients truncated toward zero, and the value at the leftmost
  // vertex is rounded (fitted to the ps1-tests triangle and uv-interpolation
  // captures, which this matches exactly).
  AttributeFraction = 12;
  AttributeOne = Int64(1) shl AttributeFraction;
  AttributeBias = Int64(1) shl (AttributeFraction - 1);

function SignExtend11(Value: Cardinal): Integer; inline;
begin
  Result := Integer(Value and $7FF);
  if Result >= $400 then
    Dec(Result, $800);
end;

function AttributeValue(Value: Int64): Integer; inline;
begin
  // Only the low 32 bits of the shifted value are needed. The sign-fill
  // bits of the arithmetic shift would all be above that range.
  Result := Integer(Value shr AttributeFraction);
end;

// Floor of N / D for D > 0.
function FloorDiv(N, D: Int64): Int64; inline;
begin
  if N >= 0 then
    Result := N div D
  else
    Result := -((D - 1 - N) div D);
end;

function CeilDiv(N, D: Int64): Int64; inline;
begin
  Result := -FloorDiv(-N, D);
end;

function Clamp8(Value: Integer): Integer; inline;
begin
  if Value < 0 then
    Result := 0
  else if Value > 255 then
    Result := 255
  else
    Result := Value;
end;

constructor TPS1Rasterizer.Create(const VRAM: TPS1VRAM; Environment: PPS1DrawEnvironment; MeasureOnly, Type1: Boolean);
begin
  inherited Create;
  FMeasureOnly := MeasureOnly;
  FVRAM := VRAM;
  FYMask := Length(VRAM) div PS1VRAMWidth - 1;
  FType1 := Type1;
  FYShift := 10;
  FOffsetShift := 11;
  if FType1 then
  begin
    FYShift := 12;
    FOffsetShift := 12;
  end;
  FEnv := Environment;
  Reset;
end;

procedure TPS1Rasterizer.Reset;
begin
  FillChar(FClut, SizeOf(FClut), 0);
  FClutCount := 0;
  FClutAttribute := 0;
  SkipParity := -1;
end;

procedure TPS1Rasterizer.InvalidateClut;
begin
  FClutCount := 0;
end;

procedure TPS1Rasterizer.PrepareArea;
begin
  FLeft := Integer(FEnv.AreaTopLeft and $3FF);
  FTop := Integer((FEnv.AreaTopLeft shr FYShift) and Cardinal(FYMask));
  FRight := Integer(FEnv.AreaBottomRight and $3FF);
  FBottom := Integer((FEnv.AreaBottomRight shr FYShift) and Cardinal(FYMask));
  FOffsetX := SignExtend11(FEnv.Offset);
  FOffsetY := SignExtend11(FEnv.Offset shr FOffsetShift);
end;

procedure TPS1Rasterizer.PrepareMode(var Mode: TMode; DrawMode: Cardinal);
begin
  Mode.Blend := Integer((DrawMode shr 5) and 3);
  Mode.Depth := Integer((DrawMode shr 7) and 3);
  Mode.PageX := Integer(DrawMode and $F) * 64;
  Mode.PageY := (Integer(DrawMode and $10) shl 4) or ((Integer(DrawMode and $800) shr 2) and FYMask);
  Mode.Interleaved := False;
  if FType1 then
  begin
    Mode.PageY := Integer(DrawMode and $60) shl 3;
    Mode.Blend := (DrawMode shr 7) and 3;
    Mode.Depth := (DrawMode shr 9) and 3;
    Mode.Interleaved := (DrawMode and $2000) <> 0;
  end;
  if Mode.Depth = 3 then
    Mode.Depth := 2;
  // Texcoord = (Texcoord AND NOT (Mask * 8)) OR ((Offset AND Mask) * 8)
  var Window := FEnv.TextureWindow;
  var MaskU := Integer(Window and $1F) * 8;
  var MaskV := Integer((Window shr 5) and $1F) * 8;
  Mode.WindowAndU := not MaskU and $FF;
  Mode.WindowAndV := not MaskV and $FF;
  Mode.WindowOrU := Integer((Window shr 10) and $1F) * 8 and MaskU;
  Mode.WindowOrV := Integer((Window shr 15) and $1F) * 8 and MaskV;
  Mode.MaskOut := 0;
  if FEnv.MaskSet then
    Mode.MaskOut := $8000;
end;

procedure TPS1Rasterizer.PrepareWork(var Mode: TMode);
begin
  if Mode.Textured then
    Mode.PixelWork := TexturePixelWork[Mode.Depth]
  else if Mode.SemiTransparent then
    Mode.PixelWork := BlendPixelWork
  else
    Mode.PixelWork := OpaquePixelWork;
  Inc(Work, PrimitiveWork);
end;

// The CLUT cache reloads when another palette is used or more entries are
// needed than it holds; VRAM writes alone do not refresh it.
procedure TPS1Rasterizer.LoadClut(const Mode: TMode; Attribute: Cardinal);
begin
  if Mode.Depth = 2 then
    Exit;

  var Needed := 16;
  if Mode.Depth = 1 then
    Needed := 256;
  Attribute := Attribute and (Cardinal(FYMask) shl 6 or $3F);
  if (FClutCount >= Needed) and (FClutAttribute = Attribute) then
    Exit;

  var X := Integer(Attribute and $3F) * 16;
  var Row := Integer((Attribute shr 6) and Cardinal(FYMask)) * PS1VRAMWidth;
  if Device <> nil then
    Device.HostAccess(X, Row div PS1VRAMWidth, Needed, 1, False);
  for var I := 0 to Needed - 1 do
    FClut[I] := FVRAM[Row + ((X + I) and $3FF)];
  FClutCount := Needed;
  FClutAttribute := Attribute;
end;

function TPS1Rasterizer.Texel(const Mode: TMode; U, V: Integer): Word;
begin
  U := (U and Mode.WindowAndU) or Mode.WindowOrU;
  V := (V and Mode.WindowAndV) or Mode.WindowOrV;
  var Row := ((Mode.PageY + V) and FYMask) * PS1VRAMWidth;
  if Mode.Interleaved then
  begin
    case Mode.Depth of
      0:
        begin
          var X := ((U shr 2) and not $3C) or ((V shl 2) and $3C);
          var Y := (V and not $F) or ((U shr 4) and $F);
          var Word_ := FVRAM[((Mode.PageY + Y) and FYMask) * PS1VRAMWidth + ((Mode.PageX + X) and $3FF)];
          Exit(FClut[(Word_ shr ((U and 3) * 4)) and $F]);
        end;
      1:
        begin
          var X := ((U shr 1) and not $78) or ((U shl 2) and $40) or ((V shl 3) and $38);
          var Y := (V and not 7) or ((U shr 5) and 7);
          var Word_ := FVRAM[((Mode.PageY + Y) and FYMask) * PS1VRAMWidth + ((Mode.PageX + X) and $3FF)];
          Exit(FClut[(Word_ shr ((U and 1) * 8)) and $FF]);
        end;
    end;
  end;
  case Mode.Depth of
    0:
      begin
        var Data := FVRAM[Row + Mode.PageX + (U shr 2)];
        Result := FClut[(Data shr ((U and 3) * 4)) and $F];
      end;
    1:
      begin
        var Data := FVRAM[Row + ((Mode.PageX + U shr 1) and $3FF)];
        Result := FClut[(Data shr ((U and 1) * 8)) and $FF];
      end;
  else
    Result := FVRAM[Row + ((Mode.PageX + U) and $3FF)];
  end;
end;

function TPS1Rasterizer.TintTexel(Texture: Word; R, G, B, Dither: Integer): Word;
begin
  var R5 := Clamp8((((Texture and 31) * R) shr 4) + Dither) shr 3;
  var G5 := Clamp8(((((Texture shr 5) and 31) * G) shr 4) + Dither) shr 3;
  var B5 := Clamp8(((((Texture shr 10) and 31) * B) shr 4) + Dither) shr 3;
  Result := Word(R5 or (G5 shl 5) or (B5 shl 10) or (Texture and $8000));
end;

// Colors are 8-bit; Texture is the fetched texel of textured primitives.
procedure TPS1Rasterizer.Shade(const Mode: TMode; X, Y, R, G, B: Integer; Texture: Word);
begin
  var Index := Y * PS1VRAMWidth + X;
  if FEnv.MaskCheck and ((FVRAM[Index] and $8000) <> 0) then
    Exit;

  var Semi := Mode.SemiTransparent;
  var Mask := Mode.MaskOut;
  if Mode.Textured then
  begin
    Semi := Semi and ((Texture and $8000) <> 0);
    Mask := Mask or (Texture and $8000);
    if Mode.Raw and not Semi then
    begin
      FVRAM[Index] := Texture or Mask;
      Exit;
    end;
  end;
  var R5, G5, B5: Integer;
  if Mode.Textured and Mode.Raw then
  begin
    R5 := Texture and $1F;
    G5 := (Texture shr 5) and $1F;
    B5 := (Texture shr 10) and $1F;
  end
  else
  begin
    if Mode.Textured then
    begin
      R := ((Texture and $1F) * R) shr 4;
      G := (((Texture shr 5) and $1F) * G) shr 4;
      B := (((Texture shr 10) and $1F) * B) shr 4;
    end;
    if Mode.Dither then
    begin
      var Offset := DitherTable[Y and 3, X and 3];
      Inc(R, Offset);
      Inc(G, Offset);
      Inc(B, Offset);
    end;
    R5 := Clamp8(R) shr 3;
    G5 := Clamp8(G) shr 3;
    B5 := Clamp8(B) shr 3;
  end;
  if Semi then
  begin
    var Old := FVRAM[Index];
    var OldR := Old and $1F;
    var OldG := (Old shr 5) and $1F;
    var OldB := (Old shr 10) and $1F;
    case Mode.Blend of
      0:
        begin
          R5 := (OldR + R5) shr 1;
          G5 := (OldG + G5) shr 1;
          B5 := (OldB + B5) shr 1;
        end;
      1:
        begin
          R5 := OldR + R5;
          G5 := OldG + G5;
          B5 := OldB + B5;
        end;
      2:
        begin
          R5 := OldR - R5;
          G5 := OldG - G5;
          B5 := OldB - B5;
        end;
    else
      begin
        R5 := OldR + R5 shr 2;
        G5 := OldG + G5 shr 2;
        B5 := OldB + B5 shr 2;
      end;
    end;
    if R5 < 0 then
      R5 := 0
    else if R5 > 31 then
      R5 := 31;
    if G5 < 0 then
      G5 := 0
    else if G5 > 31 then
      G5 := 31;
    if B5 < 0 then
      B5 := 0
    else if B5 > 31 then
      B5 := 31;
  end;
  FVRAM[Index] := Word(R5 or (G5 shl 5) or (B5 shl 10)) or Mask;
end;

// A primitive sampling its own destination has sequential feedback.
// Keep that case on the CPU, including the wrap at the end of a row.
function TPS1Rasterizer.BeginDraw(const Mode: TMode; Left, Top, Right, Bottom: Integer): Boolean;
begin
  Result := False;
  if (Right <= Left) or (Bottom <= Top) then
    Exit;
  if Mode.Textured then
  begin
    var Pitch := 64 shl Mode.Depth;
    var PageY := Mode.PageY and FYMask;
    if (Top < PageY + 256) and (Bottom > PageY) and
      ((Right > Mode.PageX) and (Left < Mode.PageX + Pitch) or
      (Left < Mode.PageX + Pitch - PS1VRAMWidth)) then
    begin
      Device.HostAccess(Mode.PageX, PageY, Pitch, 256, False);
      Device.HostAccess(Left, Top, Right - Left, Bottom - Top, True);
      Exit;
    end;
  end;
  FParams := Default(TPS1RasterParams);
  FParams.X := Left;
  FParams.Y := Top;
  FParams.Width := Right - Left;
  FParams.Height := Bottom - Top;
  FParams.Flags := Ord(Mode.Textured) or (Ord(Mode.Raw) shl 1) or (Ord(Mode.Dither) shl 2) or
    (Ord(Mode.SemiTransparent) shl 3) or (Ord(FEnv.MaskCheck) shl 4) or (Ord(Mode.Interleaved) shl 5);
  FParams.Blend := Mode.Blend;
  FParams.Depth := Mode.Depth;
  FParams.Mask := Mode.MaskOut;
  FParams.AndU := Mode.WindowAndU;
  FParams.OrU := Mode.WindowOrU;
  FParams.AndV := Mode.WindowAndV;
  FParams.OrV := Mode.WindowOrV;
  FParams.PageX := Mode.PageX;
  FParams.PageY := Mode.PageY and FYMask;
  FillChar(FSpans[0], FParams.Height * SizeOf(TPS1Span), 0);
  Result := True;
end;

function TPS1Rasterizer.DrawSpan(Y: Integer): PPS1Span;
begin
  Result := @FSpans[Y - FParams.Y];
end;

procedure TPS1Rasterizer.FinishDraw;
begin
  Device.Draw(FParams, @FSpans[0], FClut);
end;

// Polygons cover pixels whose top-left corner lies inside the triangle; the
// right and bottom edges are excluded. Attributes are linear in X and Y.
procedure TPS1Rasterizer.Triangle(const V0, V1, V2: TVertex; const Mode: TMode);
var
  P: array[0..2] of TVertex;
  GradX, GradY, Base, Acc: array[0..4] of Int64;
  Planes: array[0..4] of Integer;
begin
  var MinX := Min(V0.X, Min(V1.X, V2.X));
  var MaxX := Max(V0.X, Max(V1.X, V2.X));
  var MinY := Min(V0.Y, Min(V1.Y, V2.Y));
  var MaxY := Max(V0.Y, Max(V1.Y, V2.Y));
  if (MaxX - MinX >= 1024) or (MaxY - MinY >= 512) then
    Exit;

  var Area := Int64(V1.X - V0.X) * (V2.Y - V0.Y) - Int64(V2.X - V0.X) * (V1.Y - V0.Y);
  if Area = 0 then
    Exit;

  var RowFirst := MinY;
  if RowFirst < FTop then
    RowFirst := FTop;
  var RowLast := MaxY - 1;
  if RowLast > FBottom then
    RowLast := FBottom;
  if RowLast < RowFirst then
    Exit;
  if (MaxX <= FLeft) or (MinX > FRight) then
  begin
    // Clipped spans still account for every row in the guest timing.
    Inc(Work, (RowLast - RowFirst + 1) * RowWork);
    Exit;
  end;

  // Attribute planes relative to the leftmost vertex O: 0..2 color, 3..4
  // texcoords.
  var O := V0;
  if (V1.X < O.X) or ((V1.X = O.X) and (V1.Y < O.Y)) then
    O := V1;
  if (V2.X < O.X) or ((V2.X = O.X) and (V2.Y < O.Y)) then
    O := V2;
  var PlaneCount := 0;
  var NeedColor := Mode.Shaded and not (Mode.Textured and Mode.Raw) and not FMeasureOnly;
  for var I := 0 to 4 do
    if ((I < 3) and NeedColor) or ((I >= 3) and Mode.Textured and not FMeasureOnly) then
    begin
      Planes[PlaneCount] := I;
      Inc(PlaneCount);
      var A0, A1, A2, AO: Integer;
      case I of
        0:
          begin
            A0 := V0.R;
            A1 := V1.R;
            A2 := V2.R;
            AO := O.R;
          end;
        1:
          begin
            A0 := V0.G;
            A1 := V1.G;
            A2 := V2.G;
            AO := O.G;
          end;
        2:
          begin
            A0 := V0.B;
            A1 := V1.B;
            A2 := V2.B;
            AO := O.B;
          end;
        3:
          begin
            A0 := V0.U;
            A1 := V1.U;
            A2 := V2.U;
            AO := O.U;
          end;
      else
        begin
          A0 := V0.V;
          A1 := V1.V;
          A2 := V2.V;
          AO := O.V;
        end;
      end;
      var NumX := Int64(A1 - A0) * (V2.Y - V0.Y) - Int64(A2 - A0) * (V1.Y - V0.Y);
      var NumY := Int64(A2 - A0) * (V1.X - V0.X) - Int64(A1 - A0) * (V2.X - V0.X);
      GradX[I] := NumX * AttributeOne div Area;
      GradY[I] := NumY * AttributeOne div Area;
      Base[I] := Int64(AO) * AttributeOne + AttributeBias;
    end;

  // Sort by Y: top, middle, bottom.
  P[0] := V0;
  P[1] := V1;
  P[2] := V2;
  if P[1].Y < P[0].Y then
  begin
    var T := P[0];
    P[0] := P[1];
    P[1] := T;
  end;
  if P[2].Y < P[1].Y then
  begin
    var T := P[1];
    P[1] := P[2];
    P[2] := T;
  end;
  if P[1].Y < P[0].Y then
  begin
    var T := P[0];
    P[0] := P[1];
    P[1] := T;
  end;
  // The middle vertex lies left of the long edge when Side < 0.
  var Side := Int64(P[1].X - P[0].X) * (P[2].Y - P[0].Y) - Int64(P[2].X - P[0].X) * (P[1].Y - P[0].Y);

  var R := V0.R;
  var G := V0.G;
  var B := V0.B;
  var OpaqueTexture := Mode.Textured and not Mode.SemiTransparent and not FEnv.MaskCheck;
  var RawTexture := Mode.Raw or (not NeedColor and not Mode.Dither and (R = 128) and (G = 128) and (B = 128));
  var Accelerate := (Device <> nil) and not FMeasureOnly and
    BeginDraw(Mode, Max(MinX, FLeft), RowFirst, Min(MaxX, FRight + 1), RowLast + 1);
  if Accelerate then
  begin
    Acc[0] := R shl AttributeFraction;
    Acc[1] := G shl AttributeFraction;
    Acc[2] := B shl AttributeFraction;
    Acc[3] := 0;
    Acc[4] := 0;
    for var J := 0 to PlaneCount - 1 do
      FParams.Step[Planes[J]] := Cardinal(GradX[Planes[J]]);
  end;
  for var Y := RowFirst to RowLast do
  begin
    Inc(Work, RowWork);
    if (Y and 1) = SkipParity then
      Continue;
    // Each boundary is the first pixel at or right of its edge.
    var LongX := P[0].X + CeilDiv(Int64(Y - P[0].Y) * (P[2].X - P[0].X), P[2].Y - P[0].Y);
    var ShortX: Int64;
    if Y < P[1].Y then
      ShortX := P[0].X + CeilDiv(Int64(Y - P[0].Y) * (P[1].X - P[0].X), P[1].Y - P[0].Y)
    else
      ShortX := P[1].X + CeilDiv(Int64(Y - P[1].Y) * (P[2].X - P[1].X), P[2].Y - P[1].Y);
    var Left := LongX;
    var Right := ShortX;
    if Side < 0 then
    begin
      Left := ShortX;
      Right := LongX;
    end;
    if Left < FLeft then
      Left := FLeft;
    if Right > FRight + 1 then
      Right := FRight + 1;
    if Left >= Right then
      Continue;

    Inc(Work, (Right - Left) * Mode.PixelWork);
    if FMeasureOnly then
      Continue;
    var X0 := Integer(Left);
    for var J := 0 to PlaneCount - 1 do
    begin
      var I := Planes[J];
      Acc[I] := Base[I] + (X0 - O.X) * GradX[I] + (Y - O.Y) * GradY[I];
    end;
    if Accelerate then
    begin
      var Span := DrawSpan(Y);
      Span.Left := X0;
      Span.Right := Integer(Right);
      for var I := 0 to 4 do
        Span.A[I] := Cardinal(Acc[I]);
      Continue;
    end;
    if OpaqueTexture then
    begin
      var U := Acc[3];
      var V := Acc[4];
      var DU := GradX[3];
      var DV := GradX[4];
      var Target := PWord(@FVRAM[Y * PS1VRAMWidth + X0]);
      var Mask := Mode.MaskOut;
      if RawTexture then
      begin
        for var X := X0 to Integer(Right) - 1 do
        begin
          var Texture := Texel(Mode, AttributeValue(U) and $FF, AttributeValue(V) and $FF);
          if Texture <> 0 then
            Target^ := Texture or Mask;
          Inc(Target);
          Inc(U, DU);
          Inc(V, DV);
        end;
      end
      else
      begin
        var Dither := 0;
        for var X := X0 to Integer(Right) - 1 do
        begin
          var Texture := Texel(Mode, AttributeValue(U) and $FF, AttributeValue(V) and $FF);
          if Texture <> 0 then
          begin
            if NeedColor then
            begin
              R := Clamp8(AttributeValue(Acc[0]));
              G := Clamp8(AttributeValue(Acc[1]));
              B := Clamp8(AttributeValue(Acc[2]));
            end;
            if Mode.Dither then
              Dither := DitherTable[Y and 3, X and 3];
            Target^ := TintTexel(Texture, R, G, B, Dither) or Mask;
          end;
          Inc(Target);
          Inc(U, DU);
          Inc(V, DV);
          if NeedColor then
          begin
            Inc(Acc[0], GradX[0]);
            Inc(Acc[1], GradX[1]);
            Inc(Acc[2], GradX[2]);
          end;
        end;
      end;
      Continue;
    end;
    for var X := X0 to Integer(Right) - 1 do
    begin
      if NeedColor then
      begin
        R := Clamp8(AttributeValue(Acc[0]));
        G := Clamp8(AttributeValue(Acc[1]));
        B := Clamp8(AttributeValue(Acc[2]));
      end;
      var Texture: Word := 0;
      if Mode.Textured then
        Texture := Texel(Mode, AttributeValue(Acc[3]) and $FF, AttributeValue(Acc[4]) and $FF);
      if not Mode.Textured or (Texture <> 0) then
        Shade(Mode, X, Y, R, G, B, Texture);
      // Planes holds 0..2 with NeedColor and 3..4 when textured.
      if NeedColor then
      begin
        Inc(Acc[0], GradX[0]);
        Inc(Acc[1], GradX[1]);
        Inc(Acc[2], GradX[2]);
      end;
      if Mode.Textured then
      begin
        Inc(Acc[3], GradX[3]);
        Inc(Acc[4], GradX[4]);
      end;
    end;
  end;
  if Accelerate then
    FinishDraw;
end;

procedure TPS1Rasterizer.Polygon(const Words: array of Cardinal);
var
  V: array[0..3] of TVertex;
  Mode: TMode;
begin
  var Op := Words[0] shr 24;
  var Count := 3;
  if (Op and $08) <> 0 then
    Count := 4;
  Mode.Shaded := (Op and $10) <> 0;
  Mode.Textured := (Op and $04) <> 0;
  Mode.SemiTransparent := (Op and $02) <> 0;
  Mode.Raw := (Op and $01) <> 0;

  var Clut: Cardinal := 0;
  var Page: Cardinal := 0;
  var P := 1;
  for var I := 0 to Count - 1 do
  begin
    var Color := Words[0];
    if Mode.Shaded and (I > 0) then
    begin
      Color := Words[P];
      Inc(P);
    end;
    var Vertex := Words[P];
    Inc(P);
    V[I].R := Integer(Color and $FF);
    V[I].G := Integer((Color shr 8) and $FF);
    V[I].B := Integer((Color shr 16) and $FF);
    V[I].X := SignExtend11(Vertex);
    V[I].Y := SignExtend11(Vertex shr 16);
    V[I].U := 0;
    V[I].V := 0;
    if Mode.Textured then
    begin
      var UV := Words[P];
      Inc(P);
      V[I].U := Integer(UV and $FF);
      V[I].V := Integer((UV shr 8) and $FF);
      case I of
        0:
          Clut := UV shr 16;
        1:
          Page := UV shr 16;
      end;
    end;
  end;

  if Mode.Textured then
  begin
    // The page attribute replaces E1h bits 0..8 (and the texture disable
    // bit when GP1(09h) allows it).
    var Bits: Cardinal := $1FF;
    if FType1 then
      Bits := $27EF
    else if (FYMask > $1FF) or FEnv.TextureDisableAllowed then
      Bits := $9FF;
    FEnv.DrawMode := (FEnv.DrawMode and not Bits) or (Page and Bits);
    if (FYMask = $1FF) and ((FEnv.DrawMode and $800) <> 0) then
      Mode.Textured := False;
  end;
  PrepareArea;
  PrepareMode(Mode, FEnv.DrawMode);
  Mode.Dither := not FType1 and ((FEnv.DrawMode and $200) <> 0) and (Mode.Shaded or (Mode.Textured and not Mode.Raw));
  PrepareWork(Mode);
  if Mode.Textured and not FMeasureOnly then
    LoadClut(Mode, Clut);
  for var I := 0 to Count - 1 do
  begin
    Inc(V[I].X, FOffsetX);
    Inc(V[I].Y, FOffsetY);
  end;
  if (FLeft > FRight) or (FTop > FBottom) then
    Exit;

  Triangle(V[0], V[1], V[2], Mode);
  if Count = 4 then
    Triangle(V[1], V[2], V[3], Mode);
end;

// Lines include both end points and step one pixel along the major axis. The
// minor coordinate is rounded to nearest, X ties down and Y ties up; colors
// step like polygon attributes (ps1-tests lines, matched exactly).
procedure TPS1Rasterizer.Line(const Words: array of Cardinal);
begin
  var Op := Words[0] shr 24;
  if (Op and $10) <> 0 then
    Line(Words[0], Words[1], Words[2], Words[3], True, (Op and 2) <> 0)
  else
    Line(Words[0], Words[1], Words[0], Words[2], False, (Op and 2) <> 0);
end;

procedure TPS1Rasterizer.Line(Color0, Vertex0, Color1, Vertex1: Cardinal; Shaded, SemiTransparent: Boolean);
var
  Mode: TMode;
begin
  PrepareArea;
  Mode := Default(TMode);
  PrepareMode(Mode, FEnv.DrawMode);
  Mode.Shaded := Shaded;
  Mode.SemiTransparent := SemiTransparent;
  Mode.Dither := not FType1 and ((FEnv.DrawMode and $200) <> 0);
  PrepareWork(Mode);
  if (FLeft > FRight) or (FTop > FBottom) then
    Exit;

  var X0 := SignExtend11(Vertex0) + FOffsetX;
  var Y0 := SignExtend11(Vertex0 shr 16) + FOffsetY;
  var X1 := SignExtend11(Vertex1) + FOffsetX;
  var Y1 := SignExtend11(Vertex1 shr 16) + FOffsetY;
  var DX := X1 - X0;
  var DY := Y1 - Y0;
  if (Abs(DX) >= 1024) or (Abs(DY) >= 512) then
    Exit;

  var R0 := Integer(Color0 and $FF);
  var G0 := Integer((Color0 shr 8) and $FF);
  var B0 := Integer((Color0 shr 16) and $FF);
  var Steps := Abs(DX);
  if Abs(DY) > Steps then
    Steps := Abs(DY);
  var StepR: Int64 := 0;
  var StepG: Int64 := 0;
  var StepB: Int64 := 0;
  if Shaded and (Steps > 0) and not FMeasureOnly then
  begin
    StepR := (Integer(Color1 and $FF) - R0) * AttributeOne div Steps;
    StepG := (Integer((Color1 shr 8) and $FF) - G0) * AttributeOne div Steps;
    StepB := (Integer((Color1 shr 16) and $FF) - B0) * AttributeOne div Steps;
  end;
  if Device <> nil then
  begin
    var Left := Max(FLeft, Min(X0, X1));
    var Top := Max(FTop, Min(Y0, Y1));
    Device.HostAccess(Left, Top, Min(FRight, Max(X0, X1)) - Left + 1,
      Min(FBottom, Max(Y0, Y1)) - Top + 1, True);
  end;
  for var K := 0 to Steps do
  begin
    var X := X0;
    var Y := Y0;
    if Steps > 0 then
    begin
      X := X0 + Integer(CeilDiv(Int64(2 * K) * DX - Steps, 2 * Steps));
      Y := Y0 + Integer(FloorDiv(Int64(2 * K) * DY + Steps, 2 * Steps));
    end;
    if (X < FLeft) or (X > FRight) or (Y < FTop) or (Y > FBottom) or ((Y and 1) = SkipParity) then
      Continue;
    Inc(Work, Mode.PixelWork);
    if not FMeasureOnly then
      Shade(Mode, X, Y, AttributeValue(R0 * AttributeOne + AttributeBias + K * StepR),
        AttributeValue(G0 * AttributeOne + AttributeBias + K * StepG),
        AttributeValue(B0 * AttributeOne + AttributeBias + K * StepB), 0);
  end;
end;

procedure TPS1Rasterizer.Rectangle(const Words: array of Cardinal);
var
  Mode: TMode;
begin
  var Op := Words[0] shr 24;
  Mode := Default(TMode);
  PrepareArea;
  PrepareMode(Mode, FEnv.DrawMode);
  Mode.Textured := ((Op and $04) <> 0) and ((FYMask > $1FF) or ((FEnv.DrawMode and $800) = 0));
  Mode.SemiTransparent := (Op and $02) <> 0;
  Mode.Raw := (Op and $01) <> 0;
  PrepareWork(Mode);
  if (FLeft > FRight) or (FTop > FBottom) then
    Exit;

  var P := 2;
  var UV: Cardinal := 0;
  if (Op and $04) <> 0 then
  begin
    UV := Words[2];
    Inc(P);
  end;
  var Width, Height: Integer;
  case (Op shr 3) and 3 of
    1:
      begin
        Width := 1;
        Height := 1;
      end;
    2:
      begin
        Width := 8;
        Height := 8;
      end;
    3:
      begin
        Width := 16;
        Height := 16;
      end;
  else
    Width := Integer(Words[P] and $3FF);
    Height := Integer((Words[P] shr 16) and Cardinal(FYMask));
  end;
  if Mode.Textured and not FMeasureOnly then
    LoadClut(Mode, UV shr 16);

  var X0 := SignExtend11(Words[1]) + FOffsetX;
  var Y0 := SignExtend11(Words[1] shr 16) + FOffsetY;
  var R := Integer(Words[0] and $FF);
  var G := Integer((Words[0] shr 8) and $FF);
  var B := Integer((Words[0] shr 16) and $FF);
  // An X-flipped rectangle samples texel U0+1 first (ps1-tests texture-flip).
  var StartU := Integer(UV and $FF);
  var StepU := 1;
  if not FType1 and ((FEnv.DrawMode and $1000) <> 0) then
  begin
    StepU := -1;
    Inc(StartU);
  end;
  var StepV := 1;
  if not FType1 and ((FEnv.DrawMode and $2000) <> 0) then
    StepV := -1;
  var ColumnFirst := FLeft - X0;
  if ColumnFirst < 0 then
    ColumnFirst := 0;
  var ColumnLast := FRight - X0;
  if ColumnLast > Width - 1 then
    ColumnLast := Width - 1;
  var Accelerate := (Device <> nil) and not FMeasureOnly and
    BeginDraw(Mode, X0 + ColumnFirst, Max(Y0, FTop), X0 + ColumnLast + 1, Min(Y0 + Height, FBottom + 1));
  if Accelerate then
    FParams.Step[3] := Cardinal(StepU shl AttributeFraction);
  for var Row := 0 to Height - 1 do
  begin
    var Y := Y0 + Row;
    if (Y < FTop) or (Y > FBottom) then
      Continue;
    Inc(Work, RowWork);
    if ((Y and 1) = SkipParity) or (ColumnFirst > ColumnLast) then
      Continue;
    Inc(Work, (ColumnLast - ColumnFirst + 1) * Mode.PixelWork);
    if FMeasureOnly then
      Continue;
    var V := (Integer((UV shr 8) and $FF) + Row * StepV) and $FF;
    if Accelerate then
    begin
      var Span := DrawSpan(Y);
      Span.Left := X0 + ColumnFirst;
      Span.Right := X0 + ColumnLast + 1;
      Span.A[0] := R shl AttributeFraction;
      Span.A[1] := G shl AttributeFraction;
      Span.A[2] := B shl AttributeFraction;
      Span.A[3] := ((StartU + ColumnFirst * StepU) and $FF) shl AttributeFraction;
      Span.A[4] := V shl AttributeFraction;
      Continue;
    end;
    for var Column := ColumnFirst to ColumnLast do
    begin
      var X := X0 + Column;
      var Texture: Word := 0;
      if Mode.Textured then
      begin
        Texture := Texel(Mode, (StartU + Column * StepU) and $FF, V);
        if Texture = 0 then
          Continue;
      end;
      Shade(Mode, X, Y, R, G, B, Texture);
    end;
  end;
  if Accelerate then
    FinishDraw;
end;

procedure TPS1Rasterizer.Fill(const Words: array of Cardinal);
var
  RowPixels: array[0..PS1VRAMWidth - 1] of Word;
begin
  var X := Integer(Words[1] and $3F0);
  var Y := Integer((Words[1] shr 16) and Cardinal(FYMask));
  var Width := Integer(((Words[2] and $3FF) + $F) and not Cardinal($F));
  var Height := Integer((Words[2] shr 16) and Cardinal(FYMask));
  Inc(Work, Int64(Width) * Height * FillPixelWork);
  if FMeasureOnly or (Width = 0) or (Height = 0) then
    Exit;

  var C := Words[0];
  var Color := Word(((C shr 3) and $1F) or (((C shr 11) and $1F) shl 5) or (((C shr 19) and $1F) shl 10));
  if Device <> nil then
  begin
    // Fill ignores the drawing mask, area and field parity.
    for var Row := 0 to Height - 1 do
    begin
      var Span: PPS1Span := @FSpans[Row];
      Span^.A[0] := (C and 255) shl AttributeFraction;
      Span^.A[1] := ((C shr 8) and 255) shl AttributeFraction;
      Span^.A[2] := ((C shr 16) and 255) shl AttributeFraction;
    end;
    var Top := Y;
    while Height > 0 do
    begin
      var Left := X;
      var Remaining := Width;
      var Rows := Min(Height, FYMask + 1 - Top);
      while Remaining > 0 do
      begin
        var Count := Min(Remaining, PS1VRAMWidth - Left);
        FParams := Default(TPS1RasterParams);
        FParams.X := Left;
        FParams.Y := Top;
        FParams.Width := Count;
        FParams.Height := Rows;
        for var Row := 0 to Rows - 1 do
        begin
          FSpans[Row].Left := Left;
          FSpans[Row].Right := Left + Count;
        end;
        FinishDraw;
        Dec(Remaining, Count);
        Left := 0;
      end;
      Dec(Height, Rows);
      Top := 0;
    end;
    Exit;
  end;
  var First := Width;
  if First > PS1VRAMWidth - X then
    First := PS1VRAMWidth - X;
  var Rest := Width - First;
  for var Column := 0 to Width - 1 do
    RowPixels[Column] := Color;
  for var Row := 0 to Height - 1 do
  begin
    var Dest := ((Y + Row) and FYMask) * PS1VRAMWidth;
    Move(RowPixels[0], FVRAM[Dest + X], First * SizeOf(Word));
    if Rest > 0 then
      Move(RowPixels[0], FVRAM[Dest], Rest * SizeOf(Word));
  end;
end;

// Snapshot each source row before writing it, but visit rows top to bottom.
procedure TPS1Rasterizer.CopyRect(const Words: array of Cardinal);
var
  RowPixels: array[0..PS1VRAMWidth - 1] of Word;
begin
  var SourceX := Integer(Words[1] and $3FF);
  var SourceY := Integer((Words[1] shr 16) and Cardinal(FYMask));
  var DestX := Integer(Words[2] and $3FF);
  var DestY := Integer((Words[2] shr 16) and Cardinal(FYMask));
  var Width := Integer((Sub32(Words[3] and $FFFF, 1) and $3FF) + 1);
  var Height := Integer((Sub32(Words[3] shr 16, 1) and Cardinal(FYMask)) + 1);
  Inc(Work, Int64(Width) * Height * CopyPixelWork);
  if FMeasureOnly then
    Exit;

  if Device <> nil then
  begin
    Device.HostAccess(SourceX, SourceY, Width, Height, False);
    Device.HostAccess(DestX, DestY, Width, Height, True);
  end;
  var SourceFirst := Width;
  if SourceFirst > PS1VRAMWidth - SourceX then
    SourceFirst := PS1VRAMWidth - SourceX;
  var DestFirst := Width;
  if DestFirst > PS1VRAMWidth - DestX then
    DestFirst := PS1VRAMWidth - DestX;
  var Mask := Word(Ord(FEnv.MaskSet) shl 15);
  for var Row := 0 to Height - 1 do
  begin
    var Source := ((SourceY + Row) and FYMask) * PS1VRAMWidth;
    var Dest := ((DestY + Row) and FYMask) * PS1VRAMWidth;
    Move(FVRAM[Source + SourceX], RowPixels[0], SourceFirst * SizeOf(Word));
    if SourceFirst < Width then
      Move(FVRAM[Source], RowPixels[SourceFirst], (Width - SourceFirst) * SizeOf(Word));
    if not FEnv.MaskCheck and (Mask = 0) then
    begin
      Move(RowPixels[0], FVRAM[Dest + DestX], DestFirst * SizeOf(Word));
      if DestFirst < Width then
        Move(RowPixels[DestFirst], FVRAM[Dest], (Width - DestFirst) * SizeOf(Word));
    end
    else
      for var Column := 0 to Width - 1 do
      begin
        var Index := Dest + ((DestX + Column) and $3FF);
        if not FEnv.MaskCheck or ((FVRAM[Index] and $8000) = 0) then
          FVRAM[Index] := RowPixels[Column] or Mask;
      end;
  end;
end;

procedure TPS1Rasterizer.SerializeState(State: TStateArchive);
begin
  State.Field(FClut, SizeOf(FClut));
  State.Field(FClutCount, SizeOf(FClutCount));
  State.Field(FClutAttribute, SizeOf(FClutAttribute));
  if State.Loading and (FClutCount <> 0) and (FClutCount <> 16) and (FClutCount <> 256) then
    raise EReadError.Create('PS1 snapshot CLUT cache');
end;

constructor TPS1RasterWorker.Create(const VRAM: TPS1VRAM; const Initialize: TProc; Type1: Boolean);
begin
  inherited Create(False);
  FInitialize := Initialize;
  FReady := TEvent.Create(nil, False, False, '');
  FDone := TEvent.Create(nil, False, False, '');
  FRaster := TPS1Rasterizer.Create(VRAM, @FEnv, False, Type1);
end;

destructor TPS1RasterWorker.Destroy;
begin
  Terminate;
  if FReady <> nil then
    FReady.SetEvent;
  inherited;
  FRaster.Free;
  FDone.Free;
  FReady.Free;
end;

procedure TPS1RasterWorker.CheckError;
begin
  if TInterlocked.CompareExchange(FFailed, 0, 0) <> 0 then
    raise EPS1Error.Create(FError);
end;

procedure TPS1RasterWorker.WaitForProgress;
begin
  CheckError;
  if FDone.WaitFor(INFINITE) <> wrSignaled then
    raise EPS1Error.Create('Waiting for PS1 rasterizer failed');
end;

procedure TPS1RasterWorker.SubmitBatch;
begin
  // Publish only after the full batch is visible. The consumer publishes
  // its own index after its last access, before a slot can be reused.
  FCounts[FWriteSeq and QueueMask] := FWriteCount;
  FWriteCount := 0;
  Inc(FWriteSeq);
  TInterlocked.Exchange(FPublished, FWriteSeq);
  FReady.SetEvent;
end;

procedure TPS1RasterWorker.Queue(const Env: TPS1DrawEnvironment; SkipParity: Integer; const Words: array of Cardinal);
begin
  if FWriteCount = 0 then
    while FWriteSeq - TInterlocked.Read(FConsumed) >= QueueSize do
      WaitForProgress;
  var Job: ^TCommand := @FBatches[FWriteSeq and QueueMask, FWriteCount];
  Job.Env := Env;
  Job.Count := Length(Words);
  Job.SkipParity := SkipParity;
  Move(Words[0], Job.Words[0], Job.Count * SizeOf(Cardinal));
  Inc(FWriteCount);
  if FWriteCount = BatchSize then
    SubmitBatch;
end;

procedure TPS1RasterWorker.Flush;
begin
  if FWriteCount > 0 then
    SubmitBatch;
  while TInterlocked.Read(FConsumed) <> FWriteSeq do
    WaitForProgress;
  CheckError;
end;

procedure TPS1RasterWorker.Execute;
begin
  var ReadSeq: Int64 := 0;
  try
    if Assigned(FInitialize) then
      FInitialize;
    FInitialize := nil;
    while not Terminated do
    begin
      var Limit := TInterlocked.Read(FPublished);
      if ReadSeq = Limit then
      begin
        if FReady.WaitFor(INFINITE) <> wrSignaled then
          raise EPS1Error.Create('Waiting for PS1 raster commands failed');
        Continue;
      end;
      while (ReadSeq < Limit) and not Terminated do
      begin
        var Batch := ReadSeq and QueueMask;
        for var I := 0 to FCounts[Batch] - 1 do
        begin
          var Job: ^TCommand := @FBatches[Batch, I];
          FEnv := Job.Env;
          FRaster.SkipParity := Job.SkipParity;
          case Job.Words[0] shr 29 of
            0:
              FRaster.Fill(Slice(Job.Words, Job.Count));
            1:
              FRaster.Polygon(Slice(Job.Words, Job.Count));
            2:
              FRaster.Line(Slice(Job.Words, Job.Count));
            3:
              FRaster.Rectangle(Slice(Job.Words, Job.Count));
            4:
              FRaster.CopyRect(Slice(Job.Words, Job.Count));
          end;
        end;
        FRaster.Work := 0;
        Inc(ReadSeq);
      end;
      TInterlocked.Exchange(FConsumed, ReadSeq);
      FDone.SetEvent;
    end;
  except
    on E: Exception do
    begin
      FError := 'PS1 rasterizer: ' + E.Message;
      TInterlocked.Exchange(FFailed, 1);
      FDone.SetEvent;
    end;
  end;
end;

end.

