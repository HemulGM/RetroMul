unit HW.ATA;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

type
  TATASector = array[0..511] of Byte;

  TATATask = packed record
    Error, Features, Count, Sector, Mid, High, Device, Status, Control, Command: Byte;
    Remaining, Position, Heads, Sectors: Integer;
    IRQ, Writing: Boolean;
    Buffer: TATASector;
  end;

  // Single ATA-2 device, programmed I/O. Words are returned on D15..D0.
  TATADisk = class
  private
    FImage: TBytes;
    FChanges: TDictionary<Integer, TATASector>;
    FInitialHeads, FInitialSectors: Integer;
    FDirty: Boolean;
    FTask: TATATask;
    function LBA: Cardinal;
    procedure Advance;
    procedure Identify;
    procedure Fail(Error: Byte);
    procedure Execute(Command: Byte);
    procedure NextSector;
    procedure FinishSector;
    function GetIRQ: Boolean;
  public
    constructor Create(const Image: TBytes; Heads, Sectors: Integer);
    destructor Destroy; override;
    procedure Reset;
    function ReadReg(Index: Integer): Byte;
    procedure WriteReg(Index: Integer; Value: Byte);
    function ReadData: Word;
    procedure WriteData(Value: Word);
    function Changes: TBytes;
    procedure RestoreChanges(const Data: TBytes; Dirty: Boolean);
    procedure RestoreTask(const Task: TATATask);
    property Task: TATATask read FTask;
    property IRQ: Boolean read GetIRQ;
    property Dirty: Boolean read FDirty;
  end;

implementation

const
  Ready = $50;
  DataRequest = 8;
  MaxChanges = 32768;

constructor TATADisk.Create(const Image: TBytes; Heads, Sectors: Integer);
begin
  inherited Create;
  if (Length(Image) < 512) or (Length(Image) mod 512 <> 0) or (Length(Image) > $7FFFFE00) or
    (Heads < 1) or (Heads > 16) or (Sectors < 1) or (Sectors > 255) then
    raise EArgumentException.Create('Invalid ATA geometry.');
  FChanges := TDictionary<Integer, TATASector>.Create;
  FImage := Image;
  FInitialHeads := Heads;
  FInitialSectors := Sectors;
  Reset;
end;

destructor TATADisk.Destroy;
begin
  FChanges.Free;
  inherited;
end;

procedure TATADisk.Reset;
begin
  FTask := Default(TATATask);
  FTask.Status := Ready;
  FTask.Count := 1;
  FTask.Sector := 1;
  FTask.Error := 1;
  FTask.Device := $A0;
  FTask.Heads := FInitialHeads;
  FTask.Sectors := FInitialSectors;
end;

function TATADisk.GetIRQ: Boolean;
begin
  Result := FTask.IRQ and (FTask.Control and 2 = 0);
end;

function TATADisk.LBA: Cardinal;
begin
  var Head := FTask.Device and 15;
  var Cylinder := (FTask.High shl 8) or FTask.Mid;
  if FTask.Device and $40 <> 0 then
    Exit((Head shl 24) or (Cylinder shl 8) or FTask.Sector);
  if (Head >= FTask.Heads) or (FTask.Sector = 0) or (FTask.Sector > FTask.Sectors) then
    Exit(High(Cardinal));
  Result := (Cylinder * FTask.Heads + Head) * FTask.Sectors + FTask.Sector - 1;
end;

procedure TATADisk.Advance;
begin
  var Next := LBA + 1;
  if FTask.Device and $40 <> 0 then
  begin
    FTask.Sector := Byte(Next);
    FTask.Mid := Byte(Next shr 8);
    FTask.High := Byte(Next shr 16);
    FTask.Device := (FTask.Device and $F0) or ((Next shr 24) and 15);
  end
  else
  begin
    FTask.Sector := Next mod Cardinal(FTask.Sectors) + 1;
    Next := Next div Cardinal(FTask.Sectors);
    FTask.Device := (FTask.Device and $F0) or (Next mod Cardinal(FTask.Heads));
    Next := Next div Cardinal(FTask.Heads);
    FTask.Mid := Byte(Next);
    FTask.High := Byte(Next shr 8);
  end;
end;

procedure TATADisk.Identify;

  procedure Put(N: Integer; Value: Word);
  begin
    FTask.Buffer[2 * N] := Byte(Value);
    FTask.Buffer[2 * N + 1] := Value shr 8;
  end;

  procedure PutText(N, Count: Integer; const Text: string);
  begin
    var Padded := Text.PadRight(Count);
    for var I := 0 to Count div 2 - 1 do
      Put(N + I, (Ord(Padded[I * 2 + 1]) shl 8) or Ord(Padded[I * 2 + 2]));
  end;

begin
  FillChar(FTask.Buffer, SizeOf(FTask.Buffer), 0);
  var Total := Length(FImage) div 512;
  var Cylinders := Total div (FTask.Heads * FTask.Sectors);
  if Cylinders > 65535 then
    Cylinders := 65535;
  Put(0, $0040);
  Put(1, Cylinders);
  Put(3, FTask.Heads);
  Put(6, FTask.Sectors);
  PutText(10, 20, 'RM000000000000000001');
  PutText(23, 8, '1.0');
  PutText(27, 40, 'RetroMul ATA disk');
  Put(49, $0200);
  Put(53, 1);
  Put(54, Cylinders);
  Put(55, FTask.Heads);
  Put(56, FTask.Sectors);
  var Capacity := Cylinders * FTask.Heads * FTask.Sectors;
  Put(57, Word(Capacity));
  Put(58, Capacity shr 16);
  Put(60, Word(Total));
  Put(61, Total shr 16);
  FTask.Status := Ready or DataRequest;
  FTask.IRQ := True;
end;

procedure TATADisk.Fail(Error: Byte);
begin
  FTask.Status := Ready or 1;
  FTask.Error := Error;
  FTask.IRQ := True;
  FTask.Remaining := 0;
end;

procedure TATADisk.NextSector;
begin
  var Block := LBA;
  if Block >= Cardinal(Length(FImage) div 512) then
  begin
    Fail($10);
    Exit;
  end;
  if not FTask.Writing then
  begin
    if not FChanges.TryGetValue(Block, FTask.Buffer) then
      Move(FImage[Block * 512], FTask.Buffer, 512);
    FTask.IRQ := True;
  end;
  FTask.Status := Ready or DataRequest;
end;

procedure TATADisk.FinishSector;
begin
  FTask.Position := 0;
  FTask.Status := Ready;
  if FTask.Command = $EC then
    Exit;
  if FTask.Writing then
  begin
    if (FChanges.Count >= MaxChanges) and not FChanges.ContainsKey(LBA) then
    begin
      Fail($04);
      Exit;
    end;
    FChanges.AddOrSetValue(LBA, FTask.Buffer);
    FDirty := True;
    FTask.IRQ := True;
  end;
  Dec(FTask.Remaining);
  FTask.Count := Byte(FTask.Remaining);
  if FTask.Remaining > 0 then
  begin
    Advance;
    NextSector;
  end;
end;

procedure TATADisk.Execute(Command: Byte);
begin
  FTask.Command := Command;
  FTask.Status := Ready;
  FTask.Error := 0;
  FTask.IRQ := False;
  FTask.Position := 0;
  FTask.Writing := False;
  FTask.Remaining := 0;
  case Command of
    $10..$1F, $70..$7F, $E7:
      FTask.IRQ := True;
    $20, $21, $30, $31:
      begin
        FTask.Writing := Command and $10 <> 0;
        FTask.Remaining := FTask.Count;
        if FTask.Remaining = 0 then
          FTask.Remaining := 256;
        NextSector;
      end;
    $90:
      begin
        Reset;
        FTask.IRQ := True;
      end;
    $91:
      if FTask.Count = 0 then
        Fail(4)
      else
      begin
        FTask.Sectors := FTask.Count;
        FTask.Heads := (FTask.Device and 15) + 1;
        FTask.IRQ := True;
      end;
    $EC:
      Identify;
    $EF:
      if FTask.Features = 3 then
        FTask.IRQ := True
      else
        Fail(4);
  else
    Fail(4);
  end;
end;

function TATADisk.ReadReg(Index: Integer): Byte;
begin
  if FTask.Device and $10 <> 0 then
    Exit(0);
  case Index of
    1:
      Result := FTask.Error;
    2:
      Result := FTask.Count;
    3:
      Result := FTask.Sector;
    4:
      Result := FTask.Mid;
    5:
      Result := FTask.High;
    6:
      Result := FTask.Device;
    7, 14:
      begin
        Result := FTask.Status;
        if Index = 7 then
          FTask.IRQ := False;
      end;
  else
    Result := $FF;
  end;
end;

procedure TATADisk.WriteReg(Index: Integer; Value: Byte);
begin
  if Index = 14 then
  begin
    if (FTask.Control and 4 <> 0) and (Value and 4 = 0) then
      Reset;
    FTask.Control := Value;
    if Value and 4 <> 0 then
      FTask.Status := $80;
    Exit;
  end;
  if Index = 6 then
    FTask.Device := Value;
  if (FTask.Device and $10 <> 0) or (FTask.Control and 4 <> 0) then
    Exit;
  case Index of
    1:
      FTask.Features := Value;
    2:
      FTask.Count := Value;
    3:
      FTask.Sector := Value;
    4:
      FTask.Mid := Value;
    5:
      FTask.High := Value;
    7:
      Execute(Value);
  end;
end;

function TATADisk.ReadData: Word;
begin
  if FTask.Writing or (FTask.Status and DataRequest = 0) or (FTask.Device and $10 <> 0) then
    Exit($FFFF);
  Result := FTask.Buffer[FTask.Position] or (Word(FTask.Buffer[FTask.Position + 1]) shl 8);
  Inc(FTask.Position, 2);
  if FTask.Position = 512 then
    FinishSector;
end;

procedure TATADisk.WriteData(Value: Word);
begin
  if not FTask.Writing or (FTask.Status and DataRequest = 0) or (FTask.Device and $10 <> 0) then
    Exit;
  FTask.Buffer[FTask.Position] := Byte(Value);
  FTask.Buffer[FTask.Position + 1] := Value shr 8;
  Inc(FTask.Position, 2);
  if FTask.Position = 512 then
    FinishSector;
end;

function TATADisk.Changes: TBytes;
begin
  var Keys := FChanges.Keys.ToArray;
  TArray.Sort<Integer>(Keys);
  SetLength(Result, Length(Keys) * 516);
  for var I := 0 to High(Keys) do
  begin
    var Sector := FChanges[Keys[I]];
    Move(Keys[I], Result[I * 516], 4);
    Move(Sector, Result[I * 516 + 4], 512);
  end;
end;

procedure TATADisk.RestoreChanges(const Data: TBytes; Dirty: Boolean);
begin
  if (Length(Data) mod 516 <> 0) or (Length(Data) div 516 > MaxChanges) then
    raise EReadError.Create('Invalid ATA disk changes.');
  var NewChanges := TDictionary<Integer, TATASector>.Create;
  try
    for var I := 0 to Length(Data) div 516 - 1 do
    begin
      var Block: Integer;
      var Sector: TATASector;
      Move(Data[I * 516], Block, 4);
      if (Block < 0) or (Block >= Length(FImage) div 512) or NewChanges.ContainsKey(Block) then
        raise EReadError.Create('Invalid ATA disk changes.');
      Move(Data[I * 516 + 4], Sector, 512);
      NewChanges.Add(Block, Sector);
    end;
    FChanges.Free;
    FChanges := NewChanges;
    NewChanges := nil;
    FDirty := Dirty;
  finally
    NewChanges.Free;
  end;
end;

procedure TATADisk.RestoreTask(const Task: TATATask);
begin
  if (Task.Sectors < 1) or (Task.Sectors > 255) or (Task.Heads < 1) or (Task.Heads > 16)
    or Odd(Task.Position) or (Cardinal(Task.Position) > 510) or (Cardinal(Task.Remaining) > 256) then
    raise EReadError.Create('Invalid ATA state.');
  FTask := Task;
  if (Task.Status and DataRequest <> 0) and (Task.Command <> $EC) and
    ((Task.Remaining < 1) or (LBA >= Cardinal(Length(FImage) div 512))) then
    raise EReadError.Create('Invalid ATA state.');
end;

end.

