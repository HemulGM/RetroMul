unit Core.Audio.Output;

interface

uses
  PCM.Audio, PCM.Audio.Backend;

function AudioBackendChoices: TPCMAudioBackendKinds;

function AudioBackendName(Kind: TPCMAudioBackendKind): string;

procedure SetGameAudioBackend(const Name: string);

function CreateGameAudio(const Format: TPCMAudioFormat): TPCMAudio;

implementation

uses
  System.SysUtils, System.SyncObjs, System.TypInfo, PCM.Audio.Factory;

var
  RequestedBackend: Integer;

function AudioBackendChoices: TPCMAudioBackendKinds;
begin
  Result := [TPCMAudioBackendKind.Auto] + (SupportedPCMAudioBackends *
    [TPCMAudioBackendKind.WaveOut, TPCMAudioBackendKind.DirectSound,
      TPCMAudioBackendKind.ALSA, TPCMAudioBackendKind.PulseAudio]);
end;

function AudioBackendName(Kind: TPCMAudioBackendKind): string;
begin
  Result := GetEnumName(TypeInfo(TPCMAudioBackendKind), Ord(Kind));
end;

procedure SetGameAudioBackend(const Name: string);
begin
  for var Kind in AudioBackendChoices do
    if SameText(Name, AudioBackendName(Kind)) then
    begin
      TInterlocked.Exchange(RequestedBackend, Ord(Kind));
      Exit;
    end;
  TInterlocked.Exchange(RequestedBackend, Ord(TPCMAudioBackendKind.Auto));
end;

{$IF Defined(MSWINDOWS) or (Defined(LINUX) and not Defined(ANDROID))}
type
  TGameAudioOutput = class(TInterfacedObject, IPCMAudioBackend, IPCMAudioPlaybackControl, IPCMAudioBackendSelection)
  private
    FFormat: TPCMAudioFormat;
    FRequested: TPCMAudioBackendKind;
    FOutput: TPCMAudio;
    FPaused: Boolean;
    FSelectionError: string;
    FPreviousSubmitted, FPreviousDropped, FSubmittedAtClear: UInt64;
    FPreviousClears, FPositionOffset: Cardinal;
    procedure ApplySelection;
  public
    constructor Create(const Format: TPCMAudioFormat);
    destructor Destroy; override;
    procedure Clear;
    procedure Submit(const Samples: array of SmallInt; Count: Integer);
    function QueueState: TPCMAudioQueueState;
    function GetError: string;
    function SetPaused(Value: Boolean): Boolean;
    function GetBackendKind: TPCMAudioBackendKind;
    function GetSelectionError: string;
  end;

constructor TGameAudioOutput.Create(const Format: TPCMAudioFormat);
begin
  inherited Create;
  FFormat := Format;
  ApplySelection;
end;

destructor TGameAudioOutput.Destroy;
begin
  FOutput.Free;
  inherited;
end;

procedure TGameAudioOutput.ApplySelection;
var
  FallbackError: string;
begin
  var Kind := TPCMAudioBackendKind(TInterlocked.CompareExchange(RequestedBackend, 0, 0));
  if FOutput <> nil then
  begin
    if Kind = FRequested then
      Exit;
    // The discarded queue completes the old timeline for the emulator's pacing clock.
    var State := FOutput.QueueState;
    Inc(FPreviousSubmitted, State.SubmittedSamples);
    Inc(FPreviousDropped, State.DroppedSamples);
    FPreviousClears := (UInt64(FPreviousClears) + State.Clears + Cardinal(State.DeviceOpen)) and High(Cardinal);
    FPositionOffset := (FPreviousSubmitted - FSubmittedAtClear) and High(Cardinal);
    // Release exclusive devices before opening the new selection on the owner thread.
    FreeAndNil(FOutput);
  end;
  FOutput := TPCMAudio.Create(FFormat, Kind);
  FSelectionError := '';
  if (Kind <> TPCMAudioBackendKind.Auto) and (FOutput.BackendKind = TPCMAudioBackendKind.Null) then
  begin
    FSelectionError := FOutput.SelectionError;
    FOutput.SwitchBackend(TPCMAudioBackendKind.Auto, FallbackError);
  end;
  FRequested := Kind;
  if FPaused then
    FOutput.SetPaused(True);
end;

procedure TGameAudioOutput.Clear;
begin
  ApplySelection;
  FOutput.Clear;
  FSubmittedAtClear := FPreviousSubmitted + FOutput.QueueState.SubmittedSamples;
  FPositionOffset := 0;
end;

procedure TGameAudioOutput.Submit(const Samples: array of SmallInt; Count: Integer);
begin
  ApplySelection;
  FOutput.Submit(Samples, Count);
end;

function TGameAudioOutput.QueueState: TPCMAudioQueueState;
begin
  ApplySelection;
  Result := FOutput.QueueState;
  Inc(Result.SubmittedSamples, FPreviousSubmitted);
  Inc(Result.DroppedSamples, FPreviousDropped);
  Result.Clears := (UInt64(Result.Clears) + FPreviousClears) and High(Cardinal);
  if Result.PositionKnown then
    Result.PlayedSamples := (UInt64(Result.PlayedSamples) + FPositionOffset) and High(Cardinal);
end;

function TGameAudioOutput.GetError: string;
begin
  ApplySelection;
  Result := FOutput.Error;
  if Result = '' then
    Result := FOutput.SelectionError;
end;

function TGameAudioOutput.SetPaused(Value: Boolean): Boolean;
begin
  ApplySelection;
  Result := FOutput.SetPaused(Value);
  // ALSA starts on submit. A core can still be resuming a pause held by the previous backend.
  if not Value and not Result and (FOutput.BackendKind = TPCMAudioBackendKind.ALSA) then
    Result := FOutput.QueueState.DeviceOpen and (FOutput.Error = '');
  if Result or not Value then
    FPaused := Value;
end;

function TGameAudioOutput.GetBackendKind: TPCMAudioBackendKind;
begin
  ApplySelection;
  Result := FOutput.BackendKind;
end;

function TGameAudioOutput.GetSelectionError: string;
begin
  ApplySelection;
  Result := FOutput.SelectionError;
  if Result = '' then
    Result := FSelectionError;
end;
{$ENDIF}

function CreateGameAudio(const Format: TPCMAudioFormat): TPCMAudio;
begin
  {$IF Defined(MSWINDOWS) or (Defined(LINUX) and not Defined(ANDROID))}
  Result := TPCMAudio.Create(Format, TGameAudioOutput.Create(Format));
  {$ELSE}
  Result := TPCMAudio.Create(Format);
  {$ENDIF}
end;

end.

