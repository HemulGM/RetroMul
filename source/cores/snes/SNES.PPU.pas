unit SNES.PPU;

interface

{$IF Defined(ANDROID) or Defined(IOS)}
  {$DEFINE SNES_PARALLEL_WORKERS}
{$ENDIF}

uses
  System.SysUtils, System.Classes, System.SyncObjs, System.UITypes,
  Core.Snapshots;

type
  TSnesVRAM = array[0..65535] of Byte;

  TSnesPPUState = packed record
    VRAM: TSnesVRAM;
    CGRAM: array[0..511] of Byte;
    OAM: array[0..543] of Byte;
    Regs: array[0..$33] of Byte;
    ScrollX, ScrollY: array[0..3] of Word;
    Matrix: array[0..5] of SmallInt;
    M7ScrollX, M7ScrollY: SmallInt;
    VRAMAddress, VRAMBuffer, OAMAddress, OAMReload: Word;
    CGAddress: Word;
    ScrollLatch, HScrollLatch, M7Latch, OAMLatch, CGLatch: Byte;
    FixedColor: Word;
    HLatch, VLatch: Word;
    HToggle, VToggle: Boolean;
    Status: Byte;
    OddField: Boolean;
    PPU1Bus, PPU2Bus: Byte;
    Latched: Boolean;
    InternalCGAddress: Word;
  end;

  TSnesSpritePixels = packed record
    Color, Palette, Priority: array[0..255] of Byte;
  end;

  TSnesPPURenderState = packed record
    Timed, FrameHires, FrameInterlace: Boolean;
    DrawX, Line, EvalDot, FetchDot, EvalIndex, TimeIndex: Integer;
    SpriteCount, TileCount, FetchIndex, FetchColumn: Integer;
    SpriteIndexes: array[0..31] of Byte;
    SpriteX, SpriteY, SpriteWidth, SpriteHeight: Integer;
    SpriteTile, SpriteFlags: Byte;
    MosaicLine, MosaicCounter: Integer;
    Current, Next: TSnesSpritePixels;
  end;

  // Derived only for the current render span: never serialized or retained across
  // register/VRAM writes, snapshot loads, or direct diagnostic state changes.
  TSnesBackgroundContext = record
    Layer, Mode, BPP, Mosaic, Y, HScroll, VScroll: Integer;
    SizeShift, WidthShift, Base, PalBase, LowPriority, HighPriority: Integer;
    OriginX, OriginY: Integer;
    MosaicEnabled, Hires: Boolean;
    CachedX, CachedY: Integer;
    CachedEntry: Word;
    CachedPixels: UInt64;
  end;

  TSnesBackgroundRow = array[0..255] of Cardinal;

  {$IFDEF SNES_PARALLEL_WORKERS}
  TSnesPPU = class;

  TSnesRenderJob = record
    Y, FirstX, LastX: Integer;
    Odd: Boolean;
    Render: TSnesPPURenderState;
    // VRAM is shared between jobs in a batch. Capture the other registers
    // and memories at each span, since HDMA can change them every scanline.
    Registers: array[0..SizeOf(TSnesPPUState) - SizeOf(TSnesVRAM) - 1] of Byte;
  end;

  TSnesRenderWorker = class(TThread)
  private
    FRenderer: TSnesPPU;
    FReady, FDone: TEvent;
    FInitialize: TProc;
    FJobs: array[0..1, 0..7] of TSnesRenderJob;
    FPending: Integer;
    FBack, FFront, FCount: Integer;
    FFailed, FRunning, FVRAMDirty: Boolean;
    procedure WaitForBatch;
    procedure SubmitBatch;
  protected
    procedure Execute; override;
  public
    constructor Create(const Pixels: TArray<TAlphaColor>; const Initialize: TProc = nil);
    destructor Destroy; override;
    procedure Queue(const PPU: TSnesPPU; Y, FirstX, LastX: Integer; Odd: Boolean);
    procedure InvalidateVRAM;
    procedure Flush(var CGAddress: Word);
  end;
  {$ENDIF}

  TSnesPPU = class
  private
    FFrame: TArray<TAlphaColor>;
    FRender: TSnesPPURenderState;
    FFastRendering: Boolean;
    {$IFDEF SNES_PARALLEL_WORKERS}
    FWorker: TSnesRenderWorker;
    FWorkerEnabled, FWorkerChecked: Boolean;
    procedure FlushRender;
    {$ENDIF}
    function VRAMIndex: Integer;
    procedure IncrementVRAM;
    function OAMIndex: Integer;
    function AccessOAM(H, V: Integer): Integer;
    function CanAccessVRAM(V: Integer): Boolean;
    function CanAccessCGRAM(H, V: Integer): Boolean;
    procedure UpdateVRAMBuffer(V: Integer);
    procedure FetchSpritePosition(Index: Integer);
    procedure EvaluateSprite(V: Integer); inline;
    procedure UpdateSprites(H, V: Integer; Odd: Boolean);
    procedure FetchSpriteTile(V: Integer; Odd: Boolean);
    procedure RenderSpan(Y, FirstX, LastX: Integer; Odd: Boolean);
    procedure UpdateOutputMode;
    procedure UpdateMosaic(V: Integer);
    function TilePixel(Base, Tile, BPP, X, Y: Integer): Integer; inline;
    function TileRow(Base, Tile, BPP, Y: Integer): UInt64;
    function MapEntry(Layer, Column, Row: Integer): Word; inline;
    function OffsetEntry(Column: Integer; Vertical: Boolean): Word;
    function Palette(Index: Integer): Word; inline;
    procedure PrepareBackground(Layer, Y: Integer; out Context: TSnesBackgroundContext);
    procedure PrepareBackgroundRow(const Context: TSnesBackgroundContext; FirstX, LastX: Integer; DirectColor: Boolean; var Pixels: TSnesBackgroundRow);
    procedure PrepareMode7Row(const Context: TSnesBackgroundContext; FirstX, LastX: Integer; var Pixels: TSnesBackgroundRow);
    function Background(var Context: TSnesBackgroundContext; X: Integer; out Priority: Integer): Integer;
    function Window(Layer, X: Integer): Boolean;
  public
    State: TSnesPPUState;
    constructor Create;
    {$IFDEF SNES_PARALLEL_WORKERS}
    destructor Destroy; override;
    procedure StartParallelRender;
    procedure FinishParallelRender;
    {$ENDIF}
    procedure Reset;
    procedure Write(Address: Word; Value: Byte; V: Integer = 0; H: Integer = 0);
    function Read(Address: Word; OpenBus: Byte; H, V: Integer; PAL, Odd: Boolean; LatchEnabled: Boolean = True): Byte;
    procedure LatchCounters(H, V: Integer);
    procedure RenderLine(Y: Integer; Odd: Boolean = False);
    procedure RenderUntil(H, V: Integer; Odd: Boolean);
    procedure EndScanline(V: Integer; Odd: Boolean);
    procedure BeginFrame;
    function Width: Integer;
    function Height: Integer;
    function OutputHeight: Integer;
    procedure SerializeState(Archive: TStateArchive);
    property Pixels: TArray<TAlphaColor> read FFrame;
    property FastRendering: Boolean read FFastRendering write FFastRendering;
  end;

implementation

uses
  System.Math
  {$IFDEF ANDROID}, Core.PerformanceHints{$ENDIF};

var
  Brightness: array[0..15, 0..31] of Byte;
  DisplayColors: array[0..15, 0..$7FFF] of TAlphaColor;
  PlanePixels: array[0..255] of UInt64;

procedure InitBrightness;
begin
  for var Value := 0 to 255 do
    for var X := 0 to 7 do
      PlanePixels[Value] := PlanePixels[Value] or
        (UInt64((Value shr (7 - X)) and 1) shl (X * 8));
  for var B := 0 to 15 do
    for var C := 0 to 31 do
      Brightness[B, C] := C * 255 * B div (31 * 15);
  // Shared immutable 2 MiB lookup, using exactly the same channel rounding.
  for var B := 0 to 15 do
    for var Value := 0 to $7FFF do
      DisplayColors[B, Value] := $FF000000 or
        (Cardinal(Brightness[B, Value and 31]) shl 16) or
        (Cardinal(Brightness[B, (Value shr 5) and 31]) shl 8) or
        Cardinal(Brightness[B, (Value shr 10) and 31]);
end;

constructor TSnesPPU.Create;
begin
  inherited Create;
  SetLength(FFrame, 512 * 478);
  Reset;
end;

{$IFDEF SNES_PARALLEL_WORKERS}
constructor TSnesRenderWorker.Create(const Pixels: TArray<TAlphaColor>; const Initialize: TProc);
begin
  inherited Create(False);
  FRenderer := TSnesPPU.Create;
  FRenderer.FFrame := Pixels;
  FRenderer.FFastRendering := True;
  FInitialize := Initialize;
  FReady := TEvent.Create(nil, False, False, '');
  FDone := TEvent.Create(nil, False, False, '');
  FVRAMDirty := True;
end;

destructor TSnesRenderWorker.Destroy;
begin
  Terminate;
  if Assigned(FReady) then
    FReady.SetEvent;
  inherited;
  FDone.Free;
  FReady.Free;
  FRenderer.Free;
end;

procedure TSnesRenderWorker.Execute;
begin
  if Assigned(FInitialize) then
  begin
    FInitialize;
    FInitialize := nil;
  end;
  while not Terminated do
  begin
    FReady.WaitFor(INFINITE);
    if Terminated then
      Exit;
    try
      for var I := 0 to FCount - 1 do
      begin
        var Job: ^TSnesRenderJob := @FJobs[FFront, I];
        Move(Job.Registers[0], FRenderer.State.CGRAM[0], SizeOf(Job.Registers));
        FRenderer.FRender := Job.Render;
        FRenderer.RenderSpan(Job.Y, Job.FirstX, Job.LastX, Job.Odd);
      end;
    except
      FFailed := True;
    end;
    FDone.SetEvent;
  end;
end;

procedure TSnesRenderWorker.WaitForBatch;
begin
  if FRunning then
  begin
    FDone.WaitFor(INFINITE);
    FRunning := False;
    if FFailed then
      raise EInvalidOperation.Create('SNES render worker failed');
  end;
end;

procedure TSnesRenderWorker.SubmitBatch;
begin
  WaitForBatch;
  FFront := FBack;
  FBack := 1 - FBack;
  FCount := FPending;
  FPending := 0;
  FRunning := True;
  FReady.SetEvent;
end;

procedure TSnesRenderWorker.Queue(const PPU: TSnesPPU; Y, FirstX, LastX: Integer; Odd: Boolean);
begin
  if FVRAMDirty then
  begin
    FRenderer.State.VRAM := PPU.State.VRAM;
    FVRAMDirty := False;
  end;
  var Job: ^TSnesRenderJob := @FJobs[FBack, FPending];
  Job.Y := Y;
  Job.FirstX := FirstX;
  Job.LastX := LastX;
  Job.Odd := Odd;
  Job.Render := PPU.FRender;
  Move(PPU.State.CGRAM[0], Job.Registers[0], SizeOf(Job.Registers));
  Inc(FPending);
  if FPending = Length(FJobs[FBack]) then
    SubmitBatch;
end;

procedure TSnesRenderWorker.InvalidateVRAM;
begin
  FVRAMDirty := True;
end;

procedure TSnesRenderWorker.Flush(var CGAddress: Word);
begin
  var HadJobs := FRunning or (FPending > 0);
  if FPending > 0 then
    SubmitBatch;
  WaitForBatch;
  if HadJobs then
    CGAddress := FRenderer.State.InternalCGAddress;
end;

destructor TSnesPPU.Destroy;
begin
  FWorker.Free;
  inherited;
end;

procedure TSnesPPU.StartParallelRender;
begin
  if not FFastRendering then
    Exit;
  if not FWorkerChecked then
  begin
    FWorkerChecked := True;
    {$IFDEF ANDROID}
    var Primary: Integer;
    var Helpers: TEmulationCpuMask;
    if TEmulationPerformanceHints.TryGetParallelCpuAffinity(Primary, Helpers) then
      FWorker := TSnesRenderWorker.Create(FFrame,
        procedure
        begin
          TEmulationPerformanceHints.ApplyCurrentThreadMask(Helpers);
        end);
    {$ELSE}
    FWorker := TSnesRenderWorker.Create(FFrame);
    {$ENDIF}
  end;
  FWorkerEnabled := Assigned(FWorker);
  if FWorkerEnabled then
    FWorker.InvalidateVRAM;
end;

procedure TSnesPPU.FlushRender;
begin
  if FWorkerEnabled then
  begin
    // State is packed. Pass an aligned local to the worker.
    var CGAddress := State.InternalCGAddress;
    FWorker.Flush(CGAddress);
    State.InternalCGAddress := CGAddress;
  end;
end;

procedure TSnesPPU.FinishParallelRender;
begin
  try
    FlushRender;
  finally
    FWorkerEnabled := False;
  end;
end;
{$ENDIF}

procedure TSnesPPU.Reset;
begin
  State := Default(TSnesPPUState);
  FRender := Default(TSnesPPURenderState);
  FRender.FetchIndex := -1;
  FRender.MosaicLine := -1;
  State.Regs[0] := $80;
  for var i := 0 to High(FFrame) do
    FFrame[i] := $FF000000;
end;

function TSnesPPU.Width: Integer;
begin
  if (State.Regs[5] and 7 in [5, 6]) or ((State.Regs[$33] and 8) <> 0) or
    (FRender.Timed and FRender.FrameHires) then
    Result := 512
  else
    Result := 256;
end;

function TSnesPPU.Height: Integer;
begin
  if (State.Regs[$33] and 4) <> 0 then
    Result := 239
  else
    Result := 224;
end;

function TSnesPPU.OutputHeight: Integer;
begin
  Result := Height;
  if ((State.Regs[$33] and 1) <> 0) or (FRender.Timed and FRender.FrameInterlace) then
    Result := Result * 2;
end;

function TSnesPPU.VRAMIndex: Integer;
begin
  var A := State.VRAMAddress;
  case (State.Regs[$15] shr 2) and 3 of
    1:
      A := (A and $FF00) or ((A and $1F) shl 3) or ((A shr 5) and 7);
    2:
      A := (A and $FE00) or ((A and $3F) shl 3) or ((A shr 6) and 7);
    3:
      A := (A and $FC00) or ((A and $7F) shl 3) or ((A shr 7) and 7);
  end;
  Result := (A shl 1) and $FFFF;
end;

procedure TSnesPPU.IncrementVRAM;
const
  Increments: array[0..3] of Integer = (1, 32, 128, 128);
begin
  State.VRAMAddress := Word(State.VRAMAddress + Increments[State.Regs[$15] and 3]);
end;

function TSnesPPU.OAMIndex: Integer;
begin
  Result := State.OAMAddress and $3FF;
  if Result >= 512 then
    Result := 512 + (Result and 31);
end;

procedure TSnesPPU.Write(Address: Word; Value: Byte; V, H: Integer);
begin
  if H > 0 then
    RenderUntil(H, V, State.OddField);
  var R := Address and $FF;
  if R > $33 then
    Exit;

  var OldMosaic := State.Regs[6] and 15;
  if R = $06 then
    UpdateMosaic(V);
  State.Regs[R] := Value;
  case R of
    $06:
      if (OldMosaic = 0) and ((Value and 15) <> 0) then
        FRender.MosaicCounter := (Value shr 4) + 2;
    $02, $03:
      begin
        State.OAMReload := ((Word(State.Regs[3] and 1) shl 8) or State.Regs[2]) shl 1;
        State.OAMAddress := State.OAMReload;
      end;
    $04:
      begin
        var A := AccessOAM(H, V);
        if (A < 512) and ((A and 1) <> 0) then
        begin
          State.OAM[A - 1] := State.OAMLatch;
          State.OAM[A] := Value;
        end
        else if (A < 512) or ((A and 1) = 0) then
          State.OAMLatch := Value;
        if ((State.Regs[0] and $80) = 0) and (V < Height + 1) then
          A := $200 or ((A and $1F0) shr 4);
        if A >= 512 then
          State.OAM[$200 or (A and $1F)] := Value;
        State.OAMAddress := (Integer(State.OAMAddress) + 1) and $3FF;
      end;
    $0D..$14:
      begin
        var Layer := (R - $0D) div 2;
        if (R and 1) <> 0 then
        begin
          State.ScrollX[Layer] := ((Word(Value) shl 8) or (State.ScrollLatch and $F8) or (State.HScrollLatch and 7)) and $3FF;
          State.HScrollLatch := Value;
        end
        else
          State.ScrollY[Layer] := ((Word(Value) shl 8) or State.ScrollLatch) and $3FF;
        State.ScrollLatch := Value;
        if R <= $0E then
        begin
          if R = $0D then
            State.M7ScrollX := SmallInt((Word(Value) shl 8) or State.M7Latch)
          else
            State.M7ScrollY := SmallInt((Word(Value) shl 8) or State.M7Latch);
          State.M7Latch := Value;
        end;
      end;
    $16, $17:
      begin
        State.VRAMAddress := State.Regs[$16] or (Word(State.Regs[$17]) shl 8);
        UpdateVRAMBuffer(V);
      end;
    $18, $19:
      begin
        if CanAccessVRAM(V) then
        begin
          {$IFDEF SNES_PARALLEL_WORKERS}
          if FWorkerEnabled then
          begin
            FlushRender;
            FWorker.InvalidateVRAM;
          end;
          {$ENDIF}
          State.VRAM[(VRAMIndex + R - $18) and $FFFF] := Value;
        end;
        if ((R = $19) = ((State.Regs[$15] and $80) <> 0)) then
          IncrementVRAM;
      end;
    $1B..$1E:
      begin
        State.Matrix[R - $1B] := SmallInt((Word(Value) shl 8) or State.M7Latch);
        State.M7Latch := Value;
      end;
    $1F, $20:
      begin
        State.Matrix[R - $1B] := SmallInt((Word(Value) shl 8) or State.M7Latch);
        State.M7Latch := Value;
      end;
    $21:
      State.CGAddress := Word(Value) shl 1;
    $22:
      begin
        if (State.CGAddress and 1) = 0 then
          State.CGLatch := Value
        else
        begin
          var A := State.CGAddress and $1FE;
          if not CanAccessCGRAM(H, V) then
          begin
            {$IFDEF SNES_PARALLEL_WORKERS}
            FlushRender;
            {$ENDIF}
            A := State.InternalCGAddress shl 1;
          end;
          State.CGRAM[A] := State.CGLatch;
          State.CGRAM[A + 1] := Value and $7F;
        end;
        State.CGAddress := (State.CGAddress + 1) and $1FF;
      end;
    $32:
      begin
        if (Value and $20) <> 0 then
          State.FixedColor := (State.FixedColor and $7FE0) or (Value and 31);
        if (Value and $40) <> 0 then
          State.FixedColor := (State.FixedColor and $7C1F) or ((Value and 31) shl 5);
        if (Value and $80) <> 0 then
          State.FixedColor := (State.FixedColor and $03FF) or ((Value and 31) shl 10);
      end;
  end;
  if (R = $05) or (R = $33) then
    UpdateOutputMode;
end;

function TSnesPPU.CanAccessVRAM(V: Integer): Boolean;
begin
  Result := ((State.Regs[0] and $80) <> 0) or (V >= Height + 1);
end;

function TSnesPPU.CanAccessCGRAM(H, V: Integer): Boolean;
begin
  Result := CanAccessVRAM(V) or (V = 0) or (H < 88) or (H >= 1096);
end;

procedure TSnesPPU.UpdateVRAMBuffer(V: Integer);
begin
  if CanAccessVRAM(V) then
  begin
    var A := VRAMIndex;
    State.VRAMBuffer := State.VRAM[A] or (Word(State.VRAM[(A + 1) and $FFFF]) shl 8);
  end
  else
    State.VRAMBuffer := 0;
end;

function TSnesPPU.AccessOAM(H, V: Integer): Integer;
begin
  if CanAccessVRAM(V) then
    Exit(OAMIndex);

  // Like Mesen, use the evaluation/fetch sprite index during active display.
  if H <= 1020 then
    Result := FRender.EvalIndex shl 2
  else
    Result := FRender.TimeIndex shl 2;
end;

procedure TSnesPPU.FetchSpritePosition(Index: Integer);
const
  Widths: array[0..15] of Integer = (8, 8, 8, 16, 16, 32, 16, 16, 16, 32, 64, 32, 64, 64, 32, 32);
  Heights: array[0..15] of Integer = (8, 8, 8, 16, 16, 32, 32, 32, 16, 32, 64, 32, 64, 64, 64, 32);
begin
  var High := State.OAM[512 + Index div 4] shr ((Index and 3) * 2);
  var Mode := (State.Regs[1] shr 5) or ((High and 2) shl 2);
  FRender.SpriteX := State.OAM[Index * 4] or ((High and 1) shl 8);
  if FRender.SpriteX >= 256 then
    Dec(FRender.SpriteX, 512);
  FRender.SpriteY := State.OAM[Index * 4 + 1];
  FRender.SpriteWidth := Widths[Mode];
  FRender.SpriteHeight := Heights[Mode];
end;

procedure TSnesPPU.FetchSpriteTile(V: Integer; Odd: Boolean);
begin
  Inc(FRender.TileCount);
  if FRender.TileCount > 34 then
  begin
    State.Status := State.Status or $80;
    Exit;
  end;

  var Row := (V - FRender.SpriteY) and $FF;
  if (State.Regs[$33] and 2) <> 0 then
    Row := Row * 2 + Ord(Odd);
  var Flags := FRender.SpriteFlags;
  if (Flags and $80) <> 0 then
    if Row < FRender.SpriteWidth then
      Row := FRender.SpriteWidth - 1 - Row
    else
      Row := FRender.SpriteWidth * 3 - 1 - Row;
  var Base := (State.Regs[1] and 7) shl 14;
  if (Flags and 1) <> 0 then
    Inc(Base, (((State.Regs[1] shr 3) and 3) + 1) shl 13);
  if FFastRendering and (FRender.FetchColumn >= 0) and
    (FRender.FetchColumn < FRender.SpriteWidth div 8) then
  begin
    var X0 := FRender.SpriteX + FRender.FetchColumn * 8;
    if (X0 <= -8) or (X0 >= 256) then
      Exit;
    var TileColumn := FRender.FetchColumn;
    var Shift := 0;
    var Step := 8;
    if (Flags and $40) <> 0 then
    begin
      TileColumn := (FRender.SpriteWidth div 8) - 1 - TileColumn;
      Shift := 56;
      Step := -8;
    end;
    var Tile := (((FRender.SpriteTile and $F0) + (Row div 8) * 16) and $F0) or
      ((FRender.SpriteTile + TileColumn) and 15);
    var Planes := TileRow(Base, Tile, 4, Row and 7);
    if Planes = 0 then
      Exit;
    var PaletteIndex := (Flags shr 1) and 7;
    var Priority := (Flags shr 4) and 3;
    var First := Max(0, -X0);
    Inc(Shift, Step * First);
    for var X := X0 + First to Min(X0 + 7, 255) do
    begin
      var Pixel := Byte(Planes shr Shift);
      Inc(Shift, Step);
      if Pixel <> 0 then
      begin
        FRender.Next.Color[X] := Pixel;
        FRender.Next.Palette[X] := PaletteIndex;
        FRender.Next.Priority[X] := Priority;
      end;
    end;
    Exit;
  end;
  for var Col := 0 to 7 do
  begin
    var X := FRender.SpriteX + FRender.FetchColumn * 8 + Col;
    if (X < 0) or (X > 255) then
      Continue;

    var PX := FRender.FetchColumn * 8 + Col;
    if (Flags and $40) <> 0 then
      PX := FRender.SpriteWidth - 1 - PX;
    var Tile := ((FRender.SpriteTile and $F0) + (Row div 8) * 16) and $F0;
    Tile := Tile or ((FRender.SpriteTile + PX div 8) and 15);
    var Pixel := TilePixel(Base, Tile, 4, PX and 7, Row and 7);
    if Pixel <> 0 then
    begin
      FRender.Next.Color[X] := Pixel;
      FRender.Next.Palette[X] := (Flags shr 1) and 7;
      FRender.Next.Priority[X] := (Flags shr 4) and 3;
    end;
  end;
end;

procedure TSnesPPU.EvaluateSprite(V: Integer);
begin
  var Height := FRender.SpriteHeight;
  if (State.Regs[$33] and 2) <> 0 then
    Height := Height div 2;
  if (((V - FRender.SpriteY) and $FF) < Height) and
    ((FRender.SpriteX = -256) or ((FRender.SpriteX < 256) and
    (FRender.SpriteX + FRender.SpriteWidth > 0))) then
    if FRender.SpriteCount < 32 then
    begin
      FRender.SpriteIndexes[FRender.SpriteCount] := FRender.EvalIndex;
      Inc(FRender.SpriteCount);
    end
    else
      State.Status := State.Status or $40;
  FRender.EvalIndex := (FRender.EvalIndex + 1) and 127;
end;

procedure TSnesPPU.UpdateSprites(H, V: Integer; Odd: Boolean);
begin
  if V > Height then
    Exit;

  var Dot := H div 4;
  if H > 1310 then
    Dot := (H - 4) div 4
  else if H > 1292 then
    Dot := (H - 2) div 4;
  if FFastRendering and (FRender.EvalDot <= Dot) and (FRender.EvalDot < 256) then
  begin
    var StopDot := Min(Dot + 1, 256);
    if FRender.EvalDot = 0 then
    begin
      FRender.EvalIndex := 0;
      if (State.Regs[3] and $80) <> 0 then
        FRender.EvalIndex := (State.OAMAddress and $1FC) shr 2;
    end;
    // A register/OAM access ends this call. Within it, complete pairs share
    // the same display state, and an unfinished pair stays in the pipeline.
    if (State.Regs[0] and $80) = 0 then
    begin
      if FRender.EvalDot and 1 <> 0 then
      begin
        EvaluateSprite(V);
        Inc(FRender.EvalDot);
      end;
      for var Pair := 1 to (StopDot - FRender.EvalDot) div 2 do
      begin
        FetchSpritePosition(FRender.EvalIndex);
        EvaluateSprite(V);
      end;
      if StopDot and 1 <> 0 then
        FetchSpritePosition(FRender.EvalIndex);
    end;
    FRender.EvalDot := StopDot;
  end;
  while (FRender.EvalDot <= Dot) and (FRender.EvalDot <= 255) do
  begin
    if FRender.EvalDot = 0 then
    begin
      FRender.EvalIndex := 0;
      if (State.Regs[3] and $80) <> 0 then
        FRender.EvalIndex := (State.OAMAddress and $1FC) shr 2;
    end;
    if (State.Regs[0] and $80) = 0 then
      if (FRender.EvalDot and 1) = 0 then
        FetchSpritePosition(FRender.EvalIndex)
      else
        EvaluateSprite(V);
    Inc(FRender.EvalDot);
  end;
  while (Dot >= 270 + FRender.FetchDot) and (FRender.FetchDot < 70) do
  begin
    if FRender.FetchDot = 0 then
    begin
      FRender.FetchIndex := FRender.SpriteCount - 1;
      FRender.FetchColumn := -1;
      if FRender.FetchIndex >= 0 then
        FRender.TimeIndex := FRender.SpriteIndexes[FRender.FetchIndex];
    end;
    if FFastRendering and (FRender.FetchIndex < 0) then
    begin
      FRender.FetchDot := Min(Dot - 269, 70);
      Break;
    end;
    if ((FRender.FetchDot and 1) = 0) and (FRender.FetchIndex >= 0) then
    begin
      // OAM attributes precede the two CHR words: first tile completes at dot 272.
      if FRender.FetchDot >= 2 then
      begin
        if (State.Regs[0] and $80) = 0 then
          FetchSpriteTile(V, Odd);
        Dec(FRender.FetchColumn);
        if FRender.FetchColumn < 0 then
          Dec(FRender.FetchIndex);
      end;
      while FRender.FetchIndex >= 0 do
      begin
        if FRender.FetchColumn < 0 then
        begin
          FRender.TimeIndex := FRender.SpriteIndexes[FRender.FetchIndex];
          FetchSpritePosition(FRender.TimeIndex);
          FRender.SpriteTile := State.OAM[FRender.TimeIndex * 4 + 2];
          FRender.SpriteFlags := State.OAM[FRender.TimeIndex * 4 + 3];
          FRender.FetchColumn := FRender.SpriteWidth div 8 - 1;
        end;
        var X := FRender.SpriteX + FRender.FetchColumn * 8;
        if ((X >= -7) and (X <= 255)) or (FRender.SpriteX = -256) then
          Break;

        // Fully clipped tiles do not consume the CHR fetch budget.
        Dec(FRender.FetchColumn);
        if FRender.FetchColumn < 0 then
          Dec(FRender.FetchIndex);
      end;
      if (FRender.TileCount = 34) and (FRender.FetchIndex >= 0) and
        ((State.Regs[0] and $80) = 0) then
        State.Status := State.Status or $80;
    end;
    Inc(FRender.FetchDot);
  end;
end;

procedure TSnesPPU.UpdateOutputMode;
begin
  if not FRender.Timed then
    Exit;

  if not FRender.FrameHires and (((State.Regs[5] and 7) in [5, 6]) or ((State.Regs[$33] and 8) <> 0)) then
  begin
    {$IFDEF SNES_PARALLEL_WORKERS}
    FlushRender;
    {$ENDIF}
    // Keep the frame stride consistent if a raster effect enables hires mid-frame.
    var LastY := FRender.Line - 1;
    if FRender.FrameInterlace then
      LastY := LastY * 2 + Ord(State.OddField);
    for var Y := 0 to Min(LastY, OutputHeight - 1) do
    begin
      var Count := 256;
      if Y = LastY then
        Count := FRender.DrawX;
      for var X := Count - 1 downto 0 do
      begin
        var Pixel := FFrame[Y * 512 + X];
        FFrame[Y * 512 + X * 2] := Pixel;
        FFrame[Y * 512 + X * 2 + 1] := Pixel;
      end;
    end;
    FRender.FrameHires := True;
  end;
end;

procedure TSnesPPU.UpdateMosaic(V: Integer);
begin
  if V < FRender.MosaicLine then
    FRender.MosaicLine := -1;
  while FRender.MosaicLine < V do
  begin
    Inc(FRender.MosaicLine);
    var Enabled := (State.Regs[6] and 15) <> 0;
    var Size := (State.Regs[6] shr 4) + 1;
    if FRender.MosaicLine = 1 then
      if Enabled then
        FRender.MosaicCounter := Size + 1
      else
        FRender.MosaicCounter := 0;
    if FRender.MosaicCounter > 0 then
    begin
      Dec(FRender.MosaicCounter);
      if FRender.MosaicCounter = 0 then
        if Enabled then
          FRender.MosaicCounter := Size;
    end;
  end;
end;

procedure TSnesPPU.RenderUntil(H, V: Integer; Odd: Boolean);
begin
  UpdateMosaic(V);
  FRender.Timed := True;
  FRender.Line := V;
  State.OddField := Odd;
  UpdateOutputMode;
  UpdateSprites(H, V, Odd);
  if (V <= 0) or (V > Height) or (H < 88) then
    Exit;

  var LastX := Min(H div 4 - 22, 255);
  if LastX < FRender.DrawX then
    Exit;

  {$IFDEF SNES_PARALLEL_WORKERS}
  if FWorkerEnabled and (State.Regs[0] and $80 = 0) then
    FWorker.Queue(Self, V - 1, FRender.DrawX, LastX, Odd)
  else
  begin
    FlushRender;
    RenderSpan(V - 1, FRender.DrawX, LastX, Odd);
  end;
  {$ELSE}
  RenderSpan(V - 1, FRender.DrawX, LastX, Odd);
  {$ENDIF}
  FRender.DrawX := LastX + 1;
end;

procedure TSnesPPU.EndScanline(V: Integer; Odd: Boolean);
begin
  RenderUntil(1364, V, Odd);
  FRender.Current := FRender.Next;
  FRender.Next := Default(TSnesSpritePixels);
  FRender.DrawX := 0;
  FRender.EvalDot := 0;
  FRender.FetchDot := 0;
  FRender.SpriteCount := 0;
  FRender.TileCount := 0;
  FRender.FetchIndex := -1;
end;

procedure TSnesPPU.BeginFrame;
begin
  FRender.MosaicLine := -1;
  FRender.FrameHires := ((State.Regs[5] and 7) in [5, 6]) or ((State.Regs[$33] and 8) <> 0);
  FRender.FrameInterlace := (State.Regs[$33] and 1) <> 0;
end;

procedure TSnesPPU.RenderLine(Y: Integer; Odd: Boolean);
begin
  // Standalone rendering remains available to diagnostics without advancing the pipeline.
  var Timed := FRender.Timed;
  FRender.Timed := False;
  try
    RenderSpan(Y, 0, 255, Odd);
  finally
    FRender.Timed := Timed;
  end;
end;

procedure TSnesPPU.LatchCounters(H, V: Integer);
begin
  if H > 1310 then
    Dec(H, 4)
  else if H > 1292 then
    Dec(H, 2);
  State.HLatch := H div 4;
  State.VLatch := V;
  State.Latched := True;
end;

function TSnesPPU.Read(Address: Word; OpenBus: Byte; H, V: Integer; PAL, Odd: Boolean; LatchEnabled: Boolean): Byte;
begin
  RenderUntil(H, V, Odd);
  Result := OpenBus;
  case Address of
    $2134..$2136:
      Result := Byte((Integer(State.Matrix[0]) * ShortInt(State.Matrix[1] shr 8)) shr ((Address - $2134) * 8));
    $2137:
      if LatchEnabled then
        LatchCounters(H, V);
    $2138:
      begin
        var A := AccessOAM(H, V);
        if A >= 512 then
          A := $200 or (A and $1F);
        Result := State.OAM[A];
        State.OAMAddress := (Integer(State.OAMAddress) + 1) and $3FF;
      end;
    $2139, $213A:
      begin
        if Address = $2139 then
          Result := Byte(State.VRAMBuffer)
        else
          Result := State.VRAMBuffer shr 8;
        if ((Address = $213A) = ((State.Regs[$15] and $80) <> 0)) then
        begin
          UpdateVRAMBuffer(V);
          IncrementVRAM;
        end;
      end;
    $213B:
      begin
        var A := State.CGAddress and $1FE;
        if not CanAccessCGRAM(H, V) then
        begin
          {$IFDEF SNES_PARALLEL_WORKERS}
          FlushRender;
          {$ENDIF}
          A := State.InternalCGAddress shl 1;
        end;
        Result := State.CGRAM[A or (State.CGAddress and 1)];
        if (State.CGAddress and 1) <> 0 then
          Result := (Result and $7F) or (State.PPU2Bus and $80);
        State.CGAddress := (State.CGAddress + 1) and $1FF;
      end;
    $213C:
      begin
        if State.HToggle then
          Result := (State.PPU2Bus and $FE) or (State.HLatch shr 8 and 1)
        else
          Result := Byte(State.HLatch);
        State.HToggle := not State.HToggle;
      end;
    $213D:
      begin
        if State.VToggle then
          Result := (State.PPU2Bus and $FE) or (State.VLatch shr 8 and 1)
        else
          Result := Byte(State.VLatch);
        State.VToggle := not State.VToggle;
      end;
    $213E:
      Result := State.Status or (State.PPU1Bus and $10) or 1;
    $213F:
      begin
        Result := 3 or (Ord(PAL) shl 4) or (Ord(Odd) shl 7) or
          (Ord(State.Latched or not LatchEnabled) shl 6) or (State.PPU2Bus and $20);
        if LatchEnabled then
          State.Latched := False;
        State.HToggle := False;
        State.VToggle := False;
      end;
  else
    var Reg := Address and $210F;
    if ((Reg >= $2104) and (Reg <= $2106)) or ((Reg >= $2108) and (Reg <= $210A)) then
      Result := State.PPU1Bus;
  end;
  if ((Address >= $2134) and (Address <= $2136)) or ((Address >= $2138) and (Address <= $213A)) or (Address = $213E) then
    State.PPU1Bus := Result;
  if (Address >= $213B) and (Address <= $213F) and (Address <> $213E) then
    State.PPU2Bus := Result;
end;

function TSnesPPU.Palette(Index: Integer): Word;
begin
  State.InternalCGAddress := Index and $FF;
  Index := (Index and $FF) * 2;
  Result := State.CGRAM[Index] or (Word(State.CGRAM[Index + 1]) shl 8);
end;

function TSnesPPU.TilePixel(Base, Tile, BPP, X, Y: Integer): Integer;
begin
  Base := Base + Tile * BPP * 8 + Y * 2;
  var Shift := 7 - X;
  Result := ((State.VRAM[Base and $FFFF] shr Shift) and 1) or
    (((State.VRAM[(Base + 1) and $FFFF] shr Shift) and 1) shl 1);
  if BPP >= 4 then
    Result := Result or (((State.VRAM[(Base + 16) and $FFFF] shr Shift) and 1) shl 2) or
      (((State.VRAM[(Base + 17) and $FFFF] shr Shift) and 1) shl 3);
  if BPP = 8 then
    Result := Result or (((State.VRAM[(Base + 32) and $FFFF] shr Shift) and 1) shl 4) or
      (((State.VRAM[(Base + 33) and $FFFF] shr Shift) and 1) shl 5) or
      (((State.VRAM[(Base + 48) and $FFFF] shr Shift) and 1) shl 6) or
      (((State.VRAM[(Base + 49) and $FFFF] shr Shift) and 1) shl 7);
end;

function TSnesPPU.TileRow(Base, Tile, BPP, Y: Integer): UInt64;
begin
  Base := Base + Tile * BPP * 8 + Y * 2;
  Result := PlanePixels[State.VRAM[Base and $FFFF]] or
    (PlanePixels[State.VRAM[(Base + 1) and $FFFF]] shl 1);
  if BPP >= 4 then
    Result := Result or (PlanePixels[State.VRAM[(Base + 16) and $FFFF]] shl 2) or
      (PlanePixels[State.VRAM[(Base + 17) and $FFFF]] shl 3);
  if BPP = 8 then
    Result := Result or (PlanePixels[State.VRAM[(Base + 32) and $FFFF]] shl 4) or
      (PlanePixels[State.VRAM[(Base + 33) and $FFFF]] shl 5) or
      (PlanePixels[State.VRAM[(Base + 48) and $FFFF]] shl 6) or
      (PlanePixels[State.VRAM[(Base + 49) and $FFFF]] shl 7);
end;

function TSnesPPU.MapEntry(Layer, Column, Row: Integer): Word;
begin
  var Map := State.Regs[7 + Layer];
  var Screen := 0;
  if (Map and 1) <> 0 then
    Screen := (Column shr 5) and 1;
  if (Map and 2) <> 0 then
    Inc(Screen, ((Row shr 5) and 1) * (1 + (Map and 1)));
  var A := ((Map and $FC) shl 9) + Screen * $800 + ((Row and 31) * 32 + (Column and 31)) * 2;
  Result := State.VRAM[A and $FFFF] or (Word(State.VRAM[(A + 1) and $FFFF]) shl 8);
end;

function TSnesPPU.OffsetEntry(Column: Integer; Vertical: Boolean): Word;
begin
  var VShift := 3;
  if (State.Regs[5] and $40) <> 0 then
    VShift := 4;
  var HShift := VShift;
  if (State.Regs[5] and 7) = 6 then
    HShift := 3;
  var Row := Integer(State.ScrollY[2]);
  if Vertical then
    Inc(Row, 8);
  Result := MapEntry(2, ((Column shl 3) + (State.ScrollX[2] and $3F8)) shr HShift, Row shr VShift);
end;

function Signed13(Value: Integer): Integer;
begin
  Result := Value and $1FFF;
  if (Result and $1000) <> 0 then
    Dec(Result, $2000);
end;

function Mode7Clip(Value: Integer): Integer;
begin
  if (Value and $2000) <> 0 then
    Result := Value or not $3FF
  else
    Result := Value and $3FF;
end;

function Shift8(Value: Integer): Integer;
begin
  if Value >= 0 then
    Result := Value shr 8
  else
    Result := not ((not Value) shr 8);
end;

procedure TSnesPPU.PrepareBackground(Layer, Y: Integer; out Context: TSnesBackgroundContext);
const
  Depth: array[0..7, 0..3] of Integer = ((2, 2, 2, 2), (4, 4, 2, 0), (4, 4, 0, 0), (8, 4, 0, 0), (8, 2, 0, 0), (4, 2, 0, 0), (4, 0, 0, 0), (8, 0, 0, 0));
  LowPrio: array[0..7, 0..3] of Integer = ((8, 7, 2, 1), (6, 5, 1, 0), (3, 1, 0, 0), (3, 1, 0, 0), (3, 1, 0, 0), (3, 1, 0, 0), (1, 0, 0, 0), (3, 1, 0, 0));
  HighPrio: array[0..7, 0..3] of Integer = ((11, 10, 5, 4), (9, 8, 3, 0), (7, 5, 0, 0), (7, 5, 0, 0), (7, 5, 0, 0), (7, 5, 0, 0), (5, 0, 0, 0), (2, 0, 0, 0));
begin
  Context := Default(TSnesBackgroundContext);
  Context.CachedX := -1;
  Context.Layer := Layer;
  Context.Mode := State.Regs[5] and 7;
  var Mode := Context.Mode;
  Context.BPP := Depth[Mode, Layer];
  if (Mode = 7) and (Layer = 1) and ((State.Regs[$33] and $40) <> 0) then
    Context.BPP := 8;
  if Context.BPP = 0 then
    Exit;

  Context.Hires := Mode in [5, 6];
  Context.Mosaic := (State.Regs[6] shr 4) + 1;
  Context.MosaicEnabled := (State.Regs[6] and (1 shl Layer)) <> 0;
  if Context.MosaicEnabled then
    if FRender.Timed then
      Y := Y - (Context.Mosaic - FRender.MosaicCounter)
    else
      Y := Y - (Y - 1) mod Context.Mosaic;
  if Context.Hires and ((State.Regs[$33] and 1) <> 0) then
    Y := Y * 2 + Ord(State.OddField);
  Context.Y := Y;
  if Mode = 7 then
  begin
    if (State.Regs[$1A] and 2) <> 0 then
      Y := 255 - Y;
    var CenterX := Signed13(State.Matrix[4]);
    var CenterY := Signed13(State.Matrix[5]);
    var DX := Mode7Clip(Signed13(State.M7ScrollX) - CenterX);
    var DY := Mode7Clip(Signed13(State.M7ScrollY) - CenterY);
    // Truncate each product separately, just as the per-pixel calculation does.
    Context.OriginX := (Integer(State.Matrix[0]) * DX and not 63) +
      (Integer(State.Matrix[1]) * Y and not 63) + (Integer(State.Matrix[1]) * DY and not 63) + CenterX * 256;
    Context.OriginY := (Integer(State.Matrix[2]) * DX and not 63) +
      (Integer(State.Matrix[3]) * Y and not 63) + (Integer(State.Matrix[3]) * DY and not 63) + CenterY * 256;
    Exit;
  end;

  Context.SizeShift := 3;
  if (State.Regs[5] and (16 shl Layer)) <> 0 then
    Context.SizeShift := 4;
  Context.WidthShift := Context.SizeShift;
  if Context.Hires then
    Context.WidthShift := 4;
  Context.HScroll := State.ScrollX[Layer];
  if Context.Hires then
    Context.HScroll := Context.HScroll * 2;
  Context.VScroll := State.ScrollY[Layer];
  Context.Base := ((State.Regs[$0B + Layer div 2] shr ((Layer and 1) * 4)) and $F) shl 13;
  Context.LowPriority := LowPrio[Mode, Layer];
  Context.HighPriority := HighPrio[Mode, Layer];
  if (Mode = 1) and (Layer = 2) and ((State.Regs[5] and 8) <> 0) then
    Context.HighPriority := 11;
  if Mode = 0 then
    Context.PalBase := Layer * 32;
end;

procedure TSnesPPU.PrepareBackgroundRow(const Context: TSnesBackgroundContext; FirstX, LastX: Integer; DirectColor: Boolean; var Pixels: TSnesBackgroundRow);
begin
  // A synchronous span has immutable VRAM/registers. Decode each eight-pixel
  // row once, retaining palette indices for the original per-pixel CGRAM reads.
  var Y := (Context.Y + Context.VScroll) and $3FF;
  var Size := 1 shl Context.SizeShift;
  var ScreenX := FirstX;
  while ScreenX <= LastX do
  begin
    var X := (ScreenX + Context.HScroll) and $3FF;
    var Entry := MapEntry(Context.Layer, X shr Context.WidthShift, Y shr Context.SizeShift);
    var PX := X and (Size - 1);
    var PY := Y and (Size - 1);
    if Entry and $4000 <> 0 then
      PX := Size - 1 - PX;
    if Entry and $8000 <> 0 then
      PY := Size - 1 - PY;
    var Tile := (Entry and $3FF) + PX div 8 + PY div 8 * 16;
    var Row := TileRow(Context.Base, Tile and $3FF, Context.BPP, PY and 7);
    var Priority := Context.LowPriority;
    if Entry and $2000 <> 0 then
      Priority := Context.HighPriority;
    var Pal := (Entry shr 10) and 7;
    var PaletteBase := Context.PalBase;
    if Context.BPP <> 8 then
      Inc(PaletteBase, Pal shl Context.BPP);
    var Shift := (X and 7) * 8;
    var ShiftStep := 8;
    if Entry and $4000 <> 0 then
    begin
      Shift := 56 - Shift;
      ShiftStep := -8;
    end;
    var Count := 8 - (X and 7);
    if Count > LastX - ScreenX + 1 then
      Count := LastX - ScreenX + 1;
    for var I := 0 to Count - 1 do
    begin
      var Pixel := Integer((Row shr Shift) and $FF);
      Inc(Shift, ShiftStep);
      var Value: Cardinal := 0;
      if Pixel <> 0 then
      begin
        if DirectColor then
          Value := ((Pixel and 7) shl 2) or ((Pal and 1) shl 1) or
            ((Pixel and $38) shl 4) or ((Pal and 2) shl 5) or
            ((Pixel and $C0) shl 7) or ((Pal and 4) shl 10)
        else
          Value := PaletteBase + Pixel;
        Value := Value or (Cardinal(Priority) shl 16);
      end;
      Pixels[ScreenX + I] := Value;
    end;
    Inc(ScreenX, Count);
  end;
end;

procedure TSnesPPU.PrepareMode7Row(const Context: TSnesBackgroundContext; FirstX, LastX: Integer; var Pixels: TSnesBackgroundRow);
begin
  var X := FirstX;
  var DeltaX := Integer(State.Matrix[0]);
  var DeltaY := Integer(State.Matrix[2]);
  if State.Regs[$1A] and 1 <> 0 then
    X := 255 - X;
  var XFixed := Context.OriginX + DeltaX * X;
  var YFixed := Context.OriginY + DeltaY * X;
  if State.Regs[$1A] and 1 <> 0 then
  begin
    DeltaX := -DeltaX;
    DeltaY := -DeltaY;
  end;
  var OutsideMode := State.Regs[$1A] and $C0;
  for var ScreenX := FirstX to LastX do
  begin
    var PX := Shift8(XFixed);
    var PY := Shift8(YFixed);
    Inc(XFixed, DeltaX);
    Inc(YFixed, DeltaY);
    var Tile := 0;
    if (OutsideMode and $80 <> 0) and ((Cardinal(PX) >= 1024) or (Cardinal(PY) >= 1024)) then
    begin
      if OutsideMode and $40 = 0 then
      begin
        Pixels[ScreenX] := 0;
        Continue;
      end;
    end
    else
      Tile := State.VRAM[((PY and $3F8) shl 5) or ((PX and $3F8) shr 2)];
    var Pixel := State.VRAM[(Tile shl 7) or ((PY and 7) shl 4) or ((PX and 7) shl 1) or 1];
    var Priority := 3;
    if Context.Layer = 1 then
    begin
      Priority := 1 + ((Pixel and $80) shr 5);
      Pixel := Pixel and $7F;
    end;
    if Pixel <> 0 then
      Pixels[ScreenX] := (Cardinal(Priority) shl 16) or Pixel
    else
      Pixels[ScreenX] := 0;
  end;
end;

function TSnesPPU.Background(var Context: TSnesBackgroundContext; X: Integer; out Priority: Integer): Integer;
begin
  Result := -1;
  Priority := 0;
  var BPP := Context.BPP;
  if BPP = 0 then
    Exit;

  var Layer := Context.Layer;
  var Mode := Context.Mode;
  var Y := Context.Y;
  if Context.MosaicEnabled then
  begin
    // Hires mosaic counts low-resolution dots and selects the even subpixel.
    if Context.Hires then
      X := (X div 2 div Context.Mosaic) * Context.Mosaic * 2
    else
      X := X - X mod Context.Mosaic;
  end;
  if Mode = 7 then
  begin
    if (State.Regs[$1A] and 1) <> 0 then
      X := 255 - X;
    var PX := Shift8(Context.OriginX + Integer(State.Matrix[0]) * X);
    var PY := Shift8(Context.OriginY + Integer(State.Matrix[2]) * X);
    var Tile := 0;
    if ((PX < 0) or (PX >= 1024) or (PY < 0) or (PY >= 1024)) and ((State.Regs[$1A] and $80) <> 0) then
    begin
      if (State.Regs[$1A] and $40) = 0 then
        Exit;
    end
    else
      Tile := State.VRAM[(((PY and $3FF) div 8 * 128 + (PX and $3FF) div 8) * 2) and $FFFF];
    var Pixel := State.VRAM[(Tile * 128 + (PY and 7) * 16 + (PX and 7) * 2 + 1) and $FFFF];
    Priority := 3;
    if Layer = 1 then
    begin
      Priority := 1;
      if (Pixel and $80) <> 0 then
        Priority := 5;
      Pixel := Pixel and $7F;
    end;
    if Pixel = 0 then
      Exit;

    Result := Palette(Pixel);
    if (Layer = 0) and ((State.Regs[$30] and 1) <> 0) then
      Result := ((Pixel and 7) shl 2) or ((Pixel and $38) shl 4) or ((Pixel and $C0) shl 7);
    Exit;
  end;
  var SizeShift := Context.SizeShift;
  var Hires := Context.Hires;
  var HScroll := Context.HScroll;
  var VScroll := Context.VScroll;

  // BG3's offset fetch occurs after the current column's BG1/BG2 fetch.
  var Column := X div 8;
  if Hires then
    Column := X div 16;
  if (Mode in [2, 4, 6]) and (Layer < 2) and (Column > 0) then
  begin
    var Enable := $2000 shl Layer;
    var HO := OffsetEntry(Column - 1, False);
    if Mode = 4 then
    begin
      if (HO and Enable) <> 0 then
        if (HO and $8000) <> 0 then
          VScroll := HO and $3FF
        else
          HScroll := (HScroll and 7) or (HO and $3F8);
    end
    else
    begin
      var VO := OffsetEntry(Column - 1, True);
      if (HO and Enable) <> 0 then
        HScroll := (HScroll and 7) or (HO and $3F8);
      if (VO and Enable) <> 0 then
        VScroll := VO and $3FF;
    end;
  end;
  if Hires then
    X := (X + HScroll) and $7FF
  else
    X := (X + HScroll) and $3FF;
  Y := (Y + VScroll) and $3FF;

  // VRAM and registers are immutable inside this synchronous span. Cache
  // only the fetched tile row; palette reads still occur for every pixel,
  // preserving the internal CGRAM address and direct-color bus behavior.
  var TileX := X shr 3;
  if (Context.CachedX <> TileX) or (Context.CachedY <> Y) then
  begin
    var TY := Y shr SizeShift;
    var WidthShift := Context.WidthShift;
    var TX := X shr WidthShift;
    var Entry := MapEntry(Layer, TX, TY);
    var TileWidth := 1 shl WidthShift;
    var Size := 1 shl SizeShift;
    var PX := X and (TileWidth - 1);
    var PY := Y and (Size - 1);
    if (Entry and $4000) <> 0 then
      PX := TileWidth - 1 - PX;
    if (Entry and $8000) <> 0 then
      PY := Size - 1 - PY;
    var Tile := (Entry and $3FF) + PX div 8 + PY div 8 * 16;
    Context.CachedPixels := TileRow(Context.Base, Tile and $3FF, BPP, PY and 7);
    Context.CachedEntry := Entry;
    Context.CachedX := TileX;
    Context.CachedY := Y;
  end;
  var Entry := Context.CachedEntry;
  var PixelX := X and 7;
  if Entry and $4000 <> 0 then
    PixelX := PixelX xor 7;
  var Pixel := Integer((Context.CachedPixels shr (PixelX * 8)) and $FF);
  if Pixel = 0 then
    Exit;

  Priority := Context.LowPriority;
  if (Entry and $2000) <> 0 then
    Priority := Context.HighPriority;
  var Pal := (Entry shr 10) and 7;
  if (BPP = 8) and ((State.Regs[$30] and 1) <> 0) then
  begin
    Result := ((Pixel and 7) shl 2) or ((Pal and 1) shl 1) or
      ((Pixel and $38) shl 4) or ((Pal and 2) shl 5) or
      ((Pixel and $C0) shl 7) or ((Pal and 4) shl 10);
    Exit;
  end;

  if BPP = 8 then
    Pal := 0;
  Result := Palette(Context.PalBase + (Pal shl BPP) + Pixel);
end;

function TSnesPPU.Window(Layer, X: Integer): Boolean;
begin
  var Settings := State.Regs[$23 + Layer div 2] shr ((Layer and 1) * 4);
  if Settings and $A = 0 then
    Exit(False);
  var W1 := (X >= State.Regs[$26]) and (X <= State.Regs[$27]);
  var W2 := (X >= State.Regs[$28]) and (X <= State.Regs[$29]);
  if (Settings and 1) <> 0 then
    W1 := not W1;
  if (Settings and 4) <> 0 then
    W2 := not W2;
  Result := False;

  if (Settings and $A) = 2 then
    Exit(W1);

  if (Settings and $A) = 8 then
    Exit(W2);

  if (Settings and $A) <> $A then
    Exit;

  var Logic := State.Regs[$2A + Layer div 4] shr ((Layer mod 4) * 2) and 3;
  case Logic of
    0:
      Result := W1 or W2;
    1:
      Result := W1 and W2;
    2:
      Result := W1 xor W2;
    3:
      Result := not (W1 xor W2);
  end;
end;

procedure MergeIndexedLayer(var Target: TSnesBackgroundRow; const Source: TSnesBackgroundRow; FirstX, LastX: Integer; LayerBits: Cardinal);
begin
  for var X := FirstX to LastX do
  begin
    var Sample := Source[X];
    if Sample shr 16 > Target[X] shr 16 then
      Target[X] := Sample or LayerBits;
  end;
end;

function BlendColor(Main, Operand: Integer; Subtract, Half: Boolean): Integer; inline;
const
  Red = $001F;
  Green = $03E0;
  Blue = $7C00;
begin
  // Leave a guard bit above each channel. Red and blue share a word,
  // while green is separate so carries and borrows cannot cross channels.
  var RB := Main and (Red or Blue);
  var G := Main and Green;
  if Subtract then
  begin
    Inc(RB, $8020 - (Operand and (Red or Blue)));
    Inc(G, $0400 - (Operand and Green));
    if RB and $0020 = 0 then
      RB := RB and not Red;
    if RB and $8000 = 0 then
      RB := RB and not Blue;
    if G and $0400 = 0 then
      G := 0;
    RB := RB and (Red or Blue);
    G := G and Green;
  end
  else
  begin
    Inc(RB, Operand and (Red or Blue));
    Inc(G, Operand and Green);
    if not Half then
    begin
      if RB and $0020 <> 0 then
        RB := RB or Red;
      if RB and $8000 <> 0 then
        RB := RB or Blue;
      if G and $0400 <> 0 then
        G := Green;
    end;
  end;
  if Half then
  begin
    RB := RB shr 1;
    G := G shr 1;
  end;
  Result := (RB and (Red or Blue)) or (G and Green);
end;

procedure TSnesPPU.RenderSpan(Y, FirstX, LastX: Integer; Odd: Boolean);
const
  ObjWidths: array[0..15] of Integer = (8, 8, 8, 16, 16, 32, 16, 16, 16, 32, 64, 32, 64, 64, 32, 32);
  ObjHeights: array[0..15] of Integer = (8, 8, 8, 16, 16, 32, 32, 32, 16, 32, 64, 32, 64, 64, 64, 32);
  SpritePrio: array[0..7, 0..3] of Integer = ((3, 6, 9, 12), (2, 4, 7, 10),
    (2, 4, 6, 8), (2, 4, 6, 8), (2, 4, 6, 8), (2, 4, 6, 8), (2, 3, 4, 6), (2, 4, 6, 7));
var
  Backgrounds: array[0..3] of TSnesBackgroundContext;
  BackgroundRows: array[0..3] of TSnesBackgroundRow;
  MainRow, SubRow: TSnesBackgroundRow;
  RowKind: array[0..3] of Byte; // 0: general fetch, 1: palette, 2: direct color.
  ObjColor, ObjPriority: array[0..255] of Integer;
  ObjAddress: array[0..255] of Integer;
  ObjMath: array[0..255] of Boolean;
begin
  if (Y < 0) or (Y >= Height) then
    Exit;

  State.OddField := Odd;
  var OutputY := Y;
  if OutputHeight > Height then
    OutputY := Y * 2 + Ord(Odd);
  if FFastRendering and FRender.Timed and (State.Regs[0] and $80 <> 0) and (LastX > FirstX) then
  begin
    // During forced blank the earlier dots contribute only black pixels.
    // Evaluate the last dot as usual to retain the final CGRAM bus address.
    var Scale := 1 + Ord(Width = 512);
    var Row := @FFrame[OutputY * 512];
    for var X := FirstX * Scale to LastX * Scale - 1 do
      PCardinal(NativeUInt(Row) + NativeUInt(X) * SizeOf(Cardinal))^ := $FF000000;
    FirstX := LastX;
  end;
  // Only this span is consumed below. Palette fetches outside it have no
  // surviving bus effect: each rendered dot finishes by selecting MainCG.
  if FRender.Timed then
    FillChar(ObjPriority[FirstX], (LastX - FirstX + 1) * SizeOf(Integer), 0)
  else
    FillChar(ObjPriority, SizeOf(ObjPriority), 0);
  var Count := 0;
  var Tiles := 0;
  var First := 0;
  if (State.Regs[3] and $80) <> 0 then
    First := (State.OAMReload div 4) and 127;
  if not FRender.Timed then
    for var J := 0 to 127 do
    begin
      var Obj := (First + J) and 127;
      var A := Obj * 4;
      var High := State.OAM[512 + Obj div 4] shr ((Obj and 3) * 2);
      var SizeIndex := (State.Regs[1] shr 5) or ((High and 2) shl 2);
      var ObjWidth := ObjWidths[SizeIndex];
      var ObjHeight := ObjHeights[SizeIndex];
      var X: Integer := State.OAM[A] or ((High and 1) shl 8);
      if X >= 256 then
        Dec(X, 512);
      if (X <> -256) and ((X + ObjWidth <= 0) or (X > 255)) then
        Continue;

      var Row := (Y - State.OAM[A + 1]) and $FF;
      var VisibleHeight := ObjHeight;
      if (State.Regs[$33] and 2) <> 0 then
        VisibleHeight := VisibleHeight div 2;
      if Row >= VisibleHeight then
        Continue;

      Inc(Count);
      if Count > 32 then
      begin
        State.Status := State.Status or $40;
        Break;
      end;

      if (State.Regs[$33] and 2) <> 0 then
        Row := Row * 2 + Ord(Odd);
      var Flags := State.OAM[A + 3];
      if (Flags and $80) <> 0 then
        if Row < ObjWidth then
          Row := ObjWidth - 1 - Row
        else
          Row := ObjWidth * 3 - 1 - Row;
      var Base := (State.Regs[1] and 7) shl 14;
      if (Flags and 1) <> 0 then
        Inc(Base, (((State.Regs[1] shr 3) and 3) + 1) shl 13);
      for var Col := 0 to ObjWidth - 1 do
      begin
        var SX := X + Col;
        if (SX < 0) or (SX >= 256) then
          Continue;

        if (Col mod 8) = 0 then
          Inc(Tiles);
        if Tiles > 34 then
        begin
          State.Status := State.Status or $80;
          Break;
        end;

        if ObjPriority[SX] <> 0 then
          Continue;

        var PX := Col;
        if (Flags and $40) <> 0 then
          PX := ObjWidth - 1 - Col;
        var Tile := ((State.OAM[A + 2] and $F0) + (Row div 8) * 16) and $F0;
        Tile := Tile or ((State.OAM[A + 2] + PX div 8) and 15);
        var Pixel := TilePixel(Base, Tile, 4, PX and 7, Row and 7);
        if Pixel = 0 then
          Continue;

        ObjColor[SX] := Palette(128 + ((Flags shr 1) and 7) * 16 + Pixel);
        ObjAddress[SX] := 128 + ((Flags shr 1) and 7) * 16 + Pixel;
        ObjMath[SX] := (Flags and 8) <> 0;
        ObjPriority[SX] := SpritePrio[State.Regs[5] and 7, (Flags shr 4) and 3];
      end;
    end;
  if FRender.Timed then
    for var X := FirstX to LastX do
      if FRender.Current.Color[X] <> 0 then
      begin
        var Pal := FRender.Current.Palette[X];
        ObjColor[X] := Palette(128 + Pal * 16 + FRender.Current.Color[X]);
        ObjAddress[X] := 128 + Pal * 16 + FRender.Current.Color[X];
        ObjPriority[X] := SpritePrio[State.Regs[5] and 7, FRender.Current.Priority[X]];
        ObjMath[X] := Pal >= 4;
      end;
  var W := Width;
  var HiresMode := (State.Regs[5] and 7) in [5, 6];
  var Hires := HiresMode or ((State.Regs[$33] and 8) <> 0);
  var MainMask := State.Regs[$2C];
  var SubMask := State.Regs[$2D];
  var Layers := (MainMask or SubMask) and $F;
  var MainWindows := State.Regs[$2E];
  var SubWindows := State.Regs[$2F];
  var ColorControl := State.Regs[$30];
  var MathControl := State.Regs[$31];
  var Clip := ColorControl shr 6;
  var Prevent := (ColorControl shr 4) and 3;
  var UseColorWindow := ((Clip in [1, 2]) or (Prevent in [1, 2])) and
    ((State.Regs[$25] and $A0) <> 0);
  var UseSubColor := (ColorControl and 2) <> 0;
  var Subtract := (MathControl and $80) <> 0;
  var HalfMath := (MathControl and $40) <> 0;
  var FixedColor := State.FixedColor;
  var Backdrop := Integer(State.CGRAM[0]) or (Integer(State.CGRAM[1]) shl 8);
  var SubBackdrop := Backdrop;
  if (W = 256) and not UseSubColor then
    SubBackdrop := FixedColor;
  var Bright := State.Regs[0] and 15;
  var Blank := (State.Regs[0] and $80) <> 0;
  var Dest := OutputY * 512;
  var Indexed := FRender.Timed and (W = 256) and
    ((((MainWindows and MainMask) or (SubWindows and SubMask)) and $F = 0) or
    ((State.Regs[$23] or State.Regs[$24]) and $AA = 0));
  for var L := 0 to 3 do
  begin
    RowKind[L] := 0;
    if (Layers and (1 shl L)) <> 0 then
    begin
      PrepareBackground(L, Y + 1, Backgrounds[L]);
      if (LastX - FirstX >= 7) and (Backgrounds[L].Mode in [0, 1, 3]) and
        not Backgrounds[L].MosaicEnabled and (Backgrounds[L].BPP <> 0) then
      begin
        RowKind[L] := 1;
        if (Backgrounds[L].BPP = 8) and (ColorControl and 1 <> 0) then
          RowKind[L] := 2;
        PrepareBackgroundRow(Backgrounds[L], FirstX, LastX, RowKind[L] = 2, BackgroundRows[L]);
      end
      else if FFastRendering and (LastX - FirstX >= 7) and (Backgrounds[L].Mode = 7) and
        not Backgrounds[L].MosaicEnabled and (Backgrounds[L].BPP <> 0) and
        (ColorControl and 1 = 0) then
      begin
        RowKind[L] := 1;
        PrepareMode7Row(Backgrounds[L], FirstX, LastX, BackgroundRows[L]);
      end;
      Indexed := Indexed and (RowKind[L] = 1);
    end;
  end;
  var BlendSubRow := Indexed and UseSubColor and (MathControl and $3F <> 0) and (SubMask and $F <> 0);
  if Indexed then
  begin
    // All contributors are indexed colors. Only the winning address is
    // observable on the CGRAM bus after each dot, so defer palette reads.
    FillChar(MainRow[FirstX], (LastX - FirstX + 1) * SizeOf(Cardinal), 0);
    if BlendSubRow then
      FillChar(SubRow[FirstX], (LastX - FirstX + 1) * SizeOf(Cardinal), 0);
    for var L := 3 downto 0 do
    begin
      if MainMask and (1 shl L) <> 0 then
        MergeIndexedLayer(MainRow, BackgroundRows[L], FirstX, LastX, Cardinal(L) shl 8);
      if BlendSubRow and (SubMask and (1 shl L) <> 0) then
        MergeIndexedLayer(SubRow, BackgroundRows[L], FirstX, LastX, 0);
    end;
  end;
  for var ScreenX := FirstX to LastX do
  begin
    var BGX := ScreenX;
    var SubX := ScreenX;
    if HiresMode then
    begin
      BGX := ScreenX * 2 + 1;
      SubX := ScreenX * 2;
    end;
    var Main := Backdrop;
    var Sub := SubBackdrop;
    var MainCG := 0;
    var MainPrio := 0;
    var SubPrio := 0;
    var MainLayer := 5;
    var AllowMath := True;
    if Indexed then
    begin
      var Sample := MainRow[ScreenX];
      MainPrio := Sample shr 16;
      if MainPrio <> 0 then
      begin
        MainCG := Sample and $FF;
        MainLayer := (Sample shr 8) and 3;
        Main := Palette(MainCG);
      end;
      if BlendSubRow then
      begin
        Sample := SubRow[ScreenX];
        SubPrio := Sample shr 16;
        if SubPrio <> 0 then
          Sub := Palette(Sample and $FF);
      end;
    end
    else
    begin
      State.InternalCGAddress := 0;
      for var L := 3 downto 0 do
      begin
        var LayerMask := 1 shl L;
        if (Layers and LayerMask) = 0 then
          Continue;

        // BG fetches use the physical scanline (1..224); OBJ was evaluated on the
        // preceding line and therefore keeps the zero-based output Y above.
        var Priority: Integer;
        var Pixel: Integer;
        if RowKind[L] <> 0 then
        begin
          var Sample := BackgroundRows[L, ScreenX];
          Priority := Sample shr 16;
          Pixel := -1;
          if Priority <> 0 then
            if RowKind[L] = 1 then
              Pixel := Palette(Sample and $FFFF)
            else
              Pixel := Sample and $FFFF;
        end
        else
          Pixel := Background(Backgrounds[L], BGX, Priority);
        if (Pixel >= 0) and ((MainMask and LayerMask) <> 0) and (Priority > MainPrio) and
          not (((MainWindows and LayerMask) <> 0) and Window(L, ScreenX)) then
        begin
          Main := Pixel;
          MainCG := State.InternalCGAddress;
          MainPrio := Priority;
          MainLayer := L;
        end;
        if SubX <> BGX then
          Pixel := Background(Backgrounds[L], SubX, Priority);
        if (Pixel >= 0) and ((SubMask and LayerMask) <> 0) and (Priority > SubPrio) and
          not (((SubWindows and LayerMask) <> 0) and Window(L, ScreenX)) then
        begin
          Sub := Pixel;
          SubPrio := Priority;
        end;
      end;
    end;
    if ObjPriority[ScreenX] <> 0 then
    begin
      if ((MainMask and 16) <> 0) and (ObjPriority[ScreenX] > MainPrio) and
        not (((MainWindows and 16) <> 0) and Window(4, ScreenX)) then
      begin
        Main := ObjColor[ScreenX];
        MainCG := ObjAddress[ScreenX];
        MainLayer := 4;
        AllowMath := ObjMath[ScreenX];
      end;
      if ((SubMask and 16) <> 0) and (ObjPriority[ScreenX] > SubPrio) and
        not (((SubWindows and 16) <> 0) and Window(4, ScreenX)) then
      begin
        Sub := ObjColor[ScreenX];
        SubPrio := ObjPriority[ScreenX];
      end;
    end;
    var InWindow := UseColorWindow and Window(5, ScreenX);
    var Clipped := (Clip = 3) or ((Clip = 1) and not InWindow) or ((Clip = 2) and InWindow);
    var MathPrevented := (Prevent = 3) or ((Prevent = 1) and not InWindow) or ((Prevent = 2) and InWindow);
    if Clipped then
      Main := 0;
    if AllowMath and ((MathControl and (1 shl MainLayer)) <> 0) and not MathPrevented then
    begin
      var Operand := Sub;
      if not UseSubColor or (SubPrio = 0) then
        Operand := FixedColor;
      var Half := HalfMath and not Clipped and (not UseSubColor or (SubPrio > 0));
      Main := BlendColor(Main, Operand, Subtract, Half);
    end;

    // Both hires samples are produced atomically by RenderUntil. The final
    // CGRAM bus address is the main sample's, as in the two-pass renderer.
    State.InternalCGAddress := MainCG;
    var Output := $FF000000;
    if not Blank then
      Output := DisplayColors[Bright, Main and $7FFF];
    if W = 512 then
    begin
      FFrame[Dest + ScreenX * 2 + 1] := Output;
      if Hires and not Blank then
        Output := DisplayColors[Bright, Sub and $7FFF];
      FFrame[Dest + ScreenX * 2] := Output;
    end
    else
      FFrame[Dest + ScreenX] := Output;
  end;
end;

procedure TSnesPPU.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(State, SizeOf(State));
  Archive.Field(FRender, SizeOf(FRender));
  Archive.Field(FFrame[0], Length(FFrame) * 4);

  if Archive.Loading and ((FRender.DrawX < 0) or (FRender.DrawX > 256) or
    (FRender.EvalDot < 0) or (FRender.EvalDot > 256) or
    (FRender.FetchDot < 0) or (FRender.FetchDot > 70) or
    (FRender.SpriteCount < 0) or (FRender.SpriteCount > 32) or
    (FRender.EvalIndex < 0) or (FRender.EvalIndex > 127) or
    (FRender.TimeIndex < 0) or (FRender.TimeIndex > 127)) then
    raise EReadError.Create('Invalid SNES PPU pipeline snapshot');

  if Archive.Loading and ((FRender.MosaicCounter < 0) or (FRender.MosaicCounter > 17) or
    (FRender.MosaicLine < -1) or (FRender.MosaicLine > 312)) then
    raise EReadError.Create('Invalid SNES PPU mosaic snapshot');
end;

initialization
  InitBrightness;

end.

