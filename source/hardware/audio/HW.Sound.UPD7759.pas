unit HW.Sound.UPD7759;

interface

uses
  System.SysUtils;

type
  // Standalone mode. The address table is in units of two bytes.
  TUPD7759 = record
    Offset, Delay, Rate, Remaining, Step, Sample, RepeatOffset, Repeats: Integer;
    Busy, Started, LowNibble: Boolean;
    procedure Start(const ROM: TBytes; Bank: Integer; Command: Byte);
    procedure Advance(const ROM: TBytes; Bank, Clocks: Integer);
  end;

procedure Decode7759(Nibble: Integer; var Step, Sample: Integer);

implementation

uses
  System.Math;

procedure Decode7759(Nibble: Integer; var Step, Sample: Integer);
const
  Steps: array[0..15, 0..7] of SmallInt = (
    (0, 0, 1, 2, 3, 5, 7, 10), (0, 1, 2, 3, 4, 6, 8, 13),
    (0, 1, 2, 4, 5, 7, 10, 15), (0, 1, 3, 4, 6, 9, 13, 19),
    (0, 2, 3, 5, 8, 11, 15, 23), (0, 2, 4, 7, 10, 14, 19, 29),
    (0, 3, 5, 8, 12, 16, 22, 33), (1, 4, 7, 10, 15, 20, 29, 43),
    (1, 4, 8, 13, 18, 25, 35, 53), (1, 6, 10, 16, 22, 31, 43, 64),
    (2, 7, 12, 19, 27, 37, 51, 76), (2, 9, 16, 24, 34, 46, 64, 96),
    (3, 11, 19, 29, 41, 57, 79, 117), (4, 13, 24, 36, 50, 69, 96, 143),
    (4, 16, 29, 44, 62, 85, 118, 175), (6, 20, 36, 54, 76, 104, 144, 214));
  Adjust: array[0..7] of ShortInt = (-1, -1, 0, 0, 1, 2, 2, 3);
begin
  var Delta := Integer(Steps[Step, Nibble and 7]);
  if Nibble and 8 <> 0 then
    Delta := -Delta;
  Sample := EnsureRange(Sample + Delta, -32768, 32767);
  Step := EnsureRange(Step + Adjust[Nibble and 7], 0, 15);
end;

procedure TUPD7759.Start(const ROM: TBytes; Bank: Integer; Command: Byte);
begin
  if Busy or (Length(ROM) < $20000) then
    Exit;
  Bank := (Bank mod (Length(ROM) div $20000)) * $20000;
  if Command > ROM[Bank] then
    Exit;
  Self := Default(TUPD7759);
  var Index := Bank + 5 + Command * 2;
  Offset := ((Integer(ROM[Index]) shl 8) or ROM[Index + 1]) * 2 + 1;
  Delay := 290;
  Busy := True;
end;

procedure TUPD7759.Advance(const ROM: TBytes; Bank, Clocks: Integer);

  function Next: Byte;
  begin
    Result := ROM[Bank + (Offset and $1FFFF)];
    Offset := (Offset + 1) and $1FFFF;
  end;

begin
  if not Busy or (Length(ROM) < $20000) then
    Exit;
  Bank := (Bank mod (Length(ROM) div $20000)) * $20000;
  Dec(Delay, Clocks);
  while (Delay <= 0) and Busy do
  begin
    if Remaining > 0 then
    begin
      var Data := ROM[Bank + (Offset and $1FFFF)];
      if LowNibble then
        Decode7759(Data and 15, Step, Sample)
      else
        Decode7759(Data shr 4, Step, Sample);
      Dec(Remaining);
      if LowNibble or (Remaining = 0) then
        Next;
      LowNibble := not LowNibble and (Remaining > 0);
      Inc(Delay, Rate);
      Continue;
    end;
    if Repeats > 0 then
    begin
      Offset := RepeatOffset;
      Dec(Repeats);
    end;
    var Header := Next;
    case Header shr 6 of
      0:
        begin
          Busy := (Header <> 0) or not Started;
          Sample := 0;
          Step := 0;
          Inc(Delay, 1024 * (Header + 1));
        end;
      1, 2:
        begin
          Rate := 4 * (1 + (Header and 63));
          Remaining := 256;
          if Header >= $80 then
            Remaining := 1 + Integer(Next);
          Inc(Delay, 36);
        end;
      3:
        begin
          RepeatOffset := Offset;
          Repeats := (Header and 7) + 1;
          Inc(Delay, 36);
        end;
    end;
    Started := Started or (Header <> 0);
  end;
end;

end.

