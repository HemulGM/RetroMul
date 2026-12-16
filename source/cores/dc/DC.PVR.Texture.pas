unit DC.PVR.Texture;

// PowerVR2 textures decoded to ARGB8888: twiddled and scan-order layouts,
// stride textures, VQ compression, 4/8-bit palettes, ARGB1555/RGB565/
// ARGB4444/YUV422 and bump maps (kept raw), with mipmap chains. Decoded
// textures are cached and revalidated against VRAM page write generations
// and the palette generation.
{$IFDEF DC_CHECKED}{$Q+}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}
{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Generics.Collections, DC.Memory;

const
  TexARGB1555 = 0;
  TexRGB565 = 1;
  TexARGB4444 = 2;
  TexYUV422 = 3;
  TexBump = 4;
  TexPal4 = 5;
  TexPal8 = 6;

type
  TPVRTexture = class
  public
    TCW, SizeBits, PaletteKey: Cardinal;
    Width, Height: Integer;   // largest level
    Levels: Integer;          // 1 without mipmaps
    LevelOffset: array[0..10] of Integer;
    LevelShift: array[0..10] of Integer; // log2 width of each level
    Texels: TArray<Cardinal>;
    // Large 4-bit sprite atlases may be reused with many palette banks.
    // Only the renderer's preparation thread fills these 8x8 blocks.
    Blocks: TBytes;
    Colors4: array[0..15] of Cardinal;
    Format: Integer;
    // Validation.
    FirstPage, LastPage: Integer;
    Gens: TArray<Cardinal>;
    Revision: Int64;
    PaletteGen: Cardinal;
    PaletteBase: Integer;
    PaletteBank: TArray<Cardinal>;
    LastUse: Int64;
    // The scene it was last validated in.
    Checked: Int64;
  end;

  TPVRTextureCache = class
  private
    FMemory: TDCMemory;
    FTextures: TDictionary<UInt64, TPVRTexture>;
    FColors16: array[TexARGB1555..TexARGB4444] of TArray<Cardinal>;
    FClock: Int64;
    // The current scene and the texture Get returned last in it.
    FScene: Int64;
    FPaletteGen: Cardinal;
    FPaletteHash: UInt64;
    FLast: TPVRTexture;
    FLastKey: UInt64;
    procedure Decode(T: TPVRTexture; const Palette: array of Cardinal; PalFormat: Cardinal; Stride: Integer);
    function Valid(T: TPVRTexture; const Palette: array of Cardinal; PaletteGen: Cardinal): Boolean;
  public
    FastScanOrder, SparsePal4: Boolean;
    procedure PreparePal4(T: TPVRTexture; X0, Y0, X1, Y1: Integer);
    constructor Create(Memory: TDCMemory);
    destructor Destroy; override;
    procedure Clear;
    // Starts a scene: textures are validated against VRAM and the palette
    // once per scene, which must not change them until the next.
    procedure NewScene;
    function PaletteGeneration(Hash: UInt64): Cardinal;
    // Texture for a TCW and the TSP size bits (U size 5..3, V size 2..0).
    function Get(TCW, TSP: Cardinal; const Palette: array of Cardinal; PalFormat, PaletteGen: Cardinal; Stride: Integer): TPVRTexture;
    // Drops the least recently used half above MaxTextures, never a texture
    // used since Clock was Mark (the current scene's).
    procedure Trim(MaxTextures: Integer; Mark: Int64);
    property Clock: Int64 read FClock;
  end;

function Twiddle(X, Y, Width, Height: Integer): Integer;

function DecodeTexel(Value: Cardinal; Format: Integer): Cardinal;

function YUVToARGB(Y, U, V: Integer): Cardinal;

implementation

function Spread(V: Integer): Integer; inline;
begin
  // Bits of V moved to even positions.
  V := V and $3FF;
  V := (V or (V shl 8)) and $00FF00FF;
  V := (V or (V shl 4)) and $0F0F0F0F;
  V := (V or (V shl 2)) and $33333333;
  V := (V or (V shl 1)) and $55555555;
  Result := V;
end;

function Twiddle(X, Y, Width, Height: Integer): Integer;
begin
  // Morton order with V in the low bit; rectangular textures are a row of
  // squares of the smaller side.
  if Width = Height then
    Exit((Spread(X) shl 1) or Spread(Y));
  if Width > Height then
    Result := (X div Height) * Height * Height + ((Spread(X mod Height) shl 1) or Spread(Y))
  else
    Result := (Y div Width) * Width * Width + ((Spread(X) shl 1) or Spread(Y mod Width));
end;

function Expand5(V: Cardinal): Cardinal; inline;
begin
  Result := (V shl 3) or (V shr 2);
end;

function Expand6(V: Cardinal): Cardinal; inline;
begin
  Result := (V shl 2) or (V shr 4);
end;

function DecodeTexel(Value: Cardinal; Format: Integer): Cardinal;
begin
  case Format of
    TexARGB1555:
      begin
        Result := (Expand5((Value shr 10) and 31) shl 16) or (Expand5((Value shr 5) and 31) shl 8) or
          Expand5(Value and 31);
        if (Value and $8000) <> 0 then
          Result := Result or $FF000000;
      end;
    TexRGB565:
      Result := $FF000000 or (Expand5((Value shr 11) and 31) shl 16) or (Expand6((Value shr 5) and 63) shl 8) or
        Expand5(Value and 31);
    TexARGB4444:
      Result := (((Value shr 12) and 15) * $11 shl 24) or (((Value shr 8) and 15) * $11 shl 16) or
        (((Value shr 4) and 15) * $11 shl 8) or ((Value and 15) * $11);
  else
    // ARGB8888 palette entries and raw bump values.
    Result := Value;
  end;
end;

function Clamp8(V: Integer): Cardinal; inline;
begin
  if V < 0 then
    Result := 0
  else if V > 255 then
    Result := 255
  else
    Result := Cardinal(V);
end;

function YUVToARGB(Y, U, V: Integer): Cardinal;
begin
  // ITU-R BT.601 with the coefficients the PVR uses (fixed point /16384).
  U := U - 128;
  V := V - 128;
  var R := Y + (22970 * V) div 16384;
  var G := Y - (5638 * U + 11700 * V) div 16384;
  var B := Y + (29032 * U) div 16384;
  Result := $FF000000 or (Clamp8(R) shl 16) or (Clamp8(G) shl 8) or Clamp8(B);
end;

{ TPVRTextureCache }

constructor TPVRTextureCache.Create(Memory: TDCMemory);
begin
  inherited Create;
  FMemory := Memory;
  FTextures := TDictionary<UInt64, TPVRTexture>.Create;
end;

destructor TPVRTextureCache.Destroy;
begin
  Clear;
  FTextures.Free;
  inherited;
end;

procedure TPVRTextureCache.Clear;
begin
  for var T in FTextures.Values do
    T.Free;
  FTextures.Clear;
  FLast := nil;
end;

function TPVRTextureCache.PaletteGeneration(Hash: UInt64): Cardinal;
begin
  if Hash <> FPaletteHash then
  begin
    FPaletteHash := Hash;
    Inc(FPaletteGen);
  end;
  Result := FPaletteGen;
end;

procedure TPVRTextureCache.NewScene;
begin
  Inc(FScene);
  FLast := nil;
end;

procedure TPVRTextureCache.Trim(MaxTextures: Integer; Mark: Int64);
begin
  if FTextures.Count <= MaxTextures then
    Exit;
  // Drop the least recently used half.
  var Stamps: TArray<Int64>;
  SetLength(Stamps, FTextures.Count);
  var N := 0;
  for var T in FTextures.Values do
  begin
    Stamps[N] := T.LastUse;
    Inc(N);
  end;
  TArray.Sort<Int64>(Stamps);
  var Limit := Stamps[N div 2];
  if Limit > Mark then
    Limit := Mark;
  var Keys := FTextures.Keys.ToArray;
  for var K in Keys do
  begin
    var T := FTextures[K];
    if T.LastUse <= Limit then
    begin
      if T = FLast then
        FLast := nil;
      T.Free;
      FTextures.Remove(K);
    end;
  end;
end;

function TPVRTextureCache.Valid(T: TPVRTexture; const Palette: array of Cardinal; PaletteGen: Cardinal): Boolean;
begin
  if ((T.Format = TexPal4) or (T.Format = TexPal8)) and (T.PaletteGen <> PaletteGen) and
    not CompareMem(@T.PaletteBank[0], @Palette[T.PaletteBase], Length(T.PaletteBank) * SizeOf(Cardinal)) then
    Exit(False);
  for var P := T.FirstPage to T.LastPage do
  begin
    var Page := FMemory.VRAM64(Cardinal(P) shl 13) shr 12;
    if (FMemory.VRAMGens[Page] <> T.Gens[(P - T.FirstPage) * 2]) or
      (FMemory.VRAMGens[Page + 1024] <> T.Gens[(P - T.FirstPage) * 2 + 1]) then
      Exit(False);
  end;
  Result := True;
end;

function TPVRTextureCache.Get(TCW, TSP: Cardinal; const Palette: array of Cardinal; PalFormat, PaletteGen: Cardinal; Stride: Integer): TPVRTexture;
begin
  Inc(FClock);
  var Format := Integer((TCW shr 27) and 7);
  var PalKey: Cardinal := 0;
  if (Format = TexPal4) or (Format = TexPal8) then
    PalKey := ((TCW shr 21) and $3F) or (PalFormat shl 8);
  var Key := (UInt64(TCW) shl 32) or (UInt64(TSP and $3F) shl 16) or (UInt64((Stride div 32) and $1F) shl 8) or (PalKey and $FF) or
    (UInt64(PalKey shr 8) shl 14);
  if SparsePal4 and (Format = TexPal4) and ((TCW and $C0000003) = 0) and
    (((TSP shr 3) and 7) + (TSP and 7) >= 9) then
    Key := Key or (UInt64(1) shl 31);
  // Polygons in a row often share a texture.
  if (FLast <> nil) and (Key = FLastKey) then
  begin
    Result := FLast;
    Result.LastUse := FClock;
    Exit;
  end;
  if FTextures.TryGetValue(Key, Result) then
  begin
    if (Result.Checked <> FScene) and not Valid(Result, Palette, PaletteGen) then
      Decode(Result, Palette, PalFormat, Stride);
  end
  else
  begin
    Result := TPVRTexture.Create;
    Result.TCW := TCW;
    Result.SizeBits := TSP and $3F;
    Result.PaletteKey := PalKey;
    Result.PaletteGen := PaletteGen;
    Decode(Result, Palette, PalFormat, Stride);
    FTextures.Add(Key, Result);
  end;
  Result.PaletteGen := PaletteGen;
  Result.LastUse := FClock;
  Result.Checked := FScene;
  FLast := Result;
  FLastKey := Key;
end;

procedure TPVRTextureCache.PreparePal4(T: TPVRTexture; X0, Y0, X1, Y1: Integer);
begin
  var W := T.Width;
  var H := T.Height;
  var Base := (T.TCW and $1FFFFF) shl 3;
  var VRAM: PByte := FMemory.VRAM;
  for var Row := (Y0 + H) shr 3 to (Y1 + H) shr 3 do
    for var Col := (X0 + W) shr 3 to (X1 + W) shr 3 do
    begin
      var X := Col and ((W shr 3) - 1);
      var Y := Row and ((H shr 3) - 1);
      var Block := Y * (W shr 3) + X;
      if T.Blocks[Block] <> 0 then
        Continue;
      T.Blocks[Block] := 1;
      // The low six Morton bits cover a complete 8x8 block, split
      // between the two VRAM banks. The second X bit selects the bank.
      var Addr := Base + Cardinal(Twiddle(X * 8, Y * 8, W, H) shr 1);
      var Src := VRAM + FMemory.VRAM64(Addr);
      var D: PCardinal := @T.Texels[(Y * W + X) * 8];
      for var I := 0 to 15 do
      begin
        var Bits := PWord(Src + ((I and 1) shl 1) + ((I and 2) shl 21) + (I and 12))^;
        var P := D + ((I and 1) * 2 + (I and 4)) * W + (I and 2) + ((I and 8) shr 1);
        P[0] := T.Colors4[Bits and 15];
        P[W] := T.Colors4[(Bits shr 4) and 15];
        P[1] := T.Colors4[(Bits shr 8) and 15];
        P[W + 1] := T.Colors4[Bits shr 12];
      end;
    end;
end;

procedure TPVRTextureCache.Decode(T: TPVRTexture; const Palette: array of Cardinal; PalFormat: Cardinal; Stride: Integer);
var
  VRAM: PByte;

  function Read16(Offset: Cardinal): Cardinal;
  begin
    // Texture addresses are in the 64-bit view.
    Result := PWord(VRAM + FMemory.VRAM64(Offset and FMemory.VRAMMask and not Cardinal(1)))^;
  end;

  function Read8(Offset: Cardinal): Cardinal;
  begin
    Result := (VRAM + FMemory.VRAM64(Offset and FMemory.VRAMMask))^;
  end;

  function PaletteColor(Index: Integer): Cardinal;
  begin
    var Entry := Palette[Index and 1023];
    case PalFormat of
      0:
        Result := DecodeTexel(Entry, TexARGB1555);
      1:
        Result := DecodeTexel(Entry, TexRGB565);
      2:
        Result := DecodeTexel(Entry, TexARGB4444);
    else
      Result := Entry;
    end;
  end;

begin
  T.Revision := FClock;
  VRAM := FMemory.VRAM;
  var TCW := T.TCW;
  var Format := Integer((TCW shr 27) and 7);
  if Format = 7 then
    Format := TexARGB1555;
  T.Format := Format;
  var Mipmapped := (TCW and $80000000) <> 0;
  var VQ := (TCW and $40000000) <> 0;
  var Palettized := (Format = TexPal4) or (Format = TexPal8);
  var ScanOrder := ((TCW and $04000000) <> 0) and not Palettized;
  var StrideSelect := ScanOrder and ((TCW and $02000000) <> 0);
  var Base := (TCW and $1FFFFF) shl 3;
  var USize := 8 shl ((T.SizeBits shr 3) and 7);
  var VSize := 8 shl (T.SizeBits and 7);
  // Normalized UVs still use the TSP dimensions. Texture control changes
  // only the distance between source rows (e.g. 320 within a 512-wide texture).
  var RowStride := USize;
  if StrideSelect and (Stride > 0) then
    RowStride := Stride;
  if ScanOrder then
    Mipmapped := False;
  if Mipmapped then
    VSize := USize;
  T.Width := USize;
  T.Height := VSize;
  var PalBase := 0;
  if Format = TexPal4 then
    PalBase := Integer((TCW shr 21) and $3F) * 16
  else if Format = TexPal8 then
    PalBase := Integer((TCW shr 25) and 3) * 256;

  // A palette write can concern a different bank. Keep the raw entries
  // for validation and convert only once per entry for this decode.
  var Colors: array[0..255] of Cardinal;
  if Palettized then
  begin
    T.PaletteBase := PalBase;
    if Format = TexPal4 then
      SetLength(T.PaletteBank, 16)
    else
      SetLength(T.PaletteBank, 256);
    for var I := 0 to High(T.PaletteBank) do
    begin
      T.PaletteBank[I] := Palette[PalBase + I];
      Colors[I] := PaletteColor(PalBase + I);
    end;
  end;

  // Levels from largest (0) to smallest; each level's texels follow.
  var LevelCount := 1;
  if Mipmapped then
  begin
    LevelCount := 0;
    var S := USize;
    while S >= 1 do
    begin
      Inc(LevelCount);
      S := S shr 1;
    end;
  end;
  T.Levels := LevelCount;
  var Total := 0;
  for var L := 0 to LevelCount - 1 do
  begin
    T.LevelOffset[L] := Total;
    var W := USize shr L;
    var H := VSize shr L;
    if W < 1 then
      W := 1;
    if H < 1 then
      H := 1;
    var Shift := 0;
    while (1 shl Shift) < W do
      Inc(Shift);
    T.LevelShift[L] := Shift;
    Inc(Total, W * H);
  end;
  SetLength(T.Texels, Total);

  var Codebook: array[0..1023] of Cardinal;
  var DataBase := Base;
  var ExpandVQ := VQ and FastScanOrder and (Format in [TexARGB1555, TexRGB565, TexARGB4444]);
  if VQ then
  begin
    for var I := 0 to 1023 do
      Codebook[I] := Read16(Base + Cardinal(I) * 2);
    if ExpandVQ then
      for var I := 0 to 1023 do
        Codebook[I] := DecodeTexel(Codebook[I], Format);
    if Format = TexYUV422 then
      for var I := 0 to 255 do
        for var Row := 0 to 1 do
        begin
          // Each twiddled 2x2 codeword stores a U/V pair per row.
          var Left := I * 4 + Row;
          var Right := Left + 2;
          var A := Codebook[Left];
          var B := Codebook[Right];
          var U := Integer(A and $FF);
          var V := Integer(B and $FF);
          Codebook[Left] := YUVToARGB(Integer(A shr 8), U, V);
          Codebook[Right] := YUVToARGB(Integer(B shr 8), U, V);
        end;
    DataBase := Base + 2048;
  end;

  // Share the conversion table between large, uncompressed colour
  // textures. Smaller levels can reuse a table already built.
  var RGB: PCardinal := nil;
  if not VQ and (not ScanOrder or (FastScanOrder and ((RowStride and 3) = 0))) and (Format in [TexARGB1555, TexRGB565, TexARGB4444]) then
  begin
    if (Length(FColors16[Format]) = 0) and (Total >= 32768) then
    begin
      SetLength(FColors16[Format], 65536);
      for var I := 0 to 65535 do
        FColors16[Format][I] := DecodeTexel(I, Format);
    end;
    if Length(FColors16[Format]) <> 0 then
      RGB := @FColors16[Format][0];
  end;
  var MaxOffset := DataBase;
  if SparsePal4 and (Format = TexPal4) and ((TCW and $C0000003) = 0) and (Total >= 32768) then
  begin
    Move(Colors[0], T.Colors4[0], SizeOf(T.Colors4));
    SetLength(T.Blocks, Total shr 6);
    FillChar(T.Blocks[0], Length(T.Blocks), 0);
    MaxOffset := Base + Cardinal(Total shr 1);
    LevelCount := 0;
  end;
  for var L := 0 to LevelCount - 1 do
  begin
    var W := USize shr L;
    var H := VSize shr L;
    if W < 1 then
      W := 1;
    if H < 1 then
      H := 1;
    // Level K = log2 of its side; mipmap chains are stored smallest first.
    var LevelBase := DataBase;
    if Mipmapped then
    begin
      var K := T.LevelShift[L];
      if VQ then
      begin
        // Index bytes: 1x1 and 2x2 one index each, then 4^(k-1).
        var Offset := 0;
        for var J := 0 to K - 1 do
          if J <= 1 then
            Inc(Offset)
          else
            Inc(Offset, 1 shl (2 * (J - 1)));
        LevelBase := DataBase + Cardinal(Offset);
      end
      else
      begin
        // Texels: three pad texels, then 4^j for each smaller level.
        var Texel := 3;
        for var J := 0 to K - 1 do
          Inc(Texel, 1 shl (2 * J));
        case Format of
          TexPal4:
            LevelBase := DataBase + Cardinal(Texel div 2);
          TexPal8:
            LevelBase := DataBase + Cardinal(Texel);
        else
          LevelBase := DataBase + Cardinal(Texel) * 2;
        end;
      end;
    end;
    var out := T.LevelOffset[L];
    // A linear row begins on an eight-byte pair of bank words. TCW
    // alignment, a multiple-of-four stride and W >= 8 guarantee that
    // each group stays together even where the VRAM address wraps.
    if ScanOrder and (RGB <> nil) then
    begin
      var D: PCardinal := @T.Texels[out];
      for var Y := 0 to H - 1 do
      begin
        var Addr := LevelBase + Cardinal(Y * RowStride * 2);
        for var X := 0 to (W shr 2) - 1 do
        begin
          var Pair := VRAM + FMemory.VRAM64(Addr);
          var A := PCardinal(Pair)^;
          var B := PCardinal(Pair + $400000)^;
          D[0] := RGB[A and $FFFF];
          D[1] := RGB[A shr 16];
          D[2] := RGB[B and $FFFF];
          D[3] := RGB[B shr 16];
          Inc(Addr, 8);
          Inc(D, 4);
        end;
      end;
      MaxOffset := LevelBase + Cardinal(((H - 1) * RowStride + W) * 2);
      Continue;
    end;
    // A VQ index selects four texels in column order. Convert the
    // codebook once and share each index load across both output rows.
    if ExpandVQ and (W >= 2) and (H >= 2) then
    begin
      var XBits: array[0..511] of Integer;
      for var X := 0 to (W shr 1) - 1 do
        XBits[X] := Twiddle(X, 0, W shr 1, H shr 1);
      var D: PCardinal := @T.Texels[out];
      for var Y := 0 to (H shr 1) - 1 do
      begin
        var YBits := Twiddle(0, Y, W shr 1, H shr 1);
        for var X := 0 to (W shr 1) - 1 do
        begin
          var Addr := LevelBase + Cardinal(YBits or XBits[X]);
          var I := Integer((VRAM + FMemory.VRAM64(Addr))^) * 4;
          D[0] := Codebook[I];
          D[W] := Codebook[I + 1];
          D[1] := Codebook[I + 2];
          D[W + 1] := Codebook[I + 3];
          Inc(D, 2);
        end;
        Inc(D, W);
      end;
      var Last := LevelBase + Cardinal((W * H) div 4 + 1);
      if Last > MaxOffset then
        MaxOffset := Last;
      Continue;
    end;
    // V is the low Morton bit. A 2x2 group is one or two bank words.
    // Rectangular textures also have disjoint X and Y index bits.
    if (Palettized or (RGB <> nil)) and not VQ and (W >= 2) and (H >= 2) and ((LevelBase and 3) = 0) then
    begin
      var XPart: array[0..511] of Integer;
      for var X := 0 to (W shr 1) - 1 do
        XPart[X] := Twiddle(X * 2, 0, W, H);
      var D: PCardinal := @T.Texels[out];
      for var Y := 0 to (H shr 1) - 1 do
      begin
        var YPart := Twiddle(0, Y * 2, W, H);
        for var X := 0 to (W shr 1) - 1 do
        begin
          var Index := YPart or XPart[X];
          if RGB <> nil then
          begin
            var Addr := LevelBase + Cardinal(Index * 2);
            var Left := PCardinal(VRAM + FMemory.VRAM64(Addr))^;
            var Right := PCardinal(VRAM + FMemory.VRAM64(Addr + 4))^;
            D[0] := RGB[Left and $FFFF];
            D[W] := RGB[Left shr 16];
            D[1] := RGB[Right and $FFFF];
            D[W + 1] := RGB[Right shr 16];
          end
          else if Format = TexPal8 then
          begin
            var Bits := PCardinal(VRAM + FMemory.VRAM64(LevelBase + Cardinal(Index)))^;
            D[0] := Colors[Bits and 255];
            D[W] := Colors[(Bits shr 8) and 255];
            D[1] := Colors[(Bits shr 16) and 255];
            D[W + 1] := Colors[Bits shr 24];
          end
          else
          begin
            var Bits := Read16(LevelBase + Cardinal(Index shr 1));
            D[0] := Colors[Bits and 15];
            D[W] := Colors[(Bits shr 4) and 15];
            D[1] := Colors[(Bits shr 8) and 15];
            D[W + 1] := Colors[Bits shr 12];
          end;
          Inc(D, 2);
        end;
        Inc(D, W);
      end;
      var Last := LevelBase + Cardinal(W * H);
      if RGB <> nil then
        Last := LevelBase + Cardinal(W * H * 2)
      else if Format = TexPal4 then
        Last := LevelBase + Cardinal((W * H) shr 1);
      if Last > MaxOffset then
        MaxOffset := Last;
      Continue;
    end;
    for var Y := 0 to H - 1 do
      for var X := 0 to W - 1 do
      begin
        var Texel: Cardinal;
        if VQ then
        begin
          var Index: Cardinal;
          if (W >= 2) and (H >= 2) then
          begin
            Index := Read8(LevelBase + Cardinal(Twiddle(X shr 1, Y shr 1, W shr 1, H shr 1)));
            Texel := Codebook[Index * 4 + Cardinal(((X and 1) shl 1) or (Y and 1))];
          end
          else
          begin
            Index := Read8(LevelBase);
            // The 1x1 YUV mip is RGB565 in the last word of the codeword.
            if Format = TexYUV422 then
              Texel := DecodeTexel(Read16(Base + Index * 8 + 6), TexRGB565)
            else
              Texel := Codebook[Index * 4];
          end;
          if Format = TexPal8 then
            Texel := Colors[Integer(Texel and $FF)]
          else if Format = TexPal4 then
            Texel := Colors[Integer(Texel and 15)]
          else if not ExpandVQ and (Format <> TexYUV422) then
            Texel := DecodeTexel(Texel, Format);
        end
        else
        begin
          var Index: Integer;
          if ScanOrder then
            Index := Y * RowStride + X
          else
            Index := Twiddle(X, Y, W, H);
          case Format of
            TexPal4:
              begin
                var B := Read8(LevelBase + Cardinal(Index shr 1));
                if Mipmapped and (W = 1) then
                  B := B shr 4
                else if (Index and 1) <> 0 then
                  B := B shr 4;
                Texel := Colors[Integer(B and 15)];
              end;
            TexPal8:
              Texel := Colors[Integer(Read8(LevelBase + Cardinal(Index)))];
            TexYUV422:
              if W = 1 then
                Texel := DecodeTexel(Read16(LevelBase), TexRGB565)
              else
              begin
                // Texels pair horizontally: U Y0 V Y1.
                var PairX := X and not 1;
                var I0, I1: Integer;
                if ScanOrder then
                begin
                  I0 := Y * RowStride + PairX;
                  I1 := I0 + 1;
                end
                else
                begin
                  I0 := Twiddle(PairX, Y, W, H);
                  I1 := Twiddle(PairX + 1, Y, W, H);
                end;
                var A := Read16(LevelBase + Cardinal(I0) * 2);
                var B := Read16(LevelBase + Cardinal(I1) * 2);
                var YV := Integer(A shr 8);
                if (X and 1) <> 0 then
                  YV := Integer(B shr 8);
                Texel := YUVToARGB(YV, Integer(A and $FF), Integer(B and $FF));
              end;
          else
            Texel := DecodeTexel(Read16(LevelBase + Cardinal(Index) * 2), Format);
          end;
          var Last := LevelBase + Cardinal(Index + 1) * 2;
          if Last > MaxOffset then
            MaxOffset := Last;
        end;
        T.Texels[out + Y * W + X] := Texel;
      end;
    if VQ then
    begin
      var Last := LevelBase + Cardinal((W * H) div 4 + 1);
      if Last > MaxOffset then
        MaxOffset := Last;
    end;
  end;
  // Every 8 KiB of texture addresses spans two 4 KiB linear pages.
  T.FirstPage := Base shr 13;
  T.LastPage := (MaxOffset + 8) shr 13;
  SetLength(T.Gens, (T.LastPage - T.FirstPage + 1) * 2);
  for var P := T.FirstPage to T.LastPage do
  begin
    var Page := FMemory.VRAM64(Cardinal(P) shl 13) shr 12;
    T.Gens[(P - T.FirstPage) * 2] := FMemory.VRAMGens[Page];
    T.Gens[(P - T.FirstPage) * 2 + 1] := FMemory.VRAMGens[Page + 1024];
  end;
end;

end.
