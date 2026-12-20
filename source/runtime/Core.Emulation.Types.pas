unit Core.Emulation.Types;

interface

uses
  System.Classes, System.SysUtils, System.UITypes, System.Types,
  Core.RomMetadata;

{$SCOPEDENUMS ON}

const
  EmulatorMaxPlayers = 12;

type
  IEmulationRomMetadata = interface
    ['{EA16F7EE-6D7B-410D-96ED-0F0F05EAFC59}']
    function GetRomMetadata: IRomMetadata;
    property RomMetadata: IRomMetadata read GetRomMetadata;
  end;

  // Every frontend supplies the same logical pad.  A core can ignore buttons
  // which do not exist on its hardware.
  TEmulatorButton = (Up, Down, Left, Right, A, B, Select, Start, C, X, Y, Z, Mode);

  TEmulatorButtons = set of TEmulatorButton;

  TEmulatorAnalogPad = record
    Valid: Boolean;
    X, Y: SmallInt; // -32768..32767; zero is centered.
    LeftTrigger, RightTrigger: Byte;
  end;

  TEmulatorAnalogButtons = record
    Valid, Digital, Axes: TEmulatorButtons;
    Values: array[TEmulatorButton] of Byte;
  end;

  TEmulatorInput = record
    Buttons: TEmulatorButtons;
    Buttons3, Buttons4: TEmulatorButtons; // Additional adapter controllers.
    Buttons5, Buttons6, Buttons7, Buttons8: TEmulatorButtons; // SNES Multitap.
    Buttons2: TEmulatorButtons; // Second controller; ignored by single-player cores.
    Buttons9, Buttons10, Buttons11, Buttons12: TEmulatorButtons; // Two Saturn six-player taps.
    Analog: array[0..EmulatorMaxPlayers - 1] of TEmulatorAnalogPad;
    // Optional analog travel of digital bindings. Binary pad bits stay instant.
    AnalogButtons: array[0..EmulatorMaxPlayers - 1] of TEmulatorAnalogButtons;
    // Keyboard/on-screen commands are relative steering; real bindings stay absolute.
    RelativeButtons: array[0..EmulatorMaxPlayers - 1] of TEmulatorButtons;
    SteeringAutoCenter: Boolean;
    function PortButtons(Port: Integer): TEmulatorButtons;
    function ButtonAmount(Port: Integer; Button: TEmulatorButton): Single;
    function DigitalButton(Port: Integer; Button: TEmulatorButton): Boolean;
    procedure AliasButton(Source, Target: TEmulatorButton);
    class function LegacySize: Integer; static;
    class function TravelSize: Integer; static;
  end;

  IEmulatorConfig = interface
    ['{CDB768C2-70EE-4F51-AEFE-C59985CE04C9}']
    function GetAudioEnabled: Boolean;
    procedure SetAudioEnabled(const Value: Boolean);
    function GetAudioVolume: Single;
    procedure SetAudioVolume(const Value: Single);
    function GetFilter: string;
    procedure SetFilter(const Value: string);
    function GetScale: Integer;
    procedure SetScale(const Value: Integer);
    function GetFileName: string;
    procedure Load;
    procedure Save;
    property AudioEnabled: Boolean read GetAudioEnabled write SetAudioEnabled;
    property AudioVolume: Single read GetAudioVolume write SetAudioVolume;
    property Filter: string read GetFilter write SetFilter;
    property Scale: Integer read GetScale write SetScale;
    property FileName: string read GetFileName;
  end;

  // Settings UI can switch an existing core between platform and game files.
  IEmulatorConfigLocation = interface
    ['{22F96BD2-263D-4D2B-B017-033873289FEA}']
    procedure SetConfigFileName(const Value: string);
  end;

  // Pixels are premultiplied-alpha ARGB colors in row-major order.
  TEmulatorFrame = record
    Width: Integer;
    Height: Integer;
    Pixels: TArray<TAlphaColor>;
    FrameNumber: UInt64;
    // At the IEmulationCore boundary, this is the measured rate in host time.
    FramesPerSecond: Double;
  end;

  TVideoFrameFallback = reference to function: TArray<TAlphaColor>;

  // An immutable display frame. Legacy consumers and snapshot previews
  // request pixels explicitly, even after the renderer has been replaced.
  IEmulationVideoSurface = interface
    ['{33068267-1DF8-430D-8CC3-B89A308CBBDE}']
    function ReadPixels: TArray<TAlphaColor>;
  end;

  PEmulationVideoSurface = ^IEmulationVideoSurface;

  // A synchronous GPU pass whose result the guest or the next CPU pipeline
  // stage needs. Returning False leaves the caller free to run its CPU path.
  IEmulationRasterBatch = interface
    ['{48AFF208-C55C-48C0-BFFA-BE0AA8135F2A}']
    function Run(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes: Integer; var Output; OutputBytes: Integer): Boolean;
  end;

  // Optional persistent input for raster batches. A contiguous header is
  // followed by tightly packed rows, in increasing, disjoint destination
  // order. Offsets and lengths are in bytes. Only supplied data may be read.
  TEmulationRasterRange = record
    Destination, Count: Integer;
  end;

  IEmulationRasterRegions = interface
    ['{687009C3-98E3-4E4C-8E42-9C46A1B454B7}']
    function RunRegions(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; var Output; OutputBytes: Integer): Boolean;
  end;

  // A single consumer can poll or wait. The mapped bytes are read-only
  // and valid until the last reference to the job is released.
  IEmulationRasterJob = interface
    ['{16057F6B-F843-4084-A6BF-3679F5D64009}']
    function TryMap(Wait: Boolean; out Data: Pointer): Boolean;
  end;

  // Submit consumes the input before returning. Lane is a cache affinity
  // hint, not an ordering constraint. Nil means the caller must replay on CPU.
  IEmulationRasterQueue = interface
    ['{04A4BC91-A608-4CE7-9DD9-2C7646CD6F34}']
    function Submit(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, Lane: Integer): IEmulationRasterJob;
  end;

  // Ordered dispatches share device-local storage. Input[0..HeaderBytes)
  // is read-only at binding 1. The remaining bytes initialize the scratch
  // tail of binding 0, after the OutputBytes returned by a single map.
  // Params points at Size bytes per pass, consumed before Submit returns.
  TEmulationRasterPass = record
    Width, Height: Integer;
    Params: Pointer;
  end;

  IEmulationRasterPasses = interface
    ['{AE94C39F-03A5-4A70-B828-E9BF176E6C7D}']
    function SubmitPasses(const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, OutputBytes, Lane: Integer): IEmulationRasterJob;
  end;

  // Producer-thread scratch space for a packed guest framebuffer. An optional
  // previous field initializes the destination before the scanout dispatch.
  IEmulationScanout = interface
    ['{93212DDC-EB80-4706-B197-21573BE7D653}']
    function BeginUpload(Bytes: Integer): PByte;
    function Render(Width, Height: Integer; const Params; Size: Integer; const Previous: IEmulationVideoSurface = nil): IEmulationVideoSurface;
  end;

  // One presentation, including its layout and optional device-local source.
  // DirectId is a producer-local publication serial, never a guest frame number.
  // Every direct frame also supplies Pixels or a decoder for that same frame.
  TEmulationVideoFrame = record
    Frame: TEmulatorFrame;
    Regions: TArray<TRect>;
    DirectId: UInt64;
    LoadPixels: TVideoFrameFallback;
    // Optional lease for consumers that submit work beyond the direct callback.
    // The corresponding buffer remains immutable while this surface is held.
    DirectSurface: IEmulationVideoSurface;
    procedure ResolvePixels;
  end;

  // Independent display regions in the most recently published frame.
  // Post-processing must isolate their source pixels and temporal histories.
  IEmulationVideoRegions = interface
    ['{AF85F329-1830-4EBA-A4A7-76BE777F360E}']
    function GetVideoRegions: TArray<TRect>;
  end;

  // A guest can end normally while its adapter remains available for snapshots.
  IEmulationCompletion = interface
    ['{38231ED3-334E-4C30-8D61-2EA69D297CC2}']
    function IsFinished: Boolean;
  end;

  // Device warnings do not stop emulation; frontends may report them once.
  // Device warnings do not stop emulation; frontends may report them once.
  IEmulationAudioDiagnostics = interface
    ['{FB3848EA-CA1B-4D12-A7ED-1D31776921A6}']
    function TakeAudioError: string;
  end;

  // Pending guest navigation request. Frontends decide how to present or handle it.
  IEmulationExternalLinks = interface
    ['{A77FDA3C-9133-4BB2-8424-1D8C285CAC1B}']
    function TakeExternalLink: string;
  end;

  // Values are screen-space acceleration in g, including gravity. A missing
  // host sensor supplies zero; sensor input is independent of joypad input.
  // Relative host counts: X right, Y down. Buttons: bit 0 left, 1 right, 2 middle.
  // Frontends call once per input poll. Cores queue deltas; never replay per frame.
  IEmulationMouseInput = interface
    ['{B4BCB7D6-937B-4D82-8A03-B98D2DC22385}']
    procedure SendMouseDelta(DX, DY: Integer; Buttons: Byte);
  end;

  // Absolute aiming for light guns: the host pointer in frame pixels, Valid
  // False when it is off the picture. Frontends call once per input poll
  // while UsesPointer is true (mouse buttons arrive through IEmulationMouseInput).
  IEmulationPointerInput = interface
    ['{5E0B8C2A-3F7D-4A61-9B1E-2C4D8A7F6E30}']
    function GetUsesPointer: Boolean;
    procedure SetPointer(X, Y: Integer; Valid: Boolean);
    property UsesPointer: Boolean read GetUsesPointer;
  end;

  // Absolute contact events in the published frame's pixels, before any
  // platform-specific inverse display transform. Contact 0 is the primary
  // mouse/touch contact. Cancel must release state without activating a tap.
  TEmulationTouchPhase = (Down, Move, Up, Cancel);

  TEmulationTouchEvent = record
    Phase: TEmulationTouchPhase;
    Contact, X, Y: Integer;
  end;

  IEmulationTouchInput = interface
    ['{C4FF4237-71C1-4CA4-9B4C-655CC47E18A4}']
    function GetUsesTouch: Boolean;
    procedure SendTouch(const Event: TEmulationTouchEvent);
    property UsesTouch: Boolean read GetUsesTouch;
  end;

  IEmulationMotionInput = interface
    ['{1B7C1D32-86B7-4DCC-BD4B-20B1D41120A7}']
    function GetHasAccelerometer: Boolean;
    procedure SetAcceleration(X, Y: Double);
    property HasAccelerometer: Boolean read GetHasAccelerometer;
  end;

  // Rotation about the screen normal, normalized to 180 degrees per second.
  // Optional three-axis extension of IEmulationMotionInput.
  IEmulationMotionInput3D = interface
    ['{C5781AF3-009E-4AF7-9E25-61CB587BBDFE}']
    procedure SetAcceleration3D(X, Y, Z: Double; Available: Boolean);
  end;

  IEmulationRotationInput = interface
    ['{94335543-B087-4B1B-A26F-5AC933E13A21}']
    function GetHasGyroscope: Boolean;
    procedure SetRotation(Value: Double);
    property HasGyroscope: Boolean read GetHasGyroscope;
  end;

  // Motor duty since the previous read, 0..255; zero while paused/stopped.
  // Reading consumes the accumulated sample. Host effects belong
  // to the frontend; cores never call platform APIs from their worker thread.
  IEmulationRumbleOutput = interface
    ['{01F1B1AF-03D5-4DDE-AFBA-07744CA57D65}']
    function GetHasRumble: Boolean;
    function GetRumbleLevel: Byte;
    property HasRumble: Boolean read GetHasRumble;
    property RumbleLevel: Byte read GetRumbleLevel;
  end;

  TEmulationRumbleLevels = array[0..EmulatorMaxPlayers - 1] of Byte;

  // Read and consume all ports together. The frontend routes each level to its host device.
  IEmulationRumblePorts = interface
    ['{398B017E-7E70-427B-8832-5B0AE3F848C1}']
    procedure ReadRumbleLevels(out Levels: TEmulationRumbleLevels);
  end;

  // Frontend-thread API. Media changes are applied synchronously by the worker.
  IEmulationDiscControl = interface
    ['{3DC6D68E-C452-4CB1-862F-8FDDC606A9C1}']
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer; // -1 while the lid is open.
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    procedure EjectDisc;
  end;

  TEmulationAchievementRead = reference to function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;

  // Observer operations run on the emulation thread. The memory reader is valid only during Frame.
  IEmulationAchievementObserver = interface
    ['{ACF983F7-7E67-4804-947E-545E773B812B}']
    procedure Frame(const ReadMemory: TEmulationAchievementRead);
    procedure Reset;
    function CaptureProgress: TBytes;
    procedure RestoreProgress(const Data: TBytes);
  end;

  // Platform capability for identifying achievement media before a core is started.
  // The provider is used by a library worker and preserves the input position.
  IEmulationAchievementMedia = interface
    ['{136E8028-531E-4361-A92E-BDFBC5A3508B}']
    function GetConsoleId: Cardinal;
    function IsDisc: Boolean;
    function AcceptsROM(const SourceName: string; Input: TStream): Boolean;
    property ConsoleId: Cardinal read GetConsoleId;
  end;

  // Frontend-thread view of a core's currently mounted achievement media.
  IEmulationAchievementDisc = interface
    ['{EEF2BFDB-0F3B-4A8D-A538-1FE57CC71963}']
    function GetAchievementDiscLocation: string;
  end;

  IEmulationAchievements = interface
    ['{0044A383-D20C-424A-9E10-7719C0304C41}']
    function AchievementROM: TBytes;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
  end;

  // A loaded arcade set identified by its ROM catalog, including split sets.
  IEmulationArcadeAchievements = interface
    ['{331F0513-73F6-4DFC-8C01-AA644D91FF8F}']
    function AchievementSetName: string;
  end;

  // Inspect the mounted boot medium before the first frame, on the load worker.
  IEmulationMediaCheck = interface
    ['{C7725FC2-CE5F-4F4F-88F3-BB04090B42D7}']
    function BootVirusName: string;
  end;

  IEmulationSnapshotLocation = interface
    ['{E6C77DB0-6B7D-43F9-9C16-C9985DA992E9}']
    function GetSnapshotDirectory: string;
  end;

  // Optional nonblocking transport for cores whose state reconstruction is slow.
  // Status returns True while pending/running. All methods are frontend-thread safe.
  IEmulationSnapshotOperation = interface
    ['{A17F341E-C6D0-42BC-ACD5-BB427632C9B8}']
    procedure BeginSnapshot(const Name: string; Loading: Boolean);
    function SnapshotStatus(out Done, Total: UInt64; out Error: string): Boolean;
    procedure CancelSnapshot;
  end;

  // Optional, thread-safe metadata for controls actually used by a loaded game.
  // Settings use the platform's complete control set instead.
  IEmulationVirtualControls = interface
    ['{7DB70A11-8A90-4EA4-95E7-586D24CF66A7}']
    function GetVirtualButtons: TEmulatorButtons;
  end;

  // Called on the frontend thread after Config.Load. Workers receive copies
  // under their locks and apply hardware changes at frame boundaries.
  IEmulationLiveSettings = interface
    ['{EF393DA0-69D0-4CEA-86D3-23D9AF0F159E}']
    procedure ApplyLiveSettings;
  end;

  // Frontend-thread commands. Captions are translation keys; IDs are stable
  // within a core. Query again when opening the menu and before execution.
  TEmulationGameAction = record
    Id, Caption: string;
    Enabled: Boolean;
    GroupCaption: string; // Optional translation key for a shared submenu.
    Checked: Boolean;
  end;

  IEmulationGameActions = interface
    ['{044A3D71-354B-496A-9FF4-78FD523D1232}']
    function GetGameActions: TArray<TEmulationGameAction>;
    procedure ExecuteGameAction(const Id: string);
  end;

  IEmulationCore = interface
    ['{60C5F8B6-85D8-46F5-BA4D-0EC532A7E7F0}']
    function GetName: string;
    function GetSystemId: string;
    function GetSupportsSnapshots: Boolean;
    function GetHasCoinAcceptor: Boolean;
    procedure InsertCoin1;
    procedure InsertCoin2;
    procedure Start;
    procedure Stop;
    procedure Pause;
    procedure Resume;
    procedure Reset;
    procedure ClearInput;
    procedure SetKeyState(Code: UInt32; Pressed: Boolean);
    procedure SetGamepadInput(const Input: TEmulatorInput);
    // Read-only feedback for virtual controls. Call on the frontend thread,
    // just like the input setters; implementations synchronize with workers.
    function GetInputState: TEmulatorInput;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function GetConfig: IEmulatorConfig;
    property Name: string read GetName;
    property SystemId: string read GetSystemId;
    property SupportsSnapshots: Boolean read GetSupportsSnapshots;
    // Coin methods do nothing when the loaded ROM has no coin acceptor.
    property HasCoinAcceptor: Boolean read GetHasCoinAcceptor;
    property Config: IEmulatorConfig read GetConfig;
    function IsPaused: Boolean;
  end;

// The pool may overwrite an array only while no consumer owns it.
function EmulationBufferReferences(Data: Pointer): Integer; inline;

// Read a bounded byte range without invoking the guest bus or its devices.
function ReadAchievementMemoryBlock(Address: Cardinal; Buffer: PByte; Count: Cardinal; Memory: PByte; Size: Cardinal; ByteXor: Cardinal = 0): Cardinal; overload;

function ReadAchievementMemoryBlock(Address: Cardinal; Buffer: PByte; Count: Cardinal; const Memory: TBytes): Cardinal; overload;

implementation

procedure TEmulationVideoFrame.ResolvePixels;
begin
  if (Frame.Pixels = nil) and Assigned(LoadPixels) then
    Frame.Pixels := LoadPixels();
  LoadPixels := nil;
  DirectSurface := nil;
  DirectId := 0;
end;

function ReadAchievementMemoryBlock(Address: Cardinal; Buffer: PByte; Count: Cardinal; Memory: PByte; Size, ByteXor: Cardinal): Cardinal;
begin
  if (Address >= Size) or (Buffer = nil) or (Memory = nil) or (Count = 0) then
    Exit(0);
  Result := Size - Address;
  if Count < Result then
    Result := Count;
  if ByteXor = 0 then
    Move((Memory + Address)^, Buffer^, Result)
  else
    for var I: Cardinal := 0 to Result - 1 do
    begin
      var Index := (Address + I) xor ByteXor;
      if Index >= Size then
        Exit(I);
      Buffer[I] := Memory[Index];
    end;
end;

function ReadAchievementMemoryBlock(Address: Cardinal; Buffer: PByte; Count: Cardinal; const Memory: TBytes): Cardinal;
begin
  Result := ReadAchievementMemoryBlock(Address, Buffer, Count, Pointer(Memory), Length(Memory));
end;

function TEmulatorInput.PortButtons(Port: Integer): TEmulatorButtons;
begin
  case Port of
    0:
      Result := Buttons;
    1:
      Result := Buttons2;
    2:
      Result := Buttons3;
    3:
      Result := Buttons4;
    4:
      Result := Buttons5;
    5:
      Result := Buttons6;
    6:
      Result := Buttons7;
    7:
      Result := Buttons8;
    8:
      Result := Buttons9;
    9:
      Result := Buttons10;
    10:
      Result := Buttons11;
    11:
      Result := Buttons12;
  else
    Result := [];
  end;
end;

function TEmulatorInput.ButtonAmount(Port: Integer; Button: TEmulatorButton): Single;
begin
  if (Port >= 0) and (Port < EmulatorMaxPlayers) and (Button in AnalogButtons[Port].Valid) then
    Result := AnalogButtons[Port].Values[Button] / 255
  else
    Result := Ord(Button in PortButtons(Port));
end;

function TEmulatorInput.DigitalButton(Port: Integer; Button: TEmulatorButton): Boolean;
begin
  if (Port >= 0) and (Port < EmulatorMaxPlayers) and (Button in AnalogButtons[Port].Valid) then
    Result := Button in AnalogButtons[Port].Digital
  else
    Result := Button in PortButtons(Port);
end;

procedure TEmulatorInput.AliasButton(Source, Target: TEmulatorButton);
begin
  if Source in AnalogButtons[0].Valid then
  begin
    if not (Target in AnalogButtons[0].Valid) then
      AnalogButtons[0].Values[Target] := 255 * Ord(Target in Buttons);
    Include(AnalogButtons[0].Valid, Target);
    if AnalogButtons[0].Values[Source] > AnalogButtons[0].Values[Target] then
      AnalogButtons[0].Values[Target] := AnalogButtons[0].Values[Source];
    if Source in AnalogButtons[0].Digital then
      Include(AnalogButtons[0].Digital, Target);
    if Source in AnalogButtons[0].Axes then
      Include(AnalogButtons[0].Axes, Target);
  end;
  if Source in RelativeButtons[0] then
    Include(RelativeButtons[0], Target);
  if Source in Buttons then
    Include(Buttons, Target);
end;

class function TEmulatorInput.LegacySize: Integer;
begin
  var Value: TEmulatorInput;
  Result := NativeUInt(@Value.AnalogButtons) - NativeUInt(@Value);
end;

class function TEmulatorInput.TravelSize: Integer;
begin
  var Value: TEmulatorInput;
  Result := NativeUInt(@Value.RelativeButtons) - NativeUInt(@Value);
end;

function EmulationBufferReferences(Data: Pointer): Integer;
type
  THeader = packed record
{$IFDEF CPU64BITS}
    Padding: Integer;
{$ENDIF}
    RefCount: Integer;
    Length: NativeInt;
  end;

  PHeader = ^THeader;
begin
  if Data = nil then
    Exit(0);
  Result := PHeader(PByte(Data) - SizeOf(THeader))^.RefCount;
end;

end.

