unit RM.ShaderCompute;

interface

uses
  RM.ShaderParameters;

// Standalone SPIR-V exports keep the two-buffer ABI and bake the defaults.
function TryLoadPixelCode(const FileName: string; out Code: TArray<Cardinal>): Boolean; overload;

function TryLoadPixelCode(const FileName: string; out Code: TArray<Cardinal>; out Parameters: TArray<TShaderParameter>): Boolean; overload;

implementation

uses
  System.SysUtils, System.RegularExpressions, System.IOUtils, System.JSON,
  RM.ShaderCompiler, RM.ShaderGLSL, RM.ShaderPixel;

// Check the presentation ABI before passing a module to the driver. This is
// reflection, not a SPIR-V verifier. Only load trusted, validated modules.
procedure CheckPixelLayout(const Words: TArray<Cardinal>; ParameterBuffer: Boolean);
type
  TInfo = record
    Instruction: Integer;
    Binding, DescriptorSet, ArrayStride: Cardinal;
    HasBinding, HasSet, BlockType, BufferBlock, ReadOnly: Boolean;
    Offsets: Cardinal;
  end;
var
  Info: TArray<TInfo>;
  I, Count: Integer;

  procedure Require(Value: Boolean; const Msg: string);
  begin
    if not Value then
      raise EBitmapShaderCompileError.Create('SPIR-V: ' + Msg);
  end;

  function ID(WordIndex: Integer): Integer;
  begin
    Require((WordIndex < Length(Words)) and (Words[WordIndex] > 0) and
      (Words[WordIndex] < Cardinal(Length(Info))), 'invalid ID');
    Result := Words[WordIndex];
  end;

  function TypeAt(Index, Opcode: Integer): Integer;
  begin
    Result := Info[Index].Instruction;
    Require((Result > 0) and (Words[Result] and $FFFF = Cardinal(Opcode)), 'unexpected type');
  end;

  procedure CheckBuffer(Index, Struct: Integer; Storage: Cardinal);
  begin
    Require(((Storage = 12) and Info[Struct].BlockType) or
      ((Storage = 2) and Info[Struct].BufferBlock), 'storage buffer expected');
    var Pos := TypeAt(Struct, 30); // OpTypeStruct
    Require((Words[Pos] shr 16 = 3) and (Info[Struct].Offsets = 1), 'buffer offset');
    var Arr := ID(Pos + 2);
    Pos := TypeAt(Arr, 29); // OpTypeRuntimeArray
    Require(Info[Arr].ArrayStride = 4, 'expected stride 4');
    if Info[Index].Binding = 2 then
    begin
      Pos := TypeAt(ID(Pos + 2), 22); // OpTypeFloat
      Require((Words[Pos + 2] = 32) and (Info[Struct].ReadOnly or Info[Index].ReadOnly),
        'expected readonly float parameters');
      Exit;
    end;
    Pos := TypeAt(ID(Pos + 2), 21); // OpTypeInt
    Require((Words[Pos + 2] = 32) and (Words[Pos + 3] = 0), 'expected uint[]');
    if Info[Index].Binding = 0 then
      Require(Info[Struct].ReadOnly or Info[Index].ReadOnly, 'input must be readonly')
    else
      Require(not (Info[Struct].ReadOnly or Info[Index].ReadOnly), 'output must be writable');
  end;

  procedure CheckPush(Struct: Integer);
  begin
    Require(Info[Struct].BlockType, 'push block expected');
    var Pos := TypeAt(Struct, 30);
    // PasToSPIRV wraps the parameter record in a block.
    if (Words[Pos] shr 16 = 3) and (Info[Struct].Offsets = 1) then
    begin
      Struct := ID(Pos + 2);
      Pos := TypeAt(Struct, 30);
    end;
    var N := Integer(Words[Pos] shr 16) - 2;
    Require((N >= 6) and (N <= 17) and (Info[Struct].Offsets = (Cardinal(1) shl N) - 1),
      'expected 6..17 packed parameters');
    for var Field := 0 to N - 1 do
    begin
      var T := TypeAt(ID(Pos + 2 + Field), 21 + Ord(Field >= 8));
      Require(Words[T + 2] = 32, 'expected 32-bit parameter');
    end;
  end;

begin
  Require((Length(Words) >= 5) and (Words[0] = $07230203) and
    (Words[1] >= $10000) and (Words[1] <= $10300) and (Words[4] = 0) and
    (Words[3] > 1) and (Words[3] <= 262144), 'invalid header or version');
  SetLength(Info, Words[3]);
  var InFunction := False;
  var Entry := 0;
  var Group := 0;
  var Bindings := 0;
  var Push := False;
  I := 5;
  while I < Length(Words) do
  begin
    Count := Words[I] shr 16;
    Require((Count > 0) and (Count <= Length(Words) - I), 'invalid instruction size');
    var Op := Words[I] and $FFFF;
    case Op of
      15: // OpEntryPoint GLCompute "main"
        begin
          Require((Count >= 5) and (Entry = 0) and (Words[I + 1] = 5) and
            (Words[I + 3] = $6E69616D) and (Words[I + 4] = 0), 'expected compute main');
          Entry := ID(I + 2);
        end;
      16: // OpExecutionMode LocalSize
        begin
          Require((Count = 6) and (Words[I + 2] = 17) and (Words[I + 3] = 8) and
            (Words[I + 4] = 8) and (Words[I + 5] = 1), 'expected LocalSize 8x8x1');
          Group := ID(I + 1);
        end;
      21, 22, 29, 30, 32, 54: // Scalar, array, struct, pointer and function definitions
        begin
          Require((Count >= 3) and ((Op <> 21) or (Count = 4)) and
            ((Op <> 32) or (Count = 4)), 'invalid type');
          if Op = 54 then
          begin
            Require((Count = 5) and not InFunction, 'invalid function');
            InFunction := True;
            Info[ID(I + 2)].Instruction := I;
          end
          else
            Info[ID(I + 1)].Instruction := I;
        end;
      56: // OpFunctionEnd
        begin
          Require((Count = 1) and InFunction, 'unexpected function end');
          InFunction := False;
        end;
      71: // OpDecorate
        begin
          Require(Count >= 3, 'invalid decoration');
          var Target := ID(I + 1);
          var Kind := Words[I + 2];
          if (Kind = 6) or (Kind = 33) or (Kind = 34) then
            Require(Count = 4, 'missing operand');
          case Kind of
            2:
              Info[Target].BlockType := True;
            3:
              Info[Target].BufferBlock := True;
            6:
              Info[Target].ArrayStride := Words[I + 3];
            24:
              Info[Target].ReadOnly := True;
            33:
              begin
                Info[Target].HasBinding := True;
                Info[Target].Binding := Words[I + 3];
              end;
            34:
              begin
                Info[Target].HasSet := True;
                Info[Target].DescriptorSet := Words[I + 3];
              end;
          end;
        end;
      72: // OpMemberDecorate NonWritable or Offset
        begin
          Require(Count >= 4, 'invalid member decoration');
          var Target := ID(I + 1);
          var Member := Words[I + 2];
          if (Words[I + 3] = 24) and (Member = 0) then
            Info[Target].ReadOnly := True;
          if (Words[I + 3] = 35) and (Count = 5) and (Member < 17) and (Words[I + 4] = Member * 4) then
            Info[Target].Offsets := Info[Target].Offsets or (Cardinal(1) shl Member);
        end;
      59: // OpVariable
        begin
          Require(Count >= 4, 'invalid variable');
          var Storage := Words[I + 3];
          var Index := ID(I + 2);
          var Ptr := TypeAt(ID(I + 1), 32);
          Require(Words[Ptr + 2] = Storage, 'invalid storage class');
          case Storage of
            2, 12:
              begin
                var B := Info[Index].Binding;
                Require(Info[Index].HasSet and (Info[Index].DescriptorSet = 0) and
                  Info[Index].HasBinding and (B <= Cardinal(1 + Ord(ParameterBuffer))) and (Bindings and (1 shl B) = 0),
                  'invalid descriptor binding');
                CheckBuffer(Index, ID(Ptr + 3), Storage);
                Bindings := Bindings or (1 shl B);
              end;
            9:
              begin
                Require(not Push, 'duplicate push block');
                CheckPush(ID(Ptr + 3));
                Push := True;
              end;
            1, 4, 6, 7:
              ; // input, workgroup, private, function
          else
            Require(False, 'unsupported storage class');
          end;
        end;
    end;
    Inc(I, Count);
  end;
  Require(not InFunction and (Entry <> 0) and (Entry = Group) and (Bindings = 3 + 4 * Ord(ParameterBuffer)) and Push, 'incomplete compute interface');
  TypeAt(Entry, 54);
end;

// PasToSPIRV marks arithmetic as precise. GLSL allows the driver to fuse
// multiply-adds by default. Keep the stricter semantics for Pascal and never
// rewrite a binary supplied by the user.
procedure AllowGLSLContraction(var Words: TArray<Cardinal>);
const
  OpDecorate = 71;
  NoContraction = 42;
begin
  var I := 5;
  var Dest := I;
  while I < Length(Words) do
  begin
    var Count := Integer(Words[I] shr 16);
    if (Count = 0) or (Count > Length(Words) - I) then
      raise EBitmapShaderCompileError.Create('Invalid generated SPIR-V');
    if not ((Count = 3) and (Words[I] and $FFFF = OpDecorate) and (Words[I + 2] = NoContraction)) then
    begin
      if I <> Dest then
        Move(Words[I], Words[Dest], Count * SizeOf(Cardinal));
      Inc(Dest, Count);
    end;
    Inc(I, Count);
  end;
  SetLength(Words, Dest);
end;

function LoadPixelCode(const FileName: string; out Code: TArray<Cardinal>; out Parameters: TArray<TShaderParameter>; DynamicParameters: Boolean): Boolean;
begin
  Parameters := nil;
  var Path := FileName;
  var Ext := ShaderExtension(Path);
  if Ext = '.json' then
  begin
    // A bundle can opt in explicitly. Keep native FMX variants (including
    // their platform selection) untouched if it has no Vulkan entry.
    var Root := TJSONObject.ParseJSONValue(ReadShaderText(Path));
    try
      var Variant: string;
      if not (Root is TJSONObject) or not TJSONObject(Root).TryGetValue<string>('vulkan', Variant) then
        Exit(False);
      Path := TPath.GetFullPath(TPath.Combine(ExtractFilePath(TPath.GetFullPath(Path)), Variant));
      Ext := ShaderExtension(Path);
      if not ((Ext = '.glsl') or (Ext = '.frag') or (Ext = '.spv') or (Ext = '.pas') or (Ext = '.pasm')) then
        raise EBitmapShaderCompileError.Create('Unsupported Vulkan shader in bundle');
    finally
      Root.Free;
    end;
  end;
  var GLSL := (Ext = '.glsl') or (Ext = '.frag');
  if Ext = '.spv' then
  begin
    var Bytes := ReadShaderBinary(Path);
    if (Length(Bytes) < 20) or (Length(Bytes) mod 4 <> 0) then
      raise EBitmapShaderCompileError.Create('Invalid SPIR-V size');
    SetLength(Code, Length(Bytes) div 4);
    Move(Bytes[0], Code[0], Length(Bytes));
  end
  else
  begin
    if not GLSL and (Ext <> '.pasm') and (Ext <> '.pas') then
      Exit(False);
    var Source := ReadShaderText(Path);
    if GLSL then
    begin
      // Legacy FMX shaders use a different input and texture-coordinate ABI.
      if (Path = FileName) and IsFMXGLSL(Source) then
        Exit(False);
      if Length(Source) > 262144 then
        raise EBitmapShaderCompileError.Create('GLSL source too large');
      if DynamicParameters then
        Parameters := ParseShaderParameters(Source);
      Source := TranslatePixelGLSL(Source, Parameters);
    end;
    if GLSL or not TRegEx.IsMatch(Source, '(?i)\bprocedure\s+Main\b') then
    begin
      var Prelude := PixelPrelude;
      if Length(Parameters) <> 0 then
        Prelude := PixelBuffers + #10 + PixelParameters + #10 + PixelHelpers;
      Source := Prelude + #10 + PixelCorrection + #10 + Source + #10 + PixelMain;
    end;
    // The compiler accepts only virtual relative names, never host paths or Android URIs.
    Code := CompilePixelSource(Source, 'CustomShader.pasm');
    if GLSL then
      AllowGLSLContraction(Code);
  end;
  CheckPixelLayout(Code, Length(Parameters) <> 0);
  Result := True;
end;

function TryLoadPixelCode(const FileName: string; out Code: TArray<Cardinal>): Boolean;
begin
  var Unused: TArray<TShaderParameter>;
  Result := LoadPixelCode(FileName, Code, Unused, False);
end;

function TryLoadPixelCode(const FileName: string; out Code: TArray<Cardinal>; out Parameters: TArray<TShaderParameter>): Boolean;
begin
  Result := LoadPixelCode(FileName, Code, Parameters, True);
end;

end.

