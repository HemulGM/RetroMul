procedure TAmigaMachine.HLESchedule;
begin
  K.Switch := False;
  if not K.Running then
    Exit;
  var Old := K.Current;
  if not K.Idle and K.Tasks[Old].Active then
  begin
    K.Tasks[Old].CPU := S.CPU;
    if ((K.Tasks[Old].Forbid <> 0) or (K.Tasks[Old].Disable <> 0)) and
      (K.Tasks[Old].WaitMask = 0) and (K.Tasks[Old].Wake <= S.Frame) then
      Exit;
  end;
  var Next := -1;
  for var I := 1 to Length(K.Tasks) do
  begin
    var J := (Old + I) mod Length(K.Tasks);
    var T: ^THLETask := @K.Tasks[J];
    if not T.Active or (T.Wake > S.Frame) then
      Continue;
    if T.WaitMask <> 0 then
    begin
      var Ready := T.Signals and T.WaitMask;
      if Ready = 0 then
        Continue;
      T.Signals := T.Signals and not Ready;
      PutChip(T.Address + 26, T.Signals shr 16);
      PutChip(T.Address + 28, Word(T.Signals));
      PutChip(T.Address + 22, 0);
      PutChip(T.Address + 24, 0);
      T.CPU.DataRegisters[0] := Ready;
      if T.WaitPort <> 0 then
      begin
        var P := T.WaitPort + 20;
        T.CPU.DataRegisters[0] := (Cardinal(Chip(P)) shl 16) or Chip(P + 2);
        T.WaitPort := 0;
      end;
      T.WaitMask := 0;
    end;
    if (Next < 0) or (T.Priority > K.Tasks[Next].Priority) then
      Next := J;
  end;
  if Next < 0 then
  begin
    K.Idle := True;
    S.CPU := Default(TM68kState);
    S.CPU.StatusRegister := $2700;
    S.CPU.ProgramCounter := HleROM + $500;
    FPrefetch.Flush;
    Exit;
  end;
  if K.Idle or (Next <> Old) then
  begin
    K.Idle := False;
    K.Current := Next;
    S.CPU := K.Tasks[Next].CPU;
    PutChip(ExecBase + 276, K.Tasks[Next].Address shr 16);
    PutChip(ExecBase + 278, Word(K.Tasks[Next].Address));
    FPrefetch.Flush;
  end;
end;
