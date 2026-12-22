  function IRQLevel(Source: Integer): Integer;
  const
    Levels: array[0..13] of Byte = (1,1,1,2,3,3,3,4,4,4,4,5,5,6);
  begin
    Result := Levels[Source];
  end;

  procedure SetServer(Op: Word; Source, Handler: Cardinal);
  begin
    S.CPU.DataRegisters[0] := 0;
    if (Source > 13) or ((Handler <> 0) and not Valid(Handler, 22)) then Exit;
    var Level := IRQLevel(Source);
    case Op of
      162:
        begin
          S.CPU.DataRegisters[0] := K.Server[Source, 0];
          FillChar(K.Server[Source], SizeOf(K.Server[Source]), 0);
          K.Server[Source, 0] := Handler;
        end;
      168:
        begin
          if (Handler = 0) or (K.Server[Source, 7] <> 0) then Exit;
          var I := 7;
          while (I > 0) and ((K.Server[Source, I - 1] = 0) or
            (ShortInt(Byte(Chip(K.Server[Source, I - 1] + 8))) < ShortInt(FChip[Handler + 9]))) do
          begin
            K.Server[Source, I] := K.Server[Source, I - 1];
            Dec(I);
          end;
          K.Server[Source, I] := Handler;
        end;
      174:
        for var I := 0 to 7 do
          if K.Server[Source, I] = Handler then
          begin
            for var J := I to 6 do
              K.Server[Source, J] := K.Server[Source, J + 1];
            K.Server[Source, 7] := 0;
            Break;
          end;
    end;
    if K.Server[Source, 0] <> 0 then
    begin
      PutLong($60 + 4 * Level, HleROM + $5000 + Cardinal(Level * 64));
      WriteCustom($9A, $8000 or (1 shl Source));
      if K.Tasks[K.Current].Disable = 0 then WriteCustom($9A, $C000);
    end
    else
      WriteCustom($9A, 1 shl Source);
  end;

  procedure NextServer(Level: Byte; First, Claimed: Boolean);
  begin
    if First then
    begin
      K.ServiceBit[Level] := 0;
      K.ServiceIndex[Level] := 0;
    end
    else if Claimed then
      K.ServiceIndex[Level] := 8;
    var Pending := S.Reg[Request] and S.Reg[Enable];
    S.CPU.AddressRegisters[5] := 0;
    while K.ServiceBit[Level] < 14 do
    begin
      var Bit := K.ServiceBit[Level];
      if (IRQLevel(Bit) = Level) and ((K.ServiceIndex[Level] > 0) or (Pending and (1 shl Bit) <> 0)) then
      begin
        if K.ServiceIndex[Level] = 0 then WriteCustom($9C, 1 shl Bit);
        while K.ServiceIndex[Level] < 8 do
        begin
          var Handler := K.Server[Bit, K.ServiceIndex[Level]];
          Inc(K.ServiceIndex[Level]);
          if (Handler = 0) or not Valid(Handler, 22) then Break;
          var PC := LongAt(Handler + 18);
          if (PC = 0) or Odd(PC) then Continue;
          S.CPU.AddressRegisters[0] := $DFF000;
          S.CPU.AddressRegisters[1] := LongAt(Handler + 14);
          S.CPU.AddressRegisters[5] := PC;
          S.CPU.AddressRegisters[6] := ExecBase;
          S.CPU.DataRegisters[0] := Pending;
          Exit;
        end;
      end;
      Inc(K.ServiceBit[Level]);
      K.ServiceIndex[Level] := 0;
    end;
  end;
