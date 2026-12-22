unit Amiga.Machine;

interface

uses
  System.SysUtils, System.UITypes, HW.M68k, HW.CIA, Amiga.Disk, Amiga.Gayle;

type
  TAmigaModel = (A500, A500Plus, A600, A1200);

  TAudioChannel = packed record
    Address: Cardinal;
    Remaining, Delay: Integer;
    Data: Word;
    Sample: ShortInt;
    LowByte, Manual: Boolean;
  end;

  TAmigaState = packed record
    CPU: TM68kState;
    CIA: array[0..1] of TCIA;
    Reg: array[0..255] of Word;
    Audio: array[0..3] of TAudioChannel;
    Frame: UInt64;
    Credit, EClock, AudioPhase: Integer;
    Copper: Cardinal;
    First, Second: Word;
    Waiting, Half: Boolean;
    BlitWidth, BlitHeight, Column, BlitDelay: Integer;
    PreviousA, PreviousB: Word;
    BlitZero, Carry: Boolean;
    Cylinder: Integer;
    Rotation: Word;
    BitOffset, DiskCount: Byte;
    DiskPhase: Integer;
    Changed, Motor, Armed, Active, Synced: Boolean;
    DiskData: Word;
    MouseX, MouseY, Buttons, Pad: Byte;
    Keys: array[0..255] of Byte;
    Head, Tail: Byte;
    KeyDelay: Integer;
    SpriteStart, SpriteStop: array[0..7] of Word;
    DiskReady, Overlay, ExtendedWindow: Boolean;
  end;

  TAmigaAGA = packed record
    Colors: array[0..255] of Cardinal;
    Sprites: array[0..7, 0..1, 0..3] of Word;
  end;

  {$I Amiga.HLE.Types.inc}
  TAmigaMachine = class
  private
    S: TAmigaState;
    FModel: TAmigaModel;
    FHLE: Boolean;
    K: THLEKernel;
    FGayle: TGayle;
    FAGA: TAmigaAGA;
    FHold: Cardinal;
    FControl: TEC020Control;
    FEC020: PEC020Control;
    FChipMask: Cardinal;
    FBus: TM68kReadWriteCallbacks;
    FPrefetch: TM68kPrefetch;
    FProgramRead: TMemoryReadCallback;
    FFlush: TPrefetchFlushCallback;
    FChip, FSlow, FFast, FRom: TBytes;
    FFastBase: Cardinal;
    FConfigLow: Byte;
    FDisk: TAmigaDisk;
    FRaster, FSuperLine: TArray<TAlphaColor>;
    FSuperStart: Integer;
    FSpriteDMA: Byte;
    FClock, FLines, FX, FY: Integer;
    FCopperDelay, FTrackCells, FCellRate: Integer;
    FPlanes: array[0..7, 0..127] of Word;
    FCount: array[0..7] of Integer;
    FColor: Word;
    procedure HLESchedule;
    procedure HLECall(Vector: Word);
    procedure HorizontalWindow(out Start, Stop: Integer); inline;
    function PlaneCount: Integer; inline;
    function PlaneResolution: Integer; inline;
    function PlayfieldColor(P, Planes: Integer): Cardinal;
    function PointerAt(R: Integer): Cardinal; inline;
    procedure SetPointer(R: Integer; Value: Cardinal); inline;
    function Fetch(R: Integer; Step: Integer = 2): Word;
    function Chip(A: Cardinal): Word; inline;
    procedure PutChip(A: Cardinal; V: Word); inline;
    function PortA: Byte;
    function ReadAutoConfig(A: Cardinal): Word;
    procedure WriteAutoConfig(A: Cardinal; V: Word);
    function ReadCustom(R: Integer): Word;
    procedure WriteCustom(R: Integer; V: Word);
    procedure CopperSlot;
    procedure LineSlot;
    procedure BlitterSlot;
    procedure SelectTrack(KeepAngle: Boolean);
    procedure DiskSlot;
    procedure AudioTick;
    procedure SpriteSlot(N: Integer);
    procedure FinishSuperLine(Offset, Stop: Integer);
    procedure Draw(var Pixels: TArray<TAlphaColor>; Offset: Integer);
    function GetFrame: UInt64;
    function GetRate: Double;
  public
    constructor Create(const ROM: TBytes; SlowKiB, FastKiB: Integer; NTSC: Boolean; Model: TAmigaModel = A500);
    destructor Destroy; override;
    property Gayle: TGayle read FGayle;
    procedure Reset;
    procedure Mount(Disk: TAmigaDisk);
    function ReadBus(A: Cardinal; HighByte, LowByte: Byte): Word;
    procedure WriteBus(A: Cardinal; HighByte, LowByte: Byte; V: Word);
    function IRQ: Byte;
    function ValidFrameSize(Width, Height: Integer): Boolean;
    procedure Joystick(Value: Byte);
    procedure Mouse(DX, DY: Integer; Buttons: Byte);
    procedure Key(Scan: Byte; Pressed: Boolean);
    procedure RunFrame(var Pixels: TArray<TAlphaColor>; out Width, Height: Integer; var Samples: TArray<SmallInt>);
    procedure TransferState(const Field: TAmigaField; Loading: Boolean; Legacy: Boolean = False; LegacyFast: Boolean = False);
    property CPU: TM68kState read S.CPU;
    property FrameNumber: UInt64 read GetFrame;
    property FrameRate: Double read GetRate;
  end;

function AmigaHLEFirmware(Model: TAmigaModel; Legacy: Boolean): TBytes;

implementation

uses
  System.Math, System.ZLib, System.StrUtils, Amiga.BootFiles;

const
  RasterLeft = 92;
  RasterWidth = ( 2 * 227 - RasterLeft) * 2;
  DMA = $96 div 2;
  Enable = $9A div 2;
  Request = $9C div 2;
  Control = $9E div 2;
  DiskByte = $1A div 2;
  // DMA has stopped but the last sample pair has not finished yet.
  AudioDraining = -1;
  DskLen = $24 div 2;
  BplCon = $100 div 2;
  Color = $180 div 2;
  Bank = $106 div 2;
  BplCon4 = $10C div 2;
  FModeReg = $1FC div 2;
  FetchWords: array[0..3] of Integer = (1, 2, 2, 4);

function BusRead(User: Pointer; A: Cardinal; H, L: Byte; Cycle: Cardinal; var Stop: Byte): Cardinal;
begin
  Result := TAmigaMachine(User).ReadBus(A shl 1, H, L);
end;

procedure FlushPrefetch(User: Pointer);
begin
  TAmigaMachine(User).FPrefetch.Flush;
end;

procedure FetchRAM(M: TAmigaMachine; Addr: Cardinal; Sequential: Boolean); inline;
begin
  // Only speculate into contiguous RAM, never through an I/O register.
  var Next := Addr shl 1;
  if (Next < M.FChipMask) and not M.S.Overlay then
    M.FPrefetch.Fetch(Addr, Sequential, M.FChip, Next)
  else if (Next >= $C00000) and (Next + 3 < $C00000 + Cardinal(Length(M.FSlow))) then
    M.FPrefetch.Fetch(Addr, Sequential, M.FSlow, Next - $C00000)
  else if (M.FFastBase <> 0) and (Next >= M.FFastBase) and (Next - M.FFastBase + 3 < Cardinal(Length(M.FFast))) then
    M.FPrefetch.Fetch(Addr, Sequential, M.FFast, Next - M.FFastBase)
  else
    M.FPrefetch.Flush;
end;

function ProgramRead(User: Pointer; Addr: Cardinal; Hi, Lo: Byte; Cycle: Cardinal; var Fault: Byte): Cardinal;
begin
  var M := TAmigaMachine(User);
  var Sequential := M.FPrefetch.Address = Addr;
  if Sequential then
    Result := M.FPrefetch.Head
  else
    Result := M.ReadBus(Addr shl 1, Hi, Lo);
  FetchRAM(M, Addr + 1, Sequential);
end;

procedure BusWrite(User: Pointer; A: Cardinal; H, L: Byte; Cycle: Cardinal; var Stop: Byte; V: Cardinal);
begin
  var M := TAmigaMachine(User);
  // A 68000 JSR fetches the first target word before pushing the return
  // address. Preserve it when the stack write overlaps the destination.
  if (M.S.CPU.InstructionRegister and $FFC0 = $4E80) and (M.FModel <> A1200) and
    (M.S.CPU.ProgramCounter and $FFFFFF = A shl 1) then
    FetchRAM(M, A, False);
  M.WriteBus(A shl 1, H, L, Word(V));
  if M.FPrefetch.Covers(A) then
    M.FPrefetch.AfterWrite(A, M.S.CPU.InstructionRegister, M.ReadBus(A shl 1, 1, 1));
end;

procedure Acknowledge(User: Pointer);
begin
  // IPL is level sensitive. Only software clearing INTREQ releases a source.
  Clown68000Interrupt(TAmigaMachine(User).S.CPU, TAmigaMachine(User).IRQ);
end;

function BigWord(const Data: TBytes; A: Cardinal): Word; inline;
begin
  Result := (Word(Data[A]) shl 8) or Data[A + 1];
end;

{$I Amiga.HLE.inc}

constructor TAmigaMachine.Create(const ROM: TBytes; SlowKiB, FastKiB: Integer; NTSC: Boolean; Model: TAmigaModel);
begin
  inherited Create;
  // Combined AROS images contain two independently checksummed ROMs.
  var AROS := (Length(ROM) = $100000) and CompareMem(@ROM[24], PAnsiChar(AnsiString('AROS EXT')), 8) and
    CompareMem(@ROM[$80018], PAnsiChar(AnsiString('AROS ROM')), 8);
  FHLE := (Length(ROM) = $80000) and (BigWord(ROM, 8) = $524D) and (BigWord(ROM, 10) = $484C) and
    (BigWord(ROM, 4) = $F8) and (BigWord(ROM, 6) = $100);
  if not FHLE then
  begin
    if not AROS and (Length(ROM) <> $40000) and (Length(ROM) <> $80000) then
      raise EArgumentException.Create('Select a 256/512 KiB Kickstart or 1 MiB AROS ROM.');
    var Main := IfThen(AROS, $80000, 0);
    var PC := (Cardinal(BigWord(ROM, Main + 4)) shl 16) or BigWord(ROM, Main + 6);
    if (PC < $1000000 - Cardinal(Length(ROM) - Main)) or (PC > $FFFFFE) or Odd(PC) then
      raise EArgumentException.Create('Invalid Kickstart reset vector.');
    for var Bank := 0 to Ord(AROS) do
    begin
      var Sum := UInt64(0);
      for var I := 0 to (Length(ROM) - Main) div 4 - 1 do
      begin
        var Addr := Bank * $80000 + I * 4;
        Sum := Sum + (Cardinal(BigWord(ROM, Addr)) shl 16) + BigWord(ROM, Addr + 2);
        Sum := (Sum and $FFFFFFFF) + (Sum shr 32);
      end;
      if Sum <> $FFFFFFFF then
        raise EArgumentException.Create('Invalid Kickstart checksum.');
    end;
  end;
  if not (FHLE or AROS) then
  begin
    var Version := BigWord(ROM, 12);
    // Kickstart 3.x for A1200/A4000 has the same size as the A500 variants.
    // Reject known 020+ builds even when their reset vectors look plausible.
    var Revision := BigWord(ROM, 14);
    if Model = A1200 then
    begin
      var ID := crc32(0, @ROM[0], Length(ROM));
      if (Length(ROM) <> $80000) or ((ID <> $6C9B07D2) and (ID <> $1483A091)) then
        raise EArgumentException.Create('Select A1200 Kickstart 3.0 (39.106) or 3.1 (40.068).');
    end
    else if ((Version = 39) and (Revision = 106)) or
      ((Version = 40) and ((Revision = 68) or (Revision = 70))) then
      raise EArgumentException.Create('This Kickstart requires a newer Amiga model.');
    // An A600 ROM switcher can mirror the 256 KiB 1.3 ROM in both banks.
    var FloppyROM := (Model = A600) and (Length(ROM) = $40000) and (Version = 34) and (Revision = 5);
    if (Model <> A500) and not FloppyROM and ((Length(ROM) <> $80000) or (Version < 37)) then
      raise EArgumentException.Create('ECS requires a 512 KiB Kickstart 2.04 or later.');
  end;
  if Model = A1200 then
    FEC020 := @FControl;
  FModel := Model;
  if FModel in [A600, A1200] then
    FGayle := TGayle.Create(FModel = A1200);
  FRom := ROM;
  FClock := IfThen(NTSC, 3579545, 3546895);
  FLines := IfThen(NTSC, 262, 312);
  if FModel <> A500 then
    SlowKiB := 0;
  SetLength(FChip, IfThen(FModel = A1200, $200000, IfThen(FModel = A500, $80000, $100000)));
  FChipMask := Length(FChip) - 2;
  SetLength(FSlow, SlowKiB * 1024);
  SetLength(FFast, FastKiB * 1024);
  if FModel <> A1200 then
  begin
    FProgramRead := ProgramRead;
    FFlush := FlushPrefetch;
  end;
  FBus.UserData := Self;
  FBus.ReadCallback := BusRead;
  FBus.WriteCallback := BusWrite;
  FBus.InterruptAcknowledgeCallback := Acknowledge;
  Reset;
end;

destructor TAmigaMachine.Destroy;
begin
  FGayle.Free;
  inherited;
end;

procedure TAmigaMachine.Reset;
begin
  if FGayle <> nil then
    FGayle.Reset;
  S := Default(TAmigaState);
  if FHLE then
    FillChar(K, SizeOf(K), 0);
  FFastBase := 0;
  FConfigLow := 0;
  FPrefetch.Flush;
  FControl := Default(TEC020Control);
  FAGA := Default(TAmigaAGA);
  if FModel = A1200 then
  begin
    S.Reg[Bank] := $C00;
    S.Reg[BplCon4] := $11;
  end;
  S.CIA[0].Reset;
  S.CIA[1].Reset;
  SelectTrack(False);
  S.Reg[$15] := $8000; // VPOSW, long field
  S.Reg[$7E div 2] := $4489;
  S.Changed := True;
  S.Overlay := True;
  S.BlitZero := True;
  Clown68000Reset(S.CPU, FBus);
end;

function TAmigaMachine.GetRate: Double;
begin
  Result := FClock / (FLines * 227);
end;

function TAmigaMachine.GetFrame: UInt64;
begin
  Result := S.Frame;
end;

procedure TAmigaMachine.Mount(Disk: TAmigaDisk);
begin
  // Decode before replacing the disk. If the track is malformed the
  // caller can discard the candidate without invalidating the old drive.
  if Disk <> nil then
    Disk.TrackBits(S.Cylinder * 2 + Ord(S.CIA[1].Pins(1) and 4 = 0));
  FDisk := Disk;
  S.BitOffset := 0;
  SelectTrack(False);
  S.Changed := True;
  S.DiskCount := 0;
  S.Active := False;
  S.Armed := False;
end;

procedure TAmigaMachine.TransferState(const Field: TAmigaField; Loading, Legacy, LegacyFast: Boolean);
begin
  Field(S, SizeOf(S));
  if FHLE then
  begin
    Field(K, SizeOf(K));
    if Loading and ((Cardinal(K.Current) > High(K.Tasks)) or (Cardinal(K.Depth) > Cardinal(Length(K.Scripts))) or
      (Cardinal(K.BlockCount) > Cardinal(Length(K.Blocks)))) then
      raise EArgumentException.Create('Invalid HLE state.');
    if Loading then
    begin
      var EndAddress := Cardinal($8000);
      for var I := 0 to K.BlockCount - 1 do
      begin
        var B := K.Blocks[I];
        if (B.Address < EndAddress) or (B.Size = 0) or (B.Size > $400000) or
          (B.Address > $C80000) or ((B.Address or B.Size) and 7 <> 0) then
          raise EArgumentException.Create('Invalid HLE allocation.');
        EndAddress := B.Address + B.Size;
      end;
      for var Task in K.Tasks do
        if Task.Active and ((Task.Address < $400) or (Task.Address > Cardinal(Length(FChip) - 92))) then
          raise EArgumentException.Create('Invalid HLE task.');
    end;
  end;
  if FModel <> A1200 then
    if Loading and Legacy then
      FPrefetch.Flush
    else
      Field(FPrefetch, SizeOf(FPrefetch));
  if FModel = A1200 then
  begin
    Field(FControl, SizeOf(FControl));
    Field(FAGA, SizeOf(FAGA));
  end;
  if FGayle <> nil then
    FGayle.Transfer(Field, Loading);
  if FDisk <> nil then
    FDisk.TransferTrack(Field, Loading);
  Field(FChip[0], Length(FChip));
  if Length(FSlow) > 0 then
    Field(FSlow[0], Length(FSlow));
  if Length(FFast) > 0 then
  begin
    Field(FFast[0], Length(FFast));
    if Loading and LegacyFast then
    begin
      FFastBase := $200000;
      FConfigLow := 0;
    end
    else
    begin
      Field(FFastBase, SizeOf(FFastBase));
      Field(FConfigLow, SizeOf(FConfigLow));
    end;
    if Loading and ((FConfigLow > 15) or ((FFastBase <> 0) and (FFastBase <> High(Cardinal)) and
      ((FFastBase < $200000) or (FFastBase > $A00000 - Cardinal(Length(FFast))) or (FFastBase and $FFFF <> 0)))) then
      raise EArgumentException.Create('Invalid Amiga state.');
  end;
  if Loading and ((Cardinal(S.Cylinder) >= MaxDriveTracks div 2) or (S.BitOffset >= 16) or (S.DiskCount >= 16) or
    (Cardinal(S.AudioPhase) >= Cardinal(FClock)) or (Cardinal(S.Credit + 1024) > 1031) or
    (Cardinal(S.EClock) >= 5) or (Cardinal(S.DiskPhase) >= Cardinal(FClock)) or
    (Cardinal(S.BlitWidth) > 2048) or (Cardinal(S.BlitHeight) > 32768)) then
    raise EArgumentException.Create('Invalid Amiga state.');
  if Loading then
    SelectTrack(False);
end;

function TAmigaMachine.Chip(A: Cardinal): Word;
begin
  Result := BigWord(FChip, A and FChipMask);
end;

procedure TAmigaMachine.PutChip(A: Cardinal; V: Word);
begin
  A := A and FChipMask;
  FChip[A] := V shr 8;
  FChip[A + 1] := Byte(V);
end;

function TAmigaMachine.PointerAt(R: Integer): Cardinal;
begin
  Result := ((Cardinal(S.Reg[R div 2]) shl 16) or S.Reg[R div 2 + 1]) and FChipMask;
end;

procedure TAmigaMachine.SetPointer(R: Integer; Value: Cardinal);
begin
  S.Reg[R div 2] := (Value and FChipMask) shr 16;
  S.Reg[R div 2 + 1] := Word(Value) and $FFFE;
end;

function TAmigaMachine.Fetch(R: Integer; Step: Integer): Word;
begin
  var A := PointerAt(R);
  Result := Chip(A);
  SetPointer(R, Cardinal(Integer(A) + Step));
end;

procedure TAmigaMachine.Joystick(Value: Byte);
begin
  S.Pad := Value;
end;

procedure TAmigaMachine.Mouse(DX, DY: Integer; Buttons: Byte);
begin
  S.MouseX := Byte(S.MouseX + DX);
  S.MouseY := Byte(S.MouseY + DY);
  S.Buttons := Buttons;
end;

procedure TAmigaMachine.Key(Scan: Byte; Pressed: Boolean);
begin
  if K.Running and ((K.Window <> 0) or (K.Handlers[0] <> 0)) then
  begin
    K.Key := Scan or (Ord(not Pressed) shl 7);
    HLECall($FFFA);
  end;
  if Byte(S.Tail + 1) = S.Head then
    Exit;
  S.Keys[S.Tail] := Byte(not ((Scan shl 1) or Ord(not Pressed)));
  S.Tail := Byte(S.Tail + 1);
end;

function TAmigaMachine.PortA: Byte;
begin
  Result := S.CIA[0].Pins(0) and not ((S.Pad and $80) or ((S.Buttons and 1) shl 6));
  if S.CIA[1].Pins(1) and 8 <> 0 then
    Exit;
  if S.Cylinder = 0 then
    Result := Result and $EF;
  if S.Changed or (FDisk = nil) then
    Result := Result and $FB;
  if (FDisk = nil) or FDisk.WriteProtected then
    Result := Result and $F7;
  if S.Motor and (FDisk <> nil) then
    Result := Result and $DF;
end;

// Zorro II ExpansionRom. D15..12 carry successive nibbles, inverted except for er_Type.
function TAmigaMachine.ReadAutoConfig(A: Cardinal): Word;
begin
  var Value: Byte := 0;
  case A and $FFFC of
    0:
      Value := $E6 + Ord(Length(FFast) = $400000); // add to free memory, 2 or 4 MiB
      4:
      Value := 1;
    8:
      Value := $80; // 8 MiB expansion space
      $10:
      Value := $52; // synthetic RM board
      $14:
      Value := $4D;
  end;
  if A and $FFFC <> 0 then
    Value := not Value;
  if A and 2 <> 0 then
    Value := Byte(Value shl 4);
  Result := (Word(Value and $F0) shl 8) or $FFF;
end;

procedure TAmigaMachine.WriteAutoConfig(A: Cardinal; V: Word);
begin
  case A and $FFFE of
    $4A:
      FConfigLow := V shr 12;
    $48:
      begin
        var Base := Cardinal((V shr 8) and $F0 or FConfigLow) shl 16;
        if (Base >= $200000) and (Base <= $A00000 - Cardinal(Length(FFast))) then
          FFastBase := Base
        else
          FFastBase := High(Cardinal);
      end;
    $4C:
      FFastBase := High(Cardinal); // shut up until reset
  end;
end;

function TAmigaMachine.ReadBus(A: Cardinal; HighByte, LowByte: Byte): Word;
begin
  Result := $FFFF;
  if (A >= $F80000) or ((A < $200000) and S.Overlay) then
    Exit(BigWord(FRom, (Length(FRom) - 1) and (A or $80000)));
  if (Length(FRom) = $100000) and (A and $F80000 = $E00000) then
    Exit(BigWord(FRom, A and $7FFFF));
  if A < $200000 then
    Exit(Chip(A));
  if (FFastBase <> 0) and (A >= FFastBase) and (A - FFastBase < Cardinal(Length(FFast))) then
    Exit(BigWord(FFast, A - FFastBase));
  if (A and $FF0000 = $E80000) and (FFastBase = 0) and (Length(FFast) > 0) then
    Exit(ReadAutoConfig(A));
  if (A >= $C00000) and (A < $C00000 + Cardinal(Length(FSlow))) then
    Exit(BigWord(FSlow, A - $C00000));
  if (FGayle <> nil) and ((A and $FF0000 = $DA0000) or (A and $FF0000 = $DE0000)) then
    Exit(FGayle.Read(A));
  if (FModel in [A600, A1200]) and (A and $FFE000 = $BFE000) then
    S.Overlay := False;
  // Gary decodes the active-low CIA selects on A12/A13 throughout
  // $A00000..$BFFFFF. Gayle narrows them to two pages in bank $BF.
  if A and $E00000 = $A00000 then
  begin
    if (LowByte <> 0) and ((A and $FFF000 = $BFE000) or ((FGayle = nil) and (A and $1000 = 0))) then
      Result := $FF00 or S.CIA[0].Read8520((A shr 8) and 15, PortA, S.CIA[0].Pins(1));
    if (HighByte <> 0) and ((A and $FFF000 = $BFD000) or ((FGayle = nil) and (A and $2000 = 0))) then
      Result := (Result and $FF) or (Word(S.CIA[1].Read8520((A shr 8) and 15, S.CIA[1].Pins(0), S.CIA[1].Pins(1))) shl 8);
    Exit;
  end;
  if ((A >= $C00000) and (A < $D80000)) or ((A >= $DE0000) and (A < $E00000)) then
    Exit(ReadCustom(A and $1FE));
end;

procedure TAmigaMachine.WriteBus(A: Cardinal; HighByte, LowByte: Byte; V: Word);

  procedure Store(var Data: TBytes; P: Cardinal);
  begin
    if HighByte <> 0 then
      Data[P] := V shr 8;
    if LowByte <> 0 then
      Data[P + 1] := Byte(V);
  end;

begin
  if FHLE and (A = HleROM) and (HighByte <> 0) and (LowByte <> 0) then
  begin
    // Writes from RAM probing the ROM address are not HLE service calls.
    var PC := S.CPU.ProgramCounter and $FFFFFF;
    if (PC >= HleROM + 8) and (BigWord(FRom, PC - HleROM - 8) = $33FC) and
      (BigWord(FRom, PC - HleROM - 6) = V) then
      HLECall(V);
  end
  else if A < $200000 then
  begin
    if not S.Overlay then
      Store(FChip, A and FChipMask);
  end
  else if (FFastBase <> 0) and (A >= FFastBase) and (A - FFastBase < Cardinal(Length(FFast))) then
    Store(FFast, A - FFastBase)
  else if (A and $FF0000 = $E80000) and (HighByte <> 0) and (FFastBase = 0) and (Length(FFast) > 0) then
    WriteAutoConfig(A, V)
  else if (A >= $C00000) and (A < $C00000 + Cardinal(Length(FSlow))) then
    Store(FSlow, A - $C00000)
  else if (FGayle <> nil) and ((A and $FF0000 = $DA0000) or (A and $FF0000 = $DE0000)) then
    FGayle.Write(A, V)
  else if A and $E00000 = $A00000 then
  begin
    if (LowByte <> 0) and ((A and $FFF000 = $BFE000) or ((FGayle = nil) and (A and $1000 = 0))) then
    begin
      S.CIA[0].Write8520((A shr 8) and 15, Byte(V));
      S.Overlay := not (FModel in [A600, A1200]) and (S.CIA[0].Pins(0) and 1 <> 0);
    end;
    if (HighByte <> 0) and ((A and $FFF000 = $BFD000) or ((FGayle = nil) and (A and $2000 = 0))) then
    begin
      var Old := S.CIA[1].Pins(1);
      S.CIA[1].Write8520((A shr 8) and 15, V shr 8);
      var Pins := S.CIA[1].Pins(1);
      if (Pins and 8 = 0) and (Old and 8 <> 0) then
        // /MTR can be released in the same CIAB write that asserts /SEL0.
        S.Motor := Old and Pins and $80 = 0;
      // The drive samples /STEP on release. Select and direction must
      // already be stable during the low phase of the pulse.
      if (Old and 9 = 0) and (Pins and 1 <> 0) then
      begin
        S.Cylinder := EnsureRange(S.Cylinder + 1 - (Old and 2), 0, MaxDriveTracks div 2 - 1);
        S.Changed := FDisk = nil;
      end;
      if (Old xor Pins) and 5 <> 0 then
        SelectTrack(True);
    end;
  end
  else if ((A >= $C00000) and (A < $D80000)) or ((A >= $DE0000) and (A < $E00000)) then
    WriteCustom(A and $1FE, V);
end;

function TAmigaMachine.IRQ: Byte;
begin
  if S.CIA[0].IRQ or ((FGayle <> nil) and FGayle.IRQ) then
    S.Reg[Request] := S.Reg[Request] or 8;
  if S.CIA[1].IRQ then
    S.Reg[Request] := S.Reg[Request] or $2000;
  if S.Reg[Enable] and $4000 = 0 then
    Exit(0);
  var Pending := S.Reg[Enable] and S.Reg[Request];
  // The undocumented INTREQ bit 14 shares level 6 with EXTER.
  // INTENA bit 14 still gates every level.
  if Pending and $6000 <> 0 then
    Exit(6);
  if Pending and $1800 <> 0 then
    Exit(5);
  if Pending and $780 <> 0 then
    Exit(4);
  if Pending and $70 <> 0 then
    Exit(3);
  if Pending and 8 <> 0 then
    Exit(2);
  Result := Ord(Pending and 7 <> 0);
end;

function TAmigaMachine.ReadCustom(R: Integer): Word;
begin
  case R of
    $02:
      Result := S.Reg[DMA] or (Ord(S.BlitZero) shl 13) or (Ord(S.BlitHeight > 0) shl 14);
    $04:
      Result := (S.Reg[$15] and $8000) or IfThen(FModel = A1200, $2300, Ord(FModel <> A500) shl 13) or (Ord(FLines = 262) shl 12) or (FY shr 8);
    $06:
      Result := Word((FY shl 8) or FX);
    $08:
      Result := S.DiskData;
    $0A:
      Result := (Word(S.MouseY) shl 8) or S.MouseX;
    $0C:
      begin
        var H := (S.Pad shr 2) and 3;
        var V := (S.Pad and 3) xor H;
        Result := (S.Reg[$36 div 2] and $FCFC) or ((H and 1) shl 9) or (H and 2) or ((V and 1) shl 8) or (V shr 1);
      end;
    $10:
      Result := S.Reg[Control];
    $16:
      Result := $FFFF and not ((S.Buttons and 2) shl 9);
    $18:
      Result := $3000;
    $7C:
      Result := IfThen(FModel = A1200, $00F8, IfThen(FModel = A500, $FFFF, $00FC));
    $1A:
      begin
        Result := (S.Reg[DiskByte] and $FF) or (Ord(S.DiskReady) shl 15) or
          (Ord(S.Active and (S.Reg[DMA] and $210 = $210)) shl 14) or
          ((S.Reg[DskLen] and $4000) shr 1) or (Ord(S.DiskData = S.Reg[$3F]) shl 12);
        S.DiskReady := False;
      end;
    $1C:
      Result := S.Reg[Enable];
    $1E:
      Result := S.Reg[Request];
    $88, $8A:
      begin
        WriteCustom(R, 0);
        Result := 0;
      end;
  else
    Result := $FFFF;
  end;
end;

procedure TAmigaMachine.WriteCustom(R: Integer; V: Word);
begin
  var Index := R div 2;
  var Old := S.Reg[Index];
  case R of
    $36:
      begin
        // JOYTEST loads bits 7..2 of all four counters, preserving quadrature inputs.
        S.MouseX := (S.MouseX and 3) or (V and $FC);
        S.MouseY := (S.MouseY and 3) or ((V shr 8) and $FC);
      end;
    $96, $9A, $9C, $9E:
      begin
        if V and $8000 <> 0 then
          V := Old or (V and $7FFF)
        else
          V := Old and not V;
        if R = $96 then
        begin
          V := V and $7FF;
          for var N := 0 to 3 do
          begin
            var Mask := $200 or (1 shl N);
            if (Old and Mask <> Mask) and (V and Mask = Mask) then
              S.Audio[N] := Default(TAudioChannel)
            else if (Old and Mask = Mask) and (V and Mask <> Mask) and
              (S.Audio[N].LowByte or (S.Audio[N].Delay <> 0) or (S.Audio[N].Address <> 0)) then
              S.Audio[N].Remaining := AudioDraining;
          end;
        end;
      end;
    $24:
      begin
        S.Active := S.Armed and (V and $8000 <> 0);
        S.Armed := V and $8000 <> 0;
        S.Synced := (S.Reg[Control] and $400 = 0) or (V and $4000 <> 0);
        if S.Active and S.Synced and (V and $3FFF = 0) then
        begin
          S.Active := False;
          S.Reg[Request] := S.Reg[Request] or 2;
        end;
      end;
    $180..$1BE:
      if FModel = A1200 then
      begin
        var Entry := ((S.Reg[Bank] shr 13) shl 5) or (Index - Color);
        var RGB := Cardinal(((V and $F00) shl 8) or ((V and $F0) shl 4) or (V and 15));
        if S.Reg[Bank] and $200 = 0 then
          FAGA.Colors[Entry] := RGB * 17
        else
          FAGA.Colors[Entry] := (FAGA.Colors[Entry] and $F0F0F0) or RGB;
      end;
    $1E4:
      S.ExtendedWindow := FModel <> A500;
    $8E, $90:
      S.ExtendedWindow := False;
    $5A:
      if FModel <> A500 then
        S.Reg[$20] := (S.Reg[$20] and $FF00) or (V and $FF);
    $58, $5E:
      begin
        if R = $58 then
        begin
          S.BlitWidth := ((V - 1) and 63) + 1;
          S.BlitHeight := (((V shr 6) - 1) and 1023) + 1;
        end
        else if FModel <> A500 then
        begin
          S.BlitWidth := ((V - 1) and $7FF) + 1;
          S.BlitHeight := ((S.Reg[$2E] - 1) and $7FFF) + 1;
        end
        else
          Exit;
        S.Column := 0;
        S.BlitDelay := 0;
        S.PreviousA := 0;
        S.PreviousB := 0;
        S.BlitZero := True;
        S.Carry := S.Reg[$21] and 4 <> 0;
      end;
    $88, $8A:
      begin
        S.Copper := PointerAt($80 + (R - $88) * 2);
        S.Waiting := False;
        S.Half := False;
        // A COPJMP strobe restarts the Copper through two idle fetches.
        FCopperDelay := 2;
      end;
    $AA, $BA, $CA, $DA:
      begin
        var N := (R - $AA) div 16;
        if S.Audio[N].Remaining = AudioDraining then
          S.Audio[N].Remaining := 0;
        S.Audio[N].Data := V;
        S.Audio[N].Manual := True;
        S.Audio[N].LowByte := False;
      end;
  end;
  S.Reg[Index] := V;
end;

procedure TAmigaMachine.CopperSlot;

  function Reached: Boolean;
  begin
    var Mask := (S.Second and $7FFE) or $8000;
    Result := ((((FY shl 8) or FX) and Mask) >= (S.First and Mask)) and
      ((S.Second and $8000 <> 0) or (S.BlitHeight = 0));
  end;

begin
  if FCopperDelay > 0 then
  begin
    Dec(FCopperDelay);
    Exit;
  end;
  if S.Waiting then
  begin
    // A blocked MOVE leaves the Copper idle until COPJMP or vertical reset.
    if Odd(S.First) then
      S.Waiting := not Reached;
    Exit;
  end;
  var V := Chip(S.Copper);
  S.Copper := (S.Copper + 2) and FChipMask;
  S.Half := not S.Half;
  if S.Half then
  begin
    S.First := V;
    Exit;
  end;
  S.Second := V;
  if not Odd(S.First) then
  begin
    var R := S.First and $1FE;
    if (R < $80) and ((S.Reg[$17] and 2 = 0) or ((FModel = A500) and (R < $40))) then
      S.Waiting := True
    else
      WriteCustom(R, V);
  end
  else if not Odd(V) then
    S.Waiting := not Reached
  else if Reached then
    S.Copper := (S.Copper + 4) and FChipMask;
end;

function Minterm(Con, A, B, C: Word): Word;
begin
  Result := 0;
  for var I := 0 to 7 do
    if Con and (1 shl I) <> 0 then
    begin
      var Bits := IfThen(I and 4 <> 0, A, not A);
      Bits := Bits and IfThen(I and 2 <> 0, B, not B);
      Result := Result or Word(Bits and IfThen(Odd(I), C, not C));
    end;
end;

// In line mode BLTAPT holds the signed error, BLTAMOD and BLTBMOD
// are the increments for a diagonal and an axial step respectively.
procedure TAmigaMachine.LineSlot;
begin
  var Con := S.Reg[$20];
  var Flags := S.Reg[$21];
  var Shift := Integer(Con shr 12);
  var A := Word(S.Reg[$3A] shr Shift);
  if (Flags and 2 <> 0) and (S.Column <> 0) then
    A := 0;
  var Texture := (S.Reg[$39] shr (Flags shr 12)) and 1;
  if Con and $200 <> 0 then
  begin
    S.Reg[$38] := Chip(PointerAt($48));
    var D := Minterm(Con, A, Word(-Integer(Texture)), S.Reg[$38]);
    PutChip(PointerAt($54), D);
    S.BlitZero := S.BlitZero and (D = 0);
  end;

  var Diagonal := Flags and $40 = 0;
  var Major := IfThen(Flags and 4 = 0, 1, -1);
  var Minor := IfThen(Diagonal, IfThen(Flags and 8 = 0, 1, -1), 0);
  var Horizontal := Flags and $10 <> 0;
  Inc(Shift, IfThen(Horizontal, Major, Minor));
  var DY := IfThen(Horizontal, Minor, Major);
  S.Column := Ord(DY = 0);
  var Delta := DY * SmallInt(S.Reg[$30] and $FFFE);
  if Shift < 0 then
    Dec(Delta, 2);
  if Shift > 15 then
    Inc(Delta, 2);
  SetPointer($48, Cardinal(Integer(PointerAt($48)) + Delta));
  SetPointer($54, Cardinal(Integer(PointerAt($54)) + Delta));
  if Con and $800 <> 0 then
    S.Reg[$29] := Word(S.Reg[$29] + (S.Reg[IfThen(Diagonal, $32, $31)] and $FFFE));
  S.Reg[$20] := (Con and $FFF) or ((Shift and 15) shl 12);
  S.Reg[$21] := Word((Flags + $1000) and $FFBF) or ((S.Reg[$29] and $8000) shr 9);
  S.BlitDelay := 3;
  Dec(S.BlitHeight);
  if S.BlitHeight = 0 then
    S.Reg[Request] := S.Reg[Request] or $40;
end;

procedure TAmigaMachine.BlitterSlot;
const
  Ptr: array[0..3] of Integer = ($50, $4C, $48, $54);
  Modulo: array[0..3] of Integer = ($64, $62, $60, $66);
  Data: array[0..2] of Integer = ($74, $72, $70);
begin
  var Con := S.Reg[$20];
  var Flags := S.Reg[$21];
  var Step := IfThen(Flags and 2 = 0, 2, -2);
  if S.BlitDelay > 0 then
  begin
    Dec(S.BlitDelay);
    Exit;
  end;
  if Odd(Flags) then
  begin
    LineSlot;
    Exit;
  end;
  for var I := 0 to 2 do
    if Con and ($800 shr I) <> 0 then
    begin
      S.Reg[Data[I] div 2] := Fetch(Ptr[I], Step);
      Inc(S.BlitDelay);
    end;
  var A := S.Reg[$3A];
  var B := S.Reg[$39];
  var C := S.Reg[$38];
  if S.Column = 0 then
    A := A and S.Reg[$22];
  if S.Column = S.BlitWidth - 1 then
    A := A and S.Reg[$23];
  var RawA := A;
  var RawB := B;
  if Step > 0 then
  begin
    A := Word(((Cardinal(S.PreviousA) shl 16) or A) shr (Con shr 12));
    B := Word(((Cardinal(S.PreviousB) shl 16) or B) shr (Flags shr 12));
  end
  else
  begin
    A := Word(((Cardinal(A) shl 16) or S.PreviousA) shr (16 - (Con shr 12)));
    B := Word(((Cardinal(B) shl 16) or S.PreviousB) shr (16 - (Flags shr 12)));
  end;
  S.PreviousA := RawA;
  S.PreviousB := RawB;
  var D := Minterm(Con, A, B, C);
  if Flags and $18 <> 0 then
    for var I := 0 to 15 do
    begin
      var Mask := Word(1 shl I);
      var Toggle := D and Mask <> 0;
      if S.Carry then
        if Flags and 8 <> 0 then
          D := D or Mask
        else
          D := D xor Mask;
      S.Carry := S.Carry xor Toggle;
    end;
  S.BlitZero := S.BlitZero and (D = 0);
  if Con and $100 <> 0 then
  begin
    PutChip(PointerAt($54), D);
    SetPointer($54, Cardinal(Integer(PointerAt($54)) + Step));
  end;
  Inc(S.Column);
  if S.Column < S.BlitWidth then
    Exit;
  S.Column := 0;
  S.Carry := Flags and 4 <> 0;
  for var I := 0 to 3 do
    if Con and ($800 shr I) <> 0 then
      SetPointer(Ptr[I], Cardinal(Integer(PointerAt(Ptr[I])) + Step div 2 * SmallInt(S.Reg[Modulo[I] div 2])));
  Dec(S.BlitHeight);
  if S.BlitHeight = 0 then
    S.Reg[Request] := S.Reg[Request] or $40;
end;

// Preserve the head's angular position across a side change or step.
// At 300 rpm even long tracks have one index pulse every 200 ms.
procedure TAmigaMachine.SelectTrack(KeepAngle: Boolean);
begin
  var Cells := TrackWords * 16;
  if FDisk <> nil then
    Cells := FDisk.TrackBits(S.Cylinder * 2 + Ord(S.CIA[1].Pins(1) and 4 = 0));
  if KeepAngle and (Cells <> FTrackCells) then
  begin
    var Pos := (Int64(S.Rotation) * 16 + S.BitOffset) * Cells div FTrackCells;
    S.Rotation := Pos shr 4;
    S.BitOffset := Pos and 15;
  end;
  FTrackCells := Cells;
  FCellRate := Cells * 5;
  if FDisk <> nil then
    FCellRate := FDisk.CellRate(S.Rotation * 16 + S.BitOffset, Cells);
end;

procedure TAmigaMachine.DiskSlot;
begin
  var Pins := S.CIA[1].Pins(1);
  if not S.Motor or (FDisk = nil) then
    Exit;
  var Track := S.Cylinder * 2 + Ord(Pins and 4 = 0);
  var Bits := FTrackCells;
  var Position := (Integer(S.Rotation) * 16 + S.BitOffset) mod Bits;
  if Pins and 8 = 0 then
  begin
    // The DSKBYTR latch, WORDSYNC comparator and DMA all sample the same
    // shift register. A match can fall between any two byte boundaries.
    S.DiskData := Word(S.DiskData shl 1) or FDisk.ReadCell(Track, Position, Cardinal(S.Frame));
    S.DiskCount := (S.DiskCount + 1) and 15;
    if S.DiskCount and 7 = 0 then
    begin
      S.Reg[DiskByte] := Byte(S.DiskData);
      S.DiskReady := True;
    end;
    var Writing := S.Active and (S.Reg[DskLen] and $4000 <> 0);
    var Match := not Writing and (S.DiskData = S.Reg[$3F]);
    if Match then
      S.Reg[Request] := S.Reg[Request] or $1000;
    // WORDSYNC realigns the next word. An off-boundary match does not
    // complete a DMA word, even if a previous match already armed reads.
    if S.Active and (S.Reg[DMA] and $210 = $210) then
    begin
      if S.Synced and (S.DiskCount = 0) then
      begin
        if Writing then
          FDisk.WriteWord(Track, ((Position + Bits - 15) mod Bits) shr 4, Chip(PointerAt($20)))
        else
          PutChip(PointerAt($20), S.DiskData);
        SetPointer($20, PointerAt($20) + 2);
        Dec(S.Reg[DskLen]);
      end
      else if Match then
        S.Synced := True;
      if S.Synced and (S.Reg[DskLen] and $3FFF = 0) then
      begin
        S.Active := False;
        S.Reg[Request] := S.Reg[Request] or 2;
      end;
    end;
    if Match and (S.Reg[Control] and $400 <> 0) then
      S.DiskCount := 0;
  end;
  Inc(Position);
  if Position >= Bits then
  begin
    Dec(Position, Bits);
    if Pins and 8 = 0 then
      S.CIA[1].Flag;
  end;
  FCellRate := FDisk.CellRate(Position, Bits);
  S.Rotation := Position shr 4;
  S.BitOffset := Position and 15;
end;

procedure TAmigaMachine.AudioTick;
begin
  for var N := 0 to 3 do
  begin
    var Channel: ^TAudioChannel := @S.Audio[N];
    var Mask := $200 or (1 shl N);
    var Auto := S.Reg[DMA] and Mask = Mask;
    if Channel.Remaining = AudioDraining then
    begin
      // Paula still clocks out the data register after DMACON is cleared.
      // AUDx is requested at the next word boundary, with no DMA fetch.
      if Channel.Delay > 0 then
        Dec(Channel.Delay)
      else if Channel.LowByte then
      begin
        Channel.Sample := ShortInt(Channel.Data);
        Channel.LowByte := False;
        Channel.Delay := (Integer(S.Reg[$53 + 8 * N]) - 1) and $FFFF;
      end
      else
      begin
        Channel^ := Default(TAudioChannel);
        S.Reg[Request] := S.Reg[Request] or ($80 shl N);
      end;
      Continue;
    end;
    if not Auto and not Channel.Manual then
    begin
      Channel.Sample := 0;
      Continue;
    end;
    if Channel.Delay > 0 then
    begin
      Dec(Channel.Delay);
      Continue;
    end;
    var Base := $50 + 8 * N;
    Channel.Delay := ((Integer(S.Reg[Base + 3]) - 1) and $FFFF);
    if not Channel.LowByte then
    begin
      if Auto then
      begin
        if Channel.Remaining = 0 then
        begin
          Channel.Address := PointerAt(Base * 2);
          Channel.Remaining := ((Integer(S.Reg[Base + 2]) - 1) and $FFFF) + 1;
          S.Reg[Request] := S.Reg[Request] or ($80 shl N);
        end;
        Channel.Data := Chip(Channel.Address);
        Channel.Address := (Channel.Address + 2) and FChipMask;
        Dec(Channel.Remaining);
      end;
      Channel.Sample := ShortInt(Channel.Data shr 8);
    end
    else
    begin
      Channel.Sample := ShortInt(Channel.Data);
      Channel.Manual := False;
      if not Auto then
        S.Reg[Request] := S.Reg[Request] or ($80 shl N);
    end;
    Channel.LowByte := not Channel.LowByte;
  end;
end;

procedure TAmigaMachine.SpriteSlot(N: Integer);
begin
  var R := $120 + 4 * N;
  var Base := $A0 + 4 * N;
  var Words := 1;
  if FModel = A1200 then
    Words := FetchWords[(S.Reg[FModeReg] shr 2) and 3];
  // VSTOP=0 terminates a list. Ignore it during vertical blanking so
  // a pointer supplied by the Copper is not consumed twice.
  var First := IfThen(FLines = 312, 25, 20);
  if FY < First then
    Exit;
  // VSTART is a comparator, not a range. A late control word cannot
  // retroactively start DMA on a line that has already passed.
  var Mask := 1 shl N;
  if FY = S.SpriteStart[N] then
    FSpriteDMA := FSpriteDMA or Mask;
  var ControlWords := (FY = First) or (FY = S.SpriteStop[N]);
  if ControlWords then
    FSpriteDMA := FSpriteDMA and not Mask;
  if S.Reg[DMA] and $220 <> $220 then
    Exit;
  if ControlWords then
  begin
    var Pos := Fetch(R, 2 * Words);
    var Ctl := Fetch(R, 2 * Words);
    if FModel = A1200 then
      FillChar(FAGA.Sprites[N], SizeOf(FAGA.Sprites[N]), 0);
    S.Reg[Base] := Pos;
    S.Reg[Base + 1] := Ctl;
    S.Reg[Base + 2] := 0;
    S.Reg[Base + 3] := 0;
    S.SpriteStart[N] := (Pos shr 8) or ((Ctl and 4) shl 6);
    S.SpriteStop[N] := (Ctl shr 8) or ((Ctl and 2) shl 7);
  end
  else if FSpriteDMA and Mask <> 0 then
  begin
    for var Channel := 0 to 1 do
    begin
      S.Reg[Base + 2 + Channel] := Fetch(R);
      for var I := 1 to Words - 1 do
        FAGA.Sprites[N, Channel, I] := Fetch(R);
    end;
  end;
end;

function TAmigaMachine.PlaneResolution: Integer;
begin
  if (FModel = A1200) and (S.Reg[BplCon] and $40 <> 0) then
    Exit(2);
  Result := S.Reg[BplCon] shr 15;
end;

function TAmigaMachine.PlaneCount: Integer;
begin
  Result := (S.Reg[BplCon] shr 12) and 7;
  if FModel = A1200 then
  begin
    if S.Reg[BplCon] and $10 <> 0 then
      Result := 8;
  end
  else if Result > 6 then
    Result := 6;
end;

function TAmigaMachine.PlayfieldColor(P, Planes: Integer): Cardinal;
begin
  P := P xor (S.Reg[BplCon4] shr 8);
  if S.Reg[BplCon] and $800 <> 0 then
  begin
    var Mode, Data, Mask: Cardinal;
    if Planes = 8 then
    begin
      Mode := P and 3;
      Data := P and $FC;
      Mask := $FC;
      P := P shr 2;
    end
    else
    begin
      Mode := P shr 4;
      Data := (P and 15) * 17;
      Mask := $FF;
      P := P and 15;
    end;
    case Mode of
      0:
        FHold := FAGA.Colors[P];
      1:
        FHold := (FHold and not Mask) or Data;
      2:
        FHold := (FHold and not (Mask shl 16)) or (Data shl 16);
      3:
        FHold := (FHold and not (Mask shl 8)) or (Data shl 8);
    end;
    Exit(FHold);
  end;
  if (Planes = 6) and (S.Reg[BplCon] and $400 = 0) and (S.Reg[BplCon + 2] and $200 = 0)
    and (P and 32 <> 0) then
    Exit((FAGA.Colors[P and not 32] shr 1) and $7F7F7F);
  Result := FAGA.Colors[P];
end;

procedure TAmigaMachine.HorizontalWindow(out Start, Stop: Integer);
begin
  Start := (S.Reg[$47] and 255);
  Stop := 256 + (S.Reg[$48] and 255);
  if S.ExtendedWindow then
  begin
    Start := Start or ((S.Reg[$F2] and $20) shl 3);
    Stop := (Stop and 255) or ((S.Reg[$F2] and $2000) shr 5);
  end;
end;

function TAmigaMachine.ValidFrameSize(Width, Height: Integer): Boolean;
begin
  var NormalHeight := IfThen(FLines = 312, 512, 400);
  Result := (Width = 640) and (Height = NormalHeight);
  if FModel = A1200 then
    Result := InRange(Width, 640, RasterWidth) and InRange(Height, NormalHeight, IfThen(FLines = 312, 566, 482))
      and not Odd(Width) and not Odd(Height);
end;

// Superhires can use alternating primary colors at the full Lisa dot clock.
// Filter in approximate linear light before reducing the horizontal resolution.
// The eight-sample aperture is centered on each output pair, within this run.
procedure TAmigaMachine.FinishSuperLine(Offset, Stop: Integer);
begin
  var R := 0;
  var G := 0;
  var B := 0;
  var First := FSuperStart * 2;
  var Last := Stop * 2 - 1;
  for var I := First - 3 to Last + 3 do
  begin
    var C := FSuperLine[EnsureRange(I, First, Last)];
    Inc(R, Sqr(Integer(Byte(C shr 16))));
    Inc(G, Sqr(Integer(Byte(C shr 8))));
    Inc(B, Sqr(Integer(Byte(C))));
    if I >= First + 5 then
    begin
      C := FSuperLine[Max(First, I - 8)];
      Dec(R, Sqr(Integer(Byte(C shr 16))));
      Dec(G, Sqr(Integer(Byte(C shr 8))));
      Dec(B, Sqr(Integer(Byte(C))));
    end;
    if (I >= First + 4) and not Odd(I) then
      FRaster[Offset + (I - 4) div 2] := $FF000000 or (Cardinal(Round(Sqrt(R * 0.125))) shl 16) or
        (Cardinal(Round(Sqrt(G * 0.125))) shl 8) or Cardinal(Round(Sqrt(B * 0.125)));
  end;
  FSuperStart := -1;
end;

procedure TAmigaMachine.Draw(var Pixels: TArray<TAlphaColor>; Offset: Integer);

  function SpritePixel(N, X: Integer): Integer;
  begin
    var Base := $A0 + N * 4;
    var DX := X - ((S.Reg[Base] and 255) * 2 + (S.Reg[Base + 1] and 1));
    if (FModel = A1200) and (DX >= 16) and (DX < 16 * FetchWords[(S.Reg[FModeReg] shr 2) and 3]) then
    begin
      var Shift := 15 - (DX and 15);
      Exit(((FAGA.Sprites[N, 0, DX shr 4] shr Shift) and 1) or (((FAGA.Sprites[N, 1, DX shr 4] shr Shift) and 1) shl 1));
    end;
    if Cardinal(DX) >= 16 then
      Exit(0);
    Result := ((S.Reg[Base + 2] shr (15 - DX)) and 1) or (((S.Reg[Base + 3] shr (15 - DX)) and 1) shl 1);
  end;

begin
  var X := FX * 2 - 129;
  var Con := S.Reg[BplCon];
  var Planes := PlaneCount;
  var Resolution := PlaneResolution;
  var Super := Ord(Resolution = 2);
  var Start, Stop: Integer;
  HorizontalWindow(Start, Stop);
  var FetchStart := S.Reg[$49] and $FC;
  var Origin := FetchStart * 2 + 17;
  var Delay: array[0..1] of Integer;
  var Scroll := S.Reg[BplCon + 1];
  Delay[0] := Scroll and 15;
  Delay[1] := (Scroll shr 4) and 15;
  if Resolution <> 0 then
    Dec(Origin, 16 - (16 shr Resolution));
  if FModel = A1200 then
  begin
    // Lisa compares each playfield delay to the horizontal counter. The
    // counter wraps at the fetch width, even on an early DDFSTRT.
    var Words := FetchWords[S.Reg[FModeReg] and 3];
    var Mask := Words * 16 - 1;
    var Phase := (FetchStart - $18) shl (1 + Resolution);
    if Resolution <> 0 then
      Inc(Origin, (Min(Words, 1 shl Resolution) - 1) * (16 shr Resolution));
    for var Field := 0 to 1 do
    begin
      var Fine := Scroll shr (8 + 4 * Field);
      var Coarse := Delay[Field] or ((Fine and 12) shl 2);
      Delay[Field] := (((Coarse shl Resolution) or ((Fine and 3) shr (2 - Resolution))) - Phase) and Mask;
    end;
  end;
  var RasterX := (FX * 2 - RasterLeft) * 2;
  if (Super <> 0) and (FSuperStart < 0) then
    FSuperStart := RasterX
  else if (Super = 0) and (FSuperStart >= 0) then
    FinishSuperLine(Offset, RasterX);
  for var I := 0 to (4 shl Super) - 1 do
  begin
    var H := X + (I shr (1 + Super)) + 129;
    var P := 0;
    var RGB := S.Reg[Color];
    var TrueColor := FAGA.Colors[0];
    // ECS and AGA can end the display window after the horizontal counter wraps.
    if ((H - Start) and $1FF) < ((Stop - Start) and $1FF) then
    begin
      for var N := 0 to Planes - 1 do
      begin
        var Bit := ((H - Origin) shl Resolution) + (I and ((1 shl Resolution) - 1)) - Delay[N and 1];
        if (Bit >= 0) and (Bit < FCount[N] * 16) then
          P := P or (((FPlanes[N, Bit shr 4] shr (15 - (Bit and 15))) and 1) shl N);
      end;
      var SpriteLimit := S.Reg[BplCon + 2] and 7;
      if Con and $400 <> 0 then
      begin
        var OddPF := (P and 1) or ((P shr 1) and 2) or ((P shr 2) and 4);
        var EvenPF := ((P shr 1) and 1) or ((P shr 2) and 2) or ((P shr 3) and 4);
        var PFOffset := 8;
        if FModel = A1200 then
        begin
          OddPF := OddPF or ((P shr 3) and 8);
          EvenPF := EvenPF or ((P shr 4) and 8);
          PFOffset := 1 shl ((S.Reg[Bank] shr 10) and 7);
          if PFOffset = 1 then
            PFOffset := 0;
        end;
        if (EvenPF <> 0) and ((OddPF = 0) or (S.Reg[BplCon + 2] and $40 <> 0)) then
        begin
          P := EvenPF or PFOffset;
          SpriteLimit := (S.Reg[BplCon + 2] shr 3) and 7;
        end
        else
          P := OddPF;
      end
      else if FModel = A1200 then
        SpriteLimit := (S.Reg[BplCon + 2] shr 3) and 7;
      RGB := S.Reg[Color + (P and 31)];
      if FModel = A1200 then
        TrueColor := PlayfieldColor(P, Planes)
      else if Con and $800 <> 0 then
      begin
        case P shr 4 of
          1:
            RGB := (FColor and $FF0) or (P and 15);
          2:
            RGB := (FColor and $0FF) or ((P and 15) shl 8);
          3:
            RGB := (FColor and $F0F) or ((P and 15) shl 4);
        end;
        FColor := RGB;
      end
      else if P >= 32 then
        RGB := (RGB shr 1) and $777;
      for var Pair := 0 to 3 do
      begin
        if (P <> 0) and (Pair >= SpriteLimit) then
          Break;
        var A := SpritePixel(Pair * 2, H);
        var B := SpritePixel(Pair * 2 + 1, H);
        if A + B = 0 then
          Continue;
        if FModel = A1200 then
        begin
          var SpriteBase := (S.Reg[BplCon4] and 15) shl 4;
          if S.Reg[$A5 + Pair * 8] and $80 <> 0 then
            TrueColor := FAGA.Colors[SpriteBase + A + B * 4]
          else
          begin
            if A <> 0 then
              SpriteBase := S.Reg[BplCon4] and $F0;
            TrueColor := FAGA.Colors[SpriteBase + Pair * 4 + IfThen(A <> 0, A, B)];
          end;
        end
        else if S.Reg[$A5 + Pair * 8] and $80 <> 0 then
          RGB := S.Reg[Color + 16 + A + B * 4]
        else
          RGB := S.Reg[Color + 16 + Pair * 4 + IfThen(A <> 0, A, B)];
        Break;
      end;
    end;
    if Super <> 0 then
    begin
      FSuperLine[RasterX * 2 + I] := TrueColor;
      Continue;
    end;
    var OutX := X * 2 + I;
    if FModel = A1200 then
      Pixels[Offset + RasterX + I] := $FF000000 or TrueColor
    else if Cardinal(OutX) < 640 then
      Pixels[Offset + OutX] := $FF000000 or (((RGB shr 8) and 15) * $110000) or
        (((RGB shr 4) and 15) * $1100) or ((RGB and 15) * 17);
  end;
end;

procedure TAmigaMachine.RunFrame(var Pixels: TArray<TAlphaColor>; out Width, Height: Integer; var Samples: TArray<SmallInt>);
const
  FetchOrder: array[0..7] of Byte = (7, 3, 5, 1, 6, 2, 4, 0);
  HiOrder: array[0..3] of Byte = (3, 1, 2, 0);

  function Sample(N: Integer): Integer;
  begin
    Result := S.Audio[N].Sample * Min(64, S.Reg[$54 + N * 8] and 127) * 2;
  end;

begin
  FSuperStart := -1;
  FSpriteDMA := 0;
  Width := 640;
  Height := IfThen(FLines = 312, 256, 200);
  var AGA := FModel = A1200;
  if AGA then
  begin
    if Length(FSuperLine) = 0 then
      SetLength(FSuperLine, RasterWidth * 2);
    if Length(FRaster) = 0 then
      SetLength(FRaster, RasterWidth * FLines);
  end
  else
    SetLength(Pixels, Width * Height * 2);
  SetLength(Samples, 1800);
  var Count := 0;
  var FirstLine := IfThen(FLines = 312, 44, 32);
  var Left := 129;
  var Right := Left + Width div 2;
  var First := FirstLine;
  var Bottom := First + Height;
  var RasterTop := IfThen(FLines = 312, 27, 20);
  var RasterBottom := RasterTop + IfThen(FLines = 312, 283, 241);
  WriteCustom($88, 0);
  S.Reg[Request] := S.Reg[Request] or $20;
  S.CIA[0].BinaryPulse;
  var Lines := FLines;
  if S.Reg[BplCon] and 4 <> 0 then
  begin
    S.Reg[$15] := S.Reg[$15] xor $8000;
    Inc(Lines, S.Reg[$15] shr 15);
  end;
  for var Y := 0 to Lines - 1 do
  begin
    FY := Y;
    S.CIA[1].BinaryPulse;
    FillChar(FCount, SizeOf(FCount), 0);
    FColor := S.Reg[Color];
    FHold := FAGA.Colors[0];
    var Visible := (Y >= FirstLine) and (Y < FirstLine + Height);
    if AGA then
      Visible := (Y >= RasterTop) and (Y < RasterBottom);
    for var X := 0 to 226 do
    begin
      FX := X;
      Inc(S.EClock);
      if S.EClock = 5 then
      begin
        S.CIA[0].Clock8520;
        S.CIA[1].Clock8520;
        S.EClock := 0;
        if S.KeyDelay > 0 then
          Dec(S.KeyDelay)
        else if (S.Head <> S.Tail) and (S.CIA[0].ReadRegister(14, 0, 0) and $40 = 0) then
        begin
          S.CIA[0].Receive(S.Keys[S.Head]);
          S.Head := Byte(S.Head + 1);
          S.KeyDelay := 2000;
        end;
      end;
      var Busy := (X < 8) and Odd(X);
      Inc(S.DiskPhase, FCellRate);
      if S.DiskPhase >= FClock then
      begin
        Dec(S.DiskPhase, FClock);
        Busy := Busy or (S.Active and (S.DiskCount = 15));
        DiskSlot;
      end;
      AudioTick;
      Inc(S.AudioPhase, 44100);
      if S.AudioPhase >= FClock then
      begin
        Dec(S.AudioPhase, FClock);
        Samples[Count] := Sample(0) + Sample(3);
        Samples[Count + 1] := Sample(1) + Sample(2);
        Inc(Count, 2);
      end;
      var D := S.Reg[DMA];
      if (X >= 21) and (X < 53) and (X and 3 = 1) then
        SpriteSlot((X - 21) div 4);
      if D and $200 <> 0 then
      begin
        if (X >= 13) and (X < 21) and Odd(X) and (D and (1 shl ((X - 13) div 2)) <> 0) then
          Busy := True;
        if (D and $20 <> 0) and (X >= 21) and (X < 53) and Odd(X) then
          Busy := True;
        var Last := S.Reg[$48] shr 8;
        var Top := S.Reg[$47] shr 8;
        if S.ExtendedWindow then
        begin
          Top := Top or ((S.Reg[$F2] and 7) shl 8);
          Last := Last or (S.Reg[$F2] and $700);
        end
        else if Last < 128 then
          Inc(Last, 256);
        var Start := S.Reg[$49] and $FC;
        var Stop := S.Reg[$4A] and $FC;
        // A stop compare before start cannot end an ECS/AGA fetch.
        // Fall back to the horizontal hard stop and finish the burst.
        if (FModel <> A500) and (Stop < Start) then
          Stop := $D4;
        if (D and $100 <> 0) and (Y >= Top) and (Y < Last) and (X >= Start) and (Stop >= Start) then
        begin
          var Words := 1;
          if FModel = A1200 then
            Words := FetchWords[S.Reg[FModeReg] and 3];
          var Slots := (8 * Words) shr PlaneResolution;
          // DDFSTOP completes the current fetch unit before a final eight
          // slots. A wide AGA fetch can span more than one such group.
          var Mask := Max(8, Slots) - 1;
          Stop := Start + ((Stop - Start + Mask) and not Mask) + 8;
          var Phase := (X - Start) mod Slots;
          var N := FetchOrder[Phase and 7];
          if Slots = 4 then
            N := HiOrder[Phase]
          else if Slots = 2 then
            N := 1 - Phase;
          if (X < Stop) and (Phase < 8) and (N < PlaneCount) and (FCount[N] + Words <= 128) then
          begin
            for var J := 1 to Words do
            begin
              FPlanes[N, FCount[N]] := Fetch($E0 + 4 * N);
              Inc(FCount[N]);
            end;
            Busy := True;
          end;
        end;
        // The last PAL slot cannot start a fetch across the counter wrap.
        if not Busy and not Odd(X) and (X < 226) and (D and $80 <> 0) and not S.Waiting then
        begin
          CopperSlot;
          Busy := True;
        end
        else if S.Waiting and (D and $80 <> 0) then
          CopperSlot;
        if not Busy and (D and $40 <> 0) and (S.BlitHeight > 0) and ((D and $400 <> 0) or (X and 3 <> 3)) then
        begin
          BlitterSlot;
          Busy := True;
        end;
      end;
      if Visible then
      begin
        if AGA then
        begin
          if X >= RasterLeft div 2 then
            Draw(FRaster, Y * RasterWidth);
        end
        else if (X >= 64) and (X <= 224) then
          Draw(Pixels, (Y - FirstLine) * Width * 2);
      end;
      // Slow RAM uses the same bus as Chip RAM even though the blitter
      // cannot address it. BLTPRI also stalls instruction fetches there.
      var PC := S.CPU.ProgramCounter and $FFFFFF;
      var SharedBus := ((PC < $200000) and not S.Overlay) or
        ((PC >= $C00000) and (PC < $C00000 + Cardinal(Length(FSlow))));
      if not Busy or ((AGA or Odd(X)) and ((D and $640 <> $640) or (S.BlitHeight = 0) or not SharedBus)) then
        Inc(S.Credit, IfThen(AGA, 4, 2));
      if S.Credit >= 8 then
      begin
        Clown68000Interrupt(S.CPU, IRQ);
        Dec(S.Credit, Integer(Clown68000DoCycles(S.CPU, FBus, S.Credit, -1, FProgramRead, FFlush, FEC020)));
        if K.Switch then
          HLESchedule;
      end;
    end;
    if FSuperStart >= 0 then
      FinishSuperLine(Y * RasterWidth, RasterWidth);
    // AGA programs can switch DIW in the middle of a field. Grow the
    // normal viewport only for visible lines that actually fetched planes.
    if Visible and AGA and (FCount[0] <> 0) then
    begin
      var Start, Stop: Integer;
      HorizontalWindow(Start, Stop);
      if Start < Stop then
      begin
        Left := Max(RasterLeft, Min(Left, Start));
        Right := Min(RasterLeft + RasterWidth div 2, Max(Right, Stop));
        First := Min(First, Y);
        Bottom := Max(Bottom, Y + 1);
      end;
    end;
    if Visible and not AGA then
    begin
      var Row := (Y - FirstLine) * Width * 2;
      Move(Pixels[Row], Pixels[Row + Width], Width * SizeOf(TAlphaColor));
    end;
    for var N := 0 to 7 do
      if FCount[N] > 0 then
      begin
        var R := $E0 + N * 4;
        var Modulo := N and 1;
        // AGA BSCAN2 alternates the modulo for all planes from the first display line.
        if AGA and (S.Reg[FModeReg] and $4000 <> 0) then
          Modulo := (Y xor (S.Reg[$47] shr 8)) and 1;
        SetPointer(R, Cardinal(Integer(PointerAt(R)) + SmallInt(S.Reg[$84 + Modulo])));
      end;
  end;
  if AGA then
  begin
    Width := (Right - Left) * 2;
    Height := Bottom - First;
    SetLength(Pixels, Width * Height * 2);
    for var Y := First to Bottom - 1 do
    begin
      var Row := (Y - First) * Width * 2;
      Move(FRaster[Y * RasterWidth + (Left - RasterLeft) * 2], Pixels[Row], Width * SizeOf(TAlphaColor));
      Move(Pixels[Row], Pixels[Row + Width], Width * SizeOf(TAlphaColor));
    end;
  end;
  Height := Height * 2;
  SetLength(Samples, Count);
  Inc(S.Frame);
  if K.Running then
  begin
    HLECall($FFFB);
    HLESchedule;
  end;
end;

end.

