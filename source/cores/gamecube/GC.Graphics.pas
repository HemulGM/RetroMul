unit GC.Graphics;

interface

uses
  Core.Storage.Types, System.SysUtils, GC.Raster, Core.Snapshots
  {$IFDEF MSWINDOWS}, GC.Video, GC.Interfaces, GC.GX.VulkanTextures,
  RM.Vulkan.Compute{$ENDIF};

type
  EGameCubeGX = GC.Raster.EGameCubeGX;

  PGXAttribute = ^TGXAttribute;

  TGXAttribute = record
    Mode, Count, Kind, ElementSize, Fraction, Indices: Integer;
  end;

  TGXVector = record
    X, Y, Z: Single;
  end;

  TGameCubeGX = class
  private
    FRAM: TBytes;
    FRaster: TGXRaster;
    FPI: array[0..2] of Cardinal;
    FCP: array[0..63] of Word;
    FPE: array[0..63] of Word;
    FBP, FVertex: array[0..255] of Cardinal;
    FXF: array[0..$10FF] of Cardinal;
    FGather: array[0..31] of Byte;
    FGatherCount: Integer;
    FOpcode, FVertexIndex: Byte;
    FPendingWord, FDisplayAddress, FXFAddress, FXFRemaining: Cardinal;
    FBytesPending, FDisplayDepth: Integer;
    FToken, FPipeMasks: Word;
    FTokenIRQ, FFinishIRQ: Boolean;
    FDrawVertices: TArray<TGXRasterVertex>;
    FDrawBuffer: array[0..255] of Byte;
    FAttributes: array[0..11] of TGXAttribute;
    FMatrixFlags: Cardinal;
    FDrawPos, FDrawSize, FVerticesLeft: Integer;
    procedure StartDraw;
    function LightGain(Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
    function LitColor(Channel: Integer; VertexColor: Cardinal; const Position, Normal: TGXVector): Cardinal;
    function DecodeVertex: TGXRasterVertex;
    function ProjectToEFB(var Vertex: TGXRasterVertex): Boolean;
    procedure DrawClippedTriangle(const A, B, C: TGXRasterVertex);
    procedure DrawLine(const A, B: TGXRasterVertex);
    procedure DrawPoint(const Center: TGXRasterVertex);
    procedure FinishDraw;
    procedure ParseDrawByte(Value: Byte);
    function FifoRegister(Offset: Cardinal): Cardinal;
    procedure SetFifoRegister(Offset, Value: Cardinal);
    function FifoAtBreakpoint: Boolean;
    function NextPointer(Address, First, Last: Cardinal): Cardinal;
    procedure ConsumeFifo;
    procedure FlushGather;
    procedure ParseByte(Value: Byte);
    procedure ParseWord(Value: Cardinal);
    procedure LoadIndexedXF(Value: Cardinal);
    procedure WriteBP(Value: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TBytes; VulkanTextures: Boolean = False; const ShaderStorage: IStorage = nil);
    destructor Destroy; override;
    {$IFDEF MSWINDOWS}
    procedure ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingXFB: PGameCubeRAMRange = nil);
    procedure ResolveXFB;
    function BuildDisplayFrame(const Layout: TGameCubeScanout): TVulkanBuffer;
    {$ENDIF}
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    procedure Reset;
    procedure ResetWriteGatherPipe;
    procedure AbortFIFO;
    function ReadPI(Index: Integer): Cardinal;
    procedure WritePI(Index: Integer; Value: Cardinal);
    function ReadCP(Offset: Cardinal): Word;
    procedure WriteCP(Offset: Cardinal; Value: Word);
    function ReadPE(Offset: Cardinal): Word;
    procedure WritePE(Offset: Cardinal; Value: Word);
    function ReadEFB(Address: Cardinal): Cardinal;
    procedure WriteEFB(Address, Value: Cardinal);
    procedure WritePipe(Value: Cardinal; Size: Integer);
    function Interrupts: Cardinal;
  end;

implementation

uses
  System.Classes, System.Math, GC.Disc;

const
  FIFOBase = $20;
  FIFOEnd = $24;
  FIFOHighWater = $28;
  FIFOLowWater = $2C;
  FIFODistance = $30;
  FIFOWrite = $34;
  FIFORead = $38;
  FIFOBreakpoint = $3C;
  FIFOAddressMask = $03FFFFE0;
  CPReadEnable = $01;
  CPBreakpointEnable = $02;
  CPLink = $10;
  CPBreakpointInterrupt = $20;
  CPOver = $01;
  CPUnder = $02;
  CPReadIdle = $04;
  CPCommandIdle = $08;
  CPBreakpointHit = $10;
  PEIRQToken = $04;
  PEIRQFinish = $08;
  TexelOffsets: array[0..7] of Single = (0, 0.0625, 0.125, 0.25, 0.5, 1, 1, 1);

constructor TGameCubeGX.Create(const RAM: TBytes; VulkanTextures: Boolean; const ShaderStorage: IStorage);
begin
  inherited Create;
  FRAM := RAM;
  FRaster := TGXRaster.Create(RAM, VulkanTextures, ShaderStorage);
end;

destructor TGameCubeGX.Destroy;
begin
  FRaster.Free;
  inherited;
end;

procedure TGameCubeGX.Reset;
begin
  FRaster.Reset;
  FillChar(FPI, SizeOf(FPI), 0);
  FillChar(FCP, SizeOf(FCP), 0);
  FillChar(FPE, SizeOf(FPE), 0);
  FillChar(FBP, SizeOf(FBP), 0);
  FillChar(FVertex, SizeOf(FVertex), 0);
  FillChar(FXF, SizeOf(FXF), 0);
  FXF[$F0] := $3F800000;
  FXF[$F5] := $3F800000;
  FXF[$FA] := $3F800000;
  FXF[$5F4] := $3F800000;
  FXF[$5F9] := $3F800000;
  FXF[$5FE] := $3F800000;
  FGatherCount := 0;
  FOpcode := 0;
  FBytesPending := 0;
  FXFRemaining := 0;
  FDisplayDepth := 0;
  FToken := 0;
  FPipeMasks := 0;
  FTokenIRQ := False;
  FFinishIRQ := False;
  FBP[$4E] := $100;
  FBP[$53] := $595000;
  FBP[$54] := $000015;
  FBP[$FE] := $FFFFFF;
  FBP[$F3] := $3F0000;
  FBP[$F6] := 4;
  FBP[$F7] := 14;
end;

function TGameCubeGX.ReadPI(Index: Integer): Cardinal;
begin
  Result := FPI[Index];
end;

{$IFDEF MSWINDOWS}
procedure TGameCubeGX.ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingXFB: PGameCubeRAMRange);
begin
  FRaster.ConfigureDisplay(Display, PendingXFB);
end;

procedure TGameCubeGX.ResolveXFB;
begin
  FRaster.ResolveXFB;
end;

function TGameCubeGX.BuildDisplayFrame(const Layout: TGameCubeScanout): TVulkanBuffer;
begin
  Result := FRaster.BuildDisplayFrame(Layout);
end;
{$ENDIF}

function TGameCubeGX.VulkanTextureDecodes: UInt64;
begin
  Result := FRaster.VulkanTextureDecodes;
end;

function TGameCubeGX.VulkanPointDraws: UInt64;
begin
  Result := FRaster.VulkanPointDraws;
end;

procedure TGameCubeGX.WritePI(Index: Integer; Value: Cardinal);
begin
  FPI[Index] := Value and $03FFFFE0;
end;

function TGameCubeGX.FifoRegister(Offset: Cardinal): Cardinal;
begin
  Result := FCP[Offset shr 1] or (Cardinal(FCP[(Offset shr 1) + 1]) shl 16);
end;

procedure TGameCubeGX.SetFifoRegister(Offset, Value: Cardinal);
begin
  FCP[Offset shr 1] := Word(Value);
  FCP[(Offset shr 1) + 1] := Word(Value shr 16);
end;

function TGameCubeGX.FifoAtBreakpoint: Boolean;
begin
  Result := (FCP[1] and CPBreakpointEnable <> 0) and
    ((FifoRegister(FIFORead) xor FifoRegister(FIFOBreakpoint)) and FIFOAddressMask = 0);
end;

procedure TGameCubeGX.ResetWriteGatherPipe;
begin
  FGatherCount := 0;
end;

procedure TGameCubeGX.AbortFIFO;
begin
  ResetWriteGatherPipe;
  FOpcode := 0;
  FBytesPending := 0;
  FXFRemaining := 0;
  FVerticesLeft := 0;
  FDrawPos := 0;
  FCP[0] := FCP[0] and not Word(CPOver or CPUnder);
  FCP[1] := CPLink;
  FCP[8 shr 1] := 0;
  FCP[$0A shr 1] := 0;
  SetFifoRegister(FIFOHighWater, $03FFFFE0);
  SetFifoRegister(FIFOLowWater, 0);
end;

function TGameCubeGX.ReadCP(Offset: Cardinal): Word;
begin
  if Offset = 0 then
  begin
    Result := FCP[0];
    if FifoRegister(FIFODistance) = 0 then
      Result := Result or CPReadIdle or CPCommandIdle;
    if FifoAtBreakpoint then
      Result := Result or CPBreakpointHit or CPReadIdle or CPCommandIdle;
  end
  else if Offset = $0E then
    Result := FToken
  else
    Result := FCP[Offset shr 1];
end;

procedure TGameCubeGX.WriteCP(Offset: Cardinal; Value: Word);
begin
  case Offset of
    0:
      ;
    2:
      begin
        FCP[1] := Value and $3F;
        ConsumeFifo;
      end;
    4:
      FCP[0] := FCP[0] and not (Value and 3);
  else
    FCP[Offset shr 1] := Value;
  end;
end;

function TGameCubeGX.ReadPE(Offset: Cardinal): Word;
begin
  case Offset of
    $0A:
      Result := FPipeMasks; // The interrupt acknowledge bits are write-only.
      $0E:
      Result := FToken;
    $10, $12, $14, $16:
      Result := FRaster.ReadBoundingBox((Offset - $10) shr 1);
  else
    Result := FPE[Offset shr 1];
  end;
end;

procedure TGameCubeGX.WritePE(Offset: Cardinal; Value: Word);
begin
  if Offset = $0A then
  begin
    FPipeMasks := Value and 3;
    if Value and PEIRQToken <> 0 then
      FTokenIRQ := False;
    if Value and PEIRQFinish <> 0 then
      FFinishIRQ := False;
  end
  else if not (Offset in [$10, $12, $14, $16]) then
    FPE[Offset shr 1] := Value;
end;

function TGameCubeGX.Interrupts: Cardinal;
begin
  Result := 0;
  if (FCP[0] and (FCP[1] shr 2) and 3 <> 0) or
    ((FCP[1] and (CPReadEnable or CPBreakpointInterrupt) = (CPReadEnable or CPBreakpointInterrupt)) and
    FifoAtBreakpoint) then
    Result := $800;
  if FTokenIRQ and (FPipeMasks and 1 <> 0) then
    Result := Result or $200;
  if FFinishIRQ and (FPipeMasks and 2 <> 0) then
    Result := Result or $400;
end;

function TGameCubeGX.ReadEFB(Address: Cardinal): Cardinal;
begin
  Result := FRaster.ReadEFB(Address shr 2 and $3FF, Address shr 12 and $3FF,
    Address and $400000 <> 0, FBP[$43] and 7, FPE[4] and 3, FBP[$43] shr 3 and 7);
end;

procedure TGameCubeGX.WriteEFB(Address, Value: Cardinal);
begin
  FRaster.WriteEFB(Address shr 2 and $3FF, Address shr 12 and $3FF,
    Address and $400000 <> 0, Value, FBP[$43] and 7, FPE[0], FPE[1], FPE[2], FPE[3], FBP[$43] shr 3 and 7);
end;

function TGameCubeGX.NextPointer(Address, First, Last: Cardinal): Cardinal;
begin
  if Address = Last then
    Result := First
  else
    Result := Address + 32;
end;

procedure TGameCubeGX.WritePipe(Value: Cardinal; Size: Integer);
begin
  for var Index := Size - 1 downto 0 do
  begin
    FGather[FGatherCount] := Byte(Value shr (Index * 8));
    Inc(FGatherCount);
    if FGatherCount = SizeOf(FGather) then
    begin
      FGatherCount := 0;
      FlushGather;
    end;
  end;
end;

procedure TGameCubeGX.FlushGather;
begin
  var Address := FPI[2];
  if Address > Cardinal(Length(FRAM) - SizeOf(FGather)) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO write pointer');
  FRaster.AccessRAM(Address, SizeOf(FGather));
  Move(FGather[0], FRAM[Address], SizeOf(FGather));
  // Display list recording can redirect the unlinked PI pointer above its wrap address.
  FPI[2] := NextPointer(Address, FPI[0], FPI[1]);
  if FCP[1] and CPLink <> 0 then
  begin
    SetFifoRegister(FIFOWrite, FPI[2]);
    var Distance := FifoRegister(FIFODistance) + SizeOf(FGather);
    SetFifoRegister(FIFODistance, Distance);
    if Distance > FifoRegister(FIFOHighWater) then
      FCP[0] := FCP[0] or CPOver;
    ConsumeFifo;
  end;
end;

procedure TGameCubeGX.ConsumeFifo;
var
  Burst: array[0..31] of Byte;
begin
  if FCP[1] and CPReadEnable = 0 then
    Exit;
  var First := FifoRegister(FIFOBase) and FIFOAddressMask;
  var Last := FifoRegister(FIFOEnd) and FIFOAddressMask;
  var Remaining := FifoRegister(FIFODistance);
  if Remaining < 32 then
    Exit;
  if (First > Last) or (Last > Cardinal(Length(FRAM) - 32)) or
    (Remaining > Last - First + 32) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO range');
  var Address := FifoRegister(FIFORead) and FIFOAddressMask;
  var StopAddress := High(Cardinal);
  if FCP[1] and CPBreakpointEnable <> 0 then
    StopAddress := FifoRegister(FIFOBreakpoint) and FIFOAddressMask;
  while (Remaining >= 32) and (Address <> StopAddress) do
  begin
    if (Address < First) or (Address > Last) then
      raise EGameCubeGX.Create('Invalid GameCube GX FIFO read pointer');
    // The command processor has already fetched this burst when a copy may write to MEM1.
    FRaster.AccessRAM(Address, SizeOf(Burst));
    Move(FRAM[Address], Burst[0], SizeOf(Burst));
    for var Value in Burst do
      ParseByte(Value);
    Dec(Remaining, 32);
    Address := NextPointer(Address, First, Last);
    SetFifoRegister(FIFORead, Address);
    SetFifoRegister(FIFODistance, Remaining);
  end;
  if Remaining < FifoRegister(FIFOLowWater) then
    FCP[0] := FCP[0] or CPUnder;
end;

function GXFloat(Bits: Cardinal): Single; inline;
begin
  Move(Bits, Result, SizeOf(Result));
end;

function ValueSize(Kind: Integer): Integer;
begin
  if Kind < 2 then
    Exit(1);
  if Kind < 4 then
    Exit(2);
  Result := 4;
end;

procedure TGameCubeGX.StartDraw;
const
  ColorSizes: array[0..7] of Byte = (2, 3, 4, 2, 3, 4, 0, 0);
begin
  if FVerticesLeft = 0 then
    Exit;
  var VATIndex := FOpcode and 7;
  var A := FVertex[$70 + VATIndex];
  var B := FVertex[$80 + VATIndex];
  var C := FVertex[$90 + VATIndex];
  var Lo := FVertex[$50];
  var Hi := FVertex[$60];
  FMatrixFlags := Lo and $1FF;
  FDrawSize := 0;
  for var Index := 0 to 8 do
    Inc(FDrawSize, (FMatrixFlags shr Index) and 1);
  for var Index := 0 to 11 do
  begin
    var Attr: PGXAttribute := @FAttributes[Index];
    Attr^.Indices := 1;
    Attr^.Fraction := 0;
    if Index < 4 then
      Attr^.Mode := (Lo shr (9 + Index * 2)) and 3
    else
      Attr^.Mode := (Hi shr ((Index - 4) * 2)) and 3;
    if Attr^.Mode = 0 then
      Continue;
    case Index of
      0:
        begin
          Attr^.Count := 2 + Integer(A and 1);
          Attr^.Kind := Integer(A shr 1 and 7);
          Attr^.Fraction := Integer(A shr 4 and 31);
          Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
        end;
      1:
        begin
          Attr^.Count := 3;
          if A and $200 <> 0 then
          begin
            Attr^.Count := 9;
            if A and $80000000 <> 0 then
              Attr^.Indices := 3;
          end;
          Attr^.Kind := Integer(A shr 10 and 7);
          Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
        end;
      2, 3:
        begin
          Attr^.Kind := Integer(A shr (14 + (Index - 2) * 4) and 7);
          Attr^.ElementSize := ColorSizes[Attr^.Kind];
          if Attr^.ElementSize = 0 then
            raise EGameCubeGX.Create('Invalid GameCube GX vertex color format');
        end;
    else
      begin
        var Spec: Cardinal;
        case Index of
          4:
            Spec := A shr 21;
          5..7:
            Spec := B shr ((Index - 5) * 9);
          8:
            Spec := (B shr 27 and 15) or (C shl 4);
        else
          Spec := C shr (5 + (Index - 9) * 9);
        end;
        Attr^.Count := 1 + Integer(Spec and 1);
        Attr^.Kind := Integer(Spec shr 1 and 7);
        Attr^.Fraction := Integer(Spec shr 4 and 31);
        Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
      end;
    end;
    if (Attr^.Kind < 2) and (A and $40000000 = 0) then
      Attr^.Fraction := 0;
    case Attr^.Mode of
      1:
        Inc(FDrawSize, Attr^.ElementSize);
      2:
        Inc(FDrawSize, Attr^.Indices);
      3:
        Inc(FDrawSize, 2 * Attr^.Indices);
    end;
  end;
  if FDrawSize = 0 then
  begin
    FOpcode := 0;
    Exit;
  end;
  if FDrawSize > SizeOf(FDrawBuffer) then
    raise EGameCubeGX.Create('Invalid GameCube GX vertex descriptor');
  SetLength(FDrawVertices, FVerticesLeft);
  FDrawPos := 0;
end;

function ReadComponent(Ptr: PByte; Kind, Fraction: Integer): Single;
begin
  case Kind of
    0:
      Result := Ptr^;
    1:
      Result := ShortInt(Ptr^);
    2:
      Result := Word(Ptr^) shl 8 or (Ptr + 1)^;
    3:
      Result := SmallInt(Word(Ptr^) shl 8 or (Ptr + 1)^);
  else
    Exit(GXFloat(Cardinal(Ptr^) shl 24 or Cardinal((Ptr + 1)^) shl 16 or
        Cardinal((Ptr + 2)^) shl 8 or (Ptr + 3)^));
  end;
  if Fraction <> 0 then
    Result := Result / (Cardinal(1) shl Fraction);
end;

function VertexColor(Ptr: PByte; Kind: Integer): Cardinal;
begin
  var R, G, B: Cardinal;
  var A: Cardinal := 255;
  case Kind of
    0:
      begin
        var Color := Word(Ptr^) shl 8 or (Ptr + 1)^;
        R := (Color shr 11) * 255 div 31;
        G := (Color shr 5 and 63) * 255 div 63;
        B := (Color and 31) * 255 div 31;
      end;
    3:
      begin
        R := (Ptr^ shr 4) * 17;
        G := (Ptr^ and 15) * 17;
        B := ((Ptr + 1)^ shr 4) * 17;
        A := ((Ptr + 1)^ and 15) * 17;
      end;
    4:
      begin
        var Color := Cardinal(Ptr^) shl 16 or Cardinal((Ptr + 1)^) shl 8 or (Ptr + 2)^;
        R := (Color shr 18) * 255 div 63;
        G := (Color shr 12 and 63) * 255 div 63;
        B := (Color shr 6 and 63) * 255 div 63;
        A := (Color and 63) * 255 div 63;
      end;
  else
    R := Ptr^;
    G := (Ptr + 1)^;
    B := (Ptr + 2)^;
    if Kind = 5 then
      A := (Ptr + 3)^;
  end;
  Result := A shl 24 or R shl 16 or G shl 8 or B;
end;

function Dot(const A, B: TGXVector): Single; inline;
begin
  Result := A.X * B.X + A.Y * B.Y + A.Z * B.Z;
end;

function UnitVector(const A: TGXVector): TGXVector;
begin
  Result := A;
  var Squared := Dot(A, A);
  if Squared > 0 then
  begin
    var Scale := 1 / Sqrt(Squared);
    Result.X := A.X * Scale;
    Result.Y := A.Y * Scale;
    Result.Z := A.Z * Scale;
  end;
end;

function TGameCubeGX.LightGain(Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
var
  Direction, Axis, Distance, Cosine: TGXVector;
begin
  var Base := $600 + Index * 16;
  Direction.X := GXFloat(FXF[Base + 10]) - Position.X;
  Direction.Y := GXFloat(FXF[Base + 11]) - Position.Y;
  Direction.Z := GXFloat(FXF[Base + 12]) - Position.Z;
  var DistanceSquared := Dot(Direction, Direction);
  Direction := UnitVector(Direction);
  var Diffuse := Control shr 7 and 3;
  var Attenuation := Control shr 9 and 3;
  if (DistanceSquared = 0) and (Attenuation in [0, 2]) then
    Direction := Normal;
  var NormalDot := Dot(Normal, Direction);
  Result := 1;
  if Attenuation in [1, 3] then
  begin
    Axis.X := GXFloat(FXF[Base + 13]);
    Axis.Y := GXFloat(FXF[Base + 14]);
    Axis.Z := GXFloat(FXF[Base + 15]);
    Cosine.X := GXFloat(FXF[Base + 4]);
    Cosine.Y := GXFloat(FXF[Base + 5]);
    Cosine.Z := GXFloat(FXF[Base + 6]);
    Distance.X := GXFloat(FXF[Base + 7]);
    Distance.Y := GXFloat(FXF[Base + 8]);
    Distance.Z := GXFloat(FXF[Base + 9]);
    var CosineTerm, DistanceTerm: Single;
    if Attenuation = 3 then
    begin
      CosineTerm := Max(0, Dot(Direction, Axis));
      DistanceTerm := Distance.X + Distance.Y * Sqrt(DistanceSquared) + Distance.Z * DistanceSquared;
    end
    else
    begin
      CosineTerm := 0;
      if NormalDot >= 0 then
        CosineTerm := Max(0, Dot(Normal, Axis));
      if Diffuse <> 0 then
        Distance := UnitVector(Distance);
      DistanceTerm := Distance.X + CosineTerm * (Distance.Y + CosineTerm * Distance.Z);
    end;
    Result := Max(0, Cosine.X + CosineTerm * (Cosine.Y + CosineTerm * Cosine.Z));
    if DistanceTerm <> 0 then
      Result := Result / DistanceTerm
    else
      Result := Ord(Result > 0);
  end;
  case Diffuse of
    1:
      Result := Result * NormalDot;
    2:
      Result := Result * Max(0, NormalDot);
  end;
end;

function TGameCubeGX.LitColor(Channel: Integer; VertexColor: Cardinal; const Position, Normal: TGXVector): Cardinal;
var
  Lights: array[0..3] of Single;
  Material, Ambient: Cardinal;
begin
  Result := 0;
  for var Portion := 0 to 1 do
  begin
    var Control := FXF[$100E + Channel + Portion * 2];
    if Control and 1 <> 0 then
      Material := VertexColor
    else
    begin
      Material := FXF[$100C + Channel];
      Material := (Material shr 8) or (Material shl 24);
    end;
    var LowShift := Portion * 24;
    var HighShift := 16 + Portion * 8;
    var Bits: Cardinal := $00FFFFFF;
    if Portion = 1 then
      Bits := Cardinal($FF000000);
    if Control and 2 = 0 then
    begin
      Result := Result or (Material and Bits);
      Continue;
    end;
    if Control and $40 <> 0 then
      Ambient := VertexColor
    else
    begin
      Ambient := FXF[$100A + Channel];
      Ambient := (Ambient shr 8) or (Ambient shl 24);
    end;
    for var Shift := LowShift div 8 to HighShift div 8 do
      Lights[Shift] := Ambient shr (Shift * 8) and $FF;
    var Mask := (Control shr 2 and $F) or (Control shr 7 and $F0);
    for var Index := 0 to 7 do
      if Mask and (1 shl Index) <> 0 then
      begin
        var Gain := LightGain(Control, Index, Position, Normal);
        var Color := FXF[$603 + Index * 16];
        Color := (Color shr 8) or (Color shl 24);
        for var Shift := LowShift div 8 to HighShift div 8 do
          Lights[Shift] := Lights[Shift] + (Color shr (Shift * 8) and $FF) * Gain;
      end;
    for var Shift := LowShift div 8 to HighShift div 8 do
    begin
      var Intensity := Trunc(EnsureRange(Lights[Shift], 0, 255));
      var Value := (Material shr (Shift * 8) and $FF) * Cardinal(Intensity + (Intensity shr 7)) shr 8;
      Result := Result or (Value shl (Shift * 8));
    end;
  end;
end;

function TGameCubeGX.DecodeVertex: TGXRasterVertex;
var
  RawTexCoords: TGXTexCoords;
  RawNormals, Normals: array[0..2] of TGXVector;
  RawColors: array[0..1] of Cardinal;
  TexMatrices: array[0..7] of Byte;
  NormalIndices: PByte;

  function XF(Index: Integer): Single;
  begin
    Result := GXFloat(FXF[Index]);
  end;

  function Transform(Row: Integer; X, Y, Z: Single): Single;
  begin
    Result := X * XF(Row) + Y * XF(Row + 1) + Z * XF(Row + 2) + XF(Row + 3);
  end;

begin
  Result := Default(TGXRasterVertex);
  if FAttributes[0].Mode = 0 then
    Exit;
  var X, Y, Z: Single;
  X := 0;
  Y := 0;
  Z := 0;
  var Source: PByte := @FDrawBuffer[0];
  var Matrix := Integer(FVertex[$30] and 63);
  if FMatrixFlags and 1 <> 0 then
  begin
    Matrix := Source^ and 63;
    Inc(Source);
  end;
  for var Index := 0 to 7 do
  begin
    if FMatrixFlags shr (Index + 1) and 1 <> 0 then
    begin
      TexMatrices[Index] := Source^ and 63;
      Inc(Source);
    end
    else if Index < 4 then
      TexMatrices[Index] := FVertex[$30] shr (6 + Index * 6) and 63
    else
      TexMatrices[Index] := FVertex[$40] shr ((Index - 4) * 6) and 63;
  end;
  FillChar(RawTexCoords, SizeOf(RawTexCoords), 0);
  FillChar(RawNormals, SizeOf(RawNormals), 0);
  RawColors[0] := $FFFFFFFF;
  RawColors[1] := $FFFFFFFF;
  for var Index := 0 to 11 do
  begin
    var Attr := FAttributes[Index];
    if Attr.Mode = 0 then
      Continue;
    var Data := Source;
    NormalIndices := nil;
    if Attr.Mode = 1 then
      Inc(Source, Attr.ElementSize)
    else
    begin
      var Stride := Attr.Mode - 1;
      var ArrayIndex := Cardinal(Source^);
      if Stride = 2 then
        ArrayIndex := (ArrayIndex shl 8) or (Source + 1)^;
      Inc(Source, Stride * Attr.Indices);
      if (Index = 0) and (ArrayIndex = (Cardinal(1) shl (Stride * 8)) - 1) then
        Exit;
      var Address := (FVertex[$A0 + Index] and $03FFFFFF) +
        ArrayIndex * (FVertex[$B0 + Index] and $FF);
      var Required := Attr.ElementSize;
      if (Index = 1) and (Attr.Indices = 3) then
      begin
        Required := 3 * ValueSize(Attr.Kind);
        NormalIndices := Data;
      end;
      if Address > Cardinal(Length(FRAM) - Required) then
        raise EGameCubeGX.Create('GameCube GX vertex array exceeds MEM1');
      FRaster.AccessRAM(Address, Required);
      Data := @FRAM[Address];
    end;
    if Index = 0 then
    begin
      var Size := ValueSize(Attr.Kind);
      X := ReadComponent(Data, Attr.Kind, Attr.Fraction);
      Y := ReadComponent(Data + Size, Attr.Kind, Attr.Fraction);
      if Attr.Count = 3 then
        Z := ReadComponent(Data + Size * 2, Attr.Kind, Attr.Fraction);
    end
    else if Index = 1 then
    begin
      var Size := ValueSize(Attr.Kind);
      var Fraction := 0;
      if Attr.Kind < 4 then
        Fraction := Size * 8 - 1 - (Attr.Kind and 1);
      for var Vector := 0 to Attr.Count div 3 - 1 do
      begin
        if (Vector <> 0) and (NormalIndices <> nil) then
        begin
          var Stride := Attr.Mode - 1;
          var PointerAt := NormalIndices + Vector * Stride;
          var ArrayIndex := Cardinal(PointerAt^);
          if Stride = 2 then
            ArrayIndex := (ArrayIndex shl 8) or (PointerAt + 1)^;
          var Address := (FVertex[$A1] and $03FFFFFF) +
            ArrayIndex * (FVertex[$B1] and $FF) + Cardinal(Vector * 3 * Size);
          if Address > Cardinal(Length(FRAM) - 3 * Size) then
            raise EGameCubeGX.Create('GameCube GX normal array exceeds MEM1');
          FRaster.AccessRAM(Address, 3 * Size);
          Data := @FRAM[Address];
        end;
        RawNormals[Vector].X := ReadComponent(Data, Attr.Kind, Fraction);
        RawNormals[Vector].Y := ReadComponent(Data + Size, Attr.Kind, Fraction);
        RawNormals[Vector].Z := ReadComponent(Data + 2 * Size, Attr.Kind, Fraction);
        Inc(Data, 3 * Size);
      end;
    end
    else if Index in [2, 3] then
      RawColors[Index - 2] := VertexColor(Data, Attr.Kind)
    else if Index >= 4 then
    begin
      RawTexCoords[Index - 4].S := ReadComponent(Data, Attr.Kind, Attr.Fraction);
      if Attr.Count = 2 then
        RawTexCoords[Index - 4].T := ReadComponent(Data + ValueSize(Attr.Kind), Attr.Kind, Attr.Fraction);
    end;
  end;
  if FAttributes[3].Mode = 0 then
    RawColors[1] := RawColors[0];
  var Position: TGXVector;
  var M := Matrix * 4;
  Position.X := Transform(M, X, Y, Z);
  Position.Y := Transform(M + 4, X, Y, Z);
  Position.Z := Transform(M + 8, X, Y, Z);
  var N := $400 + (Matrix and 31) * 3;
  for var Index := 0 to 2 do
  begin
    var Raw := RawNormals[Index];
    Normals[Index].X := Raw.X * XF(N) + Raw.Y * XF(N + 1) + Raw.Z * XF(N + 2);
    Normals[Index].Y := Raw.X * XF(N + 3) + Raw.Y * XF(N + 4) + Raw.Z * XF(N + 5);
    Normals[Index].Z := Raw.X * XF(N + 6) + Raw.Y * XF(N + 7) + Raw.Z * XF(N + 8);
  end;
  Normals[0] := UnitVector(Normals[0]);
  var ColorCount := FXF[$1009] and 3;
  Result.Color := RawColors[0];
  Result.Color1 := RawColors[1];
  if ColorCount > 0 then
    Result.Color := LitColor(0, RawColors[0], Position, Normals[0]);
  if ColorCount > 1 then
    Result.Color1 := LitColor(1, RawColors[1], Position, Normals[0]);
  var TexCount := Min(8, Integer(FXF[$103F] and 15));
  for var Index := 0 to TexCount - 1 do
  begin
    var Specification := FXF[$1040 + Index];
    var A, B, C: Single;
    A := 0;
    B := 0;
    C := 1;
    var Row := Specification shr 7 and 31;
    if Row = 0 then
    begin
      A := X;
      B := Y;
      if Specification and 4 <> 0 then
        C := Z;
    end
    else if Row in [1, 3, 4] then
    begin
      var Vector := 0;
      if Row > 1 then
        Vector := Row - 2;
      A := RawNormals[Vector].X;
      B := RawNormals[Vector].Y;
      if Specification and 4 <> 0 then
        C := RawNormals[Vector].Z;
    end
    else if Row in [5..12] then
    begin
      A := RawTexCoords[Row - 5].S;
      B := RawTexCoords[Row - 5].T;
    end;
    var Coord: TGXTexCoord;
    case Specification shr 4 and 7 of
      1:
        begin
          var Light := $60A + Integer(Specification shr 15 and 7) * 16;
          var Direction: TGXVector;
          Direction.X := XF(Light) - Position.X;
          Direction.Y := XF(Light + 1) - Position.Y;
          Direction.Z := XF(Light + 2) - Position.Z;
          Direction := UnitVector(Direction);
          Coord := Result.TexCoords[Specification shr 12 and 7];
          Coord.S := Coord.S + Dot(Direction, Normals[1]);
          Coord.T := Coord.T + Dot(Direction, Normals[2]);
          Result.TexCoords[Index] := Coord;
          Continue;
        end;
      2, 3:
        begin
          var Color := Result.Color;
          if Specification shr 4 and 7 = 3 then
            Color := Result.Color1;
          Result.TexCoords[Index].S := (Color shr 16 and $FF) / 255;
          Result.TexCoords[Index].T := (Color shr 8 and $FF) / 255;
          Result.TexCoords[Index].Q := 1;
          Continue;
        end;
    end;
    var U := Integer(TexMatrices[Index]) * 4;
    Coord.S := Transform(U, A, B, C);
    Coord.T := Transform(U + 4, A, B, C);
    Coord.Q := 1;
    if Specification and 2 <> 0 then
      Coord.Q := Transform(U + 8, A, B, C);
    if FXF[$1012] and 1 <> 0 then
    begin
      var Post := FXF[$1050 + Index];
      A := Coord.S;
      B := Coord.T;
      C := Coord.Q;
      if Post and $100 <> 0 then
      begin
        var Length := Sqrt(A * A + B * B + C * C);
        if Length > 0 then
        begin
          A := A / Length;
          B := B / Length;
          C := C / Length;
        end;
      end;
      U := $500 + Integer(Post and 63) * 4;
      Coord.S := Transform(U, A, B, C);
      Coord.T := Transform(U + 4, A, B, C);
      Coord.Q := Transform(U + 8, A, B, C);
    end;
    Result.TexCoords[Index] := Coord;
  end;

  var VX := Position.X;
  var VY := Position.Y;
  var VZ := Position.Z;
  var PX := VX * XF($1020);
  var PY := VY * XF($1022);
  var PZ := VZ * XF($1024) + XF($1025);
  var W: Single := 1;
  if FXF[$1026] = 0 then
  begin
    W := -VZ;
    PX := PX + VZ * XF($1021);
    PY := PY + VZ * XF($1023);
  end
  else
  begin
    PX := PX + XF($1021);
    PY := PY + XF($1023);
  end;
  Result.X := PX;
  Result.Y := PY;
  Result.Z := PZ;
  Result.W := W;
end;

function ClipDistance(const Vertex: TGXRasterVertex; Plane: Integer): Single;
begin
  case Plane of
    0:
      Result := Vertex.X + Vertex.W;
    1:
      Result := Vertex.W - Vertex.X;
    2:
      Result := Vertex.Y + Vertex.W;
    3:
      Result := Vertex.W - Vertex.Y;
    4:
      Result := Vertex.Z * 0.9999999 + Vertex.W;
  else
    Result := -Vertex.Z;
  end;
end;

function ClipCrossing(const FromVertex, ToVertex: TGXRasterVertex; Ratio: Single): TGXRasterVertex;
begin
  Result.X := FromVertex.X + (ToVertex.X - FromVertex.X) * Ratio;
  Result.Y := FromVertex.Y + (ToVertex.Y - FromVertex.Y) * Ratio;
  Result.Z := FromVertex.Z + (ToVertex.Z - FromVertex.Z) * Ratio;
  Result.W := FromVertex.W + (ToVertex.W - FromVertex.W) * Ratio;
  Result.Color := 0;
  Result.Color1 := 0;
  for var Channel := 0 to 3 do
  begin
    var Shift := Channel * 8;
    var Start := Integer(FromVertex.Color shr Shift and $FF);
    var Finish := Integer(ToVertex.Color shr Shift and $FF);
    Result.Color := Result.Color or (Cardinal(Round(Start + (Finish - Start) * Ratio)) shl Shift);
    Start := Integer(FromVertex.Color1 shr Shift and $FF);
    Finish := Integer(ToVertex.Color1 shr Shift and $FF);
    Result.Color1 := Result.Color1 or (Cardinal(Round(Start + (Finish - Start) * Ratio)) shl Shift);
  end;
  for var Index := 0 to 7 do
  begin
    var FromCoord := FromVertex.TexCoords[Index];
    var ToCoord := ToVertex.TexCoords[Index];
    Result.TexCoords[Index].S := FromCoord.S + (ToCoord.S - FromCoord.S) * Ratio;
    Result.TexCoords[Index].T := FromCoord.T + (ToCoord.T - FromCoord.T) * Ratio;
    Result.TexCoords[Index].Q := FromCoord.Q + (ToCoord.Q - FromCoord.Q) * Ratio;
  end;
end;

function TGameCubeGX.ProjectToEFB(var Vertex: TGXRasterVertex): Boolean;
begin
  Result := Vertex.W > 0;
  if not Result then
    Exit;
  Vertex.W := 1 / Vertex.W;
  Vertex.X := Vertex.X * Vertex.W * GXFloat(FXF[$101A]) + GXFloat(FXF[$101D]) - 342;
  Vertex.Y := Vertex.Y * Vertex.W * GXFloat(FXF[$101B]) + GXFloat(FXF[$101E]) - 342;
  Vertex.Z := Vertex.Z * Vertex.W * GXFloat(FXF[$101C]) + GXFloat(FXF[$101F]);
end;

procedure TGameCubeGX.DrawClippedTriangle(const A, B, C: TGXRasterVertex);
type
  TPolygon = array[0..9] of TGXRasterVertex;
var
  Polygon, Clipped: TPolygon;
begin
  if (A.W = 0) or (B.W = 0) or (C.W = 0) then
    Exit;
  Polygon[0] := A;
  Polygon[1] := B;
  Polygon[2] := C;
  var Count := 3;
  for var Plane := 0 to 5 do
  begin
    var Inside := 0;
    for var Index := 0 to Count - 1 do
      if ClipDistance(Polygon[Index], Plane) >= 0 then
        Inc(Inside);
    if Inside = Count then
      Continue;
    if Inside = 0 then
      Exit;
    var NewCount := 0;
    var Last := Count - 1;
    var Before := ClipDistance(Polygon[Last], Plane);
    for var Index := 0 to Count - 1 do
    begin
      var After := ClipDistance(Polygon[Index], Plane);
      if ((Before < 0) and (After > 0)) or ((Before > 0) and (After < 0)) then
      begin
        Clipped[NewCount] := ClipCrossing(Polygon[Last], Polygon[Index], Before / (Before - After));
        Inc(NewCount);
      end;
      if After >= 0 then
      begin
        Clipped[NewCount] := Polygon[Index];
        Inc(NewCount);
      end;
      Last := Index;
      Before := After;
    end;
    Count := NewCount;
    Move(Clipped[0], Polygon[0], Count * SizeOf(TGXRasterVertex));
  end;
  for var Index := 0 to Count - 1 do
    if not ProjectToEFB(Polygon[Index]) then
      Exit;
  for var Index := 2 to Count - 1 do
    FRaster.DrawTriangle(Polygon[0], Polygon[Index - 1], Polygon[Index], FBP);
end;

procedure TGameCubeGX.DrawLine(const A, B: TGXRasterVertex);
begin
  var Radius := (FBP[$22] and $FF) / 12;
  if (A.W = 0) or (B.W = 0) or (Radius = 0) then
    Exit;
  var Start := A;
  var Finish := B;
  for var Plane := 0 to 5 do
  begin
    var AtStart := ClipDistance(Start, Plane);
    var AtEnd := ClipDistance(Finish, Plane);
    if (AtStart < 0) and (AtEnd < 0) then
      Exit;
    if AtStart < 0 then
      Start := ClipCrossing(Start, Finish, AtStart / (AtStart - AtEnd))
    else if AtEnd < 0 then
      Finish := ClipCrossing(Start, Finish, AtStart / (AtStart - AtEnd));
  end;
  if not ProjectToEFB(Start) or not ProjectToEFB(Finish) then
    Exit;
  var DX: Single := 0;
  var DY: Single := 0;
  if Abs(Finish.X - Start.X) > Abs(Finish.Y - Start.Y) then
    DY := Radius * (2 * Ord(Finish.X > Start.X) - 1)
  else
    DX := Radius * (2 * Ord(Finish.Y < Start.Y) - 1);
  var StartOpposite := Start;
  var FinishOpposite := Finish;
  Start.X := Start.X - DX;
  Start.Y := Start.Y - DY;
  Finish.X := Finish.X - DX;
  Finish.Y := Finish.Y - DY;
  StartOpposite.X := StartOpposite.X + DX;
  StartOpposite.Y := StartOpposite.Y + DY;
  FinishOpposite.X := FinishOpposite.X + DX;
  FinishOpposite.Y := FinishOpposite.Y + DY;
  var Offset := TexelOffsets[FBP[$22] shr 16 and 7];
  if Offset <> 0 then
    for var Index := 0 to 7 do
      if FBP[$30 + Index * 2] and $40000 <> 0 then
      begin
        StartOpposite.TexCoords[Index].S := StartOpposite.TexCoords[Index].S + Offset;
        FinishOpposite.TexCoords[Index].S := FinishOpposite.TexCoords[Index].S + Offset;
      end;
  FRaster.DrawTriangle(Start, Finish, FinishOpposite, FBP, False);
  FRaster.DrawTriangle(Start, FinishOpposite, StartOpposite, FBP, False);
end;

procedure TGameCubeGX.DrawPoint(const Center: TGXRasterVertex);
var
  Corners: array[0..3] of TGXRasterVertex;
begin
  var Radius := (FBP[$22] shr 8 and $FF) / 12;
  if Radius = 0 then
    Exit;
  for var Plane := 0 to 5 do
    if ClipDistance(Center, Plane) < 0 then
      Exit;
  var Vertex := Center;
  if not ProjectToEFB(Vertex) then
    Exit;
  var Offset := TexelOffsets[FBP[$22] shr 19 and 7];
  for var I := 0 to 3 do
  begin
    var Right := I and 1 <> 0;
    var Bottom := I and 2 <> 0;
    Corners[I] := Vertex;
    Corners[I].X := Vertex.X + (2 * Ord(Right) - 1) * Radius;
    Corners[I].Y := Vertex.Y + (2 * Ord(Bottom) - 1) * Radius;
    if Offset <> 0 then
      for var Index := 0 to 7 do
        if FBP[$30 + Index * 2] and $80000 <> 0 then
        begin
          Corners[I].TexCoords[Index].S := Vertex.TexCoords[Index].S + Ord(Right) * Offset;
          Corners[I].TexCoords[Index].T := Vertex.TexCoords[Index].T + Ord(Bottom) * Offset;
        end;
  end;
  FRaster.DrawTriangle(Corners[0], Corners[1], Corners[3], FBP, False);
  FRaster.DrawTriangle(Corners[0], Corners[3], Corners[2], FBP, False);
end;

procedure TGameCubeGX.FinishDraw;
begin
  FRaster.BeginDraw(FBP);
  case FOpcode and $F8 of
    $80, $88:
      for var I := 0 to Length(FDrawVertices) div 4 - 1 do
      begin
        var J := I * 4;
        DrawClippedTriangle(FDrawVertices[J], FDrawVertices[J + 1], FDrawVertices[J + 2]);
        DrawClippedTriangle(FDrawVertices[J], FDrawVertices[J + 2], FDrawVertices[J + 3]);
      end;
    $90:
      for var I := 0 to Length(FDrawVertices) div 3 - 1 do
      begin
        var J := I * 3;
        DrawClippedTriangle(FDrawVertices[J], FDrawVertices[J + 1], FDrawVertices[J + 2]);
      end;
    $98:
      for var J := 2 to High(FDrawVertices) do
        if Odd(J) then
          DrawClippedTriangle(FDrawVertices[J - 1], FDrawVertices[J - 2], FDrawVertices[J])
        else
          DrawClippedTriangle(FDrawVertices[J - 2], FDrawVertices[J - 1], FDrawVertices[J]);
    $A0:
      for var J := 2 to High(FDrawVertices) do
        DrawClippedTriangle(FDrawVertices[0], FDrawVertices[J - 1], FDrawVertices[J]);
    $A8:
      for var I := 0 to Length(FDrawVertices) div 2 - 1 do
        DrawLine(FDrawVertices[I * 2], FDrawVertices[I * 2 + 1]);
    $B0:
      for var I := 1 to High(FDrawVertices) do
        DrawLine(FDrawVertices[I - 1], FDrawVertices[I]);
    $B8:
      for var Vertex in FDrawVertices do
        DrawPoint(Vertex);
  else
    raise EGameCubeGX.CreateFmt('Unsupported GameCube GX primitive %.2x', [FOpcode]);
  end;
  FOpcode := 0;
end;

procedure TGameCubeGX.ParseDrawByte(Value: Byte);
begin
  if FBytesPending <> 0 then
  begin
    FPendingWord := (FPendingWord shl 8) or Value;
    Dec(FBytesPending);
    if FBytesPending = 0 then
    begin
      FVerticesLeft := Integer(FPendingWord);
      if FVerticesLeft = 0 then
        FOpcode := 0
      else
        StartDraw;
    end;
    Exit;
  end;
  FDrawBuffer[FDrawPos] := Value;
  Inc(FDrawPos);
  if FDrawPos = FDrawSize then
  begin
    FDrawVertices[Length(FDrawVertices) - FVerticesLeft] := DecodeVertex;
    FDrawPos := 0;
    Dec(FVerticesLeft);
    if FVerticesLeft = 0 then
      FinishDraw;
  end;
end;

procedure TGameCubeGX.ParseByte(Value: Byte);
begin
  if FOpcode = 0 then
  begin
    case Value of
      $00, $48:
        Exit;
      $08:
        begin
          FOpcode := $08;
          FBytesPending := 5;
        end;
      $80..$BF:
        begin
          FOpcode := Value;
          FBytesPending := 2;
        end;
      $10, $20, $28, $30, $38, $40, $61:
        begin
          FOpcode := Value;
          FBytesPending := 4;
        end;
    else
      raise EGameCubeGX.CreateFmt('Unsupported GameCube GX FIFO command %.2x', [Value]);
    end;
    FPendingWord := 0;
    Exit;
  end;
  if FOpcode >= $80 then
  begin
    ParseDrawByte(Value);
    Exit;
  end;
  if (FOpcode = $08) and (FBytesPending = 5) then
    FVertexIndex := Value
  else
    FPendingWord := (FPendingWord shl 8) or Value;
  Dec(FBytesPending);
  if FBytesPending = 0 then
  begin
    var Parsed := FPendingWord;
    FPendingWord := 0;
    ParseWord(Parsed);
  end;
end;

procedure TGameCubeGX.LoadIndexedXF(Value: Cardinal);
begin
  var ArrayIndex := 12 + ((FOpcode - $20) shr 3);
  var Address := (FVertex[$A0 + ArrayIndex] and $03FFFFFF) +
    (Value shr 16) * (FVertex[$B0 + ArrayIndex] and $FF);
  var Dest := Value and $FFF;
  var Count := ((Value shr 12) and 15) + 1;
  if (Address > Cardinal(Length(FRAM)) - Count * 4) or (Dest + Count > Cardinal(Length(FXF))) then
    raise EGameCubeGX.Create('Invalid GameCube indexed XF load');
  FRaster.AccessRAM(Address, Count * 4);
  for var Index: Cardinal := 0 to Count - 1 do
    FXF[Dest + Index] := GameCubeBE32(FRAM, Address + Index * 4);
end;

procedure TGameCubeGX.ParseWord(Value: Cardinal);
begin
  case FOpcode of
    $08:
      FVertex[FVertexIndex] := Value;
    $10:
      begin
        FXFRemaining := (Value shr 16 and 15) + 1;
        FXFAddress := Value and $FFFF;
        FOpcode := $11;
        FBytesPending := 4;
        Exit;
      end;
    $11:
      begin
        if FXFAddress < Cardinal(Length(FXF)) then
          FXF[FXFAddress] := Value;
        Inc(FXFAddress);
        Dec(FXFRemaining);
        if FXFRemaining <> 0 then
        begin
          FBytesPending := 4;
          Exit;
        end;
      end;
    $20, $28, $30, $38:
      LoadIndexedXF(Value);
    $40:
      begin
        FDisplayAddress := Value and $03FFFFFF;
        FOpcode := $41;
        FBytesPending := 4;
        Exit;
      end;
    $41:
      begin
        var Address := FDisplayAddress;
        if (FDisplayDepth = 8) or (Address > Cardinal(Length(FRAM))) or
          (Value > Cardinal(Length(FRAM)) - Address) then
          raise EGameCubeGX.Create('Invalid GameCube GX display list');
        FOpcode := 0;
        Inc(FDisplayDepth);
        try
          for var Index := 0 to Integer(Value) - 1 do
          begin
            FRaster.AccessRAM(Address + Cardinal(Index), 1);
            ParseByte(FRAM[Address + Cardinal(Index)]);
          end;
          if FOpcode <> 0 then
            raise EGameCubeGX.Create('Truncated GameCube GX display list');
        finally
          Dec(FDisplayDepth);
        end;
      end;
    $61:
      WriteBP(Value);
  end;
  FOpcode := 0;
end;

procedure TGameCubeGX.WriteBP(Value: Cardinal);
begin
  var RegisterIndex := Value shr 24;
  if RegisterIndex = $FE then
  begin
    FBP[$FE] := Value and $FFFFFF;
    Exit;
  end;
  var Old := FBP[RegisterIndex];
  var Mask := FBP[$FE];
  var NewValue := (Old and not Mask) or (Value and Mask);
  if (RegisterIndex >= $E0) and (RegisterIndex <= $E7) and (NewValue and $800000 <> 0) then
  begin
    FRaster.WriteKonst(RegisterIndex - $E0, NewValue);
    FBP[$FE] := $FFFFFF;
    Exit;
  end;
  FBP[RegisterIndex] := NewValue;
  FBP[$FE] := $FFFFFF;
  case RegisterIndex of
    $45:
      if NewValue and 2 <> 0 then
        FFinishIRQ := True;
    $47:
      FToken := Word(NewValue);
    $48:
      begin
        FToken := Word(NewValue);
        FTokenIRQ := True;
      end;
    $52:
      FRaster.CopyBuffer(FBP);
    $55, $56:
      FRaster.WriteBoundingBox(RegisterIndex - $55, NewValue);
    $65:
      FRaster.LoadTLUT(FBP[$64], NewValue);
  end;
end;

procedure TGameCubeGX.SerializeState(State: TStateArchive);
begin
  State.Field(FPI, SizeOf(FPI));
  State.Field(FCP, SizeOf(FCP));
  State.Field(FPE, SizeOf(FPE));
  State.Field(FBP, SizeOf(FBP));
  State.Field(FVertex, SizeOf(FVertex));
  State.Field(FXF, SizeOf(FXF));
  State.Field(FGather, SizeOf(FGather));
  State.Field(FGatherCount, SizeOf(FGatherCount));
  State.Field(FOpcode, SizeOf(FOpcode));
  State.Field(FVertexIndex, SizeOf(FVertexIndex));
  State.Field(FPendingWord, SizeOf(FPendingWord));
  State.Field(FDisplayAddress, SizeOf(FDisplayAddress));
  State.Field(FXFAddress, SizeOf(FXFAddress));
  State.Field(FXFRemaining, SizeOf(FXFRemaining));
  State.Field(FBytesPending, SizeOf(FBytesPending));
  State.Field(FDisplayDepth, SizeOf(FDisplayDepth));
  State.Field(FToken, SizeOf(FToken));
  State.Field(FPipeMasks, SizeOf(FPipeMasks));
  State.Field(FTokenIRQ, SizeOf(FTokenIRQ));
  State.Field(FFinishIRQ, SizeOf(FFinishIRQ));
  State.Field(FDrawBuffer, SizeOf(FDrawBuffer));
  State.Field(FAttributes, SizeOf(FAttributes));
  State.Field(FMatrixFlags, SizeOf(FMatrixFlags));
  State.Field(FDrawPos, SizeOf(FDrawPos));
  State.Field(FDrawSize, SizeOf(FDrawSize));
  State.Field(FVerticesLeft, SizeOf(FVerticesLeft));
  var Count: Integer := Length(FDrawVertices);
  State.Field(Count, SizeOf(Count));
  if State.Loading then
  begin
    if (Count < 0) or (Count > High(Word)) or
      (FGatherCount < 0) or (FGatherCount >= SizeOf(FGather)) or
      (FBytesPending < 0) or (FBytesPending > 8) or (FDisplayDepth <> 0) or
      (FDrawSize < 0) or (FDrawSize > SizeOf(FDrawBuffer)) or
      (FDrawPos < 0) or (FDrawPos > FDrawSize) or
      (FVerticesLeft < 0) or (FVerticesLeft > High(Word)) or
      ((FOpcode in [$80..$BF]) and (FBytesPending = 0) and
      ((FVerticesLeft = 0) or (FVerticesLeft > Count) or (FDrawPos >= FDrawSize))) then
      raise EReadError.Create('Invalid GameCube GX snapshot state.');
    SetLength(FDrawVertices, Count);
  end;
  if Count <> 0 then
    State.Field(FDrawVertices[0], Count * SizeOf(TGXRasterVertex));
  FRaster.SerializeState(State, FBP[$43] and 7);
end;

end.

