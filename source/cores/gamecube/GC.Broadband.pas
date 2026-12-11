unit GC.Broadband;

interface

uses
  System.SysUtils, Core.Snapshots;

type
  TGameCubeMAC = array[0..5] of Byte;

  IGameCubeEthernetLink = interface
    ['{5617B848-7CB9-4C5B-A421-F9BD9F05E08B}']
    function Send(const Frame: TBytes): Boolean;
    function Receive(out Frame: TBytes): Boolean;
  end;

  TGameCubeBroadband = class
  private
    FLink: IGameCubeEthernetLink;
    FMAC: TGameCubeMAC;
    FMemory: array[0..4095] of Byte;
    FTx: array[0..1517] of Byte;
    FCommandSet, FMX, FWriting: Boolean;
    FAddress: Word;
    FInterrupt, FInterruptMask: Byte;
    function ReadWord(Address: Integer): Word;
    procedure WriteWord(Address: Integer; Value: Word);
    procedure WriteByte(Value: Byte);
    procedure RaiseInterrupt(Mask: Byte);
    procedure SendFrame;
    procedure ReceiveFrame(const Frame: TBytes);
    function AcceptFrame(const Frame: TBytes): Boolean;
  public
    constructor Create(const Link: IGameCubeEthernetLink; const MAC: TGameCubeMAC);
    procedure Reset;
    procedure Select;
    procedure WriteImmediate(Value: Cardinal; Count: Integer);
    function ReadImmediate(Count: Integer): Cardinal;
    procedure TransferDMA(Memory: PByte; Count: Cardinal; Writing: Boolean);
    procedure Poll;
    function InterruptPending: Boolean;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

const
  Control = $00;
  RxMode = $01;
  RxStatus = $05;
  InterruptMask = $08;
  InterruptStatus = $09;
  RingFirst = $0A;
  RingWrite = $16;
  RingRead = $18;
  RingLast = $1A;
  EthernetAddress = $20;
  MulticastTable = $26;
  TxCount = $3E;
  TxData = $48;
  ReceiveEnable = $08;
  IRQReceive = $02;
  IRQTransmit = $04;
  IRQTransmitError = $10;
  IRQReceiveFull = $80;

constructor TGameCubeBroadband.Create(const Link: IGameCubeEthernetLink; const MAC: TGameCubeMAC);
begin
  inherited Create;
  FLink := Link;
  FMAC := MAC;
  Reset;
end;

procedure TGameCubeBroadband.Reset;
begin
  FillChar(FMemory, SizeOf(FMemory), 0);
  FillChar(FTx, SizeOf(FTx), 0);
  FInterrupt := 0;
  FInterruptMask := 0;
  FMemory[RxMode] := 1;
  FMemory[$30] := $84;
  FMemory[$31] := $1E;
  FMemory[$3D] := $3C;
  Move(FMAC, FMemory[EthernetAddress], SizeOf(FMAC));
  Select;
end;

procedure TGameCubeBroadband.Select;
begin
  FCommandSet := False;
  FMX := False;
  FWriting := False;
  FAddress := 0;
end;

function TGameCubeBroadband.ReadWord(Address: Integer): Word;
begin
  Result := Word(FMemory[Address + 1]) shl 8 or FMemory[Address];
end;

procedure TGameCubeBroadband.WriteWord(Address: Integer; Value: Word);
begin
  FMemory[Address] := Byte(Value);
  FMemory[Address + 1] := Byte(Value shr 8);
end;

procedure TGameCubeBroadband.RaiseInterrupt(Mask: Byte);
begin
  FMemory[InterruptStatus] := FMemory[InterruptStatus] or Mask;
  if FMemory[InterruptMask] and Mask <> 0 then
    FInterrupt := FInterrupt or $80;
end;

procedure TGameCubeBroadband.SendFrame;
begin
  var Count := Integer(ReadWord(TxCount));
  if (Count >= 14) and (Count <= Length(FTx)) and (FLink <> nil) then
  begin
    var Frame: TBytes;
    SetLength(Frame, Count);
    Move(FTx, Frame[0], Count);
    if FLink.Send(Frame) then
      RaiseInterrupt(IRQTransmit)
    else
      RaiseInterrupt(IRQTransmitError);
  end
  else
    RaiseInterrupt(IRQTransmitError);
  WriteWord(TxCount, 0);
end;

procedure TGameCubeBroadband.WriteByte(Value: Byte);
begin
  if FAddress = TxData then
  begin
    var Index := ReadWord(TxCount);
    if Index < Length(FTx) then
      FTx[Index] := Value;
    WriteWord(TxCount, (Index + 1) and $FFF);
    Exit;
  end;
  case FAddress of
    Control:
      begin
        FMemory[Control] := Value and ReceiveEnable;
        if Value and $04 <> 0 then
          SendFrame;
      end;
    InterruptMask:
      begin
        FMemory[InterruptMask] := Value;
        if FMemory[InterruptStatus] and Value <> 0 then
          FInterrupt := FInterrupt or $80;
      end;
    InterruptStatus:
      FMemory[InterruptStatus] := FMemory[InterruptStatus] and not Value;
    TxCount, TxCount + 1:
      ;
  else
    FMemory[FAddress and $FFF] := Value;
  end;
  Inc(FAddress);
end;

procedure TGameCubeBroadband.WriteImmediate(Value: Cardinal; Count: Integer);
begin
  if not FCommandSet then
  begin
    FCommandSet := True;
    var Command := Value shr ((4 - Count) * 8);
    FMX := Command and $80000000 <> 0;
    if FMX then
    begin
      FAddress := Word(Command shr 8);
      FWriting := Command and $40000000 <> 0;
    end
    else
    begin
      FAddress := (Command shr 8) and $3F;
      FWriting := Command and $4000 <> 0;
    end;
    Exit;
  end;
  if not FWriting then
    Exit;
  if FMX then
    for var Index := 0 to Count - 1 do
      WriteByte(Byte(Value shr (24 - 8 * Index)))
  else
    case FAddress of
      2:
        FInterruptMask := Byte(Value shr ((4 - Count) * 8));
      3:
        begin
          FInterrupt := FInterrupt and not Byte(Value shr ((4 - Count) * 8));
          if ReadWord(RingRead) <> ReadWord(RingWrite) then
            RaiseInterrupt(IRQReceive);
        end;
    end;
end;

function TGameCubeBroadband.ReadImmediate(Count: Integer): Cardinal;
begin
  Result := 0;
  if FMX then
  begin
    for var Index := 0 to Count - 1 do
    begin
      Result := Result or (Cardinal(FMemory[FAddress and $FFF]) shl (24 - Index * 8));
      Inc(FAddress);
    end;
    Exit;
  end;
  case FAddress of
    0:
      Result := $04020200;
    1:
      Result := 0;
    2:
      Result := FInterruptMask;
    3:
      Result := FInterrupt;
    4:
      Result := $D107;
    5:
      Result := $4E;
  end;
  Result := Result shl ((4 - Count) * 8);
  Inc(FAddress, Count);
end;

procedure TGameCubeBroadband.TransferDMA(Memory: PByte; Count: Cardinal; Writing: Boolean);
begin
  if Count = 0 then
    Exit;
  if Writing then
  begin
    if FMX and FWriting and (FAddress = TxData) then
      for var Index := 0 to Count - 1 do
        WriteByte(Memory[Index]);
  end
  else
    for var Index := 0 to Count - 1 do
    begin
      Memory[Index] := FMemory[FAddress and $FFF];
      Inc(FAddress);
    end;
end;

function TGameCubeBroadband.AcceptFrame(const Frame: TBytes): Boolean;
begin
  if (Length(Frame) < 14) or (Length(Frame) > Length(FTx)) then
    Exit(False);
  var Mode := FMemory[RxMode];
  if (Mode and 1 <> 0) or CompareMem(@Frame[0], @FMemory[EthernetAddress], 6) then
    Exit(True);
  if (Frame[0] and 1 = 0) then
    Exit(False);
  if (Frame[0] = $FF) and (Frame[1] = $FF) and (Frame[2] = $FF) and
    (Frame[3] = $FF) and (Frame[4] = $FF) and (Frame[5] = $FF) then
    Exit(Mode and $10 <> 0);
  if Mode and 4 <> 0 then
    Exit(True);
  var CRC: Cardinal := $FFFFFFFF;
  for var Index := 0 to 5 do
  begin
    var Value := Frame[Index];
    for var Bit := 0 to 7 do
    begin
      var Carry := (CRC shr 31) xor (Value and 1);
      CRC := CRC shl 1;
      if Carry <> 0 then
        CRC := CRC xor $04C11DB7;
      Value := Value shr 1;
    end;
  end;
  var Hash := CRC shr 26;
  Result := FMemory[MulticastTable + Hash div 8] and (1 shl (Hash mod 8)) <> 0;
end;

procedure TGameCubeBroadband.ReceiveFrame(const Frame: TBytes);
begin
  if not AcceptFrame(Frame) then
    Exit;
  var First := ReadWord(RingFirst);
  var Last := ReadWord(RingLast);
  var Start := ReadWord(RingWrite);
  var ReadPage := ReadWord(RingRead);
  if (First = 0) or (First >= Last) or (Last >= 16) or (Start < First) or (Start > Last) then
    Exit;
  var Pages := (Length(Frame) + 4 + 255) div 256;
  var Next := Start;
  for var Page := 1 to Pages do
  begin
    Next := First + ((Next - First + 1) mod (Last - First + 1));
    if (Next = ReadPage) or (Next = Start) then
    begin
      RaiseInterrupt(IRQReceiveFull);
      Exit;
    end;
  end;
  var RxFlags := Byte(0);
  if Frame[0] and 1 <> 0 then
    RxFlags := $20;
  var Descriptor := Cardinal(Next) or (Cardinal(Length(Frame) + 4) shl 12) or (Cardinal(RxFlags) shl 24);
  for var Index := 0 to 3 do
    FMemory[Start * 256 + Index] := Byte(Descriptor shr (Index * 8));
  for var Index := 0 to High(Frame) do
  begin
    var Page := First + ((Start - First + (Index + 4) div 256) mod (Last - First + 1));
    FMemory[Page * 256 + ((Index + 4) and $FF)] := Frame[Index];
  end;
  WriteWord(RingWrite, Next);
  FMemory[RxStatus] := RxFlags;
  RaiseInterrupt(IRQReceive);
end;

procedure TGameCubeBroadband.Poll;
begin
  if (FLink = nil) or (FMemory[Control] and ReceiveEnable = 0) then
    Exit;
  var Frame: TBytes;
  for var Index := 0 to 15 do
  begin
    if not FLink.Receive(Frame) then
      Break;
    ReceiveFrame(Frame);
  end;
end;

function TGameCubeBroadband.InterruptPending: Boolean;
begin
  Result := FInterrupt and FInterruptMask <> 0;
end;

procedure TGameCubeBroadband.SerializeState(State: TStateArchive);
begin
  State.Field(FMemory, SizeOf(FMemory));
  State.Field(FTx, SizeOf(FTx));
  State.Field(FCommandSet, SizeOf(FCommandSet));
  State.Field(FMX, SizeOf(FMX));
  State.Field(FWriting, SizeOf(FWriting));
  State.Field(FAddress, SizeOf(FAddress));
  State.Field(FInterrupt, SizeOf(FInterrupt));
  State.Field(FInterruptMask, SizeOf(FInterruptMask));
end;

end.

