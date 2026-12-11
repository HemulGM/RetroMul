{$I GCWideArithmetic.pasm}

function InterpolatePlaneDepth(X, Y: Integer): Cardinal;
begin
  var Params := ReadPointParams();
  var Numerator := DepthAdd(Cardinal2(Params.OriginLow, Params.OriginHigh),
    DepthAdd(DepthScale(Cardinal2(Params.StepXLow, Params.StepXHigh), Cardinal(X)),
      DepthScale(Cardinal2(Params.StepYLow, Params.StepYHigh), Cardinal(Y))));
  Result := DepthQuotient(Numerator, Cardinal2(Params.DivisorLow, Params.DivisorHigh),
    BitsToSingle(Params.ReciprocalBits));
end;
