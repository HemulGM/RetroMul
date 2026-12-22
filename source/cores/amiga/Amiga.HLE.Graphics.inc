  function RasterSize(W, H: Cardinal): Cardinal;
  begin
    if (W = 0) or (W > 2048) or (H = 0) or (H > 2048) then
      Exit(0);
    Result := ((W + 15) shr 4) * 2 * H;
  end;

  procedure InitBitmap(BM, Depth, W, H: Cardinal);
  begin
    if (BM = 0) or not Valid(BM, 40) or (Depth > 8) or (RasterSize(W, H) = 0) then
      Exit;
    FillChar(FChip[BM], 40, 0);
    PutChip(BM, ((W + 15) shr 4) * 2);
    PutChip(BM + 2, H);
    FChip[BM + 5] := Depth;
  end;

  function NewBitmap(W, H, Depth: Cardinal): Cardinal;
  begin
    Result := 0;
    var N := RasterSize(W, H);
    if (N = 0) or (Depth = 0) or (Depth > 8) then
      Exit;
    Result := Allocate(40 + N * Depth, True);
    if Result = 0 then
      Exit;
    InitBitmap(Result, Depth, W, H);
    for var I := 0 to Integer(Depth) - 1 do
      PutLong(Result + 8 + Cardinal(4 * I), Result + 40 + Cardinal(I) * N);
  end;

  procedure InitRP(RP, BM: Cardinal);
  begin
    if (RP = 0) or not Valid(RP, 100) then
      Exit;
    FillChar(FChip[RP], 100, 0);
    PutLong(RP + 4, BM);
    FChip[RP + 24] := $FF;
    FChip[RP + 25] := 1;
    FChip[RP + 28] := 1;
    PutChip(RP + 34, $FFFF);
    PutChip(RP + 58, 8);
    PutChip(RP + 60, 8);
    PutChip(RP + 62, 6);
  end;

  // Planar pixels, most significant bit leftmost. Plane 0 is the low bit.
  function Pixel(BM: Cardinal; X, Y, Pen, Mask: Integer): Integer;
  begin
    Result := -1;
    if (BM = 0) or not Valid(BM, 40) or (X < 0) or (Y < 0) or
      (X >= Chip(BM) * 8) or (Y >= Chip(BM + 2)) then
      Exit;
    var Offset := Cardinal(Y) * Chip(BM) + Cardinal(X shr 3);
    var Bit := Byte($80 shr (X and 7));
    Result := 0;
    for var I := 0 to Min(8, Integer(FChip[BM + 5])) - 1 do
    begin
      var Plane := LongAt(BM + 8 + Cardinal(4 * I));
      if Plane = $FFFFFFFF then
        Result := Result or (1 shl I)
      else if (Plane <> 0) and Valid(Plane, Offset + 1) then
      begin
        var Addr := Plane + Offset;
        if FChip[Addr] and Bit <> 0 then
          Result := Result or (1 shl I);
        if Mask and (1 shl I) <> 0 then
          if Pen and (1 shl I) <> 0 then
            FChip[Addr] := FChip[Addr] or Bit
          else
            FChip[Addr] := FChip[Addr] and not Bit;
      end;
    end;
  end;

  function Paint(RP: Cardinal; X, Y: Integer; Background: Boolean = False): Integer;
  begin
    Result := -1;
    if not Valid(RP, 100) or (RP = 0) then
      Exit;
    var BM := LongAt(RP + 4);
    var Mode := FChip[RP + 28];
    var Pen := Integer(FChip[RP + 25 + Cardinal(Ord(Background xor (Mode and 4 <> 0)))]);
    if Mode and 2 <> 0 then
      Pen := not Pixel(BM, X, Y, 0, 0);
    if Pixel(BM, X, Y, Pen, FChip[RP + 24]) >= 0 then
      Result := 0;
  end;

  procedure FillRP(RP: Cardinal; X, Y, Right, Bottom: Integer; Pen: Integer);
  begin
    if not Valid(RP, 100) or (RP = 0) then
      Exit;
    var BM := LongAt(RP + 4);
    if (BM = 0) or not Valid(BM, 40) then
      Exit;
    Right := Min(Right, Min(2048, Chip(BM) * 8) - 1);
    Bottom := Min(Bottom, Min(2048, Integer(Chip(BM + 2))) - 1);
    for var Row := Max(0, Y) to Bottom do
      for var Col := Max(0, X) to Right do
        if Pen < 0 then
          Paint(RP, Col, Row)
        else
          Pixel(BM, Col, Row, Pen, FChip[RP + 24]);
  end;

  procedure DrawLine(RP: Cardinal; X, Y: Integer);
  begin
    var Left := Integer(SmallInt(Chip(RP + 36)));
    var Top := Integer(SmallInt(Chip(RP + 38)));
    var DX := Abs(X - Left);
    var DY := -Abs(Y - Top);
    var Err := DX + DY;
    while True do
    begin
      Paint(RP, Left, Top);
      if (Left = X) and (Top = Y) then
        Break;
      var E := Err * 2;
      if E >= DY then
      begin
        Inc(Err, DY);
        Inc(Left, Sign(X - Left));
      end;
      if E <= DX then
      begin
        Inc(Err, DX);
        Inc(Top, Sign(Y - Top));
      end;
    end;
    PutChip(RP + 36, Word(X));
    PutChip(RP + 38, Word(Y));
  end;

  procedure ShowBitmap(BM: Cardinal);
  begin
    if (BM = 0) or not Valid(BM, 40) then
      Exit;
    var Depth := Min(IfThen(FModel = A1200, 8, 6), Integer(FChip[BM + 5]));
    if K.CopperList = 0 then
      K.CopperList := Allocate(128, True);
    if K.CopperList = 0 then
      Exit;
    var P := K.CopperList;
    var Hires := Chip(BM) >= 80;
    for var I := 0 to Depth - 1 do
    begin
      var Plane := LongAt(BM + 8 + Cardinal(I * 4));
      PutChip(P, $E0 + 4 * I);
      PutChip(P + 2, Plane shr 16);
      PutChip(P + 4, $E2 + 4 * I);
      PutChip(P + 6, Word(Plane));
      Inc(P, 8);
    end;
    PutLong(P, $FFFFFFFE);
    SetPointer($80, K.CopperList);
    WriteCustom($8E, $2C81);
    WriteCustom($90, Word(((44 + Min(Integer(Chip(BM + 2)), 256)) shl 8) or $C1));
    WriteCustom($92, IfThen(Hires, $3C, $38));
    WriteCustom($94, IfThen(Hires, $D4, $D0));
    WriteCustom($100, $200 or ((Depth and 7) shl 12) or (Ord(Depth = 8) shl 4) or (Ord(Hires) shl 15));
    WriteCustom($102, 0);
    WriteCustom($108, Word(Integer(Chip(BM)) - IfThen(Hires, 80, 40)));
    WriteCustom($10A, S.Reg[$84]);
    WriteCustom($96, $8380);
    WriteCustom($88, 0);
  end;

  procedure ChangeColor(Index, Value: Cardinal);
  begin
    if Index < 32 then
      WriteCustom($180 + 2 * Index, Value and $FFF);
  end;

  procedure Blit(LVO: Word);
  begin
    var Src := S.CPU.AddressRegisters[0];
    var Dest := S.CPU.AddressRegisters[1];
    if LVO = 552 then
      Src := LongAt(Src + 4);
    if LVO <> 30 then
      Dest := LongAt(Dest + 4);
    var W := Integer(Word(S.CPU.DataRegisters[4]));
    var H := Integer(Word(S.CPU.DataRegisters[5]));
    if (W > 2048) or (H > 2048) or (Src = 0) or (Dest = 0) then
      Exit;
    var Mask := 255;
    if LVO = 30 then
      Mask := Byte(S.CPU.DataRegisters[7]);
    var Op := S.CPU.DataRegisters[6];
    var SX := Integer(SmallInt(S.CPU.DataRegisters[0]));
    var SY := Integer(SmallInt(S.CPU.DataRegisters[1]));
    var DX := Integer(SmallInt(S.CPU.DataRegisters[2]));
    var DY := Integer(SmallInt(S.CPU.DataRegisters[3]));
    for var Row := 0 to H - 1 do
      for var Col := 0 to W - 1 do
      begin
        var X := IfThen(DX > SX, W - 1 - Col, Col);
        var Y := IfThen(DY > SY, H - 1 - Row, Row);
        var B := Pixel(Src, X + SX, Y + SY, 0, 0);
        if B < 0 then
          Continue;
        var C := Pixel(Dest, X + DX, Y + DY, 0, 0);
        var V := 0;
        if Op and $10 <> 0 then V := V or (not B and not C);
        if Op and $20 <> 0 then V := V or (not B and C);
        if Op and $40 <> 0 then V := V or (B and not C);
        if Op and $80 <> 0 then V := V or (B and C);
        Pixel(Dest, X + DX, Y + DY, V, Mask);
      end;
    if LVO = 30 then
      S.CPU.DataRegisters[0] := Min(8, Integer(Byte(Chip(Dest + 4))));
  end;

  {$I Amiga.HLE.Text.inc}

  procedure GraphicsCall(LVO: Word);
  begin
    var A0 := S.CPU.AddressRegisters[0];
    var RP := S.CPU.AddressRegisters[1];
    var D0 := S.CPU.DataRegisters[0];
    var D1 := S.CPU.DataRegisters[1];
    var D2 := S.CPU.DataRegisters[2];
    var D3 := S.CPU.DataRegisters[3];
    var X := Integer(SmallInt(D0));
    var Y := Integer(SmallInt(D1));
    S.CPU.DataRegisters[0] := 0;
    case LVO of
      30, 552, 606:
        begin
          S.CPU.DataRegisters[0] := D0;
          Blit(LVO);
        end;
      36: // BltTemplate. A zero bit only draws in JAM2 mode.
        begin
          var W := Integer(Word(S.CPU.DataRegisters[4]));
          var H := Integer(Word(S.CPU.DataRegisters[5]));
          var RowBytes := Integer(Word(D1));
          if not Valid(RP, 100) or (X < 0) or (W > 2048) or (H > 2048) or
            (X + W > RowBytes * 8) or not Valid(A0, Cardinal(RowBytes * H)) then Exit;
          for var Row := 0 to H - 1 do
            for var Col := 0 to W - 1 do
            begin
              var B := FChip[A0 + Cardinal(Row * RowBytes + ((X + Col) shr 3))];
              var Clear := (B and ($80 shr ((X + Col) and 7))) = 0;
              if not Clear or (FChip[RP + 28] and 1 <> 0) then
                Paint(RP, SmallInt(D2) + Col, SmallInt(D3) + Row, Clear);
            end;
        end;
      42:
        if Valid(RP, 100) then
        begin
          var Top := Integer(SmallInt(Chip(RP + 38))) - Chip(RP + 62);
          FillRP(RP, SmallInt(Chip(RP + 36)), Top, 2047, Top + Chip(RP + 58) - 1, FChip[RP + 26]);
        end;
      48: FillRP(RP, 0, 0, 2047, 2047, 0);
      54: S.CPU.DataRegisters[0] := Word(D0) * 8;
      60:
        if Valid(A0, D0) and (D0 <= 4096) then
        begin
          var Text: AnsiString;
          SetString(Text, PAnsiChar(@FChip[A0]), D0);
          DrawTextRP(RP, string(Text));
        end;
      66:
        if Valid(A0, 52) then
        begin
          PutLong(RP + 52, A0);
          PutChip(RP + 58, Chip(A0 + 20));
          PutChip(RP + 60, Chip(A0 + 24));
          PutChip(RP + 62, Chip(A0 + 26));
        end;
      210, 216:
        if (RP <> 0) and Valid(RP, 40) then
        begin
          var VP := RP;
          if LVO = 210 then VP := LongAt(RP);
          if (VP = 0) or not Valid(VP, 40) or not Valid(LongAt(VP + 36), 12) or
            (LongAt(VP + 36) = 0) then S.CPU.DataRegisters[0] := 1;
        end;
      336:
        if (Word(D0) <= 1024) and Valid(A0, Cardinal(Word(D0)) * 4) and Valid(RP, 100) then
          for var I := 1 to Word(D0) do
          begin
            DrawLine(RP, SmallInt(Chip(A0)), SmallInt(Chip(A0 + 2)));
            Inc(A0, 4);
          end;
      360: if (RP <> 0) and Valid(RP, 18) then FillChar(FChip[RP], 18, 0);
      396: // ScrollRaster, copying in overlap-safe order.
        if (RP <> 0) and Valid(RP, 100) then
        begin
          var BM := LongAt(RP + 4);
          var Left := Max(0, Integer(SmallInt(D2)));
          var Top := Max(0, Integer(SmallInt(D3)));
          var Right := Min(2047, Integer(SmallInt(S.CPU.DataRegisters[4])));
          var Bottom := Min(2047, Integer(SmallInt(S.CPU.DataRegisters[5])));
          for var Row := Top to Bottom do
            for var Col := Left to Right do
            begin
              var U := IfThen(X < 0, Right + Left - Col, Col);
              var V := IfThen(Y < 0, Bottom + Top - Row, Row);
              var Pen := Integer(FChip[RP + 26]);
              if InRange(U + X, Left, Right) and InRange(V + Y, Top, Bottom) then
                Pen := Pixel(BM, U + X, V + Y, 0, 0);
              if Pen >= 0 then Pixel(BM, U, V, Pen, FChip[RP + 24]);
            end;
        end;
      468:
        if (A0 <> 0) and Valid(A0, 8) then
        begin
          PutLong(A0, RP);
          PutLong(A0 + 4, D0);
          S.CPU.DataRegisters[0] := A0;
        end;
      228, 456, 462: ; // software operations are synchronous
      192:
        for var I := 0 to Min(32, Integer(Word(D0))) - 1 do
          ChangeColor(I, Chip(RP + Cardinal(I * 2)));
      198: InitRP(RP, 0);
      204: if (A0 <> 0) and Valid(A0, 40) then FillChar(FChip[A0], 40, 0);
      222:
        begin
          PutLong(GraphicsBase + 34, RP);
          if RP <> 0 then
            ShowBitmap(LongAt(LongAt(LongAt(RP) + 36) + 4))
          else
            WriteCustom($100, 0);
        end;
      234: FillRP(RP, 0, 0, 2047, 2047, Byte(D0));
      240:
        begin
          PutChip(RP + 36, Word(X));
          PutChip(RP + 38, Word(Y));
        end;
      246: DrawLine(RP, X, Y);
      270, 402:
        begin
          K.Tasks[K.Current].Wake := S.Frame + 1;
          K.Switch := True;
        end;
      288, 852:
        begin
          var Shift := IfThen(LVO = 852, 28, 0);
          ChangeColor(D0, (((D1 shr Shift) and 15) shl 8) or (((D2 shr Shift) and 15) shl 4) or ((D3 shr Shift) and 15));
        end;
      300:
        begin
          var N := D0;
          if D1 and 2 <> 0 then N := (D0 shr 16) * Word(D0);
          if Valid(RP, N) and (RP <> 0) then
            FillChar(FChip[RP], N, 0);
        end;
      306: FillRP(RP, X, Y, SmallInt(D2), SmallInt(D3), -1);
      318: S.CPU.DataRegisters[0] := Cardinal(Pixel(LongAt(RP + 4), X, Y, 0, 0));
      324: S.CPU.DataRegisters[0] := Cardinal(Paint(RP, X, Y));
      342, 348, 354:
        if Valid(RP, 100) then
          FChip[RP + 25 + Cardinal(Ord(LVO = 348) + Ord(LVO = 354) * 3)] := Byte(D0);
      384: S.CPU.DataRegisters[0] := FY;
      390: InitBitmap(A0, D0, D1, D2);
      492: S.CPU.DataRegisters[0] := Allocate(RasterSize(D0, D1), False);
      498, 576, 924: ReleaseBlock(A0);
      570:
        if D0 <= 256 then
        begin
          var CM := Allocate(64 + D0 * 2, True);
          if CM <> 0 then
          begin
            PutChip(CM + 2, D0);
            PutLong(CM + 4, CM + 64);
          end;
          S.CPU.DataRegisters[0] := CM;
        end;
      582:
        if D0 < Chip(A0 + 2) then
          S.CPU.DataRegisters[0] := Chip(LongAt(A0 + 4) + D0 * 2)
        else
          S.CPU.DataRegisters[0] := $FFFFFFFF;
      630:
        if D0 < Chip(A0 + 2) then
          PutChip(LongAt(A0 + 4) + D0 * 2, ((D1 and 15) shl 8) or ((D2 and 15) shl 4) or (D3 and 15));
      810: if Valid(RP, 100) then FillRP(RP, X, Y, SmallInt(D2), SmallInt(D3), FChip[RP + 26]);
      858, 864, 870:
        if Valid(A0, 100) then
          S.CPU.DataRegisters[0] := FChip[A0 + 25 + Cardinal(Ord(LVO = 864) + Ord(LVO = 870) * 3)];
      894:
        if Valid(RP, 100) then
        begin
          FChip[RP + 25] := Byte(D0);
          FChip[RP + 26] := Byte(D1);
          FChip[RP + 28] := Byte(D2);
        end;
      918: S.CPU.DataRegisters[0] := NewBitmap(D0, D1, D2);
      942: ShowBitmap(RP);
      960:
        if Valid(A0, 40) then
          case D1 of
            0: S.CPU.DataRegisters[0] := Chip(A0) * 8;
            1: S.CPU.DataRegisters[0] := Chip(A0 + 2);
            2: S.CPU.DataRegisters[0] := FChip[A0 + 5];
            3: S.CPU.DataRegisters[0] := FChip[A0 + 4];
          end;
    else
      Unsupported($4000 + LVO);
    end;
  end;
