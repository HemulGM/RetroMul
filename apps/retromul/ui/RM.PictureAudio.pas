unit RM.PictureAudio;

interface

type
  {$SCOPEDENUMS ON}
  TPictureSound = (Move, Section, Confirm, Back, Toggle, Launch, Key, Menu);
  {$SCOPEDENUMS OFF}

const
  PictureVolumeKey = 'BigPictureVolume';
  DefaultPictureVolume = 55;

// Called from the UI thread, after routing input to a Big Picture surface.
{$IFDEF MSWINDOWS}
procedure SetPictureAudioActive(Active: Boolean);
{$ENDIF}

procedure SetPictureVolume(Percent: Integer);

procedure PlayPictureSound(Sound: TPictureSound);

procedure PlayPictureCommand(Code: Integer);

implementation

uses
  System.Classes, System.SysUtils, System.Math, System.SyncObjs,
  System.Diagnostics, PCM.Audio, Core.Audio.Output;

{$I RM.PictureAudio.Samples.inc}

const
  Rate = 48000;
  DurationMS: array[TPictureSound] of Integer = (70, 150, 200, 150, 100, 370, 50, 230);

type
  TClip = TArray<SmallInt>;

  TSoundBank = array[TPictureSound] of TClip;

  TPictureAudio = class(TThread)
  private
    FWake: TEvent;
    FPending: Integer;
    FBank: TSoundBank;
    procedure PlayBurst;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Post(Sound: TPictureSound);
  end;

var
  Player: TPictureAudio;
  Volume: Integer;
  {$IFDEF MSWINDOWS}
  KeepReady: Integer;
  {$ENDIF}
  LastSound: TPictureSound;
  SinceLastSound: TStopwatch;

// Shape short sampled attacks with a softly decaying chord. Render once per cue.
function Render(Sound: TPictureSound): TClip;
var
  Mix: TArray<Double>;

  procedure Attack(const Data: array of SmallInt; Gain: Double);
  begin
    for var I := 0 to Min(High(Data) - 1, Length(Mix) div 3 - 1) do
      for var J := 0 to 2 do
        Mix[3 * I + J] := Gain * (Data[I] * (3 - J) + Data[I + 1] * J) / 3;
  end;

  procedure Tone(Hz, Gain, DecayMS: Double; DelayMS: Integer = 0);
  begin
    var Start := DelayMS * (Rate div 1000);
    var Step := 2 * Pi * Hz / Rate;
    var Fall := Exp(-1000 / (Rate * DecayMS));
    for var I := Start to High(Mix) do
    begin
      var AttackGain := Min(1.0, (I - Start) / (Rate * 0.004));
      Mix[I] := Mix[I] + Sin((I - Start) * Step) * Gain * AttackGain;
      Gain := Gain * Fall;
    end;
  end;

begin
  SetLength(Mix, DurationMS[Sound] * (Rate div 1000));
  case Sound of
    TPictureSound.Move:
      begin
        Attack(SoftTap, 0.18);
        Tone(880, 3100, 15);
        Tone(1320, 1300, 12);
      end;
    TPictureSound.Section:
      begin
        Attack(SelectTap, 0.18);
        Tone(440, 3500, 32);
        Tone(659.25, 3000, 34, 22);
      end;
    TPictureSound.Confirm:
      begin
        Attack(SoftTap, 0.24);
        Tone(659.25, 4700, 38);
        Tone(987.77, 3600, 44, 32);
        Tone(1318.51, 1850, 38, 40);
      end;
    TPictureSound.Back:
      begin
        Attack(ReturnTap, 0.18);
        Tone(493.88, 3850, 26);
        Tone(329.63, 3600, 35, 25);
      end;
    TPictureSound.Toggle:
      begin
        Attack(KeyTap, 0.20);
        Tone(739.99, 3350, 18);
        Tone(1108.73, 2350, 20, 17);
      end;
    TPictureSound.Launch:
      begin
        Attack(SelectTap, 0.17);
        Tone(329.63, 4200, 82);
        Tone(493.88, 3650, 75, 38);
        Tone(659.25, 3350, 68, 76);
        Tone(987.77, 2150, 58, 110);
      end;
    TPictureSound.Key:
      begin
        Attack(KeyTap, 0.13);
        Tone(1174.66, 2500, 10);
      end;
    TPictureSound.Menu:
      begin
        Attack(SoftTap, 0.22);
        Tone(293.66, 3900, 56);
        Tone(440, 3500, 49, 16);
        Tone(659.25, 2300, 48, 36);
      end;
  end;
  SetLength(Result, Length(Mix));
  for var I := 0 to High(Result) do
    Result[I] := Round(Mix[I] * Min(1.0, (High(Mix) - I) / (Rate * 0.01)));
end;

constructor TPictureAudio.Create;
begin
  inherited Create(False);
  FWake := TEvent.Create(nil, False, False, '');
end;

destructor TPictureAudio.Destroy;
begin
  Terminate;
  if FWake <> nil then
  begin
    FWake.SetEvent;
    WaitFor;
  end;
  FWake.Free;
  inherited;
end;

procedure TPictureAudio.Post(Sound: TPictureSound);
begin
  // Prefer the newest action to a backlog of obsolete navigation sounds.
  TInterlocked.Exchange(FPending, Ord(Sound) + 1);
  FWake.SetEvent;
end;

{$IFDEF MSWINDOWS}
procedure TPictureAudio.PlayBurst;
var
  Format: TPCMAudioFormat;
  Outputs: array[0..3] of TPCMAudio;
  Stereo: TClip;

  procedure Submit(Sound: TPictureSound; Gain: Integer);
  begin
    // Each output owns one complete cue. Windows mixes concurrent sounds, so
    // a slow settings rebuild cannot starve the tail or delay the next attack.
    var Clip := FBank[Sound];
    for var I := Low(Outputs) to High(Outputs) do
    begin
      if Outputs[I] = nil then
        Outputs[I] := CreateGameAudio(Format);
      if Outputs[I].Error <> '' then
      begin
        FreeAndNil(Outputs[I]);
        Exit;
      end;
      if Outputs[I].QueueState.QueuedBlocks <> 0 then
        Continue;
      for var J := 0 to High(Clip) do
      begin
        Stereo[2 * J] := Clip[J] * Gain div 100;
        Stereo[2 * J + 1] := Stereo[2 * J];
      end;
      Outputs[I].Submit(Stereo, Length(Clip));
      Exit;
    end;
  end;

begin
  Format.SampleRate := Rate;
  Format.Channels := 2;
  Format.BlockCount := 1;
  Format.BlockFrames := 0;
  for var Sound := Low(TPictureSound) to High(TPictureSound) do
  begin
    if FBank[Sound] = nil then
      FBank[Sound] := Render(Sound);
    Format.BlockFrames := Max(Format.BlockFrames, Length(FBank[Sound]));
  end;
  SetLength(Stereo, Format.BlockFrames * 2);
  for var I := Low(Outputs) to High(Outputs) do
    Outputs[I] := nil;
  try
    while not Terminated do
    begin
      var Pending := TInterlocked.Exchange(FPending, 0);
      var Gain := TInterlocked.CompareExchange(Volume, 0, 0);
      if Gain = 0 then
        Exit;
      if (Outputs[0] = nil) and (Pending = 0) then
      begin
        if TInterlocked.CompareExchange(KeepReady, 0, 0) = 0 then
          Exit;
        // Start the Windows mixer before input arrives. Some drivers only
        // start their playback clock on the first write.
        Outputs[0] := CreateGameAudio(Format);
        if Outputs[0].Error <> '' then
          Exit;
        FillChar(Stereo[0], (Rate div 100) * Format.Channels * SizeOf(SmallInt), 0);
        Outputs[0].Submit(Stereo, Rate div 100);
      end;
      if Pending <> 0 then
        Submit(TPictureSound(Pending - 1), Gain);
      if FWake.WaitFor(1200) = wrTimeout then
      begin
        // Release extra voices after rapid navigation. Keep just the first
        // device ready for the next press while browsing Big Picture.
        if TInterlocked.CompareExchange(KeepReady, 0, 0) = 0 then
          Exit;
        for var I := 1 to High(Outputs) do
          FreeAndNil(Outputs[I]);
        FWake.WaitFor(INFINITE);
      end;
    end;
  finally
    for var Output in Outputs do
      Output.Free;
  end;
end;
{$ELSE}

procedure TPictureAudio.PlayBurst;
const
  BlockFrames = Rate div 100;
var
  Format: TPCMAudioFormat;
  Block: array[0..BlockFrames * 2 - 1] of SmallInt;
  Voices: array[0..3] of record
    Clip: TClip;
    Offset: Integer;
  end;
begin
  Format.SampleRate := Rate;
  Format.Channels := 2;
  Format.BlockFrames := BlockFrames;
  Format.BlockCount := 16;
  var Output := CreateGameAudio(Format);
  try
    var Next := 0;
    var BlockedSince: UInt64 := 0;
    while not Terminated do
    begin
      var Gain := TInterlocked.CompareExchange(Volume, 0, 0);
      if (Gain = 0) or (Output.Error <> '') then
        Exit;
      var Pending := TInterlocked.Exchange(FPending, 0);
      if Pending <> 0 then
      begin
        var Sound := TPictureSound(Pending - 1);
        if FBank[Sound] = nil then
          FBank[Sound] := Render(Sound);
        Voices[Next].Clip := FBank[Sound];
        Voices[Next].Offset := 0;
        Next := (Next + 1) mod Length(Voices);
      end;
      var Active := False;
      for var V := Low(Voices) to High(Voices) do
        if Voices[V].Clip <> nil then
          Active := True;
      if not Active then
      begin
        // Keep the device warm for the next press, release it during gameplay.
        if FWake.WaitFor(1200) <> wrSignaled then
          Exit;
        Continue;
      end;
      if Output.QueueState.QueuedBlocks >= 2 then
      begin
        // A suspended or disconnected device can stop advancing without an error.
        // Discard the stale burst instead of polling indefinitely in the background.
        if BlockedSince = 0 then
          BlockedSince := TThread.GetTickCount64
        else if TThread.GetTickCount64 - BlockedSince > 250 then
          Exit;
        FWake.WaitFor(3);
        Continue;
      end;
      BlockedSince := 0;
      for var I := 0 to BlockFrames - 1 do
      begin
        var Sum := 0;
        for var V := Low(Voices) to High(Voices) do
          if Voices[V].Clip <> nil then
          begin
            Inc(Sum, Voices[V].Clip[Voices[V].Offset]);
            Inc(Voices[V].Offset);
            if Voices[V].Offset = Length(Voices[V].Clip) then
              Voices[V].Clip := nil;
          end;
        Block[I * 2] := EnsureRange(Sum * Gain div 100, -32768, 32767);
        Block[I * 2 + 1] := Block[I * 2];
      end;
      Output.Submit(Block, BlockFrames);
    end;
  finally
    Output.Free;
  end;
end;

{$ENDIF}

procedure TPictureAudio.Execute;
begin
  while not Terminated do
  begin
    FWake.WaitFor(INFINITE);
    if Terminated then
      Break;
    try
      PlayBurst;
    except
      // An unavailable output must not interrupt emulation or menu navigation.
    end;
  end;
end;

{$IFDEF MSWINDOWS}
procedure UpdatePictureOutput;
begin
  if (KeepReady <> 0) and (Volume > 0) and (Player = nil) then
    Player := TPictureAudio.Create;
  if Player <> nil then
    Player.FWake.SetEvent;
end;

procedure SetPictureAudioActive(Active: Boolean);
begin
  if TInterlocked.Exchange(KeepReady, Ord(Active)) <> Ord(Active) then
    UpdatePictureOutput;
end;
{$ENDIF}

procedure SetPictureVolume(Percent: Integer);
begin
  Percent := EnsureRange(Percent, 0, 100);
  {$IFDEF MSWINDOWS}
  var Previous := TInterlocked.Exchange(Volume, Percent);
  if (Previous = 0) <> (Percent = 0) then
    UpdatePictureOutput;
  {$ELSE}
  TInterlocked.Exchange(Volume, Percent);
  {$ENDIF}
end;

procedure PlayPictureSound(Sound: TPictureSound);
begin
  if Volume = 0 then
    Exit;
  // A coarse system tick can report a 57 ms repeat as just 47 ms on Windows.
  if (Sound = LastSound) and SinceLastSound.IsRunning and
    (SinceLastSound.ElapsedMilliseconds < IfThen(Sound = TPictureSound.Move, 55, 30)) then
    Exit;
  LastSound := Sound;
  SinceLastSound := TStopwatch.StartNew;
  if Player = nil then
    Player := TPictureAudio.Create;
  Player.Post(Sound);
end;

procedure PlayPictureCommand(Code: Integer);
begin
  case Code of
    0, 1, 10, 11:
      PlayPictureSound(TPictureSound.Move);
    2, 8:
      PlayPictureSound(TPictureSound.Confirm);
    3:
      PlayPictureSound(TPictureSound.Back);
    4, 9, 12:
      PlayPictureSound(TPictureSound.Menu);
    5:
      PlayPictureSound(TPictureSound.Toggle);
    6, 7, 16, 17:
      PlayPictureSound(TPictureSound.Section);
  end;
end;

initialization
  Volume := DefaultPictureVolume;

finalization
  Player.Free;

end.

