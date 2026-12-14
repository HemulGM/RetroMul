unit RM.ShaderCompiler;

interface

uses
  System.SysUtils, FMX.Types3D;

type
  EBitmapShaderCompileError = class(Exception);

// HLSL main(SV_Position): SV_Target, shader model 4.0. Includes are disabled.
function CompileBitmapShaderFile(const FileName: string): TBytes;

// Native text (.glsl/.frag/.metal/.sksl), Windows HLSL, or a .shader.json bundle.
function LoadBitmapShaderSources(const FileName: string): TArray<TContextShaderSource>;

function IsFMXGLSL(const Source: string): Boolean;

function ShaderExtension(const FileName: string): string;

function ReadShaderText(const FileName: string): string;

function ReadShaderBinary(const FileName: string): TBytes;

implementation

uses
  System.Classes, System.IOUtils, System.JSON, System.RegularExpressions,
  RM.BitmapShaderSources
  {$IFDEF ANDROID}, Core.Storage.Android{$ENDIF}
  {$IFDEF MSWINDOWS}, Winapi.Windows, Winapi.D3DCommon, Winapi.D3DCompiler
  {$ENDIF};

{$IFDEF MSWINDOWS}
function CompileBitmapShaderFile(const FileName: string): TBytes;
var
  Source: TBytes;
  Name: UTF8String;
  Code, Errors: ID3DBlob;
  HR: HRESULT;
  Message: string;
begin
  Source := TEncoding.UTF8.GetBytes(TFile.ReadAllText(FileName, TEncoding.UTF8));
  if Length(Source) = 0 then
    raise EBitmapShaderCompileError.Create('The shader file is empty.');
  Name := UTF8String(FileName);
  HR := D3DCompile(@Source[0], Length(Source), PAnsiChar(Name), nil, nil, 'main', 'ps_4_0',
    D3DCOMPILE_ENABLE_STRICTNESS or D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, Code, Errors);
  if Failed(HR) then
  begin
    Message := Format('D3DCompile failed: %.8x', [Cardinal(HR)]);
    if Errors <> nil then
    begin
      SetLength(Result, Errors.GetBufferSize);
      Move(Errors.GetBufferPointer^, Result[0], Length(Result));
      Message := TEncoding.UTF8.GetString(Result).Trim([#0, #10, #13, ' ']);
    end;
    raise EBitmapShaderCompileError.Create(Message);
  end;
  SetLength(Result, Code.GetBufferSize);
  Move(Code.GetBufferPointer^, Result[0], Length(Result));
end;
{$ELSE}

function CompileBitmapShaderFile(const FileName: string): TBytes;
begin
  raise EBitmapShaderCompileError.Create('HLSL compilation requires Windows. Use GLSL, Metal, SkSL or a .shader.json bundle.');
end;
{$ENDIF}

function ShaderExtension(const FileName: string): string;
begin
  {$IFDEF ANDROID}
  if FileName.StartsWith('content://', True) then
    Result := LowerCase(TPath.GetExtension(TAndroidStorage.Describe(FileName).Name))
  else
  {$ENDIF}
    Result := LowerCase(TPath.GetExtension(FileName));
end;

function ReadShaderBinary(const FileName: string): TBytes;
var
  Stream: TStream;
begin
  {$IFDEF ANDROID}
  if FileName.StartsWith('content://', True) then
    Stream := TAndroidStorage.OpenUri(FileName)
  else
  {$ENDIF}
    Stream := TFile.OpenRead(FileName);
  try
    var Buffer := TMemoryStream.Create;
    try
      var Chunk: array[0..8191] of Byte;
      repeat
        var Count := Stream.Read(Chunk, SizeOf(Chunk));
        if Count = 0 then
          Break;
        if Buffer.Size + Count > 4 * 1024 * 1024 then
          raise EBitmapShaderCompileError.Create('Shader exceeds 4 MiB');
        Buffer.WriteBuffer(Chunk, Count);
      until False;
      SetLength(Result, Buffer.Size);
      if Buffer.Size <> 0 then
        Move(Buffer.Memory^, Result[0], Buffer.Size);
    finally
      Buffer.Free;
    end;
  finally
    Stream.Free;
  end;
end;

function ReadShaderText(const FileName: string): string;
begin
  var Bytes := ReadShaderBinary(FileName);
  var Offset := 0;
  if (Length(Bytes) >= 3) and (Bytes[0] = $EF) and (Bytes[1] = $BB) and (Bytes[2] = $BF) then
    Offset := 3;
  Result := TEncoding.UTF8.GetString(Bytes, Offset, Length(Bytes) - Offset);
end;

const
  GLSLSampler = '\buniform\s+(?:(?:lowp|mediump|highp)\s+)?sampler2D\b';

function IsFMXGLSL(const Source: string): Boolean;
begin
  Result := TRegEx.IsMatch(Source, GLSLSampler + '\s+_(Input|Target)\s*;');
end;

function LoadBitmapShaderSources(const FileName: string): TArray<TContextShaderSource>;
var
  Extension, Text, Path: string;
  Root: TJSONValue;
  Pair: TJSONPair;
  Arch: TContextShaderArch;

  procedure AddSource(AArch: TContextShaderArch; const SourcePath: string);
  var
    Bytes: TBytes;
  begin
    if AArch = TContextShaderArch.DX10 then
      Bytes := CompileBitmapShaderFile(SourcePath)
    else
    begin
      var Source := ReadShaderText(SourcePath);
      // A portable GLSL filter can compile in OpenGL yet use inputs FMX never binds.
      if (AArch = TContextShaderArch.GLSL) and (Extension <> '.json') and
        not IsFMXGLSL(Source) and TRegEx.IsMatch(Source, GLSLSampler) then
        raise EBitmapShaderCompileError.Create('FMX GLSL requires the _Input sampler.');
      Bytes := TEncoding.UTF8.GetBytes(Source);
      if Length(Bytes) = 0 then
        raise EBitmapShaderCompileError.Create('The shader file is empty: ' + SourcePath);
    end;
    Result := Result + [BitmapShaderSource(AArch, Bytes)];
  end;

begin
  Result := nil;
  Extension := ShaderExtension(FileName);
  if Extension = '.json' then
  begin
    Text := ReadShaderText(FileName);
    Root := TJSONObject.ParseJSONValue(Text);
    try
      if not (Root is TJSONObject) then
        raise EBitmapShaderCompileError.Create('Shader bundle must contain hlsl, glsl, metal and/or sksl paths.');
      for Pair in TJSONObject(Root) do
      begin
        if not (Pair.JsonValue is TJSONString) then
          raise EBitmapShaderCompileError.Create('Shader bundle paths must be strings.');
        if SameText(Pair.JsonString.Value, 'vulkan') then
          Continue;
        if SameText(Pair.JsonString.Value, 'hlsl') then
        begin
          {$IFNDEF MSWINDOWS}
          Continue;
          {$ENDIF}
          Arch := TContextShaderArch.DX10;
        end
        else if SameText(Pair.JsonString.Value, 'glsl') then
          Arch := TContextShaderArch.GLSL
        else if SameText(Pair.JsonString.Value, 'metal') then
          Arch := TContextShaderArch.Metal
        else if SameText(Pair.JsonString.Value, 'sksl') then
          Arch := TContextShaderArch.SKSL
        else
          raise EBitmapShaderCompileError.Create('Unknown shader bundle key: ' + Pair.JsonString.Value);
        Path := TPath.GetFullPath(TPath.Combine(ExtractFilePath(TPath.GetFullPath(FileName)), Pair.JsonValue.Value));
        AddSource(Arch, Path);
      end;
    finally
      Root.Free;
    end;
    if Length(Result) = 0 then
      raise EBitmapShaderCompileError.Create('No supported shader variants in the bundle.');
  end
  else if (Extension = '.hlsl') or (Extension = '.fx') then
    AddSource(TContextShaderArch.DX10, FileName)
  else if (Extension = '.glsl') or (Extension = '.frag') then
    AddSource(TContextShaderArch.GLSL, FileName)
  else if Extension = '.metal' then
    AddSource(TContextShaderArch.Metal, FileName)
  else if Extension = '.sksl' then
    AddSource(TContextShaderArch.SKSL, FileName)
  else
    raise EBitmapShaderCompileError.Create('Supported files: .shader.json, .hlsl, .fx, .glsl, .frag, .spv, .pasm, .pas, .metal, .sksl.');
end;

end.

