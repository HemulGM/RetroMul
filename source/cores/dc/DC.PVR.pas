unit DC.PVR;

// PowerVR2 (CLX2) register file, sync pulse generator and framebuffer
// scanout. Rendering and the tile accelerator live in separate units and
// are attached through TDCPVR.TA / OnStartRender.
{$IFDEF DC_CHECKED}{$Q+}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}
{$POINTERMATH ON}

interface

{$IF Defined(CPUARM64) and Defined(ANDROID)}
{$DEFINE PVR_NEON}
{$ENDIF}

uses
  {$IFDEF PVR_NEON}
  HW.JIT,
  {$ENDIF}
  System.SysUtils, System.Classes, System.Math, Core.Snapshots, DC.Types,
  DC.Memory, DC.Scheduler, DC.Interrupts, Core.Emulation.Types;

const
  PVRID = $000;
  PVRRevision = $004;
  PVRSoftReset = $008;
  PVRStartRender = $014;
  PVRParamBase = $020;
  PVRRegionBase = $02C;
  PVRBorderColor = $040;
  PVRFBRCtrl = $044;
  PVRFBWCtrl = $048;
  PVRFBWLineStride = $04C;
  PVRFBRSOF1 = $050;
  PVRFBRSOF2 = $054;
  PVRFBRSize = $05C;
  PVRFBWSOF1 = $060;
  PVRFBWSOF2 = $064;
  PVRFBXClip = $068;
  PVRFBYClip = $06C;
  PVRSPGTriggerPos = $0C4;
  PVRSPGHBlankInt = $0C8;
  PVRSPGVBlankInt = $0CC;
  PVRSPGControl = $0D0;
  PVRSPGHBlank = $0D4;
  PVRSPGLoad = $0D8;
  PVRSPGVBlank = $0DC;
  PVRSPGWidth = $0E0;
  PVRVOControl = $0E8;
  PVRVOStartX = $0EC;
  PVRVOStartY = $0F0;
  PVRScalerCtl = $0F4;
  PVRPalRamCtrl = $108;
  PVRSPGStatus = $10C;
  PVRPTAlphaRef = $11C;
  PVRTAOLBase = $124;
  PVRTAISPBase = $128;
  PVRTAOLLimit = $12C;
  PVRTAISPLimit = $130;
  PVRTANextOPB = $134;
  PVRTAITPCurrent = $138;
  PVRTAGlobTileClip = $13C;
  PVRTAAllocCtrl = $140;
  PVRTAListInit = $144;
  PVRTAYUVTexBase = $148;
  PVRTAYUVTexCtrl = $14C;
  PVRTAYUVTexCnt = $150;
  PVRTAListCont = $160;
  PVRTANextOPBInit = $164;

type
  TDCPVRRegs = array[0..$7FF] of Cardinal; // 005F8000..005F9FFF

  TDCPVRSPG = record
    Line: Integer;        // current line in the field
    Field: Integer;       // 0/1 in interlaced modes
    FieldStart: Int64;    // clock at line 0 of this field
    FieldLines: Integer;  // lines in the current field
    Frames: Int64;        // completed fields
  end;

  TDCPVRStartRender = procedure(User: Pointer) of object;

  // Receives TA FIFO data in 32-byte parameters and YUV converter writes.
  TDCTAInput = class
  public
    procedure Reset; virtual; abstract;
    // SOFTRESET: the accelerator's input state only; lists already stored
    // (parameter memory) stay renderable.
    procedure SoftReset; virtual; abstract;
    procedure ListInit; virtual; abstract;
    procedure ListContinue; virtual; abstract;
    procedure Write32Bytes(Data: PCardinal); virtual; abstract;
    procedure WriteYUV(Data: PCardinal; Count: Integer); virtual; abstract;
    procedure SerializeState(Archive: TStateArchive); virtual; abstract;
  end;

  {$IFDEF PVR_NEON}
  TScan16 = procedure(Src: PWord; Dest: PCardinal; Width, Depth, Concat: Cardinal); cdecl;
  {$ENDIF}

  TDCPVR = class
  private
    {$IFDEF PVR_NEON}
    FScanCode: TJitAsm;
    FScan16: TScan16;
    {$ENDIF}
    FMemory: TDCMemory;
    FScheduler: TDCScheduler;
    FInterrupts: TDCInterrupts;
    FFIFO: array[0..7] of Cardinal;
    FFIFOCount: Integer;
    FFrame, FLine: TArray<Cardinal>;
    // RGB555/565 to ARGB for the current depth and concat value.
    FPixels16: TArray<Cardinal>;
    FPixels16Key: Cardinal;
    FFrameWidth, FFrameHeight: Integer;
    FFrameReady, FRotate: Boolean;
    FScanout: IEmulationScanout;
    FSurface: IEmulationVideoSurface;
    FPAL: Boolean;
    // Placement of the last scanned-out buffer in the frame (for light guns).
    FScanPadX, FScanPadY, FScanLineStep: Integer;
    function GetFrame: TArray<Cardinal>;
    function PixelClock: Int64;
    function LineTime(Line: Integer): Int64;
    procedure StartField(At: Int64);
    procedure ScheduleLine;
    procedure LineInterrupts;
    procedure Scanout;
  public
    R: TDCPVRRegs;
    SPG: TDCPVRSPG;
    // Vertical blank starts seen (not serialized: a host-side frame counter).
    VBlankCount: Int64;
    TA: TDCTAInput;
    OnStartRender: TDCPVRStartRender;
    constructor Create(Memory: TDCMemory; Scheduler: TDCScheduler; Interrupts: TDCInterrupts);
    {$IFDEF PVR_NEON}
    destructor Destroy; override;
    {$ENDIF}
    procedure Reset(PAL: Boolean);
    function ReadRegister(Offset: Cardinal): Cardinal;
    procedure WriteRegister(Offset, Value: Cardinal);
    procedure LineEvent;
    // A light gun aimed at frame pixel X, Y: SPG_TRIGGER_POS takes the
    // horizontal and vertical counters of that spot.
    procedure LatchLightGun(X, Y: Integer);
    // TA FIFO bus (00000000..007FFFFF within area 4 polygon path).
    procedure WriteFIFO(Value: Cardinal);
    procedure WriteFIFOBurst(Data: PCardinal; Count: Integer);
    property FIFOCount: Integer read FFIFOCount;
    procedure WriteYUV(Data: PCardinal; Count: Integer);
    // The most recent scanned-out field: true once per completed field.
    function TakeFrame(out Pixels: TArray<Cardinal>; out Width, Height: Integer): Boolean;
    procedure SerializeState(Archive: TStateArchive);
    property FrameWidth: Integer read FFrameWidth;
    property FrameHeight: Integer read FFrameHeight;
    procedure SetScanout(const Output: IEmulationScanout; Rotate: Boolean);
    property Surface: IEmulationVideoSurface read FSurface;
    property Frame: TArray<Cardinal> read GetFrame;
  end;

implementation

uses
  DC.PVR.Scanout;

const
  PVRPTAlphaRefReset = $FF;

{$IFDEF PVR_NEON}
type
  TScanEmitter = class(TJitAsm);

// Expand whole groups of eight 16-bit pixels. Use the register's
// concat bits in each channel, including the two low bits of green.
function EmitScan16(Code: TJitAsm): TScan16;
begin
  var A := TScanEmitter(Code);
  Result := TScan16(Pointer(A.Here));
  // 555 and 565 use the same shifts except for one additional bit of green.
  A.D($528000C5); // mov w5,#6
  A.D($4B0300A5); // sub w5,w5,w3
  A.D($52800026); // mov w6,#1
  A.D($4B0300C6); // sub w6,w6,w3
  A.D($1AC32487); // lsr w7,w4,w3
  A.D($52801F08); // mov w8,#248
  A.D($0B030908); // add w8,w8,w3,lsl #2
  A.D($4E020CB0); // dup v16.8h,w5
  A.D($4E020CD1); // dup v17.8h,w6
  A.D($0E010C92); // dup v18.8b,w4
  A.D($0E010CF3); // dup v19.8b,w7
  A.D($0E010D14); // dup v20.8b,w8
  A.D($0F07E715); // movi v21.8b,#248
  A.D($0F07E7E3); // movi v3.8b,#255
  // scan8:
  A.D($3CC10404); // ldr q4,[x0],#16
  A.D($4F1B5485); // shl v5.8h,v4.8h,#11
  A.D($6E704486); // ushl v6.8h,v4.8h,v16.8h
  A.D($6E714487); // ushl v7.8h,v4.8h,v17.8h
  A.D($0F0884A0); // shrn v0.8b,v5.8h,#8
  A.D($0F0884C1); // shrn v1.8b,v6.8h,#8
  A.D($0F0884E2); // shrn v2.8b,v7.8h,#8
  A.D($0E341C21); // and v1.8b,v1.8b,v20.8b
  A.D($0E351C42); // and v2.8b,v2.8b,v21.8b
  A.D($0EB21C00); // orr v0.8b,v0.8b,v18.8b
  A.D($0EB31C21); // orr v1.8b,v1.8b,v19.8b
  A.D($0EB21C42); // orr v2.8b,v2.8b,v18.8b
  A.D($0C9F0020); // st4 {v0.8b,v1.8b,v2.8b,v3.8b},[x1],#32
  A.D($71002042); // subs w2,w2,#8
  A.D($54FFFE41); // b.ne scan8
  A.D($D65F03C0); // ret
  A.Flush;
end;

destructor TDCPVR.Destroy;
begin
  FScanCode.Free;
  inherited;
end;
{$ENDIF}

constructor TDCPVR.Create(Memory: TDCMemory; Scheduler: TDCScheduler; Interrupts: TDCInterrupts);
begin
  inherited Create;
  FMemory := Memory;
  FScheduler := Scheduler;
  FInterrupts := Interrupts;
  {$IFDEF PVR_NEON}
  FScanCode := CreateJitLeafAsm(4096);
  if FScanCode <> nil then
    FScan16 := EmitScan16(FScanCode);
  {$ENDIF}
  Reset(False);
end;

procedure TDCPVR.Reset(PAL: Boolean);
begin
  FPAL := PAL;
  FillChar(R, SizeOf(R), 0);
  R[PVRID shr 2] := $17FD11DB;
  R[PVRRevision shr 2] := $11;
  R[PVRPTAlphaRef shr 2] := PVRPTAlphaRefReset;
  // Power-on sync matches the boot ROM's NTSC 480i setup; software replaces it.
  if PAL then
  begin
    R[PVRSPGLoad shr 2] := $0270035F;
    R[PVRSPGVBlankInt shr 2] := $00150136;
    R[PVRSPGVBlank shr 2] := $002D026C;
  end
  else
  begin
    R[PVRSPGLoad shr 2] := $020C0359;
    R[PVRSPGVBlankInt shr 2] := $00150104;
    R[PVRSPGVBlank shr 2] := $00240204;
  end;
  R[PVRSPGControl shr 2] := $00000150;
  R[PVRSPGHBlankInt shr 2] := $031D0000;
  R[PVRFBRSize shr 2] := $0001DCA7; // 640x240 16 bpp fields... until set
  R[PVRVOControl shr 2] := $00000108;
  FFIFOCount := 0;
  FFrameReady := False;
  FSurface := nil;
  FFrameWidth := 640;
  FFrameHeight := 480;
  SetLength(FFrame, 640 * 480);
  FillChar(FFrame[0], Length(FFrame) * 4, 0);
  SPG := Default(TDCPVRSPG);
  StartField(FScheduler.Now);
end;

function TDCPVR.PixelClock: Int64;
begin
  // FB_R_CTRL.vclk_div: 1 = 27 MHz (VGA), 0 = 13.5 MHz (TV).
  if (R[PVRFBRCtrl shr 2] and $800000) <> 0 then
    Result := 27000000
  else
    Result := 13500000;
end;

function TDCPVR.LineTime(Line: Integer): Int64;
begin
  var HCount := Int64(R[PVRSPGLoad shr 2] and $3FF) + 1;
  Result := SPG.FieldStart + (Int64(Line) * HCount * DCCPUClock) div PixelClock;
end;

procedure TDCPVR.StartField(At: Int64);
begin
  var VCount := Integer((R[PVRSPGLoad shr 2] shr 16) and $3FF) + 1;
  SPG.FieldStart := At;
  SPG.Line := 0;
  if (R[PVRSPGControl shr 2] and $10) <> 0 then
  begin
    // Interlace: two fields per frame; the first takes the extra half line.
    SPG.Field := SPG.Field xor 1;
    SPG.FieldLines := VCount div 2 + (VCount and 1) * (1 - SPG.Field);
  end
  else
  begin
    SPG.Field := 0;
    SPG.FieldLines := VCount;
  end;
  if SPG.FieldLines < 16 then
    SPG.FieldLines := 16;
  LineInterrupts;
  ScheduleLine;
end;

procedure TDCPVR.ScheduleLine;
begin
  FScheduler.Schedule(TDCEvent.SPGLine, LineTime(SPG.Line + 1));
end;

procedure TDCPVR.LineEvent;
begin
  Inc(SPG.Line);
  if SPG.Line >= SPG.FieldLines then
  begin
    Inc(SPG.Frames);
    StartField(LineTime(SPG.FieldLines));
    Exit;
  end;
  LineInterrupts;
  ScheduleLine;
end;

// The interrupts of the current line, line 0 included (KallistiOS of 2016
// takes its vertical blank from an HBlank interrupt at line 0).
procedure TDCPVR.LineInterrupts;
begin
  var VBlankInt := R[PVRSPGVBlankInt shr 2];
  if SPG.Line = Integer(VBlankInt and $3FF) then
  begin
    Scanout;
    Inc(VBlankCount);
    FInterrupts.RaiseNormal(HollyVBlankIn);
  end;
  if SPG.Line = Integer((VBlankInt shr 16) and $3FF) then
    FInterrupts.RaiseNormal(HollyVBlankOut);
  var HBlankInt := R[PVRSPGHBlankInt shr 2];
  var Compare := Integer(HBlankInt and $3FF);
  case (HBlankInt shr 12) and 3 of
    0:
      if SPG.Line = Compare then
        FInterrupts.RaiseNormal(HollyHBlank);
    1:
      if (Compare > 0) and (SPG.Line mod Compare = 0) then
        FInterrupts.RaiseNormal(HollyHBlank);
    2:
      FInterrupts.RaiseNormal(HollyHBlank);
  end;
end;

procedure TDCPVR.LatchLightGun(X, Y: Integer);
begin
  // Frame pixels advance the horizontal counter by one pixel clock; a field
  // line holds two frame lines when interlaced or line doubled. The picture
  // starts at VO_STARTX/VO_STARTY.
  var H := Integer(R[PVRVOStartX shr 2] and $3FF) + (X - FScanPadX);
  var V := Integer(R[PVRVOStartY shr 2] and $3FF) + (Y - FScanPadY) div Max(1, FScanLineStep);
  R[PVRSPGTriggerPos shr 2] := (Cardinal(EnsureRange(V, 0, $3FF)) shl 16) or Cardinal(EnsureRange(H, 0, $3FF));
end;

procedure TDCPVR.SetScanout(const Output: IEmulationScanout; Rotate: Boolean);
begin
  FScanout := Output;
  FSurface := nil;
  FRotate := Rotate;
end;

function TDCPVR.GetFrame: TArray<Cardinal>;
begin
  if FSurface <> nil then
  begin
    var Pixels := FSurface.ReadPixels;
    if FRotate then
      for var Y := 0 to FFrameHeight - 1 do
        for var X := 0 to FFrameWidth - 1 do
          FFrame[Y * FFrameWidth + X] := Pixels[(FFrameWidth - 1 - X) * FFrameHeight + Y]
    else
      Move(Pixels[0], FFrame[0], Length(Pixels) * 4);
  end;
  Result := FFrame;
end;

procedure TDCPVR.Scanout;
begin
  FSurface := nil;
  var Ctrl := R[PVRFBRCtrl shr 2];
  var Size := R[PVRFBRSize shr 2];
  var Words := Integer(Size and $3FF) + 1;
  var Lines := Integer((Size shr 10) and $3FF) + 1;
  var Modulus := Integer((Size shr 20) and $3FF);
  var Depth := (Ctrl shr 2) and 3;
  var Concat := (Ctrl shr 4) and 7;
  var Width: Integer;
  case Depth of
    0, 1:
      Width := Words * 2;
    2:
      Width := Words * 4 div 3;
  else
    Width := Words;
  end;
  var Interlaced := (R[PVRSPGControl shr 2] and $10) <> 0;
  // Each line shown twice (fb_line_double) or each pixel (pixel_double, for
  // half-width buffers).
  var LineDouble := not Interlaced and ((Ctrl and 2) <> 0);
  var PixelDouble := ((R[PVRVOControl shr 2] and $100) <> 0) and (Width <= 400);
  var Height := Lines;
  if Interlaced or LineDouble then
    Height := Lines * 2;
  if (Width < 16) or (Width > 1024) or (Height < 16) or (Height > 1024) then
  begin
    Width := 640;
    Height := 480;
    PixelDouble := False;
  end;
  // Buffers a few lines or pixels short of the standard picture sit in it
  // with the border colour around, so the output size stays put.
  var OutWidth := Width;
  if PixelDouble then
    OutWidth := Width * 2;
  var OutHeight := Height;
  if (OutHeight >= 470) and (OutHeight < 480) then
    OutHeight := 480;
  if (OutWidth >= 630) and (OutWidth < 640) then
    OutWidth := 640;
  var PadX := (OutWidth - Width * (1 + Ord(PixelDouble))) div 2;
  var PadY := (OutHeight - Height) div 2;
  FScanPadX := PadX;
  FScanPadY := PadY;
  FScanLineStep := 1;
  if Interlaced or LineDouble then
    FScanLineStep := 2;
  if (OutWidth <> FFrameWidth) or (OutHeight <> FFrameHeight) then
  begin
    FFrameWidth := OutWidth;
    FFrameHeight := OutHeight;
    SetLength(FFrame, OutWidth * OutHeight);
  end;
  var Border := $FF000000 or (R[PVRBorderColor shr 2] and $FFFFFF);
  if (Ctrl and 1) = 0 then
    for var I := 0 to High(FFrame) do
      FFrame[I] := Border;
  if (Ctrl and 1) = 0 then
  begin
    FFrameReady := True;
    Exit;
  end;
  var Stride := (Words + Modulus - 1) * 4;
  // A render in flight finishes before its buffer is shown.
  var Span := Cardinal(Lines) * Cardinal(Stride) + Cardinal(Width) * 4;
  FMemory.Observe(R[PVRFBRSOF1 shr 2] and FMemory.VRAMMask, Span);
  if Interlaced then
    FMemory.Observe(R[PVRFBRSOF2 shr 2] and FMemory.VRAMMask, Span);
  var VRAM := FMemory.VRAM;
  if FScanout <> nil then
  begin
    // Take only the rows observed at this vblank. The SH-4 can overwrite
    // either field as soon as we return, including through the 64-bit path.
    var P: TPVRScanParams;
    P.Depth := Depth;
    P.Concat := Concat;
    P.Border := Border;
    P.DoubleX := Ord(PixelDouble);
    P.DoubleY := Ord(LineDouble);
    P.Rotate := Ord(FRotate);
    P.PadX := PadX;
    P.PadY := PadY;
    P.Width := Width * (1 + Ord(PixelDouble));
    P.Height := Height;
    P.OutWidth := OutWidth;
    P.OutHeight := OutHeight;
    if FRotate then
    begin
      P.OutWidth := OutHeight;
      P.OutHeight := OutWidth;
    end;
    var Bytes := 2 + Ord(Depth >= 2) + Ord(Depth = 3);
    var RowBytes := Width * Bytes;
    P.Pitch := (RowBytes + 3) and not 3;
    var Rows := Height shr Ord(LineDouble);
    var OutRow := FScanout.BeginUpload(P.Pitch * Rows);
    if OutRow <> nil then
    begin
      for var Y := 0 to Rows - 1 do
      begin
        var Base := R[PVRFBRSOF1 shr 2];
        if Interlaced and Odd(Y) then
          Base := R[PVRFBRSOF2 shr 2];
        Base := (Base + Cardinal((Y shr Ord(Interlaced)) * Stride)) and FMemory.VRAMMask;
        if Bytes <> 3 then
          Base := Base and not Cardinal(Bytes - 1);
        var First := Min(RowBytes, Integer(FMemory.VRAMMask + 1 - Base));
        Move((VRAM + Base)^, OutRow^, First);
        if First < RowBytes then
          Move(VRAM^, (OutRow + First)^, RowBytes - First);
        Inc(OutRow, P.Pitch);
      end;
      FSurface := FScanout.Render(P.OutWidth, P.OutHeight, P, SizeOf(P));
      if FSurface <> nil then
      begin
        FFrameReady := True;
        Exit;
      end;
    end;
  end;
  if (OutWidth <> Width * (1 + Ord(PixelDouble))) or (OutHeight <> Height) then
    for var I := 0 to High(FFrame) do
      FFrame[I] := Border;
  if Length(FLine) < Width then
    SetLength(FLine, Width);
  if (Depth <= 1) and ((Length(FPixels16) = 0) or (FPixels16Key <> Depth * 8 + Concat)) then
  begin
    SetLength(FPixels16, 65536);
    for var P := 0 to 65535 do
    begin
      var RR, GG, BB: Cardinal;
      if Depth = 0 then
      begin
        RR := ((P shr 10) and 31) shl 3 or Concat;
        GG := ((P shr 5) and 31) shl 3 or Concat;
      end
      else
      begin
        RR := ((P shr 11) and 31) shl 3 or Concat;
        GG := ((P shr 5) and 63) shl 2 or (Concat shr 1);
      end;
      BB := (P and 31) shl 3 or Concat;
      FPixels16[P] := $FF000000 or (RR shl 16) or (GG shl 8) or BB;
    end;
    FPixels16Key := Depth * 8 + Concat;
  end;
  for var Y := 0 to Height - 1 do
  begin
    var Base: Cardinal;
    if Interlaced then
    begin
      if (Y and 1) = 0 then
        Base := R[PVRFBRSOF1 shr 2]
      else
        Base := R[PVRFBRSOF2 shr 2];
      Base := Base + Cardinal((Y shr 1) * Stride);
    end
    else if LineDouble then
      Base := R[PVRFBRSOF1 shr 2] + Cardinal((Y shr 1) * Stride)
    else
      Base := R[PVRFBRSOF1 shr 2] + Cardinal(Y * Stride);
    // Straight into the picture unless doubled.
    var Row := (Y + PadY) * OutWidth + PadX;
    var Line: PCardinal := @FLine[0];
    if not PixelDouble then
      Line := @FFrame[Row];
    case Depth of
      0, 1:
        begin
          // 16-bit pixels through a table of the 65536 colours.
          var Table: PCardinal := @FPixels16[0];
          var First := Base and FMemory.VRAMMask and not Cardinal(1);
          if First + Cardinal(Width) * 2 <= FMemory.VRAMMask + 1 then
          begin
            // The line does not wrap around VRAM.
            var Src: PWord := PWord(VRAM + First);
            {$IFDEF PVR_NEON}
            if ((Width and 7) = 0) and Assigned(FScan16) then
              FScan16(Src, Line, Width, Depth, Concat)
            else
            {$ENDIF}
              for var X := 0 to Width - 1 do
                Line[X] := Table[Src[X]];
          end
          else
            for var X := 0 to Width - 1 do
              Line[X] := Table[PWord(VRAM + ((Base + Cardinal(X) * 2) and FMemory.VRAMMask and not Cardinal(1)))^];
        end;
      2:
        for var X := 0 to Width - 1 do
        begin
          var A := Base + Cardinal(X) * 3;
          var BB := (VRAM + (A and FMemory.VRAMMask))^;
          var GG := (VRAM + ((A + 1) and FMemory.VRAMMask))^;
          var RR := (VRAM + ((A + 2) and FMemory.VRAMMask))^;
          Line[X] := $FF000000 or (Cardinal(RR) shl 16) or (Cardinal(GG) shl 8) or Cardinal(BB);
        end;
    else
      for var X := 0 to Width - 1 do
        Line[X] := $FF000000 or (PCardinal(VRAM + ((Base + Cardinal(X) * 4) and FMemory.VRAMMask and not Cardinal(3)))^ and $FFFFFF);
    end;
    // Into the picture, doubled.
    if PixelDouble then
      for var X := 0 to Width - 1 do
      begin
        FFrame[Row + X * 2] := FLine[X];
        FFrame[Row + X * 2 + 1] := FLine[X];
      end;
  end;
  FFrameReady := True;
end;

function TDCPVR.TakeFrame(out Pixels: TArray<Cardinal>; out Width, Height: Integer): Boolean;
begin
  Result := FFrameReady;
  FFrameReady := False;
  Pixels := GetFrame;
  Width := FFrameWidth;
  Height := FFrameHeight;
end;

function TDCPVR.ReadRegister(Offset: Cardinal): Cardinal;
begin
  Offset := Offset and $1FFC;
  case Offset of
    PVRSPGStatus:
      begin
        // Line, field, blanking and sync from the current position.
        var Line := SPG.Line;
        var VBlank := R[PVRSPGVBlank shr 2];
        Result := Cardinal(Line) and $3FF;
        Result := Result or (Cardinal(SPG.Field) shl 10);
        if (Line >= Integer(VBlank and $3FF)) or (Line < Integer((VBlank shr 16) and $3FF)) then
          Result := Result or $800 or $2000;
        var HCount := Int64(R[PVRSPGLoad shr 2] and $3FF) + 1;
        var LineStart := LineTime(Line);
        var Pixel := ((FScheduler.Now - LineStart) * PixelClock) div DCCPUClock;
        if Pixel >= HCount - 64 then
          Result := Result or $1000;
      end;
    PVRTAITPCurrent:
      Result := R[Offset shr 2];
  else
    Result := R[Offset shr 2];
  end;
end;

procedure TDCPVR.WriteRegister(Offset, Value: Cardinal);
begin
  Offset := Offset and $1FFC;
  case Offset of
    PVRID, PVRRevision, PVRSPGStatus:
      ;
    PVRSoftReset:
      begin
        R[Offset shr 2] := Value and 7;
        if (Value and 1) <> 0 then
          TA.SoftReset;
      end;
    PVRStartRender:
      if Assigned(OnStartRender) then
        OnStartRender(Self);
    PVRTAListInit:
      if (Value and $80000000) <> 0 then
      begin
        R[PVRTANextOPB shr 2] := R[PVRTANextOPBInit shr 2];
        R[PVRTAITPCurrent shr 2] := R[PVRTAISPBase shr 2];
        TA.ListInit;
      end;
    PVRTAListCont:
      if (Value and $80000000) <> 0 then
        TA.ListContinue;
    PVRTAYUVTexBase, PVRTAYUVTexCtrl:
      begin
        R[Offset shr 2] := Value;
        R[PVRTAYUVTexCnt shr 2] := 0;
      end;
    PVRSPGLoad, PVRSPGControl, PVRFBRCtrl:
      begin
        R[Offset shr 2] := Value;
        // Timing changes take effect from the next line.
        if SPG.Line + 1 >= SPG.FieldLines then
          ScheduleLine;
      end;
  else
    R[Offset shr 2] := Value;
  end;
end;

procedure TDCPVR.WriteFIFO(Value: Cardinal);
begin
  FFIFO[FFIFOCount] := Value;
  Inc(FFIFOCount);
  if FFIFOCount = 8 then
  begin
    FFIFOCount := 0;
    TA.Write32Bytes(@FFIFO[0]);
  end;
end;

procedure TDCPVR.WriteFIFOBurst(Data: PCardinal; Count: Integer);
begin
  while Count > 0 do
  begin
    if (FFIFOCount = 0) and (Count >= 8) then
    begin
      TA.Write32Bytes(Data);
      Inc(Data, 8);
      Dec(Count, 8);
      Continue;
    end;
    WriteFIFO(Data^);
    Inc(Data);
    Dec(Count);
  end;
end;

procedure TDCPVR.WriteYUV(Data: PCardinal; Count: Integer);
begin
  TA.WriteYUV(Data, Count);
end;

procedure TDCPVR.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(R, SizeOf(R));
  Archive.Field(SPG, SizeOf(SPG));
  Archive.Field(FFIFO, SizeOf(FFIFO));
  Archive.Field(FFIFOCount, SizeOf(FFIFOCount));
  if Archive.Loading then
  begin
    // Older cores initialized this register to zero. Repair the old default
    // on load. From version 3 onward, zero is an explicit saved value.
    if (Archive.Version in [1, 2]) and (R[PVRPTAlphaRef shr 2] = 0) then
      R[PVRPTAlphaRef shr 2] := PVRPTAlphaRefReset;
    if (FFIFOCount < 0) or (FFIFOCount > 7) or (SPG.Line < 0) or (SPG.FieldLines < 16) or
      (SPG.FieldLines > 1100) or (SPG.Line > SPG.FieldLines) then
      raise EReadError.Create('Dreamcast snapshot PVR state');
  end;
  TA.SerializeState(Archive);
  if Archive.Loading and (FScanout <> nil) then
    Scanout;
end;

end.

