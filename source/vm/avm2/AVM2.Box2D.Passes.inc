  // Crazy Racers b2World methods 5756 (Solve) and 5757 (SolveTOI).
  // Branch labels are byte offsets in the SHA-256-verified ABC.
  // The VM frame, property access, calls and work limit use the shared runtime.

  procedure RaiseBox2DWorkLimit;
  begin
    raise EAVM2Error.Create('AVM2 instruction limit');
  end;

  procedure ChargeBox2DInstruction;
  begin
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
  end;

  function PopTruth: Boolean;
  begin
    Result := Truth(Pop);
  end;

  function PopNumber: Double;
  begin
    Result := CoerceNumber(Pop);
  end;

  procedure PushNull;
  begin
    Push(TAVM2Value.Ref(nil));
  end;

  procedure PushStackScope;
  begin
    if ScopeTop >= ScopeLimit then
      raise EAVM2Error.Create('AVM2 scope stack overflow');
    A := Pop;
    CheckNullReceiver(A);
    CopyValue(A, Scopes[ScopeTop]);
    Inc(ScopeTop);
  end;

  procedure DuplicateBox2DValue;
  begin
    A := Pop;
    Push(A);
    Push(A);
  end;

  procedure DiscardBox2DValue;
  begin
    Pop;
  end;

  procedure CallBox2DProperty(NameIndex, ArgumentCount: Integer; HasResult: Boolean);
  begin
    B := CallPropertyOnStack(NameIndex, ArgumentCount, False);
    if HasResult then
      Push(B);
  end;

  procedure ClearBox2DLocal(Index: Integer);
  begin
    Locals[Index] := Default(TAVM2Value);
  end;

  // Fuse field reads only while they can use the same direct reads as LoadLocal.
  // A dynamic field or accessor resumes with the regular stack operation.
  procedure LoadBox2DFields(Index, Destination, Coercion: Integer; const Fields: array of Integer);
  var
    FieldIndex: Integer;
    Value, Field: PAVM2Value;
    Cached: ^TAVM2ResolvedType;
  begin
    ChargeBox2DInstruction;
    Value := @Locals[Index];
    FieldIndex := 0;
    if StackTop < StackLimit then
    begin
      while (FieldIndex < Length(Fields)) and (Value.Obj <> nil) and (FWork > 0) do
      begin
        Field := FindOwnField(Value.Obj, Fields[FieldIndex], Module.StaticNames[Fields[FieldIndex]]);
        if Field = nil then
          Break;
        Value := Field;
        Inc(FieldIndex);
        Dec(FWork);
      end;
      if (FieldIndex = Length(Fields)) and (Coercion <> 0) and (FWork > 1) then
      begin
        Cached := @Module.ResolvedTypes[Coercion];
        if (Cached.Generation = FDefinitionGeneration) and (Cached.Kind = atClass) and
          (Cached.ClassObject <> nil) then
        begin
          if Value.Kind in [a2Null, a2Undefined] then
          begin
            Locals[Destination] := TAVM2Value.Ref(nil);
            Dec(FWork, 2);
            Exit;
          end;
          if (Value.Kind = a2Object) and (Value.Obj <> nil) and (Value.Obj.Kind <> a2Class) and
            (Value.Obj.ClassObject = Cached.ClassObject) then
          begin
            CopyValue(Value^, Locals[Destination]);
            Dec(FWork, 2);
            Exit;
          end;
        end;
      end;
      if (FieldIndex = Length(Fields)) and (Coercion = 0) and (Destination >= 0) and (FWork > 0) then
      begin
        Dec(FWork);
        CopyValue(Value^, Locals[Destination]);
        Exit;
      end;
    end;
    Push(Value^);
    while FieldIndex < Length(Fields) do
    begin
      ChargeBox2DInstruction;
      GetStackProperty(Fields[FieldIndex]);
      Inc(FieldIndex);
    end;
    if Coercion <> 0 then
    begin
      ChargeBox2DInstruction;
      ApplyStackType(Coercion, $80);
    end;
    if Destination >= 0 then
    begin
      ChargeBox2DInstruction;
      StoreLocal(Destination);
    end;
  end;

  function TestBox2DLocal(Index: Integer): Boolean;
  begin
    if (StackTop < StackLimit) and (FWork >= 2) then
    begin
      Dec(FWork, 2);
      Exit(Truth(Locals[Index]));
    end;
    ChargeBox2DInstruction;
    Push(Locals[Index]);
    ChargeBox2DInstruction;
    Result := PopTruth;
  end;

  procedure LoadBox2DScope(Index: Integer);
  begin
    ChargeBox2DInstruction;
    if (Locals[Index].Kind = a2Object) and (Locals[Index].Obj <> nil) and
      (ScopeTop < ScopeLimit) and (StackTop < StackLimit) and (FWork > 0) then
    begin
      CopyValue(Locals[Index], Scopes[ScopeTop]);
      Inc(ScopeTop);
      Dec(FWork);
    end
    else
    begin
      Push(Locals[Index]);
      ChargeBox2DInstruction;
      PushStackScope;
    end;
  end;

  procedure StoreBox2DInt(Index, Value: Integer);
  begin
    Locals[Index] := TAVM2Value.Num(Value, a2Int);
  end;

  procedure RunBox2DSolve;
  label
    Offset40, Offset54, Offset108, Offset131, Offset148, Offset175, Offset193, Offset209,
    Offset242, Offset262, Offset284, Offset292, Offset311, Offset357, Offset396, Offset414,
    Offset426, Offset449, Offset477, Offset494, Offset502, Offset562, Offset596, Offset605,
    Offset623, Offset641, Offset664, Offset703, Offset737, Offset746, Offset752, Offset783,
    Offset826, Offset828, Offset841, Offset850, Offset864, Offset880, Offset890, Offset901,
    Offset912, Offset933, Offset941, Offset959, Offset964, Offset971;
  begin
    LoadBox2DScope(0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(11);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(12);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(117, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(13);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(116, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(14);
    LoadBox2DFields(0, 3, 87, [3156]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset54;

  Offset40:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[3]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[1]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3124, 1, False);
    LoadBox2DFields(3, 3, 87, [3254]);

  Offset54:
    if TestBox2DLocal(3) then
      goto Offset40;
    LoadBox2DFields(0, -1, 0, [3148]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(3149, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(4);
    LoadBox2DFields(0, -1, 0, [3153]);
    LoadBox2DFields(0, -1, 0, [3154]);
    LoadBox2DFields(0, -1, 0, [3155]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    LoadBox2DFields(0, -1, 0, [3145, 4704]);
    LoadBox2DFields(0, -1, 0, [3147]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2677, 6, False);
    LoadBox2DFields(0, 2, 35, [3150]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset131;

  Offset108:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    LoadBox2DFields(2, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(2, 2, 35, [3254]);

  Offset131:
    if TestBox2DLocal(2) then
      goto Offset108;
    LoadBox2DFields(0, 5, 94, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset175;

  Offset148:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    LoadBox2DFields(5, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(5, 5, 94, [3254]);

  Offset175:
    if TestBox2DLocal(5) then
      goto Offset148;
    LoadBox2DFields(0, 6, 34, [3151]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset209;

  Offset193:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3318, $61);
    LoadBox2DFields(6, 6, 34, [3254]);

  Offset209:
    if TestBox2DLocal(6) then
      goto Offset193;
    LoadBox2DFields(0, -1, 0, [3153]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(7);
    LoadBox2DFields(0, 8, 108, [3139]);
    LoadBox2DFields(0, 9, 35, [3150]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset850;

  Offset242:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset262;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset841;

  Offset262:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset284;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2752, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset284:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset292;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset841;

  Offset292:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset311;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset841;

  Offset311:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[4]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3251, 0, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L + 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(15);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    LoadBox2DFields(9, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset752;

  Offset357:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L - 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(7809);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[4]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3249, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset396;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3674, 1, False);

  Offset396:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset414;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset752;

  Offset414:
    LoadBox2DFields(2, 13, 117, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset605;

  Offset426:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(13, -1, 0, [2767, 3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset449;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset596;

  Offset449:
    LoadBox2DFields(13, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3604, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset477;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    LoadBox2DFields(13, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4820, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset477:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset494;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    LoadBox2DFields(13, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4817, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset494:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset502;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset596;

  Offset502:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[4]);
    LoadBox2DFields(13, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4847, 1, False);
    LoadBox2DFields(13, -1, 0, [2767]);
    LoadBox2DFields(13, -1, 0, [2767, 3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(13, -1, 0, [4619]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(12);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(3144);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset562;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset596;

  Offset562:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L + 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    LoadBox2DFields(12, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ClearBox2DLocal(16);

  Offset596:
    LoadBox2DFields(13, 13, 117, [3908]);

  Offset605:
    if TestBox2DLocal(13) then
      goto Offset426;
    LoadBox2DFields(2, 14, 116, [3698]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset746;

  Offset623:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(14, -1, 0, [4812, 3318]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset641;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset737;

  Offset641:
    LoadBox2DFields(14, -1, 0, [4619]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(12);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2752, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset664;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset737;

  Offset664:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[4]);
    LoadBox2DFields(14, -1, 0, [4812]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4848, 1, False);
    LoadBox2DFields(14, -1, 0, [4812]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3318, $61);
    LoadBox2DFields(12, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset703;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset737;

  Offset703:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L + 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    LoadBox2DFields(12, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ClearBox2DLocal(16);

  Offset737:
    LoadBox2DFields(14, 14, 116, [3908]);

  Offset746:
    if TestBox2DLocal(14) then
      goto Offset623;

  Offset752:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($17) then
      goto Offset357;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[4]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[1]);
    LoadBox2DFields(0, -1, 0, [3158]);
    LoadBox2DFields(0, -1, 0, [3159]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4844, 3, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(11);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset828;

  Offset783:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(4, -1, 0, [4852]);
    LoadBox2DFields(11, 2, 35, [7809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset826;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    LoadBox2DFields(2, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);

  Offset826:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[11])));
    StoreBox2DInt(11, Integer(IntBits(L + 1)));

  Offset828:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    LoadBox2DFields(4, -1, 0, [4856]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($15) then
      goto Offset783;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ClearBox2DLocal(15);

  Offset841:
    LoadBox2DFields(9, 9, 35, [3254]);

  Offset850:
    if TestBox2DLocal(9) then
      goto Offset242;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(11);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset890;

  Offset864:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    LoadBox2DFields(11, -1, 0, [7809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset880;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset901;

  Offset880:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[11])));
    StoreBox2DInt(11, Integer(IntBits(L + 1)));

  Offset890:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    LoadBox2DFields(8, -1, 0, [5001]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($15) then
      goto Offset864;

  Offset901:
    LoadBox2DFields(0, 2, 35, [3150]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset971;

  Offset912:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset933;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2752, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset933:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset941;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset964;

  Offset941:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset959;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset964;

  Offset959:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3683, 0, False);

  Offset964:
    LoadBox2DFields(2, 2, 35, [3254]);

  Offset971:
    if TestBox2DLocal(2) then
      goto Offset912;
    LoadBox2DFields(0, -1, 0, [3145]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4700, 0, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Exit;
  end;

  procedure RunBox2DSolveTOI;
  label
    Offset146, Offset178, Offset195, Offset228, Offset246, Offset262, Offset272, Offset295,
    Offset318, Offset332, Offset340, Offset372, Offset433, Offset466, Offset474, Offset531,
    Offset573, Offset611, Offset631, Offset661, Offset684, Offset703, Offset718, Offset727,
    Offset757, Offset765, Offset891, Offset935, Offset950, Offset976, Offset1026, Offset1069,
    Offset1087, Offset1099, Offset1118, Offset1140, Offset1168, Offset1185, Offset1193, Offset1253,
    Offset1283, Offset1313, Offset1322, Offset1328, Offset1340, Offset1359, Offset1376, Offset1399,
    Offset1438, Offset1468, Offset1498, Offset1507, Offset1513, Offset1602, Offset1645, Offset1663,
    Offset1680, Offset1713, Offset1719, Offset1721, Offset1740, Offset1778, Offset1797, Offset1819,
    Offset1838, Offset1842;
  begin
    LoadBox2DScope(0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(92, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(3);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(92, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(4);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(5);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(6);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(117, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(7);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(34, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(94, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(11);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(94, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(12);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(NaN);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(13);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(14);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(15);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(95, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(17);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(18);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(NaN);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(NaN);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(20);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(116, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(21);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(22);
    LoadBox2DFields(0, -1, 0, [3148]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(3149, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(9);
    LoadBox2DFields(0, -1, 0, [3153]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(4735, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6653);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(4735, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6654);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    LoadBox2DFields(0, -1, 0, [3145, 4704]);
    LoadBox2DFields(0, -1, 0, [3147]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2677, 6, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6410, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(108, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(10);
    LoadBox2DFields(0, 2, 35, [3150]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset178;

  Offset146:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    LoadBox2DFields(2, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(2, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Module.ABC.Doubles[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4841, $61);
    LoadBox2DFields(2, 2, 35, [3254]);

  Offset178:
    if TestBox2DLocal(2) then
      goto Offset146;
    LoadBox2DFields(0, 11, 94, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset228;

  Offset195:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    LoadBox2DFields(11, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(11, 11, 94, [3254]);

  Offset228:
    if TestBox2DLocal(11) then
      goto Offset195;
    LoadBox2DFields(0, 8, 34, [3151]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset262;

  Offset246:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[8]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3318, $61);
    LoadBox2DFields(8, 8, 34, [3254]);

  Offset262:
    if TestBox2DLocal(8) then
      goto Offset246;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1838;

  Offset272:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(94, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(12);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(13);
    LoadBox2DFields(0, 11, 94, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset727;

  Offset295:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3604, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset318;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4820, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset318:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset332;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4818, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset332:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset340;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset718;

  Offset340:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);
    LoadBox2DFields(11, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset372;
    LoadBox2DFields(11, -1, 0, [4834]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset684;

  Offset372:
    LoadBox2DFields(11, 3, 92, [4830]);
    LoadBox2DFields(11, 4, 92, [4831]);
    LoadBox2DFields(3, 5, 35, [3624]);
    LoadBox2DFields(4, 6, 35, [3624]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6548);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Ord(not PopTruth), a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset433;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset433:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset466;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6548);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Ord(not PopTruth), a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset466;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset466:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset474;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset718;

  Offset474:
    LoadBox2DFields(5, -1, 0, [3689, 4841]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(20);
    LoadBox2DFields(5, -1, 0, [3689, 4841]);
    LoadBox2DFields(6, -1, 0, [3689, 4841]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($0C) then
      goto Offset531;
    LoadBox2DFields(6, -1, 0, [3689, 4841]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(20);
    LoadBox2DFields(5, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[20]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4835, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset573;

  Offset531:
    LoadBox2DFields(6, -1, 0, [3689, 4841]);
    LoadBox2DFields(5, -1, 0, [3689, 4841]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($0C) then
      goto Offset573;
    LoadBox2DFields(5, -1, 0, [3689, 4841]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(20);
    LoadBox2DFields(6, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[20]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4835, 1, False);

  Offset573:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    LoadBox2DFields(5, -1, 0, [3689]);
    LoadBox2DFields(6, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4827, 2, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(4735, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Module.ABC.Doubles[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AE);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset611;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AE);

  Offset611:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(6668, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Module.ABC.Doubles[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AF);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset631;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AD);

  Offset631:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset661;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A1);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[20]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($0E) then
      goto Offset661;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(19);

  Offset661:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4834, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[11]);
    LoadBox2DFields(11, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);

  Offset684:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(5, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(7826);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AD);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset703;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AD);

  Offset703:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset718;
    LoadBox2DFields(11, 12, 94, []);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[19]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if (StackTop > 0) and (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
      Stack[StackTop - 1].Kind := a2Number
    else
      PushNumber(PopNumber);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(13);

  Offset718:
    LoadBox2DFields(11, 11, 94, [3254]);

  Offset727:
    if TestBox2DLocal(11) then
      goto Offset295;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNull;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset757;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(100, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(5, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(7826);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A1);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushRelation($AD);

  Offset757:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset765;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1842;

  Offset765:
    LoadBox2DFields(12, 3, 92, [4830]);
    LoadBox2DFields(12, 4, 92, [4831]);
    LoadBox2DFields(3, 5, 35, [3624]);
    LoadBox2DFields(4, 6, 35, [3624]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6407, $60);
    LoadBox2DFields(5, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3361, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6408, $60);
    LoadBox2DFields(6, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3361, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3686, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3686, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    LoadBox2DFields(0, -1, 0, [3145, 4704]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4825, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    LoadBox2DFields(12, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3604, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset891;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4820, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset891:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset935;
    LoadBox2DFields(5, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6407, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3361, 1, False);
    LoadBox2DFields(6, -1, 0, [3689]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6408, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3361, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3684, 0, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3684, 0, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1838;

  Offset935:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[12]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4817, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset950;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1838;

  Offset950:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[5]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(14);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6548);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($13) then
      goto Offset976;
    LoadBox2DFields(6, 14, 35, []);

  Offset976:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3251, 0, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(15);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[15]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[16]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L + 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[14]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[14]);
    LoadBox2DFields(14, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1513;

  Offset1026:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[15]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L + 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(15);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(7809);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[16]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(PopNumber));
    PushNumber(Integer(IntBits(L - 1)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(16);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3249, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1069;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3674, 1, False);

  Offset1069:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6548);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($13) then
      goto Offset1087;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1513;

  Offset1087:
    LoadBox2DFields(2, 7, 117, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1322;

  Offset1099:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [3154]);
    LoadBox2DFields(9, -1, 0, [4859]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1118;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1328;

  Offset1118:
    LoadBox2DFields(7, -1, 0, [2767, 3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset1140;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1313;

  Offset1140:
    LoadBox2DFields(7, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3604, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset1168;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    LoadBox2DFields(7, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4820, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset1168:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if PopTruth then
      goto Offset1185;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DiscardBox2DValue;
    LoadBox2DFields(7, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4817, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushEquality($AB);

  Offset1185:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset1193;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1313;

  Offset1193:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    LoadBox2DFields(7, -1, 0, [2767]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4847, 1, False);
    LoadBox2DFields(7, -1, 0, [2767]);
    LoadBox2DFields(7, -1, 0, [2767, 3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(7, -1, 0, [4619]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(22);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(3144);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset1253;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1313;

  Offset1253:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($13) then
      goto Offset1283;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3686, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3674, 1, False);

  Offset1283:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[15]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[16]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[16])));
    StoreBox2DInt(16, Integer(IntBits(L + 1)));
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    LoadBox2DFields(22, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);

  Offset1313:
    LoadBox2DFields(7, 7, 117, [3908]);

  Offset1322:
    if TestBox2DLocal(7) then
      goto Offset1099;

  Offset1328:
    LoadBox2DFields(2, 21, 116, [3698]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1507;

  Offset1340:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [4857]);
    LoadBox2DFields(9, -1, 0, [4860]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1359;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1498;

  Offset1359:
    LoadBox2DFields(21, -1, 0, [4812, 3318]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1376;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1498;

  Offset1376:
    LoadBox2DFields(21, -1, 0, [4619]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(35, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(22);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(2752, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1399;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1498;

  Offset1399:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    LoadBox2DFields(21, -1, 0, [4812]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4848, 1, False);
    LoadBox2DFields(21, -1, 0, [4812]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3318, $61);
    LoadBox2DFields(22, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if not PopTruth then
      goto Offset1438;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1498;

  Offset1438:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6546);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($13) then
      goto Offset1468;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3686, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3674, 1, False);

  Offset1468:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[10]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[15]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[16]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A0);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(7809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[16])));
    StoreBox2DInt(16, Integer(IntBits(L + 1)));
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[22]);
    LoadBox2DFields(22, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);

  Offset1498:
    LoadBox2DFields(21, 21, 116, [3908]);

  Offset1507:
    if TestBox2DLocal(21) then
      goto Offset1340;

  Offset1513:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[16]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($17) then
      goto Offset1026;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(6409, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(95, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(17);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4811, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[13]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A1);
    LoadBox2DFields(1, -1, 0, [4806]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A2);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4806, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(1, a2Int);
    LoadBox2DFields(17, -1, 0, [4806]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyArithmetic($A3);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4807, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Module.ABC.Doubles[6]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4808, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    LoadBox2DFields(1, -1, 0, [4809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4809, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    LoadBox2DFields(1, -1, 0, [4810]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(4810, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[9]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[17]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4845, 1, False);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(18);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1721;

  Offset1602:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [4852]);
    LoadBox2DFields(18, 2, 35, [7809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    LoadBox2DFields(2, -1, 0, [3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3676, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($14) then
      goto Offset1645;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1719;

  Offset1645:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3299, 0, True);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(35, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6548);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($13) then
      goto Offset1663;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1719;

  Offset1663:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[2]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(3683, 0, False);
    LoadBox2DFields(2, 7, 117, [3152]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1713;

  Offset1680:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(7, -1, 0, [2767]);
    LoadBox2DFields(7, -1, 0, [2767, 3144]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    LoadBox2DFields(7, 7, 117, [3908]);

  Offset1713:
    if TestBox2DLocal(7) then
      goto Offset1680;

  Offset1719:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[18])));
    StoreBox2DInt(18, Integer(IntBits(L + 1)));

  Offset1721:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[18]);
    LoadBox2DFields(9, -1, 0, [4856]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($15) then
      goto Offset1602;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(18);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1778;

  Offset1740:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [4853]);
    LoadBox2DFields(18, -1, 0, [7809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(94, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(11);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(3144);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6701);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushLexicalProperty(94, $60);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    GetStackProperty(6540);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A9);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(Integer(not IntBits(PopNumber)), a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyBitwise($A8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3144, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[18])));
    StoreBox2DInt(18, Integer(IntBits(L + 1)));

  Offset1778:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[18]);
    LoadBox2DFields(9, -1, 0, [3154]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($15) then
      goto Offset1740;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Int);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(18);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset1819;

  Offset1797:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    LoadBox2DFields(9, -1, 0, [4854]);
    LoadBox2DFields(18, -1, 0, [7809]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    ApplyStackType(34, $80);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    DuplicateBox2DValue;
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    StoreLocal(8);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    PushNumber(0, a2Boolean);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    SetStackProperty(3318, $61);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    L := Integer(IntBits(CoerceNumber(Locals[18])));
    StoreBox2DInt(18, Integer(IntBits(L + 1)));

  Offset1819:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Push(Locals[18]);
    LoadBox2DFields(9, -1, 0, [4857]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    if TakeBranch($15) then
      goto Offset1797;
    LoadBox2DFields(0, -1, 0, [3145]);
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    CallBox2DProperty(4700, 0, False);

  Offset1838:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    goto Offset272;

  Offset1842:
    Dec(FWork);
    if FWork < 0 then
      RaiseBox2DWorkLimit;
    Exit;
  end;
