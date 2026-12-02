type
  TBox2DVector = record
    X, Y, Z: PAVM2Value;
  end;

function Box2DObjectField(Module: TAVM2Module; Obj: TAVM2Object; Name: Integer): TAVM2Object; inline;
begin
  var Field := FindAVM2DeclaredField(Module, Obj, Name, SlotReadable);
  if (Field <> nil) and (Field.Kind = a2Object) and (Field.Obj <> nil) and (Field.Obj.Kind <> a2Function) then
    Result := Field.Obj
  else
    Result := nil;
end;

function Box2DVector(Module: TAVM2Module; Obj: TAVM2Object; Flags: Byte;
  Dimensions: Integer; out V: TBox2DVector): Boolean;
begin
  if (Obj = nil) or (Obj.Kind <> a2PlainObject) then
    Exit(False);
  V.X := FindAVM2DeclaredField(Module, Obj, 2320, Flags);
  V.Y := FindAVM2DeclaredField(Module, Obj, 2321, Flags);
  if (V.X = nil) or (V.Y = nil) or (V.X.Kind <> a2Number) or (V.Y.Kind <> a2Number) then
    Exit(False);
  V.Z := nil;
  if Dimensions = 3 then
  begin
    V.Z := FindAVM2DeclaredField(Module, Obj, 5022, Flags);
    if (V.Z = nil) or (V.Z.Kind <> a2Number) then
      Exit(False);
  end;
  Result := True;
end;

function Box2DNumber(const Value: TAVM2Value): Boolean; inline;
begin
  Result := Value.Kind in [a2Int, a2UInt, a2Number];
end;

function Box2DSumProducts(A, B, C, D: Double): Double; inline;
begin
  Result := A * B + C * D;
end;

function Box2DDeterminant(A, B, C, D: Double): Double; inline;
begin
  Result := A * B - C * D;
end;

function TAVM2Runtime.TryBox2DMethod(Module: TAVM2Module; MethodIndex: Integer;
  const Receiver: TAVM2Value; const Outer, Args: array of TAVM2Value; out Value: TAVM2Value): Boolean;
const
  FieldCol1 = 5019;
  FieldCol2 = 5020;
  FieldCol3 = 5021;
var
  Obj, Arg1, Arg2, Arg3, Column1, Column2, Column3, Vertices, Matrix, Transform, Sweep, Position, GlobalCenter, CenterOfMass: TAVM2Object;
  MethodField, Field, Angle: PAVM2Value;
  Left, Right, Output, A, B, C, Center, LocalCenter: TBox2DVector;
  X, Y, Z, DX, DY, DZ, Det, Best, Distance: Double;
  Count, Index, BestIndex, Work: Integer;
  Flag: Cardinal;

  function FindMathMember(MathClass: TAVM2Object; const Name: string; Id: TAVM2MathMethod): Boolean;
  begin
    var Member: TAVM2Value;
    Result := MathClass.Props.TryGetValue(Name, Member) and (Member.Obj <> nil) and
      (Member.Obj.Kind = a2Function) and (Member.Obj.Module = nil) and
      (Member.Obj.Index = MathMethodBase - Ord(Id));
  end;

  function NativeTrig(Instance: TAVM2Object; const Scope: array of TAVM2Value;
    Angle: Double; out Cosine, Sine: Double): Boolean;
  const
    MathName = #0 + 'Math';
  var
    MathValue: TAVM2Value;
  begin
    Result := False;
    // The own-property scan and definition lookup precede the builtin Math.
    if Instance.Props.ContainsKey(MathName) or FDefinitions.ContainsKey(MathName) then
      Exit;
    for var I := High(Scope) downto 0 do
      if (Scope[I].Obj <> nil) and Scope[I].Obj.Props.ContainsKey(MathName) then
        Exit;
    if not FNative.Props.TryGetValue(MathName, MathValue) or (MathValue.Obj = nil) or
      (MathValue.Obj.Accessors <> nil) or
      not FindMathMember(MathValue.Obj, #0 + 'cos', amCos) or
      not FindMathMember(MathValue.Obj, #0 + 'sin', amSin) then
      Exit;
    if IsNan(Angle) or IsInfinite(Angle) then
      Exit;
    Cosine := Cos(Angle);
    Sine := Sin(Angle);
    Result := True;
  end;

  function ExactMethod(Member: PAVM2Value; Expected: Integer): Boolean;
  begin
    Result := (Member <> nil) and (Member.Obj <> nil) and (Member.Obj.Kind = a2Function) and
      (Member.Obj.Module = Module) and (Member.Obj.Index = Expected) and
      (Member.Obj.BoundReceiver.Kind = a2Undefined);
  end;

  function LexicalOwn(NameIndex: Integer): PAVM2Value;
  begin
    Result := nil;
    var Keys := Module.StaticNames[NameIndex];
    if (Length(Keys) <> 1) or StartsStr('#24:', Keys[0]) then Exit;
    var Scope := Obj;
    for var I := Length(Outer) downto 0 do
    begin
      if I < Length(Outer) then
        Scope := Outer[I].Obj;
      if Scope = nil then Continue;
      Result := Scope.Props.FindHinted(Keys[0], Module.PropertyHints[NameIndex]);
      if Result = nil then Continue;
      if not (Scope.Kind in [a2Class, a2Script]) or (Scope.Accessors <> nil) then
        Result := nil;
      Exit;
    end;
  end;

  function MapColumns(Owner: TAVM2Object; Flags: Byte; Dimensions: Integer): Boolean;
  begin
    Column1 := Box2DObjectField(Module, Owner, FieldCol1);
    Column2 := Box2DObjectField(Module, Owner, FieldCol2);
    Result := (Column1 <> nil) and (Column2 <> nil) and
      Box2DVector(Module, Column1, Flags, Dimensions, A) and Box2DVector(Module, Column2, Flags, Dimensions, B);
    if Result and (Dimensions = 3) then
    begin
      Column3 := Box2DObjectField(Module, Owner, FieldCol3);
      Result := (Column3 <> nil) and Box2DVector(Module, Column3, Flags, 3, C);
    end;
  end;

begin
  Result := False;
  if (Receiver.Kind <> a2Object) or (Receiver.Obj = nil) then
    Exit;
  Obj := Receiver.Obj;
  if Module.Box2DMethods[MethodIndex] <> High(Word) then
  begin
    if FWork < 5 then Exit;
    Field := FindAVM2DeclaredField(Module, Obj, Module.Box2DMethods[MethodIndex], SlotReadable);
    if (Field = nil) or ((Field.Obj <> nil) and (Field.Obj.Kind = a2Function)) then
      Exit;
    CopyValue(Field^, Value);
    Dec(FWork, 5);
    Exit(True);
  end;
  Arg1 := nil;
  Arg2 := nil;
  Arg3 := nil;
  if Length(Args) > 0 then Arg1 := Args[0].Obj;
  if Length(Args) > 1 then Arg2 := Args[1].Obj;
  if Length(Args) > 2 then Arg3 := Args[2].Obj;
  Value := Default(TAVM2Value);
  case MethodIndex of
    5950, 7635: // b2Vec2.Set, b2Vec3.Set
      begin
        Count := 2 + Ord(MethodIndex = 7635);
        Work := 9 + 3 * Ord(Count = 3);
        if (FWork < Work) or (Length(Args) <> Count) or
          not Box2DVector(Module, Obj, SlotWritable, Count, Output) then
          Exit;
        for Index := 0 to Count - 1 do
          if Args[Index].Kind <> a2Number then
            Exit;
        Output.X.Number := Args[0].Number;
        Output.Y.Number := Args[1].Number;
        if Count = 3 then Output.Z.Number := Args[2].Number;
      end;
    5951, 7636: // b2Vec2.SetV, b2Vec3.SetV
      begin
        Count := 2 + Ord(MethodIndex = 7636);
        Work := 11 + 4 * Ord(Count = 3);
        if (FWork < Work) or (Length(Args) <> 1) or
          not Box2DVector(Module, Obj, SlotWritable, Count, Output) or
          not Box2DVector(Module, Arg1, SlotReadable, Count, Left) then
          Exit;
        Output.X.Number := Left.X.Number;
        Output.Y.Number := Left.Y.Number;
        if Count = 3 then Output.Z.Number := Left.Z.Number;
      end;
    5953, 5955: // b2Vec2.NegativeSelf, b2Vec2.Add
      begin
        Work := 13 + 4 * Ord(MethodIndex = 5955);
        if (FWork < Work) or not Box2DVector(Module, Obj, SlotWritable, 2, Output) then
          Exit;
        if MethodIndex = 5953 then
        begin
          Output.X.Number := -Output.X.Number;
          Output.Y.Number := -Output.Y.Number;
        end
        else
        begin
          if (Length(Args) <> 1) or not Box2DVector(Module, Arg1, SlotReadable, 2, Right) then
            Exit;
          Output.X.Number := Output.X.Number + Right.X.Number;
          Output.Y.Number := Output.Y.Number + Right.Y.Number;
        end;
      end;
    5966: // b2Vec2.LengthSquared
      begin
        Work := 14;
        if (FWork < Work) or not Box2DVector(Module, Obj, SlotReadable, 2, Left) then
          Exit;
        Value := TAVM2Value.Num(Box2DSumProducts(Left.X.Number, Left.X.Number, Left.Y.Number, Left.Y.Number));
      end;
    6223, 6227, 7412, 7415, 7417: // body and contact flags
      begin
        Work := 9;
        if FWork < Work then Exit;
        case MethodIndex of
          6223: Index := 6541;
          6227: Index := 6545;
          7412: Index := 6702;
          7415: Index := 6699;
        else
          Index := 6703;
        end;
        Field := FindAVM2DeclaredField(Module, Obj, 3144, SlotReadable);
        MethodField := LexicalOwn(Index);
        if (Field = nil) or not Box2DNumber(Field^) or (MethodField = nil) or
          not Box2DNumber(MethodField^) then
          Exit;
        Flag := IntBits(MethodField.Number);
        Value := TAVM2Value.Num(Ord(Integer(IntBits(Field.Number) and Flag) = MethodField.Number), a2Boolean);
      end;
    6239: // b2Body.SynchronizeTransform, including its Mat22.Set call
      begin
        Work := 96;
        if FWork < Work then Exit;
        Transform := Box2DObjectField(Module, Obj, 3688);
        Sweep := Box2DObjectField(Module, Obj, 3689);
        Matrix := Box2DObjectField(Module, Transform, 2708);
        Position := Box2DObjectField(Module, Transform, 4503);
        GlobalCenter := Box2DObjectField(Module, Sweep, 4838);
        CenterOfMass := Box2DObjectField(Module, Sweep, 4836);
        Angle := FindAVM2DeclaredField(Module, Sweep, 4840, SlotReadable);
        MethodField := FindAVM2DeclaredField(Module, Matrix, 3361, SlotMethod);
        if (Angle = nil) or not Box2DNumber(Angle^) or (MethodField = nil) or
          not ExactMethod(MethodField, 7648) or
          not MapColumns(Matrix, SlotWritable, 2) or (Column1 = Column2) or
          not Box2DVector(Module, Position, SlotWritable, 2, Output) or
          not Box2DVector(Module, GlobalCenter, SlotReadable, 2, Center) or
          not Box2DVector(Module, CenterOfMass, SlotReadable, 2, LocalCenter) or
          (Position = Column1) or (Position = Column2) or (Position = CenterOfMass) or
          (GlobalCenter = Column1) or (GlobalCenter = Column2) or
          (CenterOfMass = Column1) or (CenterOfMass = Column2) or
          not NativeTrig(Matrix, MethodField.Obj.Scope, Angle.Number, X, Y) then
          Exit;
        DX := Center.X.Number - Box2DSumProducts(X, LocalCenter.X.Number, -Y, LocalCenter.Y.Number);
        DY := Center.Y.Number - Box2DSumProducts(Y, LocalCenter.X.Number, X, LocalCenter.Y.Number);
        A.X.Number := X;
        B.X.Number := -Y;
        A.Y.Number := Y;
        B.Y.Number := X;
        Output.X.Number := DX;
        Output.Y.Number := DY;
      end;
    7296: // b2Math.Dot
      begin
        Work := 14;
        if (FWork < Work) or (Length(Args) <> 2) or
          not Box2DVector(Module, Arg1, SlotReadable, 2, Left) or
          not Box2DVector(Module, Arg2, SlotReadable, 2, Right) then
          Exit;
        Value := TAVM2Value.Num(Box2DSumProducts(Left.X.Number, Right.X.Number, Left.Y.Number, Right.Y.Number));
      end;
    7300: // b2Math.MulMV with a caller-provided result
      begin
        Work := 44;
        if (FWork < Work) or (Length(Args) <> 3) or
          not MapColumns(Arg1, SlotReadable, 2) or
          not Box2DVector(Module, Arg2, SlotReadable, 2, Right) or
          not Box2DVector(Module, Arg3, SlotWritable, 2, Output) then
          Exit;
        X := Right.X.Number;
        Y := Right.Y.Number;
        Output.X.Number := Box2DSumProducts(A.X.Number, X, B.X.Number, Y);
        Output.Y.Number := Box2DSumProducts(A.Y.Number, X, B.Y.Number, Y);
        Value := Args[2];
      end;
    7305: // b2Math.SubtractVV with a caller-provided result
      begin
        Work := 20;
        if (FWork < Work) or (Length(Args) <> 3) or
          not Box2DVector(Module, Arg1, SlotReadable, 2, Left) or
          not Box2DVector(Module, Arg2, SlotReadable, 2, Right) or
          not Box2DVector(Module, Arg3, SlotWritable, 2, Output) then
          Exit;
        Output.X.Number := Left.X.Number - Right.X.Number;
        Output.Y.Number := Left.Y.Number - Right.Y.Number;
        Value := Args[2];
      end;
    7312, 7317, 7319: // b2Math.Abs, Max and Clamp
      begin
        Count := 1;
        if MethodIndex = 7317 then Count := 2;
        if MethodIndex = 7319 then Count := 3;
        if Length(Args) <> Count then Exit;
        for Index := 0 to Count - 1 do
          if not Box2DNumber(Args[Index]) or IsNan(Args[Index].Number) then
            Exit;
        X := Args[0].Number;
        Work := 10;
        case MethodIndex of
          7312:
            if X <= 0 then X := -X;
          7317:
            if X <= Args[1].Number then
            begin
              X := Args[1].Number;
              Work := 9;
            end;
          7319:
            if X < Args[1].Number then
              X := Args[1].Number
            else if X > Args[2].Number then
            begin
              X := Args[2].Number;
              Work := 14;
            end
            else
              Work := 13;
        end;
        if FWork < Work then Exit;
        Value := TAVM2Value.Num(X);
      end;
    7629, 7657: // Mat33.Solve22 and Mat22.Solve
      begin
        Work := 63 + 4 * Ord(MethodIndex = 7629);
        if (FWork < Work) or (Length(Args) <> 3) or not Box2DNumber(Args[1]) or
          not Box2DNumber(Args[2]) or not MapColumns(Obj, SlotReadable, 2) or
          not Box2DVector(Module, Arg1, SlotWritable, 2, Output) then
          Exit;
        Det := Box2DDeterminant(A.X.Number, B.Y.Number, B.X.Number, A.Y.Number);
        if IsNan(Det) then Exit;
        if Det <> 0 then
          Det := 1 / Det
        else
          Dec(Work, 5);
        DX := Args[1].Number;
        DY := Args[2].Number;
        X := Det * Box2DDeterminant(B.Y.Number, DX, B.X.Number, DY);
        Y := Det * Box2DDeterminant(A.X.Number, DY, A.Y.Number, DX);
        Output.X.Number := X;
        Output.Y.Number := Y;
        Value := Args[0];
      end;
    7630: // Mat33.Solve33
      begin
        Work := 187;
        if (FWork < Work) or (Length(Args) <> 4) or not Box2DNumber(Args[1]) or
          not Box2DNumber(Args[2]) or not Box2DNumber(Args[3]) or
          not MapColumns(Obj, SlotReadable, 3) or not Box2DVector(Module, Arg1, SlotWritable, 3, Output) then
          Exit;
        DX := Args[1].Number;
        DY := Args[2].Number;
        DZ := Args[3].Number;
        Det := (A.X.Number * Box2DDeterminant(B.Y.Number, C.Z.Number, B.Z.Number, C.Y.Number) +
          A.Y.Number * Box2DDeterminant(B.Z.Number, C.X.Number, B.X.Number, C.Z.Number)) +
          A.Z.Number * Box2DDeterminant(B.X.Number, C.Y.Number, B.Y.Number, C.X.Number);
        if IsNan(Det) then Exit;
        if Det <> 0 then
          Det := 1 / Det
        else
          Dec(Work, 5);
        X := Det * ((DX * Box2DDeterminant(B.Y.Number, C.Z.Number, B.Z.Number, C.Y.Number) +
          DY * Box2DDeterminant(B.Z.Number, C.X.Number, B.X.Number, C.Z.Number)) +
          DZ * Box2DDeterminant(B.X.Number, C.Y.Number, B.Y.Number, C.X.Number));
        Y := Det * ((A.X.Number * Box2DDeterminant(DY, C.Z.Number, DZ, C.Y.Number) +
          A.Y.Number * Box2DDeterminant(DZ, C.X.Number, DX, C.Z.Number)) +
          A.Z.Number * Box2DDeterminant(DX, C.Y.Number, DY, C.X.Number));
        Z := Det * ((A.X.Number * Box2DDeterminant(B.Y.Number, DZ, B.Z.Number, DY) +
          A.Y.Number * Box2DDeterminant(B.Z.Number, DX, B.X.Number, DZ)) +
          A.Z.Number * Box2DDeterminant(B.X.Number, DY, B.Y.Number, DX));
        Output.X.Number := X;
        Output.Y.Number := Y;
        Output.Z.Number := Z;
        Value := Args[0];
      end;
    7648: // Mat22.Set
      begin
        Work := 32;
        if (FWork < Work) or (Length(Args) <> 1) or not Box2DNumber(Args[0]) or
          not MapColumns(Obj, SlotWritable, 2) or (Column1 = Column2) or
          not NativeTrig(Obj, Outer, Args[0].Number, X, Y) then
          Exit;
        A.X.Number := X;
        B.X.Number := -Y;
        A.Y.Number := Y;
        B.Y.Number := X;
      end;
    7651: // Mat22.SetM, including both calls to Vec2.SetV
      begin
        Work := 35;
        if (FWork < Work) or (Length(Args) <> 1) or not MapColumns(Obj, SlotWritable, 2) or
          not ExactMethod(FindAVM2DeclaredField(Module, Column1, 3362, SlotMethod), 5951) or
          not ExactMethod(FindAVM2DeclaredField(Module, Column2, 3362, SlotMethod), 5951) or
          not Box2DVector(Module, Box2DObjectField(Module, Arg1, FieldCol1), SlotReadable, 2, Left) or
          not Box2DVector(Module, Box2DObjectField(Module, Arg1, FieldCol2), SlotReadable, 2, Right) then
          Exit;
        A.X.Number := Left.X.Number;
        A.Y.Number := Left.Y.Number;
        B.X.Number := Right.X.Number;
        B.Y.Number := Right.Y.Number;
      end;
    8189, 8190: // b2DistanceProxy.GetSupport and GetSupportVertex
      begin
        if (Length(Args) <> 1) or not Box2DVector(Module, Arg1, SlotReadable, 2, Right) then
          Exit;
        Field := FindAVM2DeclaredField(Module, Obj, 5490, SlotReadable);
        if (Field = nil) or not Box2DNumber(Field^) or
          not ((Field.Number >= 1) and (Field.Number <= 128)) then
          Exit;
        Count := Trunc(Field.Number);
        if Field.Number <> Count then Exit;
        Vertices := Box2DObjectField(Module, Obj, 5489);
        if (Vertices = nil) or (Vertices.VectorData = nil) or (Vertices.ClassObject = nil) or
          not Vertices.ClassObject.IsVectorType or (Vertices.Accessors <> nil) or
          (Vertices.DisplayKind <> adNone) or (Vertices.DisplayData <> nil) or
          (Vertices.TimelineBindings <> nil) or (Vertices.DeclaredSlots <> nil) or
          Vertices.Props.FMayHaveNumericNames or (Count > Vertices.VectorData.Count) or
          (Module.PublicIndexSets[Module.ABC.Multinames[8700].NamespaceSet] <> 2) then
          Exit;
        X := Right.X.Number;
        Y := Right.Y.Number;
        BestIndex := 0;
        Best := NaN;
        Work := 34 + 3 * Ord(MethodIndex = 8190);
        for Index := 0 to Count - 1 do
        begin
          if (Vertices.VectorData.List[Index].Kind <> a2Object) or
            not Box2DVector(Module, Vertices.VectorData.List[Index].Obj, SlotReadable, 2, Left) then
            Exit;
          Distance := Box2DSumProducts(Left.X.Number, X, Left.Y.Number, Y);
          if Index = 0 then
            Best := Distance
          else
          begin
            Inc(Work, 28);
            if not IsNan(Distance) and not IsNan(Best) and (Distance > Best) then
            begin
              Inc(Work, 6);
              Best := Distance;
              BestIndex := Index;
            end;
          end;
        end;
        if FWork < Work then Exit;
        if MethodIndex = 8190 then
          Value := Vertices.VectorData.List[BestIndex]
        else
          Value := TAVM2Value.Num(BestIndex, a2Int);
      end;
  else
    Exit;
  end;
  Dec(FWork, Work);
  Result := True;
end;
