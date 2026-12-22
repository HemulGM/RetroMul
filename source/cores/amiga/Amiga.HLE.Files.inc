  function LockIndex(BPTR: Cardinal): Integer;
  begin
    if BPTR <> 0 then
      for var I := 0 to High(K.LockAddr) do
        if K.LockAddr[I] = BPTR then
          Exit(I);
    Result := -1;
  end;

  function LockPath(const Path: string): Cardinal;
  begin
    Result := 0;
    K.Tasks[K.Current].ErrorCode := 205;
    if (Path.Length > 255) or not FileExistsOnDisk(Path) then
      Exit;
    K.Tasks[K.Current].ErrorCode := 103;
    for var I := 0 to High(K.LockAddr) do
      if K.LockAddr[I] = 0 then
      begin
        var Addr := Allocate(20, True);
        if Addr = 0 then Exit;
        PutLong(Addr + 4, I + 1);
        PutLong(Addr + 8, $FFFFFFFE);
        Result := Addr shr 2;
        K.Locks[I] := ShortString(Path);
        K.LockAddr[I] := Result;
        K.Tasks[K.Current].ErrorCode := 0;
        Exit;
      end;
  end;

  function WriteString(A, Limit: Cardinal; const Text: string): Boolean;
  begin
    var N := Cardinal(Text.Length);
    Result := (Limit > N) and (A <> 0) and Valid(A, N + 1);
    if not Result then Exit;
    for var I := 1 to Text.Length do
      FChip[A + Cardinal(I - 1)] := Byte(Ord(Text[I]));
    FChip[A + N] := 0;
  end;

  procedure FileCall(LVO: Word; D1, D2, D3: Cardinal);
  begin
    var I := LockIndex(D1);
    var Path := '';
    if I >= 0 then Path := string(K.Locks[I]);
    if (I < 0) and (D1 <> 0) and (LVO <> 84) and (LVO < 492) then
    begin
      K.Tasks[K.Current].ErrorCode := 211;
      Exit;
    end;
    case LVO of
      84: S.CPU.DataRegisters[0] := LockPath(Resolve(GuestName(D1)));
      90:
        if I >= 0 then
        begin
          ReleaseBlock(D1 shl 2);
          K.LockAddr[I] := 0;
          K.Locks[I] := '';
        end;
      96: S.CPU.DataRegisters[0] := LockPath(Path);
      102:
        begin
          var Size: Cardinal;
          var Directory: Boolean;
          if (D2 = 0) or not Valid(D2, 260) or not VolumeInfo(Path, Size, Directory) then
            Exit;
          FillChar(FChip[D2], 260, 0);
          var Kind := Cardinal($FFFFFFFD);
          if Directory then Kind := 2;
          PutLong(D2 + 4, Kind);
          WriteString(D2 + 8, 108, Path.Substring(Path.LastIndexOf('/') + 1));
          PutLong(D2 + 120, Kind);
          PutLong(D2 + 124, Size);
          PutLong(D2 + 128, (Size + 511) div 512);
          S.CPU.DataRegisters[0] := $FFFFFFFF;
        end;
      126:
        begin
          var Proc := K.Tasks[K.Current].Address;
          S.CPU.DataRegisters[0] := LongAt(Proc + 152);
          PutLong(Proc + 152, D1);
          K.Tasks[K.Current].Directory := ShortString(Path);
        end;
      210:
        if not Path.IsEmpty then
          S.CPU.DataRegisters[0] := LockPath(Path.Substring(0, Max(0, Path.LastIndexOf('/'))));
      402: S.CPU.DataRegisters[0] := Cardinal(-Ord(WriteString(D2, D3, 'DF0:' + Path)));
      564: S.CPU.DataRegisters[0] := Cardinal(-Ord(WriteString(D1, D2, 'DF0:' + string(K.Tasks[K.Current].Directory))));
      612:
        begin
          var J := LockIndex(D2);
          if J >= 0 then
          begin
            Define(GuestName(D1), string(K.Locks[J]));
            S.CPU.DataRegisters[0] := $FFFFFFFF;
          end;
        end;
    end;
  end;
