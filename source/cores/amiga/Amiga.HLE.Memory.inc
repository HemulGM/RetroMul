  function Valid(A, N: Cardinal): Boolean;
  begin
    Result := (A < Cardinal(Length(FChip))) and (N <= Cardinal(Length(FChip)) - A);
  end;

  // Sorted live extents. Adjacent released ranges coalesce implicitly.
  function Space(Base, Size, Need, Exact: Cardinal; Reverse, Largest: Boolean;
    out Available: Cardinal): Cardinal;
  var
    Cursor, Limit, Best: Cardinal;

    procedure Gap(Stop: Cardinal);
    begin
      if Stop <= Cursor then
        Exit;
      var N := Stop - Cursor;
      if Largest then
        Available := Max(Available, N)
      else
        Inc(Available, N);
      if (N < Need) or (Need = 0) then
        Exit;
      if Exact <> 0 then
      begin
        if (Exact >= Cursor) and (Exact <= Stop - Need) then
          Best := Exact;
      end
      else if Reverse then
        Best := Stop - Need
      else if Best = 0 then
        Best := Cursor;
    end;

  begin
    Cursor := Base;
    Limit := Base + Size;
    Available := 0;
    Best := 0;
    for var I := 0 to K.BlockCount - 1 do
    begin
      var B := K.Blocks[I];
      if B.Address >= Limit then
        Break;
      if B.Address < Base then
        Continue;
      Gap(B.Address);
      Cursor := B.Address + B.Size;
    end;
    Gap(Limit);
    Result := Best;
  end;

  procedure Reserve(A, Size: Cardinal);
  begin
    var I := K.BlockCount;
    while (I > 0) and (K.Blocks[I - 1].Address > A) do
    begin
      K.Blocks[I] := K.Blocks[I - 1];
      Dec(I);
    end;
    K.Blocks[I].Address := A;
    K.Blocks[I].Size := Size;
    Inc(K.BlockCount);
  end;

  procedure ReleaseBlock(A: Cardinal; Size: Cardinal = 0);
  begin
    for var I := 0 to K.BlockCount - 1 do
      if K.Blocks[I].Address = A then
      begin
        if (Size <> 0) and ((Size > K.Blocks[I].Size) or
          (((Size + 7) and $FFFFFFF8) <> K.Blocks[I].Size)) then
          Exit;
        Dec(K.BlockCount);
        for var J := I to K.BlockCount - 1 do
          K.Blocks[J] := K.Blocks[J + 1];
        Exit;
      end;
  end;

  function GetMemory(Size, Flags: Cardinal; Exact: Cardinal = 0): Cardinal;
  var
    FreeBytes: Cardinal;
  begin
    Result := 0;
    if (Size = 0) or (Size > $400000) or (K.BlockCount >= Length(K.Blocks)) or
      (Flags and 6 = 6) then
      Exit;
    Size := (Size + 7) and $FFFFFFF8;
    var Reverse := Flags and $40000 <> 0;
    if Flags and 4 = 0 then
      Result := Space($8000, Length(FChip) - $8000, Size, Exact, Reverse, False, FreeBytes);
    if (Result = 0) and (Flags and 2 = 0) then
    begin
      if Length(FFast) > 0 then
        Result := Space($200000, Length(FFast), Size, Exact, Reverse, False, FreeBytes);
      if (Result = 0) and (Length(FSlow) > 0) then
        Result := Space($C00000, Length(FSlow), Size, Exact, Reverse, False, FreeBytes);
    end;
    if Result = 0 then
      Exit;
    Reserve(Result, Size);
    if Flags and $10000 <> 0 then
      if Result >= $C00000 then
        FillChar(FSlow[Result - $C00000], Size, 0)
      else if Result >= $200000 then
        FillChar(FFast[Result - $200000], Size, 0)
      else
        FillChar(FChip[Result], Size, 0);
  end;

  function AvailableMemory(Flags: Cardinal): Cardinal;
  var
    Total: Cardinal;

    procedure BankSpace(Base, Size: Cardinal);
    begin
      var Largest := Flags and $20000 <> 0;
      var N := Size;
      if Flags and $80000 = 0 then
        Space(Base, Size, 0, 0, False, Largest, N);
      if Largest then
        Total := Max(Total, N)
      else
        Inc(Total, N);
    end;

  begin
    Total := 0;
    if Flags and 4 = 0 then
      BankSpace($8000, Length(FChip) - $8000);
    if Flags and 2 = 0 then
    begin
      BankSpace($C00000, Length(FSlow));
      BankSpace($200000, Length(FFast));
    end;
    Result := Total;
  end;

  function Allocate(Size: Cardinal; Clear: Boolean): Cardinal;
  begin
    Result := GetMemory(Size, 2 or (Ord(Clear) shl 16));
  end;

  function MemoryKind(A: Cardinal): Cardinal;
  begin
    Result := 0;
    if (A > 0) and Valid(A, 1) then
      Result := 3
    else if ((A >= $200000) and (A - $200000 < Cardinal(Length(FFast)))) or
      ((A >= $C00000) and (A - $C00000 < Cardinal(Length(FSlow)))) then
      Result := 5;
  end;
