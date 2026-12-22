  function TagValue(List, Key, Fallback: Cardinal): Cardinal;
  begin
    Result := Fallback;
    for var I := 1 to 128 do
    begin
      if (List = 0) or not Valid(List, 8) then
        Exit;
      var Tag := LongAt(List);
      var Value := LongAt(List + 4);
      Inc(List, 8);
      case Tag of
        0: Exit;
        1: Continue;
        2: List := Value;
        3:
          if Value <= 128 then
            Inc(List, Value * 8)
          else
            Exit;
      else
        if Tag = Key then
          Exit(Value);
      end;
    end;
  end;

  function OpenScreen(Spec, Tags: Cardinal): Cardinal;
  begin
    Result := 0;
    var W := Cardinal(320);
    var H := Cardinal(256);
    var Depth := Cardinal(2);
    var BM := Cardinal(0);
    if (Spec <> 0) and Valid(Spec, 32) then
    begin
      W := Chip(Spec + 4);
      H := Chip(Spec + 6);
      Depth := Chip(Spec + 8);
      if Chip(Spec + 14) and $40 <> 0 then
        BM := LongAt(Spec + 28);
    end;
    W := TagValue(Tags, $80000023, W);
    H := TagValue(Tags, $80000024, H);
    Depth := TagValue(Tags, $80000025, Depth);
    if (W = $FFFF) or (W = $FFFFFFFF) then W := 320;
    if (H = $FFFF) or (H = $FFFFFFFF) then H := 256;
    BM := TagValue(Tags, $8000002E, BM);
    var Owned := BM = 0;
    if Owned then
      BM := NewBitmap(W, H, Depth);
    if (BM = 0) or not Valid(BM, 40) then
      Exit;
    Result := Allocate(512, True);
    if Result = 0 then
    begin
      if Owned then ReleaseBlock(BM);
      Exit;
    end;
    PutLong(Result, K.Screen);
    K.Screen := Result;
    PutLong(IntuitionBase + 60, Result);
    PutChip(Result + 12, Word(W));
    PutChip(Result + 14, Word(H));
    PutLong(Result + 22, TagValue(Tags, $80000028, LongAt(Spec + 20)));
    PutChip(Result + 68, Word(W));
    PutChip(Result + 70, Word(H));
    PutLong(Result + 80, Result + 416);
    PutLong(Result + 420, BM);
    if Owned then PutLong(Result + 400, BM);
    InitRP(Result + 84, BM);
    Move(FChip[BM], FChip[Result + 184], 40);
    ChangeColor(0, $005);
    ChangeColor(1, $FFF);
    ChangeColor(2, 0);
    ChangeColor(3, $F80);
    var Colors := TagValue(Tags, $80000029, 0);
    for var I := 0 to 31 do
    begin
      if (Colors = 0) or not Valid(Colors, 4) or (Chip(Colors) = $FFFF) then
        Break;
      ChangeColor(Chip(Colors), Chip(Colors + 2));
      Inc(Colors, 4);
    end;
    ShowBitmap(BM);
  end;

  procedure SetIDCMP(Window, Flags: Cardinal);
  begin
    if (Window = 0) or not Valid(Window, 136) then
      Exit;
    var Port := LongAt(Window + 86);
    if (Flags <> 0) and (Port = 0) then
      Port := NewPort
    else if (Flags = 0) and (Port <> 0) then
    begin
      DeletePort(Port);
      Port := 0;
    end;
    PutLong(Window + 82, Flags);
    PutLong(Window + 86, Port);
  end;

  function OpenWindow(Spec, Tags: Cardinal): Cardinal;
  begin
    Result := 0;
    var Screen := K.Screen;
    var IDCMP := Cardinal(0);
    var W := Cardinal(0);
    var H := Cardinal(0);
    var Flags := Cardinal(0);
    if (Spec <> 0) and Valid(Spec, 48) then
    begin
      W := Chip(Spec + 4);
      H := Chip(Spec + 6);
      IDCMP := LongAt(Spec + 10);
      Flags := LongAt(Spec + 14);
      if LongAt(Spec + 30) <> 0 then
        Screen := LongAt(Spec + 30);
    end;
    Screen := TagValue(Tags, $80000070, Screen);
    if Screen = 0 then
      Screen := OpenScreen(0, 0);
    if (Screen = 0) or not Valid(Screen, 232) then
      Exit;
    if W = 0 then W := Chip(Screen + 12);
    if H = 0 then H := Chip(Screen + 14);
    Result := Allocate(256, True);
    if Result = 0 then
      Exit;
    PutLong(Result, LongAt(Screen + 4));
    PutLong(Screen + 4, Result);
    var Left := Cardinal(0);
    var Top := Cardinal(0);
    if Spec <> 0 then
    begin
      Left := Chip(Spec);
      Top := Chip(Spec + 2);
    end;
    PutChip(Result + 4, Word(TagValue(Tags, $80000064, Left)));
    PutChip(Result + 6, Word(TagValue(Tags, $80000065, Top)));
    PutChip(Result + 8, Word(TagValue(Tags, $80000066, W)));
    PutChip(Result + 10, Word(TagValue(Tags, $80000067, H)));
    PutLong(Result + 24, TagValue(Tags, $8000006B, Flags));
    var Title := Cardinal(0);
    var Gadgets := Cardinal(0);
    if (Spec <> 0) and Valid(Spec, 48) then
    begin
      Title := LongAt(Spec + 26);
      Gadgets := LongAt(Spec + 18);
    end;
    PutLong(Result + 32, TagValue(Tags, $8000006E, Title));
    PutLong(Result + 62, TagValue(Tags, $8000006C, Gadgets));
    PutLong(Result + 46, Screen);
    PutLong(Result + 50, Result + 156);
    InitRP(Result + 156, LongAt(Screen + 88));
    SetIDCMP(Result, TagValue(Tags, $8000006A, IDCMP));
    K.Window := Result;
    PutLong(IntuitionBase + 52, Result);
    PutLong(IntuitionBase + 56, Screen);
  end;

  procedure CloseObject(A: Cardinal; Window: Boolean);
  begin
    if (A = 0) or not Valid(A, 156) then
      Exit;
    var Link := Cardinal(IntuitionBase + 60);
    if Window then
      Link := LongAt(A + 46) + 4
    else if LongAt(A + 4) <> 0 then
      Exit;
    for var I := 1 to 128 do
    begin
      var Item := LongAt(Link);
      if Item = 0 then
        Exit;
      if Item = A then
      begin
        PutLong(Link, LongAt(A));
        if Window then
        begin
          SetIDCMP(A, 0);
          if K.Window = A then K.Window := LongAt(A);
          PutLong(IntuitionBase + 52, K.Window);
        end
        else
        begin
          if K.Workbench = A then K.Workbench := 0;
          ReleaseBlock(LongAt(A + 400));
          K.Screen := LongAt(IntuitionBase + 60);
          if K.Screen <> 0 then
            ShowBitmap(LongAt(K.Screen + 88))
          else
          begin
            WriteCustom($96, $180);
            WriteCustom($100, 0);
            ReleaseBlock(K.CopperList);
            K.CopperList := 0;
          end;
        end;
        ReleaseBlock(A);
        Exit;
      end;
      Link := Item;
    end;
  end;

  procedure SendEvent(Kind: Cardinal; Code: Word);
  begin
    var W := K.Window;
    if (W = 0) or not Valid(W, 136) or (LongAt(W + 82) and Kind = 0) then
      Exit;
    var Port := LongAt(W + 86);
    if Port = 0 then Exit;
    for var I := 0 to High(K.Events) do
      if K.Events[I] = 0 then
      begin
        var Msg := Allocate(52, True);
        if Msg = 0 then Exit;
        K.Events[I] := Msg;
        PutChip(Msg + 18, 52);
        PutLong(Msg + 20, Kind);
        PutChip(Msg + 24, Code);
        PutChip(Msg + 32, Chip(W + 14));
        PutChip(Msg + 34, Chip(W + 12));
        PutLong(Msg + 44, W);
        Post(Port, Msg, False);
        Exit;
      end;
  end;

  procedure PollWindow;
  begin
    if (K.Window = 0) and (K.Handlers[0] = 0) then Exit;
    var DX := ShortInt(Byte(S.MouseX - K.MouseX));
    var DY := ShortInt(Byte(S.MouseY - K.MouseY));
    K.MouseX := S.MouseX;
    K.MouseY := S.MouseY;
    if (DX <> 0) or (DY <> 0) then
      InputEvent(2, $FF, DX, DY);
    if (K.Window <> 0) and ((DX <> 0) or (DY <> 0)) then
    begin
      PutChip(K.Window + 14, Word(Chip(K.Window + 14) + DX));
      PutChip(K.Window + 12, Word(Chip(K.Window + 12) + DY));
      SendEvent(16, 0);
    end;
    for var I := 0 to 1 do
      if (K.OldButtons xor S.Buttons) and (1 shl I) <> 0 then
      begin
        var Button := $68 + I + Ord(S.Buttons and (1 shl I) = 0) * $80;
        InputEvent(2, Button, 0, 0);
        SendEvent(8, Button);
      end;
    K.OldButtons := S.Buttons;
    if S.Frame mod 5 = 0 then
      SendEvent($400000, 0);
  end;

  {$I Amiga.HLE.Images.inc}

  procedure IntuitionCall(LVO: Word);
  begin
    var Obj := S.CPU.AddressRegisters[0];
    var Tags := S.CPU.AddressRegisters[1];
    var D0 := S.CPU.DataRegisters[0];
    var D1 := S.CPU.DataRegisters[1];
    S.CPU.DataRegisters[0] := 0;
    case LVO of
      42, 228:
        begin
          S.CPU.DataRegisters[0] := $FFFF;
          if (Obj = 0) or (Tags = 0) or not Valid(Obj, 136) or not Valid(Tags, 44) then Exit;
          var Link := Obj + 62;
          for var I := 0 to 1023 do
          begin
            var G := LongAt(Link);
            if LVO = 42 then
            begin
              if G = Tags then Exit;
              if (I = Word(D0)) or (G = 0) then
              begin
                PutLong(Tags, G);
                PutLong(Link, Tags);
                S.CPU.DataRegisters[0] := I;
                Exit;
              end;
            end
            else if G = Tags then
            begin
              PutLong(Link, LongAt(G));
              S.CPU.DataRegisters[0] := I;
              Exit;
            end;
            if (G = 0) or not Valid(G, 44) then Exit;
            Link := G;
          end;
        end;
      54, 264:
        if (Obj <> 0) and Valid(Obj, 136) then
        begin
          if LVO = 54 then Tags := 0;
          PutLong(Obj + 28, Tags);
          S.CPU.DataRegisters[0] := 1;
        end;
      102:
        begin
          var Delta := (Int64(S.CPU.DataRegisters[2]) - D0) * 1000000 +
            Int64(S.CPU.DataRegisters[3]) - D1;
          S.CPU.DataRegisters[0] := Ord((Delta >= 0) and (Delta <= 500000));
        end;
      108, 114: DrawObject(Obj, Tags, SmallInt(D0), SmallInt(D1), LVO = 108);
      174, 186:
        if (Obj <> 0) and Valid(Obj, 44) then
          PutChip(Obj + 12, (Chip(Obj + 12) and $FEFF) or (Ord(LVO = 174) shl 8));
      318, 486:
        if (Obj <> 0) and Valid(Obj, 136) then
        begin
          var A := Obj + Cardinal(IfThen(LVO = 318, 16, 4));
          for var I := 0 to 3 do
            if (LVO = 486) or (Word(S.CPU.DataRegisters[I]) <> 0) then
              PutChip(A + Cardinal(I * 2), Word(S.CPU.DataRegisters[I]));
          S.CPU.DataRegisters[0] := 1;
        end;
      396:
        if (Obj <> 0) and Valid(Obj, 4) then
        begin
          var Node := Allocate(12, True);
          if Node = 0 then Exit;
          var Mem := GetMemory(D0, D1);
          if Mem = 0 then
          begin
            ReleaseBlock(Node);
            Exit;
          end;
          PutLong(Node, LongAt(Obj));
          PutLong(Node + 4, D0);
          PutLong(Node + 8, Mem);
          PutLong(Obj, Node);
          S.CPU.DataRegisters[0] := Mem;
        end;
      408:
        if (Obj <> 0) and Valid(Obj, 4) then
        begin
          var Node := LongAt(Obj);
          PutLong(Obj, 0);
          for var I := 1 to Length(K.Blocks) do
          begin
            if (Node = 0) or not Valid(Node, 12) then Break;
            if D0 <> 0 then ReleaseBlock(LongAt(Node + 8));
            var Next := LongAt(Node);
            ReleaseBlock(Node);
            Node := Next;
          end;
        end;
      60:
        if Valid(Obj, 82) and (Obj <> 0) then
          FillChar(FChip[Obj + 74], 8, 0);
      78:
        begin
          if K.Workbench <> 0 then
          begin
            if LongAt(K.Workbench + 4) <> 0 then Exit;
            CloseObject(K.Workbench, False);
            K.Workbench := 0;
          end;
          S.CPU.DataRegisters[0] := 1;
        end;
      270:
        if Valid(Obj, 82) and (Obj <> 0) then
        begin
          PutLong(Obj + 74, Tags);
          FChip[Obj + 78] := Byte(D0);
          FChip[Obj + 79] := Byte(D1);
          FChip[Obj + 80] := Byte(S.CPU.DataRegisters[2]);
          FChip[Obj + 81] := Byte(S.CPU.DataRegisters[3]);
        end;
      66, 72:
        begin
          CloseObject(Obj, LVO = 72);
          S.CPU.DataRegisters[0] := 1;
        end;
      84:
        begin
          PutLong(Obj, Cardinal(S.Frame div 50));
          PutLong(Tags, Cardinal(S.Frame mod 50) * 20000);
        end;
      150:
        begin
          SetIDCMP(Obj, D0);
          S.CPU.DataRegisters[0] := Ord((D0 = 0) or (LongAt(Obj + 86) <> 0));
        end;
      162, 168:
        begin
          PutChip(Obj + Cardinal(IfThen(LVO = 162, 8, 4)), Word(D0 + Chip(Obj + Cardinal(IfThen(LVO = 162, 8, 4)))));
          PutChip(Obj + Cardinal(IfThen(LVO = 162, 10, 6)), Word(D1 + Chip(Obj + Cardinal(IfThen(LVO = 162, 10, 6)))));
        end;
      198: S.CPU.DataRegisters[0] := OpenScreen(Obj, 0);
      204: S.CPU.DataRegisters[0] := OpenWindow(Obj, 0);
      210, 510:
        begin
          if K.Workbench = 0 then K.Workbench := OpenScreen(0, 0);
          S.CPU.DataRegisters[0] := K.Workbench;
        end;
      216:
        if Valid(Obj, 100) and (Obj <> 0) then
          for var I := 1 to 128 do
          begin
            if (Tags = 0) or not Valid(Tags, 20) then Break;
            Move(FChip[Tags], FChip[Obj + 25], 2);
            FChip[Obj + 28] := FChip[Tags + 2];
            PutChip(Obj + 36, Word(D0 + Chip(Tags + 4)));
            PutChip(Obj + 38, Word(D1 + Chip(Tags + 6) + 6));
            DrawTextRP(Obj, GuestName(LongAt(Tags + 12)));
            Tags := LongAt(Tags + 16);
          end;
      252, 378: ShowBitmap(LongAt(Obj + 88));
      276:
        begin
          if Tags <> $FFFFFFFF then PutLong(Obj + 32, Tags);
          if S.CPU.AddressRegisters[2] <> $FFFFFFFF then
            PutLong(Obj + 102, S.CPU.AddressRegisters[2]);
        end;
      288:
        begin
          PutChip(Obj + 8, Word(D0 + Chip(Obj + 8)));
          PutChip(Obj + 10, Word(D1 + Chip(Obj + 10)));
        end;
      294: S.CPU.DataRegisters[0] := LongAt(GraphicsBase + 34);
      300: S.CPU.DataRegisters[0] := LongAt(Obj + 46) + 44;
      312, 450:
        begin
          K.Window := Obj;
          PutLong(IntuitionBase + 52, Obj);
        end;
      330: S.CPU.DataRegisters[0] := GuestName(LongAt(Obj + 12)).Length * 8;
      384, 390: if K.Screen <> 0 then ShowBitmap(LongAt(K.Screen + 88));
      606: S.CPU.DataRegisters[0] := OpenWindow(Obj, Tags);
      612: S.CPU.DataRegisters[0] := OpenScreen(Obj, Tags);
    else
      Unsupported($6000 + LVO);
    end;
  end;
