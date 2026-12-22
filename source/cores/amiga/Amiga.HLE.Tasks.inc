  function TaskIndex(A: Cardinal): Integer;
  begin
    if A = 0 then
      Exit(K.Current);
    for var I := 0 to High(K.Tasks) do
      if K.Tasks[I].Active and (K.Tasks[I].Address = A) then
        Exit(I);
    Result := -1;
  end;

  procedure InitList(A: Cardinal);
  begin
    PutLong(A, A + 4);
    PutLong(A + 4, 0);
    PutLong(A + 8, A);
  end;

  procedure LinkAfter(Pred, Node: Cardinal);
  begin
    var Succ := LongAt(Pred);
    if not Valid(Pred, 4) or not Valid(Succ, 8) or not Valid(Node, 8) or (Node = 0) then
      Exit;
    PutLong(Node, Succ);
    PutLong(Node + 4, Pred);
    PutLong(Pred, Node);
    PutLong(Succ + 4, Node);
  end;

  function Unlink(Node: Cardinal): Cardinal;
  begin
    Result := 0;
    if (Node = 0) or not Valid(Node, 8) then
      Exit;
    var Succ := LongAt(Node);
    var Pred := LongAt(Node + 4);
    if (Succ = 0) or (Pred = 0) or not Valid(Succ, 8) or not Valid(Pred, 4) then
      Exit;
    PutLong(Pred, Succ);
    PutLong(Succ + 4, Pred);
    Result := Node;
  end;

  function FindNode(List: Cardinal; const Name: string): Cardinal;
  begin
    Result := LongAt(List);
    for var I := 1 to 1024 do
    begin
      if (Result = 0) or not Valid(Result, 14) or (LongAt(Result) = 0) then
        Break;
      if GuestName(LongAt(Result + 10)) = Name then
        Exit;
      Result := LongAt(Result);
    end;
    Result := 0;
  end;

  procedure InitPort(Port, Owner: Cardinal; Bit: Byte);
  begin
    FChip[Port + 8] := 4;
    FChip[Port + 15] := Bit;
    PutLong(Port + 16, Owner);
    InitList(Port + 20);
  end;

  procedure SendSignal(A, Bits: Cardinal);
  begin
    var I := TaskIndex(A);
    if I < 0 then
      Exit;
    K.Tasks[I].Signals := K.Tasks[I].Signals or Bits;
    PutLong(K.Tasks[I].Address + 26, K.Tasks[I].Signals);
    if (K.Tasks[I].WaitMask and Bits <> 0) and (I <> K.Current) then
      K.Switch := True;
  end;

  procedure Post(Port, Msg: Cardinal; Reply: Boolean);
  begin
    if (Port = 0) or (Msg = 0) or not Valid(Port, 34) or not Valid(Msg, 20) then
      Exit;
    FChip[Msg + 8] := 5 + 2 * Ord(Reply);
    LinkAfter(LongAt(Port + 28), Msg);
    if FChip[Port + 14] and 3 = 0 then
      SendSignal(LongAt(Port + 16), Cardinal(1) shl (FChip[Port + 15] and 31));
  end;

  function AllocSignal(Bit: ShortInt): Cardinal;
  begin
    var T: ^THLETask := @K.Tasks[K.Current];
    for var I := 31 downto 0 do
      if ((Bit = -1) or (Bit = I)) and (T.Allocated and (Cardinal(1) shl I) = 0) then
      begin
        T.Allocated := T.Allocated or (Cardinal(1) shl I);
        PutLong(T.Address + 18, T.Allocated);
        Exit(I);
      end;
    Result := $FFFFFFFF;
  end;

  function NewPort: Cardinal;
  begin
    Result := Allocate(34, True);
    if Result = 0 then
      Exit;
    var Bit := AllocSignal(-1);
    if Bit > 31 then
    begin
      ReleaseBlock(Result);
      Exit(0);
    end;
    InitPort(Result, K.Tasks[K.Current].Address, Byte(Bit));
  end;

  procedure DeletePort(Port: Cardinal);
  begin
    if (Port < $8000) or not Valid(Port, 34) then
      Exit;
    var I := TaskIndex(LongAt(Port + 16));
    if I >= 0 then
      K.Tasks[I].Allocated := K.Tasks[I].Allocated and not (Cardinal(1) shl (FChip[Port + 15] and 31));
    ReleaseBlock(Port);
  end;

  function Spawn(Entry, StackSize, Task, FinalPC, Name: Cardinal; Priority: ShortInt): Cardinal;
  begin
    Result := 0;
    if (Entry = 0) or Odd(Entry) or (Entry > $FFFFFF) then
      Exit;
    for var I := 1 to High(K.Tasks) do
    begin
      var T: ^THLETask := @K.Tasks[I];
      if T.Active then
        Continue;
      T^ := Default(THLETask);
      T.Owned := Task = 0;
      if T.Owned then
      begin
        StackSize := Max(StackSize, Cardinal(1024));
        if StackSize > Cardinal(Length(FChip)) then
          Exit;
        Task := Allocate(512 + StackSize, True);
        if Task = 0 then
          Exit;
        T.Stack := Task;
        PutLong(Task + 58, Task + 512);
        PutLong(Task + 62, (Task + 512 + StackSize) and $FFFFFFFC);
        PutLong(Task + 54, LongAt(Task + 62));
        PutLong(Task + 10, Name);
        FChip[Task + 8] := 13;
        InitPort(Task + 92, Task, 8);
        PutLong(Task + 132, StackSize);
        PutLong(Task + 156, $C00);
        PutLong(Task + 160, $C01);
      end;
      if not Valid(Task, 92) then
        Exit;
      var SP := LongAt(Task + 54);
      if (SP < 16) or not Valid(SP - 8, 8) then
        Exit;
      if FinalPC = 0 then
        FinalPC := HleROM + $400;
      PutLong(SP - 4, StackSize);
      PutLong(SP - 8, FinalPC);
      T.CPU.AddressRegisters[7] := SP - 8;
      T.CPU.AddressRegisters[6] := ExecBase;
      T.CPU.AddressRegisters[0] := $3000;
      T.CPU.ProgramCounter := Entry;
      T.CPU.StatusRegister := $2000;
      T.Address := Task;
      T.Directory := K.Tasks[K.Current].Directory;
      T.Active := True;
      T.Priority := Priority;
      T.Allocated := $FFFF;
      FChip[Task + 9] := Byte(Priority);
      FChip[Task + 15] := 3;
      PutLong(Task + 18, T.Allocated);
      if T.Owned then
        Exit(Task + 92);
      Exit(Task);
    end;
  end;

  procedure TerminateTask(I: Integer);
  begin
    if I < 0 then
      Exit;
    var T: ^THLETask := @K.Tasks[I];
    T.Active := False;
    if T.Owned then
      ReleaseBlock(T.Stack);
    if T.Segment <> 0 then
      ReleaseBlock(T.Segment);
    if I = K.Current then
      K.Switch := True;
  end;
