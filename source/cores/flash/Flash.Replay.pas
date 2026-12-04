unit Flash.Replay;

interface

uses
  System.Classes, System.SysUtils, Flash.Player, AVM2.Runtime;

const
  FlashJournalLimit = 64 * 1024 * 1024;

type
  TFlashReplayProgress = reference to function(Done, Total: UInt64): Boolean;

  // The VM and display graph are reconstructed by replaying the commands and
  // host responses that originally built them. The journal contains no pointers.
  TFlashReplayPlayer = class(TFlashPlayer)
  private
    type
      TOperation = (opStart, opTick, opRender, opClearInput, opKey, opPointer,
        opMix, opClock, opTimezone, opResource, opSharedRead, opSharedWrite);

      TPointerState = packed record
        X, Y: Integer;
        Valid, Buttons: Byte;
      end;
  private
    FJournal: TMemoryStream;
    FReplaying, FOverflow: Boolean;
    FResources: TFlashResourceReader;
    FSharedRead: TAVM2SharedReader;
    FSharedWrite: TAVM2SharedWriter;
    FExternalLink: TAVM2ExternalLinkRequest;
    procedure Transfer(var Value; Size: Integer);
    procedure TransferBytes(var Data: TBytes);
    procedure TransferText(var Text: string);
    procedure TransferKey(const Text: string);
    procedure Event(Operation: TOperation);
    function ReadOperation: TOperation;
    procedure Replay(const Progress: TFlashReplayProgress);
    function LoadResource(const BaseURI, URL: string; out Data: TBytes; out ResolvedURI: string): Boolean;
    function LoadShared(const Origin, Key: string; out Data: TBytes): Boolean;
    function SaveShared(const Origin, Key: string; const Data: TBytes): Boolean;
    procedure ExternalLink(const URL: string);
  public
    constructor Create(const Data: TBytes; const Origin: string; const Resources: TFlashResourceReader; const SharedRead: TAVM2SharedReader; const SharedWrite: TAVM2SharedWriter; const OnExternalLink: TAVM2ExternalLinkRequest; const Journal: TBytes = nil; const Progress: TFlashReplayProgress = nil); reintroduce;
    destructor Destroy; override;
    function UtcNowMilliseconds: Double; override;
    function DateTimezoneOffset(Time: Double; IsUTC: Boolean): Integer; override;
    procedure Tick; reintroduce;
    function Render: TArray<Cardinal>; reintroduce;
    procedure ClearInput; reintroduce;
    procedure Key(Code: Integer; Pressed: Boolean); reintroduce;
    procedure Pointer(X, Y: Integer; Valid: Boolean; Buttons: Byte); reintroduce;
    function MixAudio(Frames: Integer): TArray<SmallInt>; reintroduce;
    procedure ReleaseJournal;
    function SnapshotJournal: TBytes;
  end;

implementation

constructor TFlashReplayPlayer.Create(const Data: TBytes; const Origin: string; const Resources: TFlashResourceReader; const SharedRead: TAVM2SharedReader; const SharedWrite: TAVM2SharedWriter; const OnExternalLink: TAVM2ExternalLinkRequest; const Journal: TBytes; const Progress: TFlashReplayProgress);
begin
  FJournal := TMemoryStream.Create;
  FResources := Resources;
  FSharedRead := SharedRead;
  FSharedWrite := SharedWrite;
  FExternalLink := OnExternalLink;
  FReplaying := Length(Journal) <> 0;
  if FReplaying then
  begin
    if Length(Journal) > FlashJournalLimit then
      raise EReadError.Create('Flash snapshot journal is too large');
    FJournal.WriteBuffer(Journal[0], Length(Journal));
    FJournal.Position := 0;
  end;
  Event(opStart);
  inherited Create(Data, Origin, LoadResource, ExternalLink);
  ReadSharedObject := LoadShared;
  WriteSharedObject := SaveShared;
  if FReplaying then
  begin
    Replay(Progress);
    FReplaying := False;
  end;
end;

destructor TFlashReplayPlayer.Destroy;
begin
  try
    inherited;
  finally
    FJournal.Free;
  end;
end;

procedure TFlashReplayPlayer.Transfer(var Value; Size: Integer);
begin
  if FJournal = nil then
    Exit;
  if FReplaying then
    FJournal.ReadBuffer(Value, Size)
  else if not FOverflow then
  begin
    if Size <= FlashJournalLimit - FJournal.Position then
    try
      FJournal.WriteBuffer(Value, Size);
      Exit;
    except
      on E: EOutOfMemory do
        ; // Keep the game running if recording can no longer fit.
    end;
    FOverflow := True;
    FJournal.Clear;
  end;
end;

procedure TFlashReplayPlayer.TransferBytes(var Data: TBytes);
begin
  var Size := Length(Data);
  Transfer(Size, SizeOf(Size));
  if FReplaying then
  begin
    if (Size < 0) or (Size > FJournal.Size - FJournal.Position) then
      raise EReadError.Create('Invalid Flash snapshot response size');
    SetLength(Data, Size);
  end;
  if Size > 0 then
    Transfer(Data[0], Size);
end;

procedure TFlashReplayPlayer.TransferText(var Text: string);
begin
  if FOverflow or (FJournal = nil) then
    Exit;
  var Bytes: TBytes;
  if not FReplaying then
    Bytes := TEncoding.UTF8.GetBytes(Text);
  TransferBytes(Bytes);
  if FReplaying then
    Text := TEncoding.UTF8.GetString(Bytes);
end;

procedure TFlashReplayPlayer.TransferKey(const Text: string);
begin
  var Stored := Text;
  TransferText(Stored);
  if Stored <> Text then
    raise EReadError.Create('Flash snapshot host request differs during replay');
end;

function TFlashReplayPlayer.ReadOperation: TOperation;
begin
  var Code: Byte;
  FJournal.ReadBuffer(Code, SizeOf(Code));
  if Code > Byte(High(TOperation)) then
    raise EReadError.Create('Invalid Flash snapshot operation');
  Result := TOperation(Code);
end;

procedure TFlashReplayPlayer.Event(Operation: TOperation);
begin
  if FReplaying then
  begin
    if ReadOperation <> Operation then
      raise EReadError.Create('Flash snapshot host response is out of sequence');
  end
  else
  begin
    var Code := Byte(Ord(Operation));
    Transfer(Code, SizeOf(Code));
  end;
end;

procedure TFlashReplayPlayer.Replay(const Progress: TFlashReplayProgress);

  procedure ReportProgress;
  begin
    if Assigned(Progress) and not Progress(FJournal.Position, FJournal.Size) then
      raise EAbort.Create('Flash snapshot load cancelled');
  end;

begin
  var Operations := 0;
  while FJournal.Position < FJournal.Size do
  begin
    if Operations and 63 = 0 then
      ReportProgress;
    Inc(Operations);
    case ReadOperation of
      opTick:
        inherited Tick;
      opRender:
        inherited Render;
      opClearInput:
        inherited ClearInput;
      opKey:
        begin
          var KeyState: array[0..1] of Byte;
          Transfer(KeyState, SizeOf(KeyState));
          inherited Key(KeyState[0], KeyState[1] <> 0);
        end;
      opPointer:
        begin
          var Input: TPointerState;
          Transfer(Input, SizeOf(Input));
          inherited Pointer(Input.X, Input.Y, Input.Valid <> 0, Input.Buttons);
        end;
      opMix:
        begin
          var Frames: Word;
          Transfer(Frames, SizeOf(Frames));
          inherited MixAudio(Frames);
        end;
    else
      raise EReadError.Create('Unexpected Flash snapshot host response');
    end;
  end;
  ReportProgress;
end;

function TFlashReplayPlayer.LoadResource(const BaseURI, URL: string; out Data: TBytes; out ResolvedURI: string): Boolean;
begin
  Result := False;
  Data := nil;
  ResolvedURI := '';
  if not FReplaying and Assigned(FResources) then
    Result := FResources(BaseURI, URL, Data, ResolvedURI);
  Event(opResource);
  TransferKey(BaseURI);
  TransferKey(URL);
  Transfer(Result, SizeOf(Result));
  TransferText(ResolvedURI);
  TransferBytes(Data);
end;

function TFlashReplayPlayer.LoadShared(const Origin, Key: string; out Data: TBytes): Boolean;
begin
  Result := False;
  Data := nil;
  if not FReplaying and Assigned(FSharedRead) then
    Result := FSharedRead(Origin, Key, Data);
  Event(opSharedRead);
  TransferKey(Origin);
  TransferKey(Key);
  Transfer(Result, SizeOf(Result));
  TransferBytes(Data);
end;

function TFlashReplayPlayer.SaveShared(const Origin, Key: string; const Data: TBytes): Boolean;
begin
  Result := True;
  if not FReplaying and Assigned(FSharedWrite) then
    Result := FSharedWrite(Origin, Key, Data);
  Event(opSharedWrite);
  TransferKey(Origin);
  TransferKey(Key);
  Transfer(Result, SizeOf(Result));
end;

procedure TFlashReplayPlayer.ExternalLink(const URL: string);
begin
  if not FReplaying and Assigned(FExternalLink) then
    FExternalLink(URL);
end;

function TFlashReplayPlayer.UtcNowMilliseconds: Double;
begin
  Result := 0;
  if not FReplaying then
    Result := inherited UtcNowMilliseconds;
  Event(opClock);
  Transfer(Result, SizeOf(Result));
end;

function TFlashReplayPlayer.DateTimezoneOffset(Time: Double; IsUTC: Boolean): Integer;
begin
  Result := 0;
  if not FReplaying then
    Result := inherited DateTimezoneOffset(Time, IsUTC);
  Event(opTimezone);
  Transfer(Result, SizeOf(Result));
end;

procedure TFlashReplayPlayer.Tick;
begin
  Event(opTick);
  inherited;
end;

function TFlashReplayPlayer.Render: TArray<Cardinal>;
begin
  Event(opRender);
  Result := inherited Render;
end;

procedure TFlashReplayPlayer.ClearInput;
begin
  Event(opClearInput);
  inherited;
end;

procedure TFlashReplayPlayer.Key(Code: Integer; Pressed: Boolean);
begin
  if (Code < 0) or (Code > 255) then
    Exit;
  Event(opKey);
  var KeyState: array[0..1] of Byte;
  KeyState[0] := Code;
  KeyState[1] := Ord(Pressed);
  Transfer(KeyState, SizeOf(KeyState));
  inherited;
end;

procedure TFlashReplayPlayer.Pointer(X, Y: Integer; Valid: Boolean; Buttons: Byte);
begin
  Event(opPointer);
  var State: TPointerState;
  State.X := X;
  State.Y := Y;
  State.Valid := Ord(Valid);
  State.Buttons := Buttons;
  Transfer(State, SizeOf(State));
  inherited;
end;

function TFlashReplayPlayer.MixAudio(Frames: Integer): TArray<SmallInt>;
begin
  if (Frames >= 0) and (Frames <= High(Word)) then
  begin
    Event(opMix);
    var Count := Word(Frames);
    Transfer(Count, SizeOf(Count));
  end;
  Result := inherited MixAudio(Frames);
end;

procedure TFlashReplayPlayer.ReleaseJournal;
begin
  FreeAndNil(FJournal);
end;

function TFlashReplayPlayer.SnapshotJournal: TBytes;
begin
  if FJournal = nil then
    Exit(nil);
  if FOverflow then
    raise EWriteError.Create('Flash snapshot journal limit exceeded');
  SetLength(Result, FJournal.Size);
  Move(FJournal.Memory^, Result[0], Length(Result));
end;

end.

