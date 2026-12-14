unit GC.Video;

interface

uses
  GC.Memory.Types, System.SysUtils, System.UITypes, Core.Snapshots,
  Core.Emulation.Types, Core.Emulation.Timing;

type
  TGameCubeVideoMode = (Automatic, NTSC, PAL);

  TGameCubeScanout = record
    Top, Bottom: Cardinal;
    Stride, XOffset, Width, Height: Integer;
    Interlaced: Boolean;
    function RowAddress(Y: Integer): Integer; inline;
  end;

  // An immutable, packed YUYV copy of the active VI rows in output order.
  TGameCubeXFBFrame = record
  private
    FYUYV: TBytes;
    FLayout: TGameCubeScanout;
  public
    class function Capture(const Memory: TGameCubeRAM; const Layout: TGameCubeScanout): TGameCubeXFBFrame; static;
    property Layout: TGameCubeScanout read FLayout;
    property YUYV: TBytes read FYUYV;
    function IsEmpty: Boolean; inline;
    function DecodePixels: TArray<TAlphaColor>;
    function SameImage(const Other: TGameCubeXFBFrame): Boolean;
  end;

  TGameCubeFrameRate = record
  private
    FRate: TEmulationFrameRate;
    FPreviousXFB: TGameCubeXFBFrame;
    FPreviousPixels: TArray<TAlphaColor>;
    FWidth, FHeight: Integer;
  public
    procedure Reset;
    function Update(const Frame: TEmulatorFrame; const XFB: TGameCubeXFBFrame; TimeStamp, Frequency: Int64): Double;
  end;

  TGameCubeVideo = class
  private
    FRegs: array[0..63] of Word;
    FFrame, FPhase: UInt64;
    FPal, FSecondField: Boolean;
    FFieldClocks: array[0..1] of Cardinal;
    FCompareClocks: array[0..3] of Cardinal;
    FPairClocks, FHalfLineClocks, FSampleClocks: Cardinal;
    procedure UpdateTiming;
    procedure UpdateComparator(Index: Integer);
    function BeamClocks: Cardinal; inline;
    function LegacyFieldClocks: Cardinal;
    function BufferAddress(Index: Integer): Cardinal;
  public
    class procedure DecodeScanout(const Memory: TGameCubeRAM; const Layout: TGameCubeScanout; out Pixels: TArray<TAlphaColor>); static;
    constructor Create;
    procedure SerializeState(State: TStateArchive);
    procedure Reset(IsPAL: Boolean; FirmwareBoot: Boolean = False);
    procedure Advance(Clocks: Cardinal);
    function ClocksToEvent: Cardinal;
    function HalfLineClocks: Cardinal;
    function ReadReg(Offset: Cardinal): Word;
    procedure WriteReg(Offset: Cardinal; Value: Word);
    function InterruptPending: Boolean;
    function DescribeScanout(MemorySize: NativeInt; out Layout: TGameCubeScanout): Boolean;
    function Scanout(const Memory: TGameCubeRAM; out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
    function Rate: Double;
    property FrameNumber: UInt64 read FFrame;
    property FieldPhase: UInt64 read FPhase;
  end;

implementation

uses
  System.Classes, System.Math;

const
  CpuClock = 486000000;

constructor TGameCubeVideo.Create;
begin
  inherited Create;
  UpdateTiming;
end;

procedure TGameCubeVideo.Reset(IsPAL: Boolean; FirmwareBoot: Boolean);
begin
  FillChar(FRegs, SizeOf(FRegs), 0);
  FFrame := 0;
  FPhase := 0;
  FSecondField := False;
  FPal := IsPAL;
  if FirmwareBoot then
  begin
    UpdateTiming;
    Exit;
  end;
  FRegs[1] := $0001;
  FRegs[3] := 429;
  FRegs[24] := $1000 or 263;
  if IsPAL then
  begin
    FRegs[1] := $0101;
    FRegs[3] := 432;
    FRegs[24] := $1000 or 313;
  end;
  FRegs[25] := FRegs[3] + 1;
  FRegs[26] := $1001;
  FRegs[27] := 1;
  FRegs[36] := $2828;
  UpdateTiming;
end;

function TGameCubeVideo.Rate: Double;
begin
  Result := (2.0 * CpuClock) / FPairClocks;
end;

function TGameCubeVideo.LegacyFieldClocks: Cardinal;
begin
  var PAL := FPal;
  if FRegs[1] and 1 <> 0 then
    PAL := (FRegs[1] and $0300) = $0100;
  if PAL then
    Result := CpuClock div 50
  else
    Result := CpuClock div 60000 * 1001;
end;

procedure TGameCubeVideo.UpdateTiming;
begin
  FSampleClocks := 36 shr (FRegs[54] and 1);
  var Width := Integer(FRegs[3] and $3FF);
  // Before boot, the VI is disabled and the guest has not configured the sample count.
  if (Width = 0) and (FRegs[1] and 1 = 0) then
    if FPal then
      Width := 432
    else
      Width := 429;
  FHalfLineClocks := Cardinal(Max(1, Width)) * FSampleClocks;
  var Active := 3 * (FRegs[0] and $F) + 2 * (FRegs[0] shr 4 and $3FF);
  for var Field := 0 to 1 do
  begin
    var HalfLines := Active + (FRegs[6 + Field * 2] and $3FF) + (FRegs[7 + Field * 2] and $3FF);
    if HalfLines = 0 then
    begin
      // The boot environment supplies a TV standard before the game programs the VI timings.
      if LegacyFieldClocks = CpuClock div 50 then
        HalfLines := 625
      else
        HalfLines := 525;
    end;
    FFieldClocks[Field] := Cardinal(HalfLines) * FHalfLineClocks;
  end;
  FPairClocks := FFieldClocks[0] + FFieldClocks[1];
  for var Index := 0 to 3 do
    UpdateComparator(Index);
end;

procedure TGameCubeVideo.UpdateComparator(Index: Integer);
begin
  var Reg := 24 + 2 * Index;
  var Line := Integer(FRegs[Reg] and $7FF) - 1;
  var Sample := Integer(FRegs[Reg + 1] and $7FF) - 1;
  FCompareClocks[Index] := High(Cardinal);
  if (Line >= 0) and (Sample >= 0) and (Cardinal(Sample) * FSampleClocks < 2 * FHalfLineClocks) then
    FCompareClocks[Index] := Cardinal(Line) * 2 * FHalfLineClocks + Cardinal(Sample) * FSampleClocks;
end;

function TGameCubeVideo.BeamClocks: Cardinal;
begin
  Result := Cardinal(FPhase);
  if FSecondField then
    Inc(Result, FFieldClocks[0]);
end;

function TGameCubeVideo.HalfLineClocks: Cardinal;
begin
  Result := FHalfLineClocks;
end;

function TGameCubeVideo.ClocksToEvent: Cardinal;
begin
  if FRegs[1] and 1 = 0 then
    Exit(High(Cardinal));
  Result := FFieldClocks[Ord(FSecondField)] - Cardinal(FPhase);
  var Beam := BeamClocks;
  for var Comparator := 0 to 3 do
  begin
    var Trigger := FCompareClocks[Comparator];
    if (Trigger >= FPairClocks) or (FRegs[24 + Comparator * 2] and $8000 <> 0) then
      Continue;
    if Trigger < Beam then
      Inc(Trigger, FPairClocks);
    // Advance latches a comparator when the beam steps past its sample.
    Result := Min(Result, Trigger - Beam + 1);
  end;
end;

procedure TGameCubeVideo.Advance(Clocks: Cardinal);
begin
  if FRegs[1] and 1 = 0 then
    Exit;
  var Before := BeamClocks;
  var After := UInt64(Before) + Clocks;
  for var Comparator := 0 to 3 do
  begin
    var Trigger := FCompareClocks[Comparator];
    if Trigger >= FPairClocks then
      Continue;
    if Trigger < Before then
      Inc(Trigger, FPairClocks);
    if Trigger < After then
    begin
      var Reg := 24 + Comparator * 2;
      FRegs[Reg] := FRegs[Reg] or $8000;
    end;
  end;
  Inc(FPhase, Clocks);
  if FPhase >= FFieldClocks[Ord(FSecondField)] then
  begin
    // VCT and HCT traverse both fields while the frontend and SI advance every field.
    var PreviousField := Cardinal(Ord(FSecondField));
    var Passed: UInt64 := 0;
    if After >= FPairClocks then
    begin
      Passed := (After div FPairClocks) * 2;
      After := After mod FPairClocks;
    end;
    FSecondField := After >= FFieldClocks[0];
    if FSecondField then
      Dec(After, FFieldClocks[0]);
    Inc(FFrame, Passed + Cardinal(Ord(FSecondField)) - PreviousField);
    FPhase := After;
  end;
end;

function TGameCubeVideo.ReadReg(Offset: Cardinal): Word;
begin
  case Offset of
    $2C:
      Result := Word((BeamClocks div (2 * FHalfLineClocks) + 1) and $7FF);
    $2E:
      Result := Word((BeamClocks mod (2 * FHalfLineClocks)) div FSampleClocks + 1);
  else
    Result := FRegs[Offset shr 1];
  end;
end;

procedure TGameCubeVideo.WriteReg(Offset: Cardinal; Value: Word);
begin
  if Offset in [$2C, $2E] then
    Exit;
  if Offset = 2 then
  begin
    if Value and 2 <> 0 then
    begin
      FPhase := 0;
      FSecondField := False;
      for var Comparator := 0 to 3 do
        FRegs[24 + Comparator * 2] := 0;
    end;
    Value := Value and not Word(2);
  end;
  FRegs[Offset shr 1] := Value;
  case Offset of
    0, 2, 6, $0C, $0E, $10, $12, $6C:
      begin
        UpdateTiming;
        var Period := FFieldClocks[Ord(FSecondField)];
        if FPhase >= Period then
          FPhase := FPhase mod Period;
      end;
    $30..$3F:
      UpdateComparator((Offset - $30) shr 2);
  end;
end;

function TGameCubeVideo.InterruptPending: Boolean;
begin
  for var Comparator := 0 to 3 do
    if FRegs[24 + Comparator * 2] and $9000 = $9000 then
      Exit(True);
  Result := False;
end;

function TGameCubeVideo.BufferAddress(Index: Integer): Cardinal;
begin
  Result := (Cardinal(FRegs[Index] and $FF) shl 16) or FRegs[Index + 1];
  if FRegs[14] and $1000 <> 0 then
    Result := Result shl 5;
end;

function YuvChannel(Value: Integer): Cardinal; inline;
begin
  if Cardinal(Value) <= $FFFF then
    Exit(Cardinal(Value) shr 8);
  Result := Cardinal(Ord(Value > 0)) * 255;
end;

procedure YuvChroma(U, V: Integer; out Red, Green, Blue: Integer); inline;
begin
  U := U - 128;
  V := V - 128;
  Red := 409 * V;
  Green := -100 * U - 208 * V;
  Blue := 516 * U;
end;

function YuvToColor(Y: Byte; Red, Green, Blue: Integer): TAlphaColor; inline;
begin
  var Luma := (Integer(Y) - 16) * 298 + 128;
  Result := $FF000000 or (YuvChannel(Luma + Red) shl 16) or
    (YuvChannel(Luma + Green) shl 8) or YuvChannel(Luma + Blue);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
const
  LumaFactors: array[0..7] of SmallInt = (298, 0, 298, 0, 298, 0, 298, 0);
  RedFactors: array[0..7] of SmallInt = (0, 409, 0, 409, 0, 409, 0, 409);
  GreenFactors: array[0..7] of SmallInt = (-100, -208, -100, -208, -100, -208, -100, -208);
  BlueFactors: array[0..7] of SmallInt = (516, 0, 516, 0, 516, 0, 516, 0);
  // These offsets fold in the Y and UV zero points and the scalar rounding bias.
  LumaOffset = 128 - 16 * 298;
  RedOffset = LumaOffset - 128 * 409;
  GreenOffset = LumaOffset + 128 * (100 + 208);
  BlueOffset = LumaOffset - 128 * 516;
  RedBias: array[0..3] of Integer = (RedOffset, RedOffset, RedOffset, RedOffset);
  GreenBias: array[0..3] of Integer = (GreenOffset, GreenOffset, GreenOffset, GreenOffset);
  BlueBias: array[0..3] of Integer = (BlueOffset, BlueOffset, BlueOffset, BlueOffset);

procedure ConvertYuyvBlocks(Source, Target: Pointer; BlockCount: Integer);
asm
        .       NOFRAME

@@NextBlock:
  // Expand two YUYV pairs. Duplicate each pair's U and V for its two pixels.
        pxor    xmm0, xmm0
        movq    xmm2, qword ptr[rcx]
        punpcklbw xmm2, xmm0
        movdqu  xmm1, [rip + LumaFactors]
        pmaddwd xmm1, xmm2
        pshuflw xmm2, xmm2, $DD
        pshufhw xmm2, xmm2, $DD
        movdqu  xmm3, [rip + RedFactors]
        pmaddwd xmm3, xmm2
        paddd   xmm3, xmm1
        movdqu  xmm0, [rip + RedBias]
        paddd   xmm3, xmm0
        psrad   xmm3, 8
        packssdw xmm3, xmm3
        packuswb xmm3, xmm3
        movdqu  xmm4, [rip + GreenFactors]
        pmaddwd xmm4, xmm2
        paddd   xmm4, xmm1
        movdqu  xmm0, [rip + GreenBias]
        paddd   xmm4, xmm0
        psrad   xmm4, 8
        packssdw xmm4, xmm4
        packuswb xmm4, xmm4
        movdqu  xmm5, [rip + BlueFactors]
        pmaddwd xmm5, xmm2
        paddd   xmm5, xmm1
        movdqu  xmm0, [rip + BlueBias]
        paddd   xmm5, xmm0
        psrad   xmm5, 8
        packssdw xmm5, xmm5
        packuswb xmm5, xmm5
  // TAlphaColor is $AARRGGBB, so its little-endian bytes are BGRA.
        pcmpeqb xmm0, xmm0
        punpcklbw xmm5, xmm4
        punpcklbw xmm3, xmm0
        punpcklwd xmm5, xmm3
        movdqu  [rdx], xmm5
        add     rcx, 8
        add     rdx, 16
        dec     r8d
        jnz     @@NextBlock
end;
{$ENDIF}

function TGameCubeVideo.DescribeScanout(MemorySize: NativeInt; out Layout: TGameCubeScanout): Boolean;
begin
  Result := False;
  Layout := Default(TGameCubeScanout);
  if FRegs[1] and $0001 = 0 then
    Exit;
  var XOffset := Integer(FRegs[14] shr 8 and 15);
  var Words := Integer(FRegs[36] shr 8 and $7F);
  var Stride := Integer(FRegs[36] and $FF) * 32;
  var ActiveLines := Integer(FRegs[0] shr 4 and $3FF);
  var RowWidth := Words * 16;
  var Top := BufferAddress(14);
  var Bottom := BufferAddress(18);
  if (Top = 0) or (RowWidth <= XOffset) or (RowWidth > 720) or
    (Stride < RowWidth * 2) or (ActiveLines = 0) or (ActiveLines > 576) then
    Exit;
  var DoubleField := (FRegs[1] and $0004 = 0) and (FRegs[0] and 15 < 10) and (Top <> Bottom);
  // PRB locates the first active line of each field inside the interlaced frame.
  if DoubleField and (FRegs[9] and $3FF < FRegs[7] and $3FF) then
  begin
    var Address := Top;
    Top := Bottom;
    Bottom := Address;
  end;
  if (MemorySize <= 0) or
    (UInt64(Top) + UInt64(ActiveLines - 1) * Cardinal(Stride) + Cardinal(RowWidth * 2) > UInt64(MemorySize)) or
    (DoubleField and (UInt64(Bottom) + UInt64(ActiveLines - 1) * Cardinal(Stride) +
    Cardinal(RowWidth * 2) > UInt64(MemorySize))) then
    Exit;
  Layout.Top := Top;
  Layout.Bottom := Bottom;
  Layout.Stride := Stride;
  Layout.XOffset := XOffset;
  Layout.Width := RowWidth - XOffset;
  Layout.Height := ActiveLines shl Ord(DoubleField);
  Layout.Interlaced := DoubleField;
  Result := True;
end;

function TGameCubeScanout.RowAddress(Y: Integer): Integer;
begin
  if Interlaced and Odd(Y) then
    Result := Integer(Bottom) + (Y shr 1) * Stride
  else
    Result := Integer(Top) + (Y shr Ord(Interlaced)) * Stride;
end;

class function TGameCubeXFBFrame.Capture(const Memory: TGameCubeRAM; const Layout: TGameCubeScanout): TGameCubeXFBFrame;
begin
  var AlignedOffset := (Layout.XOffset and not 1) * 2;
  Result.FLayout := Layout;
  Result.FLayout.Top := 0;
  Result.FLayout.Bottom := 0;
  Result.FLayout.Interlaced := False;
  Result.FLayout.XOffset := Layout.XOffset and 1;
  var PackedStride := (Layout.Width + Result.FLayout.XOffset) * 2;
  Result.FLayout.Stride := PackedStride;
  SetLength(Result.FYUYV, PackedStride * Layout.Height);
  for var Y := 0 to Layout.Height - 1 do
    Move(Memory.Data[Layout.RowAddress(Y) + AlignedOffset], Result.FYUYV[Y * PackedStride], PackedStride);
end;

function TGameCubeXFBFrame.IsEmpty: Boolean;
begin
  Result := Length(FYUYV) = 0;
end;

function TGameCubeXFBFrame.DecodePixels: TArray<TAlphaColor>;
begin
  Result := nil;
  if not IsEmpty then
    TGameCubeVideo.DecodeScanout(FYUYV, FLayout, Result);
end;

function TGameCubeXFBFrame.SameImage(const Other: TGameCubeXFBFrame): Boolean;
begin
  Result := (FLayout.Width = Other.FLayout.Width) and (FLayout.Height = Other.FLayout.Height) and
    (FLayout.XOffset = Other.FLayout.XOffset) and (Length(FYUYV) = Length(Other.FYUYV)) and
    CompareMem(Pointer(FYUYV), Pointer(Other.FYUYV), Length(FYUYV));
end;

procedure TGameCubeFrameRate.Reset;
begin
  Self := Default(TGameCubeFrameRate);
end;

function TGameCubeFrameRate.Update(const Frame: TEmulatorFrame; const XFB: TGameCubeXFBFrame; TimeStamp, Frequency: Int64): Double;
begin
  if XFB.IsEmpty and (Length(Frame.Pixels) = 0) then
    Exit(FRate.Sample(False, TimeStamp, Frequency));

  var Changed := (Frame.Width <> FWidth) or (Frame.Height <> FHeight);
  if not Changed then
  begin
    if not XFB.IsEmpty and not FPreviousXFB.IsEmpty then
      Changed := not XFB.SameImage(FPreviousXFB)
    else
    begin
      var Current := Frame.Pixels;
      var Previous := FPreviousPixels;
      // The direct display already supplies packed rows for presentation fallback.
      // Decode them for comparison only when switching presentation paths.
      if not XFB.IsEmpty then
        Current := XFB.DecodePixels;
      if not FPreviousXFB.IsEmpty then
        Previous := FPreviousXFB.DecodePixels;
      Changed := (Length(Current) <> Length(Previous)) or not CompareMem(Pointer(Current),
          Pointer(Previous), NativeInt(Length(Current)) * SizeOf(TAlphaColor));
    end;
  end;
  FWidth := Frame.Width;
  FHeight := Frame.Height;
  FPreviousPixels := Frame.Pixels;
  FPreviousXFB := XFB;
  Result := FRate.Sample(Changed, TimeStamp, Frequency);
end;

function TGameCubeVideo.Scanout(const Memory: TGameCubeRAM; out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
var
  Layout: TGameCubeScanout;
begin
  Result := DescribeScanout(Memory.Size, Layout);
  Width := Layout.Width;
  Height := Layout.Height;
  if Result then
    DecodeScanout(Memory, Layout, Pixels)
  else
    Pixels := nil;
end;

class procedure TGameCubeVideo.DecodeScanout(const Memory: TGameCubeRAM; const Layout: TGameCubeScanout; out Pixels: TArray<TAlphaColor>);
var
  Output: ^TAlphaColor;
  Red, Green, Blue: Integer;
begin
  SetLength(Pixels, Layout.Width * Layout.Height);
  Output := @Pixels[0];
  for var Y := 0 to Layout.Height - 1 do
  begin
    var Pair := Layout.RowAddress(Y) + (Layout.XOffset and not 1) * 2;
    if Odd(Layout.XOffset) then
    begin
      YuvChroma(Memory.Data[Pair + 1], Memory.Data[Pair + 3], Red, Green, Blue);
      Output^ := YuvToColor(Memory.Data[Pair + 2], Red, Green, Blue);
      Inc(Output);
      Inc(Pair, 4);
    end;
    var Pairs := Layout.Width div 2;
    {$IF Defined(CPUX64) and Defined(MSWINDOWS)}
    var Blocks := Pairs div 2;
    if Blocks <> 0 then
    begin
      ConvertYuyvBlocks(@Memory.Data[Pair], Output, Blocks);
      Inc(Output, Blocks * 4);
      Inc(Pair, Blocks * 8);
      Pairs := Pairs and 1;
    end;
    {$ENDIF}
    // Both samples in each YUYV pair share the same chroma values.
    for var Index := 1 to Pairs do
    begin
      YuvChroma(Memory.Data[Pair + 1], Memory.Data[Pair + 3], Red, Green, Blue);
      Output^ := YuvToColor(Memory.Data[Pair], Red, Green, Blue);
      Inc(Output);
      Output^ := YuvToColor(Memory.Data[Pair + 2], Red, Green, Blue);
      Inc(Output);
      Inc(Pair, 4);
    end;
  end;
end;

procedure TGameCubeVideo.SerializeState(State: TStateArchive);
begin
  State.Field(FRegs, SizeOf(FRegs));
  State.Field(FFrame, SizeOf(FFrame));
  var Legacy := (State.Version > 0) and (State.Version < 7);
  var Phase := FPhase;
  if not State.Loading and Legacy then
    Phase := UInt64(BeamClocks) * LegacyFieldClocks div FPairClocks;
  State.Field(Phase, SizeOf(Phase));
  State.Field(FPal, SizeOf(FPal));
  if not Legacy then
  begin
    var Field := Byte(Ord(FSecondField));
    State.Field(Field, SizeOf(Field));
    if Field > 1 then
      raise EReadError.Create('Invalid GameCube video snapshot field.');
    FSecondField := Field <> 0;
  end;
  if State.Loading then
  begin
    UpdateTiming;
    if Legacy then
    begin
      // Older versions scanned both fields within one fixed 50/59.94 Hz interval.
      if Phase >= CpuClock div 50 then
        raise EReadError.Create('Invalid GameCube video snapshot state.');
      var OldPeriod := LegacyFieldClocks;
      Phase := (Phase mod OldPeriod) * FPairClocks div OldPeriod;
      FSecondField := Phase >= FFieldClocks[0];
      if FSecondField then
        Dec(Phase, FFieldClocks[0]);
    end;
    if Phase >= FFieldClocks[Ord(FSecondField)] then
      raise EReadError.Create('Invalid GameCube video snapshot state.');
    FPhase := Phase;
  end;
end;

end.

