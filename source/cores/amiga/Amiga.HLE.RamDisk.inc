  // RAM: lives in guest allocations and is included in machine snapshots.
  function RamIndex(const Path: string): Integer;
  begin
    for var I := 0 to High(K.RamFiles) do
      if (K.RamFiles[I].Name <> '') and SameText(string(K.RamFiles[I].Name), Path) then
        Exit(I);
    Result := -1;
  end;

  function VolumeInfo(const Path: string; out Size: Cardinal; out Directory: Boolean): Boolean;
  begin
    if not Path.StartsWith('RAM:', True) then
      Exit(AmigaBootInfo(FDisk, Path, Size, Directory));
    Size := 0;
    Directory := SameText(Path, 'RAM:');
    if Directory then Exit(True);
    var I := RamIndex(Path);
    if I < 0 then Exit(False);
    Directory := K.RamFiles[I].Directory;
    Size := K.RamFiles[I].Size;
    Result := True;
  end;

  function VolumeRead(const Path: string; out Data: TBytes): Boolean;
  begin
    if not Path.StartsWith('RAM:', True) then
      Exit(AmigaBootFile(FDisk, Path, Data));
    Data := nil;
    var I := RamIndex(Path);
    if I < 0 then Exit(False);
    var R: ^THLERamFile := @K.RamFiles[I];
    if R.Directory or not Valid(R.Address, R.Size) then Exit(False);
    Data := Copy(FChip, R.Address, R.Size);
    Result := True;
  end;

  function RamStore(const Path: string; Directory: Boolean; const Data: TBytes): Boolean;
  begin
    Result := False;
    if not Path.StartsWith('RAM:', True) or (Path.Length <= 4) or (Path.Length > 250) then Exit;
    var Parent := Path.LastIndexOf('/');
    if Parent > 4 then
    begin
      var P := RamIndex(Path.Substring(0, Parent));
      if (P < 0) or not K.RamFiles[P].Directory then Exit;
    end;
    var I := RamIndex(Path);
    if I < 0 then
    begin
      I := 0;
      while (I < Length(K.RamFiles)) and (K.RamFiles[I].Name <> '') do Inc(I);
      if I >= Length(K.RamFiles) then Exit;
    end
    else if K.RamFiles[I].Directory or Directory then Exit;
    var R: ^THLERamFile := @K.RamFiles[I];
    var N := Cardinal(Length(Data));
    var A := R.Address;
    if (N > R.Size) or (N = 0) then
    begin
      A := 0;
      if N <> 0 then
      begin
        A := Allocate(N, False);
        if A = 0 then Exit;
      end;
      ReleaseBlock(R.Address);
    end;
    if (N <> 0) and not Valid(A, N) then Exit;
    if N <> 0 then Move(Data[0], FChip[A], N);
    R.Name := ShortString(Path);
    R.Size := N;
    R.Address := A;
    R.Directory := Directory;
    Result := True;
  end;

  function RamDelete(const Path: string): Boolean;
  begin
    var I := RamIndex(Path);
    if I < 0 then Exit(False);
    if K.RamFiles[I].Directory then
      for var J := 0 to High(K.RamFiles) do
        if string(K.RamFiles[J].Name).StartsWith(Path + '/', True) then Exit(False);
    ReleaseBlock(K.RamFiles[I].Address);
    K.RamFiles[I] := Default(THLERamFile);
    Result := True;
  end;
