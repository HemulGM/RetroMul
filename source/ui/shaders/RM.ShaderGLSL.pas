unit RM.ShaderGLSL;

// A bounded frontend for single-pass GLSL image filters. Generate Pascal
// expressions, then let PasToSPIRV check types, scopes and definite assignment.
interface

uses
  RM.ShaderParameters;

function TranslatePixelGLSL(const Source: string; const Parameters: TArray<TShaderParameter> = nil): string;

implementation

uses
  System.SysUtils, System.Classes, System.RegularExpressions,
  System.Generics.Collections;

const
  MathLibrary = '''
    function GFract(A: Single2): Single2; overload;
    begin Result := A - FloorFloat(A); end;

    function GFract(A: Single): Single; overload;
    begin Result := A - FloorFloat(A); end;

    function GMod(A,B: Single): Single;
    begin Result := A - B * FloorFloat(A/B); end;

    function GStep(Edge,X: Single): Single;
    begin Result := if X < Edge then 0.0 else 1.0; end;

    function GSign(X: Single): Single;
    begin Result := if X < 0.0 then -1.0 else if X > 0.0 then 1.0 else 0.0; end;

    // Reduce to [-pi/2, pi/2] before the odd polynomial.
    function GSin(X: Single): Single;
    begin
      var T := (GFract(X * 0.15915494309 + 0.5) - 0.5) * 6.28318530718;
      T := GSign(T) * Min(Abs(T), 3.14159265359 - Abs(T));
      var Z := T*T;
      Result := T * (1.0 + Z * (-0.16666666667 + Z * (0.00833333333 +
        Z * (-0.0001984126984 + Z * (0.00000275573192 - Z * 0.000000025052108)))));
    end;

    function GCos(X: Single): Single;
    begin Result := GSin(X + 1.57079632679); end;

    function GPow(X,Y: Single): Single; overload;
    begin
      if Y = 0.0 then Exit(1.0);
      if X <= 0.0 then Exit(0.0);
      var L := Clamp(Log2(X)*Y, -126.0, 127.0);
      var E := Floor(L + 0.5);
      var T := (L - Single(E)) * 0.693147181;
      Result := Ldexp(1.0 + T * (1.0 + T * (0.5 + T * (0.166666667 +
        T * (0.041666667 + T * (0.008333333 + T * (0.001388889 + T * 0.0001984127)))))), E);
    end;

    function GPow(X,Y: Single3): Single3; overload;
    begin Result := Single3(GPow(X.X,Y.X),GPow(X.Y,Y.Y),GPow(X.Z,Y.Z)); end;

    function GSmoothstep(A,B,X: Single): Single; overload;
    begin
      var T := Clamp((X-A)/(B-A),0.0,1.0);
      Result := T*T*(3.0-2.0*T);
    end;

    function GSmoothstep(A,B,X: Single2): Single2; overload;
    begin
      var T := Clamp((X-A)/(B-A),0.0,1.0);
      Result := T*T*(3.0-2.0*T);
    end;

    function GMix(A,B,T: Single): Single; overload;
    begin Result := A + (B-A)*T; end;

    function GMix(A,B: Single2; T: Single): Single2; overload;
    begin Result := A + (B-A)*T; end;

    function GMix(A,B: Single3; T: Single): Single3; overload;
    begin Result := A + (B-A)*T; end;

    function GMix(A,B: Single4; T: Single): Single4; overload;
    begin Result := A + (B-A)*T; end;

    function GLength(A: Single2): Single; overload;
    begin Result := Sqrt(Dot(A,A)); end;

    function GLength(A: Single3): Single; overload;
    begin Result := Sqrt(Dot(A,A)); end;

    function GLength(A: Single4): Single; overload;
    begin Result := Sqrt(Dot(A,A)); end;

    function GNormalize(A: Single2): Single2; overload;
    begin Result := A / GLength(A); end;

    function GNormalize(A: Single3): Single3; overload;
    begin Result := A / GLength(A); end;
    ''';

type
  TGLSLReader = class
  private
    FTokens: TArray<string>;
    FAt, FDepth: Integer;
    FMain, FHasMain: Boolean;
    FSampler, FOutput: string;
    FNames, FParams, FDefines: TDictionary<string, string>;
    FBody: TStringBuilder;
    procedure Fail(const Msg: string);
    function Token: string;
    function Take: string;
    function Accept(const S: string): Boolean;
    procedure Expect(const S: string);
    function Identifier: string;
    function NameOf(const S: string): string;
    function Call(const S: string): string;
    function Atom: string;
    function Expr(Level: Integer = 0): string;
    procedure Statement;
    procedure Block;
    procedure Routine(const Kind, Name: string);
    procedure Global;
    procedure Tokenize(const Source: string);
  public
    constructor Create;
    destructor Destroy; override;
    function Translate(const Source: string): string;
  end;

constructor TGLSLReader.Create;
begin
  inherited;
  FNames := TDictionary<string, string>.Create;
  FParams := TDictionary<string, string>.Create;
  FDefines := TDictionary<string, string>.Create;
  FBody := TStringBuilder.Create;
  FOutput := 'gl_FragColor';
end;

destructor TGLSLReader.Destroy;
begin
  FBody.Free;
  FNames.Free;
  FParams.Free;
  FDefines.Free;
  inherited;
end;

procedure TGLSLReader.Fail(const Msg: string);
begin
  raise EConvertError.CreateFmt('GLSL token %d "%s": %s', [FAt + 1, Token, Msg]);
end;

function TGLSLReader.Token: string;
begin
  if FAt >= Length(FTokens) then
    Exit('');
  Result := FTokens[FAt];
end;

function TGLSLReader.Take: string;
begin
  Result := Token;
  if Result = '' then
    Fail('unexpected end of source');
  Inc(FAt);
end;

function TGLSLReader.Accept(const S: string): Boolean;
begin
  Result := Token = S;
  if Result then
    Inc(FAt);
end;

procedure TGLSLReader.Expect(const S: string);
begin
  if not Accept(S) then
    Fail('expected ' + S);
end;

function TGLSLReader.Identifier: string;
begin
  if (Token = '') or not CharInSet(Token[1], ['a'..'z', 'A'..'Z', '_']) then
    Fail('identifier expected');
  Result := Take;
end;

// Preserve GLSL's case sensitivity and keep user symbols out of the Pascal namespace.
function TGLSLReader.NameOf(const S: string): string;
begin
  if S = FOutput then
    Exit('FragColor');
  if not FNames.TryGetValue(S, Result) then
  begin
    Result := 'Id' + IntToStr(FNames.Count) + '_' + S;
    FNames.Add(S, Result);
  end;
end;

function PascalType(const S: string): string;
begin
  if S = 'float' then
    Exit('Single');
  if S = 'int' then
    Exit('Integer');
  if S = 'uint' then
    Exit('Cardinal');
  if S = 'bool' then
    Exit('Boolean');
  for var I := 2 to 4 do
  begin
    var N := IntToStr(I);
    if S = 'vec' + N then
      Exit('Single' + N);
    if S = 'ivec' + N then
      Exit('Integer' + N);
    if S = 'uvec' + N then
      Exit('Cardinal' + N);
  end;
  Result := '';
end;

function TGLSLReader.Call(const S: string): string;
begin
  var Func := PascalType(S);
  if (S = 'texture2D') or (S = 'texture') then
  begin
    if FSampler = '' then
      Fail('missing sampler2D uniform');
    Expect(FSampler);
    Expect(',');
    Func := 'SamplePixel';
  end
  else if (S = 'eq') or (S = 'neq') then
  begin
    var Left := Expr;
    Expect(',');
    var Right := Expr;
    Expect(')');
    if S = 'eq' then
      Exit('(' + Left + ' = ' + Right + ')');
    Exit('(' + Left + ' <> ' + Right + ')');
  end
  else if (S = 'floor') then
    Func := 'FloorFloat'
  else if (S = 'min') or (S = 'max') or (S = 'abs') or (S = 'clamp') or
    (S = 'dot') or (S = 'sqrt') or (S = 'log2') then
    Func := S
  else if (S = 'length') or (S = 'normalize') or (S = 'mix') or (S = 'step') or
    (S = 'pow') or (S = 'mod') or (S = 'sin') or (S = 'cos') or (S = 'sign') or
    (S = 'smoothstep') or (S = 'fract') then
    Func := 'G' + S
  else if Func = '' then
    Func := NameOf(S);
  Result := Func + '(';
  if not Accept(')') then
  begin
    Result := Result + Expr;
    while Accept(',') do
      Result := Result + ',' + Expr;
    Expect(')');
  end;
  Result := Result + ')';
end;

function TGLSLReader.Atom: string;
begin
  if Accept('(') then
  begin
    Result := '(' + Expr + ')';
    Expect(')');
  end
  else if Accept('-') then
    Result := '(-' + Expr(7) + ')'
  else if Accept('!') then
    Result := '(not ' + Expr(7) + ')'
  else if (Token <> '') and CharInSet(Token[1], ['0'..'9', '.']) then
  begin
    Result := Take;
    if Result.StartsWith('.') then
      Result := '0' + Result;
    if Result.EndsWith('.') then
      Result := Result + '0';
  end
  else
  begin
    var S := Identifier;
    if Accept('(') then
      Result := Call(S)
    else if (S = 'true') or (S = 'false') then
      Result := S
    else if not FDefines.TryGetValue(S, Result) then
      Result := NameOf(S);
  end;
  while Accept('.') do
    Result := Result + '.' + Identifier;
end;

function Precedence(const Op: string): Integer;
begin
  if Op = '||' then
    Exit(1);
  if Op = '&&' then
    Exit(2);
  if (Op = '==') or (Op = '!=') then
    Exit(3);
  if (Op = '<') or (Op = '>') or (Op = '<=') or (Op = '>=') then
    Exit(4);
  if (Op = '+') or (Op = '-') then
    Exit(5);
  if (Op = '*') or (Op = '/') then
    Exit(6);
  Result := 0;
end;

function TGLSLReader.Expr(Level: Integer): string;
begin
  Inc(FDepth);
  if FDepth > 64 then
    Fail('expression too deeply nested');
  Result := Atom;
  var Count := 0;
  while Precedence(Token) > Level do
  begin
    Inc(Count);
    if Count > 128 then
      Fail('expression too long');
    var Op := Take;
    var Right := Expr(Precedence(Op));
    if Op = '||' then
      Op := 'or'
    else if Op = '&&' then
      Op := 'and'
    else if Op = '==' then
      Op := '='
    else if Op = '!=' then
      Op := '<>';
    Result := '(' + Result + ' ' + Op + ' ' + Right + ')';
  end;
  if (Level = 0) and Accept('?') then
  begin
    var Yes := Expr(0);
    Expect(':');
    Result := '(if ' + Result + ' then ' + Yes + ' else ' + Expr(0) + ')';
  end;
  Dec(FDepth);
end;

procedure TGLSLReader.Block;
begin
  if Accept('{') then
  begin
    while not Accept('}') do
      Statement;
  end
  else
    Statement;
end;

procedure TGLSLReader.Statement;
begin
  Inc(FDepth);
  if FDepth > 64 then
    Fail('statement too deeply nested');
  if Accept('if') then
  begin
    Expect('(');
    FBody.AppendLine('if ' + Expr + ' then begin');
    Expect(')');
    Block;
    if Accept('else') then
    begin
      FBody.AppendLine('end else begin');
      Block;
    end;
    FBody.AppendLine('end;');
  end
  else if Accept('return') then
  begin
    if FMain then
      FBody.AppendLine('Exit(FragColor);')
    else
      FBody.AppendLine('Exit(' + Expr + ');');
    Expect(';');
  end
  else
  begin
    Accept('const');
    var Kind := PascalType(Token);
    if Kind <> '' then
    begin
      Take;
      repeat
        var Decl := 'var ' + NameOf(Identifier) + ': ' + Kind;
        if Accept('=') then
          Decl := Decl + ' := ' + Expr;
        FBody.AppendLine(Decl + ';');
      until not Accept(',');
    end
    else
    begin
      var Dest := NameOf(Identifier);
      if Accept('.') then
        Dest := Dest + '.' + Identifier;
      var Op := Take;
      if Op = '=' then
        FBody.AppendLine(Dest + ' := ' + Expr + ';')
      else if (Op = '+=') or (Op = '-=') or (Op = '*=') or (Op = '/=') then
        FBody.AppendLine(Dest + ' := ' + Dest + ' ' + Op[1] + ' (' + Expr + ');')
      else
        Fail('assignment expected');
    end;
    Expect(';');
  end;
  Dec(FDepth);
end;

procedure TGLSLReader.Routine(const Kind, Name: string);
begin
  FMain := (Kind = 'void') and (Name = 'main');
  if FMain then
  begin
    if FHasMain then
      Fail('duplicate main');
    FHasMain := True;
    Accept('void');
    FBody.AppendLine('function Shade(UVIn: Single2): Single4;');
    FBody.AppendLine('begin var FragColor: Single4;');
  end
  else
  begin
    var Params := '';
    if Token <> ')' then
      repeat
        Accept('const');
        Accept('in');
        var ParamType := PascalType(Identifier);
        if ParamType = '' then
          Fail('unsupported argument type');
        if Params <> '' then
          Params := Params + '; ';
        Params := Params + NameOf(Identifier) + ': ' + ParamType;
      until not Accept(',');
    FBody.AppendLine('function ' + NameOf(Name) + '(' + Params + '): ' + PascalType(Kind) + ';');
    FBody.AppendLine('begin');
  end;
  Expect(')');
  Expect('{');
  while not Accept('}') do
    Statement;
  if FMain then
    FBody.AppendLine('Result := FragColor;');
  FBody.AppendLine('end;');
end;

procedure TGLSLReader.Global;
begin
  if Accept('precision') then
  begin
    Identifier;
    Identifier;
    Expect(';');
    Exit;
  end;
  var Qualifier := '';
  if (Token = 'uniform') or (Token = 'varying') or (Token = 'in') or
    (Token = 'out') or (Token = 'const') then
    Qualifier := Take;
  if (Token = 'highp') or (Token = 'mediump') or (Token = 'lowp') then
    Take;
  var Kind := Identifier;
  var Name := Identifier;
  if (Qualifier = '') and Accept('(') then
  begin
    Routine(Kind, Name);
    Exit;
  end;
  if (Qualifier = 'uniform') and (Kind = 'sampler2D') and (FSampler = '') then
    FSampler := Name
  else if (Qualifier = 'uniform') and (Kind = 'vec2') and (Name = 'u_texelSize') then
    FDefines.Add(Name, 'TexelSize()')
  else if (Qualifier = 'uniform') and (Kind = 'float') then
  begin
    var Value: string;
    if not FParams.TryGetValue(Name, Value) then
      Value := '0.0';
    FDefines.Add(Name, Value);
  end
  else if ((Qualifier = 'varying') or (Qualifier = 'in')) and (Kind = 'vec2') then
    FDefines.Add(Name, 'PixelCoord()')
  else if (Qualifier = 'out') and (Kind = 'vec4') then
    FOutput := Name
  else if Qualifier = 'const' then
  begin
    Expect('=');
    FBody.AppendLine('function ' + NameOf(Name) + ': ' + PascalType(Kind) + ';');
    FBody.AppendLine('begin Result := ' + Expr + '; end;');
    FDefines.Add(Name, NameOf(Name) + '()');
  end
  else
    Fail('unsupported declaration ' + Name);
  Expect(';');
end;

procedure TGLSLReader.Tokenize(const Source: string);
const
  Number = '(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?';
begin
  if Length(Source) > 262144 then
    Fail('source too large');
  // The shipped filters also use pragma metadata in line comments.
  for var M in TRegEx.Matches(Source, '#pragma\s+parameter\s+(\w+)\s+"[^"]*"\s+([+-]?' + Number + ')') do
  begin
    var Value := M.Groups[2].Value;
    if Value.Length > 64 then
      Fail('parameter too long');
    if TRegEx.IsMatch(Value, '^[+-]?\d+$') then
      Value := Value + '.0';
    // Standalone exports and older declarations without a slider keep their defaults.
    FParams.TryAdd(M.Groups[1].Value, Value);
  end;
  var Clean := TRegEx.Replace(Source, '(?s)/\*.*?\*/|//[^\r\n]*', ' ');
  // Common GLES precision guard. Other conditionals need a real preprocessor.
  Clean := TRegEx.Replace(Clean, '#ifdef\s+GL_ES\s+(?:precision\s+\w+\s+\w+\s*;\s*)+#endif\b', ' ');
  var List := TList<string>.Create;
  try
    for var Match in TRegEx.Matches(Clean, '#[^\r\n]*|[A-Za-z_]\w*|' + Number + '|==|!=|<=|>=|&&|\|\||[+*/-]=|\S') do
    begin
      var S := Match.Value;
      if S.Length > 1024 then
        Fail('token too long');
      if S.StartsWith('#') then
      begin
        if S.StartsWith('#version ') or TRegEx.IsMatch(S, '^#pragma\s+parameter\s+') then
          Continue;
        if TRegEx.IsMatch(S, '^#define\s+(eq\(a,\s*b\)\s+\(a == b\)|neq\(a,\s*b\)\s+\(a != b\))\s*$') then
          Continue;
        var D := TRegEx.Match(S, '^#define\s+(\w+)\s+(-?' + Number + ')\s*$');
        if not D.Success then
          Fail('unsupported directive ' + S);
        FDefines.Add(D.Groups[1].Value, D.Groups[2].Value);
      end
      else
        List.Add(S);
      if List.Count > 16384 then
        Fail('too many tokens');
    end;
    FTokens := List.ToArray;
  finally
    List.Free;
  end;
end;

function TGLSLReader.Translate(const Source: string): string;
begin
  Tokenize(Source);
  while Token <> '' do
    Global;
  if not FHasMain then
    Fail('void main() expected');
  Result := MathLibrary + sLineBreak + FBody.ToString;
end;

function TranslatePixelGLSL(const Source: string; const Parameters: TArray<TShaderParameter>): string;
begin
  var Reader := TGLSLReader.Create;
  try
    for var I := 0 to High(Parameters) do
      Reader.FParams.Add(Parameters[I].Name, 'UserParams[' + IntToStr(I) + ']');
    Result := Reader.Translate(Source);
  finally
    Reader.Free;
  end;
end;

end.

