  procedure InputIO(Request: Cardinal);
  begin
    var Cmd := Chip(Request + 28);
    var Handler := LongAt(Request + 40);
    var Error := -3;
    if Valid(Handler, 22) and (Handler <> 0) then
      case Cmd of
        9: // IND_ADDHANDLER, descending interrupt priority
          if K.Handlers[High(K.Handlers)] = 0 then
          begin
            var I := High(K.Handlers);
            while (I > 0) and ((K.Handlers[I - 1] = 0) or
              (ShortInt(Byte(Chip(K.Handlers[I - 1] + 8))) < ShortInt(FChip[Handler + 9]))) do
            begin
              K.Handlers[I] := K.Handlers[I - 1];
              Dec(I);
            end;
            K.Handlers[I] := Handler;
            Error := 0;
          end;
        10: // IND_REMHANDLER
          for var I := 0 to High(K.Handlers) do
            if K.Handlers[I] = Handler then
            begin
              for var J := I to High(K.Handlers) - 1 do
                K.Handlers[J] := K.Handlers[J + 1];
              K.Handlers[High(K.Handlers)] := 0;
              Error := 0;
              Break;
            end;
      end;
    PutChip(Request + 30, (Chip(Request + 30) and $FF00) or Byte(Error));
    S.CPU.DataRegisters[0] := Cardinal(Error);
  end;

  // Invoke guest interrupt handlers as an input task. Each handler gets
  // the event list returned by its predecessor in A0 and is_Data in A1.
  procedure InputEvent(Kind: Byte; Code: Word; DX, DY: SmallInt);
  begin
    if (K.Handlers[0] = 0) or (K.InputTask <> 0) or (K.Tasks[K.Current].Disable <> 0) then
      Exit;
    var Port := Spawn(HleROM + $400, 2048, 0, 0, 0, 20);
    if Port = 0 then Exit;
    K.InputTask := Port - 92;
    var Task: ^THLETask := @K.Tasks[TaskIndex(K.InputTask)];
    var Event := K.InputTask + 256;
    FChip[Event + 4] := Kind;
    PutChip(Event + 6, Code);
    PutChip(Event + 10, Word(DX));
    PutChip(Event + 12, Word(DY));
    PutLong(Event + 14, Cardinal(S.Frame div 50));
    PutLong(Event + 18, Cardinal(S.Frame mod 50) * 20000);
    var PC := Event + 32;
    Task.CPU.ProgramCounter := PC;
    Task.CPU.AddressRegisters[0] := Event;
    var Done := PC + 20 * Length(K.Handlers);
    PutChip(Done, $4E75);
    for var Handler in K.Handlers do
    begin
      if (Handler = 0) or not Valid(Handler, 22) then Break;
      PutChip(PC, $227C);
      PutLong(PC + 2, LongAt(Handler + 14));
      PutChip(PC + 6, $4EB9);
      PutLong(PC + 8, LongAt(Handler + 18));
      PutChip(PC + 12, $4A80);
      PutChip(PC + 14, $6700);
      PutChip(PC + 16, Done - PC - 16);
      PutChip(PC + 18, $2040);
      Inc(PC, 20);
    end;
    PutChip(PC, $4E75);
    K.Switch := True;
  end;
