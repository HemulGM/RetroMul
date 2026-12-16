unit GC.Timing;

interface

uses
  System.SyncObjs, System.Classes, System.Generics.Collections, System.SysUtils,
  Core.Snapshots;

type
  TGameCubeEventType = type Byte;

  TGameCubeTimingCallback = procedure(Deadline, CyclesLate, UserData: UInt64) of object;

  TGameCubeTiming = class
  private
    type
      TEvent = record
        Kind: TGameCubeEventType;
        Deadline, UserData: UInt64;
        Relative: Boolean;
      end;
  private
    FHandlers: TList<TGameCubeTimingCallback>;
    FEvents: TList<TEvent>;
    FPostedPending: Integer;
    FPostedEvents: TThreadList<TEvent>;
    procedure CollectPostedEvents(Clock: UInt64);
    function FindEvent(Kind: TGameCubeEventType; UserData: UInt64): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RegisterEvent(Kind: TGameCubeEventType; const Handler: TGameCubeTimingCallback);
    procedure CancelEvents(Kind: TGameCubeEventType);
    procedure Clear;
    procedure Post(Kind: TGameCubeEventType; Deadline, UserData: UInt64; Relative: Boolean = False);
    procedure Schedule(Kind: TGameCubeEventType; Deadline: UInt64; UserData: UInt64 = 0);
    function Reschedule(Kind: TGameCubeEventType; Deadline: UInt64; UserData: UInt64 = 0): Boolean;
    function IsScheduled(Kind: TGameCubeEventType): Boolean; overload;
    function IsScheduled(Kind: TGameCubeEventType; UserData: UInt64): Boolean; overload;
    function NextDeadline(Clock: UInt64 = 0): UInt64;
    procedure DispatchDue(Clock: UInt64);
    procedure SerializeState(State: TStateArchive; Clock: UInt64 = 0);
  end;

implementation

constructor TGameCubeTiming.Create;
begin
  inherited;
  FHandlers := TList<TGameCubeTimingCallback>.Create;
  FEvents := TList<TEvent>.Create;
  FPostedEvents := TThreadList<TEvent>.Create;
  FPostedEvents.Duplicates := dupAccept;
end;

destructor TGameCubeTiming.Destroy;
begin
  FPostedEvents.Free;
  FEvents.Free;
  FHandlers.Free;
  inherited;
end;

procedure TGameCubeTiming.RegisterEvent(Kind: TGameCubeEventType; const Handler: TGameCubeTimingCallback);
begin
  if (Kind <> FHandlers.Count) or not Assigned(Handler) then
    raise EArgumentException.Create('Invalid GameCube timing event registration');
  FHandlers.Add(Handler);
end;

procedure TGameCubeTiming.Clear;
begin
  FPostedEvents.Clear;
  FEvents.Clear;
end;

procedure TGameCubeTiming.Post(Kind: TGameCubeEventType; Deadline, UserData: UInt64; Relative: Boolean);
begin
  var Event: TEvent;
  Event.Kind := Kind;
  Event.Deadline := Deadline;
  Event.UserData := UserData;
  Event.Relative := Relative;
  var Pending := FPostedEvents.LockList;
  try
    Pending.Add(Event);
    TInterlocked.Exchange(FPostedPending, 1);
  finally
    FPostedEvents.UnlockList;
  end;
end;

procedure TGameCubeTiming.CollectPostedEvents(Clock: UInt64);
begin
  // Producer and consumer update the flag under the queue lock. Empty polls
  // need no lock, and a concurrent post stays pending for the next poll.
  if TInterlocked.CompareExchange(FPostedPending, 0, 0) = 0 then
    Exit;
  var Pending := FPostedEvents.LockList;
  try
    for var Event in Pending do
      if Event.Relative then
        Schedule(Event.Kind, Clock + Event.Deadline, Event.UserData)
      else
        Schedule(Event.Kind, Event.Deadline, Event.UserData);
    Pending.Clear;
    TInterlocked.Exchange(FPostedPending, 0);
  finally
    FPostedEvents.UnlockList;
  end;
end;

function TGameCubeTiming.FindEvent(Kind: TGameCubeEventType; UserData: UInt64): Integer;
begin
  for var Index := 0 to FEvents.Count - 1 do
  begin
    var Event: ^TEvent := @FEvents.List[Index];
    if (Event^.Kind = Kind) and (Event^.UserData = UserData) then
      Exit(Index);
  end;
  Result := -1;
end;

function TGameCubeTiming.IsScheduled(Kind: TGameCubeEventType): Boolean;
begin
  // GX stores the duration of its pending slice in UserData. A new burst
  // must not postpone that slice or schedule a second one during clock debt.
  for var Index := 0 to FEvents.Count - 1 do
    if FEvents.List[Index].Kind = Kind then
      Exit(True);
  Result := False;
end;

function TGameCubeTiming.IsScheduled(Kind: TGameCubeEventType; UserData: UInt64): Boolean;
begin
  Result := FindEvent(Kind, UserData) >= 0;
end;

procedure TGameCubeTiming.CancelEvents(Kind: TGameCubeEventType);
begin
  var Pending := FPostedEvents.LockList;
  try
    for var Index := Pending.Count - 1 downto 0 do
      if Pending[Index].Kind = Kind then
        Pending.Delete(Index);
  finally
    FPostedEvents.UnlockList;
  end;
  for var Index := FEvents.Count - 1 downto 0 do
    if FEvents[Index].Kind = Kind then
      FEvents.Delete(Index);
end;

procedure TGameCubeTiming.Schedule(Kind: TGameCubeEventType; Deadline, UserData: UInt64);
begin
  if Kind >= FHandlers.Count then
    raise EArgumentException.Create('Unknown GameCube timing event');
  if Deadline = High(UInt64) then
    Exit;

  // Insert after existing entries with the same deadline. The queue retains
  // insertion order for simultaneous callbacks, including across snapshots.
  var Index := FEvents.Count;
  while (Index > 0) and (FEvents.List[Index - 1].Deadline > Deadline) do
    Dec(Index);
  var Event: TEvent;
  Event.Kind := Kind;
  Event.Deadline := Deadline;
  Event.UserData := UserData;
  Event.Relative := False;
  FEvents.Insert(Index, Event);
end;

function TGameCubeTiming.Reschedule(Kind: TGameCubeEventType; Deadline, UserData: UInt64): Boolean;
begin
  var Index := FindEvent(Kind, UserData);
  if Index >= 0 then
  begin
    if FEvents.List[Index].Deadline = Deadline then
      Exit(False);
    FEvents.Delete(Index);
  end;
  Result := Deadline <> High(UInt64);
  if Result then
    Schedule(Kind, Deadline, UserData);
end;

function TGameCubeTiming.NextDeadline(Clock: UInt64): UInt64;
begin
  CollectPostedEvents(Clock);
  if FEvents.Count = 0 then
    Exit(High(UInt64));
  Result := FEvents.List[0].Deadline;
end;

procedure TGameCubeTiming.DispatchDue(Clock: UInt64);
begin
  while True do
  begin
    CollectPostedEvents(Clock);
    if (FEvents.Count = 0) or (FEvents.List[0].Deadline > Clock) then
      Break;
    var Event := FEvents[0];
    FEvents.Delete(0);
    var Handler := FHandlers[Event.Kind];
    Handler(Event.Deadline, Clock - Event.Deadline, Event.UserData);
  end;
end;

procedure TGameCubeTiming.SerializeState(State: TStateArchive; Clock: UInt64);
const
  MaxSnapshotEvents = 65536;
begin
  if State.Loading then
    Clear
  else
    CollectPostedEvents(Clock);
  var Count := FEvents.Count;
  State.Field(Count, SizeOf(Count));
  if (Count < 0) or (Count > MaxSnapshotEvents) or ((State.Version < 15) and (Count > FHandlers.Count)) then
    raise EReadError.Create('Invalid GameCube timing event count');
  var PreviousDeadline := UInt64(0);
  var LegacyKinds: set of Byte := [];
  for var Index := 0 to Count - 1 do
  begin
    var Event := Default(TEvent);
    if not State.Loading then
      Event := FEvents[Index];
    State.Field(Event.Kind, SizeOf(Event.Kind));
    State.Field(Event.Deadline, SizeOf(Event.Deadline));
    if State.Version >= 15 then
      State.Field(Event.UserData, SizeOf(Event.UserData));
    if State.Loading then
    begin
      if (Event.Kind >= FHandlers.Count) or (Event.Deadline < PreviousDeadline) or
        ((State.Version < 15) and (Byte(Event.Kind) in LegacyKinds)) then
        raise EReadError.Create('Invalid GameCube timing event queue');
      Include(LegacyKinds, Byte(Event.Kind));
      PreviousDeadline := Event.Deadline;
      FEvents.Add(Event);
    end;
  end;
end;

end.

