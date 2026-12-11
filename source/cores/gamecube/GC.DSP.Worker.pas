unit GC.DSP.Worker;

interface

uses
  System.Classes, System.SyncObjs, System.SysUtils;

type
  EGameCubeDSPLLE = class(Exception);

  TGameCubeDSPRunUntil = procedure(Clock: UInt64) of object;

  TGameCubeDSPWorker = class(TThread)
  private
    FRunUntil: TGameCubeDSPRunUntil;
    FWake, FDone: TEvent;
    FClock: UInt64;
    FError: string;
    FStarted: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(RunUntil: TGameCubeDSPRunUntil);
    destructor Destroy; override;
    procedure Advance(Clock: UInt64);
  end;

implementation

constructor TGameCubeDSPWorker.Create(RunUntil: TGameCubeDSPRunUntil);
begin
  FRunUntil := RunUntil;
  FWake := TEvent.Create(nil, False, False, '');
  FDone := TEvent.Create(nil, False, False, '');
  inherited Create(False);
  FStarted := True;
end;

destructor TGameCubeDSPWorker.Destroy;
begin
  if FStarted then
  begin
    Terminate;
    FWake.SetEvent;
    WaitFor;
  end;
  FDone.Free;
  FWake.Free;
  inherited;
end;

procedure TGameCubeDSPWorker.Execute;
begin
  while not Terminated do
  begin
    FWake.WaitFor(INFINITE);
    if Terminated then
      Break;
    try
      FError := '';
      FRunUntil(FClock);
    except
      on E: Exception do
        FError := E.ClassName + ': ' + E.Message;
    end;
    FDone.SetEvent;
  end;
end;

procedure TGameCubeDSPWorker.Advance(Clock: UInt64);
begin
  FClock := Clock;
  FWake.SetEvent;
  if FDone.WaitFor(INFINITE) <> wrSignaled then
    raise EGameCubeDSPLLE.Create('GameCube DSP worker wait failed');
  if FError <> '' then
    raise EGameCubeDSPLLE.Create(FError);
end;

end.

