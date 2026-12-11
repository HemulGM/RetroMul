unit GC.Broadband.Transport;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  GC.Broadband;

type
  TGameCubeBufferedEthernetLink = class(TInterfacedObject, IGameCubeEthernetLink)
  private
    type
      TWorker = class(TThread)
      private
        FLink: IGameCubeEthernetLink;
        FLock: TCriticalSection;
        FWake: TEvent;
        FIncoming, FOutgoing: TQueue<TBytes>;
        FStarted: Boolean;
      protected
        procedure Execute; override;
      public
        constructor Create(const Link: IGameCubeEthernetLink);
        destructor Destroy; override;
        function Enqueue(const Frame: TBytes): Boolean;
        function Dequeue(out Frame: TBytes): Boolean;
      end;
  private
    FWorker: TWorker;
  public
    constructor Create(const Link: IGameCubeEthernetLink);
    destructor Destroy; override;
    function Send(const Frame: TBytes): Boolean;
    function Receive(out Frame: TBytes): Boolean;
  end;

implementation

const
  MaxQueuedFrames = 256;
  FramesPerPoll = 32;
  ReceivePollMs = 2;

constructor TGameCubeBufferedEthernetLink.TWorker.Create(const Link: IGameCubeEthernetLink);
begin
  FLink := Link;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FIncoming := TQueue<TBytes>.Create;
  FOutgoing := TQueue<TBytes>.Create;
  inherited Create(False);
  FStarted := True;
end;

destructor TGameCubeBufferedEthernetLink.TWorker.Destroy;
begin
  if FStarted then
  begin
    Terminate;
    FWake.SetEvent;
    WaitFor;
  end;
  FOutgoing.Free;
  FIncoming.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

procedure TGameCubeBufferedEthernetLink.TWorker.Execute;
begin
  while not Terminated do
  begin
    for var Index := 1 to FramesPerPoll do
    begin
      var Frame: TBytes;
      FLock.Acquire;
      try
        if FOutgoing.Count = 0 then
          Break;
        Frame := FOutgoing.Dequeue;
      finally
        FLock.Release;
      end;
      if Terminated then
        Exit;
      FLink.Send(Frame);
    end;
    for var Index := 1 to FramesPerPoll do
    begin
      if Terminated then
        Exit;
      var Frame: TBytes;
      if not FLink.Receive(Frame) then
        Break;
      FLock.Acquire;
      try
        if FIncoming.Count < MaxQueuedFrames then
          FIncoming.Enqueue(Frame);
      finally
        FLock.Release;
      end;
    end;
    FWake.WaitFor(ReceivePollMs);
  end;
end;

function TGameCubeBufferedEthernetLink.TWorker.Enqueue(const Frame: TBytes): Boolean;
begin
  FLock.Acquire;
  try
    Result := FOutgoing.Count < MaxQueuedFrames;
    if Result then
      FOutgoing.Enqueue(Frame);
  finally
    FLock.Release;
  end;
  if Result then
    FWake.SetEvent;
end;

function TGameCubeBufferedEthernetLink.TWorker.Dequeue(out Frame: TBytes): Boolean;
begin
  FLock.Acquire;
  try
    Result := FIncoming.Count <> 0;
    if Result then
      Frame := FIncoming.Dequeue;
  finally
    FLock.Release;
  end;
end;

constructor TGameCubeBufferedEthernetLink.Create(const Link: IGameCubeEthernetLink);
begin
  inherited Create;
  FWorker := TWorker.Create(Link);
end;

destructor TGameCubeBufferedEthernetLink.Destroy;
begin
  FWorker.Free;
  inherited;
end;

function TGameCubeBufferedEthernetLink.Send(const Frame: TBytes): Boolean;
begin
  Result := FWorker.Enqueue(Frame);
end;

function TGameCubeBufferedEthernetLink.Receive(out Frame: TBytes): Boolean;
begin
  Result := FWorker.Dequeue(Frame);
end;

end.

