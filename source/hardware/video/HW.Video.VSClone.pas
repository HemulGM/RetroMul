unit HW.Video.VSClone;

interface

uses
  System.SysUtils, System.UITypes, Core.Snapshots;

type
  TVSCloneVideo = class
  private
    FCHR: TBytes;
    FColors: array[0..127] of TAlphaColor;
    FNames: array[0..2047] of Byte;
    FPalette: array[0..31] of Byte;
    FOAM, FNext: array[0..255] of Byte;
    FControl, FX, FIndex, FBuffer: Byte;
    FAddress: Word;
    FSecond: Boolean;
    function Pattern(A, X: Integer): Byte; inline;
    procedure Increment;
  public
    Line: Integer;
    constructor Create(const CHR, HighPROM, LowPROM: TBytes);
    procedure Reset;
    function Read(Reg: Word): Byte;
    procedure Write(Reg: Word; V: Byte);
    function VBlank: Boolean;
    procedure Render(const Pixels: TArray<TAlphaColor>);
    procedure SerializeState(State: TStateArchive);
  end;

implementation

constructor TVSCloneVideo.Create(const CHR, HighPROM, LowPROM: TBytes);
begin
  inherited Create;
  FCHR := CHR;
  for var I := 0 to 127 do
  begin
    var A := I or $80;
    var D := ((HighPROM[A] and 15) shl 4) or (LowPROM[A] and 15);
    var V := 0;
    for var Bit := 0 to 7 do
      V := (V shl 1) or ((D shr Bit) and 1);
    FColors[I] := $FF000000 or Cardinal(((V shr 5) * 255 div 7) shl 16) or
      Cardinal((((V shr 2) and 7) * 255 div 7) shl 8) or Cardinal((V and 3) * 85);
  end;
end;

procedure TVSCloneVideo.Reset;
begin
  FControl := 0;
  FSecond := False;
  FIndex := 0;
  FX := 0;
  FAddress := 0;
  FBuffer := 0;
  Line := 0;
end;

procedure TVSCloneVideo.Increment;
begin
  FAddress := (FAddress + 1 + 31 * Ord(FControl and 4 <> 0)) and $3FFF;
end;

function TVSCloneVideo.Read(Reg: Word): Byte;
begin
  Result := $FF;
  case Reg and 7 of
    2:
      if (Line < 31) or (Line >= 239) then
        Result := $BF;
    4:
      Result := FNext[FIndex];
    7:
      begin
        Result := FBuffer;
        if FAddress < $2000 then
          FBuffer := FCHR[$2000 + FAddress]
        else
          FBuffer := FNames[FAddress and $7FF];
        if FAddress >= $3F00 then
          Result := FPalette[FAddress and 31];
        Increment;
      end;
  end;
end;

procedure TVSCloneVideo.Write(Reg: Word; V: Byte);
begin
  case Reg and 7 of
    0:
      FControl := V and $85;
    4:
      begin
        FNext[FIndex] := V;
        FIndex := Byte(FIndex + 1);
      end;
    5, 6:
      begin
        if Odd(Reg) then
        begin
          if not FSecond then
            FX := V;
        end
        else if FSecond then
          FAddress := (FAddress and $3F00) or V
        else
          FAddress := (FAddress and 255) or ((V and $3F) shl 8);
        FSecond := not FSecond;
      end;
    7:
      begin
        if FAddress >= $3F00 then
        begin
          FPalette[FAddress and 31] := V and 63;
          if FAddress and 3 = 0 then
            FPalette[(FAddress and 31) xor 16] := V and 63;
        end
        else if FAddress >= $2000 then
          FNames[FAddress and $7FF] := V;
        Increment;
      end;
  end;
end;

function TVSCloneVideo.VBlank: Boolean;
begin
  FOAM := FNext;
  FillChar(FNext, SizeOf(FNext), 0);
  Result := FControl and $80 <> 0;
end;

function TVSCloneVideo.Pattern(A, X: Integer): Byte;
begin
  Result := ((FCHR[A] shr X) and 1) or (((FCHR[A + 8] shr X) and 1) shl 1);
end;

procedure TVSCloneVideo.Render(const Pixels: TArray<TAlphaColor>);
var
  Opaque, Taken: array[0..255] of Boolean;
begin
  var Scroll := Integer(FX);
  if Line >= 31 then
    Inc(Scroll, (FControl and 1) shl 8);
  var Offset := Line * 256;
  FillChar(Taken, SizeOf(Taken), 0);
  for var X := 0 to 255 do
  begin
    var SX := X + Scroll;
    var Base := (SX and 256) shl 2;
    var Tile := FNames[Base + (Line shr 3) * 32 + ((SX shr 3) and 31)];
    var P := Pattern($1000 + Tile * 16 + (Line and 7), 7 - (SX and 7));
    Opaque[X] := P <> 0;
    if P <> 0 then
    begin
      var Attr := FNames[Base + $3C0 + (Line shr 5) * 8 + ((SX shr 5) and 7)];
      var Shift := ((Line shr 2) and 4) or ((SX shr 3) and 2);
      P := P or (((Attr shr Shift) and 3) shl 2);
    end;
    Pixels[Offset + X] := FColors[FPalette[P] and 63];
  end;
  for var I := 0 to 63 do
  begin
    var A := I * 4;
    var Row := Line - FOAM[A] - 1;
    if (Row < 0) or (Row > 7) then
      Continue;
    var Flags := FOAM[A + 2];
    if Flags and $80 <> 0 then
      Row := Row xor 7;
    for var J := 0 to 7 do
    begin
      var X := FOAM[A + 3] + J;
      if (X < 8) or (X >= 250) or Taken[X] then
        Continue;
      var P := Pattern(FOAM[A + 1] * 16 + Row, J xor (7 * Ord(Flags and $40 = 0)));
      if P = 0 then
        Continue;
      Taken[X] := True;
      if Opaque[X] and (Flags and $20 <> 0) then
        Continue;
      Pixels[Offset + X] := FColors[64 + (FPalette[16 + 4 * (Flags and 3) + P] and 63)];
    end;
  end;
end;

procedure TVSCloneVideo.SerializeState(State: TStateArchive);
begin
  State.Field(FNames, SizeOf(FNames));
  State.Field(FPalette, SizeOf(FPalette));
  State.Field(FOAM, SizeOf(FOAM));
  State.Field(FNext, SizeOf(FNext));
  State.Field(FControl, 1);
  State.Field(FX, 1);
  State.Field(FIndex, 1);
  State.Field(FBuffer, 1);
  State.Field(FAddress, 2);
  State.Field(FSecond, 1);
  FAddress := FAddress and $3FFF;
end;

end.

