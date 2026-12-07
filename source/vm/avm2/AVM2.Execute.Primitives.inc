// Shared opcode bodies for the AVM2 dispatch loop and the compiled Box2D passes.
// Fast exits continue the dispatch loop or return to compiled code.

{$IFDEF AVM2_OP_PUSHLEXICALPROPERTY}
    if (N > 0) and (N < Length(Module.ABC.Multinames)) and
      (Op = $60) and (Module.ABC.Multinames[N].Kind = $1D) then
      Push(TAVM2Value.Ref(ResolveTypeClass(Module, N, 0)))
    else
    begin
      if (Op = $60) and (ScopeTop > 0) and (N > 0) and (N < Length(Module.StaticNames)) then
      begin
        OwnField := ReadCapturedField(N);
        if OwnField = nil then
          OwnField := FindOwnField(Scopes[ScopeTop - 1].Obj, N, Module.StaticNames[N]);
        if OwnField <> nil then
        begin
          Push(OwnField^);
          {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
        end;
      end;
      NamesToTry := PropertyNames(N, Name);
      Obj := Find(Module, N, Script, NamesToTry, Scratch.Scopes, Outer, ScopeTop, Op, FoundLexical);
      if Op = $60 then
      begin
        OwnField := FindStaticOwnField(Obj, N, NamesToTry, FoundLexical);
        if (OwnField <> nil) and ((OwnField.Obj = nil) or (OwnField.Obj.Kind <> a2Function)) then
        begin
          Push(OwnField^);
          if OwnField = FoundLexical then
            RememberCapturedField(N, Obj, OwnField);
        end
        else
          Push(ReadProperty(TAVM2Value.Ref(Obj), NamesToTry, False));
      end
      else
        Push(TAVM2Value.Ref(Obj));
    end;
{$ENDIF}

{$IFDEF AVM2_OP_SETSTACKPROPERTY}
    if (StackTop >= 2) and (N > 0) and (N < Length(Module.StaticNames)) then
    begin
      if Module.StaticNames[N] <> nil then
      begin
        OwnField := FindAVM2DeclaredField(Module, Stack[StackTop - 2].Obj, N, SlotWritable);
        if OwnField <> nil then
        begin
          Dec(StackTop, 2);
          Stack[StackTop].Obj.Props.StoreValue(OwnField^, Stack[StackTop + 1]);
          if Stack[StackTop + 1].Text <> '' then
            Stack[StackTop + 1].Text := '';
          // The receiver is a plain object and holds no managed text.
          {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
        end;
      end
      else if Module.ABC.Multinames[N].Kind = $1B then
      begin
        Obj := NativeIndexedReceiver(N, StackTop - 3, ElementIndex);
        if Obj <> nil then
        begin
          A := Pop;
          Dec(StackTop, 2);
          if Obj.VectorData <> nil then
            SetVectorIndex(Obj, ElementIndex, A)
          else
            SetArrayElement(Obj.ArrayData, ElementIndex, A);
          {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
        end;
      end;
    end;
    A := Pop;
    NamesToTry := PropertyNames(N, Name, Op = $61);
    if (Length(NamesToTry) = 0) and (DictionaryKey = nil) then
      raise EAVM2Error.Create('Empty AVM2 property namespace set');
    B := Pop;
    CheckNullReceiver(B, N, Name);
    if B.Kind <> a2Object then
      RejectPrimitiveWrite(B, NamesToTry, False)
    else if DictionaryKey <> nil then
      StoreDictionaryKey(B.Obj, DictionaryKey, A)
    else if not CanAccessOwn(B.Obj, NamesToTry) or (B.Obj.SlotTypes <> nil) or
      ((B.Obj.DeclaredSlots <> nil) and (B.Obj.DeclaredSlots.Types <> nil)) or
      not B.Obj.Props.TrySetHinted(NamesToTry[0], Module.PropertyHints[N], A) then
      SetProperty(B.Obj, NamesToTry, A);
{$ENDIF}

{$IFDEF AVM2_OP_GETSTACKPROPERTY}
    if (StackTop > 0) and (N > 0) and (N < Length(Module.StaticNames)) then
    begin
      if Module.StaticNames[N] <> nil then
      begin
        Obj := Stack[StackTop - 1].Obj;
        OwnField := FindAVM2DeclaredField(Module, Obj, N, SlotReadable);
        if OwnField = nil then
          OwnField := FindStaticOwnField(Obj, N, Module.StaticNames[N]);
        if (OwnField <> nil) and ((OwnField.Obj = nil) or (OwnField.Obj.Kind <> a2Function)) then
        begin
          CopyValue(OwnField^, Stack[StackTop - 1]);
          {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
        end;
      end
      else if Module.ABC.Multinames[N].Kind = $1B then
      begin
        Obj := NativeIndexedReceiver(N, StackTop - 2, ElementIndex);
        if (Obj <> nil) and TryReadNativeIndex(Obj, ElementIndex, A) then
        begin
          Dec(StackTop);
          CopyValue(A, Stack[StackTop - 1]);
          {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
        end;
      end;
    end;
    NamesToTry := PropertyNames(N, Name, True);
    if StackTop = 0 then
      raise EAVM2Error.Create('AVM2 operand stack underflow');
    I := StackTop - 1;
    CheckNullReceiver(Stack[I], N, Name);
    Obj := Stack[I].Obj;
    if DictionaryKey <> nil then
      Stack[I] := DictionaryValue(Obj, DictionaryKey)
    else
    begin
      OwnField := nil;
      if CanAccessOwn(Obj, NamesToTry) then
        OwnField := Obj.Props.FindHinted(NamesToTry[0], Module.PropertyHints[N]);
      if (OwnField <> nil) and ((OwnField.Obj = nil) or (OwnField.Obj.Kind <> a2Function)) then
        CopyValue(OwnField^, Stack[I])
      else
      begin
        A := Stack[I];
        Stack[I] := ReadProperty(A, NamesToTry, False);
      end;
    end;
{$ENDIF}

{$IFDEF AVM2_OP_APPLYSTACKTYPE}
    if (Op = $80) and CoerceResolvedClass(N) then
      {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
    A := Pop;
    TypeKind := ResolveType(Module, N, TargetClass, TypeName);
    if Op = $80 then
      Push(CoerceValue(A, TypeKind, TargetClass, TypeName))
    else if Op = $B2 then
      PushNumber(Ord(ValueHasType(A, TypeKind, TargetClass)), a2Boolean)
    else if ValueHasType(A, TypeKind, TargetClass) then
      Push(A)
    else
      Push(TAVM2Value.Ref(nil));
{$ENDIF}

{$IFDEF AVM2_OP_APPLYBITWISE}
    if (StackTop >= 2) and
      (Stack[StackTop - 2].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) and
      (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
    begin
      Dec(StackTop, 2);
      LeftBits := IntBits(Stack[StackTop].Number);
      RightBits := IntBits(Stack[StackTop + 1].Number);
    end
    else
    begin
      B := Pop;
      A := Pop;
      LeftBits := IntBits(CoerceNumber(A));
      RightBits := IntBits(CoerceNumber(B));
    end;
    case Op of
      $A5:
        LeftBits := LeftBits shl (RightBits and 31);
      $A6:
        begin
          N := Integer(RightBits and 31);
          Branch := LeftBits and $80000000 <> 0;
          LeftBits := LeftBits shr N;
          if Branch and (N <> 0) then
            LeftBits := LeftBits or (High(Cardinal) shl (32 - N));
        end;
      $A7:
        LeftBits := LeftBits shr (RightBits and 31);
      $A8:
        LeftBits := LeftBits and RightBits;
      $A9:
        LeftBits := LeftBits or RightBits;
      $AA:
        LeftBits := LeftBits xor RightBits;
    end;
    if Op = $A7 then
      PushNumber(LeftBits, a2UInt)
    else
      PushNumber(Integer(LeftBits), a2Int);
{$ENDIF}

{$IFDEF AVM2_OP_PUSHEQUALITY}
    if StackTop < 2 then
      raise EAVM2Error.Create('AVM2 operand stack underflow');
    Dec(StackTop, 2);
    Branch := ScriptEqual(Stack[StackTop], Stack[StackTop + 1], Op = $AC);
    Stack[StackTop].Text := '';
    Stack[StackTop + 1].Text := '';
    PushNumber(Ord(Branch), a2Boolean);
{$ENDIF}

{$IFDEF AVM2_OP_APPLYARITHMETIC}
    if (Op <= $A4) and (StackTop >= 2) and
      (Stack[StackTop - 2].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) and
      (Stack[StackTop - 1].Kind in [a2Boolean, a2Int, a2UInt, a2Number]) then
    begin
      Dec(StackTop);
      L := Stack[StackTop - 1].Number;
      R := Stack[StackTop].Number;
      case Op of
        $A0:
          L := L + R;
        $A1:
          L := L - R;
        $A2:
          L := L * R;
        $A3:
          L := L / R;
        $A4:
          L := FMod(L, R);
      end;
      Stack[StackTop - 1].Kind := a2Number;
      Stack[StackTop - 1].Number := L;
      {$IFDEF AVM2_PASS_PRIMITIVES}Exit{$ELSE}Continue{$ENDIF};
    end;
    B := Pop;
    A := Pop;
    if Op = $A0 then
    begin
      A := CoercePrimitive(A, False);
      B := CoercePrimitive(B, False);
    end;
    if (Op = $A0) and ((A.Kind = a2String) or (B.Kind = a2String)) then
    begin
      Name := AsText(A);
      B.Text := AsText(B);
      if Length(Name) > TextLimit - Length(B.Text) then
        raise EAVM2Error.Create('AVM2 string size limit');
      Push(TAVM2Value.Str(Name + B.Text));
    end
    else
    begin
      L := CoerceNumber(A);
      R := CoerceNumber(B);
      case Op of
        $A0:
          PushNumber(L + R);
        $A1:
          PushNumber(L - R);
        $A2:
          PushNumber(L * R);
        $A3:
          PushNumber(L / R);
        $A4:
          PushNumber(FMod(L, R));
        $C5:
          PushNumber(Integer(Cardinal(UInt64(IntBits(L)) + IntBits(R))), a2Int);
        $C6:
          PushNumber(Integer(Cardinal(UInt64(IntBits(L)) + UInt64($100000000) - IntBits(R))), a2Int);
        $C7:
          PushNumber(Integer(Cardinal(UInt64(IntBits(L)) * IntBits(R))), a2Int);
      end;
    end;
{$ENDIF}

{$IFDEF AVM2_OP_PUSHRELATION}
    B := Pop;
    A := Pop;
    Relation := CompareValues(A, B);
    case Op of
      $AD:
        Branch := Relation = arLess;
      $AE:
        Branch := Relation in [arLess, arEqual];
      $AF:
        Branch := Relation = arGreater;
    else // greater-or-equal ($B0)
      Branch := Relation in [arGreater, arEqual];
    end;
    PushNumber(Ord(Branch), a2Boolean);
{$ENDIF}

{$IFDEF AVM2_OP_TAKEBRANCH}
    Branch := True;
    if Op = $11 then
      Branch := Truth(Pop)
    else if Op = $12 then
      Branch := not Truth(Pop)
    else if Op <> $10 then
    begin
      // Direct reads are safe when the values have no strings to
      // release and comparison cannot invoke guest coercion.
      if (StackTop >= 2) and (Stack[StackTop - 2].Text = '') and
        (Stack[StackTop - 1].Text = '') and ((Op in [$13, $14, $19, $1A]) or
        ((Stack[StackTop - 2].Kind <> a2Object) and (Stack[StackTop - 1].Kind <> a2Object))) then
      begin
        Dec(StackTop, 2);
        LeftValue := @Stack[StackTop];
        RightValue := @Stack[StackTop + 1];
      end
      else
      begin
        B := Pop;
        A := Pop;
        LeftValue := @A;
        RightValue := @B;
      end;
      if Op in [$13, $14, $19, $1A] then
      begin
        Branch := ScriptEqual(LeftValue^, RightValue^, Op in [$19, $1A]);
        if Op in [$14, $1A] then
          Branch := not Branch;
      end
      else
      begin
        Relation := CompareValues(LeftValue^, RightValue^);
        case Op of
          $0C, $15:
            Branch := Relation = arLess;
          $0D, $16:
            Branch := Relation in [arLess, arEqual];
          $0E, $17:
            Branch := Relation = arGreater;
          $0F, $18:
            Branch := Relation in [arGreater, arEqual];
        end;
        if Op < $10 then
          Branch := not Branch;
      end;
    end;
{$ENDIF}
