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
  {$IFDEF IOS}
  iOSapi.AVFAudio, iOSapi.Foundation,
  {$ENDIF}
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

{$IF Defined(MSWINDOWS) or Defined(LINUX)}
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

{$IFDEF IOS}

type
  TIOSGameAudio = class(TInterfacedObject, IPCMAudioBackend)
  private
    FEngine: AVAudioEngine;
    FPlayer: AVAudioPlayerNode;
    FFormat: AVAudioFormat;
    FChannels: Integer;
    FState: TPCMAudioQueueState;
    FEnds: TArray<Int64>;
    FHead: Integer;
    FTail: Int64;
    FError: string;
    function StartEngine: Boolean;
    procedure UpdateQueue;
  public
    constructor Create(const Format: TPCMAudioFormat);
    destructor Destroy; override;
    procedure Submit(const Samples: array of SmallInt; Count: Integer);
    procedure Clear;
    function QueueState: TPCMAudioQueueState;
    function GetError: string;
  end;

constructor TIOSGameAudio.Create(const Format: TPCMAudioFormat);
begin
  inherited Create;
  Format.Validate;
  FChannels := Format.Channels;
  SetLength(FEnds, Format.BlockCount);
  FFormat := TAVAudioFormat.Wrap(TAVAudioFormat.Alloc.initStandardFormatWithSampleRate(
      Format.SampleRate, Cardinal(FChannels)));
  FEngine := TAVAudioEngine.Create;
  FPlayer := TAVAudioPlayerNode.Create;
  FEngine.attachNode(FPlayer);
  FEngine.connect(FPlayer, FEngine.mainMixerNode, FFormat);
end;

destructor TIOSGameAudio.Destroy;
begin
  if FPlayer <> nil then
    FPlayer.stop;
  if FEngine <> nil then
    FEngine.stop;
  if FPlayer <> nil then
    FPlayer.release;
  if FEngine <> nil then
    FEngine.release;
  if FFormat <> nil then
    FFormat.release;
  inherited;
end;

function TIOSGameAudio.StartEngine: Boolean;
begin
  var Session := TAVAudioSession.OCClass.sharedInstance;
  Result := Session.setCategory(AVAudioSessionCategoryPlayback, nil) and
    Session.setActive(True, nil) and FEngine.startAndReturnError(nil);
  if Result then
    FError := ''
  else
    FError := 'Cannot start iOS audio playback';
end;

procedure TIOSGameAudio.Clear;
begin
  FPlayer.stop;
  FHead := 0;
  FTail := 0;
  FState.QueuedBlocks := 0;
  Inc(FState.Clears);
end;

procedure TIOSGameAudio.UpdateQueue;
begin
  FState.DeviceOpen := FEngine.isRunning;
  if not FState.DeviceOpen or not FPlayer.isPlaying then
    Exit;
  var RenderTime := FPlayer.lastRenderTime;
  if RenderTime = nil then
    Exit;
  var Position := FPlayer.playerTimeForNodeTime(RenderTime);
  if Position = nil then
    Exit;
  // Track scheduled blocks on the player timeline. After an underrun the
  // next buffer starts at the current sample, not the end of the last block.
  var Frame := Position.sampleTime;
  while (FState.QueuedBlocks > 0) and (Frame >= FEnds[FHead]) do
  begin
    FHead := (FHead + 1) mod Length(FEnds);
    Dec(FState.QueuedBlocks);
  end;
  if Frame > FTail then
    FTail := Frame;
end;

procedure TIOSGameAudio.Submit(const Samples: array of SmallInt; Count: Integer);
begin
  var Pool := TNSAutoreleasePool.Create;
  try
    UpdateQueue;
    if not FState.DeviceOpen then
    begin
      if FState.QueuedBlocks > 0 then
        Clear;
      if not StartEngine then
      begin
        Inc(FState.DroppedSamples, Count);
        Exit;
      end;
    end;
    if FState.QueuedBlocks = Length(FEnds) then
    begin
      Inc(FState.DroppedSamples, Count);
      Exit;
    end;
    var Buffer := TAVAudioPCMBuffer.Wrap(TAVAudioPCMBuffer.Alloc.initWithPCMFormat(FFormat, Count));
    try
      Buffer.setFrameLength(Count);
      // The mixer consumes planar Float32. Emulator cores submit interleaved PCM16.
      var Planes := Buffer.floatChannelData;
      for var Channel := 0 to FChannels - 1 do
      begin
        var Dest := Planes^;
        var Src: PSmallInt := @Samples[Channel];
        for var I := 0 to Count - 1 do
        begin
          Dest^ := Src^ * (1.0 / 32768);
          Inc(Dest);
          Inc(Src, FChannels);
        end;
        Inc(Planes);
      end;
      FPlayer.scheduleBuffer(Buffer, nil);
      Inc(FTail, Count);
      FEnds[(FHead + FState.QueuedBlocks) mod Length(FEnds)] := FTail;
      Inc(FState.QueuedBlocks);
      Inc(FState.SubmittedSamples, Count);
      // Keep one spare block at startup to absorb normal frame timing jitter.
      if not FPlayer.isPlaying and ((FState.QueuedBlocks >= 2) or (Length(FEnds) = 1)) then
        FPlayer.play;
    finally
      Buffer.release;
    end;
  finally
    Pool.release;
  end;
end;

function TIOSGameAudio.QueueState: TPCMAudioQueueState;
begin
  var Pool := TNSAutoreleasePool.Create;
  try
    UpdateQueue;
    Result := FState;
  finally
    Pool.release;
  end;
end;

function TIOSGameAudio.GetError: string;
begin
  Result := FError;
end;
{$ENDIF}

function CreateGameAudio(const Format: TPCMAudioFormat): TPCMAudio;
begin
  {$IF Defined(MSWINDOWS) or Defined(LINUX)}
  Result := TPCMAudio.Create(Format, TGameAudioOutput.Create(Format));
  {$ELSEIF Defined(IOS)}
  Result := TPCMAudio.Create(Format, TIOSGameAudio.Create(Format));
  {$ELSE}
  Result := TPCMAudio.Create(Format);
  {$ENDIF}
end;

end.

