unit GC.LinkTransport;

interface

uses
  System.Net.Socket, System.SysUtils, GC.Broadband, GC.Interfaces;

type
  TGameCubeEthernetTunnel = class(TInterfacedObject, IGameCubeEthernetLink)
  private
    FListener, FSocket: TSocket;
    FPeer: string;
    FPort: Word;
    FTAPServer: Boolean;
    FRetryAt: Int64;
    FRx: array[0..1519] of Byte;
    FRead, FExpected: Integer;
    function Connect: Boolean;
    procedure Disconnect;
  public
    constructor Create(const Peer: string; Port: Word; TAPServer: Boolean = False);
    destructor Destroy; override;
    function Send(const Frame: TBytes): Boolean;
    function Receive(out Frame: TBytes): Boolean;
  end;

  TGameCubeJoyBusServer = class(TInterfacedObject, IGameCubeJoyBusDevice)
  private
    FCommandListener, FClockListener, FCommand, FClock: TSocket;
    FLastClock: UInt64;
    procedure Disconnect;
  public
    constructor Create;
    destructor Destroy; override;
    function Exchange(const Request: TBytes; ReplyBytes: Integer; Clock: UInt64): TBytes;
  end;

implementation

uses
  System.Diagnostics, System.SyncObjs
  {$IFDEF MSWINDOWS}
    , Winapi.WinSock2
  {$ENDIF}
  {$IF Defined(LINUX) or Defined(ANDROID)}, Posix.SysSocket{$ENDIF};

const
  MaxEthernetFrame = 1518;
  GCClockRate = 486000000;
  GBAClockRate = 16777216;
  JoyBusCommandPort = $D6BA;
  JoyBusClockPort = $C10C;
  JoyBusTimeoutMs = 100;

procedure CloseSocket(var Socket: System.Net.Socket.TSocket);
begin
  if Socket = nil then
    Exit;
  try
    if TSocketState.Connected in Socket.State then
      Socket.Close(True);
  finally
    FreeAndNil(Socket);
  end;
end;

function SocketReadable(Socket: System.Net.Socket.TSocket; TimeoutMs: Integer): Boolean;
begin
  var Readable := System.Net.Socket.TFDSet.Create(Socket);
  Result := System.Net.Socket.TSocket.Select(@Readable, nil, nil, TimeoutMs * 1000) = TWaitResult.wrSignaled;
end;

procedure SendBuffer(Socket: System.Net.Socket.TSocket; const Buffer: array of Byte);
begin
  var Offset := 0;
  while Offset < Length(Buffer) do
  begin
    {$IF Defined(LINUX) or Defined(ANDROID)}
    var Sent := Posix.SysSocket.send(Socket.Handle, Buffer[Offset], Length(Buffer) - Offset, $4000); // MSG_NOSIGNAL
    {$ELSE}
    var Sent := Socket.Send(Buffer[Offset], Length(Buffer) - Offset, []);
    {$ENDIF}
    if Sent <= 0 then
      raise ESocketError.Create('GameCube link peer disconnected');
    Inc(Offset, Sent);
  end;
end;

constructor TGameCubeEthernetTunnel.Create(const Peer: string; Port: Word; TAPServer: Boolean);
begin
  inherited Create;
  FPeer := Peer;
  FPort := Port;
  FTAPServer := TAPServer;
  FExpected := 2;
  if not TAPServer and SameText(Peer, 'listen') then
  begin
    FListener := System.Net.Socket.TSocket.Create(TSocketType.TCP);
    FListener.Listen('0.0.0.0', '', FPort, 1);
  end;
end;

destructor TGameCubeEthernetTunnel.Destroy;
begin
  Disconnect;
  CloseSocket(FListener);
  inherited;
end;

function TGameCubeEthernetTunnel.Connect: Boolean;
begin
  if FSocket <> nil then
    Exit(True);
  if FListener <> nil then
    FSocket := FListener.Accept(0)
  else if TStopwatch.GetTimeStamp >= FRetryAt then
  begin
    FRetryAt := TStopwatch.GetTimeStamp + TStopwatch.Frequency;
    FSocket := System.Net.Socket.TSocket.Create(TSocketType.TCP);
    FSocket.ConnectTimeout := 25;
    FSocket.Connect('', FPeer, '', FPort);
  end;
  Result := FSocket <> nil;
  if Result then
    FSocket.SendTimeout := 100;
end;

procedure TGameCubeEthernetTunnel.Disconnect;
begin
  CloseSocket(FSocket);
  FRead := 0;
  FExpected := 2;
end;

function TGameCubeEthernetTunnel.Send(const Frame: TBytes): Boolean;
begin
  Result := False;
  if (Length(Frame) < 14) or (Length(Frame) > MaxEthernetFrame) then
    Exit;
  try
    if not Connect then
      Exit;
    var Packet: TBytes;
    SetLength(Packet, 2 + Length(Frame));
    var LowerByte := Ord(not FTAPServer);
    Packet[LowerByte] := Byte(Length(Frame));
    Packet[1 - LowerByte] := Byte(Length(Frame) shr 8);
    Move(Frame[0], Packet[2], Length(Frame));
    SendBuffer(FSocket, Packet);
    Result := True;
  except
    on E: ESocketError do
      Disconnect;
  end;
end;

function TGameCubeEthernetTunnel.Receive(out Frame: TBytes): Boolean;
begin
  Result := False;
  try
    if not Connect then
      Exit;
    while SocketReadable(FSocket, 0) do
    begin
      var Count := FSocket.Receive(FRx[FRead], FExpected - FRead, []);
      if Count <= 0 then
        raise ESocketError.Create('GameCube Ethernet tunnel peer disconnected');
      Inc(FRead, Count);
      if FRead = FExpected then
      begin
        if FExpected = 2 then
        begin
          var LowerByte := Ord(not FTAPServer);
          FExpected := 2 + Integer(FRx[1 - LowerByte]) * 256 + FRx[LowerByte];
          if (FExpected < 16) or (FExpected > Length(FRx)) then
            raise ESocketError.Create('Invalid GameCube Ethernet frame length');
        end
        else
        begin
          SetLength(Frame, FExpected - 2);
          Move(FRx[2], Frame[0], Length(Frame));
          FRead := 0;
          FExpected := 2;
          Exit(True);
        end;
      end;
    end;
  except
    on E: ESocketError do
      Disconnect;
  end;
end;

constructor TGameCubeJoyBusServer.Create;
begin
  inherited Create;
  FCommandListener := System.Net.Socket.TSocket.Create(TSocketType.TCP);
  FClockListener := System.Net.Socket.TSocket.Create(TSocketType.TCP);
  FCommandListener.Listen('127.0.0.1', '', JoyBusCommandPort, 1);
  FClockListener.Listen('127.0.0.1', '', JoyBusClockPort, 1);
end;

destructor TGameCubeJoyBusServer.Destroy;
begin
  Disconnect;
  CloseSocket(FCommandListener);
  CloseSocket(FClockListener);
  inherited;
end;

procedure TGameCubeJoyBusServer.Disconnect;
begin
  CloseSocket(FCommand);
  CloseSocket(FClock);
  FLastClock := 0;
end;

function TGameCubeJoyBusServer.Exchange(const Request: TBytes; ReplyBytes: Integer; Clock: UInt64): TBytes;
begin
  Result := nil;
  try
    if FCommand = nil then
    begin
      FCommand := FCommandListener.Accept(0);
      if FCommand <> nil then
        FCommand.SendTimeout := JoyBusTimeoutMs;
    end;
    if FClock = nil then
    begin
      FClock := FClockListener.Accept(0);
      if FClock <> nil then
        FClock.SendTimeout := JoyBusTimeoutMs;
    end;
    if (FCommand = nil) or (FClock = nil) then
      Exit;
    var Elapsed := UInt64(GCClockRate div 60);
    if (FLastClock <> 0) and (Clock >= FLastClock) then
      Elapsed := Clock - FLastClock;
    FLastClock := Clock;
    var Clocks := Cardinal(Elapsed * GBAClockRate div GCClockRate);
    var ClockMessage: array[0..3] of Byte;
    for var Index := 0 to 3 do
      ClockMessage[Index] := Byte(Clocks shr (24 - 8 * Index));
    SendBuffer(FClock, ClockMessage);
    SendBuffer(FCommand, Request);
    SetLength(Result, ReplyBytes);
    var Read := 0;
    var Timer := TStopwatch.StartNew;
    while Read < ReplyBytes do
    begin
      var Remaining := JoyBusTimeoutMs - Timer.ElapsedMilliseconds;
      if (Remaining <= 0) or not SocketReadable(FCommand, Remaining) then
        raise ESocketError.Create('GameCube JoyBus response timed out');
      var Count := FCommand.Receive(Result, Read, ReplyBytes - Read, []);
      if Count <= 0 then
        raise ESocketError.Create('GameCube JoyBus peer disconnected');
      Inc(Read, Count);
    end;
  except
    on E: ESocketError do
    begin
      Disconnect;
      Result := nil;
    end;
  end;
end;

end.

