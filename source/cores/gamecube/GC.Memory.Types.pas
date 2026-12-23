unit GC.Memory.Types;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.SysUtils;

const
  GameCubeRAMPageShift = 12;
  GameCubeMIPageShift = 10;
  GameCubeRAMRead = 1;
  GameCubeRAMWrite = 2;

type
  TGameCubeRAM = record
  private
    FData: PByte;
    FSize: Integer;
    FSection: NativeUInt;
    FBytes: TBytes;
    {$IFDEF GC_FASTMEM_ARENA}
    FView: IInterface;
    {$ENDIF}
  public
    class function Allocate(Size: Integer; Shared: Boolean): TGameCubeRAM; static;
    class operator Implicit(const Bytes: TBytes): TGameCubeRAM;
    function ReadBE32(Offset: Cardinal): Cardinal; inline;
    property Data: PByte read FData;
    property Size: Integer read FSize;
    property Section: NativeUInt read FSection;
  end;

  PGameCubeRAMVersions = ^TGameCubeRAMVersions;

  TGameCubeRAMVersions = record
    Pages: TArray<UInt64>;
    Global: UInt64;
    procedure MarkPage(Address: Cardinal); inline;
    procedure MarkRange(Address, Count: Cardinal);
    function TextureVersion(Address, Count: Cardinal): UInt64;
  end;

  TGameCubeRAMRange = record
    First, Limit: Cardinal;
    function Intersects(Address, Count: Cardinal): Boolean; inline;
  end;

  PGameCubeRAMRange = ^TGameCubeRAMRange;

  TGameCubeRAMAccess = procedure(Address, Count: Cardinal) of object;

implementation

{$IF Defined(MSWINDOWS) and Defined(CPU64BITS)}
uses
  Winapi.Windows;

type
  TGameCubeRAMView = class(TInterfacedObject)
  private
    FSection: THandle;
    FData: PByte;
  public
    constructor Create(Size: Integer);
    destructor Destroy; override;
  end;

constructor TGameCubeRAMView.Create(Size: Integer);
begin
  inherited Create;
  FSection := CreateFileMapping(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, Size, nil);
  if FSection <> 0 then
    FData := MapViewOfFile(FSection, FILE_MAP_WRITE, 0, 0, Size);
end;

destructor TGameCubeRAMView.Destroy;
begin
  if FData <> nil then
    UnmapViewOfFile(FData);
  if FSection <> 0 then
    CloseHandle(FSection);
  inherited;
end;
{$ELSEIF Defined(CPU64BITS) and (Defined(LINUX) or Defined(ANDROID))}
uses
  Posix.Dlfcn, Posix.SysMman, Posix.Unistd;

type
  TAnonymousMemory = function(Name: PAnsiChar; Flags: Cardinal): Integer; cdecl;
  TAndroidSharedMemory = function(Name: PAnsiChar; Size: NativeUInt): Integer; cdecl;

  TGameCubeRAMView = class(TInterfacedObject)
  private
    FSection: NativeUInt;
    FDescriptor, FSize: Integer;
    FData: PByte;
  public
    constructor Create(Size: Integer);
    destructor Destroy; override;
  end;

constructor TGameCubeRAMView.Create(Size: Integer);
begin
  inherited Create;
  FDescriptor := -1;
  FSize := Size;
  var CreateMemory: TAnonymousMemory;
  @CreateMemory := dlsym(0, 'memfd_create');
  if Assigned(CreateMemory) then
    FDescriptor := CreateMemory('RetroMul-MEM1', 1); // MFD_CLOEXEC
  if FDescriptor <> -1 then
    if ftruncate(FDescriptor, Size) <> 0 then
    begin
      __close(FDescriptor);
      FDescriptor := -1;
    end;
  {$IFDEF ANDROID}
  if FDescriptor = -1 then
  begin
    var Android := dlopen('libandroid.so', RTLD_LOCAL or RTLD_LAZY);
    if Android <> 0 then
    try
      var CreateShared: TAndroidSharedMemory;
      @CreateShared := dlsym(Android, 'ASharedMemory_create');
      if Assigned(CreateShared) then
        FDescriptor := CreateShared('RetroMul-MEM1', Size);
    finally
      dlclose(Android);
    end;
  end;
  {$ENDIF}
  if FDescriptor = -1 then
    Exit;
  FData := mmap(nil, Size, PROT_READ or PROT_WRITE, MAP_SHARED, FDescriptor, 0);
  if FData = MAP_FAILED then
    FData := nil
  else
    FSection := NativeUInt(FDescriptor) + 1;
end;

destructor TGameCubeRAMView.Destroy;
begin
  if FData <> nil then
    munmap(FData, FSize);
  if FDescriptor <> -1 then
    __close(FDescriptor);
  inherited;
end;
{$ENDIF}

class function TGameCubeRAM.Allocate(Size: Integer; Shared: Boolean): TGameCubeRAM;
begin
  {$IFDEF GC_FASTMEM_ARENA}
  if Shared and (Size > 0) then
  begin
    var View := TGameCubeRAMView.Create(Size);
    if View.FData <> nil then
    begin
      Result := Default(TGameCubeRAM);
      Result.FView := View;
      Result.FSection := View.FSection;
      Result.FData := View.FData;
      Result.FSize := Size;
      Exit;
    end;
    View.Free;
  end;
  {$ENDIF}
  var Bytes: TBytes;
  SetLength(Bytes, Size);
  Result := Bytes;
end;

class operator TGameCubeRAM.Implicit(const Bytes: TBytes): TGameCubeRAM;
begin
  Result := Default(TGameCubeRAM);
  Result.FBytes := Bytes;
  Result.FSize := Length(Bytes);
  Result.FData := Pointer(Bytes);
end;

function TGameCubeRAM.ReadBE32(Offset: Cardinal): Cardinal;
begin
  var Bytes := PByte(FData + Offset);
  Result := (Cardinal(Bytes[0]) shl 24) or (Cardinal(Bytes[1]) shl 16) or
    (Cardinal(Bytes[2]) shl 8) or Bytes[3];
end;

procedure TGameCubeRAMVersions.MarkPage(Address: Cardinal);
begin
  var Page := Address shr GameCubeRAMPageShift;
  if Pages[Page] <> 0 then
    Inc(Pages[Page]);
end;

procedure TGameCubeRAMVersions.MarkRange(Address, Count: Cardinal);
begin
  if Count = 0 then
    Exit;
  var First := Address shr GameCubeRAMPageShift;
  var Last := Cardinal((UInt64(Address) + Count - 1) shr GameCubeRAMPageShift);
  if First >= Cardinal(Length(Pages)) then
    Exit;
  if Last >= Cardinal(Length(Pages)) then
    Last := High(Pages);
  // Some DSP operations expose all of MEM1. Invalidate those in constant time.
  if Last - First >= Cardinal(Length(Pages)) div 2 then
    Inc(Global)
  else
    for var Page := First to Last do
      if Pages[Page] <> 0 then
        Inc(Pages[Page]);
end;

function TGameCubeRAMVersions.TextureVersion(Address, Count: Cardinal): UInt64;
begin
  Result := Global;
  var First := Address shr GameCubeRAMPageShift;
  var Last := (Address + Count - 1) shr GameCubeRAMPageShift;
  // Each covered counter only grows. Their sum changes on any covered write.
  for var Page := First to Last do
  begin
    if Pages[Page] = 0 then
      Pages[Page] := 1;
    Inc(Result, Pages[Page]);
  end;
end;

function TGameCubeRAMRange.Intersects(Address, Count: Cardinal): Boolean;
begin
  Result := (Address < Limit) and (Count <> 0) and (UInt64(Address) + Count > First);
end;

end.
