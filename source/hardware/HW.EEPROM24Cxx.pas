unit HW.EEPROM24Cxx;

interface

uses
  System.SysUtils, System.Classes, Core.Snapshots;

// Serial protocol for Xicor X24C01 and Microchip 24xx EEPROMs.
type
  TEEPROM24CxxMode = (None, Address7, Address8, Address16);

  TEEPROM24CxxConfig = record
    Mode: TEEPROM24CxxMode;
    Size, PageSize, PageAlignment: Integer;
    SDAInAddress, SDAOutAddress, SCLAddress: Cardinal;
    SDAInMask, SDAOutMask, SCLMask: Byte;
  end;

  TSerialEEPROM24Cxx = class
  private
    type
      TPhase = (Idle, Control, AddressHigh, AddressLow, WriteData,
        SlaveAck, ReadData, MasterAck);

      TSerialState = record
        Phase, NextPhase: TPhase;
        SCL, SDA, OutputHigh, Accepted: Boolean;
        Bits, Shift, AckStep: Byte;
        Address, PageBase: Word;
        Written: UInt64;
        Page: array[0..63] of Byte;
      end;
  private
    FConfig: TEEPROM24CxxConfig;
    FState: TSerialState;
    FData: TBytes;
    FDirty: Boolean;
    procedure SetLines(SDA, SCL: Boolean);
    procedure ReceiveByte(Value: Byte);
    procedure BeginRead;
    procedure CommitPage;
  public
    constructor Create(const Config: TEEPROM24CxxConfig);
    procedure Reset;
    function ReadBus(Address: Cardinal; Value: Word): Word;
    function WriteBus(Address: Cardinal; Value: Word; HighByte, LowByte: Boolean): Boolean;
    procedure LoadBattery(const Data: TBytes);
    function BatteryData: TBytes;
    procedure SerializeState(State: TStateArchive);
    property Dirty: Boolean read FDirty write FDirty;
  end;

implementation

constructor TSerialEEPROM24Cxx.Create(const Config: TEEPROM24CxxConfig);
begin
  inherited Create;
  if (Config.Mode = TEEPROM24CxxMode.None) or (Config.Size < 128) or
    (Config.Size > 32768) or (Config.Size and (Config.Size - 1) <> 0) or
    (Config.PageSize < 1) or (Config.PageSize > 64) or
    (Config.PageSize and (Config.PageSize - 1) <> 0) or
    (Config.PageAlignment < 1) or (Config.PageAlignment > Config.PageSize) or
    (Config.PageAlignment and (Config.PageAlignment - 1) <> 0) then
    raise EArgumentException.Create('Invalid serial EEPROM configuration');
  FConfig := Config;
  SetLength(FData, Config.Size);
  FillChar(FData[0], Length(FData), $FF);
  Reset;
end;

procedure TSerialEEPROM24Cxx.Reset;
begin
  // Reset aborts the serial transaction, preserving nonvolatile contents.
  FState := Default(TSerialState);
  FState.SCL := True;
  FState.SDA := True;
  FState.OutputHigh := True;
end;

procedure TSerialEEPROM24Cxx.BeginRead;
begin
  FState.Phase := ReadData;
  FState.Bits := 0;
  FState.Shift := FData[FState.Address];
  FState.OutputHigh := FState.Shift and $80 <> 0;
end;

procedure TSerialEEPROM24Cxx.ReceiveByte(Value: Byte);
begin
  FState.Accepted := True;
  case FState.Phase of
    Control:
      begin
        if FConfig.Mode = TEEPROM24CxxMode.Address7 then
        begin
          FState.Address := Value shr 1;
          FState.NextPhase := WriteData;
        end
        else
        begin
          // Unconnected device address pins are low. Larger mode-2 parts
          // use the low device bits as the upper memory address instead.
          var Banks := 1;
          if FConfig.Mode = TEEPROM24CxxMode.Address8 then
            Banks := (FConfig.Size + 255) div 256;
          FState.Accepted := (Value and $F0 = $A0) and
            (((Value shr 1) and 7) < Banks);
          if FConfig.Mode = TEEPROM24CxxMode.Address8 then
          begin
            if FState.Accepted then
              FState.Address := ((FState.Address and $FF) or
                (((Value shr 1) and 7) shl 8)) and (FConfig.Size - 1);
            FState.NextPhase := AddressLow;
          end
          else
            FState.NextPhase := AddressHigh;
        end;
        if Odd(Value) then
          FState.NextPhase := ReadData;
        if not FState.Accepted then
          FState.NextPhase := Idle;
      end;
    AddressHigh:
      begin
        FState.Address := (Word(Value) shl 8) and (FConfig.Size - 1);
        FState.NextPhase := AddressLow;
      end;
    AddressLow:
      begin
        FState.Address := ((FState.Address and $FF00) or Value) and (FConfig.Size - 1);
        FState.NextPhase := WriteData;
      end;
    WriteData:
      begin
        if FState.Written = 0 then
          FState.PageBase := FState.Address and not (FConfig.PageAlignment - 1);
        var Offset := (Integer(FState.Address) - FState.PageBase) and (FConfig.PageSize - 1);
        FState.Page[Offset] := Value;
        FState.Written := FState.Written or (UInt64(1) shl Offset);
        FState.Address := (FState.PageBase + ((Offset + 1) and (FConfig.PageSize - 1))) and (FConfig.Size - 1);
        FState.NextPhase := WriteData;
      end;
  end;
  FState.Phase := SlaveAck;
  FState.AckStep := 0;
end;

procedure TSerialEEPROM24Cxx.CommitPage;
begin
  for var I := 0 to FConfig.PageSize - 1 do
    if FState.Written and (UInt64(1) shl I) <> 0 then
    begin
      var Address := (FState.PageBase + I) and (FConfig.Size - 1);
      if FData[Address] <> FState.Page[I] then
      begin
        FData[Address] := FState.Page[I];
        FDirty := True;
      end;
    end;
  FState.Written := 0;
end;

procedure TSerialEEPROM24Cxx.SetLines(SDA, SCL: Boolean);
begin
  if FState.SCL and SCL and (SDA <> FState.SDA) then
  begin
    if SDA then
    begin
      CommitPage;
      FState.Phase := Idle;
    end
    else
    begin
      FState.Phase := Control;
      FState.Written := 0;
    end;
    FState.OutputHigh := True;
    FState.Bits := 0;
    FState.Shift := 0;
  end
  else if not FState.SCL and SCL then
    case FState.Phase of
      Control, AddressHigh, AddressLow, WriteData:
        begin
          FState.Shift := ((Word(FState.Shift) shl 1) or Ord(SDA)) and $FF;
          Inc(FState.Bits);
          if FState.Bits = 8 then
            ReceiveByte(FState.Shift);
        end;
      SlaveAck:
        if FState.AckStep = 1 then
          FState.AckStep := 2;
      ReadData:
        begin
          Inc(FState.Bits);
          if FState.Bits = 8 then
            FState.Address := (FState.Address + 1) and (FConfig.Size - 1);
        end;
      MasterAck:
        begin
          FState.Accepted := not SDA;
          FState.Bits := 1;
        end;
    end
  else if FState.SCL and not SCL then
    case FState.Phase of
      SlaveAck:
        if FState.AckStep = 0 then
        begin
          FState.OutputHigh := not FState.Accepted;
          FState.AckStep := 1;
        end
        else if FState.AckStep = 2 then
        begin
          FState.OutputHigh := True;
          FState.Phase := FState.NextPhase;
          FState.Bits := 0;
          FState.Shift := 0;
          if FState.Phase = ReadData then
            BeginRead;
        end;
      ReadData:
        if FState.Bits = 8 then
        begin
          FState.OutputHigh := True;
          FState.Phase := MasterAck;
          FState.Bits := 0;
        end
        else
          FState.OutputHigh := FState.Shift and (1 shl (7 - FState.Bits)) <> 0;
      MasterAck:
        if FState.Bits = 1 then
        begin
          if FState.Accepted then
            BeginRead
          else
            FState.Phase := Idle;
        end;
    end;
  FState.SDA := SDA;
  FState.SCL := SCL;
end;

function TSerialEEPROM24Cxx.ReadBus(Address: Cardinal; Value: Word): Word;
begin
  Result := Value;
  if Address = (FConfig.SDAOutAddress and $FFFFFE) then
  begin
    var Mask: Word := FConfig.SDAOutMask;
    if not Odd(FConfig.SDAOutAddress) then
      Mask := Mask shl 8;
    Result := Result and not Mask;
    if FState.OutputHigh then
      Result := Result or Mask;
  end;
end;

function TSerialEEPROM24Cxx.WriteBus(Address: Cardinal; Value: Word; HighByte, LowByte: Boolean): Boolean;

  function Selected(PinAddress: Cardinal): Boolean;
  begin
    Result := (Address = (PinAddress and $FFFFFE)) and
      ((Odd(PinAddress) and LowByte) or (not Odd(PinAddress) and HighByte));
  end;

  function PinHigh(PinAddress: Cardinal; Mask: Byte): Boolean;
  begin
    if Odd(PinAddress) then
      Result := Value and Mask <> 0
    else
      Result := (Value shr 8) and Mask <> 0;
  end;

begin
  var SDA := FState.SDA;
  var SCL := FState.SCL;
  var DataSelected := Selected(FConfig.SDAInAddress);
  var ClockSelected := Selected(FConfig.SCLAddress);
  Result := DataSelected or ClockSelected;
  if not Result then
    Exit;
  if DataSelected then
    SDA := PinHigh(FConfig.SDAInAddress, FConfig.SDAInMask);
  if ClockSelected then
    SCL := PinHigh(FConfig.SCLAddress, FConfig.SCLMask);
  // Both byte lanes of one word write update atomically.
  SetLines(SDA, SCL);
end;

procedure TSerialEEPROM24Cxx.LoadBattery(const Data: TBytes);
begin
  if Length(Data) <> Length(FData) then
    raise EReadError.Create('Serial EEPROM file has an invalid size');
  FData := Copy(Data);
  FDirty := False;
  Reset;
end;

function TSerialEEPROM24Cxx.BatteryData: TBytes;
begin
  Result := Copy(FData);
end;

procedure TSerialEEPROM24Cxx.SerializeState(State: TStateArchive);
begin
  State.Field(FState, SizeOf(FState));
  State.Field(FData[0], Length(FData));
  if (Ord(FState.Phase) > Ord(High(TPhase))) or
    (Ord(FState.NextPhase) > Ord(High(TPhase))) or
    (FState.Bits > 8) or (FState.AckStep > 2) or
    (FState.Address >= Length(FData)) or
    (FState.PageBase >= Length(FData)) or
    (FState.PageBase and (FConfig.PageAlignment - 1) <> 0) then
    raise EReadError.Create('Invalid snapshot EEPROM state');
end;

end.

