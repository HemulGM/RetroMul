unit PS2.GS;

// Graphics Synthesizer: privileged registers (PMODE..SIGLBLID, CSR/IMR),
// the general registers written through the GIF, 4 MiB of local memory in
// its swizzled page layout, the drawing environment and the display (CRTC):
// one or two read circuits merged into the output picture. Drawing itself is
// done by PS2.GS.Raster.
// References: GS User's Manual (PS2 Linux Kit), ps2tek.
{$IFDEF PS2_CHECKED}
  {$Q+}
  {$R+}
{$ELSE}
  {$O+}
  {$Q-}
  {$R-}
{$ENDIF}
{$POINTERMATH ON}

interface

{$I ..\..\Core.Definitions.Inc}

uses
  Core.Emulation.Types, PS2.Display.Pixels, System.SysUtils, System.Classes,
  System.Math, System.SyncObjs, Core.Snapshots, PS2.Types, PS2.EE.Bus,
  PS2.GS.Memory, PS2.GS.Raster;

type
  TPS2GSInterrupt = procedure of object;

  TPS2GSAccess = procedure of object;

  TPS2GSRaised = function: Boolean of object;

  // The display registers a picture is built from (at a VBlank).
  TPS2GSDisplay = record
    PMODE, SMODE2, DISPFB1, DISPLAY1, DISPFB2, DISPLAY2, BGCOLOR: UInt64;
    Interlaced, PAL: Boolean;
  end;

  // A picture built: Width x Height pixels (ARGB), the frame Number it is.
  TPS2GSFrameEvent = reference to procedure(const Pixels: TArray<Cardinal>; Width, Height: Integer; Number: Int64);

  TPS2GS = class;

  // Builds pictures from copies of the display's pages (TPS2GS.BuildFrame
  // with the raster Async): the GS worker copies the pages into a free
  // snapshot and hands it over, so it goes on drawing at once.
  TPS2GSComposer = class(TThread)
  private
    type
      TJob = record
        Display: TPS2GSDisplay;
        Number: Int64;
        Scale: Integer;
        Word: Cardinal;
        WithWord, OrderedCut: Boolean;
        Surface: IEmulationVideoSurface;
        High1, High2: TArray<Cardinal>;
      end;
  private
    FGS: TPS2GS;
    FSnapshots: array[0..1] of TPS2GSMemory;
    FJobs: array[0..1] of TJob;
    // Jobs handed over and done (snapshot K: job K mod 2).
    FPosted, FDone: Int64;
    FWork, FFinished: TEvent;
    // A picture failed (1; 2 while the message is being set): raised by
    // Post and Finish.
    FFailed: Integer;
    FFailure: string;
    procedure CheckFailure;
  protected
    procedure Execute; override;
  public
    constructor Create(GS: TPS2GS);
    destructor Destroy; override;
    // Copies Pages of Memory into the next snapshot (once it is free) and
    // hands it over (one thread at a time: the GS worker's or, with no copy
    // of it outstanding, the emulation thread).
    procedure Post(const Display: TPS2GSDisplay; const Pages: TPS2GSPages; Memory: TPS2GSMemory; Number: Int64; Word: Cardinal; WithWord: Boolean);
    procedure PostPixels(const Display: TPS2GSDisplay; const Pages: TPS2GSPages; Memory: TPS2GSMemory; Number: Int64; Scale: Integer; Word: Cardinal; const High1, High2: TArray<Cardinal>; WithWord: Boolean = True; const Surface: IEmulationVideoSurface = nil; OrderedCut: Boolean = False);
    // Waits until the jobs handed over are done.
    procedure Finish;
  end;

  TPS2GS = class(TPS2Device)
  private
    FRaster: TPS2GSRaster;
    FOnInterrupt: TPS2GSInterrupt;
    FBeforeAccess: TPS2GSAccess;
    FInterruptRaised: TPS2GSRaised;
    FInterruptsQuiet: Boolean;
    FFrame: TArray<Cardinal>;
    FFrameSurface: IEmulationVideoSurface;
    {$IFDEF VULKAN_PRESENT}
    FScanout: IEmulationScanout;
    FScanoutTried: Boolean;
    {$ENDIF}
    FFrameWidth, FFrameHeight: Integer;
    FNativeFrameWidth, FNativeFrameHeight: Integer;
    FPresentedPAL: Boolean;
    FScanBank: TPixelBank<Cardinal>;
    // Pictures asked for (BuildFrame) and built (Compose: on the GS worker's
    // thread with the raster Async, in order with the drawing).
    FFramesQueued, FFramesBuilt: Int64;
    FOnFrame: TPS2GSFrameEvent;
    FComposer: TPS2GSComposer;
    // Pictures whose pages the GS worker copies for the composer: queued and
    // copied (the emulation thread copies them itself only when none is
    // outstanding, so that they stay in order).
    FWorkerFrames, FWorkerCopied: Int64;
    FHighPosted, FHighDone: Int64;
    FInternalSink, FWasAsync, FClosedDisplayScope: Boolean;
    procedure SetPublicSink(const Handler: TPS2GSFrameEvent);
    procedure PostHighCut(const D: TPS2GSDisplay; const Pages: TPS2GSPages; Number: Int64; Scale: Integer; First, Direct: Boolean; CSR: Cardinal);
    procedure CheckInterrupt;
    class procedure CircuitSize(const D: TPS2GSDisplay; N: Integer; out W, H, DX, DY, MagH: Integer); static;
    class procedure ReadCircuit(const D: TPS2GSDisplay; Memory: TPS2GSMemory; N, W, H: Integer; out Pixels: TArray<Cardinal>); static;
    class procedure CircuitPages(const D: TPS2GSDisplay; N: Integer; var Pages: TPS2GSPages); static;
    class procedure CircuitsRead(const D: TPS2GSDisplay; out Read1, Read2, Direct: Boolean); static;
    procedure Compose(const D: TPS2GSDisplay; Memory: TPS2GSMemory; Number: Int64);
    procedure ComposePixels(const D: TPS2GSDisplay; Memory: TPS2GSMemory; Number: Int64; Scale: Integer; const High1, High2: TArray<Cardinal>; const Surface: IEmulationVideoSurface);
    procedure SyncFrame;
    function GetFrame: TArray<Cardinal>;
    function GetFrameWidth: Integer;
    function GetFrameHeight: Integer;
  public
    // Privileged registers (index by (address shr 4) and $FF for 1200_0000h,
    // CSR etc. at 1200_1000h).
    PMODE, SMODE1, SMODE2, SRFSH, SYNCH1, SYNCH2, SYNCV, DISPFB1, DISPLAY1, DISPFB2, DISPLAY2, EXTBUF, EXTDATA, EXTWRITE, BGCOLOR, CSR, IMR, BUSDIR, SIGLBLID: UInt64;
    PAL, Interlaced: Boolean;
    OddField: Boolean;
    // SMODE2.INT sets Interlaced (BIOS boot; the high-level kernel keeps it
    // on).
    InterlaceFromSMODE2: Boolean;
    // BIOS boot as well: SMODE1 selects NTSC or PAL field timing.
    OnVideoMode: TProc<Boolean>;
    // The frame number the next VBlank's picture is (the console's).
    FrameNumber: Int64;
    constructor Create;
    destructor Destroy; override;
    procedure Reset;
    function Read(Address: Cardinal; Size: Integer): UInt64; override;
    procedure Write(Address: Cardinal; Value: UInt64; Size: Integer); override;
    // A general register write from the GIF (A+D or packed/reglist).
    procedure WriteRegister(Index: Integer; Value: UInt64);
    // Whether WriteRegister raises the interrupt now, whatever it writes (a
    // SIGNAL or FINISH event is pending and an unmasked event is in CSR), to
    // any effect (it is not raised already, InterruptRaised).
    function WriteInterrupts: Boolean;
    // Host-to-local transfer data (IMAGE mode), 128 bits at a time.
    procedure WriteImage(const Data: TPS2Reg128);
    // Nonaliasing IMAGE data: returns the accepted prefix, zero for scalar.
    function WriteImageRun(Data: PByte; Count: Integer): Integer;
    // Local-to-host transfer (BUSDIR=1): next 128 bits.
    function ReadImage(out Data: TPS2Reg128): Boolean;
    // VBlank start: CSR.VSINT and the interrupt; builds the output picture.
    procedure VBlank;
    procedure HBlank;
    // Asks for the output picture of the display registers as they are now,
    // built from GS memory as everything queued so far draws it (with the
    // raster Async, later on the GS worker's thread: OnFrame tells).
    procedure BuildFrame;
    procedure SerializeState(State: TStateArchive);
    property Raster: TPS2GSRaster read FRaster;
    // The last picture asked for (they wait until it is built: emulation
    // thread).
    property Frame: TArray<Cardinal> read GetFrame;
    // Borrowed by the internal display sink during the frame callback.
    property FrameSurface: IEmulationVideoSurface read FFrameSurface;
    property FrameWidth: Integer read GetFrameWidth;
    property FrameHeight: Integer read GetFrameHeight;
    // Metadata of the frame being delivered; safe inside OnFrame (no wait).
    property NativeFrameWidth: Integer read FNativeFrameWidth;
    property NativeFrameHeight: Integer read FNativeFrameHeight;
    property PresentedPAL: Boolean read FPresentedPAL;
    // Each picture once built, on the thread that built it (the GS worker's
    // with the raster Async, else the emulation thread). Pixels are not to be
    // changed.
    property ClosedDisplayScope: Boolean read FClosedDisplayScope write FClosedDisplayScope;
    procedure DrainHigh;
    procedure FinishDisplay;
    procedure SetInternalSink(const Handler: TPS2GSFrameEvent);
    property OnFrame: TPS2GSFrameEvent read FOnFrame write SetPublicSink;
    property OnInterrupt: TPS2GSInterrupt read FOnInterrupt write FOnInterrupt;
    // Whether OnInterrupt would change nothing now (the interrupt is pending).
    property InterruptRaised: TPS2GSRaised read FInterruptRaised write FInterruptRaised;
    // OnInterrupt is not called (the GIF's kick thread: given only what would
    // raise nothing new, WriteInterrupts).
    property InterruptsQuiet: Boolean read FInterruptsQuiet write FInterruptsQuiet;
    // Called before the methods above other than WriteRegister, WriteImage and
    // WriteInterrupts (the GIF's: it may be giving the GS packets on a thread
    // of its own).
    property BeforeAccess: TPS2GSAccess read FBeforeAccess write FBeforeAccess;
  end;

implementation

uses
  HW.HostFPU
  {$IFDEF VULKAN_PRESENT}, PS2.GS.Scanout{$ENDIF};

const
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  OrderedDisplaySupported = True;
{$ELSE}
  OrderedDisplaySupported = False;
{$ENDIF}

function DisplayControlWord: Cardinal; inline;
begin
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  Result := ReadHostMXCSR;
{$ELSE}
  // Only the Win64 ordered display path can request a hardware control word.
  raise EInvalidOpException.Create('MXCSR display handoff is unavailable on this platform');
{$ENDIF}
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
procedure RestoreDisplayWord(Value: Cardinal);
asm
        .       NOFRAME
        mov     [rsp + 8], ecx
        ldmxcsr [rsp + 8]
end;
{$ELSE}

procedure RestoreDisplayWord(Value: Cardinal);
begin
end;
{$ENDIF}

procedure TPS2GS.DrainHigh;
begin
  if FHighPosted = TInterlocked.Read(FHighDone) then
    Exit;
  FRaster.FinishReads;
  if FComposer <> nil then
    FComposer.Finish;
  if FHighPosted <> TInterlocked.Read(FHighDone) then
    raise Exception.Create('Incomplete high-resolution field');
end;

procedure TPS2GS.SetPublicSink(const Handler: TPS2GSFrameEvent);
begin
  DrainHigh;
  FInternalSink := False;
  FOnFrame := Handler;
end;

procedure TPS2GS.SetInternalSink(const Handler: TPS2GSFrameEvent);
begin
  SetPublicSink(Handler);
  FInternalSink := Assigned(Handler);
end;

constructor TPS2GS.Create;
begin
  inherited Create;
  FRaster := TPS2GSRaster.Create;
  FRaster.OnSignal := CheckInterrupt;
  Reset;
end;

destructor TPS2GS.Destroy;
begin
  DrainHigh;
  FRaster.Free;
  FComposer.Free;
  inherited;
end;

procedure TPS2GS.Reset;
begin
  DrainHigh;
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  PMODE := 0;
  SMODE1 := 0;
  SMODE2 := 0;
  SRFSH := 0;
  SYNCH1 := 0;
  SYNCH2 := 0;
  SYNCV := 0;
  DISPFB1 := 0;
  DISPLAY1 := 0;
  DISPFB2 := 0;
  DISPLAY2 := 0;
  EXTBUF := 0;
  EXTDATA := 0;
  EXTWRITE := 0;
  BGCOLOR := 0;
  CSR := $551B0000 or 8;
  IMR := $FF00;
  BUSDIR := 0;
  SIGLBLID := 0;
  OddField := False;
  FRaster.Reset;
  if FComposer <> nil then
    FComposer.Finish;
  FFrameSurface := nil;
  FFrameWidth := 640;
  FFrameHeight := 448;
  FNativeFrameWidth := FFrameWidth;
  FNativeFrameHeight := FFrameHeight;
  SetLength(FFrame, FFrameWidth * FFrameHeight);
  FillChar(FFrame[0], Length(FFrame) * 4, 0);
end;

procedure TPS2GS.CheckInterrupt;
begin
  // CSR bits 0..4 (SIGNAL, FINISH, HSINT, VSINT, EDWINT) against IMR bits 8..12.
  if FRaster.SignalPending then
    CSR := CSR or 1;
  if FRaster.FinishPending then
    CSR := CSR or 2;
  var Pending := (CSR and $1F) and not ((IMR shr 8) and $1F);
  if (Pending <> 0) and Assigned(FOnInterrupt) and not FInterruptsQuiet then
    FOnInterrupt;
end;

function TPS2GS.Read(Address: Cardinal; Size: Integer): UInt64;
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  var Shift := (Address and 7) * 8;
  var V: UInt64;
  case Address and $FFF8 of
    $1000:
      begin
        V := CSR and not UInt64($2000);
        if OddField then
          V := V or $2000;
        if FRaster.SignalPending then
          V := V or 1;
        if FRaster.FinishPending then
          V := V or 2;
      end;
    $1010:
      V := IMR;
    $1040:
      V := BUSDIR;
    $1080:
      V := FRaster.SigLblId;
  else
    V := 0;
  end;
  Result := V shr Shift;
end;

procedure TPS2GS.Write(Address: Cardinal; Value: UInt64; Size: Integer);
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  if Size = 4 then
  begin
    // 32-bit halves of the 64-bit registers.
    var Old := Read(Address and not 7, 8);
    if (Address and 4) <> 0 then
      Value := (Old and $FFFFFFFF) or (Value shl 32)
    else
      Value := (Old and $FFFFFFFF00000000) or (Value and $FFFFFFFF);
    if (Address and $FFF8) = $1000 then
    begin
      // CSR: only the low half acts; FIELD etc. read-only.
      if (Address and 4) <> 0 then
        Exit;
    end;
  end;
  case Address and $FFF8 of
    $0000:
      PMODE := Value;
    $0010:
      begin
        SMODE1 := Value;
        // CMOD (bits 13-14): 2 NTSC, 3 PAL; other values (VESA, HDTV) leave
        // the field timing.
        if InterlaceFromSMODE2 and Assigned(OnVideoMode) and (((Value shr 13) and 3) >= 2) then
          OnVideoMode(((Value shr 13) and 3) = 3);
      end;
    $0020:
      begin
        SMODE2 := Value;
        if InterlaceFromSMODE2 then
          Interlaced := (Value and 1) <> 0;
      end;
    $0030:
      SRFSH := Value;
    $0040:
      SYNCH1 := Value;
    $0050:
      SYNCH2 := Value;
    $0060:
      SYNCV := Value;
    $0070:
      DISPFB1 := Value;
    $0080:
      DISPLAY1 := Value;
    $0090:
      DISPFB2 := Value;
    $00A0:
      DISPLAY2 := Value;
    $00B0:
      EXTBUF := Value;
    $00C0:
      EXTDATA := Value;
    $00D0:
      EXTWRITE := Value;
    $00E0:
      BGCOLOR := Value;
    $1000:
      begin
        // Writing 1 clears the event bits; RESET (bit 9) resets the GS.
        if (Value and 1) <> 0 then
          FRaster.ClearSignal;
        if (Value and 2) <> 0 then
          FRaster.ClearFinish;
        CSR := CSR and not (Value and $1F);
        if (Value and $200) <> 0 then
        begin
          FRaster.ClearSignal;
          FRaster.ClearFinish;
          CSR := CSR and not UInt64($1F);
        end;
        CheckInterrupt;
      end;
    $1010:
      begin
        IMR := Value and $7F00;
        CheckInterrupt;
      end;
    $1040:
      BUSDIR := Value and 1;
    $1080:
      FRaster.SigLblId := Value;
  end;
end;

procedure TPS2GS.WriteRegister(Index: Integer; Value: UInt64);
begin
  FRaster.WriteRegister(Index, Value);
  if FRaster.SignalPending or FRaster.FinishPending then
    CheckInterrupt;
end;

function TPS2GS.WriteInterrupts: Boolean;
begin
  if not (FRaster.SignalPending or FRaster.FinishPending) or not Assigned(FOnInterrupt) then
    Exit(False);
  var C := CSR;
  if FRaster.SignalPending then
    C := C or 1;
  if FRaster.FinishPending then
    C := C or 2;
  Result := (((C and $1F) and not ((IMR shr 8) and $1F)) <> 0) and
    not (Assigned(FInterruptRaised) and FInterruptRaised());
end;

procedure TPS2GS.WriteImage(const Data: TPS2Reg128);
begin
  FRaster.WriteImage(Data);
end;

function TPS2GS.ReadImage(out Data: TPS2Reg128): Boolean;
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  Result := FRaster.ReadImage(Data);
end;

function TPS2GS.WriteImageRun(Data: PByte; Count: Integer): Integer;
begin
  Result := FRaster.WriteImageRun(Data, Count);
end;

procedure TPS2GS.VBlank;
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  if Interlaced then
    OddField := not OddField
  else
    OddField := False;
  CSR := CSR or 8;
  BuildFrame;
  CheckInterrupt;
end;

procedure TPS2GS.HBlank;
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  CSR := CSR or 4;
  CheckInterrupt;
end;

class procedure TPS2GS.CircuitSize(const D: TPS2GSDisplay; N: Integer; out W, H, DX, DY, MagH: Integer);
begin
  var R := D.DISPLAY1;
  if N = 2 then
    R := D.DISPLAY2;
  DX := Integer(R and $FFF);
  DY := Integer((R shr 12) and $7FF);
  MagH := Integer((R shr 23) and $F) + 1;
  var MagV := Integer((R shr 27) and 3) + 1;
  W := (Integer((R shr 32) and $FFF) + 1) div MagH;
  H := (Integer((R shr 44) and $7FF) + 1) div MagV;
  if W <= 0 then
    W := 1;
  if H <= 0 then
    H := 1;
  if W > 1024 then
    W := 1024;
  if H > 1024 then
    H := 1024;
  // Interlaced frame mode (SMODE2 INT and FFMD) reads every line of a buffer
  // holding one field: half the lines DISPLAY counts. Field mode reads every
  // other line of a full frame per field; both fields together are the
  // frame as it is in memory, which is what is shown.
  if D.Interlaced and ((D.SMODE2 and 3) = 3) then
    H := H div 2;
end;

// The pages circuit N reads.
class procedure TPS2GS.CircuitPages(const D: TPS2GSDisplay; N: Integer; var Pages: TPS2GSPages);
begin
  var W, H, X, Y, M: Integer;
  CircuitSize(D, N, W, H, X, Y, M);
  var FB := D.DISPFB1;
  if N = 2 then
    FB := D.DISPFB2;
  var DBX := Integer((FB shr 32) and $7FF);
  var DBY := Integer((FB shr 43) and $7FF);
  AddRectPages(Pages, Cardinal(FB and $1FF) * 32, Cardinal((FB shr 9) and $3F), Cardinal((FB shr 15) and $1F), DBX, DBY,
    DBX + W - 1, DBY + H - 1);
end;

class procedure TPS2GS.ReadCircuit(const D: TPS2GSDisplay; Memory: TPS2GSMemory; N, W, H: Integer; out Pixels: TArray<Cardinal>);
begin
  SetLength(Pixels, W * H);
  if H = 0 then
    Exit;
  var FB := D.DISPFB1;
  if N = 2 then
    FB := D.DISPFB2;
  var FBP := Cardinal(FB and $1FF) * 2048;
  var FBW := Cardinal((FB shr 9) and $3F) * 64;
  var PSM := Integer((FB shr 15) and $1F);
  var DBX := Integer((FB shr 32) and $7FF);
  var DBY := Integer((FB shr 43) and $7FF);
  for var Y := 0 to H - 1 do
    Memory.ReadDisplayRow(PSM, FBP, FBW, DBX, DBY + Y, @Pixels[Y * W], W);
end;

// The circuits Compose reads: circuit 2 not under an opaque circuit 1
// covering the picture, nor where it shows circuit 1's very rectangle.
class procedure TPS2GS.CircuitsRead(const D: TPS2GSDisplay; out Read1, Read2, Direct: Boolean);
begin
  var En1 := (D.PMODE and 1) <> 0;
  var En2 := (D.PMODE and 2) <> 0;
  Read1 := En1;
  Read2 := False;
  // A single circuit must cover the entire picture without PMODE mixing.
  var Fixed := (D.PMODE and $20) <> 0;
  var Opaque := (Fixed and (((D.PMODE shr 8) and $FF) >= 128)) or
    (not Fixed and (Integer((D.DISPFB1 shr 15) and $1F) in [PSMCT32, PSMCT24]));
  Direct := (En1 and Opaque) or (not En1 and En2 and ((D.PMODE and $80) = 0));
  if not En2 then
    Exit;
  var W1, H1, X1, Y1, M1, W2, H2, X2, Y2, M2: Integer;
  W1 := 0;
  H1 := 0;
  X1 := 0;
  Y1 := 0;
  M1 := 1;
  if En1 then
    CircuitSize(D, 1, W1, H1, X1, Y1, M1);
  CircuitSize(D, 2, W2, H2, X2, Y2, M2);
  var W := Max(W1, W2);
  var H := Max(H1, H2);
  var OX1 := 0;
  var OY1 := 0;
  if En1 then
  begin
    var MinX := Min(X1 div M1, X2 div M2);
    var MinY := Min(Y1, Y2);
    OX1 := X1 div M1 - MinX;
    OY1 := Y1 - MinY;
  end;
  var OpaqueFront := En1 and (OX1 = 0) and (OY1 = 0) and (W1 = W) and (H1 = H) and Opaque;
  if En1 then
    Direct := OpaqueFront;
  Read2 := not OpaqueFront and not (En1 and (D.DISPFB1 = D.DISPFB2) and (W1 = W2) and (H1 = H2));
end;

procedure TPS2GS.PostHighCut(const D: TPS2GSDisplay; const Pages: TPS2GSPages; Number: Int64; Scale: Integer; First, Direct: Boolean; CSR: Cardinal);
begin
  var Display := D;
  var Field := Number;
  var S := Scale;
  var Word := CSR;
  var Circuit := 2 - Ord(First);
  var WantSurface := Direct;
  if FComposer = nil then
    FComposer := TPS2GSComposer.Create(Self);
  var Composer := FComposer;
  Inc(FHighPosted);
  FRaster.QueueHighCut(
    Pages,
    procedure(Owner: TPS2GSRaster; Memory: TPS2GSMemory; Certified: Boolean)
    begin
      var Prior := DisplayControlWord;
      RestoreDisplayWord(Word);
      try
        var W, H, X, Y, M: Integer;
        CircuitSize(Display, Circuit, W, H, X, Y, M);
        var FB := Display.DISPFB1;
        if Circuit = 2 then
          FB := Display.DISPFB2;
        var P, P1, P2: TArray<Cardinal>;
        var Surface: IEmulationVideoSurface;
        var Output: PEmulationVideoSurface := nil;
        if WantSurface then
          Output := @Surface;
        Owner.HighCutPixels(
          Circuit,
          Cardinal(FB and $1FF) * 32,
          Cardinal((FB shr 9) and $3F),
          Cardinal((FB shr 15) and $1F),
          Integer((FB shr 32) and $7FF),
          Integer((FB shr 43) and $7FF),
          W,
          H,
          P,
          Certified,
          Output
        );
        if Circuit = 1 then
          P1 := P
        else
          P2 := P;
        // The internal sink receives the real status left by the circuit
        // read. No predicted precision bit is installed on either worker.
        var NativePages := Default(TPS2GSPages);
        if (Surface = nil) and (Length(P) <> W * H * S * S) then
        begin
          CircuitPages(Display, Circuit, NativePages);
          // The ordered HLE cut can leave the display on the device.
          // Only the native composition fallback consumes these CPU pages.
          Owner.MemoryFor(NativePages);
        end;
        Composer.PostPixels(Display, NativePages, Memory, Field, S, DisplayControlWord, P1, P2, True, Surface, True);
      finally
        RestoreDisplayWord(Prior);
      end;
    end);
end;

procedure TPS2GS.BuildFrame;
begin
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  var D: TPS2GSDisplay;
  {$IFDEF VULKAN_PRESENT}
  if FInternalSink and not FScanoutTried and (FRaster.DisplayLUID <> 0) then
  begin
    FScanoutTried := True;
    FScanout := FRaster.CreateDisplayScanout(GSScanShader, SizeOf(TGSScanParams));
  end;
  {$ENDIF}
  D.PMODE := PMODE;
  D.SMODE2 := SMODE2;
  D.DISPFB1 := DISPFB1;
  D.DISPLAY1 := DISPLAY1;
  D.DISPFB2 := DISPFB2;
  D.DISPLAY2 := DISPLAY2;
  D.BGCOLOR := BGCOLOR;
  D.Interlaced := Interlaced;
  D.PAL := PAL;
  // The pages of the circuits read.
  var Pages: TPS2GSPages;
  FillChar(Pages, SizeOf(Pages), 0);
  var Read1, Read2, Direct: Boolean;
  CircuitsRead(D, Read1, Read2, Direct);
  Direct := Direct and FInternalSink and FRaster.HLE and (FRaster.DisplayLUID <> 0);
  if Read1 then
    CircuitPages(D, 1, Pages);
  if Read2 then
    CircuitPages(D, 2, Pages);
  var Scale := FRaster.FrameScale;
  var AsyncHigh :=
    OrderedDisplaySupported
    and ClosedDisplayScope
    and FInternalSink
    and FRaster.Async
    and ((Scale > 1) or Direct)
    and (Read1 xor Read2)
    and ((DisplayControlWord and $1F80) = $1F80);
  if FWasAsync and not AsyncHigh then
    DrainHigh;
  if AsyncHigh and (not FWasAsync or (FHighPosted - TInterlocked.Read(FHighDone) >= 2)) then
  begin
    SyncFrame;
    if FComposer <> nil then
      FComposer.Finish;
  end;
  FWasAsync := AsyncHigh;
  if ((Scale > 1) or Direct) and not AsyncHigh then
  begin
    SyncFrame;
    if FComposer <> nil then
      FComposer.Finish;
  end;
  var NativeContext := (Scale = 1) and OrderedDisplaySupported and FInternalSink;
  var NativeWord: Cardinal := 0;
  if NativeContext then
    NativeWord := DisplayControlWord;
  var NativeHere := NativeContext and ((NativeWord and $1F80) <> $1F80);
  if NativeHere then
    FinishDisplay;
  Inc(FFramesQueued);
  var Number := FrameNumber;
  if AsyncHigh then
  begin
    PostHighCut(D, Pages, Number, Scale, Read1, Direct, DisplayControlWord);
    Exit;
  end;
  if (Scale > 1) or Direct then
  begin
    // Try the retained images before materializing any native pages.
    var Memory := FRaster.MemoryFor(Pages, True, True);
    var Missing := Default(TPS2GSPages);
    var P1, P2: TArray<Cardinal>;
    var Surface: IEmulationVideoSurface;
    var Output: PEmulationVideoSurface := nil;
    if Direct then
      Output := @Surface;
    for var N := 1 to 2 do
      if ((N = 1) and Read1) or ((N = 2) and Read2) then
      begin
        var W, H, X, Y, M: Integer;
        CircuitSize(D, N, W, H, X, Y, M);
        var FB := D.DISPFB1;
        if N = 2 then
          FB := D.DISPFB2;
        var Pixels: TArray<Cardinal>;
        FRaster.ReadHLECircuit(
          N,
          Cardinal(FB and $1FF) * 32,
          Cardinal((FB shr 9) and $3F),
          Cardinal((FB shr 15) and $1F),
          Integer((FB shr 32) and $7FF),
          Integer((FB shr 43) and $7FF),
          W,
          H,
          Pixels,
          Output
        );
        if (Surface = nil) and (Length(Pixels) <> W * H * Scale * Scale) then
          CircuitPages(D, N, Missing);
        if N = 1 then
          P1 := Pixels
        else
          P2 := Pixels;
      end;
    for var Mask in Missing do
      if Mask <> 0 then
      begin
        Memory := FRaster.MemoryFor(Missing);
        Break;
      end;
    ComposePixels(D, Memory, Number, Scale, P1, P2, Surface);
    Exit;
  end;
  // No GS worker: the picture now, here. (After pictures still being built
  // from snapshots.)
  if not FRaster.Async or NativeHere then
  begin
    if FComposer <> nil then
      FComposer.Finish;
    Compose(D, FRaster.MemoryFor(Pages), Number);
    Exit;
  end;
  if FComposer = nil then
    FComposer := TPS2GSComposer.Create(Self);
  var Composer := FComposer;
  // The pages drawn already: copied here (the worker, often the busier,
  // goes on); else by the worker once it has drawn them.
  if (TInterlocked.Read(FWorkerCopied) = FWorkerFrames) and FRaster.PagesDrawn(Pages) then
  begin
    Composer.Post(D, Pages, FRaster.MemoryFor(Pages), Number, NativeWord, NativeContext);
    Exit;
  end;
  Inc(FWorkerFrames);
  FRaster.QueueRead(
    Pages,
    procedure(Memory: TPS2GSMemory)
    begin
      Composer.Post(D, Pages, Memory, Number, NativeWord, NativeContext);
      TInterlocked.Increment(FWorkerCopied);
    end);
end;

procedure TPS2GS.Compose(const D: TPS2GSDisplay; Memory: TPS2GSMemory; Number: Int64);
begin
  ComposePixels(D, Memory, Number, 1, nil, nil, nil);
end;

procedure TPS2GS.ComposePixels(const D: TPS2GSDisplay; Memory: TPS2GSMemory; Number: Int64; Scale: Integer; const High1, High2: TArray<Cardinal>; const Surface: IEmulationVideoSurface);
var
  Pixels: TArray<Cardinal>;

  procedure Publish(const Output: IEmulationVideoSurface; W, H: Integer);
  begin
    FFrameSurface := Output;
    FFrame := Pixels;
    FFrameWidth := W;
    FFrameHeight := H;
    FNativeFrameWidth := W div Scale;
    FNativeFrameHeight := H div Scale;
    FPresentedPAL := D.PAL;
    // (After the picture: the emulation thread reads it once it sees this.)
    TInterlocked.Exchange(FFramesBuilt, FFramesBuilt + 1);
    if Assigned(FOnFrame) then
      FOnFrame(Pixels, W, H, Number);
  end;

  {$IFDEF VULKAN_PRESENT}
  function Scanout(W, H, W1, H1, X1, Y1, W2, H2, X2, Y2: Integer): Boolean;
  var
    P: TGSScanParams;
    Pages: TPS2GSPages;
    Words: Integer;

    procedure Source(var C: TGSScanCircuit; N, Width, Height, X, Y: Integer; FB: UInt64; const Detail: TArray<Cardinal>);
    begin
      if (Width <= 0) or (Height <= 0) then
        Exit;
      C.Width := Width * Scale;
      C.Height := Height * Scale;
      C.Left := X * Scale;
      C.Top := Y * Scale;
      C.FB := Integer(FB and $FFFFF);
      C.DBX := Integer((FB shr 32) and $7FF);
      C.DBY := Integer((FB shr 43) and $7FF);
      C.Base := -1;
      if Length(Detail) = C.Width * C.Height then
      begin
        C.Base := Words;
        Inc(Words, Length(Detail));
      end
      else
        CircuitPages(D, N, Pages);
    end;

  begin
    Result := False;
    if (FScanout = nil) or not FInternalSink then
      Exit;
    P := Default(TGSScanParams);
    P.Width := W * Scale;
    P.Height := H * Scale;
    P.Scale := Scale;
    P.Lines := 1 + Ord(H < 300);
    P.Mode := Integer(D.PMODE and $FFFF);
    var BG := Integer(D.BGCOLOR and $FFFFFF);
    P.Background := ((BG and $FF) shl 16) or (BG and $FF00) or (BG shr 16);
    Pages := Default(TPS2GSPages);
    Words := GSScanHeaderWords;
    Source(P.Front, 1, W1, H1, X1, Y1, D.DISPFB1, High1);
    var Same := (D.DISPFB1 = D.DISPFB2) and (W1 = W2) and (H1 = H2);
    if Same then
    begin
      P.Back := P.Front;
      P.Back.Left := X2 * Scale;
      P.Back.Top := Y2 * Scale;
    end
    else
      Source(P.Back, 2, W2, H2, X2, Y2, D.DISPFB2, High2);

    var Output := RenderGSScanout(FScanout, P, Pages, Memory.Data, High1, High2, nil);
    if Output = nil then
      Exit;
    Publish(Output, P.Width, P.Height);
    Result := True;
  end;
  {$ENDIF}

  procedure Circuit(N, W, H: Integer; const High: TArray<Cardinal>; out Result: TArray<Cardinal>);
  begin
    if Length(High) = W * H * Scale * Scale then
    begin
      Result := High;
      Exit;
    end;
    var Native: TArray<Cardinal>;
    ReadCircuit(D, Memory, N, W, H, Native);
    if Scale = 1 then
    begin
      Result := Native;
      Exit;
    end;
    // CPU-written or reinterpreted surfaces have only native detail.
    SetLength(Result, W * H * Scale * Scale);
    if DisplayRows and (W > 0) then
    begin
      for var Y := 0 to H - 1 do
      begin
        var Row := @Result[Y * Scale * W * Scale];
        for var X := 0 to W - 1 do
        begin
          var C := Native[Y * W + X];
          for var SX := 0 to Scale - 1 do
            PCardinal(Row)[X * Scale + SX] := C;
        end;
        for var SY := 1 to Scale - 1 do
          Move(Row^, Result[(Y * Scale + SY) * W * Scale], W * Scale * 4);
      end;
      Exit;
    end;
    for var Y := 0 to H * Scale - 1 do
      for var X := 0 to W * Scale - 1 do
        Result[Y * W * Scale + X] := Native[(Y div Scale) * W + X div Scale];
  end;

begin
  // Circuit 2 (background) then circuit 1, blended per PMODE.
  var PMODE := D.PMODE;
  var En1 := (PMODE and 1) <> 0;
  var En2 := (PMODE and 2) <> 0;
  var W := FNativeFrameWidth;
  var H := FNativeFrameHeight;
  if Surface <> nil then
  begin
    var X, Y, M: Integer;
    CircuitSize(D, 2 - Ord(En1), W, H, X, Y, M);
    W := W * Scale;
    H := H * Scale;
  end
  else if not En1 and not En2 then
  begin
    {$IFDEF VULKAN_PRESENT}
    if Scanout(W, H, 0, 0, 0, 0, 0, 0, 0, 0) then
      Exit;
    {$ENDIF}
    // Black, the size as it was.
    W := W * Scale;
    H := H * Scale;
    SetLength(Pixels, W * H);
  end
  else
  begin
    var P1, P2: TArray<Cardinal>;
    var W1, H1, X1, Y1, M1, W2, H2, X2, Y2, M2: Integer;
    W1 := 0;
    H1 := 0;
    W2 := 0;
    H2 := 0;
    X1 := 0;
    Y1 := 0;
    X2 := 0;
    Y2 := 0;
    M1 := 1;
    M2 := 1;
    if En1 then
      CircuitSize(D, 1, W1, H1, X1, Y1, M1);
    if En2 then
      CircuitSize(D, 2, W2, H2, X2, Y2, M2);
    W := Max(W1, W2);
    H := Max(H1, H2);
    // Offsets between the circuits (in output pixels).
    var OX1 := 0;
    var OY1 := 0;
    var OX2 := 0;
    var OY2 := 0;
    if En1 and En2 then
    begin
      var MinX := Min(X1 div M1, X2 div M2);
      var MinY := Min(Y1, Y2);
      OX1 := X1 div M1 - MinX;
      OX2 := X2 div M2 - MinX;
      OY1 := Y1 - MinY;
      OY2 := Y2 - MinY;
    end;
    var AlphaFixed := (PMODE and $20) <> 0;
    var ALP := Integer((PMODE shr 8) and $FF);
    var Slbg := (PMODE and $80) <> 0;
    // An opaque foreground covering the entire output cannot expose circuit
    // 2 or the background. 32/24-bit ReadPixel always returns opaque alpha;
    // 16-bit and unknown formats still require the fixed-alpha proof.
    var FrontPSM := Integer((D.DISPFB1 shr 15) and $1F);
    var OpaqueFront :=
      En1
      and (OX1 = 0)
      and (OY1 = 0)
      and (W1 = W)
      and (H1 = H)
      and ((AlphaFixed and (ALP >= 128)) or (not AlphaFixed and (FrontPSM in [PSMCT32, PSMCT24])));
    {$IFDEF VULKAN_PRESENT}
    if OpaqueFront or Slbg then
    begin
      if Scanout(W, H, W1, H1, OX1, OY1, 0, 0, 0, 0) then
        Exit;
    end
    else if Scanout(W, H, W1, H1, OX1, OY1, W2, H2, OX2, OY2) then
      Exit;
    {$ENDIF}
    if En1 then
      Circuit(1, W1, H1, High1, P1);
    if En2 and not OpaqueFront then
      // Identical source rectangles remain identical even when the circuits
      // have different output offsets or magnification.
      if En1 and (D.DISPFB1 = D.DISPFB2) and (W1 = W2) and (H1 = H2) then
        P2 := P1
      else
        Circuit(2, W2, H2, High2, P2);
    W := W * Scale;
    H := H * Scale;
    W1 := W1 * Scale;
    H1 := H1 * Scale;
    W2 := W2 * Scale;
    H2 := H2 * Scale;
    OX1 := OX1 * Scale;
    OY1 := OY1 * Scale;
    OX2 := OX2 * Scale;
    OY2 := OY2 * Scale;
    if DisplayRows and (Scale > 1) then
      Pixels := FScanBank.Acquire(W * H)
    else
      SetLength(Pixels, W * H);
    if DisplayRows and (Scale > 1) and OpaqueFront and (Length(Pixels) > 0) then
      DisplayRGB(@P1[0], @Pixels[0], Length(Pixels))
    else if OpaqueFront then
      for var I := 0 to Length(Pixels) - 1 do
      begin
        var Color := P1[I];
        Pixels[I] := $FF000000 or ((Color and $FF) shl 16) or (Color and $FF00) or ((Color shr 16) and $FF);
      end
    else
    begin
      var BG := Cardinal(D.BGCOLOR and $FFFFFF);
      var BGPixel := $FF000000 or ((BG and $FF) shl 16) or (BG and $FF00) or ((BG shr 16) and $FF);
      for var Y := 0 to H - 1 do
        for var X := 0 to W - 1 do
        begin
          var Back := BGPixel;
          if En2 and not Slbg then
          begin
            var SX := X - OX2;
            var SY := Y - OY2;
            if (SX >= 0) and (SY >= 0) and (SX < W2) and (SY < H2) then
              Back := P2[SY * W2 + SX];
          end;
          var out := Back;
          if En1 then
          begin
            var SX := X - OX1;
            var SY := Y - OY1;
            if (SX >= 0) and (SY >= 0) and (SX < W1) and (SY < H1) then
            begin
              var F := P1[SY * W1 + SX];
              var A := ALP;
              if not AlphaFixed then
                A := Integer(F shr 24);
              if A >= 128 then
                out := F
              else
              begin
                var R := ((Integer(F and $FF) * A) + Integer(Back and $FF) * (128 - A)) shr 7;
                var G := ((Integer((F shr 8) and $FF) * A) + Integer((Back shr 8) and $FF) * (128 - A)) shr 7;
                var B := ((Integer((F shr 16) and $FF) * A) + Integer((Back shr 16) and $FF) * (128 - A)) shr 7;
                out := Cardinal(R) or (Cardinal(G) shl 8) or (Cardinal(B) shl 16);
              end;
            end;
          end;
          // GS pixels are R in bits 0..7; output ARGB.
          Pixels[Y * W + X] := $FF000000 or ((out and $FF) shl 16) or (out and $FF00) or ((out shr 16) and $FF);
        end;
    end;
  end;
  Publish(Surface, W, H);
end;

procedure TPS2GS.FinishDisplay;
begin
  // FFramesBuilt is published before the sink returns. A timeline change
  // must also finish queued VRAM copies and the sink itself.
  DrainHigh;
  if TInterlocked.Read(FWorkerCopied) <> FWorkerFrames then
    FRaster.FinishReads;
  if FComposer <> nil then
    FComposer.Finish;
end;

procedure TPS2GS.SyncFrame;
begin
  DrainHigh;
  if TInterlocked.Read(FFramesBuilt) = FFramesQueued then
    Exit;
  if TInterlocked.Read(FWorkerCopied) <> FWorkerFrames then
    FRaster.FinishReads;
  if FComposer <> nil then
    FComposer.Finish;
end;

{ TPS2GSComposer }

constructor TPS2GSComposer.Create(GS: TPS2GS);
begin
  FGS := GS;
  FSnapshots[0] := TPS2GSMemory.Create;
  FSnapshots[1] := TPS2GSMemory.Create;
  FWork := TEvent.Create(nil, False, False, '');
  FFinished := TEvent.Create(nil, False, False, '');
  inherited Create(False);
  {$IFDEF MSWINDOWS}
  // (The emulation threads first: a picture may be shown a little later.)
  Priority := tpLower;
  {$ENDIF}
end;

destructor TPS2GSComposer.Destroy;
begin
  Terminate;
  FWork.SetEvent;
  inherited;
  FWork.Free;
  FFinished.Free;
  FSnapshots[0].Free;
  FSnapshots[1].Free;
end;

procedure TPS2GSComposer.Post(const Display: TPS2GSDisplay; const Pages: TPS2GSPages; Memory: TPS2GSMemory; Number: Int64; Word: Cardinal; WithWord: Boolean);
begin
  PostPixels(Display, Pages, Memory, Number, 1, Word, nil, nil, WithWord);
end;

procedure TPS2GSComposer.PostPixels(const Display: TPS2GSDisplay; const Pages: TPS2GSPages; Memory: TPS2GSMemory; Number: Int64; Scale: Integer; Word: Cardinal; const High1, High2: TArray<Cardinal>; WithWord: Boolean; const Surface: IEmulationVideoSurface; OrderedCut: Boolean);
begin
  // (The snapshot this one takes was the one before last's: done by now,
  // nearly always.)
  while FPosted - TInterlocked.Read(FDone) >= 2 do
    FFinished.WaitFor(1);
  CheckFailure;
  var K := Integer(FPosted and 1);
  var Source := Memory.Data;
  var Target := FSnapshots[K].Data;
  for var P := 0 to 511 do
    if (Pages[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
      Move(Source[P * 8192], Target[P * 8192], 8192);
  FJobs[K].Display := Display;
  FJobs[K].Number := Number;
  FJobs[K].WithWord := WithWord;
  FJobs[K].Scale := Scale;
  FJobs[K].Word := Word;
  FJobs[K].High1 := High1;
  FJobs[K].High2 := High2;
  FJobs[K].Surface := Surface;
  FJobs[K].OrderedCut := OrderedCut;
  TInterlocked.Increment(FPosted);
  FWork.SetEvent;
end;

procedure TPS2GSComposer.Finish;
begin
  while TInterlocked.Read(FDone) < TInterlocked.Read(FPosted) do
    FFinished.WaitFor(1);
  CheckFailure;
end;

procedure TPS2GSComposer.CheckFailure;
begin
  if TInterlocked.CompareExchange(FFailed, 0, 0) = 1 then
    raise Exception.Create('GS composer thread: ' + FFailure);
end;

procedure TPS2GSComposer.Execute;
begin
  while True do
  begin
    while not Terminated and (TInterlocked.Read(FDone) >= TInterlocked.Read(FPosted)) do
      FWork.WaitFor(INFINITE);
    if Terminated then
      Break;
    var K := Integer(FDone and 1);
    try
      if not FJobs[K].WithWord then
        FGS.Compose(FJobs[K].Display, FSnapshots[K], FJobs[K].Number)
      else
      begin
        var Previous := DisplayControlWord;
        RestoreDisplayWord(FJobs[K].Word);
        try
          if not FJobs[K].OrderedCut then
            FGS.Compose(FJobs[K].Display, FSnapshots[K], FJobs[K].Number)
          else
            FGS.ComposePixels(
              FJobs[K].Display,
              FSnapshots[K],
              FJobs[K].Number,
              FJobs[K].Scale,
              FJobs[K].High1,
              FJobs[K].High2,
              FJobs[K].Surface
            );
        finally
          RestoreDisplayWord(Previous);
        end;
      end;
    except
      on E: Exception do
        if TInterlocked.CompareExchange(FFailed, 2, 0) = 0 then
        begin
          FFailure := E.Message;
          TInterlocked.Exchange(FFailed, 1);
        end;
    end;
    FJobs[K].High1 := nil;
    FJobs[K].High2 := nil;
    FJobs[K].Surface := nil;
    if FJobs[K].OrderedCut then
      TInterlocked.Increment(FGS.FHighDone);
    TInterlocked.Increment(FDone);
    FFinished.SetEvent;
  end;
end;

function TPS2GS.GetFrame: TArray<Cardinal>;
begin
  SyncFrame;
  if (FFrameSurface <> nil) and (FFrame = nil) then
  begin
    // Snapshot previews use the original field, before line doubling.
    var Pixels := FFrameSurface.ReadPixels;
    var Lines := 1 + Ord(FNativeFrameHeight < 300);
    SetLength(FFrame, FFrameWidth * FFrameHeight);
    for var Y := 0 to FFrameHeight - 1 do
      Move(Pixels[Y * Lines * FFrameWidth], FFrame[Y * FFrameWidth], FFrameWidth * 4);
  end;
  Result := FFrame;
end;

function TPS2GS.GetFrameWidth: Integer;
begin
  SyncFrame;
  Result := FFrameWidth;
end;

function TPS2GS.GetFrameHeight: Integer;
begin
  SyncFrame;
  Result := FFrameHeight;
end;

procedure TPS2GS.SerializeState(State: TStateArchive);
begin
  DrainHigh;
  if Assigned(FBeforeAccess) then
    FBeforeAccess;
  State.Field(PMODE, SizeOf(PMODE));
  State.Field(SMODE1, SizeOf(SMODE1));
  State.Field(SMODE2, SizeOf(SMODE2));
  State.Field(SRFSH, SizeOf(SRFSH));
  State.Field(SYNCH1, SizeOf(SYNCH1));
  State.Field(SYNCH2, SizeOf(SYNCH2));
  State.Field(SYNCV, SizeOf(SYNCV));
  State.Field(DISPFB1, SizeOf(DISPFB1));
  State.Field(DISPLAY1, SizeOf(DISPLAY1));
  State.Field(DISPFB2, SizeOf(DISPFB2));
  State.Field(DISPLAY2, SizeOf(DISPLAY2));
  State.Field(EXTBUF, SizeOf(EXTBUF));
  State.Field(EXTDATA, SizeOf(EXTDATA));
  State.Field(EXTWRITE, SizeOf(EXTWRITE));
  State.Field(BGCOLOR, SizeOf(BGCOLOR));
  State.Field(CSR, SizeOf(CSR));
  State.Field(IMR, SizeOf(IMR));
  State.Field(BUSDIR, SizeOf(BUSDIR));
  State.Field(PAL, SizeOf(PAL));
  State.Field(Interlaced, SizeOf(Interlaced));
  State.Field(OddField, SizeOf(OddField));
  FRaster.SerializeState(State);
end;

end.

