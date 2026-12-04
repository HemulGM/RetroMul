unit C64.Drive1541;

interface

uses
  System.SysUtils, HW.MOS6510, C64.Disk1541, C64.VIA6522, Core.Snapshots;

const
  Drive1541FirmwareName = 'dos1541ii-251968-03.bin';
  Drive1541FirmwareSize = $4000;

type
  TDrive1541 = class
  private
    type
      TDriveState = packed record
        RAM: array[0..$7FF] of Byte;
        SerialVIA, DiskVIA: TVIA6522;
        HostPhase, RotationPhase, Position, HalfTrack: Integer;
        ShiftCount, Ones, ReadShift, ReadByte, WriteShift: Byte;
        HostOutputs: Byte;
        Synchronizing, Writing, ByteReady: Boolean;
      end;
  private
    FState: TDriveState;
    FCPU: TCPU6510;
    FROM: TBytes;
    FDisk: TDisk1541;
    FWriteProtected: Boolean;
    function ReadMemory(Address: Word): Byte;
    procedure WriteMemory(Address: Word; Value: Byte);
    procedure UpdateSerialInputs;
    procedure UpdateDiskInputs;
    procedure MoveHead(Phase: Integer);
    procedure ClockDisk;
    procedure Clock;
  public
    constructor Create(const Firmware, DiskImage, Overlay: TBytes; IsG64, WriteProtected: Boolean);
    destructor Destroy; override;
    procedure Reset;
    procedure SetHostOutputs(Value: Byte);
    function IECInputs: Byte;
    procedure ClockHost(HostClock: Integer);
    procedure TransferState(State: TStateArchive; HostClock: Integer);
    function ChangedImage: TBytes;
  end;

implementation

uses
  System.Classes, System.Math, HW.MOS6502;

const
  DriveClock = 1000000;
  CellClockPerDriveCycle = 4;

constructor TDrive1541.Create(const Firmware, DiskImage, Overlay: TBytes; IsG64, WriteProtected: Boolean);
begin
  inherited Create;
  if Length(Firmware) <> Drive1541FirmwareSize then
    raise EReadError.Create('Invalid 1541 firmware size.');
  FROM := Firmware;
  FWriteProtected := WriteProtected;
  if DiskImage <> nil then
  begin
    if Overlay <> nil then
      FDisk := TDisk1541.Create(Overlay, True)
    else
      FDisk := TDisk1541.Create(DiskImage, IsG64);
  end;
  FCPU := TCPU6510.Create;
  FCPU.Connect(ReadMemory, WriteMemory);
  Reset;
end;

destructor TDrive1541.Destroy;
begin
  FCPU.Free;
  FDisk.Free;
  inherited;
end;

procedure TDrive1541.Reset;
begin
  var HalfTrack := FState.HalfTrack;
  var Position := FState.Position;
  var RotationPhase := FState.RotationPhase;
  FState := Default(TDriveState);
  FState.HalfTrack := HalfTrack;
  FState.Position := Position;
  FState.RotationPhase := RotationPhase;
  FState.SerialVIA.Reset;
  FState.DiskVIA.Reset;
  FState.DiskVIA.SetCA1(True);
  FCPU.Reset;
  UpdateSerialInputs;
end;

procedure TDrive1541.SetHostOutputs(Value: Byte);
begin
  Value := Value and $38;
  if Value = FState.HostOutputs then
    Exit;
  FState.HostOutputs := Value;
  UpdateSerialInputs;
end;

function TDrive1541.IECInputs: Byte;
begin
  // Each inverter/open-collector output can pull its IEC line low.
  // The ATN acknowledge gate also pulls DATA low until PB4 follows ATN.
  var DriveOutputs := FState.SerialVIA.DrivenB;
  var Attention := FState.HostOutputs and $08 <> 0;
  var ClockLow := (FState.HostOutputs and $10 <> 0) or (DriveOutputs and $08 <> 0);
  var DataLow := (FState.HostOutputs and $20 <> 0) or (DriveOutputs and $02 <> 0) or
    (Attention xor (DriveOutputs and $10 <> 0));
  Result := (Ord(not ClockLow) shl 6) or (Ord(not DataLow) shl 7);
end;

procedure TDrive1541.UpdateSerialInputs;
begin
  var Attention := FState.HostOutputs and $08 <> 0;
  var Inputs := IECInputs;
  var Port := $1A or (Ord(Attention) shl 7) or
    (Ord(Inputs and $40 = 0) shl 2) or Ord(Inputs and $80 = 0);
  FState.SerialVIA.SetInput($FF, Port);
  FState.SerialVIA.SetCA1(Attention);
end;

procedure TDrive1541.UpdateDiskInputs;
begin
  var Writable := (FDisk <> nil) and not FWriteProtected;
  var Port := $6F or (Ord(not FState.Synchronizing) shl 7) or (Ord(Writable) shl 4);
  FState.DiskVIA.SetInput(FState.ReadByte, Port);
end;

function TDrive1541.ReadMemory(Address: Word): Byte;
begin
  if Address >= $8000 then
    Result := FROM[Address and $3FFF]
  else
    case Address and $1C00 of
      $0000, $0400:
        Result := FState.RAM[Address and $07FF];
      $1800:
        Result := FState.SerialVIA.ReadRegister(Address and $0F);
      $1C00:
        begin
          UpdateDiskInputs;
          Result := FState.DiskVIA.ReadRegister(Address and $0F);
        end;
    else
      Result := Address shr 8;
    end;
end;

procedure TDrive1541.WriteMemory(Address: Word; Value: Byte);
begin
  if Address >= $8000 then
    Exit;
  case Address and $1C00 of
    $0000, $0400:
      FState.RAM[Address and $07FF] := Value;
    $1800:
      begin
        FState.SerialVIA.WriteRegister(Address and $0F, Value);
        if Address and $0F in [0, 2, 11] then
          UpdateSerialInputs;
      end;
    $1C00:
      begin
        FState.DiskVIA.WriteRegister(Address and $0F, Value);
        if (Address and $0F in [0, 2]) and (FState.DiskVIA.DrivenB and 4 <> 0) then
          MoveHead(FState.DiskVIA.DrivenB and 3);
      end;
  end;
end;

procedure TDrive1541.MoveHead(Phase: Integer);
begin
  var Delta := (Phase - FState.HalfTrack) and 3;
  if not (Delta in [1, 3]) then
    Exit;
  var Previous := FState.HalfTrack;
  var Target := EnsureRange(Previous + 2 - Delta, 0, Disk1541HalfTracks - 1);
  if (FDisk <> nil) and (Target <> Previous) then
  begin
    var FromBits := FDisk.TrackBits(Previous);
    var ToBits := FDisk.TrackBits(Target);
    if FromBits = 0 then
      FromBits := 50000;
    if ToBits = 0 then
      ToBits := 50000;
    FState.Position := (Int64(FState.Position) * ToBits) div FromBits;
  end;
  FState.HalfTrack := Target;
  FState.Ones := 0;
  FState.ShiftCount := 0;
  FState.Synchronizing := False;
end;

procedure TDrive1541.ClockDisk;
begin
  if FState.ByteReady then
  begin
    FState.ByteReady := False;
    FState.DiskVIA.SetCA1(True);
  end;
  var Port := FState.DiskVIA.DrivenB;
  if Port and 4 = 0 then
    Exit;
  var Writing := not FState.DiskVIA.CB2;
  var Bits := 0;
  if FDisk <> nil then
    Bits := FDisk.TrackBits(FState.HalfTrack);
  if Writing and not FState.Writing then
  begin
    if (FDisk <> nil) and (Bits = 0) and not FWriteProtected then
    begin
      FDisk.FormatTrack(FState.HalfTrack, (Port shr 5) and 3);
      Bits := FDisk.TrackBits(FState.HalfTrack);
      FState.Position := (Int64(FState.Position) * Bits) div 50000;
    end;
    FState.WriteShift := FState.DiskVIA.DrivenA;
    FState.ShiftCount := 0;
    FState.Ones := 0;
    FState.Synchronizing := False;
  end
  else if not Writing and FState.Writing then
  begin
    FState.ShiftCount := 0;
    FState.Ones := 0;
  end;
  FState.Writing := Writing;
  var CellTime := 16 - ((Port shr 5) and 3);
  if Bits <> 0 then
    CellTime := FDisk.CellTicks(FState.HalfTrack, FState.Position);
  Inc(FState.RotationPhase, CellClockPerDriveCycle);
  if FState.RotationPhase < CellTime then
    Exit;
  Dec(FState.RotationPhase, CellTime);
  if Writing then
  begin
    if (Bits <> 0) and not FWriteProtected then
      FDisk.WriteBit(FState.HalfTrack, FState.Position, FState.WriteShift shr 7);
    FState.WriteShift := Byte(FState.WriteShift shl 1);
  end
  else
  begin
    var Bit: Byte;
    if Bits <> 0 then
      Bit := FDisk.ReadBit(FState.HalfTrack, FState.Position)
    else
      Bit := FState.Position and 1;
    FState.ReadShift := Byte((FState.ReadShift shl 1) or Bit);
    if Bit = 0 then
      FState.Ones := 0
    else if FState.Ones < 10 then
      Inc(FState.Ones);
    FState.Synchronizing := FState.Ones = 10;
  end;
  var TrackLength := Bits;
  if TrackLength = 0 then
    TrackLength := 50000;
  Inc(FState.Position);
  if FState.Position >= TrackLength then
    FState.Position := 0;
  if FState.Synchronizing then
  begin
    FState.ShiftCount := 0;
    Exit;
  end;
  Inc(FState.ShiftCount);
  if FState.ShiftCount < 8 then
    Exit;
  FState.ShiftCount := 0;
  if Writing then
    FState.WriteShift := FState.DiskVIA.DrivenA
  else
    FState.ReadByte := FState.ReadShift;
  if FState.DiskVIA.CA2 then
  begin
    UpdateDiskInputs;
    FState.DiskVIA.SetCA1(False);
    FState.ByteReady := True;
    FCPU.P := FCPU.P or FLAG_OVERFLOW;
  end;
end;

procedure TDrive1541.Clock;
begin
  FState.SerialVIA.Clock;
  FState.DiskVIA.Clock;
  ClockDisk;
  FCPU.SetIrqLine(FState.SerialVIA.IRQ or FState.DiskVIA.IRQ);
  FCPU.Clock(True);
  FCPU.SetIrqLine(FState.SerialVIA.IRQ or FState.DiskVIA.IRQ);
  FCPU.PollInterrupts;
end;

procedure TDrive1541.ClockHost(HostClock: Integer);
begin
  Inc(FState.HostPhase, DriveClock);
  while FState.HostPhase >= HostClock do
  begin
    Dec(FState.HostPhase, HostClock);
    Clock;
  end;
end;

procedure TDrive1541.TransferState(State: TStateArchive; HostClock: Integer);
begin
  State.Field(FState, SizeOf(FState));
  FCPU.SerializeStateFields(State.Field, State.Loading, 10);
  if State.Loading and ((FState.HalfTrack < 0) or (FState.HalfTrack >= Disk1541HalfTracks) or
    (FState.HostPhase < 0) or (FState.HostPhase >= HostClock) or
    (FState.RotationPhase < 0) or (FState.RotationPhase >= 16) or
    (FState.Position < 0) or (FState.ShiftCount > 7) or (FState.Ones > 10)) then
    raise EReadError.Create('Invalid 1541 snapshot.');
  if FDisk <> nil then
  begin
    var Image: TBytes;
    if not State.Loading then
      Image := FDisk.EncodeG64;
    State.OptionalBytes(Image, Disk1541MaxImage);
    if State.Loading then
      FDisk.RestoreG64(Image, not FWriteProtected);
  end;
  if State.Loading then
  begin
    var TrackLength := 0;
    if FDisk <> nil then
      TrackLength := FDisk.TrackBits(FState.HalfTrack);
    if TrackLength = 0 then
      TrackLength := 50000;
    if FState.Position >= TrackLength then
      raise EReadError.Create('Invalid 1541 snapshot.');
  end;
end;

function TDrive1541.ChangedImage: TBytes;
begin
  Result := nil;
  if (FDisk <> nil) and not FWriteProtected and FDisk.Dirty then
    Result := FDisk.EncodeG64;
end;

end.

