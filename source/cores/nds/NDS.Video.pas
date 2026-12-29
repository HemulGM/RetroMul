unit NDS.Video;

interface

uses
  System.SysUtils, System.Classes, System.Math, NDS.Geometry, Core.Snapshots;

const
  NDS_SCREEN_WIDTH = 256;
  NDS_SCREEN_HEIGHT = 192;
  NDS_BG_PALETTE = $10000000;
  NDS_OBJ_PALETTE = $11000000;
  NDS_TEXTURE = $12000000;
  NDS_TEXTURE_PALETTE = $13000000;

type
  TNDSPixelLine = array[0..255] of Integer;

  // Inputs to the display mixer, sampled at the scanline that produced them.
  TNDSDisplayPixel = record
    Colors, Effects, Layer: Cardinal;
  end;
  PNDSDisplayPixel = ^TNDSDisplayPixel;

  TNDSVideo = class
  private
    FLastObjects: array[0..1023] of Byte;
    FObjectLines: array[0..383] of Byte;
    FObjectLinesValid: Boolean;
    FBankControl: array[0..8] of Byte;
    FCaptureActive: Boolean;
    FAffine: array[0..1, 0..1, 0..1] of Int64;
    FLastLine: Integer;
    FDisplayFIFO: array[0..7] of Word;
    FFIFOHead, FFIFOCount: Integer;
    FFIFOLast: Word;
    FGraphicsLine, FFIFOLine: array[0..255] of Word;
    FLayerSource: array[0..4, 0..255] of Cardinal;
    FCaptureSource: array[0..255] of Cardinal;
    FCaptureBank: Integer;
    FSingleMap: array[0..1, 0..4671] of Integer;
    function CaptureOrigin(Offset: Cardinal; Color: Word): Cardinal; inline;
    function CapturedPixel(Address: Cardinal; Color: Word): Cardinal;
    function FIFOPixel: Word;
    procedure CaptureLine(Y: Integer);
    function GetBankControl(Index: Integer): Byte;
    procedure SetBankControl(Index: Integer; Value: Byte);
    procedure RebuildMap;
    function MapIndex(var Address: Cardinal; CPU: Integer): Integer;
    function BankAddress(Bank, CPU: Integer): Int64;
    procedure BGAffineLine(Engine, BG, Y: Integer; DisplayControl: Cardinal; out Line: TNDSPixelLine);
    procedure BGLine(Engine, BG, Y: Integer; out Line: TNDSPixelLine);
    function EmptyOverlay(BG, Y: Integer; D: Cardinal): Boolean;
    function ObjectsOnLine(Y: Integer): Boolean;
    procedure GeometryLine(Y, OutputY: Integer; D: Cardinal; Backdrop: Word);
    function Register16(Engine, Offset: Integer): Word; inline;
    function Register32(Engine, Offset: Integer): Cardinal; inline;
    function Read16(Address: Cardinal): Word;
    function Palette16(Offset: Integer): Word; inline;
    function OAM16(Offset: Integer): Word; inline;
    function GeometryMemory(Address: Cardinal): Byte;
    function GeometryPage(Address: Cardinal): PByte;
  public
    VRAM: array[0..$A3FFF] of Byte;
    Palette, OAM: array[0..$7FF] of Byte;
    Registers: array[0..1, 0..$6F] of Byte;
    Pixels: array[0..256 * 384 - 1] of Cardinal;
    Power: Word;
    OnDisplayFIFO: TNotifyEvent;
    Geometry: TNDSGeometry;
    Display: TArray<TNDSDisplayPixel>;
    CaptureMap: TArray<Cardinal>;
    OnVBlank: TNotifyEvent;
    property CaptureBank: Integer read FCaptureBank;
    constructor Create;
    destructor Destroy; override;
    procedure Reset;
    procedure SerializeState(State: TStateArchive; Version: Cardinal = 2);
    function ReadMemory(Address: Cardinal; CPU: Integer = 0): Byte;
    // Borrowed for one aligned bus transaction; nil for OR/unmapped banks.
    function DirectMemory(Address: Cardinal; CPU: Integer): PByte;
    procedure WriteMemory(Address: Cardinal; Value: Byte; CPU: Integer = 0);
    procedure RenderLine(Y: Integer);
    function UpdateTextureSnapshot(var Previous: TBytes): Boolean;
    procedure WriteDisplayFIFO(Value: Cardinal; Size: Integer);
    procedure WriteRegister(Engine, Offset: Integer; Value: Byte);
    procedure VBlank;
    property BankControl[Index: Integer]: Byte read GetBankControl write SetBankControl;
  end;

implementation

const
  BankStart: array[0..8] of Integer = (0, $20000, $40000, $60000, $80000, $90000, $94000, $98000, $A0000);
  BankSize: array[0..8] of Integer = ($20000, $20000, $20000, $20000, $10000, $4000, $4000, $8000, $4000);

var
  RGB555ToARGB: array[0..$7FFF] of Cardinal;

procedure InitColorTable;
begin
  for var I := 0 to High(RGB555ToARGB) do
  begin
    var R := Cardinal(I and 31);
    var G := Cardinal((I shr 5) and 31);
    var B := Cardinal((I shr 10) and 31);
    RGB555ToARGB[I] := $FF000000 or (((R shl 3) or (R shr 2)) shl 16) or
      (((G shl 3) or (G shr 2)) shl 8) or ((B shl 3) or (B shr 2));
  end;
end;

function Mix(A, B: Word; EVA, EVB: Integer): Word;
begin
  // Each weighted channel sum fits in ten bits, so R and B can
  // share one calculation. Expand any sixth result bit to 31.
  var RB := (((A and $7C1F) * EVA + (B and $7C1F) * EVB) shr 4);
  var G := (((A and $03E0) * EVA + (B and $03E0) * EVB) shr 4);
  var ExcessRB := RB and $8020;
  var ExcessG := G and $0400;
  Result := (RB and $7C1F) or (G and $03E0) or
    (ExcessRB - (ExcessRB shr 5)) or (ExcessG - (ExcessG shr 5));
end;

function Brighten(A: Word; Factor: Integer; Up: Boolean): Word;
begin
  if Up then
    Result := Mix(A, $7FFF, 16 - Factor, Factor)
  else
    Result := Mix(A, 0, 16 - Factor, 0);
end;

constructor TNDSVideo.Create;
begin
  inherited Create;
  Geometry := TNDSGeometry.Create(GeometryMemory, GeometryPage);
  Reset;
end;

destructor TNDSVideo.Destroy;
begin
  Geometry.Free;
  inherited;
end;

function TNDSVideo.GeometryMemory(Address: Cardinal): Byte;
begin
  Result := ReadMemory(Address);
end;

function TNDSVideo.UpdateTextureSnapshot(var Previous: TBytes): Boolean;
begin
  // Direct CPU and DMA writes can bypass WriteMemory. Compare only the
  // banks currently mapped as textures or texture palettes at raster time.
  Result := Length(Previous) = SizeOf(VRAM) + SizeOf(FBankControl);
  if not Result then
    SetLength(Previous, SizeOf(VRAM) + SizeOf(FBankControl));
  for var I := 0 to 6 do
  begin
    var Mapping := FBankControl[I];
    if Mapping and $87 <> $83 then
      Mapping := 0;
    var Changed := Previous[SizeOf(VRAM) + I] <> Mapping;
    if Changed then
    begin
      Result := False;
      Previous[SizeOf(VRAM) + I] := Mapping;
    end;
    if Mapping = 0 then
      Continue;
    var Start := BankStart[I];
    if Changed or not NDSBuffersEqual(@VRAM[Start], @Previous[Start], BankSize[I]) then
    begin
      Move(VRAM[Start], Previous[Start], BankSize[I]);
      Result := False;
    end;
  end;
end;

function TNDSVideo.GeometryPage(Address: Cardinal): PByte;
begin
  Result := nil;
  var Index := MapIndex(Address, 0);
  if Index < 0 then
    Exit;

  var Single := FSingleMap[0, Index];
  if Single >= 0 then
    Result := @VRAM[Single];
  // Overlapping and unmapped banks retain the ordinary OR/open-bus path.
end;

procedure TNDSVideo.Reset;
begin
  FillChar(VRAM, SizeOf(VRAM), 0);
  FillChar(Palette, SizeOf(Palette), 0);
  FillChar(OAM, SizeOf(OAM), 0);
  FillChar(Registers, SizeOf(Registers), 0);
  FillChar(FBankControl, SizeOf(FBankControl), 0);
  RebuildMap;
  FillChar(Pixels, SizeOf(Pixels), 0);
  Power := $820F;
  Geometry.Reset;
  FLastLine := -1;
  FillChar(FAffine, SizeOf(FAffine), 0);
  FCaptureActive := False;
  FCaptureBank := -1;
  if Length(CaptureMap) <> 0 then
    FillChar(CaptureMap[0], Length(CaptureMap) * SizeOf(Cardinal), 0);
  FFIFOHead := 0;
  FFIFOCount := 0;
  FFIFOLast := 0;
  FillChar(FDisplayFIFO, SizeOf(FDisplayFIFO), 0);
  FillChar(FGraphicsLine, SizeOf(FGraphicsLine), 0);
  FillChar(FFIFOLine, SizeOf(FFIFOLine), 0);
end;

function TNDSVideo.BankAddress(Bank, CPU: Integer): Int64;
begin
  Result := -1;
  var C := BankControl[Bank];
  if C and $80 = 0 then
    Exit;
  var Mode := C and 7;
  var Offset := (C shr 3) and 3;
  if CPU = 1 then
  begin
    if (Bank in [2, 3]) and (Mode = 2) then
      Result := $06000000 + (Offset and 1) * $20000;
    Exit;
  end;

  if Mode = 0 then
    Exit($06800000 + BankStart[Bank]);

  case Bank of
    0..3:
      case Mode of
        1:
          Result := $06000000 + Offset * $20000;
        2:
          if Bank < 2 then
            Result := $06400000 + (Offset and 1) * $20000;
        3:
          Result := NDS_TEXTURE + Offset * $20000;
        4:
          if Bank = 2 then
            Result := $06200000
          else if Bank = 3 then
            Result := $06600000;
      end;
    4:
      case Mode of
        1:
          Result := $06000000;
        2:
          Result := $06400000;
        3:
          Result := NDS_TEXTURE_PALETTE;
        4:
          Result := NDS_BG_PALETTE;
      end;
    5, 6:
      case Mode of
        1:
          Result := $06000000 + (Offset and 1) * $4000 + (Offset shr 1) * $10000;
        2:
          Result := $06400000 + (Offset and 1) * $4000 + (Offset shr 1) * $10000;
        3:
          Result := NDS_TEXTURE_PALETTE + (Offset and 1) * $4000 + (Offset shr 1) * $10000;
        4:
          Result := NDS_BG_PALETTE + (Offset and 1) * $4000;
        5:
          Result := NDS_OBJ_PALETTE;
      end;
    7:
      case Mode of
        1:
          Result := $06200000;
        2:
          Result := NDS_BG_PALETTE + $100000;
      end;
    8:
      case Mode of
        1:
          Result := $06208000;
        2:
          Result := $06600000;
        3:
          Result := NDS_OBJ_PALETTE + $100000;
      end;
  end;
end;

function TNDSVideo.GetBankControl(Index: Integer): Byte;
begin
  Result := FBankControl[Index];
end;

procedure TNDSVideo.SetBankControl(Index: Integer; Value: Byte);
begin
  if FBankControl[Index] = Value then
    Exit;

  FBankControl[Index] := Value;
  RebuildMap;
end;

function TNDSVideo.MapIndex(var Address: Cardinal; CPU: Integer): Integer;
begin
  Result := -1;
  if (Address >= $06000000) and (Address < $06900000) then
  begin
    if CPU = 1 then
      Address := $06000000 + (Address and $3FFFF)
    else
      case (Address shr 21) and 7 of
        0:
          Address := $06000000 + (Address and $7FFFF);
        1:
          Address := $06200000 + (Address and $1FFFF);
        2:
          Address := $06400000 + (Address and $3FFFF);
        3:
          Address := $06600000 + (Address and $1FFFF);
      end;
    Result := (Address - $06000000) shr 14;
  end
  else if (Address >= $10000000) and (Address < $14000000) then
    Result := 576 + Integer((Address - $10000000) shr 14);
end;

procedure TNDSVideo.RebuildMap;
begin
  FillChar(FSingleMap, SizeOf(FSingleMap), $FF);
  for var CPU := 0 to 1 do
    for var B := 0 to 8 do
    begin
      var Base := BankAddress(B, CPU);
      if Base < 0 then
        Continue;
      for var P := 0 to BankSize[B] div $4000 - 1 do
      begin
        var Address := Cardinal(Base) + Cardinal(P * $4000);
        var Index := MapIndex(Address, CPU);
        if Index < 0 then
          Continue;
        if FSingleMap[CPU, Index] = -1 then
          FSingleMap[CPU, Index] := BankStart[B] + P * $4000
        else
          FSingleMap[CPU, Index] := -2;
      end;
    end;
end;

function TNDSVideo.DirectMemory(Address: Cardinal; CPU: Integer): PByte;
begin
  Result := nil;
  var Index := MapIndex(Address, CPU);
  if Index < 0 then
    Exit;

  var Single := FSingleMap[CPU, Index];
  if Single >= 0 then
    Result := @VRAM[Single + Integer(Address and $3FFF)];
end;

function TNDSVideo.ReadMemory(Address: Cardinal; CPU: Integer): Byte;
begin
  Result := 0;
  var Index := MapIndex(Address, CPU);
  if Index < 0 then
    Exit;
  var Single := FSingleMap[CPU, Index];
  if Single >= 0 then
    Exit(VRAM[Single + Integer(Address and $3FFF)]);
  if Single = -1 then
    Exit;

  // Multiple banks can overlap; on hardware their read data are ORed.
  for var B := 0 to 8 do
  begin
    var Base := BankAddress(B, CPU);
    if (Base >= 0) and (Int64(Address) >= Base) and (Int64(Address) < Base + BankSize[B]) then
      Result := Result or VRAM[BankStart[B] + Integer(Int64(Address) - Base)];
  end;
end;

procedure TNDSVideo.WriteMemory(Address: Cardinal; Value: Byte; CPU: Integer);
begin
  var Index := MapIndex(Address, CPU);
  if Index < 0 then
    Exit;
  var Single := FSingleMap[CPU, Index];
  if Single >= 0 then
  begin
    VRAM[Single + Integer(Address and $3FFF)] := Value;
    Exit;
  end;
  if Single = -1 then
    Exit;

  for var B := 0 to 8 do
  begin
    var Base := BankAddress(B, CPU);
    if (Base >= 0) and (Int64(Address) >= Base) and (Int64(Address) < Base + BankSize[B]) then
      VRAM[BankStart[B] + Integer(Int64(Address) - Base)] := Value;
  end;
end;

function TNDSVideo.Read16(Address: Cardinal): Word;
begin
  if Address and 1 = 0 then
  begin
    var Memory := DirectMemory(Address, 0);
    if Memory <> nil then
      Exit(PWord(Memory)^);
  end;
  // Overlapping banks are ORed, and an odd read can cross a mapping boundary.
  Result := ReadMemory(Address) or (Word(ReadMemory(Address + 1)) shl 8);
end;

function TNDSVideo.Palette16(Offset: Integer): Word;
begin
  Result := Palette[Offset and $7FF] or (Word(Palette[(Offset + 1) and $7FF]) shl 8);
end;

function TNDSVideo.OAM16(Offset: Integer): Word;
begin
  Result := OAM[Offset and $7FF] or (Word(OAM[(Offset + 1) and $7FF]) shl 8);
end;

function TNDSVideo.Register16(Engine, Offset: Integer): Word;
begin
  Result := Registers[Engine, Offset] or (Word(Registers[Engine, Offset + 1]) shl 8);
end;

function TNDSVideo.Register32(Engine, Offset: Integer): Cardinal;
begin
  Result := Register16(Engine, Offset) or (Cardinal(Register16(Engine, Offset + 2)) shl 16);
end;

function Signed16(V: Word): Integer;
begin
  Result := V;
  if Result >= $8000 then
    Dec(Result, $10000);
end;

function Signed28(V: Cardinal): Integer;
begin
  Result := Integer(V and $0FFFFFFF);
  if V and $08000000 <> 0 then
    Dec(Result, $10000000);
end;

function TNDSVideo.CapturedPixel(Address: Cardinal; Color: Word): Cardinal;
begin
  var Memory := DirectMemory(Address, 0);
  if Memory = nil then
    Exit(0);
  Result := CaptureOrigin((NativeUInt(Memory) - NativeUInt(@VRAM[0])) shr 1, Color);
end;

function TNDSVideo.CaptureOrigin(Offset: Cardinal; Color: Word): Cardinal;
begin
  Result := 0;
  if Offset >= Cardinal(Length(CaptureMap)) then
    Exit;
  var Entry := CaptureMap[Offset];
  // A CPU or DMA write can replace a captured pixel through a different map.
  if (Word(Entry) <> 0) and (Entry shr 16 = Color) then
    Result := (Cardinal((Offset shr 16) + 1) shl 18) or Cardinal(Word(Entry) - 1);
end;

procedure TNDSVideo.BGAffineLine(Engine, BG, Y: Integer; DisplayControl: Cardinal; out Line: TNDSPixelLine);
var
  Kind, Width, Height, PaletteBase: Integer;
  CharAddress, MapAddress, ExtendedPalette: Cardinal;
  Wrap, Bitmap, DirectColor: Boolean;
  Origin: Cardinal;

  function Pixel(X, Y: Integer): Integer;
  begin
    Result := -1;
    if Wrap then
    begin
      X := X and (Width - 1);
      Y := Y and (Height - 1);
    end
    else if (X < 0) or (Y < 0) or (X >= Width) or (Y >= Height) then
      Exit;

    var Index: Integer;
    var Palette := 0;
    if Bitmap then
    begin
      var Offset := Cardinal(Y * Width + X);
      if DirectColor then
      begin
        var Color := Read16(MapAddress + Offset * 2);
        if Length(CaptureMap) <> 0 then
          Origin := CapturedPixel(MapAddress + Offset * 2, Color);
        if Color and $8000 <> 0 then
          Result := Color and $7FFF;
        Exit;
      end;
      Index := ReadMemory(MapAddress + Offset);
    end
    else
    begin
      var MapOffset := Cardinal((Y shr 3) * (Width shr 3) + (X shr 3));
      var TX := X and 7;
      var TY := Y and 7;
      var Tile: Integer;
      if Kind = 1 then
        Tile := ReadMemory(MapAddress + MapOffset)
      else
      begin
        Tile := Read16(MapAddress + MapOffset * 2);
        if Tile and $400 <> 0 then
          TX := 7 - TX;
        if Tile and $800 <> 0 then
          TY := 7 - TY;
        Palette := Tile shr 12;
        Tile := Tile and $3FF;
      end;
      Index := ReadMemory(CharAddress + Cardinal(Tile * 64 + TY * 8 + TX));
    end;
    if Index <> 0 then
      if ExtendedPalette <> 0 then
        Result := Read16(ExtendedPalette + Cardinal(Palette * $200 + Index * 2))
      else
        Result := Palette16(PaletteBase + Index * 2);
  end;

begin
  case DisplayControl and 7 of
    1, 2:
      Kind := 1;
    3, 5:
      Kind := 2;
    4:
      Kind := BG - 1;
    6:
      if (Engine = 0) and (BG = 2) then
        Kind := 3
      else
        Kind := 0;
  else
    Kind := 0;
  end;
  if Kind = 0 then
  begin
    FillChar(Line, SizeOf(Line), $FF);
    Exit;
  end;

  var Control := Register16(Engine, 8 + BG * 2);
  var Size := Control shr 14;
  var Base: Cardinal := $06000000 + Cardinal(Engine) * $200000;
  CharAddress := Base + ((Control shr 2) and 15) * $4000;
  MapAddress := Base + ((Control shr 8) and 31) * $800;
  if Engine = 0 then
  begin
    Inc(CharAddress, ((DisplayControl shr 24) and 7) * $10000);
    Inc(MapAddress, ((DisplayControl shr 27) and 7) * $10000);
  end;
  Wrap := Control and $2000 <> 0;
  Bitmap := (Kind = 3) or ((Kind = 2) and (Control and $80 <> 0));
  DirectColor := Bitmap and (Kind = 2) and (Control and 4 <> 0);
  Width := 128 shl Size;
  Height := Width;
  if Bitmap then
  begin
    MapAddress := Base + ((Control shr 8) and 31) * $4000;
    if Kind = 3 then
    begin
      MapAddress := Base;
      Width := 512 shl (Size and 1);
      Height := 1024 shr (Size and 1);
    end
    else
    begin
      Width := 128 shl Min(Size, 2);
      if Size = 2 then
        Height := 256
      else
        Height := Width;
    end;
  end;
  PaletteBase := Engine * $400;
  ExtendedPalette := 0;
  if (Kind = 2) and not Bitmap and (DisplayControl and $40000000 <> 0) then
    ExtendedPalette := NDS_BG_PALETTE + Cardinal(Engine) * $100000 + Cardinal(BG) * $2000;

  var MosaicWidth := 1;
  var MosaicY := 0;
  if Control and $40 <> 0 then
  begin
    var Mosaic := Register16(Engine, $4C);
    MosaicWidth := (Mosaic and 15) + 1;
    MosaicY := Y mod (((Mosaic shr 4) and 15) + 1);
  end;
  var Offset := $20 + (BG - 2) * $10;
  var StepX := Signed16(Register16(Engine, Offset));
  var StepY := Signed16(Register16(Engine, Offset + 4));
  var ShiftX := Signed16(Register16(Engine, Offset + 2)) * MosaicY;
  var ShiftY := Signed16(Register16(Engine, Offset + 6)) * MosaicY;
  var StartX := FAffine[Engine, BG - 2, 0];
  var StartY := FAffine[Engine, BG - 2, 1];
  // A direct-colour background often displays one untransformed capture row.
  if DirectColor and (MosaicWidth = 1) and (StepX = 256) and (StepY = 0) and (Width >= 256) then
  begin
    var SX := Integer((StartX - ShiftX) shr 8);
    var SY := Integer((StartY - ShiftY) shr 8);
    if Wrap then
    begin
      SX := SX and (Width - 1);
      SY := SY and (Height - 1);
    end;
    if (SX >= 0) and (SX <= Width - 256) and (SY >= 0) and (SY < Height) then
    begin
      var Address := MapAddress + Cardinal(SY * Width + SX) * 2;
      var Memory := DirectMemory(Address, 0);
      if (Memory <> nil) and (Address and $3FFF <= $3E00) then
      begin
        var First := Cardinal((NativeUInt(Memory) - NativeUInt(@VRAM[0])) shr 1);
        for var I := 0 to 255 do
        begin
          var Color := PWord(Memory + I * 2)^;
          if Color and $8000 = 0 then
            Line[I] := -1
          else
          begin
            Line[I] := Color and $7FFF;
            if Length(CaptureMap) <> 0 then
              FLayerSource[BG, I] := CaptureOrigin(First + Cardinal(I), Color);
          end;
        end;
        Exit;
      end;
    end;
  end;
  var X := 0;
  while X < 256 do
  begin
    var SX := Integer((StartX + StepX * X - ShiftX) shr 8);
    var SY := Integer((StartY + StepY * X - ShiftY) shr 8);
    Origin := 0;
    var Color := Pixel(SX, SY);
    var Last := Min(256, X + MosaicWidth);
    while X < Last do
    begin
      Line[X] := Color;
      if Origin <> 0 then
        FLayerSource[BG, X] := Origin;
      Inc(X);
    end;
  end;
end;

function TNDSVideo.EmptyOverlay(BG, Y: Integer; D: Cardinal): Boolean;
begin
  // A 256-wide map can repeat one transparent tile across a row.
  // Inspect the current mapping and tile bytes again on every scanline.
  Result := False;
  var C := Register16(0, 8 + BG * 2);
  var Extended := (BG = 3) and (D and 7 = 3);
  if Extended then
  begin
    // With no vertical step, the entire affine line samples one tile row.
    if (C and $C0C0 <> $4000) or (Register16(0, $34) <> 0) then
      Exit;
    Y := Integer(FAffine[0, 1, 1] shr 8);
    if C and $2000 <> 0 then
      Y := Y and 255
    else if (Y < 0) or (Y >= 256) then
      Exit(True);
  end
  else
  begin
    if C and $C0C0 <> 0 then
      Exit;
    Y := (Y + Register16(0, $12 + BG * 4)) and 255;
  end;
  var Map := DirectMemory($06000000 + ((D shr 27) and 7) * $10000 +
    Cardinal(((C shr 8) and 31) * $800 + (Y shr 3) * 64), 0);
  if (Map = nil) or not NDSBuffersEqual(Map, Map + 2, 62) then
    Exit;
  var Tile := PWord(Map)^;
  if Tile and $800 <> 0 then
    Y := Y xor 7;
  var Stride := 4 shl Ord(Extended);
  var Row := DirectMemory($06000000 + ((D shr 24) and 7) * $10000 +
    Cardinal(((C shr 2) and 15) * $4000 + ((Tile and $3FF) * 8 + (Y and 7)) * Stride), 0);
  if Row <> nil then
    if Extended then
      Result := PUInt64(Row)^ = 0
    else
      Result := PCardinal(Row)^ = 0;
end;

procedure TNDSVideo.GeometryLine(Y, OutputY: Integer; D: Cardinal; Backdrop: Word);
begin
  // BG0 is the only visible layer. Display capture still takes the mixed
  // graphics line even when the LCD itself is showing a previous VRAM bank.
  var FromBank := D and $30000 = $20000;
  var Bank := Integer((D shr 18) and 3);
  var Offset := Bank * $20000 + Y * 512;
  var Mapped := FBankControl[Bank] and $87 = $80;
  var Line: PNDSDisplayPixel := nil;
  if Length(Display) <> 0 then
    Line := @Display[OutputY * 256];
  for var X := 0 to 255 do
  begin
    var I := Y * 256 + X;
    var A := Integer(Geometry.Alpha[I]) + 1;
    var Color := Backdrop;
    var Top := Backdrop;
    var Layer: Cardinal := 0;
    var Effect: Cardinal := 0;
    if A > 1 then
    begin
      Top := Geometry.Pixels[I];
      Color := Top and $7FFF;
      if A < 32 then
      begin
        var B := 32 - A;
        var RB := ((Top and $7C1F) * A + (Backdrop and $7C1F) * B) shr 5;
        var Green := ((Top and $03E0) * A + (Backdrop and $03E0) * B) shr 5;
        Color := (RB and $7C1F) or (Green and $03E0);
      end;
      Layer := $10000 or Cardinal(I);
      Effect := 4 or (A shl 3);
    end;
    FGraphicsLine[X] := Color or $8000;
    if FCaptureActive and (Length(CaptureMap) <> 0) then
      FCaptureSource[X] := Cardinal((I + 1) * Ord(A > 1));
    if FromBank then
    begin
      Color := 0;
      if Mapped then
        Color := PWord(@VRAM[Offset + X * 2])^;
    end;
    if Line <> nil then
    begin
      if FromBank then
      begin
        Line.Colors := Color;
        Line.Effects := 0;
        Line.Layer := 0;
        if Mapped and (Length(CaptureMap) <> 0) then
        begin
          var Origin := CaptureOrigin((Offset shr 1) + X, Color);
          if Origin <> 0 then
            Line.Layer := $10000 or Origin;
        end;
      end
      else
      begin
        Line.Colors := Cardinal(Top) or (Cardinal(Backdrop) shl 16);
        Line.Effects := Effect;
        Line.Layer := Layer;
      end;
      Inc(Line);
    end;
    Pixels[OutputY * 256 + X] := RGB555ToARGB[Color and $7FFF];
  end;
  CaptureLine(Y);
end;

procedure TNDSVideo.BGLine(Engine, BG, Y: Integer; out Line: TNDSPixelLine);
begin
  var D := Register32(Engine, 0);
  if (Engine = 0) and (BG = 0) and (D and 8 <> 0) then
  begin
    var Scroll := Register16(0, $10) and $1FF;
    for var X := 0 to 255 do
    begin
      var GX := (X + Scroll) and $1FF;
      Line[X] := -1;
      if (GX < 256) and (Geometry.Alpha[Y * 256 + GX] <> 0) then
        Line[X] := Geometry.Pixels[Y * 256 + GX];
    end;
    Exit;
  end;

  var Mode := D and 7;
  var Text := (Mode = 0) or ((Mode in [1, 3]) and (BG < 3)) or
    ((Mode in [2, 4, 5]) and (BG < 2));
  if not Text then
  begin
    BGAffineLine(Engine, BG, Y, D, Line);
    Exit;
  end;

  // Decode a text tile row once for all of its output pixels. Everything is
  // local to this scanline, so DMA/VRAM/palette writes need no cache invalidation.
  var C := Register16(Engine, 8 + BG * 2);
  var Base: Cardinal := $06000000 + Cardinal(Engine) * $200000;
  var CharBase: Cardinal := ((C shr 2) and 15) * $4000;
  var MapBase: Cardinal := ((C shr 8) and 31) * $800;
  if Engine = 0 then
  begin
    Inc(CharBase, ((D shr 24) and 7) * $10000);
    Inc(MapBase, ((D shr 27) and 7) * $10000);
  end;
  var W := 256;
  var H := 256;
  if C and $4000 <> 0 then
    W := 512;
  if C and $8000 <> 0 then
    H := 512;
  var MosaicX := 1;
  if C and $40 <> 0 then
  begin
    var Mosaic := Register16(Engine, $4C);
    MosaicX := (Mosaic and 15) + 1;
    Dec(Y, Y mod (((Mosaic shr 4) and 15) + 1));
  end;
  Y := (Y + Register16(Engine, $12 + BG * 4)) and (H - 1);
  var ScrollX := Register16(Engine, $10 + BG * 4);
  var MapRow := ((Y shr 3) and 31) * 64 + (Y shr 8) * (W shr 8) * $800;
  var LastTileX := -1;
  var Row: array[0..7] of Integer;
  var SX := ScrollX and (W - 1);
  var MosaicLeft := MosaicX;
  for var X := 0 to 255 do
  begin
    var TileX := SX shr 3;
    if TileX <> LastTileX then
    begin
      LastTileX := TileX;
      var Tile := Read16(Base + MapBase + Cardinal(MapRow + (TileX and 31) * 2 + (TileX shr 5) * $800));
      var TY := Y and 7;
      if Tile and $800 <> 0 then
        TY := 7 - TY;
      var PaletteBase := Engine * $400 + (Tile shr 12) * 32;
      var Extended: Cardinal := 0;
      if C and $80 <> 0 then
      begin
        PaletteBase := Engine * $400;
        if D and $40000000 <> 0 then
        begin
          var Slot := BG;
          if (BG < 2) and (C and $2000 <> 0) then
            Inc(Slot, 2);
          Extended := NDS_BG_PALETTE + Cardinal(Engine) * $100000 + Cardinal(Slot * $2000 + (Tile shr 12) * $200);
        end;
      end;
      var TileRow := Base + CharBase + Cardinal((Tile and $3FF) * 32 + TY * 4);
      if C and $80 <> 0 then
        TileRow := Base + CharBase + Cardinal((Tile and $3FF) * 64 + TY * 8);
      // Aligned tile rows never straddle a 16 KiB VRAM mapping. Preserve
      // the OR of overlapping banks through the ordinary read path.
      var TileData := DirectMemory(TileRow, 0);
      var Bits: UInt64;
      if TileData <> nil then
      begin
        if C and $80 <> 0 then
          Bits := PUInt64(TileData)^
        else
          Bits := PCardinal(TileData)^;
      end
      else
      begin
        Bits := 0;
        var Bytes := 4;
        if C and $80 <> 0 then
          Bytes := 8;
        for var I := 0 to Bytes - 1 do
          Bits := Bits or (UInt64(ReadMemory(TileRow + Cardinal(I))) shl (I * 8));
      end;
      if Bits = 0 then
        FillChar(Row, SizeOf(Row), $FF)
      else
      begin
        for var TX := 0 to 7 do
        begin
          var Index: Integer;
          if C and $80 <> 0 then
          begin
            Index := Byte(Bits);
            Bits := Bits shr 8;
          end
          else
          begin
            Index := Bits and 15;
            Bits := Bits shr 4;
          end;
          var Color := -1;
          if Index <> 0 then
            if Extended <> 0 then
              Color := Read16(Extended + Cardinal(Index * 2))
            else
              Color := Palette16(PaletteBase + Index * 2);
          var TargetX := TX;
          if Tile and $400 <> 0 then
            TargetX := 7 - TX;
          Row[TargetX] := Color;
        end;
      end;
    end;
    Line[X] := Row[SX and 7];
    Dec(MosaicLeft);
    if MosaicLeft = 0 then
    begin
      SX := (SX + MosaicX) and (W - 1);
      MosaicLeft := MosaicX;
    end;
  end;
end;

procedure TNDSVideo.WriteRegister(Engine, Offset: Integer; Value: Byte);
begin
  Registers[Engine, Offset] := Value;
  if (Offset in [$28..$2F, $38..$3F]) then
  begin
    var BG := (Offset - $20) div 16;
    var Axis := (Offset and 7) div 4;
    FAffine[Engine, BG, Axis] := Signed28(Register32(Engine, $28 + BG * 16 + Axis * 4));
  end;
end;

procedure TNDSVideo.WriteDisplayFIFO(Value: Cardinal; Size: Integer);
begin
  for var i := 0 to Size div 2 - 1 do
    if FFIFOCount < 8 then
    begin
      FDisplayFIFO[(FFIFOHead + FFIFOCount) and 7] := Word(Value shr (i * 16));
      Inc(FFIFOCount);
    end;
end;

function TNDSVideo.FIFOPixel: Word;
begin
  if (FFIFOCount = 0) and Assigned(OnDisplayFIFO) then
    OnDisplayFIFO(Self);
  if FFIFOCount <> 0 then
  begin
    FFIFOLast := FDisplayFIFO[FFIFOHead];
    FFIFOHead := (FFIFOHead + 1) and 7;
    Dec(FFIFOCount);
  end;
  Result := FFIFOLast;
end;

procedure TNDSVideo.VBlank;
begin
  if Assigned(OnVBlank) then
    OnVBlank(Self);
  if FCaptureActive then
    Registers[0, $67] := Registers[0, $67] and $7F;
  FCaptureActive := False;
end;

procedure TNDSVideo.CaptureLine(Y: Integer);
const
  Widths: array[0..3] of Integer = (128, 256, 256, 256);
  Heights: array[0..3] of Integer = (128, 64, 128, 192);
begin
  if not FCaptureActive then
    Exit;
  var C := Register32(0, $64);
  var Size: Integer := (C shr 20) and 3;
  if Y >= Heights[Size] then
    Exit;
  var Bank: Integer := (C shr 16) and 3;
  if FBankControl[Bank] and $87 <> $80 then
    Exit;

  var D := Register32(0, 0);
  var ReadBank: Integer := (D shr 18) and 3;
  var SourceMode: Integer := (C shr 29) and 3;
  var ReadOffset: Integer := ((C shr 26) and 3) * $8000;
  if D and $30000 = $20000 then
    ReadOffset := 0;
  var WriteOffset: Integer := ((C shr 18) and 3) * $8000;
  if (Length(CaptureMap) <> 0) and (FCaptureBank <> Bank) then
  begin
    FCaptureBank := Bank;
    // A full-size capture reads the previous contents one scanline ahead
    // of overwriting them. A partial capture cannot retain older coordinates.
    if (Size <> 3) or (WriteOffset <> 0) then
      FillChar(CaptureMap[Bank * $10000], $10000 * SizeOf(Cardinal), 0);
  end;
  // Capturing the display at full weight is a copy, including bit 15.
  // Neither source B nor the old contents of this bank contribute.
  if (C and $01000000 = 0) and ((SourceMode = 0) or
    ((SourceMode >= 2) and (C and $1F10 = $10))) then
  begin
    var Width := Widths[Size];
    var Dest := Bank * $20000 + ((WriteOffset + Y * Width * 2) and $1FFFF);
    Move(FGraphicsLine[0], VRAM[Dest], Width * SizeOf(Word));
    if Length(CaptureMap) <> 0 then
      for var X := 0 to Width - 1 do
      begin
        var Origin := FCaptureSource[X];
        var Color := FGraphicsLine[X];
        if (Origin <> 0) and (Color and $7FFF = Geometry.Pixels[Origin - 1] and $7FFF) then
          CaptureMap[(Dest shr 1) + X] := (Cardinal(Color) shl 16) or Origin
        else
          CaptureMap[(Dest shr 1) + X] := 0;
      end;
    Exit;
  end;
  for var X := 0 to Widths[Size] - 1 do
  begin
    var A := FGraphicsLine[X];
    var B: Word := 0;
    if C and $01000000 <> 0 then
    begin
      A := Geometry.Pixels[Y * 256 + X] and $7FFF;
      if Geometry.Alpha[Y * 256 + X] <> 0 then
        A := A or $8000;
    end;
    if C and $02000000 <> 0 then
      B := FFIFOLine[X] or $8000
    else if FBankControl[ReadBank] and $87 = $80 then
    begin
      var P := ReadBank * $20000 + ((ReadOffset + (Y * 256 + X) * 2) and $1FFFF);
      B := VRAM[P] or (Word(VRAM[P + 1]) shl 8);
    end;
    var Color := A;
    if SourceMode = 1 then
      Color := B
    else if SourceMode >= 2 then
    begin
      var EVA := 0;
      var EVB := 0;
      if A and $8000 <> 0 then
        EVA := Min(16, Integer(C and 31));
      if B and $8000 <> 0 then
        EVB := Min(16, Integer((C shr 8) and 31));
      Color := Mix(A, B, EVA, EVB);
      if (EVA <> 0) or (EVB <> 0) then
        Color := Color or $8000;
    end;
    var P := Bank * $20000 + ((WriteOffset + (Y * Widths[Size] + X) * 2) and $1FFFF);
    VRAM[P] := Byte(Color);
    VRAM[P + 1] := Byte(Color shr 8);
    if Length(CaptureMap) <> 0 then
    begin
      var Origin := FCaptureSource[X];
      if C and $01000000 <> 0 then
        Origin := Y * 256 + X + 1;
      if (Origin <> 0) and (SourceMode <> 1) and (Color and $8000 <> 0) and
        (Color and $7FFF = Geometry.Pixels[Origin - 1] and $7FFF) then
        CaptureMap[P shr 1] := (Cardinal(Color) shl 16) or Origin
      else
        CaptureMap[P shr 1] := 0;
    end;
  end;
end;

const
  ObjHeight: array[0..2, 0..3] of Integer = ((8, 16, 32, 64), (8, 8, 16, 32), (16, 32, 32, 64));

function TNDSVideo.ObjectsOnLine(Y: Integer): Boolean;
begin
  // Engine A can capture a clean geometry line when no sprite intersects
  // it. Recheck OAM on each scanline, including changes made by DMA.
  if not FObjectLinesValid or not NDSBuffersEqual(@OAM[0], @FLastObjects[0], SizeOf(FLastObjects)) then
  begin
    Move(OAM[0], FLastObjects[0], SizeOf(FLastObjects));
    FillChar(FObjectLines, SizeOf(FObjectLines), 0);
    for var N := 0 to 127 do
    begin
      var A := OAM16(N * 8);
      if (A and $300 = $200) or (A shr 14 = 3) then
        Continue;
      var B := OAM16(N * 8 + 2);
      var H := ObjHeight[A shr 14, B shr 14] shl Ord(A and $300 = $300);
      FillChar(FObjectLines[A and 255], H, 1);
    end;
    FObjectLinesValid := True;
  end;
  Result := (FObjectLines[Y] <> 0) or ((Y < 128) and (FObjectLines[Y + 256] <> 0));
end;

procedure TNDSVideo.RenderLine(Y: Integer);
const
  ObjWidth: array[0..2, 0..3] of Integer = ((8, 16, 32, 64), (16, 32, 32, 64), (8, 8, 16, 32));
var
  Colors, Below: array[0..255] of Word;
  Priorities, Layers, BelowLayers: array[0..255] of Byte;
  Semi, ObjWindow: array[0..255] of Boolean;
  ObjColors: TNDSPixelLine;
  ObjPriorities, ObjAlpha: array[0..255] of Byte;
  BGPriority: array[0..3] of Byte;
  ObjSemi: array[0..255] of Boolean;
  Background: TNDSPixelLine;
  Masks: array[0..255] of Byte;

  procedure AdvanceAffine(Engine: Integer);
  begin
    for var B := 0 to 1 do
      for var Axis := 0 to 1 do
        Inc(FAffine[Engine, B, Axis], Signed16(Register16(Engine, $22 + B * 16 + Axis * 4)));
  end;

  // Engine B often shows a capture through a single background or bitmap
  // objects. Only the backdrop can be below this layer, so no sort is needed.
  procedure SingleLayer(const Source: TNDSPixelLine; Layer, OutputY, Backdrop, Blend: Integer);
  begin
    var Line: PNDSDisplayPixel := nil;
    if Length(Display) <> 0 then
      Line := @Display[OutputY * 256];
    var EVA := Min(16, Register16(1, $52) and 31);
    var EVB := Min(16, (Register16(1, $52) shr 8) and 31);
    var MixBackdrop := Blend and $2000 <> 0;
    var MixLayer := (Blend and $40 <> 0) and (Blend and (1 shl Layer) <> 0);
    for var X := 0 to 255 do
    begin
      var Color := Source[X];
      var Effect: Cardinal := 0;
      if Color < 0 then
        Color := Backdrop
      else if MixBackdrop and (MixLayer or ((Layer = 4) and ObjSemi[X])) then
      begin
        var A := EVA;
        var B := EVB;
        if (Layer = 4) and (ObjAlpha[X] <> 0) then
        begin
          A := ObjAlpha[X];
          B := 16 - A;
        end;
        Effect := 1 or (A shl 3) or (B shl 9);
        if (A <> 16) or (B <> 0) then
          Color := Mix(Color, Backdrop, A, B);
      end;
      Pixels[OutputY * 256 + X] := RGB555ToARGB[Color and $7FFF];
      if Line <> nil then
      begin
        if Source[X] >= 0 then
          Line.Colors := Cardinal(Source[X]) or (Cardinal(Backdrop) shl 16)
        else
          Line.Colors := Cardinal(Backdrop) or (Cardinal(Backdrop) shl 16);
        Line.Effects := Effect;
        Line.Layer := 0;
        if (Source[X] >= 0) and (Length(CaptureMap) <> 0) and (FLayerSource[Layer, X] <> 0) then
          Line.Layer := $10000 or FLayerSource[Layer, X];
        Inc(Line);
      end;
    end;
  end;

  function InRange(V, First, Last: Integer): Boolean;
  begin
    if First <= Last then
      Result := (V >= First) and (V < Last)
    else
      Result := (V >= First) or (V < Last);
  end;

  procedure ApplyWindow(Engine, Number: Integer);
  begin
    var Vertical := Register16(Engine, $44 + Number * 2);
    if not InRange(Y, Vertical shr 8, Vertical and 255) then
      Exit;
    var Horizontal := Register16(Engine, $40 + Number * 2);
    var First := Horizontal shr 8;
    var Last := Horizontal and 255;
    var Mask := (Register16(Engine, $48) shr (Number * 8)) and 63;
    if First < Last then
      FillChar(Masks[First], Last - First, Mask)
    else if First > Last then
    begin
      FillChar(Masks[First], 256 - First, Mask);
      FillChar(Masks[0], Last, Mask);
    end;
  end;

begin
  if (Y < 0) or (Y >= 192) then
    Exit;

  if Y = 0 then
  begin
    FCaptureActive := Registers[0, $67] and $80 <> 0;
    FCaptureBank := -1;
  end;
  for var E := 0 to 1 do
    for var B := 0 to 1 do
      for var Axis := 0 to 1 do
      begin
        var O := $20 + B * 16 + Axis * 4;
        if (Y = 0) or (FLastLine < 0) or (Y <= FLastLine) then
          FAffine[E, B, Axis] := Int64(Signed28(Register32(E, O + 8))) + Int64(Signed16(Register16(E, O + 2))) * Y
        else
          Inc(FAffine[E, B, Axis], Int64(Signed16(Register16(E, O + 2))) * (Y - FLastLine - 1));
      end;
  for var E := 0 to 1 do
  begin
    var D := Register32(E, 0);
    var OutputY := Y + E * 192;
    if Power and $8000 = 0 then
      OutputY := Y + (1 - E) * 192;
    if E = 0 then
    begin
      var Capture := Register32(0, $64);
      var NeedFIFO := (D and $30000 = $30000) or
        (FCaptureActive and (Capture and $02000000 <> 0) and (Capture and $60000000 <> 0));
      var Count := 256;
      if (D and $30000 <> $30000) and (Capture and $00300000 = 0) then
        Count := 128;
      if NeedFIFO then
        for var X := 0 to Count - 1 do
          FFIFOLine[X] := FIFOPixel;
    end;
    var Backdrop := Palette16(E * $400);
    var Blend := Register16(E, $50);
    var Master := Register16(E, $6C);
    var LayerMask := D and $FF00;
    if (E = 0) and (D and 7 in [0, 3]) then
      for var BG := 1 to 3 do
        if (LayerMask and (Cardinal($100) shl BG) <> 0) and EmptyOverlay(BG, Y, D) then
          LayerMask := LayerMask and not (Cardinal($100) shl BG);
    if (E = 0) and (Power and 1 <> 0) and (D and $88 = 8) and
      (LayerMask and $F00 = $100) and
      ((D shr 16 and 3) in [1, 2]) and (Master = 0) and (Blend and $2020 = $2000) and
      (Register16(0, $10) and $1FF = 0) and ((D and $E000 = 0) or
      ((Register16(0, $4A) and $21 = $21) and (Register32(0, $44) = 0))) and
      ((D and $1000 = 0) or not ObjectsOnLine(Y)) then
    begin
      GeometryLine(Y, OutputY, D, Backdrop);
      AdvanceAffine(E);
      Continue;
    end;
    if Length(CaptureMap) <> 0 then
      FillChar(FLayerSource, SizeOf(FLayerSource), 0);
    FillChar(ObjWindow, SizeOf(ObjWindow), 0);
    FillChar(ObjColors, SizeOf(ObjColors), $FF);
    FillChar(ObjPriorities, SizeOf(ObjPriorities), 4);
    if D and $1000 <> 0 then
      for var N := 127 downto 0 do
      begin
        var A := OAM16(E * $400 + N * 8);
        if ((A and $100 = 0) and (A and $200 <> 0)) or (A shr 14 = 3) then
          Continue;
        var OY := (Y - (A and 255)) and 255;
        if OY >= 128 then
          Continue;
        var B := OAM16(E * $400 + N * 8 + 2);
        var H := ObjHeight[A shr 14, B shr 14];
        var DoubleSize := Ord(A and $300 = $300);
        var DH := H shl DoubleSize;
        if OY >= DH then
          Continue;
        var W := ObjWidth[A shr 14, B shr 14];
        var DW := W shl DoubleSize;
        var C := OAM16(E * $400 + N * 8 + 4);
        var Mode := (A shr 10) and 3;
        if (Mode = 3) and (C shr 12 = 0) then
          Continue;
        var Priority := (C shr 10) and 3;
        var MosaicX := 1;
        if A and $1000 <> 0 then
        begin
          var Mosaic := Register16(E, $4C);
          MosaicX := ((Mosaic shr 8) and 15) + 1;
          Dec(OY, OY mod (((Mosaic shr 12) and 15) + 1));
        end;
        var Depth := 32;
        if A and $2000 <> 0 then
          Depth := 64;
        var OX := Integer(B and 511);
        if OX >= 256 then
          Dec(OX, 512);
        var Affine := A and $100 <> 0;
        // A bank captured by engine A can be displayed as a grid of bitmap
        // objects on engine B. Resolve each contiguous run only once.
        if (Mode = 3) and not Affine and (MosaicX = 1) and (B and $3000 = 0) then
        begin
          var Address: Cardinal := $06400000 + Cardinal(E) * $200000;
          if D and $40 <> 0 then
            Inc(Address, Cardinal(C and $3FF) * (128 shl ((D shr 22) and 1)) + Cardinal(OY * W) * 2)
          else
          begin
            var Mask := 15;
            if D and $20 <> 0 then
              Mask := 31;
            Inc(Address, Cardinal((C and Mask) * $10 + ((C and $3FF) and not Mask) * $80 + OY * (Mask + 1) * 16));
          end;
          var Memory := DirectMemory(Address, 0);
          if (Memory <> nil) and (Integer(Address and $3FFF) + W * 2 <= $4000) then
          begin
            var First := Integer((NativeUInt(Memory) - NativeUInt(@VRAM[0])) shr 1);
            for var PX := Max(0, OX) to Min(255, OX + W - 1) do
            begin
              if Priority > ObjPriorities[PX] then
                Continue;
              var Color := PWord(Memory + (PX - OX) * 2)^;
              if Color and $8000 = 0 then
                Continue;
              ObjColors[PX] := Color;
              if Length(CaptureMap) <> 0 then
                FLayerSource[4, PX] := CaptureOrigin(First + PX - OX, Color);
              ObjPriorities[PX] := Priority;
              ObjSemi[PX] := True;
              ObjAlpha[PX] := (C shr 12) + 1;
            end;
            Continue;
          end;
        end;
        var PA, PC, CenterX, BaseTX, BaseTY: Integer;
        if Affine then
        begin
          var M := E * $400 + ((B shr 9) and 31) * 32;
          PA := SmallInt(OAM16(M + 6));
          PC := SmallInt(OAM16(M + 22));
          var CenteredY := OY - DH div 2;
          BaseTX := SmallInt(OAM16(M + 14)) * CenteredY;
          BaseTY := SmallInt(OAM16(M + 30)) * CenteredY;
          CenterX := DW div 2;
        end;
        for var PX := Max(0, OX) to Min(255, OX + DW - 1) do
        begin
          if (Mode <> 2) and (Priority > ObjPriorities[PX]) then
            Continue;
          var TX := PX - OX;
          var TY := OY;
          if MosaicX > 1 then
            Dec(TX, TX mod MosaicX);
          if Affine then
          begin
            var CenteredX := TX - CenterX;
            TX := ((PA * CenteredX + BaseTX) div 256) + W div 2;
            TY := ((PC * CenteredX + BaseTY) div 256) + H div 2;
            if (TX < 0) or (TY < 0) or (TX >= W) or (TY >= H) then
              Continue;
          end
          else
          begin
            if B and $1000 <> 0 then
              TX := W - 1 - TX;
            if B and $2000 <> 0 then
              TY := H - 1 - TY;
          end;
          var Address: Cardinal := $06400000 + Cardinal(E) * $200000;
          var Index, Color: Integer;
          if Mode = 3 then
          begin
            if D and $40 <> 0 then
              Inc(Address, Cardinal(C and $3FF) * (128 shl ((D shr 22) and 1)) + Cardinal(TY * W + TX) * 2)
            else
            begin
              var Mask := 15;
              if D and $20 <> 0 then
                Mask := 31;
              Inc(Address, Cardinal((C and Mask) * $10 + ((C and $3FF) and not Mask) * $80 + (TY * (Mask + 1) * 8 + TX) * 2));
            end;
            Color := Read16(Address);
            if Color and $8000 = 0 then
              Continue;
          end
          else
          begin
            var Tile := Integer(C and $3FF);
            if D and $10 <> 0 then
              Inc(Address, Cardinal(Tile) * (32 shl ((D shr 20) and 3)) + Cardinal((TY shr 3) * (W shr 3) + (TX shr 3)) * Cardinal(Depth))
            else
            begin
              if Depth = 64 then
                Tile := Tile and not 1;
              Inc(Address, Cardinal(Tile * 32 + (TY shr 3) * 1024 + (TX shr 3) * Depth));
            end;
            Index := ReadMemory(Address + Cardinal((TY and 7) * Depth div 8 + (TX and 7) * Depth div 64));
            if Depth = 32 then
              Index := (Index shr ((TX and 1) * 4)) and 15;
            if Index = 0 then
              Continue;
            if Mode = 2 then
            begin
              ObjWindow[PX] := True;
              Continue;
            end;
            if (Depth = 64) and (D and $80000000 <> 0) then
              Color := Read16(NDS_OBJ_PALETTE + Cardinal(E) * $100000 + Cardinal((C shr 12) * 512 + Index * 2))
            else
            begin
              if Depth = 32 then
                Inc(Index, (C shr 12) * 16);
              Color := Palette16(E * $400 + $200 + Index * 2);
            end;
          end;
          ObjColors[PX] := Color;
          if Length(CaptureMap) <> 0 then
            if Mode = 3 then
              FLayerSource[4, PX] := CapturedPixel(Address, Color)
            else
              FLayerSource[4, PX] := 0;
          ObjPriorities[PX] := Priority;
          ObjSemi[PX] := Mode in [1, 3];
          ObjAlpha[PX] := 0;
          if Mode = 3 then
            ObjAlpha[PX] := (C shr 12) + 1;
        end;
      end;

    if (E = 1) and (Power and 1 <> 0) and (D and $30000 <> 0) and (D and $80 = 0) and
      (Blend and $A0 = 0) and (Master = 0) and
      ((LayerMask = $1000) or (LayerMask = $800) or (LayerMask = $400)) then
    begin
      if LayerMask = $1000 then
        SingleLayer(ObjColors, 4, OutputY, Backdrop, Blend)
      else
      begin
        var BG := 2 + Ord(LayerMask = $800);
        BGLine(E, BG, Y, Background);
        SingleLayer(Background, BG, OutputY, Backdrop, Blend);
      end;
      AdvanceAffine(E);
      Continue;
    end;
    for var X := 0 to 255 do
    begin
      Colors[X] := Backdrop;
      Below[X] := Backdrop;
    end;
    FillChar(Priorities, SizeOf(Priorities), 4);
    FillChar(Layers, SizeOf(Layers), 5);
    FillChar(BelowLayers, SizeOf(BelowLayers), 5);
    FillChar(Semi, SizeOf(Semi), 0);
    for var BG := 0 to 3 do
      BGPriority[BG] := Register16(E, 8 + BG * 2) and 3;
    if D and $E000 = 0 then
      FillChar(Masks, SizeOf(Masks), 63)
    else
    begin
      var Outside := Register16(E, $4A);
      FillChar(Masks, SizeOf(Masks), Outside and 63);
      if D and $8000 <> 0 then
        for var X := 0 to 255 do
          if ObjWindow[X] then
            Masks[X] := (Outside shr 8) and 63;
      if D and $4000 <> 0 then
        ApplyWindow(E, 1);
      if D and $2000 <> 0 then
        ApplyWindow(E, 0);
    end;
    for var BG := 3 downto 0 do
      if (LayerMask and (Cardinal($100) shl BG) <> 0) then
      begin
        BGLine(E, BG, Y, Background);
        var Priority := BGPriority[BG];
        for var X := 0 to 255 do
        begin
          if Masks[X] and (1 shl BG) = 0 then
            Continue;
          var Color := Background[X];
          if Color < 0 then
            Continue;
          if Priority <= Priorities[X] then
          begin
            Below[X] := Colors[X];
            BelowLayers[X] := Layers[X];
            Colors[X] := Color;
            Layers[X] := BG;
            Priorities[X] := Priority;
          end
          else if (BelowLayers[X] = 5) or (Priority <= BGPriority[BelowLayers[X]]) then
          begin
            Below[X] := Color;
            BelowLayers[X] := BG;
          end;
        end;
      end;
    var BlendMode := (Blend shr 6) and 3;
    var EVA := Min(16, Register16(E, $52) and 31);
    var EVB := Min(16, (Register16(E, $52) shr 8) and 31);
    var EVY := Min(16, Register16(E, $54) and 31);
    var Scroll3D := Register16(0, $10) and $1FF;
    var MasterMode := Master shr 14;
    var MasterFactor := Min(16, Master and 31);
    var DisplayMode := (D shr 16) and 3;
    var ForcedWhite := (Power and 1 = 0) or (D and $80 <> 0) or (DisplayMode = 0);
    var DisplayBank := (D shr 18) and 3;
    var VRAMMapped := FBankControl[DisplayBank] and $87 = $80;
    var VRAMOffset := DisplayBank * $20000 + Cardinal(Y * 512);
    var Line: PNDSDisplayPixel := nil;
    if Length(Display) <> 0 then
      Line := @Display[OutputY * 256];
    var MasterEffect := Cardinal(MasterMode shl 16 or MasterFactor shl 18);
    for var X := 0 to 255 do
    begin
      var Mask := Masks[X];
      if (ObjColors[X] >= 0) and (Mask and $10 <> 0) then
        if ObjPriorities[X] <= Priorities[X] then
        begin
          Below[X] := Colors[X];
          BelowLayers[X] := Layers[X];
          Colors[X] := ObjColors[X];
          Layers[X] := 4;
          Semi[X] := ObjSemi[X];
        end
        else if (BelowLayers[X] = 5) or (ObjPriorities[X] <= BGPriority[BelowLayers[X]]) then
        begin
          Below[X] := ObjColors[X];
          BelowLayers[X] := 4;
        end;
      var Color := Colors[X];
      var Effect: Cardinal := 0;
      var GX := (X + Scroll3D) and $1FF;
      if Mask and $20 <> 0 then
      begin
        if (Layers[X] = 4) and (ObjAlpha[X] <> 0) and (Blend and (1 shl (8 + BelowLayers[X])) <> 0) then
        begin
          Effect := 1 or (ObjAlpha[X] shl 3) or ((16 - ObjAlpha[X]) shl 9);
          Color := Mix(Color, Below[X], ObjAlpha[X], 16 - ObjAlpha[X]);
        end
        else if (E = 0) and (D and 8 <> 0) and (Layers[X] = 0) and (GX < 256) and
          (Blend and (1 shl (8 + BelowLayers[X])) <> 0) then
        begin
          var A := Geometry.Alpha[Y * 256 + GX] + 1;
          Effect := 4 or (A shl 3);
          var B := 32 - A;
          var Under := Below[X];
          var RB := ((Color and $7C1F) * A + (Under and $7C1F) * B) shr 5;
          var Green := ((Color and $03E0) * A + (Under and $03E0) * B) shr 5;
          Color := (RB and $7C1F) or (Green and $03E0);
        end
        else if ((Semi[X] or ((BlendMode = 1) and (Blend and (1 shl Layers[X]) <> 0))) and
          (Blend and (1 shl (8 + BelowLayers[X])) <> 0)) then
        begin
          Effect := 1 or (EVA shl 3) or (EVB shl 9);
          Color := Mix(Color, Below[X], EVA, EVB);
        end
        else if (BlendMode in [2, 3]) and (Blend and (1 shl Layers[X]) <> 0) then
        begin
          Effect := BlendMode or (EVY shl 3);
          Color := Brighten(Color, EVY, BlendMode = 2);
        end;
      end;
      if E = 0 then
      begin
        FGraphicsLine[X] := Color or $8000;
        if FCaptureActive and (Length(CaptureMap) <> 0) then
        begin
          FCaptureSource[X] := 0;
          if (D and 8 <> 0) and (Layers[X] = 0) and (GX < 256) then
            FCaptureSource[X] := Y * 256 + GX + 1;
        end;
      end;
      if ForcedWhite then
        Color := $7FFF
      else if E = 0 then
        case DisplayMode of
          2:
            begin
              Color := 0;
              if VRAMMapped then
                Color := PWord(@VRAM[VRAMOffset + Cardinal(X) * 2])^;
            end;
          3:
            Color := FFIFOLine[X];
        end;
      if Line <> nil then
      begin
        Line.Layer := 0;
        if ForcedWhite or ((E = 0) and (DisplayMode <> 1)) then
        begin
          Line.Colors := Color;
          Line.Effects := MasterEffect;
          if (Length(CaptureMap) <> 0) and not ForcedWhite and (DisplayMode = 2) and VRAMMapped then
          begin
            var Origin := CaptureOrigin((VRAMOffset shr 1) + Cardinal(X), Color);
            if Origin <> 0 then
              Line.Layer := $10000 or Origin;
          end;
        end
        else
        begin
          Line.Colors := Cardinal(Colors[X]) or (Cardinal(Below[X]) shl 16);
          Line.Effects := MasterEffect or Effect;
          if (E = 0) and (D and 8 <> 0) and (GX < 256) then
          begin
            if Layers[X] = 0 then
              Line.Layer := $10000 or (Y * 256 + GX)
            else if BelowLayers[X] = 0 then
              Line.Layer := $20000 or (Y * 256 + GX);
          end;
          if (Line.Layer = 0) and (Length(CaptureMap) <> 0) then
          begin
            if (Layers[X] < 5) and (FLayerSource[Layers[X], X] <> 0) then
              Line.Layer := $10000 or FLayerSource[Layers[X], X]
            else if (BelowLayers[X] < 5) and (FLayerSource[BelowLayers[X], X] <> 0) then
              Line.Layer := $20000 or FLayerSource[BelowLayers[X], X];
          end;
        end;
        Inc(Line);
      end;
      if MasterMode in [1, 2] then
        Color := Brighten(Color, MasterFactor, MasterMode = 1);
      Pixels[OutputY * 256 + X] := RGB555ToARGB[Color and $7FFF];
    end;
    if E = 0 then
      CaptureLine(Y);
    AdvanceAffine(E);
  end;
  FLastLine := Y;
end;

procedure TNDSVideo.SerializeState(State: TStateArchive; Version: Cardinal);
begin
  State.Field(FBankControl, SizeOf(FBankControl));
  State.Field(VRAM, SizeOf(VRAM));
  State.Field(Palette, SizeOf(Palette));
  State.Field(OAM, SizeOf(OAM));
  State.Field(Registers, SizeOf(Registers));
  State.Field(Pixels, SizeOf(Pixels));
  State.Field(Power, SizeOf(Power));
  State.Field(FAffine, SizeOf(FAffine));
  State.Field(FLastLine, SizeOf(FLastLine));
  State.Field(FCaptureActive, SizeOf(FCaptureActive));
  State.Field(FDisplayFIFO, SizeOf(FDisplayFIFO));
  State.Field(FFIFOHead, SizeOf(FFIFOHead));
  State.Field(FFIFOCount, SizeOf(FFIFOCount));
  State.Field(FFIFOLast, SizeOf(FFIFOLast));
  State.Field(FGraphicsLine, SizeOf(FGraphicsLine));
  State.Field(FFIFOLine, SizeOf(FFIFOLine));
  if State.Loading and ((FFIFOHead < 0) or (FFIFOHead > 7) or (FFIFOCount < 0) or (FFIFOCount > 8) or (FLastLine < -1) or (FLastLine > 191)) then
    raise EReadError.Create('Invalid NDS snapshot display FIFO');

  Geometry.SerializeState(State, Version);
  if State.Loading then
    RebuildMap;
end;

initialization
  InitColorTable;

end.

