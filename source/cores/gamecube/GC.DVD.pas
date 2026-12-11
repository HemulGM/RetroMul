unit GC.DVD;

interface

uses
  System.Classes, System.SysUtils, GC.Disc, GC.Memory.Types, GC.DVD.Reader,
  Core.Snapshots;

type
  TGameCubeResolveDisc = function(Identity: UInt64): TGameCubeDisc of object;

  TGameCubeDiscInterface = class
  private
    type
      TDiscCommand = record
        Opcode, Offset, Length, DMAAddress, DMALength: Cardinal;
      end;

      TDiscRead = packed record
        Deadline: UInt64;
        Offset: Int64;
        Destination, Count: Cardinal;
      end;

      TPendingRead = record
        Read: TDiscRead;
        Request: UInt64;
      end;

      TDriveState = (Ready, ReadyNoReads, CoverOpened, DiscChanged, MotorStopped, DiscIDNotRead);

      TReadAhead = record
        StartClock, EndClock, StartOffset, EndOffset, BufferStart: UInt64;
      end;
  private
    FRAM: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FDisc, FBootDisc, FPendingDisc: TGameCubeDisc;
    FInsertDeadline: UInt64;
    FResolveDisc: TGameCubeResolveDisc;
    FReader: TGameCubeDVDReader;
    FCommandReads: TArray<TPendingRead>;
    FNextRead: Integer;
    FStreamRead: UInt64;
    FStreamReadOffset: Int64;
    FRegs: array[0..8] of Cardinal;
    FError: Cardinal;
    FDriveState: TDriveState;
    FCommand: TDiscCommand;
    FCommandDeadline: UInt64;
    FReadAhead: TReadAhead;
    FStreamEnabled, FStreaming, FStopAtEnd: Boolean;
    FStreamStart, FQueuedStart, FStreamPosition: Int64;
    FStreamLength, FQueuedLength: Cardinal;
    FStreamSample: Integer;
    FStreamBlock: array[0..31] of Byte;
    FStreamCache: array[0..$7FFF] of Byte;
    FStreamCacheStart: Int64;
    FStreamCacheSize: Integer;
    FLastSample, FPreviousSample: array[0..1] of Integer;
    procedure SetMedia(Disc: TGameCubeDisc);
    procedure ClearDriveState(DriveState: TDriveState);
    function ReadError: Cardinal;
    function ResolveMedia(Identity: UInt64): TGameCubeDisc;
    procedure StartTrack;
    procedure ReadStreamBlock;
    procedure Fail(Code: Cardinal);
    procedure BeginCommand(Clock: UInt64);
    function GetCommandRead(out Offset: Int64; out Count: Cardinal): Boolean;
    procedure QueueCommandRead(Index: Integer);
    procedure CancelCommandReads;
    procedure FinishCommandRead;
    procedure SerializeCommandReads(State: TStateArchive);
    function QueueRead(Offset: Int64; Count: Integer): UInt64;
    procedure CancelRead(var ID: UInt64);
    procedure PrefetchStream(Offset: Int64);
    function ScheduleRead(Offset, Count: UInt64; Clock: UInt64): UInt64;
    procedure Execute;
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Disc: TGameCubeDisc; const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess = nil);
    destructor Destroy; override;
    procedure Reset;
    procedure ResetDrive(SpinUp: Boolean);
    procedure ChangeDisc(Disc: TGameCubeDisc; Clock: UInt64);
    function ReadReg(Offset: Cardinal): Cardinal;
    procedure WriteReg(Offset, Value: Cardinal; Clock: UInt64);
    procedure Advance(Clock: UInt64);
    function InterruptPending: Boolean;
    function ReadAudio(out Left, Right: SmallInt): Boolean;
    function NextEvent: UInt64;
    property MountedDisc: TGameCubeDisc read FDisc;
    property PendingDisc: TGameCubeDisc read FPendingDisc;
    property OnResolveDisc: TGameCubeResolveDisc read FResolveDisc write FResolveDisc;
  end;

implementation

uses
  System.Math, HW.Arithmetic;

const
  DiscStatus = 0;
  DiscCover = 1;
  DiscCommand0 = 2;
  DiscCommand1 = 3;
  DiscCommand2 = 4;
  DiscDmaAddress = 5;
  DiscDmaLength = 6;
  DiscControl = 7;
  DiscImmediate = 8;
  DiscErrorFlag = $04;
  DiscComplete = $10;
  DiscBreak = $40;
  DiscStatusFlags = DiscErrorFlag or DiscComplete or DiscBreak;
  DiscStatusMasks = DiscStatusFlags shr 1;
  DiscStart = 1;
  CoverOpen = 1;
  CoverMask = 2;
  CoverInterrupt = 4;
  DiscMotorStopped = $020400;
  DiscNoID = $020401;
  DiscMediumNotPresent = $023A00;
  DiscInvalidPeriod = $052402;
  DiscMediumChanged = $062800;
  DriveStatus: array[TGameCubeDiscInterface.TDriveState] of Byte = (0, 0, 1, 2, 4, 5);
  DiscStreamBlockSamples = 28;
  DiscCommandLatency = 145800; // 0.3 ms at the GameCube CPU clock.
  DiscCPUClock = 486000000;
  DiscReadLatency = UInt64(DiscCPUClock) * 600 div 1000000;
  DiscECCBytes = 32 * 1024;
  MaxDiscReadChunks = $04000000 div DiscECCBytes + 1;
  DiscBufferBytes = 1024 * 1024;
  DiscBufferBytesPerSecond = 32 * 1024 * 1024;
  DiscInnerRadius = 0.024;
  DiscOuterRadius = 0.038;
  DiscTrackPitch = 0.00000074;
  DiscTurnsPerSecond = 28.5;

constructor TGameCubeDiscInterface.Create(Disc: TGameCubeDisc; const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess);
begin
  inherited Create;
  FDisc := Disc;
  FBootDisc := Disc;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
end;

destructor TGameCubeDiscInterface.Destroy;
begin
  FReader.Free;
  inherited;
end;

procedure TGameCubeDiscInterface.Reset;
begin
  CancelCommandReads;
  CancelRead(FStreamRead);
  if FDisc <> FBootDisc then
    FreeAndNil(FReader);
  FDisc := FBootDisc;
  FPendingDisc := nil;
  FInsertDeadline := 0;
  FillChar(FRegs, SizeOf(FRegs), 0);
  FCommandDeadline := 0;
  if FDisc = nil then
  begin
    FRegs[DiscCover] := CoverOpen;
    ClearDriveState(TDriveState.CoverOpened);
  end
  else
  begin
    // Direct boot emulates the IPL's first read of the disc ID and audio setup.
    ClearDriveState(TDriveState.ReadyNoReads);
    FStreamEnabled := FDisc.Header[8] <> 0;
  end;
end;

procedure TGameCubeDiscInterface.ClearDriveState(DriveState: TDriveState);
begin
  CancelRead(FStreamRead);
  FDriveState := DriveState;
  FError := 0;
  FReadAhead := Default(TReadAhead);
  FStreamEnabled := False;
  FStreaming := False;
  FStopAtEnd := False;
  FStreamStart := 0;
  FStreamLength := 0;
  FStreamPosition := 0;
  FQueuedStart := 0;
  FQueuedLength := 0;
  FStreamSample := DiscStreamBlockSamples;
  FStreamCacheSize := 0;
  FillChar(FLastSample, SizeOf(FLastSample), 0);
  FillChar(FPreviousSample, SizeOf(FPreviousSample), 0);
end;

procedure TGameCubeDiscInterface.ResetDrive(SpinUp: Boolean);
begin
  if FDisc = nil then
    ClearDriveState(TDriveState.CoverOpened)
  else if SpinUp then
    ClearDriveState(TDriveState.DiscIDNotRead)
  else
    ClearDriveState(TDriveState.DiscChanged);
end;

function TGameCubeDiscInterface.ReadError: Cardinal;
begin
  case FDriveState of
    TDriveState.CoverOpened:
      Result := DiscMediumNotPresent;
    TDriveState.DiscChanged:
      Result := DiscMediumChanged;
    TDriveState.MotorStopped:
      Result := DiscMotorStopped;
    TDriveState.DiscIDNotRead:
      Result := DiscNoID;
  else
    Result := 0;
  end;
end;

procedure TGameCubeDiscInterface.SetMedia(Disc: TGameCubeDisc);
begin
  if FDisc = Disc then
    Exit;
  CancelCommandReads;
  CancelRead(FStreamRead);
  FreeAndNil(FReader);
  var Aborted := False;
  if FCommandDeadline <> 0 then
  begin
    FCommandDeadline := 0;
    FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
    Aborted := True;
  end;
  FDisc := Disc;
  ResetDrive(False);
  if Aborted then
    Fail(DiscMediumNotPresent);
  if Disc = nil then
    FRegs[DiscCover] := FRegs[DiscCover] or CoverOpen or CoverInterrupt
  else
    FRegs[DiscCover] := (FRegs[DiscCover] and not Cardinal(CoverOpen)) or CoverInterrupt;
end;

procedure TGameCubeDiscInterface.ChangeDisc(Disc: TGameCubeDisc; Clock: UInt64);
begin
  if (FDisc = Disc) and (FPendingDisc = nil) then
    Exit;
  SetMedia(nil);
  FPendingDisc := Disc;
  if Disc = nil then
    FInsertDeadline := 0
  else
    FInsertDeadline := Clock + DiscCPUClock;
end;

function TGameCubeDiscInterface.ResolveMedia(Identity: UInt64): TGameCubeDisc;
begin
  if Identity = 0 then
    Exit(nil);
  if (FBootDisc <> nil) and (FBootDisc.MediaIdentity = Identity) then
    Exit(FBootDisc);
  if (FDisc <> nil) and (FDisc.MediaIdentity = Identity) then
    Exit(FDisc);
  if (FPendingDisc <> nil) and (FPendingDisc.MediaIdentity = Identity) then
    Exit(FPendingDisc);
  Result := nil;
  if Assigned(FResolveDisc) then
    Result := FResolveDisc(Identity);
  if Result = nil then
    raise EReadError.CreateFmt('GameCube snapshot requires disc %.16x.', [Identity]);
end;

function TGameCubeDiscInterface.ReadReg(Offset: Cardinal): Cardinal;
begin
  if Offset = $24 then
    Exit(1);
  Result := FRegs[Offset shr 2];
end;

procedure TGameCubeDiscInterface.WriteReg(Offset, Value: Cardinal; Clock: UInt64);
begin
  if Offset = $24 then
    Exit;
  Advance(Clock);
  var Reg := Offset shr 2;
  case Reg of
    DiscStatus:
      begin
        FRegs[Reg] := (Value and DiscStatusMasks) or
          (FRegs[Reg] and DiscStatusFlags and not Value);
        if (Value and 1 <> 0) and (FCommandDeadline <> 0) then
        begin
          CancelCommandReads;
          if FCommand.Opcode shr 24 = $A8 then
            FReadAhead := Default(TReadAhead);
          FCommandDeadline := 0;
          FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
          FRegs[Reg] := FRegs[Reg] or DiscBreak;
        end;
      end;
    DiscCover:
      FRegs[Reg] := (Value and 2) or (FRegs[Reg] and 5 and not (Value and 4));
    DiscDmaAddress:
      FRegs[Reg] := Value and $03FFFFE0;
    DiscDmaLength:
      FRegs[Reg] := Value and $03FFFFE0;
    DiscControl:
      begin
        FRegs[Reg] := (Value and 6) or (FRegs[Reg] and DiscStart);
        if (Value and DiscStart <> 0) and (FCommandDeadline = 0) then
          BeginCommand(Clock);
      end;
  else
    FRegs[Reg] := Value;
  end;
end;

function DiscRadius(Offset: UInt64): Double;
begin
  // For a spiral of constant track pitch and data density, the byte offset is proportional
  // to the area between the inner edge and the current position.
  Result := Sqrt(Sqr(DiscInnerRadius) +
    (Offset / GC_DISC_SIZE) * (Sqr(DiscOuterRadius) - Sqr(DiscInnerRadius)));
end;

function DiscStreamingClocks(Offset, Count: UInt64): UInt64;
begin
  var Radius := DiscRadius(Offset + Count div 2);
  var Speed := (2.1 + (Radius - DiscInnerRadius) / (DiscOuterRadius - DiscInnerRadius) *
    (3.325 - 2.1)) * (1024 * 1024);
  Result := Trunc(Count * Double(DiscCPUClock) / Speed);
end;

function DiscSeekClocks(Head, Offset, Clock: UInt64): UInt64;
begin
  var Radius := DiscRadius(Offset);
  var Distance := Abs(Radius - DiscRadius(Head));
  var Seconds: Double;
  if Distance < 0.001 then
    Seconds := 0.035 + Distance * 50
  else
    Seconds := 0.075 + Distance * 4.5;
  Result := Trunc(Seconds * DiscCPUClock);
  var Phase := Frac(Radius / DiscTrackPitch) -
    Frac((Clock + Result) / DiscCPUClock * DiscTurnsPerSecond);
  if Phase < 0 then
    Phase := Phase + 1;
  Inc(Result, Trunc(Phase * DiscCPUClock / DiscTurnsPerSecond));
end;

function TGameCubeDiscInterface.ScheduleRead(Offset, Count: UInt64; Clock: UInt64): UInt64;
const
  SectorMask = UInt64(DiscECCBytes - 1);
begin
  Result := Clock + DiscReadLatency;
  if Count = 0 then
    Exit;

  var BufferStart: UInt64 := 0;
  var BufferEnd: UInt64 := 0;
  if FReadAhead.EndOffset <> 0 then
  begin
    BufferStart := FReadAhead.BufferStart;
    if Clock >= FReadAhead.EndClock then
      BufferEnd := FReadAhead.EndOffset
    else
    begin
      BufferEnd := FReadAhead.StartOffset;
      if Clock > FReadAhead.StartClock then
        Inc(BufferEnd, ((Clock - FReadAhead.StartClock) * (FReadAhead.EndOffset - FReadAhead.StartOffset) div
          (FReadAhead.EndClock - FReadAhead.StartClock)) and not SectorMask);
    end;
  end;

  var Head := BufferEnd;
  var Block := Offset and not SectorMask;
  var FirstBlock := Block;
  if Block < BufferStart then
  begin
    BufferStart := 0;
    BufferEnd := 0;
  end;

  var Sought := False;
  SetLength(FCommandReads, (Count + (Offset and SectorMask) + SectorMask) div DiscECCBytes);
  var Destination := FCommand.DMAAddress;
  for var Index := 0 to High(FCommandReads) do
  begin
    var Bytes := Min(Count, UInt64(DiscECCBytes) - (Offset and SectorMask));
    if (Block >= BufferStart) and (Block < BufferEnd) then
      Inc(Result, Bytes * DiscCPUClock div DiscBufferBytesPerSecond)
    else
    begin
      if Block <> Head then
      begin
        Sought := True;
        Inc(Result, DiscSeekClocks(Head, Block, Result));
      end
      else
        Inc(Result, DiscStreamingClocks(Block, DiscECCBytes));
      Head := Block + DiscECCBytes;
    end;
    FCommandReads[Index].Read.Deadline := Result;
    FCommandReads[Index].Read.Offset := Offset;
    FCommandReads[Index].Read.Destination := Destination;
    FCommandReads[Index].Read.Count := Cardinal(Bytes);
    QueueCommandRead(Index);
    Inc(Destination, Cardinal(Bytes));
    Inc(Offset, Bytes);
    Dec(Count, Bytes);
    Inc(Block, DiscECCBytes);
  end;

  // Retain the block before the most recent read and refill the rest in the background.
  if (BufferStart <> BufferEnd) and (Block <= BufferStart + 2 * DiscECCBytes) then
    Exit;
  var ReadAheadEnd := Block + DiscBufferBytes - 2 * DiscECCBytes;
  if Sought then
    ReadAheadEnd := Max(ReadAheadEnd, FirstBlock + DiscBufferBytes);
  FReadAhead.BufferStart := 0;
  if ReadAheadEnd > DiscBufferBytes then
    FReadAhead.BufferStart := ReadAheadEnd - DiscBufferBytes;
  FReadAhead.StartOffset := Max(Block, BufferEnd);
  FReadAhead.EndOffset := Min(ReadAheadEnd, UInt64(GC_DISC_SIZE));
  FReadAhead.StartClock := Result;
  FReadAhead.EndClock := Result;
  if FReadAhead.EndOffset > FReadAhead.StartOffset then
    Inc(FReadAhead.EndClock, DiscStreamingClocks(FReadAhead.StartOffset, FReadAhead.EndOffset - FReadAhead.StartOffset));
end;

procedure TGameCubeDiscInterface.BeginCommand(Clock: UInt64);
begin
  FCommand.Opcode := FRegs[DiscCommand0];
  FCommand.Offset := FRegs[DiscCommand1];
  FCommand.Length := FRegs[DiscCommand2];
  FCommand.DMAAddress := FRegs[DiscDmaAddress];
  FCommand.DMALength := FRegs[DiscDmaLength];
  FRegs[DiscControl] := FRegs[DiscControl] or DiscStart;
  FCommandDeadline := Clock + DiscCommandLatency;
  if FCommand.Opcode shr 24 = $A8 then
  begin
    var Subcommand := Byte(FCommand.Opcode);
    if (Subcommand = $40) and (FDriveState = TDriveState.DiscIDNotRead) then
      FDriveState := TDriveState.ReadyNoReads
    else if (Subcommand in [0, $40]) and (FDriveState = TDriveState.ReadyNoReads) then
      FDriveState := TDriveState.Ready;
  end;
  var Offset: Int64;
  var Count: Cardinal;
  if GetCommandRead(Offset, Count) then
  try
    FCommandDeadline := ScheduleRead(Offset, Count, Clock);
  except
    CancelCommandReads;
    FCommandDeadline := 0;
    FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
    raise;
  end;
end;

function TGameCubeDiscInterface.GetCommandRead(out Offset: Int64; out Count: Cardinal): Boolean;
begin
  if (FCommand.Opcode shr 24 <> $A8) or not (Byte(FCommand.Opcode) in [0, $40]) or (ReadError <> 0) then
    Exit(False);
  if FCommand.Opcode and $FF = $40 then
  begin
    Offset := 0;
    Count := Min(Cardinal($20), FCommand.DMALength);
  end
  else
  begin
    Offset := Int64(FCommand.Offset) shl 2;
    Count := Min(FCommand.Length, FCommand.DMALength);
  end;
  Result := (FDisc <> nil) and (UInt64(FCommand.DMAAddress) + Count <= UInt64(FRAM.Size)) and FDisc.Contains(Offset, Count);
end;

function TGameCubeDiscInterface.QueueRead(Offset: Int64; Count: Integer): UInt64;
begin
  if FReader = nil then
    FReader := TGameCubeDVDReader.Create(FDisc);
  Result := FReader.Read(Offset, Count);
end;

procedure TGameCubeDiscInterface.CancelRead(var ID: UInt64);
begin
  if ID <> 0 then
  begin
    FReader.Discard(ID);
    ID := 0;
  end;
end;

procedure TGameCubeDiscInterface.QueueCommandRead(Index: Integer);
begin
  var Entry: ^TPendingRead := @FCommandReads[Index];
  Entry.Request := QueueRead(Entry.Read.Offset, Entry.Read.Count);
end;

procedure TGameCubeDiscInterface.CancelCommandReads;
begin
  for var Index := FNextRead to High(FCommandReads) do
    CancelRead(FCommandReads[Index].Request);
  FCommandReads := nil;
  FNextRead := 0;
end;

procedure TGameCubeDiscInterface.FinishCommandRead;
begin
  var Entry := FCommandReads[FNextRead];
  var Data: TBytes;
  var Error := ReadError;
  if Error = 0 then
  begin
    if not FReader.Finish(Entry.Request, Data) or (Cardinal(Length(Data)) <> Entry.Read.Count) then
      Error := $031100;
    FCommandReads[FNextRead].Request := 0;
  end;
  if Error <> 0 then
  begin
    CancelCommandReads;
    FCommandDeadline := 0;
    FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
    Fail(Error);
    Exit;
  end;

  try
    if Assigned(FBeforeRAM) then
      FBeforeRAM(Entry.Read.Destination, Entry.Read.Count);
    Move(Data[0], FRAM.Data[Entry.Read.Destination], Entry.Read.Count);
  except
    CancelCommandReads;
    FCommandDeadline := 0;
    FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
    raise;
  end;
  var EndAddress := Entry.Read.Destination + Entry.Read.Count;
  FRegs[DiscDmaAddress] := EndAddress;
  FRegs[DiscDmaLength] := FCommand.DMALength - (EndAddress - FCommand.DMAAddress);
  Inc(FNextRead);
  if FNextRead = Length(FCommandReads) then
  begin
    CancelCommandReads;
    FCommandDeadline := 0;
    FError := 0;
    FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
    FRegs[DiscStatus] := FRegs[DiscStatus] or DiscComplete;
  end;
end;

procedure TGameCubeDiscInterface.PrefetchStream(Offset: Int64);
begin
  CancelRead(FStreamRead);
  var Count := Integer(EnsureRange(FStreamStart + FStreamLength - Offset, Int64(0), Int64(SizeOf(FStreamCache))));
  Count := Count - Count mod SizeOf(FStreamBlock);
  if FStreaming and (Count <> 0) then
  begin
    FStreamReadOffset := Offset;
    FStreamRead := QueueRead(Offset, Count);
  end;
end;

function TGameCubeDiscInterface.NextEvent: UInt64;
begin
  Result := High(UInt64);
  if FNextRead < Length(FCommandReads) then
    Result := FCommandReads[FNextRead].Read.Deadline
  else if FCommandDeadline <> 0 then
    Result := FCommandDeadline;
  if (FInsertDeadline <> 0) and (FInsertDeadline < Result) then
    Result := FInsertDeadline;
end;

procedure TGameCubeDiscInterface.Advance(Clock: UInt64);
begin
  while True do
  begin
    var Deadline := NextEvent;
    if (Deadline > Clock) or (Deadline = High(UInt64)) then
      Break;
    var CommandDue := FCommandDeadline = Deadline;
    if FNextRead < Length(FCommandReads) then
      CommandDue := FCommandReads[FNextRead].Read.Deadline = Deadline;
    if CommandDue then
    begin
      if FNextRead < Length(FCommandReads) then
        FinishCommandRead
      else
      begin
        FCommandDeadline := 0;
        Execute;
      end;
    end
    else
    begin
      FInsertDeadline := 0;
      SetMedia(FPendingDisc);
      FPendingDisc := nil;
    end;
  end;
end;

procedure TGameCubeDiscInterface.Fail(Code: Cardinal);
begin
  FError := Code;
  FRegs[DiscStatus] := FRegs[DiscStatus] or DiscErrorFlag;
end;

procedure TGameCubeDiscInterface.StartTrack;
begin
  FStreamStart := FQueuedStart;
  FStreamLength := FQueuedLength;
  FStreamPosition := FStreamStart;
  FStreamSample := DiscStreamBlockSamples;
  FStreamCacheSize := 0;
  FillChar(FLastSample, SizeOf(FLastSample), 0);
  FillChar(FPreviousSample, SizeOf(FPreviousSample), 0);
  FStreaming := FStreamLength >= SizeOf(FStreamBlock);
  PrefetchStream(FStreamPosition);
end;

procedure TGameCubeDiscInterface.ReadStreamBlock;
begin
  var Offset := FStreamPosition - FStreamCacheStart;
  if (Offset < 0) or (Offset + SizeOf(FStreamBlock) > FStreamCacheSize) then
  begin
    if (FStreamRead = 0) or (FStreamReadOffset <> FStreamPosition) then
      PrefetchStream(FStreamPosition);
    FStreamCacheSize := 0;
    var Data: TBytes;
    if FStreamRead <> 0 then
    begin
      var Pending := FStreamRead;
      FStreamRead := 0;
      if FReader.Finish(Pending, Data) and (Length(Data) >= SizeOf(FStreamBlock)) then
      begin
        FStreamCacheSize := Length(Data);
        Move(Data[0], FStreamCache, FStreamCacheSize);
      end;
    end;
    if FStreamCacheSize = 0 then
    begin
      // A failed read-ahead must not discard a block the drive can still read.
      FDisc.ReadInto(FStreamPosition, FStreamCache, SizeOf(FStreamBlock));
      FStreamCacheSize := SizeOf(FStreamBlock);
    end;
    FStreamCacheStart := FStreamPosition;
    PrefetchStream(FStreamCacheStart + FStreamCacheSize);
    Offset := 0;
  end;
  Move(FStreamCache[Integer(Offset)], FStreamBlock, SizeOf(FStreamBlock));
end;

function TGameCubeDiscInterface.ReadAudio(out Left, Right: SmallInt): Boolean;
const
  CoefficientA: array[0..3] of Integer = (0, 60, 115, 98);
  CoefficientB: array[0..3] of Integer = (0, 0, 52, 55);

  function Decode(Channel: Integer): SmallInt;
  begin
    var Filter := FStreamBlock[Channel] shr 4;
    var Scale := FStreamBlock[Channel] and 15;
    var Nibble := Integer(FStreamBlock[4 + FStreamSample] shr (Channel * 4) and 15);
    if Nibble >= 8 then
      Dec(Nibble, 16);
    var Predicted := 0;
    if Filter < 4 then
      Predicted := EnsureRange(ArithmeticShiftRight(FLastSample[Channel] * CoefficientA[Filter] -
          FPreviousSample[Channel] * CoefficientB[Filter] + 32, 6), -2097152, 2097151);
    FPreviousSample[Channel] := FLastSample[Channel];
    FLastSample[Channel] := Predicted + ArithmeticShiftRight(Nibble * 4096, Scale) * 64;
    Result := SmallInt(EnsureRange(ArithmeticShiftRight(FLastSample[Channel], 6), -32768, 32767));
  end;

begin
  Left := 0;
  Right := 0;
  if not FStreaming then
    Exit(False);
  if FStreamSample = DiscStreamBlockSamples then
  begin
    if FStreamPosition + SizeOf(FStreamBlock) > FStreamStart + FStreamLength then
    begin
      if FStopAtEnd then
      begin
        FStreaming := False;
        FStopAtEnd := False;
        Exit(False);
      end;
      StartTrack;
    end;
    try
      ReadStreamBlock;
    except
      on E: EReadError do
      begin
        FStreaming := False;
        Exit(False);
      end;
    end;
    Inc(FStreamPosition, SizeOf(FStreamBlock));
    FStreamSample := 0;
  end;
  Left := Decode(0);
  Right := Decode(1);
  Inc(FStreamSample);
  Result := True;
end;

procedure TGameCubeDiscInterface.Execute;
const
  DriveInfo: array[0..11] of Byte = (0, 0, 0, 2, $20, 6, 5, $26, $41, 0, 0, 0);
var
  Position: Int64;
  Count, Subcommand: Cardinal;
begin
  var Command := FCommand.Opcode;
  FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
  var Dest := FCommand.DMAAddress;
  if Command shr 24 <> $E0 then
    FError := 0;
  if Command shr 24 in [$A8, $E1, $E2, $E4] then
  begin
    var Error := ReadError;
    if Error <> 0 then
    begin
      CancelCommandReads;
      Fail(Error);
      Exit;
    end;
  end;
  case Command shr 24 of
    $12:
      begin
        Count := Min(Cardinal($20), FCommand.DMALength);
        if (Count < SizeOf(DriveInfo)) or (UInt64(Dest) + Count > UInt64(FRAM.Size)) then
        begin
          Fail($052100);
          Exit;
        end;
        if Assigned(FBeforeRAM) then
          FBeforeRAM(Dest, Count);
        FillChar(FRAM.Data[Dest], Count, 0);
        Move(DriveInfo, FRAM.Data[Dest], SizeOf(DriveInfo));
        FRegs[DiscDmaAddress] := Dest + Count;
        FRegs[DiscDmaLength] := FCommand.DMALength - Count;
      end;
    $A8:
      begin
        if not (Byte(Command) in [0, $40]) then
        begin
          Fail($052400);
          Exit;
        end;
        // Successful transfers with a payload finish in FinishCommandRead.
        if not GetCommandRead(Position, Count) or (Count <> 0) then
        begin
          Fail($052100);
          Exit;
        end;
      end;
    $AB:
      ;
    $E3:
      begin
        if FDriveState in [TDriveState.Ready, TDriveState.ReadyNoReads, TDriveState.DiscIDNotRead] then
          FDriveState := TDriveState.MotorStopped;
        CancelRead(FStreamRead);
        FStreaming := False;
        if Command and $120000 = $20000 then
          SetMedia(nil);
      end;
    $E0:
      begin
        FRegs[DiscImmediate] := Cardinal(DriveStatus[FDriveState]) shl 24 or FError;
        FError := 0;
      end;
    $E1, $E2:
      begin
        if not FStreamEnabled then
        begin
          Fail($052001);
          Exit;
        end;
        Subcommand := Command shr 16 and $FF;
        if Command shr 24 = $E1 then
          case Subcommand of
            0:
              begin
                Position := Int64(FCommand.Offset) shl 2;
                Count := FCommand.Length;
                if (Position = 0) and (Count = 0) then
                  FStopAtEnd := FStreaming
                else if (Count < SizeOf(FStreamBlock)) or not FDisc.Contains(Position, Count) then
                begin
                  Fail($052100);
                  Exit;
                end
                else if not FStopAtEnd then
                begin
                  FQueuedStart := Position;
                  FQueuedLength := Count;
                  if not FStreaming then
                    StartTrack;
                end;
              end;
            1:
              begin
                FStreaming := False;
                FStopAtEnd := False;
              end;
          else
            Fail($052401);
            Exit;
          end
        else
          case Subcommand of
            0:
              FRegs[DiscImmediate] := Ord(FStreaming);
            1:
              FRegs[DiscImmediate] := Cardinal((FStreamPosition and not Int64($7FFF)) shr 2);
            2:
              FRegs[DiscImmediate] := Cardinal(FStreamStart shr 2);
            3:
              FRegs[DiscImmediate] := FStreamLength;
          else
            Fail($052401);
            Exit;
          end;
      end;
    $E4:
      begin
        if FDriveState <> TDriveState.ReadyNoReads then
        begin
          Fail(DiscInvalidPeriod);
          Exit;
        end;
        FStreamEnabled := Command and $10000 <> 0;
        if not FStreamEnabled then
          FStreaming := False;
      end;
  else
    Fail($052000);
    Exit;
  end;
  FRegs[DiscStatus] := FRegs[DiscStatus] or DiscComplete;
end;

function TGameCubeDiscInterface.InterruptPending: Boolean;
begin
  Result := (((FRegs[DiscStatus] and DiscStatusFlags) and
    (FRegs[DiscStatus] shl 1)) <> 0) or
    (FRegs[DiscCover] and (CoverMask or CoverInterrupt) = (CoverMask or CoverInterrupt));
end;

procedure TGameCubeDiscInterface.SerializeState(State: TStateArchive);
begin
  if State.Loading then
  begin
    CancelCommandReads;
    CancelRead(FStreamRead);
  end;
  State.Field(FRegs, SizeOf(FRegs));
  State.Field(FError, SizeOf(FError));
  State.Field(FCommand, SizeOf(FCommand));
  State.Field(FCommandDeadline, SizeOf(FCommandDeadline));
  State.Field(FStreamEnabled, SizeOf(FStreamEnabled));
  State.Field(FStreaming, SizeOf(FStreaming));
  State.Field(FStopAtEnd, SizeOf(FStopAtEnd));
  State.Field(FStreamStart, SizeOf(FStreamStart));
  State.Field(FQueuedStart, SizeOf(FQueuedStart));
  State.Field(FStreamPosition, SizeOf(FStreamPosition));
  State.Field(FStreamLength, SizeOf(FStreamLength));
  State.Field(FQueuedLength, SizeOf(FQueuedLength));
  State.Field(FStreamSample, SizeOf(FStreamSample));
  State.Field(FStreamBlock, SizeOf(FStreamBlock));
  State.Field(FLastSample, SizeOf(FLastSample));
  State.Field(FPreviousSample, SizeOf(FPreviousSample));
  if State.Version >= 13 then
    State.Field(FReadAhead, SizeOf(FReadAhead))
  else if State.Loading then
    FReadAhead := Default(TReadAhead);
  if State.Version >= 19 then
  begin
    var Identity, PendingIdentity: UInt64;
    Identity := 0;
    PendingIdentity := 0;
    if not State.Loading then
    begin
      if FDisc <> nil then
        Identity := FDisc.MediaIdentity;
      if FPendingDisc <> nil then
        PendingIdentity := FPendingDisc.MediaIdentity;
    end;
    State.Field(Identity, SizeOf(Identity));
    State.Field(PendingIdentity, SizeOf(PendingIdentity));
    State.Field(FInsertDeadline, SizeOf(FInsertDeadline));
    if State.Loading then
    begin
      var Inserted := ResolveMedia(Identity);
      var Pending := ResolveMedia(PendingIdentity);
      if ((Inserted = nil) <> (FRegs[DiscCover] and CoverOpen <> 0)) or
        ((Pending = nil) <> (FInsertDeadline = 0)) or ((Pending <> nil) and (Inserted <> nil)) or
        ((Inserted = nil) and FStreaming) then
        raise EReadError.Create('Invalid GameCube snapshot drive media state.');
      if FDisc <> Inserted then
        FreeAndNil(FReader);
      FDisc := Inserted;
      FPendingDisc := Pending;
    end;
  end
  else if State.Loading then
  begin
    if FDisc <> FBootDisc then
      FreeAndNil(FReader);
    FDisc := FBootDisc;
    FPendingDisc := nil;
    FInsertDeadline := 0;
  end;
  if State.Version >= 20 then
  begin
    var DriveState := Ord(FDriveState);
    State.Field(DriveState, SizeOf(DriveState));
    if State.Loading then
    begin
      if (DriveState < Ord(Low(TDriveState))) or (DriveState > Ord(High(TDriveState))) or
        ((DriveState = Ord(TDriveState.CoverOpened)) <> (FDisc = nil)) then
        raise EReadError.Create('Invalid GameCube snapshot drive status.');
      FDriveState := TDriveState(DriveState);
    end;
  end
  else if State.Loading then
  begin
    if FDisc = nil then
      FDriveState := TDriveState.CoverOpened
    else
      FDriveState := TDriveState.ReadyNoReads;
  end;
  SerializeCommandReads(State);
  if State.Loading then
  begin
    FStreamCacheSize := 0;
    if (FStreamSample < 0) or (FStreamSample > DiscStreamBlockSamples) then
      raise EReadError.Create('Invalid GameCube drive snapshot state.');
    if (FReadAhead.EndClock < FReadAhead.StartClock) or (FReadAhead.BufferStart > FReadAhead.StartOffset) or
      (FReadAhead.StartOffset > FReadAhead.EndOffset) or (FReadAhead.EndOffset > GC_DISC_SIZE) then
      raise EReadError.Create('Invalid GameCube DVD read-ahead state.');
    if FStreaming then
      PrefetchStream(FStreamPosition);
  end;
end;

procedure TGameCubeDiscInterface.SerializeCommandReads(State: TStateArchive);
begin
  if State.Version < 21 then
  begin
    if State.Loading then
    begin
      var Offset: Int64;
      var Count: Cardinal;
      if (FCommandDeadline <> 0) and GetCommandRead(Offset, Count) and (Count <> 0) then
      begin
        SetLength(FCommandReads, 1);
        FCommandReads[0].Read.Deadline := FCommandDeadline;
        FCommandReads[0].Read.Offset := Offset;
        FCommandReads[0].Read.Destination := FCommand.DMAAddress;
        FCommandReads[0].Read.Count := Count;
        QueueCommandRead(0);
      end;
    end;
    Exit;
  end;

  var Remaining := Length(FCommandReads) - FNextRead;
  State.Field(Remaining, SizeOf(Remaining));
  if State.Loading then
  begin
    if (Remaining < 0) or (Remaining > MaxDiscReadChunks) then
      raise EReadError.Create('Invalid GameCube snapshot DVD DMA queue length.');
    SetLength(FCommandReads, Remaining);
  end;
  for var Index := FNextRead to High(FCommandReads) do
    State.Field(FCommandReads[Index].Read, SizeOf(TDiscRead));
  if not State.Loading or (Remaining = 0) then
    Exit;

  var Offset: Int64;
  var Count: Cardinal;
  if (FCommandDeadline = 0) or (FRegs[DiscControl] and DiscStart = 0) or not GetCommandRead(Offset, Count) then
    raise EReadError.Create('Invalid GameCube snapshot DVD DMA command.');
  var Destination := FCommandReads[0].Read.Destination;
  if (Destination < FCommand.DMAAddress) or (Destination >= FCommand.DMAAddress + Count) then
    raise EReadError.Create('Invalid GameCube snapshot DVD DMA destination.');
  var Transferred := Destination - FCommand.DMAAddress;
  Inc(Offset, Transferred);
  Dec(Count, Transferred);
  var Deadline := UInt64(0);
  for var Entry in FCommandReads do
  begin
    var Read := Entry.Read;
    if (Read.Destination <> Destination) or (Read.Offset <> Offset) or (Read.Count = 0) or
      (Read.Count > Count) or (Read.Deadline = 0) or (Read.Deadline < Deadline) then
      raise EReadError.Create('Invalid GameCube snapshot DVD DMA block.');
    Inc(Destination, Read.Count);
    Inc(Offset, Read.Count);
    Dec(Count, Read.Count);
    Deadline := Read.Deadline;
  end;
  if (Count <> 0) or (Deadline <> FCommandDeadline) then
    raise EReadError.Create('Incomplete GameCube snapshot DVD DMA queue.');
  for var Index := 0 to High(FCommandReads) do
    QueueCommandRead(Index);
end;

end.

