unit Audio.Music.VGM;

interface

uses
  Audio.Types, System.SysUtils, Audio.Decoder, MD.Sound, HW.Sound.YM2612,
  NES.APU, GB.Sound, GB.GPU, GB.Timer, GB.InterruptManager, GB.Joypad,
  Audio.Music.GBS, Core.AudioFilter, HW.Sound.OPL, HW.Sound.OPL2, HW.Sound.OPL3,
  HW.Sound.OPL4, HW.Sound.YM2149, HW.Sound.YM2203, HW.Sound.OPLL, HW.Sound.SCC,
  HW.Sound.SAA1099, HW.Sound.YM2151OKI;

type
  TVGMDataBank = record
    Data: TBytes;
    Blocks: TArray<Integer>;
    Sizes: TArray<Integer>;
  end;

  TVGMDecompressionTable = record
    OutputBits, InputBits: Byte;
    Entries: TBytes;
  end;

  TVGMStream = record
    Chip, Port, RegisterID, Bank, Step, Base: Byte;
    Frequency: Cardinal;
    Position, Start, Remaining, Count: Integer;
    Phase: Double;
    Active, Looping: Boolean;
  end;

  PVGMStream = ^TVGMStream;

  TVGMOPL4Memory = record
    ROM, RAM: TBytes;
    function RAMOffset(Address: Cardinal; MemoryMode: Boolean): Cardinal;
    class function ReadByte(Context: Pointer; Address: Cardinal; MemoryMode: Boolean): Byte; static;
    class procedure WriteByte(Context: Pointer; Address: Cardinal; Value: Byte; MemoryMode: Boolean); static;
  end;

  PVGMOPL4Memory = ^TVGMOPL4Memory;

  TVGMExtraChip = (vcOPLL, vcOPN, vcSCC, vcSAA);

  TVGMDecoder = class(TAudioMusicSource)
  private
    FInfo: TAudioInfo;
    FData: TBytes;
    FStart, FOffset, FEnd, FWait, FDACPosition, FWait60, FWait50: Integer;
    FHeaderEnd: Integer;
    FGain: Double;
    FChipGains: array[0..40, 0..1] of Double;
    FSecondClocks: array[0..40] of Cardinal;
    FOPL2Stereo: Boolean;
    FEnded, FReady, FHasGD3: Boolean;
    FPSG: TPSG;
    FFM: TFM;
    FOPL: array[0..2, 0..1] of TOPLSound;
    FOPLClocks: array[0..2] of Integer;
    FOPLDual: array[0..2] of Boolean;
    FOPL4: array[0..1] of TOPL4;
    FOPL4Memory: array[0..1] of TVGMOPL4Memory;
    FOPL4Clocks, FOPL4Phase: array[0..1] of Integer;
    FOPL4Left, FOPL4Right: array[0..1] of Double;
    FOPL4Dual: Boolean;
    FOPL4DefaultROM: TBytes;
    FExtraClocks: array[TVGMExtraChip, 0..1] of Integer;
    FSCCPlus: Boolean;
    FSCCPhase: array[0..1] of Integer;
    FOPLL: array[0..1] of TYM2413;
    FOPN: array[0..1] of TYM2203;
    FSCC: array[0..1] of TSCC;
    FSAA: array[0..1] of TSAA1099;
    FOKI: array[0..1] of TYM2151OKISound;
    FOKIClocks: array[0..1] of Integer;
    FOKIPin7: array[0..1] of Boolean;
    FOKIPhase: array[0..1] of Integer;
    FOKILevel: array[0..1] of Integer;
    FOKIROM: array[0..1] of TBytes;
    FYMType: Byte;
    FYM: array[0..1] of TYM2149F;
    FYMClock: Integer;
    FYMDual, FYMSelectHigh: Boolean;
    FYMStereo: Boolean;
    FNES: TApu;
    FMemory: TGBSMemory;
    FGB: TGBSound;
    FGPU: TGBGPU;
    FTimer: TGBTimer;
    FIRQ: TGBInterruptManager;
    FJoy: TGBJoypad;
    FNESRAM: array[0..65535] of Byte;
    FBanks: array[0..63] of TVGMDataBank;
    FDecompressionTables: array[0..1, 0..2] of TVGMDecompressionTable;
    FExpandedBytes: Integer;
    FStreams: array[0..255] of TVGMStream;
    FStreamIDs: TBytes;
    FClocks: array[0..3] of Integer;
    FPhase: array[0..3] of Double;
    FFMPCM, FGBPCM: array[0..1] of SmallInt;
    FFMFiltered, FPSGFiltered: array[0..1] of Double;
    FFMFilter, FPSGFilter: array[0..1] of TPCMLowPass;
    FNESPCM: SmallInt;
    FStereo: Byte;
    FDC: array[0..1] of TPCMDCBlocker;
    procedure ReadCommand(Validate: Boolean);
    procedure ReadOPL4Block(Kind, Instance, Size: Integer; Validate: Boolean);
    procedure ReadOKIBlock(Instance, Size: Integer; Validate: Boolean);
    procedure ReadDACBank(Bank, Size: Integer);
    procedure ReadDACCompressionTable(Size: Integer);
    procedure StreamWrite(var Stream: TVGMStream; Value: Byte);
    procedure ReceiveGB(PCM: TArray<SmallInt>; Frames: Integer);
    procedure Sample(out Left, Right: SmallInt);
    function HeaderClock(Offset: Integer): Cardinal;
    procedure ReadExtraHeader(Offset: Integer);
  public
    constructor Create(const Data: TBytes);
    destructor Destroy; override;
    function GetInfo: TAudioInfo; override;
    procedure SelectTrack(Index: Integer); override;
    function Render(var Samples: array of SmallInt; Frames: Integer): Integer; override;
  end;

function CreateVGM(const Data: TBytes): IAudioSource;

implementation

uses
  System.Classes, System.ZLib, System.Math, System.Generics.Collections,
  NES.Types, Audio.Binary;

const
  OPLChipIDs: array[0..2] of Integer = ($09, $0C, $0A);
  ExtraIDs: array[TVGMExtraChip] of Byte = ($01, $06, $19, $23);
  ExtraOffsets: array[TVGMExtraChip] of Byte = ($10, $44, $9C, $C8);
  ExtraNames: array[TVGMExtraChip] of string = ('YM2413 (OPLL)', 'YM2203 (OPN)', 'Konami SCC', 'SAA1099');
  AYNames: array[0..4] of string = ('AY-3-8910', 'AY-3-8912', 'AY-3-8913', '', 'AY-3-8914');
  OPL4ChipID = $0D;
  OKIChipID = $18;
  OPL4MaxClock = 50000000;
  OPL4AddressSpace = $400000;
  OPL4DefaultRAMSize = $200000;

type
  TVGMOPL2 = class(TOPL2)
  private
    const
      NativeSampleClocks = 72;
    // The YM3812 requires 12 clocks after the address and 84 after the data.
      RegisterWriteClocks = 12 + 84;
  private
    FWrites: TQueue<Word>;
    FClocksUntilWrite: Integer;
  public
    constructor Create(Clock, SampleRate: Integer);
    destructor Destroy; override;
    procedure Reset; override;
    procedure QueueWrite(RegisterID, Value: Byte);
    procedure GenerateNative(out Left, Right: SmallInt; Timers: Boolean = True); override;
  end;

constructor TVGMOPL2.Create(Clock, SampleRate: Integer);
begin
  inherited Create(Clock, SampleRate);
  FWrites := TQueue<Word>.Create;
end;

destructor TVGMOPL2.Destroy;
begin
  FWrites.Free;
  inherited;
end;

procedure TVGMOPL2.Reset;
begin
  inherited;
  if FWrites <> nil then
    FWrites.Clear;
  FClocksUntilWrite := 0;
end;

procedure TVGMOPL2.QueueWrite(RegisterID, Value: Byte);
begin
  if FWrites.Count = 0 then
    FClocksUntilWrite := Max(0, FClocksUntilWrite);
  FWrites.Enqueue((Word(RegisterID) shl 8) or Value);
end;

procedure TVGMOPL2.GenerateNative(out Left, Right: SmallInt; Timers: Boolean);
begin
  // Preserve the order of same-time VGM writes. In particular, the envelope
  // generator must clock between a key-off and a new key-on.
  if (FClocksUntilWrite <= 0) and (FWrites.Count <> 0) then
  begin
    var Write := FWrites.Dequeue;
    WriteRegister(Write shr 8, Byte(Write and $FF));
    // Keep the fractional part of the interval while draining a burst.
    Inc(FClocksUntilWrite, RegisterWriteClocks);
  end;
  if FClocksUntilWrite > 0 then
    Dec(FClocksUntilWrite, NativeSampleClocks);
  inherited;
end;

function UnpackVGM(const Data: TBytes): TBytes;
begin
  if (Length(Data) < 2) or (Data[0] <> $1F) or (Data[1] <> $8B) then
    Exit(Copy(Data));
  RequireBytes(Data, 0, 18);
  var Source := TBytesStream.Create(Data);
  try
    var Inflate := TZDecompressionStream.Create(Source, 31);
    try
      var Output := TMemoryStream.Create;
      try
        var Buffer: array[0..8191] of Byte;
        repeat
          var N := Inflate.Read(Buffer, SizeOf(Buffer));
          if N = 0 then
            Break;
          if Output.Size + N > 16 * 1024 * 1024 then
            raise EArgumentException.Create('Decompressed VGZ exceeds 16 MiB');
          Output.WriteBuffer(Buffer, N);
        until False;
        SetLength(Result, Output.Size);
        if Length(Result) > 0 then
          Move(Output.Memory^, Result[0], Length(Result));
        if LE32(Data, Length(Data) - 4) <> Cardinal(Length(Result)) then
          raise EArgumentException.Create('Invalid or truncated VGZ size trailer');
        if Length(Result) > 0 then
          if crc32(0, @Result[0], Length(Result)) <> LE32(Data, Length(Data) - 8) then
            raise EArgumentException.Create('Invalid or truncated VGZ checksum');
      finally
        Output.Free;
      end;
    finally
      Inflate.Free;
    end;
  finally
    Source.Free;
  end;
end;

function TVGMOPL4Memory.RAMOffset(Address: Cardinal; MemoryMode: Boolean): Cardinal;
begin
  Result := Address - Cardinal(Length(ROM));
  if MemoryMode then
  begin
    if (Result < $180000) or (Result >= $200000) then
      Exit(OPL4AddressSpace);
    // MCS6 through MCS9 expose the first 128 KiB of each 512 KiB bank.
    Result := ((Result and $60000) shl 2) or (Result and $1FFFF);
    if (Length(RAM) = $40000) and (Result < $100000) then
      Result := (Result and $1FFFF) or ((Result and $80000) shr 2);
  end;
  if (Length(RAM) = $A0000) and ((Result and $80000) <> 0) then
    Result := Result and not Cardinal($60000);
end;

class function TVGMOPL4Memory.ReadByte(Context: Pointer; Address: Cardinal; MemoryMode: Boolean): Byte;
begin
  var Memory := PVGMOPL4Memory(Context);
  if Address < Cardinal(Length(Memory.ROM)) then
    Exit(Memory.ROM[Address]);
  var Offset := Memory.RAMOffset(Address, MemoryMode);
  if Offset < Cardinal(Length(Memory.RAM)) then
    Exit(Memory.RAM[Offset]);
  Result := $FF;
end;

class procedure TVGMOPL4Memory.WriteByte(Context: Pointer; Address: Cardinal; Value: Byte; MemoryMode: Boolean);
begin
  var Memory := PVGMOPL4Memory(Context);
  if Address < Cardinal(Length(Memory.ROM)) then
    Exit;
  var Offset := Memory.RAMOffset(Address, MemoryMode);
  if Offset < Cardinal(Length(Memory.RAM)) then
    Memory.RAM[Offset] := Value;
end;

function TVGMDecoder.HeaderClock(Offset: Integer): Cardinal;
begin
  Result := 0;
  if Offset + 4 <= FHeaderEnd then
    Result := LE32(FData, Offset);
end;

procedure TVGMDecoder.ReadExtraHeader(Offset: Integer);
var
  ClockSeen: array[0..40] of Boolean;
  VolumeSeen: array[0..40, 0..1] of Boolean;

  function TableOffset(Field: Integer; EntrySize: Integer): Integer;
  begin
    Result := 0;
    var RelativeOffset := LE32(FData, Field);
    if RelativeOffset = 0 then
      Exit;
    if RelativeOffset >= Cardinal(FStart - Field) then
      raise EArgumentException.Create('Invalid VGM extra table offset');
    Result := Field + Integer(RelativeOffset);
    if (Result < Offset + Integer(LE32(FData, Offset))) or
      (Integer(FData[Result]) > (FStart - Result - 1) div EntrySize) then
      raise EArgumentException.Create('Truncated VGM extra table');
  end;

begin
  var Size := LE32(FData, Offset);
  if (Size < 4) or (Size > Cardinal(FStart - Offset)) then
    raise EArgumentException.Create('Invalid VGM extra header size');
  FillChar(ClockSeen, SizeOf(ClockSeen), 0);
  FillChar(VolumeSeen, SizeOf(VolumeSeen), 0);
  if Size >= 8 then
  begin
    var P := TableOffset(Offset + 4, 5);
    if P <> 0 then
      for var Entry := 0 to Integer(FData[P]) - 1 do
      begin
        var Base := P + 1 + Entry * 5;
        var Chip := Integer(FData[Base]);
        if Chip > High(FSecondClocks) then
          Continue;
        if ClockSeen[Chip] then
          Continue;
        ClockSeen[Chip] := True;
        var Active := ((Chip = $09) and FOPLDual[0]) or
          ((Chip = $0C) and FOPLDual[1]) or ((Chip = $0A) and FOPLDual[2]) or ((Chip = $12) and FYMDual) or
          ((Chip = OPL4ChipID) and FOPL4Dual);
        for var Kind := Low(TVGMExtraChip) to High(TVGMExtraChip) do
          if Chip = ExtraIDs[Kind] then
            Active := FExtraClocks[Kind, 1] <> 0;
        if Chip = OKIChipID then
          Active := FOKIClocks[1] <> 0;
        if not Active then
          Continue;
        var Clock := LE32(FData, Base + 1);
        var Minimum := 1000000;
        var Maximum := 32000000;
        if Chip = OPL4ChipID then
          Maximum := OPL4MaxClock;
        if Chip = $12 then
        begin
          Minimum := 100000;
          Maximum := 8000000;
        end;
        if (Clock < Cardinal(Minimum)) or (Clock > Cardinal(Maximum)) then
          raise EArgumentException.Create('Invalid VGM second-chip clock');
        FSecondClocks[Chip] := Clock;
      end;
  end;
  if Size >= 12 then
  begin
    var P := TableOffset(Offset + 8, 4);
    if P <> 0 then
      for var Entry := 0 to Integer(FData[P]) - 1 do
      begin
        var Base := P + 1 + Entry * 4;
        var Chip := Integer(FData[Base]);
        // Linked SSG volumes apply only to chip families not supported here.
        if Chip > High(FChipGains) then
          Continue;
        var Instance := FData[Base + 1] and 1;
        if VolumeSeen[Chip, Instance] then
          Continue;
        VolumeSeen[Chip, Instance] := True;
        var Volume := LE16(FData, Base + 2);
        if (Volume and $8000) <> 0 then
          FChipGains[Chip, Instance] := FChipGains[Chip, Instance] * (Volume and $7FFF) / 256.0
        else
        begin
          // Absolute volumes use the VGM nominal scale for each chip family.
          var Nominal := 256;
          if Chip = $00 then
            Nominal := 128
          else if Chip = $13 then
            Nominal := 192;
          FChipGains[Chip, Instance] := Volume / Nominal;
        end;
      end;
  end;
end;

constructor TVGMDecoder.Create(const Data: TBytes);
const
  UnsupportedOffsets: array[0..27] of Integer =
    ($30, $38, $40, $48, $4C, $58, $64, $68, $6C, $70,
    $88, $8C, $90, $A0, $A4, $A8, $AC, $B0, $B4, $B8, $C0, $C4, $CC, $D0, $D8, $DC, $E0, $E4);
  ClockOffsets: array[0..3] of Integer = ($C, $2C, $84, $80);
begin
  inherited Create;
  FData := UnpackVGM(Data);
  RequireBytes(FData, 0, $40);
  if TEncoding.ASCII.GetString(FData, 0, 4) <> 'Vgm ' then
    raise EArgumentException.Create('Invalid VGM signature');
  var Version := LE32(FData, 8);
  if (Version < $100) or (Version > $172) then
    raise ENotSupportedException.CreateFmt('Unsupported VGM version $%x', [Version]);
  FStart := $40;
  if (Version >= $150) and (LE32(FData, $34) <> 0) then
  begin
    if LE32(FData, $34) > Cardinal(Length(FData) - $34) then
      raise EArgumentException.Create('Invalid VGM data offset');
    FStart := $34 + Integer(LE32(FData, $34));
  end;
  if (FStart < $40) or (FStart >= Length(FData)) then
    raise EArgumentException.Create('Invalid VGM data offset');
  FEnd := Length(FData);
  if LE32(FData, 4) <> 0 then
  begin
    if (LE32(FData, 4) > Cardinal(Length(FData) - 4)) or (LE32(FData, 4) < Cardinal(FStart - 4)) then
      raise EArgumentException.Create('Invalid VGM EOF offset');
    FEnd := Integer(LE32(FData, 4)) + 4;
  end;
  FHeaderEnd := FStart;
  var ExtraHeader := 0;
  if (Version >= $170) and (HeaderClock($BC) <> 0) then
  begin
    var RelativeOffset := HeaderClock($BC);
    if (RelativeOffset < 4) or (RelativeOffset > Cardinal(FStart - $BC - 4)) then
      raise EArgumentException.Create('Invalid VGM extra header offset');
    ExtraHeader := $BC + Integer(RelativeOffset);
    FHeaderEnd := ExtraHeader;
  end;
  FGain := 1;
  if (Version >= $150) and (FHeaderEnd > $7C) then
  begin
    var Modifier := Integer(FData[$7C]);
    if Modifier = $C1 then
      Modifier := -64
    else if Modifier > $C1 then
      Dec(Modifier, 256);
    FGain := Power(2, Modifier / 32.0);
  end;
  for var Chip := 0 to High(FChipGains) do
    for var Instance := 0 to 1 do
      FChipGains[Chip, Instance] := 1;
  // In older versions some of these bytes are reserved, not chip clocks.
  for var Offset in UnsupportedOffsets do
    if ((Offset = $10) or ((Version >= $110) and (Offset = $30)) or
      ((Version >= $151) and (Offset >= $38) and (Offset <= $74)) or
      ((Version >= $161) and (Offset >= $7C) and (Offset <= $B4)) or
      ((Version >= $171) and (Offset >= $B8) and (Offset <= $E0)) or
      ((Version >= $172) and (Offset = $E4))) and (HeaderClock(Offset) <> 0) then
      raise ENotSupportedException.CreateFmt('VGM chip at header $%x is unsupported', [Offset]);
  if Version >= $161 then
  begin
    var Raw := HeaderClock($98);
    FOKIClocks[0] := Raw and $3FFFFFFF;
    FOKIPin7[0] := (Raw and $80000000) <> 0;
    if (Raw <> 0) and ((FOKIClocks[0] < 100000) or (FOKIClocks[0] > 32000000)) then
      raise EArgumentException.Create('Invalid VGM OKIM6295 clock');
    if (Raw and $40000000) <> 0 then
    begin
      FOKIClocks[1] := FOKIClocks[0];
      FOKIPin7[1] := FOKIPin7[0];
      FChipGains[OKIChipID, 0] := 0.5;
      FChipGains[OKIChipID, 1] := 0.5;
    end;
  end;
  for var Kind := Low(TVGMExtraChip) to High(TVGMExtraChip) do
    if (Kind = vcOPLL) or ((Kind = vcOPN) and (Version >= $151)) or
      ((Kind = vcSCC) and (Version >= $161)) or ((Kind = vcSAA) and (Version >= $171)) then
    begin
      var Raw := HeaderClock(ExtraOffsets[Kind]);
      if Raw = 0 then
        Continue;
      var Clock := Integer(Raw and $3FFFFFFF);
      if (Clock < 100000) or (Clock > 32000000) then
        raise EArgumentException.Create('Invalid VGM chip clock');
      if (Kind <> vcSCC) and ((Raw and $80000000) <> 0) then
        raise ENotSupportedException.CreateFmt('Unsupported VGM %s variant', [ExtraNames[Kind]]);
      FExtraClocks[Kind, 0] := Clock;
      if Kind = vcSCC then
        FSCCPlus := (Raw and $80000000) <> 0;
      if (Raw and $40000000) <> 0 then
      begin
        FExtraClocks[Kind, 1] := Clock;
        FChipGains[ExtraIDs[Kind], 0] := 0.5;
        FChipGains[ExtraIDs[Kind], 1] := 0.5;
      end;
    end;
  if Version >= $151 then
  begin
    var OPL4Clock := HeaderClock($60);
    if (OPL4Clock and $80000000) <> 0 then
      raise ENotSupportedException.Create('Unsupported VGM OPL4 clock variant');
    FOPL4Clocks[0] := OPL4Clock and $3FFFFFFF;
    FOPL4Dual := (OPL4Clock and $40000000) <> 0;
    if (OPL4Clock <> 0) and
      ((FOPL4Clocks[0] < 1000000) or (FOPL4Clocks[0] > OPL4MaxClock)) then
      raise EArgumentException.Create('Invalid VGM OPL4 clock');
    if FOPL4Dual then
      for var Chip := 0 to 1 do
        FChipGains[OPL4ChipID, Chip] := 0.5;
    var RawClock := HeaderClock($74);
    FYMClock := RawClock and $3FFFFFFF;
    FYMDual := (RawClock and $40000000) <> 0;
    if FYMClock <> 0 then
    begin
      RequireBytes(FData, $78, 2);
      FYMType := FData[$78];
      if (FHeaderEnd <= $79) or not (FYMType in [0, 1, 2, 4, $10]) or ((RawClock and $80000000) <> 0) then
        raise ENotSupportedException.Create('Unsupported VGM AY chip variant');
      if (FYMClock < 100000) or (FYMClock > 8000000) then
        raise EArgumentException.Create('Invalid YM2149 clock');
      if (FData[$79] and $60) <> 0 then
        raise EArgumentException.Create('Invalid AY flags');
      FYMSelectHigh := (FYMType <> $10) or ((FData[$79] and $10) = 0);
      FYMStereo := (FData[$79] and $80) <> 0;
    end;
  end;
  for var J := 0 to 3 do
    if (J = 0) or ((J = 1) and (Version >= $110)) or ((J >= 2) and (Version >= $161)) then
    begin
      var RawClock := HeaderClock(ClockOffsets[J]);
      if (RawClock and $C0000000) <> 0 then
        raise ENotSupportedException.Create('Dual-chip / variant VGM clocks are unsupported');
      if RawClock > 16000000 then
        raise EArgumentException.Create('Invalid VGM chip clock');
      FClocks[J] := RawClock;
    end;
  if Version >= $151 then
    for var J := 0 to 2 do
    begin
      var Offset := $50;
      if J = 1 then
        Offset := $5C;
      if J = 2 then
        Offset := $54;
      var RawClock := HeaderClock(Offset);
      if (J <> 0) and ((RawClock and $80000000) <> 0) then
        raise ENotSupportedException.Create('Unsupported OPL chip variant');
      FOPLDual[J] := (RawClock and $40000000) <> 0;
      if J = 0 then
        FOPL2Stereo := (RawClock and $80000000) <> 0;
      FOPLClocks[J] := RawClock and $3FFFFFFF;
      if (FOPLClocks[J] <> 0) and ((FOPLClocks[J] < 1000000) or (FOPLClocks[J] > 32000000)) then
        raise EArgumentException.Create('Invalid VGM OPL clock');
    end;
  for var J := 0 to 2 do
    if FOPLDual[J] then
      for var K := 0 to 1 do
        FChipGains[OPLChipIDs[J], K] := 0.5;
  if FYMDual then
    for var K := 0 to 1 do
      FChipGains[$12, K] := 0.5;
  if ExtraHeader <> 0 then
    ReadExtraHeader(ExtraHeader);
  for var Kind := Low(TVGMExtraChip) to High(TVGMExtraChip) do
    if (FExtraClocks[Kind, 1] <> 0) and (FSecondClocks[ExtraIDs[Kind]] <> 0) then
      FExtraClocks[Kind, 1] := FSecondClocks[ExtraIDs[Kind]];
  if FOPL4Dual then
  begin
    FOPL4Clocks[1] := FSecondClocks[OPL4ChipID];
    if FOPL4Clocks[1] = 0 then
      FOPL4Clocks[1] := FOPL4Clocks[0];
  end;
  if (FOKIClocks[1] <> 0) and (FSecondClocks[OKIChipID] <> 0) then
    FOKIClocks[1] := FSecondClocks[OKIChipID];
  FInfo.FormatName := 'VGM';
  if (Length(Data) > 1) and (Data[0] = $1F) and (Data[1] = $8B) then
    FInfo.FormatName := 'VGZ';
  FInfo.SampleRate := 44100;
  FInfo.Channels := 2;
  FInfo.TrackCount := 1;
  for var J := 0 to 3 do
  begin
    if FClocks[J] <> 0 then
    begin
      if FInfo.Details <> '' then
        FInfo.Details := FInfo.Details + ' / ';
      case J of
        0:
          FInfo.Details := FInfo.Details + 'SN76489';
        1:
          FInfo.Details := FInfo.Details + 'YM2612';
        2:
          FInfo.Details := FInfo.Details + 'NES APU';
        3:
          FInfo.Details := FInfo.Details + 'Game Boy';
      end;
    end;
  end;
  for var J := 0 to 2 do
    if FOPLClocks[J] <> 0 then
    begin
      if FInfo.Details <> '' then
        FInfo.Details := FInfo.Details + ' / ';
      if FOPLDual[J] then
        FInfo.Details := FInfo.Details + '2 x ';
      if J = 0 then
        FInfo.Details := FInfo.Details + 'YM3812 (OPL2)'
      else if J = 1 then
        FInfo.Details := FInfo.Details + 'YMF262 (OPL3)'
      else
        FInfo.Details := FInfo.Details + 'YM3526 (OPL)';
    end;
  if FOPL4Clocks[0] <> 0 then
  begin
    if FInfo.Details <> '' then
      FInfo.Details := FInfo.Details + ' / ';
    if FOPL4Dual then
      FInfo.Details := FInfo.Details + '2 x ';
    FInfo.Details := FInfo.Details + 'YMF278B (OPL4)';
  end;
  if FYMClock <> 0 then
  begin
    var Name := 'YM2149F';
    if FYMType <> $10 then
      Name := AYNames[FYMType];
    if FInfo.Details <> '' then
      FInfo.Details := FInfo.Details + ' / ';
    FInfo.Details := FInfo.Details + Name;
    if FYMDual then
      FInfo.Details := FInfo.Details + ' (dual ' + Name + ')';
  end;
  for var Kind := Low(TVGMExtraChip) to High(TVGMExtraChip) do
    if FExtraClocks[Kind, 0] <> 0 then
    begin
      if FInfo.Details <> '' then
        FInfo.Details := FInfo.Details + ' / ';
      if FExtraClocks[Kind, 1] <> 0 then
        FInfo.Details := FInfo.Details + '2 x ';
      FInfo.Details := FInfo.Details + ExtraNames[Kind];
    end;
  if FOKIClocks[0] <> 0 then
  begin
    if FInfo.Details <> '' then
      FInfo.Details := FInfo.Details + ' / ';
    if FOKIClocks[1] <> 0 then
      FInfo.Details := FInfo.Details + '2 x ';
    FInfo.Details := FInfo.Details + 'OKIM6295';
  end;
  if FInfo.Details = '' then
    raise ENotSupportedException.Create('VGM has no supported audio chip');
  if (FClocks[0] <> 0) and (Version >= $110) then
  begin
    if not (LE16(FData, $28) in [0, 9]) or not (FData[$2A] in [0, 16]) then
      raise ENotSupportedException.Create('This SN76489 feedback / shift-register variant is unsupported');
    if FData[$2B] <> 0 then
      raise ENotSupportedException.Create('SN76489 variant flags are unsupported');
  end;
  if (FClocks[2] <> 0) and (FClocks[2] <> 1789773) and (FClocks[2] <> 1662607) then
    raise ENotSupportedException.Create('Unsupported NES APU clock');
  if (FClocks[3] <> 0) and (FClocks[3] <> 4194304) then
    raise ENotSupportedException.Create('Unsupported Game Boy APU clock');
  var GD3 := LE32(FData, $14);
  if GD3 <> 0 then
  begin
    if (GD3 <= Cardinal(FStart - $14)) or (GD3 > Cardinal(FEnd - $14)) then
      raise EArgumentException.Create('Invalid GD3 offset');
    var P := Integer(GD3) + $14;
    if P > FEnd - 12 then
      raise EArgumentException.Create('Truncated GD3 header');
    RequireBytes(FData, P, 12);
    if TEncoding.ASCII.GetString(FData, P, 4) <> 'Gd3 ' then
      raise EArgumentException.Create('Invalid GD3 signature');
    var Bytes := LE32(FData, P + 8);
    if (Bytes > Cardinal(FEnd - P - 12)) or (Bytes mod 2 <> 0) then
      raise EArgumentException.Create('Invalid GD3 size');
    // Some writers omit $66 immediately before GD3. Keep the tag outside
    // the command stream, including command operands and data blocks.
    FEnd := P;
    FHasGD3 := True;
    var Fields := TEncoding.Unicode.GetString(FData, P + 12, Bytes).Split([#0]);
    if Length(Fields) > 0 then
      FInfo.Title := Fields[0];
    if (Length(Fields) > 1) and (FInfo.Title = '') then
      FInfo.Title := Fields[1];
    if Length(Fields) > 5 then
    begin
      SetLength(FInfo.Metadata, 2);
      FInfo.Metadata[0].Name := 'Game';
      FInfo.Metadata[1].Name := 'System';
      for var I := 0 to 1 do
      begin
        FInfo.Metadata[I].Value := Fields[2 + 2 * I];
        if FInfo.Metadata[I].Value = '' then
          FInfo.Metadata[I].Value := Fields[3 + 2 * I];
      end;
    end;
    if Length(Fields) > 6 then
      FInfo.Artist := Fields[6];
    if (Length(Fields) > 7) and (FInfo.Artist = '') then
      FInfo.Artist := Fields[7];
    if Length(Fields) > 8 then
      FInfo.CopyrightText := Fields[8];
  end;
  FOffset := FStart;
  FWait60 := 735;
  FWait50 := 882;
  var TotalFrames: Int64 := 0;
  while not FEnded do
  begin
    FWait := 0;
    ReadCommand(True);
    Inc(TotalFrames, FWait);
  end;
  FInfo.TrackDurations := [TotalFrames / 44100.0];
  if FYMClock <> 0 then
    for var Chip := 0 to Ord(FYMDual) do
    begin
      var Clock := FYMClock;
      if (Chip = 1) and (FSecondClocks[$12] <> 0) then
        Clock := FSecondClocks[$12];
      FYM[Chip] := TYM2149F.Create(Clock, 44100, FYMSelectHigh);
      FYM[Chip].AYModel := FYMType <> $10;
    end;
  for var J := 0 to 2 do
    if FOPLClocks[J] <> 0 then
      for var K := 0 to Ord(FOPLDual[J]) do
      begin
        var Clock := FOPLClocks[J];
        var ChipID := OPLChipIDs[J];
        if (K = 1) and (FSecondClocks[ChipID] <> 0) then
          Clock := FSecondClocks[ChipID];
        if J = 0 then
          FOPL[J, K] := TVGMOPL2.Create(Clock, 44100)
        else if J = 1 then
          FOPL[J, K] := TOPL3.Create(Clock, 44100)
        else
          FOPL[J, K] := TOPL1.Create(Clock, 44100);
      end;
  if FOPL4Clocks[0] <> 0 then
  begin
    FOPL4DefaultROM := TOPL4.LoadWaveROM;
    for var Chip := 0 to Ord(FOPL4Dual) do
      FOPL4[Chip] := TOPL4.Create(@FOPL4Memory[Chip], TVGMOPL4Memory.ReadByte, TVGMOPL4Memory.WriteByte);
  end;
  for var Chip := 0 to 1 do
  begin
    if FExtraClocks[vcOPLL, Chip] <> 0 then
      FOPLL[Chip] := TYM2413.Create(FExtraClocks[vcOPLL, Chip]);
    if FExtraClocks[vcOPN, Chip] <> 0 then
      FOPN[Chip] := TYM2203.Create(FExtraClocks[vcOPN, Chip], 44100);
    if FExtraClocks[vcSAA, Chip] <> 0 then
      FSAA[Chip] := TSAA1099.Create(FExtraClocks[vcSAA, Chip], 44100);
    if FOKIClocks[Chip] <> 0 then
      FOKI[Chip] := TYM2151OKISound.Create(nil);
  end;
  if FClocks[2] <> 0 then
    FNES := TApu.Create;
  if FClocks[3] <> 0 then
  begin
    FIRQ := TGBInterruptManager.Create;
    FTimer := TGBTimer.Create(FIRQ);
    FJoy := TGBJoypad.Create(FIRQ);
    FGPU := TGBGPU.Create(nil);
    FMemory := TGBSMemory.Create(nil, FGPU, FTimer, FIRQ, FJoy);
    FGB := TGBSound.Create(FMemory, False);
    FGB.OnPCM := ReceiveGB;
  end;
end;

destructor TVGMDecoder.Destroy;
begin
  for var Chip := 0 to 1 do
  begin
    FYM[Chip].Free;
    FOPL4[Chip].Free;
    FOPLL[Chip].Free;
    FOPN[Chip].Free;
    FSCC[Chip].Free;
    FSAA[Chip].Free;
    FOKI[Chip].Free;
  end;
  for var J := 0 to 2 do
    for var K := 0 to 1 do
      FOPL[J, K].Free;
  FNES.Free;
  FGB.Free;
  FMemory.Free;
  FGPU.Free;
  FTimer.Free;
  FJoy.Free;
  FIRQ.Free;
  inherited;
end;

function TVGMDecoder.GetInfo: TAudioInfo;
begin
  Result := FInfo;
end;

procedure TVGMDecoder.ReceiveGB(PCM: TArray<SmallInt>; Frames: Integer);
begin
  if Frames > 0 then
  begin
    FGBPCM[0] := PCM[(Frames - 1) * 2];
    FGBPCM[1] := PCM[(Frames - 1) * 2 + 1];
  end;
end;

procedure TVGMDecoder.StreamWrite(var Stream: TVGMStream; Value: Byte);
begin
  case Stream.Chip and $7F of
    0:
      PSGDoCommand(FPSG, Value);
    2:
      begin
        FMDoAddress(FFM, Stream.Port, Stream.RegisterID);
        FMDoData(FFM, Value);
      end;
    $06:
      FOPN[Stream.Chip shr 7].WriteRegister(Stream.RegisterID, Value);
    $18:
      FOKI[Stream.Chip shr 7].WriteOKI(Value);
  end;
end;

procedure TVGMDecoder.ReadOPL4Block(Kind, Instance, Size: Integer; Validate: Boolean);
begin
  if (FOPL4Clocks[Instance] = 0) or (Size < 8) then
    raise EArgumentException.Create('Invalid VGM OPL4 memory block');
  var MemorySize := LE32(FData, FOffset);
  var Start := LE32(FData, FOffset + 4);
  var Count := Size - 8;
  if (MemorySize > OPL4AddressSpace) or (Start > MemorySize) or
    (Cardinal(Count) > MemorySize - Start) then
    raise EArgumentException.Create('VGM OPL4 block exceeds memory');
  if Validate then
    Exit;
  var Memory: PVGMOPL4Memory := @FOPL4Memory[Instance];
  if Kind = $84 then
  begin
    // Detach from the shared YRW801 and keep any preceding blocks of this ROM.
    if (Pointer(Memory.ROM) = Pointer(FOPL4DefaultROM)) or (Length(Memory.ROM) <> Integer(MemorySize)) then
    begin
      Memory.ROM := nil;
      SetLength(Memory.ROM, MemorySize);
      if MemorySize <> 0 then
        FillChar(Memory.ROM[0], MemorySize, $FF);
    end;
    if Count <> 0 then
      Move(FData[FOffset + 8], Memory.ROM[Start], Count);
  end
  else
  begin
    if Length(Memory.RAM) <> Integer(MemorySize) then
    begin
      Memory.RAM := nil;
      SetLength(Memory.RAM, MemorySize);
    end;
    if Count <> 0 then
      Move(FData[FOffset + 8], Memory.RAM[Start], Count);
  end;
end;

procedure TVGMDecoder.ReadOKIBlock(Instance, Size: Integer; Validate: Boolean);
begin
  if Size < 8 then
    raise EArgumentException.Create('Invalid VGM OKIM6295 ROM block');
  if (Size = 8) and (FOKIClocks[Instance] = 0) then
    Exit; // Empty descriptors are also present in FM-only rips.
  if FOKIClocks[Instance] = 0 then
    raise EArgumentException.Create('VGM OKIM6295 ROM has no corresponding chip');
  var ROMSize := LE32(FData, FOffset);
  var Start := LE32(FData, FOffset + 4);
  var Count := Size - 8;
  if (ROMSize > $1000000) or (Start > ROMSize) or (Cardinal(Count) > ROMSize - Start) then
    raise EArgumentException.Create('VGM OKIM6295 block exceeds ROM');
  if not Validate then
  begin
    if Length(FOKIROM[Instance]) <> Integer(ROMSize) then
    begin
      SetLength(FOKIROM[Instance], 0);
      SetLength(FOKIROM[Instance], ROMSize);
      if ROMSize > 0 then
        FillChar(FOKIROM[Instance][0], ROMSize, $FF);
      FOKI[Instance].SetOKIROM(FOKIROM[Instance]);
    end;
    if Count > 0 then
      Move(FData[FOffset + 8], FOKIROM[Instance][Start], Count);
  end;
end;

procedure TVGMDecoder.ReadDACCompressionTable(Size: Integer);
begin
  if Size < 6 then
    raise EArgumentException.Create('Truncated VGM DAC decompression table');
  var Kind := FData[FOffset];
  var SubType := FData[FOffset + 1];
  var OutputBits := FData[FOffset + 2];
  var InputBits := FData[FOffset + 3];
  var Count := LE16(FData, FOffset + 4);
  if (Kind > 1) or (SubType > 2) or not (OutputBits in [1..8]) or not (InputBits in [1..8]) then
    raise ENotSupportedException.Create('Unsupported VGM DAC decompression table');
  if (Count <> 1 shl InputBits) or (Size <> 6 + Count) then
    raise EArgumentException.Create('Invalid VGM DAC decompression table size');
  FDecompressionTables[Kind, SubType].OutputBits := OutputBits;
  FDecompressionTables[Kind, SubType].InputBits := InputBits;
  FDecompressionTables[Kind, SubType].Entries := Copy(FData, FOffset + 6, Count);
end;

procedure TVGMDecoder.ReadDACBank(Bank, Size: Integer);
const
  MaxExpandedBytes = 32 * 1024 * 1024;
begin
  var Data: TBytes;
  if Bank < $40 then
    Data := Copy(FData, FOffset, Size)
  else
  begin
    if Size < 10 then
      raise EArgumentException.Create('Truncated VGM compressed DAC bank');
    var Kind := FData[FOffset];
    var OutputSize := LE32(FData, FOffset + 1);
    var OutputBits := FData[FOffset + 5];
    var InputBits := FData[FOffset + 6];
    var SubType := FData[FOffset + 7];
    var Offset := LE16(FData, FOffset + 8);
    if not (OutputBits in [1..8]) or not (InputBits in [1..OutputBits]) or
      (Kind > 1) or (SubType > 2) or ((Kind = 1) and (SubType <> 0)) then
      raise ENotSupportedException.Create('Unsupported VGM DAC compression');
    if (OutputSize > Cardinal(MaxExpandedBytes - FExpandedBytes)) or
      (Int64(OutputSize) * InputBits > Int64(Size - 10) * 8) then
      raise EArgumentException.Create('Invalid VGM expanded DAC size');

    var Entries: TBytes := nil;
    if (Kind = 1) or (SubType = 2) then
    begin
      var Table := FDecompressionTables[Kind, SubType];
      if (Table.OutputBits <> OutputBits) or (Table.InputBits <> InputBits) then
        raise EArgumentException.Create('Missing VGM DAC decompression table');
      Entries := Table.Entries;
    end;
    SetLength(Data, OutputSize);
    var At := FOffset + 10;
    var Bits := 0;
    var Available := 0;
    var InputMask := (1 shl InputBits) - 1;
    var OutputMask := (1 shl OutputBits) - 1;
    var State := Integer(Offset);
    for var I := 0 to High(Data) do
    begin
      if Available < InputBits then
      begin
        Bits := ((Bits and $FF) shl 8) or FData[At];
        Inc(At);
        Inc(Available, 8);
      end;
      Dec(Available, InputBits);
      var Code := (Bits shr Available) and InputMask;
      if Kind = 1 then
      begin
        State := (State + Entries[Code]) and OutputMask;
        Data[I] := State;
      end
      else if SubType = 2 then
        Data[I] := Entries[Code] and OutputMask
      else
        Data[I] := ((Code shl ((OutputBits - InputBits) * SubType)) + Offset) and OutputMask;
    end;
    Bank := Bank and $3F;
  end;
  if Length(Data) > MaxExpandedBytes - FExpandedBytes then
    raise EArgumentException.Create('VGM expanded DAC data exceeds limit');
  Inc(FExpandedBytes, Length(Data));
  var Start := Length(FBanks[Bank].Data);
  FBanks[Bank].Blocks := FBanks[Bank].Blocks + [Start];
  FBanks[Bank].Sizes := FBanks[Bank].Sizes + [Length(Data)];
  FBanks[Bank].Data := FBanks[Bank].Data + Data;
end;

procedure TVGMDecoder.ReadCommand(Validate: Boolean);
var
  Size, Bank, Block, Start, Count: Integer;
begin
  if (FOffset = FEnd) and FHasGD3 then
  begin
    FEnded := True;
    Exit;
  end;
  if FOffset >= FEnd then
    raise EArgumentException.Create('VGM has no end command');
  var Command := FData[FOffset];
  Inc(FOffset);
  Size := 0;
  case Command of
    $31, $4F, $50:
      Size := 1;
    $51, $52, $53, $55, $5A, $5B, $5E, $5F, $A1, $A5, $AA, $AB, $AE, $AF, $A0, $61, $B3, $B4, $B8, $BD:
      Size := 2;
    $64, $D0, $D2:
      Size := 3;
    $90, $91, $E0:
      Size := 4;
    $92:
      Size := 5;
    $93:
      Size := 10;
    $94:
      Size := 1;
    $95:
      Size := 4;
    $62, $63, $66, $70..$8F:
      ;
    $67:
      Size := 6;
  else
    raise ENotSupportedException.CreateFmt('Unsupported VGM command $%.2x at $%x', [Command, FOffset - 1]);
  end;
  if Size > FEnd - FOffset then
    raise EArgumentException.Create('Truncated VGM command');
  var P := FOffset;
  Inc(FOffset, Size);
  case Command of
    $31:
      begin
        var Mask := FData[P];
        var Chip := Mask shr 7;
        var IsOPN := (Mask and $40) <> 0;
        if (IsOPN and (FExtraClocks[vcOPN, Chip] = 0)) or
          (not IsOPN and ((FYMClock = 0) or ((Chip = 1) and not FYMDual))) then
          raise EArgumentException.Create('VGM PSG stereo mask has no corresponding chip');
        if not Validate then
          for var Channel := 0 to 2 do
          begin
            var Left := Ord((Mask and (1 shl (Channel * 2))) <> 0);
            var Right := Ord((Mask and (2 shl (Channel * 2))) <> 0);
            if IsOPN then
              FOPN[Chip].SetSSGPan(Channel, Left, Right)
            else
              FYM[Chip].SetPan(Channel, Left, Right);
          end;
      end;
    $51, $A1, $55, $A5:
      begin
        var Chip := Ord(Command >= $A0);
        var Kind := vcOPLL;
        if (Command and $0F) = 5 then
          Kind := vcOPN;
        if FExtraClocks[Kind, Chip] = 0 then
          raise EArgumentException.Create('VGM register write has no corresponding chip');
        if not Validate then
          if Kind = vcOPLL then
            FOPLL[Chip].WriteRegister(FData[P], FData[P + 1])
          else
            FOPN[Chip].WriteRegister(FData[P], FData[P + 1]);
      end;
    $B8:
      begin
        var Chip := FData[P] shr 7;
        var Reg := FData[P] and $7F;
        if (FOKIClocks[Chip] = 0) or not (Reg in [0, $0C, $0E..$13]) then
          raise EArgumentException.Create('Invalid VGM OKIM6295 write');
        if not Validate then
          if Reg = $0C then
            FOKIPin7[Chip] := FData[P + 1] <> 0
          else
            FOKI[Chip].SetOKIRegister(Reg, FData[P + 1]);
      end;
    $BD:
      begin
        var Chip := FData[P] shr 7;
        if FExtraClocks[vcSAA, Chip] = 0 then
          raise EArgumentException.Create('VGM SAA1099 write has no corresponding chip');
        if not Validate then
        begin
          FSAA[Chip].WriteAddress(FData[P] and $7F);
          FSAA[Chip].WriteData(FData[P + 1]);
        end;
      end;
    $D2:
      begin
        var Chip := FData[P] shr 7;
        var Port := FData[P] and $7F;
        var Reg := FData[P + 1];
        var Base := $80 + Ord(FSCCPlus) * $20;
        if (FExtraClocks[vcSCC, Chip] = 0) or (Port > 5) then
          raise EArgumentException.Create('Invalid VGM SCC write');
        if not Validate then
          case Port of
            0, 4:
              if Reg < Base then
                FSCC[Chip].WriteRegister(Reg, FData[P + 2], FSCCPlus);
            1:
              FSCC[Chip].WriteRegister(Base + (Reg and $0F), FData[P + 2], FSCCPlus);
            2:
              FSCC[Chip].WriteRegister(Base + 10 + (Reg and 7), FData[P + 2], FSCCPlus);
            3:
              FSCC[Chip].WriteRegister(Base + 15, FData[P + 2], FSCCPlus);
            5:
              FSCC[Chip].WriteRegister($E0 - Ord(FSCCPlus) * $20, FData[P + 2], FSCCPlus);
          end;
      end;
    $A0:
      begin
        var Chip := FData[P] shr 7;
        var Reg := FData[P] and $7F;
        // High address bits do not select a PSG register.
        if Reg > 15 then
          Exit;
        if (FYMClock = 0) or ((Chip = 1) and not FYMDual) then
          raise EArgumentException.Create('Invalid VGM AY register write');
        if not Validate then
        begin
          var Value := FData[P + 1];
          // VGM stores AY-3-8914 writes in the standard AY register order.
          if (FYMType = 4) and (Reg in [8..10]) then
          begin
            var Mode := (Value shr 4) and 3;
            FYM[Chip].SetEnvelopeShift(Reg - 8, (3 - Mode) and 3);
            Value := (Value and $0F) or (Ord(Mode <> 0) shl 4);
          end;
          FYM[Chip].WriteRegister(Reg, Value);
        end;
      end;
    $4F:
      begin
        if FClocks[0] = 0 then
          raise EArgumentException.Create('VGM PSG command has no clock');
        if not Validate then
          FStereo := FData[P];
      end;
    $50:
      begin
        if FClocks[0] = 0 then
          raise EArgumentException.Create('VGM PSG command has no clock');
        if not Validate then
          PSGDoCommand(FPSG, FData[P]);
      end;
    $52, $53:
      begin
        if FClocks[1] = 0 then
          raise EArgumentException.Create('VGM YM2612 command has no clock');
        if not Validate then
        begin
          FMDoAddress(FFM, Command - $52, FData[P]);
          FMDoData(FFM, FData[P + 1]);
        end;
      end;
    $5A, $5B, $5E, $5F, $AA, $AB, $AE, $AF:
      begin
        var ChipIndex := Ord(not (Command in [$5A, $AA]));
        if Command in [$5B, $AB] then
          ChipIndex := 2;
        var Instance := Ord(Command >= $A0);
        if (FOPLClocks[ChipIndex] = 0) or ((Instance = 1) and not FOPLDual[ChipIndex]) then
          raise EArgumentException.Create('VGM OPL write has no corresponding chip clock');
        var RegisterID := Word(FData[P]);
        if Command in [$5F, $AF] then
          Inc(RegisterID, $100);
        if not Validate then
          if ChipIndex = 0 then
            TVGMOPL2(FOPL[ChipIndex, Instance]).QueueWrite(FData[P], FData[P + 1])
          else
            FOPL[ChipIndex, Instance].WriteRegister(RegisterID, FData[P + 1]);
      end;
    $D0:
      begin
        var Chip := FData[P] shr 7;
        var Port := FData[P] and $7F;
        if (FOPL4Clocks[Chip] = 0) or (Port > 2) then
          raise EArgumentException.Create('Invalid VGM OPL4 register write');
        if not Validate then
        begin
          FOPL4[Chip].WritePort(Port * 2, FData[P + 1]);
          FOPL4[Chip].WritePort(Port * 2 + 1, FData[P + 2]);
        end;
      end;
    $B3:
      begin
        if (FClocks[3] = 0) or (FData[P] > $2F) then
          raise EArgumentException.Create('Invalid VGM Game Boy write');
        if not Validate then
          FMemory.WriteByte($FF10 + FData[P], FData[P + 1]);
      end;
    $B4:
      begin
        if (FClocks[2] = 0) or (FData[P] > $1F) then
          raise EArgumentException.Create('Invalid VGM NES write');
        if not Validate then
          FNES.CpuWrite($4000 + FData[P], FData[P + 1]);
      end;
    $61:
      FWait := LE16(FData, P);
    $62:
      FWait := FWait60;
    $63:
      FWait := FWait50;
    $64:
      begin
        if FData[P] = $62 then
          FWait60 := LE16(FData, P + 1)
        else if FData[P] = $63 then
          FWait50 := LE16(FData, P + 1)
        else
          raise EArgumentException.Create('Invalid VGM wait override');
      end;
    $66:
      FEnded := True;
    $70..$7F:
      FWait := (Command and 15) + 1;
    $80..$8F:
      begin
        if FClocks[1] = 0 then
          raise EArgumentException.Create('VGM DAC has no YM2612 clock');
        if FDACPosition >= Length(FBanks[0].Data) then
          raise EArgumentException.Create('VGM DAC read outside data bank');
        if not Validate then
        begin
          FMDoAddress(FFM, 0, $2A);
          FMDoData(FFM, FBanks[0].Data[FDACPosition]);
        end;
        Inc(FDACPosition);
        FWait := Command and 15;
      end;
    $E0:
      begin
        if LE32(FData, P) > $FFFFFF then
          raise EArgumentException.Create('Invalid VGM DAC seek');
        FDACPosition := LE32(FData, P);
      end;
    $67:
      begin
        if FData[P] <> $66 then
          raise EArgumentException.Create('Invalid VGM data block');
        Bank := FData[P + 1];
        var BlockSize := LE32(FData, P + 2);
        var Instance := 0;
        if Bank in [$84, $87, $8B] then
        begin
          Instance := BlockSize shr 31;
          BlockSize := BlockSize and $7FFFFFFF;
        end;
        if BlockSize > Cardinal(FEnd - FOffset) then
          raise EArgumentException.Create('Truncated VGM data block');
        Size := BlockSize;
        if Bank < $7F then
        begin
          if Validate then
            ReadDACBank(Bank, Size);
        end
        else if Bank = $7F then
        begin
          if Validate then
            ReadDACCompressionTable(Size);
        end
        else if Bank in [$84, $87] then
          ReadOPL4Block(Bank, Instance, Size, Validate)
        else if Bank = $8B then
          ReadOKIBlock(Instance, Size, Validate)
        else if (Bank = $81) and (HeaderClock($48) = 0) and (Size >= 8) then
          // YM2203-only conversions can retain the original OPNA ROM data.

        else if Bank = $C2 then
        begin
          if (FClocks[2] = 0) or (Size < 2) then
            raise EArgumentException.Create('Invalid NES RAM block');
          Start := LE16(FData, FOffset);
          if Size - 2 > $10000 - Start then
            raise EArgumentException.Create('NES RAM block exceeds memory');
          if not Validate and (Size > 2) then
            Move(FData[FOffset + 2], FNESRAM[Start], Size - 2);
        end
        else
          raise ENotSupportedException.CreateFmt('Unsupported VGM data block $%.2x', [Bank]);
        Inc(FOffset, Size);
      end;
    $90:
      begin
        if Validate then
        begin
          var Known := False;
          for var ID in FStreamIDs do
            Known := Known or (ID = FData[P]);
          if not Known then
            FStreamIDs := FStreamIDs + [FData[P]];
        end;
        var Stream: PVGMStream := @FStreams[FData[P]];
        Stream.Chip := FData[P + 1];
        Stream.Port := FData[P + 2];
        Stream.RegisterID := FData[P + 3];
        if not (((Stream.Chip = 2) and (FClocks[1] <> 0) and (Stream.Port <= 1)) or
          ((Stream.Chip = 0) and (FClocks[0] <> 0)) or
          (((Stream.Chip and $7F) = $06) and (FExtraClocks[vcOPN, Stream.Chip shr 7] <> 0) and (Stream.Port = 0)) or
          (((Stream.Chip and $7F) = $18) and (FOKIClocks[Stream.Chip shr 7] <> 0) and (Stream.Port = 0))) then
          raise ENotSupportedException.Create('Unsupported VGM stream device');
      end;
    $91:
      begin
        var Stream: PVGMStream := @FStreams[FData[P]];
        Stream.Bank := FData[P + 1];
        Stream.Step := FData[P + 2];
        Stream.Base := FData[P + 3];
        if (Stream.Bank >= $40) or (Stream.Step = 0) then
          raise EArgumentException.Create('Invalid VGM stream bank/step');
      end;
    $92:
      begin
        if LE32(FData, P + 1) > 1000000 then
          raise EArgumentException.Create('VGM stream frequency exceeds 1 MHz');
        FStreams[FData[P]].Frequency := LE32(FData, P + 1);
      end;
    $93, $95:
      begin
        var Stream: PVGMStream := @FStreams[FData[P]];
        if Stream.Step = 0 then
          raise EArgumentException.Create('VGM stream has no data setup');
        Bank := Stream.Bank;
        if Command = $95 then
        begin
          Block := LE16(FData, P + 1);
          if Block >= Length(FBanks[Bank].Blocks) then
            raise EArgumentException.Create('Invalid VGM stream block');
          Start := FBanks[Bank].Blocks[Block];
          Count := FBanks[Bank].Sizes[Block] div Stream.Step;
          Stream.Looping := (FData[P + 3] and 1) <> 0;
        end
        else
        begin
          if (LE32(FData, P + 1) > $FFFFFF) or (LE32(FData, P + 6) > $FFFFFF) then
            raise EArgumentException.Create('Invalid VGM stream range');
          Start := LE32(FData, P + 1);
          Count := LE32(FData, P + 6);
          Stream.Looping := (FData[P + 5] and $80) <> 0;
          case FData[P + 5] and $7F of
            1:
              ;
            2:
              Count := Int64(Count) * Stream.Frequency div 1000;
            3:
              Count := Max(0, (Length(FBanks[Bank].Data) - Start - Stream.Base) div Stream.Step);
            15:
              Count := Count div Stream.Step;
          else
            raise ENotSupportedException.Create('Unsupported VGM stream length mode');
          end;
        end;
        if (Start < 0) or (Int64(Start) + Stream.Base + Int64(Max(0, Count - 1)) * Stream.Step >= Length(FBanks[Bank].Data)) then
          raise EArgumentException.Create('VGM stream exceeds data bank');
        Stream.Start := Start + Stream.Base;
        Stream.Position := Stream.Start;
        Stream.Count := Count;
        Stream.Remaining := Count;
        Stream.Phase := 44100;
        Stream.Active := Count > 0;
      end;
    $94:
      begin
        if FData[P] = $FF then
          for var J := 0 to 255 do
            FStreams[J].Active := False
        else
          FStreams[FData[P]].Active := False;
      end;
  end;
end;

procedure TVGMDecoder.SelectTrack(Index: Integer);
begin
  if Index <> 0 then
    raise EArgumentOutOfRangeException.Create('Invalid VGM track');
  FOffset := FStart;
  FWait := 0;
  FEnded := False;
  FReady := True;
  FDACPosition := 0;
  FWait60 := 735;
  FWait50 := 882;
  FStereo := $FF;
  FillChar(FStreams, SizeOf(FStreams), 0);
  FillChar(FPhase, SizeOf(FPhase), 0);
  FillChar(FNESRAM, SizeOf(FNESRAM), 0);
  FPSG := Default(TPSG);
  FFM := Default(TFM);
  PSGInitialise(FPSG);
  FMInitialise(FFM);
  FillChar(FFMPCM, SizeOf(FFMPCM), 0);
  FillChar(FGBPCM, SizeOf(FGBPCM), 0);
  FillChar(FFMFiltered, SizeOf(FFMFiltered), 0);
  FillChar(FPSGFiltered, SizeOf(FPSGFiltered), 0);
  FNESPCM := 0;
  for var J := 0 to 2 do
    for var K := 0 to 1 do
      if FOPL[J, K] <> nil then
        FOPL[J, K].Reset;
  for var Chip := 0 to 1 do
  begin
    if FYM[Chip] <> nil then
    begin
      FYM[Chip].Reset;
      for var Channel := 0 to 2 do
      begin
        FYM[Chip].SetEnvelopeShift(Channel, 0);
        if FYMStereo then
          case Channel of
            0:
              FYM[Chip].SetPan(Channel, 1, 0);
            1:
              FYM[Chip].SetPan(Channel, Sqrt(0.5), Sqrt(0.5));
            2:
              FYM[Chip].SetPan(Channel, 0, 1);
          end
        else
          FYM[Chip].SetPan(Channel, 1, 1);
      end;
    end;
    if FOPLL[Chip] <> nil then
      FOPLL[Chip].Reset;
    if FOPN[Chip] <> nil then
    begin
      FOPN[Chip].Reset;
      for var Channel := 0 to 2 do
        FOPN[Chip].SetSSGPan(Channel, 1, 1);
    end;
    // The hardware RESET line preserves SCC waveform RAM and latches.
    // Replaying the file needs the chip's original power-on contents.
    FreeAndNil(FSCC[Chip]);
    if FExtraClocks[vcSCC, Chip] <> 0 then
      FSCC[Chip] := TSCC.Create;
    if FSAA[Chip] <> nil then
      FSAA[Chip].Reset;
    FSCCPhase[Chip] := 0;
    if FOKI[Chip] <> nil then
    begin
      FOKI[Chip].Reset;
      FOKI[Chip].SetOKIROM(nil);
      FOKIROM[Chip] := nil;
      FOKIPhase[Chip] := 0;
      FOKILevel[Chip] := 0;
      FOKIPin7[Chip] := (HeaderClock($98) and $80000000) <> 0;
    end;
    if FOPL4[Chip] <> nil then
    begin
      FOPL4Memory[Chip].ROM := FOPL4DefaultROM;
      FOPL4Memory[Chip].RAM := nil;
      SetLength(FOPL4Memory[Chip].RAM, OPL4DefaultRAMSize);
      FOPL4Phase[Chip] := 0;
      FOPL4Left[Chip] := 0;
      FOPL4Right[Chip] := 0;
      FOPL4[Chip].Reset;
    end;
  end;
  if FNES <> nil then
  begin
    FNES.Reset;
    if FClocks[2] = 1662607 then
      FNES.SetRegion(TNesRegion.PAL)
    else
      FNES.SetRegion(TNesRegion.NTSC);
    FNES.SetSampleRate(44100);
  end;
  if FGB <> nil then
  begin
    FMemory.InitializeMemory;
    FGB.StartAudio;
  end;
  for var J := 0 to 1 do
  begin
    FDC[J].Configure(44100, 20);
    FDC[J].Reset;
    if FClocks[0] <> 0 then
      FPSGFilter[J].Configure(FClocks[0] / 16.0, 14000);
    if FClocks[1] <> 0 then
      FFMFilter[J].Configure(FClocks[1] / 144.0, 14000);
    FPSGFilter[J].Reset;
    FFMFilter[J].Reset;
  end;
end;

procedure TVGMDecoder.Sample(out Left, Right: SmallInt);
begin
  for var J in FStreamIDs do
    if FStreams[J].Active then
    begin
      var Stream: PVGMStream := @FStreams[J];
      Stream.Phase := Stream.Phase + Stream.Frequency;
      while Stream.Phase >= 44100 do
      begin
        Stream.Phase := Stream.Phase - 44100;
        StreamWrite(Stream^, FBanks[Stream.Bank].Data[Stream.Position]);
        Inc(Stream.Position, Stream.Step);
        Dec(Stream.Remaining);
        if Stream.Remaining = 0 then
          if Stream.Looping then
          begin
            Stream.Position := Stream.Start;
            Stream.Remaining := Stream.Count;
          end
          else
          begin
            Stream.Active := False;
            Break;
          end;
      end;
    end;
  FPhase[0] := FPhase[0] + FClocks[0] / (16.0 * 44100);
  while FPhase[0] >= 1 do
  begin
    FPhase[0] := FPhase[0] - 1;
    var PCM: array[0..0] of SmallInt;
    PCM[0] := 0;
    PSGUpdate(FPSG, PCM);
    var PSGLeft: Integer := 0;
    var PSGRight: Integer := 0;
    for var J := 0 to 3 do
    begin
      var Value: Integer;
      if J < 3 then
        Value := PSG_VOLUMES[FPSG.State.Tones[J].Attenuation][FPSG.State.Tones[J].OutputBit]
      else
        Value := PSG_VOLUMES[FPSG.State.Noise.Attenuation][FPSG.State.Noise.RealOutputBit];
      if (FStereo and (1 shl J)) <> 0 then
        Inc(PSGRight, Value div 8);
      if (FStereo and (16 shl J)) <> 0 then
        Inc(PSGLeft, Value div 8);
    end;
    FPSGFiltered[0] := FPSGFilter[0].Process(PSGLeft);
    FPSGFiltered[1] := FPSGFilter[1].Process(PSGRight);
  end;
  FPhase[1] := FPhase[1] + FClocks[1] / (144.0 * 44100);
  while FPhase[1] >= 1 do
  begin
    FPhase[1] := FPhase[1] - 1;
    FFMPCM[0] := 0;
    FFMPCM[1] := 0;
    FMOutputSamples(FFM, FFMPCM);
    for var J := 0 to 1 do
      FFMFiltered[J] := FFMFilter[J].Process(FFMPCM[J]);
  end;
  if FNES <> nil then
  begin
    FPhase[2] := FPhase[2] + FClocks[2] / 44100.0;
    while FPhase[2] >= 1 do
    begin
      FPhase[2] := FPhase[2] - 1;
      FNES.Clock;
      if FNES.DmcDmaRequested then
        FNES.CompleteDmcDma(FNESRAM[FNES.DmcDmaAddress]);
    end;
    var PCM: array[0..0] of SmallInt;
    if FNES.PopSamples(PCM) > 0 then
      FNESPCM := PCM[0];
  end;
  if FGB <> nil then
  begin
    FPhase[3] := FPhase[3] + FClocks[3] / 44100.0;
    var Cycles := Trunc(FPhase[3]);
    FPhase[3] := FPhase[3] - Cycles;
    FGB.UpdateSound(Cycles);
    FGB.FlushPCM;
  end;
  var OPLLeft, OPLRight: Double;
  OPLLeft := 0;
  OPLRight := 0;
  for var Chip := 0 to 1 do
    if FYM[Chip] <> nil then
    begin
      var L, R: SmallInt;
      FYM[Chip].Sample(L, R);
      OPLLeft := OPLLeft + L * FChipGains[$12, Chip];
      OPLRight := OPLRight + R * FChipGains[$12, Chip];
    end;
  for var J := 0 to 2 do
    for var K := 0 to 1 do
      if FOPL[J, K] <> nil then
      begin
        var L, R: SmallInt;
        FOPL[J, K].Sample(L, R);
        var ChipID := OPLChipIDs[J];
        var Gain := FChipGains[ChipID, K];
        if (J = 0) and FOPL2Stereo then
        begin
          if K = 0 then
            OPLLeft := OPLLeft + L * Gain * 2
          else
            OPLRight := OPLRight + R * Gain * 2;
        end
        else
        begin
          OPLLeft := OPLLeft + L * Gain;
          OPLRight := OPLRight + R * Gain;
        end;
      end;
  for var Chip := 0 to 1 do
    if FOPL4[Chip] <> nil then
    begin
      // The core produces one stereo sample per 768 master clocks.
      const SamplePeriod = 44100 * OPL4ClocksPerSample;
      Inc(FOPL4Phase[Chip], FOPL4Clocks[Chip]);
      while FOPL4Phase[Chip] >= SamplePeriod do
      begin
        Dec(FOPL4Phase[Chip], SamplePeriod);
        FOPL4[Chip].AdvanceClocks(OPL4ClocksPerSample);
        FOPL4[Chip].Sample(FOPL4Left[Chip], FOPL4Right[Chip]);
      end;
      var Gain := FChipGains[OPL4ChipID, Chip] * 32768;
      OPLLeft := OPLLeft + FOPL4Left[Chip] * Gain;
      OPLRight := OPLRight + FOPL4Right[Chip] * Gain;
    end;
  for var Chip := 0 to 1 do
    for var Kind := Low(TVGMExtraChip) to High(TVGMExtraChip) do
      if FExtraClocks[Kind, Chip] <> 0 then
      begin
        var L, R: SmallInt;
        case Kind of
          vcOPLL:
            FOPLL[Chip].Sample(L, R);
          vcOPN:
            begin
              var FM: Integer;
              FOPN[Chip].SampleParts(FM, L, R);
              L := EnsureRange(FM + Integer(L), -32768, 32767);
              R := EnsureRange(FM + Integer(R), -32768, 32767);
            end;
          vcSCC:
            begin
              Inc(FSCCPhase[Chip], FExtraClocks[Kind, Chip]);
              FSCC[Chip].Advance(FSCCPhase[Chip] div 44100);
              FSCCPhase[Chip] := FSCCPhase[Chip] mod 44100;
              L := FSCC[Chip].Sample(False);
              R := L;
            end;
          vcSAA:
            FSAA[Chip].Sample(L, R);
        end;
        var Gain := FChipGains[ExtraIDs[Kind], Chip];
        OPLLeft := OPLLeft + L * Gain;
        OPLRight := OPLRight + R * Gain;
      end;
  for var Chip := 0 to 1 do
    if FOKI[Chip] <> nil then
    begin
      var Period := 44100 * (165 - Ord(FOKIPin7[Chip]) * 33);
      Inc(FOKIPhase[Chip], FOKIClocks[Chip]);
      while FOKIPhase[Chip] >= Period do
      begin
        Dec(FOKIPhase[Chip], Period);
        FOKILevel[Chip] := FOKI[Chip].ClockOKI;
      end;
      var Level := FOKILevel[Chip] * (FChipGains[OKIChipID, Chip] * 0.25);
      OPLLeft := OPLLeft + Level;
      OPLRight := OPLRight + Level;
    end;
  Left := EnsureRange(Round(FDC[0].Process(FGain * (FPSGFiltered[0] * FChipGains[$00, 0] +
        FFMFiltered[0] * FChipGains[$02, 0] + FNESPCM * FChipGains[$14, 0] +
        FGBPCM[0] * FChipGains[$13, 0] + OPLLeft))), -32768, 32767);
  Right := EnsureRange(Round(FDC[1].Process(FGain * (FPSGFiltered[1] * FChipGains[$00, 0] +
        FFMFiltered[1] * FChipGains[$02, 0] + FNESPCM * FChipGains[$14, 0] +
        FGBPCM[1] * FChipGains[$13, 0] + OPLRight))), -32768, 32767);
end;

function TVGMDecoder.Render(var Samples: array of SmallInt; Frames: Integer): Integer;
begin
  ValidateRender(Length(Samples), Frames, 2);
  if not FReady then
    raise EInvalidOpException.Create('Select a track before rendering');
  Result := 0;
  while Result < Frames do
  begin
    while (FWait = 0) and not FEnded do
      ReadCommand(False);
    if FEnded then
      Break;
    Sample(Samples[Result * 2], Samples[Result * 2 + 1]);
    Inc(Result);
    Dec(FWait);
  end;
end;

function CreateVGM(const Data: TBytes): IAudioSource;
begin
  Result := TVGMDecoder.Create(Data);
end;

end.

