unit Core.Netplay;

interface

uses
  System.SysUtils, System.Net.Socket;

{$SCOPEDENUMS ON}

const
  NETPLAY_DEFAULT_PORT = 55435;

type
  ENetplay = class(Exception);

  TNetplayRole = (Disabled, Host, Guest);

  TNetplayOptions = record
    Role: TNetplayRole;
    Address: string;
    Port: Word;
  end;

  INetplayCore = interface
    ['{016B40DB-E361-448E-A7D4-40AD2902552B}']
    procedure ConfigureNetplay(const Options: TNetplayOptions);
    function IsNetplayActive: Boolean;
  end;

  // Owned by the emulation worker. Both peers must supply identical
  // compatibility data. Frame payloads are opaque to the transport and can
  // differ between peers. Each payload can contain up to 4096 bytes.
  TNetplaySession = class
  private
    FSocket: System.Net.Socket.TSocket;
    FCancelled: TFunc<Boolean>;
    FFrame: UInt64;
    FReady: Boolean;
    procedure CheckCancelled;
    procedure ReadExact(var Buffer: array of Byte; Deadline: Int64);
    procedure SendPacket(Kind: Byte; Frame: UInt64; const Payload: TBytes);
    function ReceivePacket(Kind: Byte; Frame: UInt64): TBytes;
  public
    constructor Create(const Options: TNetplayOptions; const Compatibility: TBytes; const Cancelled: TFunc<Boolean> = nil);
    destructor Destroy; override;
    function ExchangeFrame(const LocalInput: TBytes): TBytes;
    property Frame: UInt64 read FFrame;
  end;

implementation

uses
  System.Diagnostics, System.SyncObjs
  {$IFDEF MSWINDOWS}, Winapi.WinSock2{$ENDIF}
  {$IFDEF POSIX}, Posix.NetinetIn, Posix.NetinetTCP, Posix.SysSocket{$ENDIF};

const
  WireMagic: array[0..3] of Byte = (Ord('R'), Ord('M'), Ord('N'), Ord('P'));
  WireVersion = 1;
  HeaderSize = 20;
  MaxPayload = 4096;
  HelloPacket = 1;
  InputPacket = 2;
  PollMs = 100;
  TimeoutMs = 5000;
  {$IF Defined(LINUX) or Defined(ANDROID)}
  // MSG_NOSIGNAL in the Linux and Android socket ABI.
  SendNoSignal = $4000;
  {$ENDIF}

{$IFDEF MSWINDOWS}

type
  TNetplayClientSocket = class(System.Net.Socket.TSocket)
  protected
    procedure DoConnect; override;
  public
    Cancelled: TFunc<Boolean>;
  end;

procedure TNetplayClientSocket.DoConnect;
var
  Mode: Cardinal;
  SocketError, OptionSize: Integer;
begin
  Mode := 1;
  if Winapi.WinSock2.ioctlsocket(Handle, Longint(FIONBIO), Mode) <> 0 then
    raise ENetplay.CreateFmt('Unable to configure the LAN socket (%d)', [WSAGetLastError]);

  var Destination := Addr;
  if Winapi.WinSock2.connect(Handle, TSockAddr(Destination), SizeOf(Destination)) <> 0 then
  begin
    SocketError := WSAGetLastError;
    // Winsock reports the pending connect as WSAEWOULDBLOCK.
    if SocketError <> WSAEWOULDBLOCK then
      raise ENetplay.CreateFmt('Unable to connect to the LAN host (%d)', [SocketError]);
    var Deadline := TStopwatch.GetTimeStamp + TStopwatch.Frequency * ConnectTimeout div 1000;
    repeat
      if Assigned(Cancelled) and Cancelled() then
        raise EAbort.Create('LAN netplay stopped');
      if TStopwatch.GetTimeStamp >= Deadline then
        raise ENetplay.Create('Timed out connecting to the LAN host');
      var Writable := System.Net.Socket.TFDSet.Create(Self);
      var Failed := System.Net.Socket.TFDSet.Create(Self);
      if Select(nil, @Writable, @Failed, PollMs * 1000) <> TWaitResult.wrSignaled then
        Continue;
      OptionSize := SizeOf(SocketError);
      if Winapi.WinSock2.getsockopt(Handle, SOL_SOCKET, SO_ERROR,
        PAnsiChar(@SocketError), OptionSize) <> 0 then
        SocketError := WSAGetLastError;
      if SocketError <> 0 then
        raise ENetplay.CreateFmt('Unable to connect to the LAN host (%d)', [SocketError]);
      Break;
    until False;
  end;

  Mode := 0;
  if Winapi.WinSock2.ioctlsocket(Handle, Longint(FIONBIO), Mode) <> 0 then
    raise ENetplay.CreateFmt('Unable to configure the LAN socket (%d)', [WSAGetLastError]);
  FState := [TSocketState.Connected, TSocketState.Client];
end;
{$ENDIF}

procedure WriteNumber(Buffer: PByte; Number: UInt64; Count: Integer);
begin
  for var Index := 0 to Count - 1 do
  begin
    Buffer[Index] := Byte(Number and $FF);
    Number := Number shr 8;
  end;
end;

function ReadNumber(Buffer: PByte; Count: Integer): UInt64;
begin
  Result := 0;
  for var Index := Count - 1 downto 0 do
    Result := (Result shl 8) or Buffer[Index];
end;

procedure CloseSocket(Socket: System.Net.Socket.TSocket);
begin
  if Socket = nil then
    Exit;
  try
    // The RTL graceful close tries shutdown on a listening socket.
    if TSocketState.Connected in Socket.State then
      Socket.Close(True);
  finally
    Socket.Free;
  end;
end;

constructor TNetplaySession.Create(const Options: TNetplayOptions; const Compatibility: TBytes; const Cancelled: TFunc<Boolean>);
begin
  inherited Create;
  FCancelled := Cancelled;
  if (Options.Role = TNetplayRole.Disabled) or (Options.Port = 0) or
    ((Options.Role = TNetplayRole.Guest) and (Options.Address = '')) then
    raise ENetplay.Create('Invalid LAN netplay endpoint');
  CheckCancelled;
  if Options.Role = TNetplayRole.Host then
  begin
    var Listener := System.Net.Socket.TSocket.Create(TSocketType.TCP);
    try
      var BindAddress := Options.Address;
      if BindAddress = '' then
        BindAddress := '0.0.0.0';
      Listener.Listen(BindAddress, '', Options.Port, 1);
      repeat
        CheckCancelled;
        FSocket := Listener.Accept(PollMs);
      until FSocket <> nil;
    finally
      CloseSocket(Listener);
    end;
  end
  else
  begin
    {$IFDEF MSWINDOWS}
    var Client := TNetplayClientSocket.Create(TSocketType.TCP);
    Client.Cancelled := Cancelled;
    FSocket := Client;
    {$ELSE}
    FSocket := System.Net.Socket.TSocket.Create(TSocketType.TCP);
    {$ENDIF}
    FSocket.ConnectTimeout := TimeoutMs;
    FSocket.Connect('', Options.Address, '', Options.Port);
  end;

  FSocket.SendTimeout := TimeoutMs;
  var Enabled: Integer := 1;
  {$IFDEF MSWINDOWS}
  if Winapi.WinSock2.setsockopt(FSocket.Handle, IPPROTO_TCP, TCP_NODELAY,
    PAnsiChar(@Enabled), SizeOf(Enabled)) <> 0 then
    raise ENetplay.Create('Unable to set TCP_NODELAY');
  {$ENDIF}
  {$IFDEF POSIX}
  if Posix.SysSocket.setsockopt(FSocket.Handle, IPPROTO_TCP, TCP_NODELAY,
    Enabled, SizeOf(Enabled)) <> 0 then
    raise ENetplay.Create('Unable to set TCP_NODELAY');
  {$IFDEF MACOS}
  // Darwin-only socket option, marked platform in the Delphi RTL.
  {$WARN SYMBOL_PLATFORM OFF}
  if Posix.SysSocket.setsockopt(FSocket.Handle, SOL_SOCKET, SO_NOSIGPIPE,
    Enabled, SizeOf(Enabled)) <> 0 then
    raise ENetplay.Create('Unable to set SO_NOSIGPIPE');
  {$WARN SYMBOL_PLATFORM DEFAULT}
  {$ENDIF}
  {$ENDIF}

  SendPacket(HelloPacket, 0, Compatibility);
  var Remote := ReceivePacket(HelloPacket, 0);
  if (Length(Remote) <> Length(Compatibility)) or
    ((Length(Remote) > 0) and not CompareMem(@Remote[0], @Compatibility[0], Length(Remote))) then
    raise ENetplay.Create('LAN netplay requires matching game, core settings and initial state');
  FReady := True;
end;

destructor TNetplaySession.Destroy;
begin
  CloseSocket(FSocket);
  inherited;
end;

procedure TNetplaySession.CheckCancelled;
begin
  if Assigned(FCancelled) and FCancelled() then
    raise EAbort.Create('LAN netplay stopped');
end;

procedure TNetplaySession.ReadExact(var Buffer: array of Byte; Deadline: Int64);
begin
  var Offset := 0;
  while Offset < Length(Buffer) do
  begin
    CheckCancelled;
    if TStopwatch.GetTimeStamp >= Deadline then
      raise ENetplay.Create('LAN netplay timed out waiting for the other player');
    var Readable := System.Net.Socket.TFDSet.Create(FSocket);
    if System.Net.Socket.TSocket.Select(@Readable, nil, nil, PollMs * 1000) <> TWaitResult.wrSignaled then
      Continue;
    var Received := FSocket.Receive(Buffer, Offset, Length(Buffer) - Offset, []);
    if Received <= 0 then
      raise ENetplay.Create('The other LAN player disconnected');
    Inc(Offset, Received);
  end;
end;

procedure TNetplaySession.SendPacket(Kind: Byte; Frame: UInt64; const Payload: TBytes);
begin
  if Length(Payload) > MaxPayload then
    raise ENetplay.Create('LAN netplay payload exceeds the protocol limit');
  var Packet: TBytes;
  SetLength(Packet, HeaderSize + Length(Payload));
  Move(WireMagic[0], Packet[0], SizeOf(WireMagic));
  Packet[4] := WireVersion;
  Packet[5] := Kind;
  WriteNumber(@Packet[8], Frame, 8);
  WriteNumber(@Packet[16], Length(Payload), 4);
  if Length(Payload) > 0 then
    Move(Payload[0], Packet[HeaderSize], Length(Payload));

  var Offset := 0;
  while Offset < Length(Packet) do
  begin
    CheckCancelled;
    {$IF Defined(LINUX) or Defined(ANDROID)}
    var Sent := Posix.SysSocket.send(FSocket.Handle, Packet[Offset],
      Length(Packet) - Offset, SendNoSignal);
    {$ELSE}
    var Sent := FSocket.Send(Packet, Offset, Length(Packet) - Offset, []);
    {$ENDIF}
    if Sent <= 0 then
      raise ENetplay.Create('Unable to send LAN netplay packet');
    Inc(Offset, Sent);
  end;
end;

function TNetplaySession.ReceivePacket(Kind: Byte; Frame: UInt64): TBytes;
var
  Header: array[0..HeaderSize - 1] of Byte;
begin
  var Deadline := TStopwatch.GetTimeStamp + TStopwatch.Frequency * TimeoutMs div 1000;
  ReadExact(Header, Deadline);
  if not CompareMem(@Header[0], @WireMagic[0], SizeOf(WireMagic)) or
    (Header[4] <> WireVersion) or (Header[6] <> 0) or (Header[7] <> 0) then
    raise ENetplay.Create('Incompatible LAN netplay protocol');
  if (Header[5] <> Kind) or (ReadNumber(@Header[8], 8) <> Frame) then
    raise ENetplay.CreateFmt('Unexpected LAN netplay packet at frame %d', [Frame]);
  var Size := ReadNumber(@Header[16], 4);
  if Size > MaxPayload then
    raise ENetplay.Create('Invalid LAN netplay packet size');
  SetLength(Result, Integer(Size));
  if Size > 0 then
    ReadExact(Result, Deadline);
end;

function TNetplaySession.ExchangeFrame(const LocalInput: TBytes): TBytes;
begin
  if not FReady then
    raise ENetplay.Create('LAN netplay session is closed');
  FReady := False;
  SendPacket(InputPacket, FFrame, LocalInput);
  Result := ReceivePacket(InputPacket, FFrame);
  Inc(FFrame);
  FReady := True;
end;

end.

