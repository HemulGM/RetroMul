  function Lookup(const Name: string; const Fallback: string = ''): string;
  begin
    for var I := 0 to High(K.Names) do
      if SameText(string(K.Names[I]), Name) then
        Exit(string(K.Values[I]));
    Result := Fallback;
  end;

  procedure Define(const Name, Value: string);
  begin
    if Name.IsEmpty or (Name.Length > 255) or (Value.Length > 255) then
      Exit;
    for var I := 0 to High(K.Names) do
      if (K.Names[I] = '') or SameText(string(K.Names[I]), Name) then
      begin
        K.Names[I] := ShortString(Name);
        K.Values[I] := ShortString(Value);
        Exit;
      end;
  end;

  function Resolve(const Name: string): string;
  begin
    var Pos := Name.IndexOf(':');
    var Base := string(K.Tasks[K.Current].Directory);
    var Rest := Name;
    if Pos >= 0 then
    begin
      var Device := Name.Substring(0, Pos + 1);
      Base := Lookup(Device);
      Rest := Name.Substring(Pos + 1);
    end;
    while Rest.StartsWith('/') do
    begin
      Base := Base.Substring(0, Max(Base.IndexOf(':') + 1, Base.LastIndexOf('/')));
      Rest := Rest.Substring(1);
    end;
    if not Base.IsEmpty and not Rest.IsEmpty then
      Base := Base + '/';
    Result := Base + Rest;
  end;

  function LoadProgram(const Name: string): Cardinal;
  begin
    Result := 0;
    var Data: TBytes;
    if not VolumeRead(Name, Data) or (K.BlockCount >= Length(K.Blocks)) then
      Exit;
    var Base := Cardinal($8000);
    for var I := 0 to K.BlockCount do
    begin
      var Limit := Cardinal(Length(FChip));
      if I < K.BlockCount then
        Limit := Min(Limit, K.Blocks[I].Address);
      if Limit > Base then
      begin
        var Top := Base;
        Result := AmigaLoadHunks(Data, FChip, Top, Limit);
        if Result <> 0 then
        begin
          Reserve(Base, (Top - Base + 7) and $FFFFFFF8);
          Exit;
        end;
      end;
      if (I = K.BlockCount) or (Limit = Cardinal(Length(FChip))) then
        Break;
      Base := Limit + K.Blocks[I].Size;
    end;
  end;

  function WordToken(var Line: string): string;
  begin
    Line := Line.TrimLeft;
    Result := '';
    var Quoted := False;
    var I := 1;
    while I <= Line.Length do
    begin
      var C := Line[I];
      Inc(I);
      if (C = '*') and (I <= Line.Length) then
      begin
        Result := Result + Line[I];
        Inc(I);
      end
      else if C = '"' then
        Quoted := not Quoted
      else if not Quoted and (C = ';') then
      begin
        I := Line.Length + 1;
        Break;
      end
      else if not Quoted and (C <= ' ') then
        Break
      else
        Result := Result + C;
    end;
    Line := Line.Substring(I - 1).TrimLeft;
  end;

  function Expand(const Line: string): string;
  begin
    Result := '';
    var I := 1;
    while (I <= Line.Length) and (Result.Length < 1024) do
    begin
      if Line[I] <> '$' then
      begin
        Result := Result + Line[I];
        Inc(I);
        Continue;
      end;
      Inc(I);
      var Braces := (I <= Line.Length) and (Line[I] = '{');
      if Braces then
        Inc(I);
      var Start := I;
      while (I <= Line.Length) and CharInSet(Line[I], ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
        Inc(I);
      Result := Result + Lookup('$' + Copy(Line, Start, I - Start));
      if Braces and (I <= Line.Length) and (Line[I] = '}') then
        Inc(I);
    end;
  end;

  function PushScript(const Path: string): Boolean;
  begin
    Result := False;
    if Path.IsEmpty or (Path.Length > 255) or (K.Depth >= Length(K.Scripts)) then
      Exit;
    K.Scripts[K.Depth] := Default(THLEScript);
    K.Scripts[K.Depth].Path := ShortString(Path);
    Inc(K.Depth);
    Result := True;
  end;

  function FileExistsOnDisk(const Name: string): Boolean;
  begin
    var Size: Cardinal;
    var Directory: Boolean;
    Result := VolumeInfo(Name, Size, Directory);
  end;

  function Condition(Expr: string): Boolean;
  begin
    var Test := WordToken(Expr);
    var Negate := SameText(Test, 'not');
    if Negate then
      Test := WordToken(Expr);
    if SameText(Test, 'exists') then
      Result := FileExistsOnDisk(Resolve(WordToken(Expr)))
    else if SameText(Test, 'warn') then
      Result := K.ReturnCode >= 5
    else if SameText(Test, 'error') then
      Result := K.ReturnCode >= 10
    else if SameText(Test, 'fail') then
      Result := K.ReturnCode >= 20
    else
    begin
      var Op := WordToken(Expr);
      var RHS := WordToken(Expr);
      Result := SameText(Op, 'EQ') and SameText(Test, RHS);
      if SameText(Op, 'GT') then
        Result := StrToIntDef(Test, 0) > StrToIntDef(RHS, 0);
      if SameText(Op, 'GE') then
        Result := StrToIntDef(Test, 0) >= StrToIntDef(RHS, 0);
    end;
    Result := Result xor Negate;
  end;

  procedure ConsoleText(const Text: string);
  begin
    if K.Screen = 0 then OpenScreen(0, 0);
    if not Valid(K.Screen, 232) or (K.Screen = 0) then Exit;
    var RP := K.Screen + 84;
    var W := Max(8, Integer(Chip(K.Screen + 12)));
    var H := Max(8, Integer(Chip(K.Screen + 14)));
    for var C in Text do
    begin
      if C = #13 then Continue;
      if (C = #10) or (Integer(K.ConsoleX) + 8 > W) then
      begin
        K.ConsoleX := 0;
        K.ConsoleY := Word((Integer(K.ConsoleY) + 8) mod H);
        if C = #10 then Continue;
      end;
      PutChip(RP + 36, K.ConsoleX);
      PutChip(RP + 38, Word(K.ConsoleY + 6));
      DrawTextRP(RP, C);
      Inc(K.ConsoleX, 8);
    end;
  end;

  procedure NextCommand;
  begin
    S.CPU.AddressRegisters[0] := 0;
    var Loaded := '';
    var Lines: TArray<string>;
    for var Budget := 1 to 512 do
    begin
      if K.Depth = 0 then
        Exit;
      var Script: ^THLEScript := @K.Scripts[K.Depth - 1];
      if Loaded <> string(Script.Path) then
      begin
        var Data: TBytes;
        Loaded := string(Script.Path);
        if not VolumeRead(Loaded, Data) or (Length(Data) > 65536) then
        begin
          Dec(K.Depth);
          Loaded := '';
          K.ReturnCode := 10;
          Continue;
        end;
        Lines := TEncoding.ASCII.GetString(Data).Replace(#13, '').Split([#10]);
      end;
      if Cardinal(Script.Line) >= Cardinal(Length(Lines)) then
      begin
        Dec(K.Depth);
        Continue;
      end;
      var Line := Expand(Lines[Script.Line]).Trim;
      Inc(Script.Line);
      while Line.EndsWith('+') and (Script.Line < Length(Lines)) and (Line.Length < 4096) do
      begin
        Line := Line.Substring(0, Line.Length - 1) + Expand(Lines[Script.Line]).TrimRight;
        Inc(Script.Line);
      end;
      var Name := WordToken(Line);
      if Name.IsEmpty or Name.StartsWith('.') then
        Continue;
      var Background := MatchText(Name, ['run', 'c:run', 'runback', 'c:runback']);
      if Background then
        Name := WordToken(Line);
      var Silent := Line.ToUpperInvariant.Contains('>NIL:') or Name.ToUpperInvariant.Contains('>NIL:');
      while Name.StartsWith('>') or Name.StartsWith('<') do
        Name := WordToken(Line);
      while Line.StartsWith('>') or Line.StartsWith('<') do
        WordToken(Line);
      var Cmd := Name.ToLowerInvariant;
      if Cmd.StartsWith('c:') or Cmd.StartsWith('c/') then
        Cmd := Cmd.Substring(2);
      if Cmd = 'if' then
      begin
        Inc(Script.Level);
        if (Script.Skip = 0) and not Condition(Line) then
          Script.Skip := Script.Level;
        Continue;
      end;
      if (Cmd = 'else') or (Cmd = 'endif') then
      begin
        if Script.Skip = Script.Level then
          Script.Skip := 0
        else if (Cmd = 'else') and (Script.Skip = 0) then
          Script.Skip := Script.Level;
        if Cmd = 'endif' then
          Script.Level := Max(0, Script.Level - 1);
        Continue;
      end;
      if Script.Skip <> 0 then
        Continue;
      if (Cmd = 'endcli') or (Cmd = 'quit') or (Cmd = 'endshell') then
      begin
        Dec(K.Depth);
        Continue;
      end;
      if (Cmd = 'set') or (Cmd = 'setenv') then
      begin
        var Key := WordToken(Line);
        Define('$' + Key, Line);
        Continue;
      end;
      if MatchText(Cmd, ['copy','makedir','delete']) then
      begin
        var Source := WordToken(Line);
        if SameText(Source, 'from') then Source := WordToken(Line);
        Source := Resolve(Source);
        var Done: Boolean;
        if Cmd = 'makedir' then
          Done := RamStore(Source, True, nil)
        else if Cmd = 'delete' then
          Done := RamDelete(Source)
        else
        begin
          var Target := WordToken(Line);
          if SameText(Target, 'to') then Target := WordToken(Line);
          Target := Resolve(Target);
          var Size: Cardinal;
          var Directory: Boolean;
          if VolumeInfo(Target, Size, Directory) and Directory then
            Target := Target + '/' + Source.Substring(Source.LastIndexOf('/') + 1);
          var Bytes: TBytes;
          Done := VolumeRead(Source, Bytes) and RamStore(Target, False, Bytes);
        end;
        K.ReturnCode := 0;
        if not Done then
        begin
          K.MissingCommand := ShortString(Cmd);
          K.ReturnCode := 10;
        end;
        Continue;
      end;
      if Cmd = 'assign' then
      begin
        var Key := WordToken(Line);
        Define(Key, Resolve(WordToken(Line)));
        Continue;
      end;
      if Cmd = 'cd' then
      begin
        if not Line.IsEmpty then
          K.Tasks[K.Current].Directory := ShortString(Resolve(WordToken(Line)));
        Continue;
      end;
      if Cmd = 'path' then
      begin
        var Path := Resolve(WordToken(Line));
        if SameText(Line, 'add') then
          Path := string(K.Search) + ';' + Path;
        K.Search := ShortString(Path);
        Continue;
      end;
      if Cmd = 'execute' then
      begin
        PushScript(Resolve(WordToken(Line)));
        Continue;
      end;
      if Cmd = 'stack' then
      begin
        K.StackSize := EnsureRange(StrToIntDef(Line, 4096), 1024, 65536);
        Continue;
      end;
      if Cmd = 'failat' then
      begin
        K.FailAt := EnsureRange(StrToIntDef(WordToken(Line), 10), 1, 255);
        Continue;
      end;
      if Cmd = 'skip' then
      begin
        var LabelName := WordToken(Line);
        var Back := SameText(Line, 'back');
        if Back then Script.Line := 0;
        while Script.Line < Length(Lines) do
        begin
          var Candidate := Lines[Script.Line];
          Inc(Script.Line);
          if SameText(WordToken(Candidate), 'lab') and SameText(WordToken(Candidate), LabelName) then
            Break;
        end;
        Continue;
      end;
      if Cmd = 'echo' then
      begin
        if not Silent then ConsoleText(WordToken(Line) + #10);
        Continue;
      end;
      if Cmd = 'type' then
      begin
        var Bytes: TBytes;
        if not Silent and VolumeRead(Resolve(WordToken(Line)), Bytes) then
          ConsoleText(TEncoding.ASCII.GetString(Bytes, 0, Min(4096, Length(Bytes))));
        Continue;
      end;
      if Cmd = 'wait' then
      begin
        var Ticks := EnsureRange(StrToIntDef(WordToken(Line), 1), 0, 86400);
        if not SameText(Line, 'ticks') then Ticks := Ticks * 50;
        K.Tasks[K.Current].Wake := S.Frame + Cardinal(Ticks);
        K.Switch := True;
        S.CPU.AddressRegisters[0] := HleROM + $508;
        Exit;
      end;
      if Cmd = 'cls' then
      begin
        if K.Screen <> 0 then FillRP(K.Screen + 84, 0, 0, 2047, 2047, 0);
        K.ConsoleX := 0;
        K.ConsoleY := 0;
        Continue;
      end;
      if Cmd = 'loadwb' then
      begin
        if K.Workbench = 0 then K.Workbench := OpenScreen(0, 0);
        K.MissingCommand := 'LoadWB';
        Continue;
      end;
      if MatchText(Cmd, ['setpatch','addbuffers','resident','binddrivers',
        'lab','prompt','version','setmap','system/setmap','setclock','fastmemfirst','system/fastmemfirst']) then
      begin
        K.MissingCommand := ShortString(Cmd);
        Continue;
      end;
      var Entry := LoadProgram(Resolve(Name));
      if (Entry = 0) and not Name.Contains(':') then
        for var Dir in string(K.Search).Split([';']) do
        begin
          Entry := LoadProgram(Dir + '/' + Name);
          if Entry <> 0 then
            Break;
        end;
      if Entry = 0 then
      begin
        K.MissingCommand := ShortString(Name);
        K.ReturnCode := 10;
        Continue;
      end;
      var Args := Line + #10;
      var N := Min(255, Args.Length);
      for var I := 1 to N do
        FChip[$3000 + I - 1] := Byte(Ord(Args[I]));
      FChip[$3000 + N] := 0;
      if Background then
      begin
        var Port := Spawn(Entry, K.StackSize, 0, 0, 0, 0);
        if Port = 0 then
          ReleaseBlock(Entry - 8)
        else
        begin
          var T: ^THLETask := @K.Tasks[TaskIndex(Port - 92)];
          T.Segment := Entry - 8;
          T.CPU.DataRegisters[0] := N;
          T.CPU.AddressRegisters[0] := T.Address + 256;
          Move(FChip[$3000], FChip[T.Address + 256], N + 1);
        end;
        Continue;
      end;
      S.CPU.AddressRegisters[7] := $7FFC;
      if K.StackSize > $3000 then
      begin
        K.CommandStack := Allocate(K.StackSize + 4, True);
        if K.CommandStack <> 0 then
          S.CPU.AddressRegisters[7] := K.CommandStack + (K.StackSize and $FFFFFFFC);
      end;
      PutLong(S.CPU.AddressRegisters[7], K.StackSize);
      K.Command := Entry - 8;
      S.CPU.AddressRegisters[0] := Entry;
      S.CPU.DataRegisters[0] := N;
      Exit;
    end;
  end;
