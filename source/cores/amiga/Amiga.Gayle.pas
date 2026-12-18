unit Amiga.Gayle;

interface

uses
  System.SysUtils, System.Classes, HW.ATA, Amiga.Disk;

type
  TGayle = class
  private
    FID, FBit, FEnable, FPending: Byte;
    FDisk: TATADisk;
    procedure Latch;
  public
    constructor Create(AGA: Boolean);
    destructor Destroy; override;
    procedure Attach(const Data: TBytes);
    procedure Reset;
    function IRQ: Boolean;
    function Read(A: Cardinal): Word;
    procedure Write(A: Cardinal; V: Word);
    procedure Transfer(const Field: TAmigaField; Loading: Boolean);
    property Disk: TATADisk read FDisk;
  end;

function HasRDB(const Prefix: TBytes): Boolean;

implementation

function LongBE(const Data: TBytes; P: Integer): Cardinal; inline;
begin
  Result := (Cardinal(Data[P]) shl 24) or (Data[P + 1] shl 16) or (Data[P + 2] shl 8) or Data[P + 3];
end;

function FindRDB(const Data: TBytes): Integer;
begin
  for var I := 0 to 15 do
  begin
    var P := 512 * I;
    if P + 512 > Length(Data) then
      Break;
    if LongBE(Data, P) <> $5244534B then
      Continue;
    var N := LongBE(Data, P + 4);
    if (N < 37) or (N > 128) or (LongBE(Data, P + 16) <> 512) then
      Continue;
    var Sum := UInt64(0);
    for var J := 0 to Integer(N) - 1 do
      Inc(Sum, LongBE(Data, P + 4 * J));
    if Cardinal(Sum) = 0 then
      Exit(P);
  end;
  Result := -1;
end;

function HasRDB(const Prefix: TBytes): Boolean;
begin
  Result := FindRDB(Prefix) >= 0;
end;

constructor TGayle.Create(AGA: Boolean);
begin
  inherited Create;
  FID := $D0 + Ord(AGA);
end;

destructor TGayle.Destroy;
begin
  FDisk.Free;
  inherited;
end;

procedure TGayle.Attach(const Data: TBytes);
begin
  var P := FindRDB(Data);
  if P < 0 then
    raise EReadError.Create('Expected an HDF with a valid 512-byte RDB.');
  var Heads := LongBE(Data, P + 72);
  var Sectors := LongBE(Data, P + 68);
  var Cylinders := LongBE(Data, P + 64);
  if (Heads = 0) or (Heads > 16) or (Sectors = 0) or (Sectors > 255) or (Cylinders = 0) or
    (UInt64(Heads) * Sectors * Cylinders > UInt64(Length(Data) div 512)) then
    raise EReadError.Create('Invalid ATA geometry.');
  var Disk := TATADisk.Create(Data, Heads, Sectors);
  FDisk.Free;
  FDisk := Disk;
  Reset;
end;

procedure TGayle.Reset;
begin
  FEnable := 0;
  FPending := 0;
  FBit := 0;
  if FDisk <> nil then
    FDisk.Reset;
end;

procedure TGayle.Latch;
begin
  if (FDisk <> nil) and FDisk.IRQ then
    FPending := FPending or $80;
end;

function TGayle.IRQ: Boolean;
begin
  Latch;
  Result := FEnable and FPending and $80 <> 0;
end;

function RegNumber(A: Cardinal): Integer;
begin
  A := A and $DFDF;
  if (A and $FFFC) = $1018 then
    Exit(14);
  if A < $20 then
    Exit(A shr 2);
  Result := -1;
end;

function TGayle.Read(A: Cardinal): Word;
begin
  var V := Byte(0);
  Latch;
  case A of
    $DE1000:
      if FBit < 8 then
      begin
        V := (FID shl FBit) and $80;
        Inc(FBit);
      end;
    $DA8000:
      if (FDisk <> nil) and FDisk.IRQ then
        V := $80;
    $DA9000:
      V := FPending;
    $DAA000:
      V := FEnable;
    $DA0000..$DA3FFF:
      begin
        if FDisk = nil then
          Exit($FFFF);
        var R := RegNumber(A);
        if R = 0 then
        begin
          var Data := FDisk.ReadData;
          Exit(Word((Data shl 8) or (Data shr 8)));
        end;
        V := FDisk.ReadReg(R);
      end;
  end;
  Result := (Word(V) shl 8) or $FF;
end;

procedure TGayle.Write(A: Cardinal; V: Word);
begin
  var Value := Byte(V shr 8);
  case A of
    $DE1000:
      FBit := 0;
    $DA9000:
      FPending := FPending and Value;
    $DAA000:
      FEnable := Value;
    $DA0000..$DA3FFF:
      if FDisk <> nil then
      begin
        var R := RegNumber(A);
        if R = 0 then
          FDisk.WriteData(Word((V shl 8) or (V shr 8)))
        else
          FDisk.WriteReg(R, Value);
      end;
  end;
  Latch;
end;

procedure TGayle.Transfer(const Field: TAmigaField; Loading: Boolean);
begin
  Field(FBit, 1);
  Field(FEnable, 1);
  Field(FPending, 1);
  if FDisk = nil then
    Exit;
  var Task := FDisk.Task;
  Field(Task, SizeOf(Task));
  var Changes: TBytes;
  if not Loading then
    Changes := FDisk.Changes;
  var Size := Integer(Length(Changes));
  Field(Size, SizeOf(Size));
  if (Size < 0) or (Size > 32768 * 516) or (Size mod 516 <> 0) then
    raise EReadError.Create('Invalid ATA disk changes.');
  if Loading then
    SetLength(Changes, Size);
  if Size > 0 then
    Field(Changes[0], Size);
  if Loading then
  begin
    FDisk.RestoreTask(Task);
    FDisk.RestoreChanges(Changes, True);
  end;
end;

end.

