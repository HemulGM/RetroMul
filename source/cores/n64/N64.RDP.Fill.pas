unit N64.RDP.Fill;

interface

type
  TRDPFillSpan = record
    Address, Bytes, Offset: Cardinal;
  end;

  TRDPFillParams = record
    Rows, Fill, BPP: Cardinal;
  end;

const
  // Each invocation writes four halfwords and their four hidden values.
  // The RDP selects alternating halves of FILL_COLOR by physical address
  // for 16-bit spans. In 32-bit mode each pixel always starts with R.
  RDPFillShader = '''
    var
      [Binding(0, 0), WriteOnly] Output: array of Cardinal;
      [Binding(0, 1), ReadOnly] Spans: array of Cardinal;
      [PushConstant] P: record
        Rows, Fill, BPP: Cardinal;
      end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := GlobalInvocationID.X;
      var Y := GlobalInvocationID.Y;
      if Y >= P.Rows then Exit;
      var Bytes := Spans[Y * 3 + 1];
      if X * 8 >= Bytes then Exit;
      var V := P.Fill;
      if (P.BPP = 2) and ((Spans[Y * 3] and 2) <> 0) then
        V := (V shr 16) or (V shl 16);
      var RGBA := (V shr 24) or ((V shr 8) and $FF00) or ((V shl 8) and $FF0000) or (V shl 24);
      var Offset := Spans[Y * 3 + 2];
      Output[Offset + X * 2] := RGBA;
      Output[Offset + X * 2 + 1] := RGBA;
      var Hidden := (((V shr 16) and 1) * 3) or ((V and 1) * 768);
      Output[Offset + ((Bytes + 7) shr 3) * 2 + X] := Hidden or (Hidden shl 16);
    end;
    ''';

implementation

end.
