unit GC.EXI;

interface

uses
  System.SysUtils, System.Classes, Core.Snapshots, Core.Microphone,
  GC.Memory.Types, GC.Broadband;

const
  GCIPLSize = 2 * 1024 * 1024;
  GCEXIChannelCount = 3;

type
  EGameCubeMemoryCard = class(EReadError);

  TGameCubeMemoryCard = class
  private
    FData: TBytes;
    FDirty, FIRQ, FIRQEnabled: Boolean;
    FCommand: Byte;
    FAddress, FPosition: Cardinal;
    FBusyUntil: UInt64;
    FProgram: array[0..127] of Byte;
    procedure NextPageByte;
    procedure Advance(Clock: UInt64);
  public
    constructor Create(const Data: TBytes; Encoding: Word = 0);
    procedure Reset;
    procedure Select;
    procedure Deselect(Clock: UInt64);
    function Transfer(Value: Byte; Clock: UInt64): Byte;
    procedure TransferDMA(Memory: PByte; Count: Cardinal; Writing: Boolean; Clock: UInt64);
    function InterruptPending(Clock: UInt64): Boolean;
    procedure MarkSaved;
    procedure SerializeState(State: TStateArchive);
    property Data: TBytes read FData;
    property Dirty: Boolean read FDirty;
  end;

  TGameCubeMicrophoneSlot = (Disconnected, SlotA, SlotB);

  TGameCubeMicrophone = class
  private
    FStatus, FStatusLatch: Word;
    FCommand: Byte;
    FPosition, FReadOffset: Integer;
    FNextBlock: UInt64;
    FHasBlock, FOverflow: Boolean;
    FBlock: array[0..127] of SmallInt;
    FSource: IMicrophoneSource;
    FButton: Boolean;
    function BlockSamples: Integer;
    function SampleRate: Cardinal;
    function BlockTicks: UInt64;
    procedure SetStatus(Value: Word; Clock: UInt64);
    procedure CaptureBlock;
  public
    procedure Reset;
    procedure Select;
    function Transfer(Value: Byte; Clock: UInt64): Byte;
    function Advance(Clock: UInt64): Boolean;
    function Active: Boolean;
    procedure SerializeState(State: TStateArchive);
  end;

  TGameCubeEXI = class
  private
    type
      PChannel = ^TChannel;

      TChannel = record
        Status, Address, Length, Control, Data: Cardinal;
        CompleteAt: UInt64;
      end;
  private
    FChannels: array[0..GCEXIChannelCount - 1] of TChannel;
    FCards: array[0..1] of TGameCubeMemoryCard;
    FMicrophone: TGameCubeMicrophone;
    FMicrophoneSlot: TGameCubeMicrophoneSlot;
    FBroadband: TGameCubeBroadband;
    FBroadbandPollAt: UInt64;
    FMemory: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FIPLFonts, FIPLROM: TBytes;
    FSram: array[0..$43] of Byte;
    FRTCBase: Cardinal;
    FRTCBaseClock: UInt64;
    FRTCPhase: Cardinal;
    FIPLCommand, FIPLBytes, FIPLCursor: Cardinal;
    FRTCWritePending: Boolean;
    procedure SelectDevice(Channel: Integer; Previous, Current: Cardinal; Clock: UInt64);
    function DeviceCard(Channel: Integer): TGameCubeMemoryCard;
    function MicrophonePort(Channel: Integer): Boolean;
    function BroadbandSelected(Channel: Integer): Boolean; inline;
    function IPLTransfer(Value: Byte; Clock: UInt64): Byte;
    function Transfer(Channel: Integer; Value: Byte; Clock: UInt64): Byte;
    procedure BeginTransfer(Channel: Integer; Clock: UInt64);
  public
    constructor Create(const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess = nil);
    destructor Destroy; override;
    procedure Reset(Clock: UInt64);
    procedure SetRTCBase(Seconds: Cardinal);
    procedure InstallIPL(const ROM: TBytes);
    function IPLMapped: Boolean; inline;
    procedure MountCard(Slot: Integer; const Image: TBytes; Encoding: Word = 0);
    function Card(Slot: Integer): TGameCubeMemoryCard;
    procedure MountMicrophone(Slot: TGameCubeMicrophoneSlot);
    procedure MountBroadband(const Link: IGameCubeEthernetLink; const MAC: TGameCubeMAC);
    function MicrophoneActive: Boolean;
    procedure SetMicrophoneInput(const Source: IMicrophoneSource; Pressed: Boolean);
    procedure Advance(Clock: UInt64);
    procedure AdvanceChannel(Channel: Integer; Clock: UInt64);
    procedure AdvancePeripherals(Clock: UInt64);
    function NextEvent(Clock: UInt64): UInt64;
    function NextChannelEvent(Channel: Integer; Clock: UInt64): UInt64;
    function NextPeripheralEvent: UInt64;
    function ReadReg(Offset: Cardinal; Clock: UInt64): Cardinal;
    procedure WriteReg(Offset, Value: Cardinal; Clock: UInt64);
    function InterruptPending: Boolean;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

uses
  System.DateUtils, System.Math;

{$R GC.Fonts.res}

const
  CpuClock = 486000000;
  CardSectorSize = 8192;
  DefaultCardSize = 2 * 1024 * 1024;
  CardDMAReadRate = 512 * 1024;
  CardDMAWriteRate = 98432; // 96.125 KiB/s.
  CardReady = $01;
  CardUnlocked = $40;
  CardBusy = $80;
  CardRead = $52;
  CardSetIRQs = $81;
  CardStatus = $83;
  CardVendor = $85;
  CardClear = $89;
  CardErase = $F1;
  CardProgram = $F2;
  CardEraseAll = $F4;
  MicId = $00;
  MicReadSamples = $20;
  MicReadStatus = $40;
  MicWriteStatus = $80;
  MicButton = $0100;
  MicOverflow = $0200;
  MicGain = $0400;
  MicEnable = $8000;
  MicWritableStatus = $FC0F;
  DeviceMask = $0380;
  TransferStart = 1;
  TransferDMAFlag = 2;
  IRQDevice = 2;
  IRQComplete = 8;
  IRQExternal = $0800;
  IRQFlags = IRQDevice or IRQComplete or IRQExternal;
  IRQMasks = IRQFlags shr 1;
  CardPresent = $1000;
  IPLDisable = $2000;
  IPLJapaneseFont = $1AFF00;
  IPLWesternFont = $1FCF00;
  SRAMBase = $800000;
  SRAMCardID = $18;
  SRAMCardChecksum = $3E;

function NextCardSerialByte(var Seed: UInt64): Byte;
const
  Multiplier = UInt64($41C64E6D);
begin
  // Only bits 16 through 46 of the first product survive the next LCG step.
  var LowProduct := (Seed and $FFFFFFFF) * Multiplier + $3039;
  var UpperProduct := ((Seed shr 32 and $7FFF) * Multiplier) and $7FFF;
  Seed := ((LowProduct + (UpperProduct shl 32)) shr 16) and $7FFFFFFF;
  Result := Byte(Seed);
  Seed := ((Seed * Multiplier + $3039) shr 16) and $7FFF;
end;

procedure FormatEmptyCard(var Data: TBytes; Encoding: Word);

  procedure PutWord(Address: Integer; Value: Word);
  begin
    Data[Address] := Byte(Value shr 8);
    Data[Address + 1] := Byte(Value);
  end;

  procedure Seal(Start, Count, Target: Integer);
  begin
    var Sum: Cardinal := 0;
    var Inverse: Cardinal := 0;
    for var Index := 0 to Count div 2 - 1 do
    begin
      var Address := Start + Index * 2;
      var Value := (Cardinal(Data[Address]) shl 8) or Data[Address + 1];
      Inc(Sum, Value);
      Inc(Inverse, Value xor $FFFF);
    end;
    if Word(Sum) = $FFFF then
      Sum := 0;
    if Word(Inverse) = $FFFF then
      Inverse := 0;
    PutWord(Target, Word(Sum));
    PutWord(Target + 2, Word(Inverse));
  end;

begin
  FillChar(Data[0], Length(Data), $FF);
  var FormatTime := UInt64(Max(Int64(0), DateTimeToUnix(Now, False) - 946684800)) * 40500000;
  var Seed := FormatTime;
  for var Index := 0 to 11 do
    Data[Index] := NextCardSerialByte(Seed);
  for var Index := 0 to 7 do
    Data[12 + Index] := Byte(FormatTime shr ((7 - Index) * 8));
  FillChar(Data[$14], $E, 0);
  PutWord($22, Length(Data) shr 17);
  PutWord($24, Encoding);
  Seal(0, $1FC, $1FC);
  for var CopyIndex := 0 to 1 do
  begin
    var Dir := (CopyIndex + 1) * CardSectorSize;
    PutWord(Dir + $1FFA, CopyIndex);
    Seal(Dir, $1FFC, Dir + $1FFC);
    var BAT := (CopyIndex + 3) * CardSectorSize;
    FillChar(Data[BAT], CardSectorSize, 0);
    PutWord(BAT + 4, CopyIndex);
    PutWord(BAT + 6, Length(Data) div CardSectorSize - 5);
    PutWord(BAT + 8, 4);
    Seal(BAT + 4, $1FFC, BAT);
  end;
end;

constructor TGameCubeMemoryCard.Create(const Data: TBytes; Encoding: Word);
begin
  inherited Create;
  if Length(Data) = 0 then
  begin
    SetLength(FData, DefaultCardSize);
    FormatEmptyCard(FData, Encoding);
    FDirty := True;
  end
  else
  begin
    case Length(Data) of
      512 * 1024, 1024 * 1024, 2 * 1024 * 1024, 4 * 1024 * 1024, 8 * 1024 * 1024, 16 * 1024 * 1024:
        FData := Copy(Data);
    else
      raise EGameCubeMemoryCard.Create('Invalid GameCube memory card size.');
    end;
  end;
  Reset;
end;

procedure TGameCubeMemoryCard.Reset;
begin
  FIRQ := False;
  FIRQEnabled := False;
  FBusyUntil := 0;
  Select;
end;

procedure TGameCubeMemoryCard.MarkSaved;
begin
  FDirty := False;
end;

procedure TGameCubeMemoryCard.Select;
begin
  FPosition := 0;
  FAddress := 0;
  FCommand := $FF;
end;

procedure TGameCubeMemoryCard.Advance(Clock: UInt64);
begin
  if (FBusyUntil <> 0) and (Clock >= FBusyUntil) then
  begin
    FBusyUntil := 0;
    FIRQ := True;
  end;
end;

function TGameCubeMemoryCard.InterruptPending(Clock: UInt64): Boolean;
begin
  Advance(Clock);
  Result := FIRQ and FIRQEnabled;
end;

procedure TGameCubeMemoryCard.NextPageByte;
begin
  FAddress := (FAddress and not Cardinal($1FF)) or ((FAddress + 1) and $1FF);
end;

procedure TGameCubeMemoryCard.Deselect(Clock: UInt64);
begin
  Advance(Clock);
  case FCommand of
    CardErase:
      if FPosition >= 3 then
      begin
        var Base := FAddress and Cardinal(Length(FData) - CardSectorSize);
        FillChar(FData[Base], CardSectorSize, $FF);
        FDirty := True;
        FBusyUntil := Clock + 5000;
      end;
    CardEraseAll:
      if FPosition >= 3 then
      begin
        FillChar(FData[0], Length(FData), $FF);
        FDirty := True;
        FBusyUntil := Clock + 5000;
      end;
    CardProgram:
      if FPosition > 5 then
      begin
        for var Index := 0 to FPosition - 6 do
        begin
          var Address := FAddress and Cardinal(Length(FData) - 1);
          FData[Address] := FData[Address] and FProgram[Index and $7F];
          NextPageByte;
        end;
        FDirty := True;
        FBusyUntil := Clock + 5000;
      end;
  end;
  Select;
end;

function TGameCubeMemoryCard.Transfer(Value: Byte; Clock: UInt64): Byte;
begin
  Advance(Clock);
  Result := $FF;
  var Position := FPosition;
  if Position = 0 then
  begin
    FCommand := Value;
    if Value = CardClear then
      FIRQ := False;
  end
  else
    case FCommand of
      0:
        if Position = 1 then
          Result := $80
        else
          Result := Byte((Length(FData) shr 17) shr (24 - ((Position - 2) and 3) * 8));
      CardStatus:
        if FBusyUntil <> 0 then
          Result := CardBusy or CardUnlocked
        else
          Result := CardReady or CardUnlocked;
      CardVendor:
        if (Position = 1) or not Odd(Position) then
          Result := $C2
        else
          Result := $21;
      CardSetIRQs:
        if Position = 1 then
          FIRQEnabled := Value and 1 <> 0;
      CardRead, CardErase, CardProgram:
        case Position of
          1:
            FAddress := Cardinal(Value) shl 17;
          2:
            FAddress := FAddress or (Cardinal(Value) shl 9);
          3:
            FAddress := FAddress or (Cardinal(Value and 3) shl 7);
          4:
            FAddress := FAddress or (Value and $7F);
        else
          if FCommand = CardProgram then
            FProgram[(Position - 5) and $7F] := Value
          else if (FCommand = CardRead) and (Position >= 9) then
          begin
            Result := FData[FAddress and Cardinal(Length(FData) - 1)];
            NextPageByte;
          end;
        end;
    end;
  Inc(FPosition);
end;

procedure TGameCubeMemoryCard.TransferDMA(Memory: PByte; Count: Cardinal; Writing: Boolean; Clock: UInt64);
begin
  if Count = 0 then
    Exit;
  if FPosition < 5 then
  begin
    if not Writing then
      FillChar(Memory^, Count, $FF);
    Exit;
  end;
  if Writing and (FCommand <> CardProgram) then
    Exit;
  var Address := FAddress and Cardinal(Length(FData) - 1);
  while Count <> 0 do
  begin
    var Portion := Min(Count, Cardinal(Length(FData)) - Address);
    if Writing then
    begin
      for var Index := 0 to Portion - 1 do
        FData[Address + Index] := FData[Address + Index] and (Memory + Index)^;
      FDirty := True;
      FBusyUntil := Clock + 5000;
    end
    else
      Move(FData[Address], Memory^, Portion);
    Inc(Memory, Portion);
    Dec(Count, Portion);
    Address := 0;
  end;
end;

procedure TGameCubeMicrophone.Reset;
begin
  Select;
  FNextBlock := 0;
  FStatus := 0;
  FStatusLatch := 0;
  FCommand := 0;
  FReadOffset := 0;
  FHasBlock := False;
  FOverflow := False;
  FillChar(FBlock, SizeOf(FBlock), 0);
end;

procedure TGameCubeMicrophone.Select;
begin
  FPosition := 0;
end;

function TGameCubeMicrophone.Active: Boolean;
begin
  Result := FStatus and MicEnable <> 0;
end;

function TGameCubeMicrophone.BlockSamples: Integer;
begin
  Result := 16 shl (FStatus shr 13 and 3);
end;

function TGameCubeMicrophone.SampleRate: Cardinal;
begin
  Result := 11025 shl (FStatus shr 11 and 3);
end;

function TGameCubeMicrophone.BlockTicks: UInt64;
begin
  Result := UInt64(CpuClock) * Cardinal(BlockSamples) div SampleRate;
end;

procedure TGameCubeMicrophone.SetStatus(Value: Word; Clock: UInt64);
begin
  Value := Value and MicWritableStatus;
  var Restart := (FStatus xor Value) and $F800 <> 0;
  FStatus := Value;
  if not Restart then
    Exit;
  FReadOffset := 0;
  FHasBlock := False;
  FOverflow := False;
  FillChar(FBlock, SizeOf(FBlock), 0);
  FNextBlock := 0;
  if Active then
    FNextBlock := Clock + BlockTicks;
end;

procedure TGameCubeMicrophone.CaptureBlock;
var
  Samples: array[0..511] of SmallInt;
begin
  if FSource = nil then
  begin
    FillChar(FBlock, SizeOf(FBlock), 0);
    Exit;
  end;
  var Decimation := Max(1, Integer(MICROPHONE_SAMPLE_RATE div SampleRate));
  var Repeats := Max(1, Integer(SampleRate div MICROPHONE_SAMPLE_RATE));
  var Count := BlockSamples;
  FSource.ReadSamples(Slice(Samples, Count * Decimation div Repeats));
  for var Index := 0 to Count - 1 do
  begin
    var Sum := 0;
    for var Tap := 0 to Decimation - 1 do
      Inc(Sum, Integer(Samples[(Index div Repeats) * Decimation + Tap]));
    var Value := Sum div Decimation;
    if FStatus and MicGain <> 0 then
      Value := EnsureRange(Value * 5623 div 1000, -32768, 32767);
    FBlock[Index] := SmallInt(Value);
  end;
end;

function TGameCubeMicrophone.Advance(Clock: UInt64): Boolean;
begin
  Result := (FNextBlock <> 0) and (Clock >= FNextBlock);
  if not Result then
    Exit;
  var Period := BlockTicks;
  var Blocks := (Clock - FNextBlock) div Period + 1;
  FOverflow := FOverflow or FHasBlock or (Blocks > 1);
  FNextBlock := FNextBlock + Blocks * Period;
  CaptureBlock;
  FHasBlock := True;
  FReadOffset := 0;
end;

function TGameCubeMicrophone.Transfer(Value: Byte; Clock: UInt64): Byte;
begin
  Result := $FF;
  case FPosition of
    0:
      FCommand := Value;
  else
    case FCommand of
      MicId:
        if FPosition <= 5 then
          Result := Byte(Ord(FPosition = 2) * $0A);
      MicReadStatus:
        case FPosition of
          1:
            begin
              FStatusLatch := FStatus;
              if FButton then
                FStatusLatch := FStatusLatch or MicButton;
              if FOverflow then
                FStatusLatch := FStatusLatch or MicOverflow;
              Result := Byte(FStatusLatch shr 8);
            end;
          2:
            begin
              Result := Byte(FStatusLatch);
              FOverflow := False;
            end;
        end;
      MicWriteStatus:
        case FPosition of
          1:
            FStatusLatch := Word(Value) shl 8;
          2:
            SetStatus(FStatusLatch or Value, Clock);
        end;
      MicReadSamples:
        begin
          var Sample := Word(FBlock[FReadOffset shr 1]);
          Result := Byte(Sample shr (8 * Ord(not Odd(FReadOffset))));
          Inc(FReadOffset);
          if FReadOffset = BlockSamples * SizeOf(SmallInt) then
          begin
            FReadOffset := 0;
            FHasBlock := False;
          end;
        end;
    end;
  end;
  if FPosition < High(Integer) then
    Inc(FPosition);
end;

procedure TGameCubeMicrophone.SerializeState(State: TStateArchive);
begin
  State.Field(FStatus, SizeOf(FStatus));
  State.Field(FStatusLatch, SizeOf(FStatusLatch));
  State.Field(FCommand, SizeOf(FCommand));
  State.Field(FPosition, SizeOf(FPosition));
  State.Field(FReadOffset, SizeOf(FReadOffset));
  State.Field(FNextBlock, SizeOf(FNextBlock));
  State.Field(FHasBlock, SizeOf(FHasBlock));
  State.Field(FOverflow, SizeOf(FOverflow));
  State.Field(FBlock, SizeOf(FBlock));
  if State.Loading and ((FStatus and not MicWritableStatus <> 0) or (FPosition < 0) or
    (FReadOffset < 0) or (FReadOffset >= BlockSamples * SizeOf(SmallInt)) or
    (Active <> (FNextBlock <> 0))) then
    raise EReadError.Create('Invalid GameCube microphone state.');
end;

constructor TGameCubeEXI.Create(const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess);

  procedure LoadFont(const ResourceName: string; Offset, Limit: Integer);
  begin
    var Resource := TResourceStream.Create(HInstance, ResourceName, PChar(10));
    try
      if (Resource.Size < 16) or (Resource.Size > Limit - Offset) then
        raise EReadError.CreateFmt('Invalid GameCube IPL font resource %s', [ResourceName]);
      Resource.ReadBuffer(FIPLFonts[Offset - IPLJapaneseFont], Integer(Resource.Size));
    finally
      Resource.Free;
    end;
  end;

begin
  inherited Create;
  FMemory := RAM;
  FBeforeRAM := BeforeRAM;
  SetLength(FIPLFonts, GCIPLSize - IPLJapaneseFont);
  LoadFont('GC_FONT_JAPANESE', IPLJapaneseFont, IPLWesternFont);
  LoadFont('GC_FONT_WESTERN', IPLWesternFont, GCIPLSize);
  SetRTCBase(Cardinal(DateTimeToUnix(Now, False) - 946684800));
  FSram[6] := $FF;
  FSram[7] := $FC;
end;

destructor TGameCubeEXI.Destroy;
begin
  FBroadband.Free;
  FMicrophone.Free;
  for var Device in FCards do
    Device.Free;
  inherited;
end;

procedure TGameCubeEXI.InstallIPL(const ROM: TBytes);
begin
  if (Length(ROM) <> 0) and (Length(ROM) <> GCIPLSize) then
    raise EReadError.Create('A descrambled GameCube IPL must be exactly 2 MiB.');
  FIPLROM := ROM;
end;

function TGameCubeEXI.IPLMapped: Boolean;
begin
  Result := (Length(FIPLROM) <> 0) and (FChannels[0].Status and IPLDisable = 0);
end;

procedure TGameCubeEXI.Reset(Clock: UInt64);
begin
  FBroadbandPollAt := Clock;
  if FBroadband <> nil then
    FBroadband.Reset;
  var Elapsed := UInt64(FRTCPhase) + Clock - FRTCBaseClock;
  FRTCBase := Cardinal((UInt64(FRTCBase) + Elapsed div CpuClock) and $FFFFFFFF);
  FRTCPhase := Cardinal(Elapsed mod CpuClock);
  FillChar(FChannels, SizeOf(FChannels), 0);
  FIPLCommand := 0;
  FIPLBytes := 0;
  FIPLCursor := 0;
  FRTCWritePending := False;
  FRTCBaseClock := 0;
  for var Device in FCards do
    if Device <> nil then
      Device.Reset;
  if FMicrophone <> nil then
    FMicrophone.Reset;
end;

procedure TGameCubeEXI.SetRTCBase(Seconds: Cardinal);
begin
  FRTCBase := Seconds;
  FRTCPhase := 0;
  FRTCBaseClock := 0;
end;

procedure TGameCubeEXI.MountCard(Slot: Integer; const Image: TBytes; Encoding: Word);
begin
  var Device := TGameCubeMemoryCard.Create(Image, Encoding);
  if MicrophonePort(Slot) then
    MountMicrophone(TGameCubeMicrophoneSlot.Disconnected);
  FCards[Slot].Free;
  FCards[Slot] := Device;
  var Header := Device.Data;
  var Seed: UInt64 := 0;
  for var Index := 12 to 19 do
    Seed := Seed shl 8 or Header[Index];
  var Sum: Integer := 0;
  for var Index := 0 to 11 do
  begin
    var ID := Byte(Integer(Header[Index]) - Integer(NextCardSerialByte(Seed)));
    FSram[SRAMCardID + Slot * 12 + Index] := ID;
    Inc(Sum, ID);
  end;
  FSram[SRAMCardChecksum + Slot] := Byte(Sum xor $FF);
  FChannels[Slot].Status := FChannels[Slot].Status or IRQExternal;
end;

function TGameCubeEXI.Card(Slot: Integer): TGameCubeMemoryCard;
begin
  Result := FCards[Slot];
end;

function TGameCubeEXI.MicrophonePort(Channel: Integer): Boolean;
begin
  Result := (FMicrophone <> nil) and (Channel = Ord(FMicrophoneSlot) - 1);
end;

procedure TGameCubeEXI.MountMicrophone(Slot: TGameCubeMicrophoneSlot);
begin
  if Slot = FMicrophoneSlot then
    Exit;
  if FMicrophone <> nil then
    FChannels[Ord(FMicrophoneSlot) - 1].Status :=
      FChannels[Ord(FMicrophoneSlot) - 1].Status or IRQExternal;
  FreeAndNil(FMicrophone);
  FMicrophoneSlot := Slot;
  if Slot = TGameCubeMicrophoneSlot.Disconnected then
    Exit;
  var Channel := Ord(Slot) - 1;
  FreeAndNil(FCards[Channel]);
  FMicrophone := TGameCubeMicrophone.Create;
  FChannels[Channel].Status := FChannels[Channel].Status or IRQExternal;
end;

function TGameCubeEXI.MicrophoneActive: Boolean;
begin
  Result := (FMicrophone <> nil) and FMicrophone.Active;
end;

procedure TGameCubeEXI.SetMicrophoneInput(const Source: IMicrophoneSource; Pressed: Boolean);
begin
  if FMicrophone = nil then
    Exit;
  FMicrophone.FSource := Source;
  FMicrophone.FButton := Pressed;
end;

function TGameCubeEXI.DeviceCard(Channel: Integer): TGameCubeMemoryCard;
begin
  if (Channel <= High(FCards)) and (FChannels[Channel].Status and DeviceMask = $80) and
    ((Channel <> 0) or not IPLMapped) then
    Exit(FCards[Channel]);
  Result := nil;
end;

procedure TGameCubeEXI.MountBroadband(const Link: IGameCubeEthernetLink; const MAC: TGameCubeMAC);
begin
  FreeAndNil(FBroadband);
  FBroadbandPollAt := 0;
  if Link <> nil then
    FBroadband := TGameCubeBroadband.Create(Link, MAC);
end;

function TGameCubeEXI.BroadbandSelected(Channel: Integer): Boolean;
begin
  Result := (Channel = 0) and (FBroadband <> nil) and (FChannels[Channel].Status and DeviceMask = $200);
end;

procedure TGameCubeEXI.SelectDevice(Channel: Integer; Previous, Current: Cardinal; Clock: UInt64);
begin
  if Previous = Current then
    Exit;
  if MicrophonePort(Channel) and (Current = $80) then
    FMicrophone.Select;
  if (Channel <= High(FCards)) and (FCards[Channel] <> nil) then
  begin
    if Previous = $80 then
      FCards[Channel].Deselect(Clock);
    if Current = $80 then
      FCards[Channel].Select;
  end;
  if Channel = 0 then
  begin
    if (Current = $200) and (FBroadband <> nil) then
      FBroadband.Select;
    if (Previous = $100) and FRTCWritePending then
    begin
      FRTCBase := (Cardinal(FSram[0]) shl 24) or (Cardinal(FSram[1]) shl 16) or
        (Cardinal(FSram[2]) shl 8) or FSram[3];
      FRTCBaseClock := Clock;
      FRTCPhase := 0;
      FRTCWritePending := False;
    end;
    if Current = $100 then
    begin
      FIPLCommand := 0;
      FIPLBytes := 0;
      FIPLCursor := 0;
    end;
  end;
end;

function TGameCubeEXI.IPLTransfer(Value: Byte; Clock: UInt64): Byte;
begin
  Result := $FF;
  if FIPLBytes < 4 then
  begin
    FIPLCommand := (FIPLCommand shl 8) or Value;
    Inc(FIPLBytes);
    if FIPLBytes = 4 then
    begin
      var Seconds := Cardinal((UInt64(FRTCBase) + (UInt64(FRTCPhase) + Clock - FRTCBaseClock) div CpuClock) and $FFFFFFFF);
      for var Index := 0 to 3 do
        FSram[Index] := Byte(Seconds shr (24 - 8 * Index));
    end;
    Exit;
  end;
  var Address := FIPLCommand shr 6 and $1FFFFFF;
  if Address < GCIPLSize then
  begin
    if FIPLCommand and $80000000 = 0 then
    begin
      var Offset := (Address + FIPLCursor) and (GCIPLSize - 1);
      Inc(FIPLCursor);
      if (Length(FIPLROM) <> 0) and (IPLMapped or (Offset >= IPLJapaneseFont)) then
        Result := FIPLROM[Offset]
      else if Offset >= IPLJapaneseFont then
        Result := FIPLFonts[Offset - IPLJapaneseFont];
    end;
  end
  else if (Address >= SRAMBase) and (Address < SRAMBase + Cardinal(Length(FSram))) then
  begin
    var Index := (Address - SRAMBase + FIPLCursor) mod Cardinal(Length(FSram));
    Inc(FIPLCursor);
    if FIPLCommand and $80000000 <> 0 then
    begin
      FSram[Index] := Value;
      if Index < 4 then
        FRTCWritePending := True;
    end
    else
      Result := FSram[Index];
  end
  else if Address = $800400 then
    Result := 0;
end;

function TGameCubeEXI.Transfer(Channel: Integer; Value: Byte; Clock: UInt64): Byte;
begin
  if (Channel = 0) and (FChannels[Channel].Status and DeviceMask = $100) then
    Exit(IPLTransfer(Value, Clock));
  if (Channel = 0) and IPLMapped then
    Exit($FF);
  var Device := DeviceCard(Channel);
  if Device <> nil then
    Exit(Device.Transfer(Value, Clock));
  if MicrophonePort(Channel) and (FChannels[Channel].Status and DeviceMask = $80) then
    Exit(FMicrophone.Transfer(Value, Clock));
  Result := $FF;
end;

procedure TGameCubeEXI.BeginTransfer(Channel: Integer; Clock: UInt64);
begin
  var ChannelState: PChannel := @FChannels[Channel];
  var Direction := ChannelState.Control shr 2 and 3;
  var Cycles: UInt64 := 1;
  if ChannelState.Control and TransferDMAFlag <> 0 then
  begin
    var Address := ChannelState.Address;
    var Count := ChannelState.Length;
    if (Address < Cardinal(FMemory.Size)) and (Count <= Cardinal(FMemory.Size) - Address) then
    begin
      if Assigned(FBeforeRAM) then
        FBeforeRAM(Address, Count);
      var Device := DeviceCard(Channel);
      if BroadbandSelected(Channel) then
      begin
        FBroadband.TransferDMA(@FMemory.Data[Address], Count, Direction = 1);
        Cycles := Max(UInt64(1), UInt64(Count) * 8 * CpuClock div 32000000);
      end
      else if Device <> nil then
      begin
        var Writing := Direction = 1;
        Device.TransferDMA(@FMemory.Data[Address], Count, Writing, Clock);
        var Rate := CardDMAReadRate;
        if Writing then
          Rate := CardDMAWriteRate;
        Cycles := Max(UInt64(1), UInt64(Count) * (CpuClock div Rate));
      end
      else if Direction = 0 then
        for var Index := 0 to Integer(Count) - 1 do
          FMemory.Data[Address + Cardinal(Index)] := Transfer(Channel, $FF, Clock)
      else if Direction = 1 then
        for var Index := 0 to Integer(Count) - 1 do
          Transfer(Channel, FMemory.Data[Address + Cardinal(Index)], Clock);
    end;
  end
  else
  begin
    var Count := Integer(ChannelState.Control shr 4 and 3) + 1;
    var Response: Cardinal := 0;
    if BroadbandSelected(Channel) then
    begin
      if Direction <> 0 then
        FBroadband.WriteImmediate(ChannelState.Data, Count);
      if Direction <> 1 then
        Response := FBroadband.ReadImmediate(Count);
      if FBroadband.InterruptPending then
        FChannels[2].Status := FChannels[2].Status or IRQDevice;
    end
    else
      for var Index := 0 to Count - 1 do
      begin
        var Shift := 24 - Index * 8;
        var Tx: Byte := $FF;
        if Direction <> 0 then
          Tx := Byte(ChannelState.Data shr Shift);
        Response := Response or (Cardinal(Transfer(Channel, Tx, Clock)) shl Shift);
      end;
    if Direction <> 1 then
      ChannelState.Data := Response;
  end;
  ChannelState.CompleteAt := Clock + Cycles;
end;

function TGameCubeEXI.NextEvent(Clock: UInt64): UInt64;
begin
  Result := NextPeripheralEvent;
  for var Channel := 0 to High(FChannels) do
    Result := Min(Result, NextChannelEvent(Channel, Clock));
end;

function TGameCubeEXI.NextChannelEvent(Channel: Integer; Clock: UInt64): UInt64;
begin
  Result := High(UInt64);
  if FChannels[Channel].CompleteAt <> 0 then
    Result := FChannels[Channel].CompleteAt;
  if (Channel <= High(FCards)) and (FCards[Channel] <> nil) then
  begin
    var Card := FCards[Channel];
    if Card.FBusyUntil <> 0 then
      Result := Min(Result, Card.FBusyUntil);
    if Card.FIRQ and Card.FIRQEnabled and (FChannels[Channel].Status and IRQDevice = 0) then
      Result := Min(Result, Clock + 1);
  end;
end;

function TGameCubeEXI.NextPeripheralEvent: UInt64;
begin
  Result := High(UInt64);
  if (FMicrophone <> nil) and (FMicrophone.FNextBlock <> 0) then
    Result := Min(Result, FMicrophone.FNextBlock);
  if FBroadband <> nil then
    Result := Min(Result, FBroadbandPollAt);
end;

procedure TGameCubeEXI.Advance(Clock: UInt64);
begin
  AdvancePeripherals(Clock);
  for var Channel := 0 to High(FChannels) do
    AdvanceChannel(Channel, Clock);
end;

procedure TGameCubeEXI.AdvancePeripherals(Clock: UInt64);
begin
  if FBroadband <> nil then
  begin
    if Clock >= FBroadbandPollAt then
    begin
      FBroadband.Poll;
      FBroadbandPollAt := Clock + CpuClock div 1000;
    end;
    if FBroadband.InterruptPending then
      FChannels[2].Status := FChannels[2].Status or IRQDevice;
  end;
  if (FMicrophone <> nil) and FMicrophone.Advance(Clock) then
  begin
    var Channel := Ord(FMicrophoneSlot) - 1;
    FChannels[Channel].Status := FChannels[Channel].Status or IRQDevice;
  end;
end;

procedure TGameCubeEXI.AdvanceChannel(Channel: Integer; Clock: UInt64);
begin
  var State: PChannel := @FChannels[Channel];
  if (State.CompleteAt <> 0) and (Clock >= State.CompleteAt) then
  begin
    State.Control := State.Control and not Cardinal(TransferStart);
    State.Status := State.Status or IRQComplete;
    State.CompleteAt := 0;
  end;
  if (Channel <= High(FCards)) and (FCards[Channel] <> nil) and
    FCards[Channel].InterruptPending(Clock) then
    State.Status := State.Status or IRQDevice;
end;

function TGameCubeEXI.ReadReg(Offset: Cardinal; Clock: UInt64): Cardinal;
begin
  Advance(Clock);
  var Channel := Integer(Offset div $14);
  var State: PChannel := @FChannels[Channel];
  case Offset mod $14 of
    0:
      begin
        Result := State.Status;
        if MicrophonePort(Channel) or ((Channel <= High(FCards)) and (FCards[Channel] <> nil)) then
          Result := Result or CardPresent;
      end;
    4:
      Result := State.Address;
    8:
      Result := State.Length;
    12:
      Result := State.Control;
    16:
      Result := State.Data;
  else
    Result := 0;
  end;
end;

procedure TGameCubeEXI.WriteReg(Offset, Value: Cardinal; Clock: UInt64);
begin
  Advance(Clock);
  var Channel := Integer(Offset div $14);
  var State: PChannel := @FChannels[Channel];
  case Offset mod $14 of
    0:
      begin
        var Previous := State.Status and DeviceMask;
        var ROMDisable := (State.Status or Value) and IPLDisable;
        State.Status := (State.Status and IRQFlags and not Value) or (Value and ($03F0 or IRQMasks));
        if Channel = 0 then
          State.Status := State.Status or ROMDisable;
        SelectDevice(Channel, Previous, State.Status and DeviceMask, Clock);
      end;
    4:
      State.Address := Value and $03FFFFE0;
    8:
      State.Length := Value and $03FFFFE0;
    12:
      begin
        State.Control := Value and $3F;
        if Value and TransferStart <> 0 then
          BeginTransfer(Channel, Clock);
      end;
    16:
      State.Data := Value;
  end;
end;

function TGameCubeEXI.InterruptPending: Boolean;
begin
  for var State in FChannels do
    if State.Status and (State.Status shl 1) and IRQFlags <> 0 then
      Exit(True);
  Result := False;
end;

procedure TGameCubeMemoryCard.SerializeState(State: TStateArchive);
begin
  var Count: Integer := Length(FData);
  State.Field(Count, SizeOf(Count));
  if State.Loading then
  begin
    case Count of
      512 * 1024, 1024 * 1024, 2 * 1024 * 1024, 4 * 1024 * 1024, 8 * 1024 * 1024, 16 * 1024 * 1024:
        SetLength(FData, Count);
    else
      raise EGameCubeMemoryCard.Create('Invalid GameCube memory card size.');
    end;
    FDirty := False;
  end;
  State.Field(FData[0], Count);
  State.Field(FIRQ, SizeOf(FIRQ));
  State.Field(FIRQEnabled, SizeOf(FIRQEnabled));
  State.Field(FCommand, SizeOf(FCommand));
  State.Field(FAddress, SizeOf(FAddress));
  State.Field(FPosition, SizeOf(FPosition));
  State.Field(FBusyUntil, SizeOf(FBusyUntil));
  State.Field(FProgram, SizeOf(FProgram));
end;

procedure TGameCubeEXI.SerializeState(State: TStateArchive);
begin
  for var Channel := Low(FChannels) to High(FChannels) do
  begin
    var Port: PChannel := @FChannels[Channel];
    State.Field(Port^.Status, SizeOf(Port^.Status));
    State.Field(Port^.Address, SizeOf(Port^.Address));
    State.Field(Port^.Length, SizeOf(Port^.Length));
    State.Field(Port^.Control, SizeOf(Port^.Control));
    State.Field(Port^.Data, SizeOf(Port^.Data));
    State.Field(Port^.CompleteAt, SizeOf(Port^.CompleteAt));
  end;
  State.Field(FSram, SizeOf(FSram));
  State.Field(FRTCBase, SizeOf(FRTCBase));
  State.Field(FRTCBaseClock, SizeOf(FRTCBaseClock));
  State.Field(FRTCPhase, SizeOf(FRTCPhase));
  State.Field(FIPLCommand, SizeOf(FIPLCommand));
  State.Field(FIPLBytes, SizeOf(FIPLBytes));
  State.Field(FIPLCursor, SizeOf(FIPLCursor));
  State.Field(FRTCWritePending, SizeOf(FRTCWritePending));
  for var Slot := Low(FCards) to High(FCards) do
  begin
    var Mounted := FCards[Slot] <> nil;
    State.Field(Mounted, SizeOf(Mounted));
    if State.Loading then
    begin
      if not Mounted then
        FreeAndNil(FCards[Slot])
      else if FCards[Slot] = nil then
        FCards[Slot] := TGameCubeMemoryCard.Create(nil);
    end;
    if Mounted then
      FCards[Slot].SerializeState(State);
  end;
  if (State.Version = 0) or (State.Version >= 6) then
  begin
    var Slot := Byte(Ord(FMicrophoneSlot));
    State.Field(Slot, SizeOf(Slot));
    if Slot > Byte(Ord(High(TGameCubeMicrophoneSlot))) then
      raise EReadError.Create('Invalid GameCube microphone slot.');
    if (Slot <> 0) and (FCards[Slot - 1] <> nil) then
      raise EReadError.Create('GameCube memory card and microphone occupy the same slot.');
    if State.Loading then
    begin
      FreeAndNil(FMicrophone);
      FMicrophoneSlot := TGameCubeMicrophoneSlot(Slot);
      if Slot <> 0 then
        FMicrophone := TGameCubeMicrophone.Create;
    end;
    if FMicrophone <> nil then
      FMicrophone.SerializeState(State);
  end
  else if State.Loading then
  begin
    FreeAndNil(FMicrophone);
    FMicrophoneSlot := TGameCubeMicrophoneSlot.Disconnected;
  end;
  if State.Version >= 14 then
  begin
    var Mounted := FBroadband <> nil;
    State.Field(Mounted, SizeOf(Mounted));
    if Mounted <> (FBroadband <> nil) then
      raise EReadError.Create('GameCube Broadband Adapter configuration differs from the snapshot.');
    if Mounted then
    begin
      State.Field(FBroadbandPollAt, SizeOf(FBroadbandPollAt));
      FBroadband.SerializeState(State);
    end;
  end;
end;

end.

