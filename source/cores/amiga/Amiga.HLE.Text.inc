  // Embedded 3x5 fallback. Disk fonts use the guest's own TextFont bit stream.
  function Glyph(C: Char): Cardinal;
  const
    Alphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ.,:;!?-/+=()[]<>_';
    Patterns: array[1..53] of Cardinal = (
      $75557,$26227,$71747,$71717,$55711,$74717,$74757,$71111,$75757,$75717,
      $25755,$65656,$34443,$65556,$74647,$74644,$34553,$55755,$72227,$11152,
      $55655,$44447,$57755,$57775,$25552,$65644,$25553,$65655,$34216,$72222,
      $55557,$55552,$55775,$55255,$55222,$71247,$00002,$00024,$02020,$02024,
      $22202,$71202,$00700,$11244,$02720,$07070,$24442,$21112,$64446,$31113,
      $12421,$42124,$00007);
  begin
    var I := Pos(UpCase(C), Alphabet);
    if I = 0 then Exit(0);
    Result := Patterns[I];
  end;

  procedure DrawTextRP(RP: Cardinal; const Text: string);
  begin
    if (RP = 0) or not Valid(RP, 100) then Exit;
    var Font := LongAt(RP + 52);
    var X := Integer(SmallInt(Chip(RP + 36)));
    var Y := Integer(SmallInt(Chip(RP + 38)));
    for var C in Text do
    begin
      var Pattern := Glyph(C);
      var W := 8;
      var H := 8;
      var Baseline := 6;
      var Bits := Cardinal(0);
      var Offset := 0;
      var Modulo := 0;
      if (Font <> 0) and Valid(Font, 52) and (Ord(C) >= FChip[Font + 32]) and
        (Ord(C) <= FChip[Font + 33]) then
      begin
        var Loc := LongAt(Font + 40) + Cardinal(Ord(C) - FChip[Font + 32]) * 4;
        Bits := LongAt(Font + 34);
        Offset := Chip(Loc);
        W := Min(128, Integer(Chip(Loc + 2)));
        H := Min(128, Integer(Chip(Font + 20)));
        Modulo := Chip(Font + 38);
        Baseline := Chip(Font + 26);
      end;
      for var Row := 0 to H - 1 do
        for var Col := 0 to W - 1 do
        begin
          var Ink := False;
          if Bits <> 0 then
          begin
            var N := Cardinal(Row * Modulo + (Offset + Col) div 8);
            Ink := Valid(Bits, N + 1) and (FChip[Bits + N] and ($80 shr ((Offset + Col) and 7)) <> 0);
          end
          else if (Row >= 1) and (Row <= 5) and (Col < 6) then
            Ink := Pattern and (1 shl ((5 - Row) * 4 + 2 - Col div 2)) <> 0;
          if Ink or (FChip[RP + 28] and 1 <> 0) then
            Paint(RP, X + Col, Y + Row - Baseline, not Ink);
        end;
      Inc(X, W);
    end;
    PutChip(RP + 36, Word(X));
  end;
