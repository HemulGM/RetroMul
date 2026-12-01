unit RM.Input.Runtime;

interface

uses
  System.Classes, System.Types, System.UITypes, Core.Emulation, RM.Platform.Host,
  FMX.Objects, RM.Gamepad, Core.Input.Touch;

type
  TInputRuntimeContext = record
    Host: IPlatformHost;
    ScreenInputChanged: TNotifyEvent;
    function Surface: IFmxPlatformSurface;
    function Gamepad: TScreenGamepad;
    function Data(const Key: string): IInterface;
    procedure SetData(const Key: string; const Value: IInterface);
  end;

  TInputKeyPolicy = record
    KeyboardActive, ForwardWithManager: Boolean;
    ReserveCaptureShortcuts, AllowSnapshotsWithKeyboard, GuestF1: Boolean;
    ControlKeys: set of Byte;
    function IsControlKey(Code: Word): Boolean;
    function ControlsHelpKey: string;
  end;

  // Stateless handlers operate on the calling view's state. Registration is static.
  TPlatformInputHandler = class
  public
    class function InitializationOrder: Integer; virtual;
    class procedure Initialize(const Context: TInputRuntimeContext); virtual;
    class procedure Finalize(const Context: TInputRuntimeContext); virtual;
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; virtual;
    class function ForwardKey(const Context: TInputRuntimeContext; Code: Word; Pressed: Boolean): Boolean; virtual;
    class procedure CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput); virtual;
    class procedure UpdateInput(const Context: TInputRuntimeContext); virtual;
    class procedure UpdateFeedback(const Context: TInputRuntimeContext); virtual;
    class procedure PollInput(const Context: TInputRuntimeContext); virtual;
    class procedure ScreenInputChanged(const Context: TInputRuntimeContext; Sender: TObject); virtual;
    class procedure PointerButton(const Context: TInputRuntimeContext; X, Y: Single; Pressed: Boolean); virtual;
    class procedure Command(const Context: TInputRuntimeContext; const Name: string; Code: Integer; const FileName: string); virtual;
  end;

  TPlatformInputHandlerClass = class of TPlatformInputHandler;

procedure RegisterPlatformInputHandler(const PlatformId: string; Handler: TPlatformInputHandlerClass);

function TryPlatformInputHandler(const PlatformId: string; out Handler: TPlatformInputHandlerClass): Boolean;

function PlatformInputHandler(const PlatformId: string): TPlatformInputHandlerClass;

procedure InitializePlatformInputHandlers(const Context: TInputRuntimeContext);

procedure FinalizePlatformInputHandlers(const Context: TInputRuntimeContext);

// Generic screen contacts for any core implementing IEmulationTouchInput.
function ScreenTouchAllowed(const Context: TInputRuntimeContext): Boolean;

function DispatchScreenTouch(const Context: TInputRuntimeContext; Phase: TEmulationTouchPhase; X, Y: Single): Boolean;

procedure CancelScreenTouch(const Context: TInputRuntimeContext);

procedure ValidateScreenTouch(const Context: TInputRuntimeContext);

function TryGetImagePixel(const Image: TImage; const X, Y: Single; out PixelX, PixelY: Integer): Boolean;

implementation

uses
  System.SysUtils, System.Math, System.Generics.Collections,
  System.Generics.Defaults, Core.Platforms, RM.ShaderBitmap;

var
  Handlers: TDictionary<string, TPlatformInputHandlerClass>;

type
  IScreenTouchState = interface
    ['{FBAE20B0-8F94-4237-A392-4ACF56D94E94}']
    function Update(const Target: IEmulationTouchInput; Phase: TEmulationTouchPhase; X, Y: Integer; Valid: Boolean): Boolean;
    procedure Cancel;
    function Down: Boolean;
  end;

  TScreenTouchState = class(TInterfacedObject, IScreenTouchState)
  private
    FTarget: IEmulationTouchInput;
    FTracker: TEmulationTouchTracker;
  public
    function Update(const Target: IEmulationTouchInput; Phase: TEmulationTouchPhase; X, Y: Integer; Valid: Boolean): Boolean;
    procedure Cancel;
    function Down: Boolean;
  end;

  IInputRuntimeData = interface
    ['{E54CB49A-2C01-473C-B135-31E7E7CCCE83}']
    function InitializedHandlers: TArray<TPlatformInputHandlerClass>;
    procedure TrackInitialization(Handler: TPlatformInputHandlerClass);
    function BeginFinalization: TArray<TPlatformInputHandlerClass>;
    function IsFinalizing: Boolean;
  end;

  TInputRuntimeData = class(TInterfacedObject, IInputRuntimeData)
  private
    FInitialized: TList<TPlatformInputHandlerClass>;
    FFinalizing: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function InitializedHandlers: TArray<TPlatformInputHandlerClass>;
    procedure TrackInitialization(Handler: TPlatformInputHandlerClass);
    function BeginFinalization: TArray<TPlatformInputHandlerClass>;
    function IsFinalizing: Boolean;
  end;

function TScreenTouchState.Down: Boolean;
begin
  Result := FTracker.Down;
end;

procedure TScreenTouchState.Cancel;
var
  Event: TEmulationTouchEvent;
begin
  if FTracker.Update(TEmulationTouchPhase.Cancel, 0, 0, False, Event) and (FTarget <> nil) then
    FTarget.SendTouch(Event);
  FTarget := nil;
end;

function TScreenTouchState.Update(const Target: IEmulationTouchInput; Phase: TEmulationTouchPhase; X, Y: Integer; Valid: Boolean): Boolean;
begin
  if FTarget <> Target then
    Cancel;
  FTarget := Target;
  var Event: TEmulationTouchEvent;
  Result := FTracker.Update(Phase, X, Y, Valid, Event);
  if Result then
    FTarget.SendTouch(Event);
  if not FTracker.Down then
    FTarget := nil;
end;

function ScreenTouchAllowed(const Context: TInputRuntimeContext): Boolean;
begin
  Result := Context.Host.Activity.AcceptsGameInput;
end;

procedure CancelScreenTouch(const Context: TInputRuntimeContext);
begin
  var State := Context.Data('input.screen.touch') as IScreenTouchState;
  if (State = nil) or not State.Down then
    Exit;
  State.Cancel;
  Context.Host.Video.PointerCaptured := False;
end;

procedure ValidateScreenTouch(const Context: TInputRuntimeContext);
begin
  var State := Context.Data('input.screen.touch') as IScreenTouchState;
  if (State <> nil) and State.Down and
    (not ScreenTouchAllowed(Context) or not Context.Host.Video.PointerCaptured) then
    CancelScreenTouch(Context);
end;

function DispatchScreenTouch(const Context: TInputRuntimeContext; Phase: TEmulationTouchPhase; X, Y: Single): Boolean;
begin
  var Target: IEmulationTouchInput;
  Result := Supports(Context.Host.Core, IEmulationTouchInput, Target) and Target.UsesTouch;
  if not Result or not ScreenTouchAllowed(Context) then
  begin
    CancelScreenTouch(Context);
    Exit;
  end;
  var State := Context.Data('input.screen.touch') as IScreenTouchState;
  if (Phase = TEmulationTouchPhase.Move) and ((State = nil) or not State.Down) then
    Exit;
  if State = nil then
  begin
    State := TScreenTouchState.Create;
    Context.SetData('input.screen.touch', State);
  end;
  var Pixel: TPoint;
  var Valid := Context.Host.Video.TryLocalToFrame(PointF(X, Y), Pixel);
  State.Update(Target, Phase, Pixel.X, Pixel.Y, Valid);
  Context.Host.Video.PointerCaptured := State.Down;
end;

constructor TInputRuntimeData.Create;
begin
  inherited;
  FInitialized := TList<TPlatformInputHandlerClass>.Create;
end;

destructor TInputRuntimeData.Destroy;
begin
  FInitialized.Free;
  inherited;
end;

function TInputRuntimeData.InitializedHandlers: TArray<TPlatformInputHandlerClass>;
begin
  Result := FInitialized.ToArray;
end;

procedure TInputRuntimeData.TrackInitialization(Handler: TPlatformInputHandlerClass);
begin
  FInitialized.Add(Handler);
end;

function TInputRuntimeData.BeginFinalization: TArray<TPlatformInputHandlerClass>;
begin
  Result := nil;
  if FFinalizing then
    Exit;
  FFinalizing := True;
  Result := FInitialized.ToArray;
  FInitialized.Clear;
end;

function TInputRuntimeData.IsFinalizing: Boolean;
begin
  Result := FFinalizing;
end;

function TInputRuntimeContext.Surface: IFmxPlatformSurface;
begin
  Supports(Host, IFmxPlatformSurface, Result);
end;

function TInputRuntimeContext.Gamepad: TScreenGamepad;
begin
  var PlatformSurface := Surface;
  if PlatformSurface = nil then
    Exit(nil);
  Result := PlatformSurface.Gamepad;
end;

function TInputRuntimeContext.Data(const Key: string): IInterface;
begin
  Result := Host.GetData(Key);
end;

procedure TInputRuntimeContext.SetData(const Key: string; const Value: IInterface);
begin
  Host.SetData(Key, Value);
end;

function TInputKeyPolicy.ControlsHelpKey: string;
begin
  if KeyboardActive and GuestF1 then
    Result := 'Ctrl+F1'
  else
    Result := 'F1';
end;

function TInputKeyPolicy.IsControlKey(Code: Word): Boolean;
begin
  Result := (Code <= High(Byte)) and (Byte(Code) in ControlKeys);
end;

procedure RegisterPlatformInputHandler(const PlatformId: string; Handler: TPlatformInputHandlerClass);
begin
  var Id := PlatformId.Trim.ToLower;
  if (Id = '') or (Handler = nil) then
    raise EArgumentException.Create('Invalid platform input handler: ' + PlatformId);
  if Handlers.ContainsKey(Id) then
    raise EArgumentException.Create('Duplicate platform input handler: ' + Id);
  Handlers.Add(Id, Handler);
end;

function TryPlatformInputHandler(const PlatformId: string; out Handler: TPlatformInputHandlerClass): Boolean;
begin
  Handler := nil;
  var Id := PlatformId.Trim.ToLower;
  Result := Handlers.TryGetValue(Id, Handler);
  if not Result then
    Result := Handlers.TryGetValue(TPlatformRegistry.CanonicalId(Id), Handler);
end;

function PlatformInputHandler(const PlatformId: string): TPlatformInputHandlerClass;
begin
  if not TryPlatformInputHandler(PlatformId, Result) then
    Result := TPlatformInputHandler;
end;

procedure InitializePlatformInputHandlers(const Context: TInputRuntimeContext);
begin
  var Runtime := Context.Data('input.runtime') as IInputRuntimeData;
  if Runtime = nil then
  begin
    Runtime := TInputRuntimeData.Create;
    Context.SetData('input.runtime', Runtime);
  end;
  if Runtime.IsFinalizing then
    raise EInvalidOperation.Create('Peripheral finalization is in progress');
  var Classes := TList<TPlatformInputHandlerClass>.Create;
  try
    for var Handler in Handlers.Values do
      if not Classes.Contains(Handler) then
        Classes.Add(Handler);
    Classes.Sort(TComparer<TPlatformInputHandlerClass>.Construct(
      function(const A, B: TPlatformInputHandlerClass): Integer
      begin
        Result := CompareValue(A.InitializationOrder, B.InitializationOrder);
        if Result = 0 then
          Result := CompareStr(A.ClassName, B.ClassName);
      end));
    for var Handler in Runtime.InitializedHandlers do
      Classes.Remove(Handler);
    try
      for var Handler in Classes do
      begin
        // Include the currently initializing handler so partial creation is cleaned up.
        Runtime.TrackInitialization(Handler);
        Handler.Initialize(Context);
      end;
    except
      FinalizePlatformInputHandlers(Context);
      raise;
    end;
  finally
    Classes.Free;
  end;
end;

procedure FinalizePlatformInputHandlers(const Context: TInputRuntimeContext);
var
  Classes: TArray<TPlatformInputHandlerClass>;

  procedure FinalizeAt(Index: Integer);
  begin
    if Index < 0 then
      Exit;
    try
      Classes[Index].Finalize(Context);
    finally
      // A failing extension must not skip the other initialized handlers.
      FinalizeAt(Index - 1);
    end;
  end;

begin
  var Runtime := Context.Data('input.runtime') as IInputRuntimeData;
  if (Runtime = nil) or Runtime.IsFinalizing then
    Exit;
  Classes := Runtime.BeginFinalization;
  try
    FinalizeAt(High(Classes));
  finally
    Context.SetData('input.screen.touch', nil);
    Context.SetData('input.runtime', nil);
  end;
end;

class function TPlatformInputHandler.InitializationOrder: Integer;
begin
  Result := 100;
end;

class procedure TPlatformInputHandler.Initialize(const Context: TInputRuntimeContext);
begin
end;

class procedure TPlatformInputHandler.Finalize(const Context: TInputRuntimeContext);
begin
end;

class function TPlatformInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := Default(TInputKeyPolicy);
end;

class function TPlatformInputHandler.ForwardKey(const Context: TInputRuntimeContext; Code: Word; Pressed: Boolean): Boolean;
begin
  Result := False;
end;

class procedure TPlatformInputHandler.CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput);
begin
end;

class procedure TPlatformInputHandler.UpdateInput(const Context: TInputRuntimeContext);
begin
end;

class procedure TPlatformInputHandler.UpdateFeedback(const Context: TInputRuntimeContext);
begin
  if (Context.Host.Core = nil) or (Context.Host.Activity.Phase = TPlatformSessionPhase.Failed) then
    Exit;
  if (Context.Gamepad <> nil) and Context.Gamepad.Visible and Context.Gamepad.Enabled then
    Context.Gamepad.CoreButtons := Context.Host.Core.GetInputState.Buttons;
end;

class procedure TPlatformInputHandler.PollInput(const Context: TInputRuntimeContext);
begin
end;

class procedure TPlatformInputHandler.ScreenInputChanged(const Context: TInputRuntimeContext; Sender: TObject);
begin
end;

class procedure TPlatformInputHandler.PointerButton(const Context: TInputRuntimeContext; X, Y: Single; Pressed: Boolean);
begin
end;

class procedure TPlatformInputHandler.Command(const Context: TInputRuntimeContext; const Name: string; Code: Integer; const FileName: string);
begin
  if Name = 'tape.select' then
    raise EInvalidOperation.Create('No data recorder connected');
end;

function TryGetImagePixel(const Image: TImage; const X, Y: Single; out PixelX, PixelY: Integer): Boolean;
begin
  if Image = nil then
  begin
    PixelX := -1;
    PixelY := -1;
    Exit(False);
  end;
  if Image is TShaderBitmap then
    Exit(TShaderBitmap(Image).TryGetFramePixel(X, Y, PixelX, PixelY));
  Result := False;
  PixelX := -1;
  PixelY := -1;
  if (Image.Width <= 0) or (Image.Height <= 0) or (Image.Bitmap.Width <= 0) or (Image.Bitmap.Height <= 0) then
    Exit;
  var Scale := Min(Image.Width / Image.Bitmap.Width, Image.Height / Image.Bitmap.Height);
  var DrawWidth := Image.Bitmap.Width * Scale;
  var DrawHeight := Image.Bitmap.Height * Scale;
  var Left := (Image.Width - DrawWidth) / 2;
  var Top := (Image.Height - DrawHeight) / 2;
  if (X < Left) or (Y < Top) or (X >= Left + DrawWidth) or (Y >= Top + DrawHeight) then
    Exit;
  PixelX := Min(Image.Bitmap.Width - 1, Floor((X - Left) / Scale));
  PixelY := Min(Image.Bitmap.Height - 1, Floor((Y - Top) / Scale));
  Result := True;
end;

initialization
  Handlers := TDictionary<string, TPlatformInputHandlerClass>.Create(TIStringComparer.Ordinal);

finalization
  Handlers.Free;

end.

