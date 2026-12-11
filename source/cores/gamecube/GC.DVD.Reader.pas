unit GC.DVD.Reader;

interface

uses
  System.Classes, System.Generics.Collections, System.SyncObjs, System.SysUtils,
  GC.Disc;

type
  TGameCubeDVDReader = class(TThread)
  private
    type
      TReadRequest = class
        Offset: Int64;
        Count: Integer;
        Data: TBytes;
        Failed, Abandoned, Completed: Boolean;
        Done: TEvent;
        constructor Create(Position: Int64; Length: Integer);
        destructor Destroy; override;
      end;
  private
    FDisc: TGameCubeDisc;
    FWake: TEvent;
    FLock: TCriticalSection;
    FQueue: TQueue<UInt64>;
    FRequests: TObjectDictionary<UInt64, TReadRequest>;
    FNextID: UInt64;
    FStarted: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(Disc: TGameCubeDisc);
    destructor Destroy; override;
    function Read(Offset: Int64; Count: Integer): UInt64;
    function Finish(ID: UInt64; out Data: TBytes): Boolean;
    procedure Discard(ID: UInt64);
  end;

implementation

constructor TGameCubeDVDReader.TReadRequest.Create(Position: Int64; Length: Integer);
begin
  inherited Create;
  Offset := Position;
  Count := Length;
  Done := TEvent.Create(nil, True, False, '');
end;

destructor TGameCubeDVDReader.TReadRequest.Destroy;
begin
  Done.Free;
  inherited;
end;

constructor TGameCubeDVDReader.Create(Disc: TGameCubeDisc);
begin
  FDisc := Disc;
  FWake := TEvent.Create(nil, False, False, '');
  FLock := TCriticalSection.Create;
  FQueue := TQueue<UInt64>.Create;
  FRequests := TObjectDictionary<UInt64, TReadRequest>.Create([doOwnsValues]);
  inherited Create(False);
  FStarted := True;
end;

destructor TGameCubeDVDReader.Destroy;
begin
  if FStarted then
  begin
    Terminate;
    FWake.SetEvent;
    WaitFor;
  end;
  FRequests.Free;
  FQueue.Free;
  FLock.Free;
  FWake.Free;
  inherited;
end;

procedure TGameCubeDVDReader.Execute;
begin
  while not Terminated do
  begin
    var ID: UInt64 := 0;
    var Request: TReadRequest := nil;
    FLock.Acquire;
    try
      if FQueue.Count <> 0 then
      begin
        ID := FQueue.Dequeue;
        Request := FRequests[ID];
        if Request.Abandoned then
        begin
          FRequests.Remove(ID);
          Continue;
        end;
      end;
    finally
      FLock.Release;
    end;
    if Request = nil then
    begin
      FWake.WaitFor(INFINITE);
      Continue;
    end;
    try
      Request.Data := FDisc.ReadAt(Request.Offset, Request.Count);
    except
      on E: Exception do
        Request.Failed := True;
    end;
    FLock.Acquire;
    try
      if Request.Abandoned then
        FRequests.Remove(ID)
      else
      begin
        Request.Completed := True;
        Request.Done.SetEvent;
      end;
    finally
      FLock.Release;
    end;
  end;
end;

function TGameCubeDVDReader.Read(Offset: Int64; Count: Integer): UInt64;
begin
  FLock.Acquire;
  try
    Inc(FNextID);
    Result := FNextID;
    var Request := TReadRequest.Create(Offset, Count);
    try
      FRequests.Add(Result, Request);
    except
      Request.Free;
      raise;
    end;
    try
      FQueue.Enqueue(Result);
    except
      FRequests.Remove(Result);
      raise;
    end;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

function TGameCubeDVDReader.Finish(ID: UInt64; out Data: TBytes): Boolean;
begin
  FLock.Acquire;
  var Request: TReadRequest;
  try
    Request := FRequests[ID];
  finally
    FLock.Release;
  end;
  if Request.Done.WaitFor(INFINITE) <> wrSignaled then
    raise EReadError.Create('GameCube DVD reader wait failed');
  FLock.Acquire;
  try
    Data := Request.Data;
    Result := not Request.Failed;
    FRequests.Remove(ID);
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeDVDReader.Discard(ID: UInt64);
begin
  FLock.Acquire;
  try
    var Request: TReadRequest;
    if not FRequests.TryGetValue(ID, Request) then
      Exit;
    if Request.Completed then
      FRequests.Remove(ID)
    else
      Request.Abandoned := True;
  finally
    FLock.Release;
  end;
end;

end.

