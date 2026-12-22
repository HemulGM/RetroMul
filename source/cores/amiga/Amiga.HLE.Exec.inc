  procedure ExecCall(LVO: Word);
  begin
    var A0 := S.CPU.AddressRegisters[0];
    var A1 := S.CPU.AddressRegisters[1];
    var A2 := S.CPU.AddressRegisters[2];
    var D0 := S.CPU.DataRegisters[0];
    var D1 := S.CPU.DataRegisters[1];
    var T: ^THLETask := @K.Tasks[K.Current];
    case LVO of
      120:
        begin
          if T.Disable < 255 then
            Inc(T.Disable);
          S.Reg[Enable] := S.Reg[Enable] and $3FFF;
        end;
      126:
        begin
          if T.Disable > 0 then
            Dec(T.Disable);
          if T.Disable = 0 then
            S.Reg[Enable] := S.Reg[Enable] or $4000;
        end;
      132: if T.Forbid < 255 then Inc(T.Forbid);
      138: if T.Forbid > 0 then Dec(T.Forbid);
      144:
        begin
          S.CPU.DataRegisters[0] := S.CPU.StatusRegister;
          S.CPU.StatusRegister := (S.CPU.StatusRegister and not Word(D1)) or (Word(D0) and Word(D1));
        end;
      150, 156, 636, 642: ;
      450:
        begin
          PutLong(A1 + 20, 0);
          PutLong(A1 + 24, 0);
        end;
      162, 168, 174: SetServer(LVO, D0, A1);
      198, 684: S.CPU.DataRegisters[0] := GetMemory(D0, D1);
      204:
        begin
          S.CPU.DataRegisters[0] := 0;
          if (A1 >= $8000) and (D0 <= $400000) then
            S.CPU.DataRegisters[0] := GetMemory(D0 + (A1 and 7), 0, A1 and $FFFFFFF8);
        end;
      210: ReleaseBlock(A1, D0);
      216: S.CPU.DataRegisters[0] := AvailableMemory(D1);
      234: LinkAfter(IfThen(A2 = 0, A0, A2), A1);
      240: LinkAfter(A0, A1);
      246: LinkAfter(LongAt(A0 + 8), A1);
      252: Unlink(A1);
      258: S.CPU.DataRegisters[0] := Unlink(LongAt(A0));
      264: S.CPU.DataRegisters[0] := Unlink(LongAt(A0 + 8));
      270:
        begin
          var Pred := A0;
          for var I := 1 to 1024 do
          begin
            var Node := LongAt(Pred);
            if not Valid(Node, 10) or (LongAt(Node) = 0) or not Valid(A1, 10) or
              (ShortInt(FChip[Node + 9]) < ShortInt(FChip[A1 + 9])) then
              Break;
            Pred := Node;
          end;
          LinkAfter(Pred, A1);
        end;
      276: S.CPU.DataRegisters[0] := FindNode(A0, GuestName(A1));
      282: S.CPU.DataRegisters[0] := Spawn(A2, 0, A1, S.CPU.AddressRegisters[3], 0, ShortInt(Byte(Chip(A1 + 8))));
      288: TerminateTask(TaskIndex(A1));
      294:
        begin
          S.CPU.DataRegisters[0] := 0;
          if A1 = 0 then
            S.CPU.DataRegisters[0] := T.Address
          else
            for var Task in K.Tasks do
              if Task.Active and (GuestName(LongAt(Task.Address + 10)) = GuestName(A1)) then
                S.CPU.DataRegisters[0] := Task.Address;
        end;
      300:
        begin
          var I := TaskIndex(A1);
          if I >= 0 then
          begin
            S.CPU.DataRegisters[0] := Cardinal(Integer(K.Tasks[I].Priority));
            K.Tasks[I].Priority := ShortInt(Byte(D0));
            FChip[K.Tasks[I].Address + 9] := Byte(D0);
            K.Switch := True;
          end;
        end;
      306:
        begin
          S.CPU.DataRegisters[0] := T.Signals;
          T.Signals := (T.Signals and not D1) or (D0 and D1);
          PutLong(T.Address + 26, T.Signals);
        end;
      318:
        begin
          S.CPU.DataRegisters[0] := D0 and T.Signals;
          if D0 and T.Signals = 0 then
          begin
            T.WaitMask := D0;
            PutLong(T.Address + 22, T.WaitMask);
            K.Switch := True;
          end
          else
            T.Signals := T.Signals and not D0;
          PutLong(T.Address + 26, T.Signals);
        end;
      324: SendSignal(A1, D0);
      330: S.CPU.DataRegisters[0] := AllocSignal(ShortInt(Byte(D0)));
      336: if D0 < 32 then
        begin
          T.Allocated := T.Allocated and not (Cardinal(1) shl D0);
          PutLong(T.Address + 18, T.Allocated);
        end;
      354: LinkAfter(LongAt(ExecBase + 400), A1);
      360: Unlink(A1);
      366: Post(A0, A1, False);
      372: S.CPU.DataRegisters[0] := Unlink(LongAt(A0 + 20));
      378:
        begin
          for var I := 0 to High(K.Events) do
            if (A1 <> 0) and (K.Events[I] = A1) then
            begin
              ReleaseBlock(A1);
              K.Events[I] := 0;
              Exit;
            end;
          Post(LongAt(A1 + 14), A1, True);
        end;
      384:
        if Valid(A0, 34) and (A0 <> 0) then
        begin
          var Head := LongAt(A0 + 20);
          if Head = A0 + 24 then
          begin
            T.WaitMask := Cardinal(1) shl (FChip[A0 + 15] and 31);
            T.Signals := T.Signals and not T.WaitMask;
            T.WaitPort := A0;
            PutLong(T.Address + 22, T.WaitMask);
            PutLong(T.Address + 26, T.Signals);
            K.Switch := True;
          end
          else
            S.CPU.DataRegisters[0] := Head;
        end;
      390: S.CPU.DataRegisters[0] := FindNode(ExecBase + 392, GuestName(A1));
      408, 552:
        begin
          var Name := GuestName(A1);
          var Base := Cardinal(0);
          if SameText(Name, 'dos.library') then
            Base := DosBase
          else if SameText(Name, 'graphics.library') then
            Base := GraphicsBase
          else if SameText(Name, 'intuition.library') then
            Base := IntuitionBase
          else if SameText(Name, 'exec.library') then
            Base := ExecBase;
          if (Base <> 0) and ((LVO = 408) or (D0 <= Chip(Base + 20))) then
            PutChip(Base + 32, Word(Chip(Base + 32) + 1))
          else
            Base := 0;
          S.CPU.DataRegisters[0] := Base;
        end;
      414:
        if (A1 <> 0) and (Chip(A1 + 32) <> 0) then
          PutChip(A1 + 32, Chip(A1 + 32) - 1);
      420:
        begin
          var Target := Cardinal(Int64(A1) + SmallInt(Word(A0)));
          S.CPU.DataRegisters[0] := LongAt(Target + 2);
          if Valid(Target, 6) then
          begin
            PutChip(Target, $4EF9);
            PutLong(Target + 2, D0);
            FPrefetch.Flush;
          end;
        end;
      444:
        begin
          S.CPU.DataRegisters[0] := $FFFFFFFF;
          if SameText(GuestName(A0), 'input.device') and (D0 = 0) then
          begin
            PutLong(A1 + 20, InputDevice);
            PutLong(A1 + 24, InputDevice + 64);
            PutChip(A1 + 30, Chip(A1 + 30) and $FF00);
            S.CPU.DataRegisters[0] := 0;
          end
          else if SameText(GuestName(A0), 'trackdisk.device') and (D0 = 0) then
          begin
            PutLong(A1 + 20, $1900);
            PutLong(A1 + 24, $1A00);
            S.CPU.DataRegisters[0] := 0;
          end;
        end;
      528: S.CPU.DataRegisters[0] := S.CPU.StatusRegister and 31;
      534: S.CPU.DataRegisters[0] := MemoryKind(A1);
      654:
        begin
          var Request := Cardinal(0);
          if (D0 >= 32) and (A0 <> 0) then
            Request := Allocate(D0, True);
          if Request <> 0 then
          begin
            PutLong(Request + 14, A0);
            PutChip(Request + 18, Word(D0));
          end;
          S.CPU.DataRegisters[0] := Request;
        end;
      660: ReleaseBlock(A0);
      666: S.CPU.DataRegisters[0] := NewPort;
      672: DeletePort(A0);
      690: ReleaseBlock(A1);
      828: InitList(A0);
    else
      Unsupported(LVO);
      S.CPU.DataRegisters[0] := 0;
    end;
  end;
