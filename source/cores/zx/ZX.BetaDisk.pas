unit ZX.BetaDisk;

interface

uses
  System.SysUtils, System.Classes, HW.Floppy.WD17xx;

type
  TZXDisk = class(TWDFloppyImage)
  public
    constructor Create(const Data: TBytes; SCL: Boolean; ProfiMedia: Boolean = False; KDI: Boolean = False);
  end;

  TZXBetaDisk = class(TWD17xxFDC)
  protected
    function Selected: Integer; override;
    function Head: Integer; override;
    function Ready: Boolean; override;
  public
    procedure Mount(const Data: TBytes; SCL: Boolean; Drive: Integer = 0; ProfiMedia: Boolean = False; KDI: Boolean = False);
    function ReadPort(Port: Byte): Byte;
    procedure WritePort(Port, Value: Byte);
  end;

implementation

constructor TZXDisk.Create(const Data: TBytes; SCL: Boolean; ProfiMedia: Boolean; KDI: Boolean);
begin
  inherited Create;
  FSectorSize := 256;
  FSectorsPerTrack := 16;
  if (ProfiMedia or KDI) and not SCL and ((Length(Data) = 409600) or (Length(Data) = 819200)) then
  begin
    FProfiBoot := ProfiMedia;
    FSectorSize := 1024;
    FSectorsPerTrack := 5;
    FCylinders := 80;
    FHeads := Length(Data) div 409600;
    FData := Copy(Data);
    Exit;
  end;
  if SCL then
  begin
    if (Length(Data) < 9) or (TEncoding.ASCII.GetString(Data, 0, 8) <> 'SINCLAIR') or
      (Data[8] > 128) then
      raise EReadError.Create('Invalid SCL directory');
    var Count := Integer(Data[8]);
    var P := 9 + Count * 14;
    if P > Length(Data) then
      raise EReadError.Create('Truncated SCL directory');
    var Sectors := 0;
    for var i := 0 to Count - 1 do
      Inc(Sectors, Data[9 + i * 14 + 13]);
    var EndPos := P + Sectors * 256;
    if (Sectors > 2544) or ((Length(Data) <> EndPos) and (Length(Data) <> EndPos + 4)) then
      raise EReadError.Create('Invalid SCL payload size');
    if Length(Data) = EndPos + 4 then
    begin
      var Sum: Cardinal := 0;
      for var i := 0 to EndPos - 1 do
        Inc(Sum, Data[i]);
      var LE := Cardinal(Data[EndPos]) or (Cardinal(Data[EndPos + 1]) shl 8) or
        (Cardinal(Data[EndPos + 2]) shl 16) or (Cardinal(Data[EndPos + 3]) shl 24);
      var BE := Cardinal(Data[EndPos + 3]) or (Cardinal(Data[EndPos + 2]) shl 8) or
        (Cardinal(Data[EndPos + 1]) shl 16) or (Cardinal(Data[EndPos]) shl 24);

      // Both orders occur in existing SCL writers (ATARIN uses big endian).
      if (LE <> Sum) and (BE <> Sum) then
        raise EReadError.Create('Invalid SCL checksum');
    end;
    SetLength(FData, 655360);
    var Next := 16;
    for var i := 0 to Count - 1 do
    begin
      Move(Data[9 + i * 14], FData[i * 16], 14);
      FData[i * 16 + 14] := Next mod 16;
      FData[i * 16 + 15] := Next div 16;
      var Size := Integer(Data[9 + i * 14 + 13]) * 256;
      if Size > 0 then
        Move(Data[P], FData[Next * 256], Size);
      Inc(P, Size);
      Inc(Next, Size div 256);
    end;
    FData[$8E1] := Next mod 16;
    FData[$8E2] := Next div 16;
    FData[$8E3] := $16;
    FData[$8E4] := Count;
    var FreeSectors := 2560 - Next;
    FData[$8E5] := FreeSectors and 255;
    FData[$8E6] := FreeSectors shr 8;
    FData[$8E7] := $10;
    FData[$8F5] := Ord('R');
    FData[$8F6] := Ord('M');
  end
  else
    FData := Copy(Data);
  if (Length(FData) < 4096) or (Length(FData) > 86 * 2 * 4096) or ((Length(FData) mod 4096) <> 0) then
    raise EReadError.Create('TRD must contain complete 16-sector tracks');

  FHeads := 2;
  FCylinders := Length(FData) div 8192;
  case FData[$8E3] of
    $16:
      begin
        FHeads := 2;
        FCylinders := 80;
      end;
    $17:
      begin
        FHeads := 2;
        FCylinders := 40;
      end;
    $18:
      begin
        FHeads := 1;
        FCylinders := 80;
      end;
    $19:
      begin
        FHeads := 1;
        FCylinders := 40;
      end;
  end;
  if Length(FData) > FCylinders * FHeads * 4096 then
    raise EReadError.Create('TRD geometry/size mismatch');

  for var i := 0 to 127 do
  begin
    var P := i * 16;
    if FData[P] = 0 then
      Break;
    if FData[P] = 1 then
      Continue;
    var Start: Integer := FData[P + 15] * 16 + FData[P + 14];
    if (FData[P + 14] > 15) or (Start < 16) or (Start + FData[P + 13] > Length(FData) div 256) then
      raise EReadError.Create('TRD file exceeds disk bounds');
  end;
  SetLength(FData, FCylinders * FHeads * 4096);
end;

procedure TZXBetaDisk.Mount(const Data: TBytes; SCL: Boolean; Drive: Integer; ProfiMedia: Boolean; KDI: Boolean);
begin
  if not (Drive in [0..3]) then
    raise EArgumentOutOfRangeException.Create('Beta drive');
  AttachDisk(Drive, TZXDisk.Create(Data, SCL, ProfiMedia, KDI));
end;

function TZXBetaDisk.Selected: Integer;
begin
  Result := FControl and 3;
end;

function TZXBetaDisk.Head: Integer;
begin
  Result := Ord((FControl and $10) = 0);
end; // Beta's side line is inverted.

function TZXBetaDisk.Ready: Boolean;
begin
  Result := (FDisks[Selected] <> nil) and ((FControl and 4) <> 0);
end;

function TZXBetaDisk.ReadPort(Port: Byte): Byte;
begin
  case Port of
    $1F, $3F, $5F, $7F:
      Result := ReadChipRegister(Port shr 5);
    $FF:
      Result := Ord(FDRQ) * $40 or Ord(FINTRQ) * $80;
  else
    Result := $FF;
  end;
end;

procedure TZXBetaDisk.WritePort(Port, Value: Byte);
begin
  case Port of
    $1F, $3F, $5F, $7F:
      WriteChipRegister(Port shr 5, Value);
    $FF:
      begin
        var WasReady := Ready;
        var Old := FControl;
        FControl := Value;
        if FBusy and (((Old xor Value) and $13) <> 0) then
          Finish($10);
        if (Value and 4) = 0 then
        begin
          FBusy := False;
          FDRQ := False;
          FINTRQ := False;
          FPhase := fdcIdle;
          FTimer := 0;
          FFormatCRCWait := False;
          FError := 0;
          FTrack := 0;
          FTypeI := True;
        end
        else if (Old and 4) = 0 then
          Command(0);
        if ((FForce and 1) <> 0) and not WasReady and Ready then
          FINTRQ := True;
        if ((FForce and 2) <> 0) and WasReady and not Ready then
          FINTRQ := True;
      end;
  end;
end;

end.
