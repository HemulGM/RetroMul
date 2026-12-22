  procedure DrawObject(RP, Obj: Cardinal; DX, DY: Integer; Border: Boolean);
  begin
    if (RP = 0) or not Valid(RP, 100) then Exit;
    var Saved: array[0..39] of Byte;
    Move(FChip[RP + 24], Saved, SizeOf(Saved));
    var Budget: Integer := 4194304;
    for var I := 1 to 128 do
    begin
      if (Obj = 0) or not Valid(Obj, IfThen(Border, 16, 20)) then Break;
      var X := DX + SmallInt(Chip(Obj));
      var Y := DY + SmallInt(Chip(Obj + 2));
      if Border then
      begin
        Move(FChip[Obj + 4], FChip[RP + 25], 2);
        FChip[RP + 28] := FChip[Obj + 6];
        var Points := LongAt(Obj + 8);
        var N := Integer(FChip[Obj + 7]);
        if not Valid(Points, N * 4) then Break;
        for var J := 1 to N do
        begin
          var U := X + SmallInt(Chip(Points));
          var V := Y + SmallInt(Chip(Points + 2));
          if J = 1 then
          begin
            PutChip(RP + 36, Word(U));
            PutChip(RP + 38, Word(V));
          end
          else
          begin
            Dec(Budget, Abs(U - SmallInt(Chip(RP + 36))) + Abs(V - SmallInt(Chip(RP + 38))));
            if Budget < 0 then Break;
            DrawLine(RP, U, V);
          end;
          Inc(Points, 4);
        end;
        Obj := LongAt(Obj + 12);
      end
      else
      begin
        var W := Integer(Chip(Obj + 4));
        var H := Integer(Chip(Obj + 6));
        var Depth := Integer(Chip(Obj + 8));
        if (W > 2048) or (H > 2048) or (Depth > 8) then Break;
        Dec(Budget, W * H);
        var Stride := ((W + 15) shr 4) * 2;
        var Data := LongAt(Obj + 10);
        if (Budget < 0) or not Valid(Data, Stride * H * Depth) then Break;
        var Pick := FChip[Obj + 14];
        var BM := LongAt(RP + 4);
        for var Row := 0 to H - 1 do
          for var Col := 0 to W - 1 do
          begin
            var Pen := FChip[Obj + 15] and not Pick;
            var Source := Data + Cardinal(Row * Stride + (Col shr 3));
            var Plane := 0;
            for var Bit := 0 to 7 do
              if Pick and (1 shl Bit) <> 0 then
              begin
                if Plane >= Depth then Break;
                if FChip[Source] and ($80 shr (Col and 7)) <> 0 then Pen := Pen or (1 shl Bit);
                Inc(Source, Stride * H);
                Inc(Plane);
              end;
            Pixel(BM, X + Col, Y + Row, Pen, FChip[RP + 24]);
          end;
        Obj := LongAt(Obj + 16);
      end;
      if Budget < 0 then Break;
    end;
    Move(Saved, FChip[RP + 24], SizeOf(Saved));
  end;
