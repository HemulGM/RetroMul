unit RM.ShaderParameters;

interface

uses
  System.IniFiles;

type
  TShaderParameter = record
    Name, Caption: string;
    Initial, Minimum, Maximum, Step: Single;
    Digits: Integer;
    function ReadValue(Ini: TCustomIniFile; const Section: string): Single;
  end;

function ShaderParameterSection(const FileName: string): string;

function ParseShaderParameters(const Source: string): TArray<TShaderParameter>;

implementation

uses
  System.SysUtils, System.Math, System.Hash, System.IOUtils,
  System.RegularExpressions, System.Generics.Collections;

function ShaderParameterSection(const FileName: string): string;
begin
  var Identity := FileName;
  if not Identity.StartsWith('content://', True) then
  begin
    Identity := TPath.GetFullPath(Identity);
    {$IFDEF MSWINDOWS}
    Identity := Identity.ToLowerInvariant;
    {$ENDIF}
  end;
  // File identity survives edits. Equal base names in distinct directories
  // and different packages referencing the same source remain independent.
  Result := 'ShaderParameters.' + THashSHA2.GetHashString(Identity);
end;

function TShaderParameter.ReadValue(Ini: TCustomIniFile; const Section: string): Single;
begin
  Result := Initial;
  if Ini = nil then
    Exit;
  var V: Single;
  if TryStrToFloat(Ini.ReadString(Section, Name, ''), V, TFormatSettings.Invariant) and
    not IsNan(V) and not IsInfinite(V) then
    Result := EnsureRange(V, Minimum, Maximum);
end;

function ParseShaderParameters(const Source: string): TArray<TShaderParameter>;
const
  Number = '([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)';
  Directive = '(?m)^[ \t]*(?://[ \t]*)?#pragma[ \t]+parameter[ \t]+([a-zA-Z_]\w*)' +
    '[ \t]+"([^"\r\n]*)"[ \t]+' + Number + '[ \t]+' + Number + '[ \t]+' + Number +
    '(?:[ \t]+' + Number + ')?[ \t]*(?://[^\r\n]*)?\r?$';

  function ReadNumber(const S: string; out Value: Single): Boolean;
  begin
    Result := (Length(S) <= 64) and TryStrToFloat(S, Value, TFormatSettings.Invariant)
      and not IsNan(Value) and not IsInfinite(Value);
  end;

  function Digits(Value: Single): Integer;
  begin
    for var I := 0 to 8 do
      if Single(SimpleRoundTo(Double(Value), -I)) = Value then
        Exit(I);
    Result := 9;
  end;

begin
  var Items := TList<TShaderParameter>.Create;
  var Uniforms := TDictionary<string, Boolean>.Create;
  try
    var Text := TRegEx.Replace(Source, '(?s)/\*.*?\*/', ' ');
    for var U in TRegEx.Matches(TRegEx.Replace(Text, '//[^\r\n]*', ''), '\buniform\s+(?:(?:lowp|mediump|highp)\s+)?float\s+(\w+)\s*;') do
      Uniforms.AddOrSetValue(U.Groups[1].Value, True);
    for var Match in TRegEx.Matches(Text, Directive) do
    begin
      var P: TShaderParameter;
      P.Name := Match.Groups[1].Value;
      if not Uniforms.ContainsKey(P.Name) then
        Continue;
      P.Caption := Match.Groups[2].Value.Trim;
      if P.Caption = '' then
        P.Caption := P.Name;
      if not ReadNumber(Match.Groups[3].Value, P.Initial) or
        not ReadNumber(Match.Groups[4].Value, P.Minimum) or
        not ReadNumber(Match.Groups[5].Value, P.Maximum) or
        (P.Maximum <= P.Minimum) then
        Continue;
      if (Match.Groups.Count > 6) and Match.Groups[6].Success then
      begin
        if not ReadNumber(Match.Groups[6].Value, P.Step) or (P.Step <= 0) then
          Continue;
      end
      else
        P.Step := (Double(P.Maximum) - P.Minimum) / 100;
      if (P.Step <= 0) or ((Double(P.Maximum) - P.Minimum) / P.Step > MaxInt) then
        Continue;
      P.Initial := EnsureRange(P.Initial, P.Minimum, P.Maximum);
      P.Digits := Max(Max(Digits(P.Minimum), Digits(P.Maximum)), Max(Digits(P.Initial), Digits(P.Step)));
      Uniforms.Remove(P.Name);
      Items.Add(P);
    end;
    Result := Items.ToArray;
  finally
    Uniforms.Free;
    Items.Free;
  end;
end;

end.

