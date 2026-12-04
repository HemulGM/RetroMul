unit SWF.State;

interface

uses
  System.Classes, System.SysUtils, System.Generics.Collections,
  Media.Image.PixelBuffer, SWF.Reader;

const
  FlashStateLimit = 256 * 1024 * 1024;
  FlashStateDataLimit = 1024 * 1024 * 1024;

type
  TFlashStateProgress = reference to function(Done, Total: UInt64): Boolean;

  TFlashState = class;

  TFlashStateValue<T> = procedure(State: TFlashState; var Value: T);

  TFlashState = class
  private
    FStream: TStream;
    FLoading: Boolean;
    FRemaining: Integer;
    FSize, FNextProgress: Integer;
    FProgress: TFlashStateProgress;
    FObjects: TList<TObject>;
    FStrings: TList<string>;
    FStringIds: TDictionary<string, Integer>;
    FIds: TDictionary<TObject, Integer>;
    FBitmaps: TList<IImagePixelBuffer>;
    FBitmapPools: TList<IImagePixelPool>;
    FBitmapIds: TDictionary<Pointer, Integer>;
  public
    constructor Create(Stream: TStream; Loading: Boolean; DataSize: Integer; const Progress: TFlashStateProgress = nil);
    destructor Destroy; override;
    procedure Data(var Value; Size: Integer);
    procedure Count(var Value: Integer; Limit: Integer = 2000000);
    procedure Text(var Value: string);
    procedure Bytes(var Value: TBytes);
    procedure RegisterObject(Value: TObject);
    procedure Link(var Value; Expected: TClass);
    procedure RegisterBitmapPool(const Pool: IImagePixelPool);
    procedure Bitmap(var Value: IImagePixelBuffer);
    procedure Finish;
    procedure ArrayOf<T>(var Values: TArray<T>; ReadWrite: TFlashStateValue<T>);
    procedure ListOf<T>(var Values: TList<T>; ReadWrite: TFlashStateValue<T>; Limit: Integer = 2000000);
    procedure MapOf<K, V>(var Values: TDictionary<K, V>; KeyCodec: TFlashStateValue<K>; ValueCodec: TFlashStateValue<V>);
    class procedure Scalar<T>(State: TFlashState; var Value: T); static;
    class procedure StringValue(State: TFlashState; var Value: string); static;
    property Remaining: Integer read FRemaining;
    property Loading: Boolean read FLoading;
  end;

procedure StateSWFFilter(S: TFlashState; var V: TSWFFilter);

implementation

constructor TFlashState.Create(Stream: TStream; Loading: Boolean; DataSize: Integer; const Progress: TFlashStateProgress);
begin
  inherited Create;
  if (DataSize < 0) or (DataSize > FlashStateDataLimit) then
    raise EStreamError.Create('Invalid Flash state size');
  FRemaining := DataSize;
  FSize := DataSize;
  FProgress := Progress;
  FStream := Stream;
  FLoading := Loading;
  if Loading then
  begin
    FObjects := TList<TObject>.Create;
    FStrings := TList<string>.Create;
  end
  else
  begin
    FIds := TDictionary<TObject, Integer>.Create;
    FStringIds := TDictionary<string, Integer>.Create;
    FBitmapIds := TDictionary<Pointer, Integer>.Create;
  end;
  FBitmaps := TList<IImagePixelBuffer>.Create;
  FBitmapPools := TList<IImagePixelPool>.Create;
end;

destructor TFlashState.Destroy;
begin
  FBitmapPools.Free;
  FStrings.Free;
  FStringIds.Free;
  FBitmapIds.Free;
  FBitmaps.Free;
  FIds.Free;
  FObjects.Free;
  inherited;
end;

procedure TFlashState.Data(var Value; Size: Integer);
begin
  if (Size < 0) or (Size > FRemaining) then
    raise EStreamError.CreateFmt('Flash state data length is out of range (%d bytes requested, %d available, loading=%s)', [Size, FRemaining, BoolToStr(FLoading, True)]);
  if FLoading then
    FStream.ReadBuffer(Value, Size)
  else
    FStream.WriteBuffer(Value, Size);
  Dec(FRemaining, Size);
  if Assigned(FProgress) and (FSize - FRemaining >= FNextProgress) then
  begin
    FNextProgress := FSize - FRemaining + 1024 * 1024;
    var Total := 0;
    if FLoading then
      Total := FSize;
    if not FProgress(FSize - FRemaining, Total) then
      raise EAbort.Create('Flash snapshot cancelled');
  end;
end;

procedure TFlashState.Count(var Value: Integer; Limit: Integer);
begin
  Data(Value, SizeOf(Value));
  if (Value < 0) or (Value > Limit) then
    raise EStreamError.Create('Flash state count is out of range');
end;

procedure TFlashState.Text(var Value: string);
var
  Id, LengthInChars: Integer;
begin
  Id := 0;
  if not FLoading and (Value <> '') and not FStringIds.TryGetValue(Value, Id) then
    Id := FStringIds.Count + 1;
  Data(Id, SizeOf(Id));
  if Id = 0 then
  begin
    Value := '';
    Exit;
  end;
  if FLoading then
  begin
    if (Id < 1) or (Id > FStrings.Count + 1) then
      raise EReadError.Create('Invalid Flash state string ID');
    if Id <= FStrings.Count then
    begin
      Value := FStrings[Id - 1];
      Exit;
    end;
  end
  else
  begin
    if Id <= FStringIds.Count then
      Exit;
    FStringIds.Add(Value, Id);
  end;
  LengthInChars := Length(Value);
  Count(LengthInChars, 16 * 1024 * 1024);
  if FLoading then
  begin
    if Int64(LengthInChars) * SizeOf(Char) > FRemaining then
      raise EReadError.Create('Truncated Flash state string');
    SetLength(Value, LengthInChars);
  end;
  if LengthInChars <> 0 then
    Data(Value[1], LengthInChars * SizeOf(Char));
  if FLoading then
    FStrings.Add(Value);
end;

procedure TFlashState.Bytes(var Value: TBytes);
var
  LengthInBytes: Integer;
begin
  LengthInBytes := Length(Value);
  Count(LengthInBytes, 128 * 1024 * 1024);
  if FLoading then
  begin
    if LengthInBytes > FRemaining then
      raise EReadError.Create('Truncated Flash state bytes');
    SetLength(Value, LengthInBytes);
  end;
  if LengthInBytes <> 0 then
    Data(Value[0], LengthInBytes);
end;

procedure TFlashState.RegisterObject(Value: TObject);
begin
  if FLoading then
    FObjects.Add(Value)
  else
    FIds.Add(Value, FIds.Count + 1);
end;

procedure TFlashState.Link(var Value; Expected: TClass);
var
  Obj: TObject absolute Value;
  Id: Integer;
begin
  Id := 0;
  if not FLoading and (Obj <> nil) and not FIds.TryGetValue(Obj, Id) then
    raise EWriteError.CreateFmt('Unregistered Flash state reference to %s', [Expected.ClassName]);
  Data(Id, SizeOf(Id));
  if FLoading then
  begin
    if (Id < 0) or (Id > FObjects.Count) then
      raise EReadError.Create('Invalid Flash state reference');
    Obj := nil;
    if Id <> 0 then
    begin
      if not FObjects[Id - 1].InheritsFrom(Expected) then
        raise EReadError.CreateFmt('Invalid Flash state reference to %s', [Expected.ClassName]);
      Obj := FObjects[Id - 1];
    end;
  end;
end;

procedure TFlashState.RegisterBitmapPool(const Pool: IImagePixelPool);
begin
  if Pool <> nil then
    FBitmapPools.Add(Pool);
end;

procedure TFlashState.Bitmap(var Value: IImagePixelBuffer);
var
  Id, PoolId, Width, Height: Integer;
  Transparent, Disposed: Boolean;
  Pixels: TArray<Cardinal>;
  Owner: IImagePixelBufferOwner;
  Pool: IImagePixelPool;
begin
  Id := 0;
  if not FLoading and (Value <> nil) then
    if not FBitmapIds.TryGetValue(Pointer(Value), Id) then
      Id := FBitmaps.Count + 1;
  Data(Id, SizeOf(Id));
  if Id = 0 then
  begin
    Value := nil;
    Exit;
  end;
  if (Id < 1) or (Id > FBitmaps.Count + 1) then
    raise EReadError.Create('Invalid Flash state bitmap');
  if Id <= FBitmaps.Count then
  begin
    if FLoading then
      Value := FBitmaps[Id - 1];
    Exit;
  end;
  PoolId := 0;
  Width := 0;
  Height := 0;
  Transparent := False;
  Disposed := False;
  if not FLoading then
  begin
    Width := Value.Width;
    Height := Value.Height;
    Transparent := Value.Transparent;
    Disposed := Value.Disposed;
    if not Disposed then
    begin
      if not Supports(Value, IImagePixelBufferOwner, Owner) then
        raise EWriteError.Create('Flash state bitmap has no pool owner');
      PoolId := FBitmapPools.IndexOf(Owner.PixelPool) + 1;
      if PoolId = 0 then
        raise EWriteError.Create('Flash state bitmap has an unregistered pool');
      Pixels := Value.SnapshotPremultiplied;
    end;
    FBitmapIds.Add(Pointer(Value), Id);
  end;
  Count(PoolId, FBitmapPools.Count);
  Data(Width, SizeOf(Width));
  Data(Height, SizeOf(Height));
  Data(Transparent, SizeOf(Transparent));
  Data(Disposed, SizeOf(Disposed));
  if Disposed then
  begin
    Width := 1;
    Height := 1;
  end;
  if (Width <= 0) or (Height <= 0) or (Int64(Width) * Height > FlashStateDataLimit div SizeOf(Cardinal)) then
    raise EReadError.Create('Invalid Flash state bitmap dimensions');
  if not Disposed then
  begin
    if FLoading then
    begin
      if Int64(Width) * Height * SizeOf(Cardinal) > FRemaining then
        raise EReadError.Create('Truncated Flash state bitmap');
      SetLength(Pixels, Width * Height);
    end;
    Data(Pixels[0], Length(Pixels) * SizeOf(Cardinal));
  end;
  if FLoading then
  begin
    if Disposed then
      Pool := CreateImagePixelPool(1)
    else
    begin
      if PoolId = 0 then
        raise EReadError.Create('Missing Flash state bitmap pool');
      Pool := FBitmapPools[PoolId - 1];
    end;
    Value := Pool.Allocate(Width, Height, Transparent, 0);
    if Value = nil then
      raise EReadError.Create('Flash state bitmap budget exceeded');
    if Disposed then
      Value.Dispose
    else if not Value.TryWritePremultiplied(Pixels, 0, 0, Width, Height) then
      raise EReadError.Create('Invalid Flash state bitmap pixels');
  end;
  FBitmaps.Add(Value);
end;

class procedure TFlashState.Scalar<T>(State: TFlashState; var Value: T);
begin
  if IsManagedType(T) then
    raise EStreamError.Create('Managed types require a Flash state codec');
  State.Data(Value, SizeOf(T));
end;

class procedure TFlashState.StringValue(State: TFlashState; var Value: string);
begin
  State.Text(Value);
end;

procedure TFlashState.ArrayOf<T>(var Values: TArray<T>; ReadWrite: TFlashStateValue<T>);
var
  N: Integer;
begin
  N := Length(Values);
  Count(N);
  if FLoading then
  begin
    if N > FRemaining then
      raise EReadError.Create('Truncated Flash state array');
    SetLength(Values, N);
  end;
  for var I := 0 to N - 1 do
    ReadWrite(Self, Values[I]);
end;

procedure TFlashState.ListOf<T>(var Values: TList<T>; ReadWrite: TFlashStateValue<T>; Limit: Integer);
var
  N: Integer;
  Value: T;
begin
  N := -1;
  if Values <> nil then
    N := Values.Count;
  Data(N, SizeOf(N));
  if (N < -1) or (N > Limit) or (FLoading and (N > FRemaining)) then
    raise EStreamError.Create('Invalid Flash state list size');
  if FLoading then
  begin
    FreeAndNil(Values);
    if N >= 0 then
      Values := TList<T>.Create;
  end;
  for var I := 0 to N - 1 do
  begin
    if FLoading then
      Value := Default(T)
    else
      Value := Values[I];
    ReadWrite(Self, Value);
    if FLoading then
      Values.Add(Value);
  end;
end;

procedure TFlashState.MapOf<K, V>(var Values: TDictionary<K, V>; KeyCodec: TFlashStateValue<K>; ValueCodec: TFlashStateValue<V>);
var
  N: Integer;
  Key: K;
  Value: V;
begin
  N := -1;
  if Values <> nil then
    N := Values.Count;
  Data(N, SizeOf(N));
  if (N < -1) or (N > 2000000) or (FLoading and (N > FRemaining div 2)) then
    raise EStreamError.Create('Invalid Flash state map size');
  if FLoading then
  begin
    FreeAndNil(Values);
    if N >= 0 then
      Values := TDictionary<K, V>.Create;
    for var I := 1 to N do
    begin
      Key := Default(K);
      Value := Default(V);
      KeyCodec(Self, Key);
      ValueCodec(Self, Value);
      Values.Add(Key, Value);
    end;
  end
  else if Values <> nil then
    for var Pair in Values do
    begin
      Key := Pair.Key;
      Value := Pair.Value;
      KeyCodec(Self, Key);
      ValueCodec(Self, Value);
    end;
end;

procedure TFlashState.Finish;
var
  Extra: Byte;
begin
  if FLoading and ((FRemaining <> 0) or (FStream.Read(Extra, 1) <> 0)) then
    raise EReadError.Create('Unexpected data at end of Flash state');
end;

procedure StateSWFFilter(S: TFlashState; var V: TSWFFilter);
begin
  S.Data(V.Kind, SizeOf(V.Kind));
  S.Data(V.Color, SizeOf(V.Color));
  S.Data(V.HighlightColor, SizeOf(V.HighlightColor));
  S.Data(V.BlurX, SizeOf(V.BlurX));
  S.Data(V.BlurY, SizeOf(V.BlurY));
  S.Data(V.Angle, SizeOf(V.Angle));
  S.Data(V.Distance, SizeOf(V.Distance));
  S.Data(V.Strength, SizeOf(V.Strength));
  S.Data(V.Passes, SizeOf(V.Passes));
  S.Data(V.Inner, SizeOf(V.Inner));
  S.Data(V.Knockout, SizeOf(V.Knockout));
  S.Data(V.CompositeSource, SizeOf(V.CompositeSource));
  S.Data(V.OnTop, SizeOf(V.OnTop));
  for var I := Low(V.Matrix) to High(V.Matrix) do
    S.Data(V.Matrix[I], SizeOf(V.Matrix[I]));
  S.Data(V.MatrixX, SizeOf(V.MatrixX));
  S.Data(V.MatrixY, SizeOf(V.MatrixY));
  S.ArrayOf<Single>(V.Kernel, TFlashState.Scalar<Single>);
  S.Data(V.Divisor, SizeOf(V.Divisor));
  S.Data(V.Bias, SizeOf(V.Bias));
  S.Data(V.PreserveAlpha, SizeOf(V.PreserveAlpha));
  S.Data(V.ClampEdges, SizeOf(V.ClampEdges));
  S.Data(V.GradientCount, SizeOf(V.GradientCount));
  S.ArrayOf<TSWFGradientStop>(V.GradientStops, TFlashState.Scalar<TSWFGradientStop>);
  S.Bitmap(V.MapBitmap);
  S.Data(V.MapX, SizeOf(V.MapX));
  S.Data(V.MapY, SizeOf(V.MapY));
  S.Data(V.ComponentX, SizeOf(V.ComponentX));
  S.Data(V.ComponentY, SizeOf(V.ComponentY));
  S.Data(V.MapScaleX, SizeOf(V.MapScaleX));
  S.Data(V.MapScaleY, SizeOf(V.MapScaleY));
  S.Data(V.MapMode, SizeOf(V.MapMode));
end;

end.

