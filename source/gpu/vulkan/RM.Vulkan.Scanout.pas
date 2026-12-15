unit RM.Vulkan.Scanout;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.UITypes, Core.Emulation.Types, Core.Emulation.Vulkan,
  RM.Vulkan.Bindings, RM.Vulkan.Compute;

type
  // Format 0..3 restores PSP framebuffer precision. RGBA8 is also used by GS.
  TScanoutParams = record
    X, Y, Width, Height, Format, Lines: Integer;
  end;

  TVulkanScanout = class
  private
    FDevice: TVulkanCompute;
    FDisplay: IEmulationVulkanQueue;
    FKernel: TVulkanKernel;
    FLinear: Boolean;
    FDisabled: Boolean;
    FPool: array[0..7] of IVulkanVideoSurface;
  public
    function Reserve(Bytes: UInt64): IVulkanVideoSurface;
    constructor Create(Device: TVulkanCompute);
    constructor CreateSibling(Shared: TVulkanScanout);
    destructor Destroy; override;
    function Prepare(View: VkImageView; Sampler: VkSampler; const P: TScanoutParams; VRAM: TVulkanBuffer = nil): IEmulationVideoSurface;
    procedure RecordCopy(Cmd: TVulkanCommands; const P: TScanoutParams);
  end;

{$IFDEF VULKAN_PRESENT}
function ScanoutCode(const Text: string): TArray<Cardinal>;

function CreatePackedScanout(AdapterLUID: UInt64; const Source: string; PushSize: Integer; Shared: TVulkanScanout = nil): IEmulationScanout;

// PackedViews also binds the same storage as integer words at 2 (input)
// and 3 (output), for shaders mixing float planes with packed texels.
function CreateRasterBatch(const Scanout: IEmulationScanout; const Source: string; PushSize: Integer; PackedViews: Boolean = False): IEmulationRasterBatch;
{$ENDIF}

implementation

uses
  System.SysUtils, System.SyncObjs, RM.Vulkan.Loader, PTS.Component;

type
  // Bridges, outstanding frames and the renderer share ownership. Only
  // the queue is shared. Each independent consumer uses a dedicated command pool.
  TDisplay = class(TInterfacedObject, IEmulationVulkanQueue)
    Device: TVulkanCompute;
    destructor Destroy; override;
    function TryEnter: Boolean;
    procedure Leave;
  end;

  TSurface = class(TInterfacedObject, IVulkanVideoSurface)
    Display: IEmulationVulkanQueue;
    Buffer: TVulkanBuffer;
    destructor Destroy; override;
    function ReadPixels: TArray<TAlphaColor>;
    function Present(const Consumer: TVulkanFrameConsumer): Boolean;
  end;

const
  Source = '''
    var
      [Binding(0, 0), WriteOnly] Pixels: array of Cardinal;
      [Binding(0, 1)] Color: CombinedTexture2D;
      [PushConstant] P: record
        X, Y, Width, Height, Format, Lines: Integer;
      end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.Width) or (Y >= P.Height) then Exit;
      var C := Cardinal3(RoundFloat(TexelFetch(Color, Integer2(P.X + X, P.Y + Y), 0).RGB * 255.0));
      if P.Format = 0 then
      begin
        var Q := C shr Cardinal3(3, 2, 3);
        C := Cardinal3((Q.R shl 3) or (Q.R shr 2), (Q.G shl 2) or (Q.G shr 4),
          (Q.B shl 3) or (Q.B shr 2));
      end
      else if P.Format = 1 then
      begin
        var Q := C shr 3;
        C := (Q shl 3) or (Q shr 2);
      end
      else if P.Format = 2 then
        C := (C shr 4) * 17;
      var Pixel := $FF000000 or (C.R shl 16) or (C.G shl 8) or C.B;
      var I := Y * P.Lines * P.Width + X;
      Pixels[I] := Pixel;
      if P.Lines = 2 then Pixels[I + P.Width] := Pixel;
    end;
    ''';

  // Linear PSP VRAM. X is the first pixel, Y the stride in pixels.
  LinearSource = '''
    var
      [Binding(0, 0), WriteOnly] Pixels: array of Cardinal;
      [Binding(0, 1), ReadOnly] VRAM: array of Cardinal;
      [PushConstant] P: record
        Base, Stride, Width, Height, Format, Lines: Integer;
      end;

    function Expand5(V: Cardinal): Cardinal;
    begin
      var C := V and 31;
      Result := (C shl 3) or (C shr 2);
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.Width) or (Y >= P.Height) then Exit;
      var I := P.Base + Y * P.Stride + X;
      var R: Cardinal;
      var G: Cardinal;
      var B: Cardinal;
      if P.Format = 3 then
      begin
        var V := VRAM[I];
        R := V and 255;
        G := (V shr 8) and 255;
        B := (V shr 16) and 255;
      end
      else
      begin
        var V := VRAM[I div 2] shr Cardinal((I and 1) * 16);
        if P.Format = 0 then
        begin
          R := Expand5(V);
          G := (V shr 5) and 63;
          G := (G shl 2) or (G shr 4);
          B := Expand5(V shr 11);
        end
        else if P.Format = 1 then
        begin
          R := Expand5(V);
          G := Expand5(V shr 5);
          B := Expand5(V shr 10);
        end
        else
        begin
          R := (V and 15) * 17;
          G := ((V shr 4) and 15) * 17;
          B := ((V shr 8) and 15) * 17;
        end;
      end;
      Pixels[Y * P.Width + X] := $FF000000 or (R shl 16) or (G shl 8) or B;
    end;
    ''';

function ScanoutCode(const Text: string): TArray<Cardinal>;
begin
  var Compiler := TShaderCompilerComponent.Create(nil);
  try
    Compiler.SourceName := 'Scanout.pasm';
    Compiler.EntryPointName := 'main';
    Compiler.Optimize := True;
    var Bytes := Compiler.Compile(Text).SPIRV;
    if (Length(Bytes) < 20) or (Length(Bytes) mod SizeOf(Cardinal) <> 0) then
      raise EVulkanError.Create('Invalid scanout SPIR-V');
    SetLength(Result, Length(Bytes) div SizeOf(Cardinal));
    Move(Bytes[0], Result[0], Length(Bytes));
  finally
    Compiler.Free;
  end;
end;

destructor TDisplay.Destroy;
begin
  Device.Free;
  inherited;
end;

function TDisplay.TryEnter: Boolean;
begin
  Result := Device.TryEnterQueue;
end;

procedure TDisplay.Leave;
begin
  Device.LeaveQueue;
end;

destructor TSurface.Destroy;
begin
  Buffer.Free;
  inherited;
end;

function TSurface.Present(const Consumer: TVulkanFrameConsumer): Boolean;
begin
  // This surface is immutable while held by the consumer. Its dedicated
  // command pool can record concurrently. SubmitToQueue serializes actual
  // submissions, including a copy queued immediately after VI dispatch.
  Result := Consumer(Display, Buffer);
end;

function TSurface.ReadPixels: TArray<TAlphaColor>;
begin
  var Device := Buffer.Owner;
  var Staging := Device.CreateBuffer(Buffer.Size, vbkReadback);
  try
    var Cmd := Device.CreateCommands(0, True);
    try
      Cmd.Start;
      Cmd.FullBarrier;
      Cmd.Copy(Buffer, Staging, 0, 0, Buffer.Size);
      Cmd.FullBarrier;
      Cmd.Run;
      SetLength(Result, Buffer.Size div SizeOf(TAlphaColor));
      Staging.Read(0, Result[0], Buffer.Size);
    finally
      Cmd.Free;
    end;
  finally
    Staging.Free;
  end;
end;

constructor TVulkanScanout.Create(Device: TVulkanCompute);
begin
  inherited Create;
  FDevice := Device;
  var Display := TDisplay.Create;
  FDisplay := Display;
  Display.Device := Device;
end;

constructor TVulkanScanout.CreateSibling(Shared: TVulkanScanout);
begin
  inherited Create;
  // The compositor has its own surface pool but uses the renderer's device
  // so FMX can keep the same interop texture when the source changes.
  FDevice := Shared.FDevice;
  FDisplay := Shared.FDisplay;
end;

destructor TVulkanScanout.Destroy;
begin
  FKernel.Free;
  inherited;
end;

function TVulkanScanout.Reserve(Bytes: UInt64): IVulkanVideoSurface;
begin
  Result := nil;
  var Pick := -1;
  for var I := 0 to High(FPool) do
    if FPool[I] = nil then
    begin
      if Pick < 0 then
        Pick := I;
    end
    else
    begin
      var Candidate := FPool[I] as TSurface;
      if Candidate.RefCount <> 1 then
        Continue;
      Pick := I;
      if Candidate.Buffer.Size = Bytes then
        Break;
    end;
  if Pick < 0 then
    Exit;
  if (FPool[Pick] = nil) or ((FPool[Pick] as TSurface).Buffer.Size <> Bytes) then
  begin
    FPool[Pick] := nil;
    var NewFrame := TSurface.Create;
    NewFrame.Display := FDisplay;
    FPool[Pick] := NewFrame;
    NewFrame.Buffer := FDevice.CreateBuffer(Bytes, vbkDevice);
  end;
  Result := FPool[Pick];
end;

function TVulkanScanout.Prepare(View: VkImageView; Sampler: VkSampler; const P: TScanoutParams; VRAM: TVulkanBuffer): IEmulationVideoSurface;
begin
  Result := nil;
  if FDisabled or (P.Width <= 0) or (P.Height <= 0) or not (P.Lines in [1, 2]) then
    Exit;
  var Bytes := UInt64(P.Width) * Cardinal(P.Height) * Cardinal(P.Lines) * 4;
  if (Bytes > FDevice.Properties.limits.maxStorageBufferRange) or (Bytes > MaxInt) then
    Exit;
  // Do not change the descriptor until the previous scanout fence has completed.
  // Never reuse storage still referenced by a queued field or a fallback decoder.
  try
    var Target := Reserve(Bytes);
    if Target = nil then
      Exit;
    if FKernel = nil then
    begin
      FLinear := VRAM <> nil;
      if FLinear then
        FKernel := FDevice.CreateKernel(ScanoutCode(LinearSource), 2, SizeOf(P))
      else
        FKernel := TVulkanKernel.Create(FDevice, ScanoutCode(Source), 1, SizeOf(P), [], 1, 'main', 1, True);
    end;
    if FLinear <> (VRAM <> nil) then
      Exit;
    FKernel.Bind(0, (Target as TSurface).Buffer);
    if FLinear then
      FKernel.Bind(1, VRAM)
    else
      FKernel.BindSampled(0, 0, View, Sampler);
    Result := Target;
  except
    // Before any commands were recorded, so the existing CPU path is still safe.
    on E: Exception do
      FDisabled := True;
  end;
end;

procedure TVulkanScanout.RecordCopy(Cmd: TVulkanCommands; const P: TScanoutParams);
begin
  Cmd.Dispatch(FKernel, (P.Width + 7) div 8, (P.Height + 7) div 8, 1, P, SizeOf(P));
  Cmd.FullBarrier;
end;

{$IFDEF VULKAN_PRESENT}
type
  TScanoutSlot = record
    Commands: TVulkanCommands;
    Upload: TVulkanBuffer;
    // Keep both sides of an interlaced copy alive until the fence retires.
    Frame, Prior: IEmulationVideoSurface;
  end;

  TPackedScanout = class(TInterfacedObject, IEmulationScanout)
  private
    FPool: TVulkanScanout;
    FSlots: array[0..1] of TScanoutSlot;
    FNext: Integer;
    FKernel: TVulkanKernel;
    FInput: TVulkanBuffer;
    FPending, FResident, FParams: TBytes;
    FLast: IEmulationVideoSurface;
    FLastWidth, FLastHeight, FResidentSize: Integer;
    FRegions: TArray<VkBufferCopy>;
    FSize, FPushSize: Integer;
    FDisabled: Boolean;
    function DirtyRegions: Integer;
    procedure Retire(Index: Integer);
  public
    constructor Create(AdapterLUID: UInt64; const Source: string; PushSize: Integer; Shared: TVulkanScanout);
    destructor Destroy; override;
    function BeginUpload(Bytes: Integer): PByte;
    function Render(Width, Height: Integer; const Params; Size: Integer; const Previous: IEmulationVideoSurface): IEmulationVideoSurface;
  end;

  // Each in-flight packet owns a command pool, a descriptor set and a
  // separate input mirror. No worker holds a lock across a GPU wait.
  TRasterSlot = class
    Busy: Integer;
    Disabled: Boolean;
    FCommands: TVulkanCommands;
    FUpload, FInput, FReadback, FResult: TVulkanBuffer;
    FShadow: TBytes;
    FCopies: array[0..1024] of VkBufferCopy;
    procedure RecordBatch(Device: TVulkanCompute; Kernel: TVulkanKernel; Index: Integer; PackedViews: Boolean; const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, ScratchBytes: Integer);
    destructor Destroy; override;
  end;

  TRasterJob = class(TInterfacedObject, IEmulationRasterJob)
  private
    FOwner: IEmulationRasterBatch;
    FSlot: TRasterSlot;
    FBytes: Integer;
    FData: Pointer;
  public
    constructor Create(const Owner: IEmulationRasterBatch; Slot: TRasterSlot; Bytes: Integer);
    destructor Destroy; override;
    function TryMap(Wait: Boolean; out Data: Pointer): Boolean;
  end;

  TRasterBatch = class(TInterfacedObject, IEmulationRasterBatch, IEmulationRasterRegions, IEmulationRasterQueue, IEmulationRasterPasses)
  private
    FDisplay: IEmulationVulkanQueue;
    FKernel: TVulkanKernel;
    FSlots: array[0..3] of TRasterSlot;
    FPushSize: Integer;
    FPackedViews: Boolean;
    function Enqueue(const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, ScratchBytes, Lane: Integer): IEmulationRasterJob;
  public
    function SubmitPasses(const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, OutputBytes, Lane: Integer): IEmulationRasterJob;
    constructor Create(Pool: TVulkanScanout; const Source: string; PushSize: Integer; PackedViews: Boolean);
    destructor Destroy; override;
    function Submit(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, Lane: Integer): IEmulationRasterJob;
    function Run(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes: Integer; var Output; OutputBytes: Integer): Boolean;
    function RunRegions(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; var Output; OutputBytes: Integer): Boolean;
  end;

constructor TRasterJob.Create(const Owner: IEmulationRasterBatch; Slot: TRasterSlot; Bytes: Integer);
begin
  inherited Create;
  FOwner := Owner;
  FSlot := Slot;
  FBytes := Bytes;
end;

destructor TRasterJob.Destroy;
begin
  // A dropped packet may never have been mapped. Fence it before another
  // producer can reuse the upload memory or update the descriptor set.
  if FSlot <> nil then
  begin
    if not FSlot.Disabled and (FData = nil) then
    try
      FSlot.FCommands.Wait;
    except
      on EVulkanError do
        FSlot.Disabled := True;
    end;
    TInterlocked.Exchange(FSlot.Busy, 0);
  end;
  inherited;
end;

function TRasterJob.TryMap(Wait: Boolean; out Data: Pointer): Boolean;
begin
  Data := nil;
  if FSlot.Disabled then
    Exit(False);
  if FData = nil then
  try
    if Wait then
      FSlot.FCommands.Wait
    else if not FSlot.FCommands.Done then
      Exit(False);
    FSlot.FReadback.Invalidate(0, FBytes);
    FData := FSlot.FReadback.Data;
  except
    on EVulkanError do
      FSlot.Disabled := True;
  end;
  Data := FData;
  Result := Data <> nil;
end;

constructor TRasterBatch.Create(Pool: TVulkanScanout; const Source: string; PushSize: Integer; PackedViews: Boolean);
begin
  inherited Create;
  FDisplay := Pool.FDisplay;
  FPushSize := PushSize;
  FPackedViews := PackedViews;
  FKernel := Pool.FDevice.CreateKernel(ScanoutCode(Source), 2 + 2 * Ord(PackedViews), PushSize, [], Length(FSlots));
  for var I := 0 to High(FSlots) do
    FSlots[I] := TRasterSlot.Create;
end;

destructor TRasterBatch.Destroy;
begin
  for var Slot in FSlots do
    Slot.Free;
  FKernel.Free;
  inherited;
end;

destructor TRasterSlot.Destroy;
begin
  FCommands.Free;
  FUpload.Free;
  FInput.Free;
  FReadback.Free;
  FResult.Free;
  inherited;
end;

function TRasterBatch.Run(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes: Integer; var Output; OutputBytes: Integer): Boolean;
begin
  Result := RunRegions(Width, Height, Params, Size, Input, InputBytes, InputBytes, InputBytes, [],
    Output, OutputBytes);
end;

function TRasterBatch.RunRegions(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; var Output; OutputBytes: Integer): Boolean;
begin
  var Job := Submit(Width, Height, Params, Size, Input, InputBytes, HeaderBytes, ResidentBytes, Regions, OutputBytes, 0);
  var Data: Pointer;
  Result := (Job <> nil) and Job.TryMap(True, Data);
  if Result then
    Move(Data^, Output, OutputBytes);
end;

function TRasterBatch.Submit(Width, Height: Integer; const Params; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, Lane: Integer): IEmulationRasterJob;
begin
  var Pass: TEmulationRasterPass;
  Pass.Width := Width;
  Pass.Height := Height;
  Pass.Params := @Params;
  Result := Enqueue([Pass], Size, Input, InputBytes, HeaderBytes, ResidentBytes, Regions, OutputBytes, 0, Lane);
end;

function TRasterBatch.SubmitPasses(const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, OutputBytes, Lane: Integer): IEmulationRasterJob;
begin
  if FPackedViews or (HeaderBytes <= 0) or (InputBytes <= HeaderBytes) then
    Exit(nil);
  Result := Enqueue(Passes, Size, Input, InputBytes, HeaderBytes, HeaderBytes, [],
    OutputBytes, InputBytes - HeaderBytes, Lane);
end;

function TRasterBatch.Enqueue(const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, ScratchBytes, Lane: Integer): IEmulationRasterJob;
begin
  Result := nil;
  if (Size <> FPushSize) or (Length(Passes) = 0) or
    (InputBytes <= 0) or (OutputBytes <= 0) or ((InputBytes and 3) <> 0) or
    (HeaderBytes <= 0) or (HeaderBytes > InputBytes) or ((HeaderBytes and 3) <> 0) or
    (InputBytes - ScratchBytes > ResidentBytes) or (ResidentBytes > 16 * 1024 * 1024) or
    (InputBytes > 16 * 1024 * 1024) or (OutputBytes > 16 * 1024 * 1024) then
    Exit;
  for var Pass in Passes do
    if (Pass.Params = nil) or (Pass.Width <= 0) or (Pass.Height <= 0) or
      (Pass.Width > 65535 * 8) or (Pass.Height > 65535 * 8) then
      Exit;
  if Length(Regions) > 1024 then
    Exit;
  var Source := HeaderBytes;
  var Limit := HeaderBytes;
  for var R in Regions do
  begin
    if (R.Destination < Limit) or (R.Count <= 0) or (((R.Destination or R.Count) and 3) <> 0) or
      (R.Count > InputBytes - Source) or (R.Destination > ResidentBytes - R.Count) then
      Exit;
    Inc(Source, R.Count);
    Limit := R.Destination + R.Count;
  end;
  if Source <> InputBytes - ScratchBytes then
    Exit;
  for var I := 0 to High(FSlots) do
  begin
    var Index := ((Lane and High(FSlots)) + I) mod Length(FSlots);
    var Slot := FSlots[Index];
    if TInterlocked.CompareExchange(Slot.Busy, 1, 0) <> 0 then
      Continue;
    var Owned := False;
    try
      if Slot.Disabled then
        Continue;
      try
        Slot.RecordBatch((FDisplay as TDisplay).Device, FKernel, Index, FPackedViews,
          Passes, Size, Input, InputBytes, HeaderBytes, ResidentBytes, Regions, OutputBytes, ScratchBytes);
        // Allocate the lifetime guard before submitting so an allocation
        // failure cannot leave an unowned packet in flight.
        Result := TRasterJob.Create(Self, Slot, OutputBytes);
        Owned := True;
        Slot.FCommands.Submit;
      except
        on EVulkanError do
        begin
          Slot.Disabled := True;
          Result := nil;
        end;
      end;
      Exit;
    finally
      if not Owned then
        TInterlocked.Exchange(Slot.Busy, 0);
    end;
  end;
end;

procedure TRasterSlot.RecordBatch(Device: TVulkanCompute; Kernel: TVulkanKernel; Index: Integer; PackedViews: Boolean; const Passes: array of TEmulationRasterPass; Size: Integer; const Input; InputBytes, HeaderBytes, ResidentBytes: Integer; const Regions: array of TEmulationRasterRange; OutputBytes, ScratchBytes: Integer);
begin
  if FCommands = nil then
    FCommands := Device.CreateCommands(0, True);
  var Source: Integer;
  if (FUpload = nil) or (FUpload.Size < UInt64(InputBytes)) then
  begin
    FreeAndNil(FUpload);
    FUpload := Device.CreateBuffer((InputBytes + $FFFF) and not $FFFF, vbkUpload);
  end;
  if (FInput = nil) or (FInput.Size < UInt64(ResidentBytes)) then
  begin
    FreeAndNil(FInput);
    FShadow := nil;
    var Capacity := (ResidentBytes + $FFFF) and not $FFFF;
    FInput := Device.CreateBuffer(Capacity, vbkDevice);
    Kernel.Bind(Index, 1, FInput);
    if PackedViews then
      Kernel.Bind(Index, 2, FInput);
  end;
  if (FReadback = nil) or (FReadback.Size < UInt64(OutputBytes)) then
  begin
    FreeAndNil(FReadback);
    FReadback := Device.CreateBuffer((OutputBytes + $FFFF) and not $FFFF, vbkReadback);
    if PackedViews then
    begin
      Kernel.Bind(Index, 0, FReadback);
      Kernel.Bind(Index, 3, FReadback);
    end;
  end;
  // Rasterize into device memory even for a single pass. Fragment stores
  // into mapped host memory can be much slower than one contiguous copy.
  if not PackedViews then
  begin
    var Bytes := OutputBytes + ScratchBytes;
    if (FResult = nil) or (FResult.Size < UInt64(Bytes)) then
    begin
      FreeAndNil(FResult);
      FResult := Device.CreateBuffer((Bytes + $FFFF) and not $FFFF, vbkDevice);
      Kernel.Bind(Index, 0, FResult);
    end;
    if ScratchBytes > 0 then
      Move(PByte(@Input)[HeaderBytes], FUpload.Data[HeaderBytes], ScratchBytes);
  end;
  // The input is read-only for the shader. Initialize the resident
  // tail once, then compare only rows touched by the current primitive.
  var Initialize := (Length(Regions) > 0) and (FShadow = nil);
  if Initialize then
    SetLength(FShadow, FInput.Size);
  FCopies[0].srcOffset := 0;
  FCopies[0].dstOffset := 0;
  FCopies[0].Size := HeaderBytes;
  Move(Input, FUpload.Data[0], HeaderBytes);
  if FShadow <> nil then
    Move(Input, FShadow[0], HeaderBytes);
  var Copies := 1;
  Source := HeaderBytes;
  for var R in Regions do
  begin
    var Row: PByte := @PByte(@Input)[Source];
    if not CompareMem(Row, @FShadow[R.Destination], R.Count) then
    begin
      Move(Row^, FShadow[R.Destination], R.Count);
      Move(Row^, FUpload.Data[Source], R.Count);
      var Prev := FCopies[Copies - 1];
      if (Prev.srcOffset + Prev.size = UInt64(Source)) and
        (Prev.dstOffset + Prev.size = UInt64(R.Destination)) then
        Inc(FCopies[Copies - 1].Size, R.Count)
      else
      begin
        FCopies[Copies].srcOffset := Source;
        FCopies[Copies].dstOffset := R.Destination;
        FCopies[Copies].Size := R.Count;
        Inc(Copies);
      end;
    end;
    Inc(Source, R.Count);
  end;
  FUpload.Flush(0, InputBytes);
  FCommands.Start;
  if Initialize then
  begin
    FCommands.Fill(FInput, 0, FInput.Size, 0);
    FCommands.FullBarrier;
  end;
  FCommands.Copy(FUpload, FInput, Slice(FCopies, Copies));
  if ScratchBytes > 0 then
    FCommands.Copy(FUpload, FResult, HeaderBytes, OutputBytes, ScratchBytes);
  FCommands.FullBarrier;
  for var Pass in Passes do
  begin
    FCommands.DispatchSet(Kernel, Index, (Pass.Width + 7) div 8, (Pass.Height + 7) div 8, 1, Pass.Params^, Size);
    FCommands.FullBarrier;
  end;
  if not PackedViews then
  begin
    // Keep intermediate colour and depth on the device. Only the ordered
    // guest replay records cross to the host, once for the whole chain.
    FCommands.Copy(FResult, FReadback, 0, 0, OutputBytes);
    FCommands.FullBarrier;
  end;
end;

function CreateRasterBatch(const Scanout: IEmulationScanout; const Source: string; PushSize: Integer; PackedViews: Boolean): IEmulationRasterBatch;
begin
  Result := nil;
  if not (Scanout is TPackedScanout) then
    Exit;
  try
    Result := TRasterBatch.Create((Scanout as TPackedScanout).FPool, Source, PushSize, PackedViews);
  except
    on Exception do
      Exit;
  end;
end;

constructor TPackedScanout.Create(AdapterLUID: UInt64; const Source: string; PushSize: Integer; Shared: TVulkanScanout);
begin
  inherited Create;
  if Shared = nil then
    FPool := TVulkanScanout.Create(TVulkanCompute.CreateForPresentation(AdapterLUID))
  else
    FPool := TVulkanScanout.CreateSibling(Shared);
  for var I := 0 to High(FSlots) do
    FSlots[I].Commands := FPool.FDevice.CreateCommands(0, Shared <> nil);
  FPushSize := PushSize;
  SetLength(FParams, PushSize);
  FKernel := FPool.FDevice.CreateKernel(ScanoutCode(Source), 2, PushSize, [], Length(FSlots));
end;

destructor TPackedScanout.Destroy;
begin
  // Command destruction waits for that slot's fence, even on an error path.
  for var I := 0 to High(FSlots) do
    FSlots[I].Commands.Free;
  FKernel.Free;
  for var I := 0 to High(FSlots) do
    FSlots[I].Upload.Free;
  FInput.Free;
  FPool.Free;
  inherited;
end;

procedure TPackedScanout.Retire(Index: Integer);
begin
  FSlots[Index].Commands.Wait;
  FSlots[Index].Frame := nil;
  FSlots[Index].Prior := nil;
end;

function TPackedScanout.BeginUpload(Bytes: Integer): PByte;
begin
  Result := nil;
  FSize := 0;
  if FDisabled or (Bytes <= 0) or (Bytes > MaxInt - $FFFF) or
    (Cardinal(Bytes) > FPool.FDevice.Properties.limits.maxStorageBufferRange) then
    Exit;
  FSize := (Bytes + 3) and not 3;
  if Length(FPending) < FSize then
    SetLength(FPending, FSize);
  if Bytes < FSize then
    FillChar(FPending[Bytes], FSize - Bytes, 0);
  Result := @FPending[0];
end;

// Compare ordinary cached RAM, never the GPU's write-combined upload mapping.
// Adjacent changed pages form one transfer. Bytes outside the last valid
// prefix are always dirty, even after a shrink followed by a grow.
function TPackedScanout.DirtyRegions: Integer;
const
  Page = 4096;
begin
  Result := 0;
  // Alternating dirty and clean pages give the maximum number of runs.
  var Runs := (FSize + 2 * Page - 1) div (2 * Page);
  if Length(FRegions) < Runs then
    SetLength(FRegions, Runs);
  var Offset := 0;
  var Last := -1;
  while Offset < FSize do
  begin
    var Count := FSize - Offset;
    if Count > Page then
      Count := Page;
    if (Offset + Count > FResidentSize) or not CompareMem(@FPending[Offset], @FResident[Offset], Count) then
    begin
      if Offset = Last then
        Inc(FRegions[Result - 1].Size, Count)
      else
      begin
        FRegions[Result].srcOffset := Offset;
        FRegions[Result].dstOffset := Offset;
        FRegions[Result].Size := Count;
        Inc(Result);
      end;
      Last := Offset + Count;
    end;
    Inc(Offset, Count);
  end;
end;

function TPackedScanout.Render(Width, Height: Integer; const Params; Size: Integer; const Previous: IEmulationVideoSurface): IEmulationVideoSurface;
begin
  Result := nil;
  if FDisabled or (FSize = 0) or (Size <> FPushSize) or
    (Width <= 0) or (Height <= 0) or (Int64(Width) * Height > MaxInt div 4) or
    (UInt64(Width) * UInt64(Height) * 4 > FPool.FDevice.Properties.limits.maxStorageBufferRange) then
    Exit;
  try
    var Changed := DirtyRegions;
    if (Changed = 0) and (FSize = FResidentSize) and (Previous = nil) and
      (FLast <> nil) and (Width = FLastWidth) and (Height = FLastHeight) and
      ((Size = 0) or CompareMem(@Params, @FParams[0], Size)) then
      Exit(FLast);
    Retire(FNext);
    var Frame := FPool.Reserve(Width * Height * 4);
    if Frame = nil then
      Exit;
    var Output := (Frame as TSurface).Buffer;
    var Prior: TVulkanBuffer := nil;
    if Previous <> nil then
    begin
      if not (Previous is TSurface) then
        Exit;
      Prior := (Previous as TSurface).Buffer;
      if (Prior.Owner <> Output.Owner) or (Prior.Size <> Output.Size) then
        Exit;
    end;
    if (FInput = nil) or (FInput.Size < UInt64(FSize)) then
    begin
      for var I := 0 to High(FSlots) do
        Retire(I);
      FreeAndNil(FInput);
      var Capacity := (FSize + $FFFF) and not $FFFF;
      if Cardinal(Capacity) > FPool.FDevice.Properties.limits.maxStorageBufferRange then
        Capacity := FSize;
      FInput := FPool.FDevice.CreateBuffer(Capacity, vbkDevice);
      for var I := 0 to High(FSlots) do
      begin
        FreeAndNil(FSlots[I].Upload);
        FSlots[I].Upload := FPool.FDevice.CreateBuffer(Capacity, vbkUpload);
        FKernel.Bind(I, 1, FInput);
      end;
      Changed := 1;
      FRegions[0].srcOffset := 0;
      FRegions[0].dstOffset := 0;
      FRegions[0].Size := FSize;
    end;
    FKernel.ActiveSet := FNext;
    FKernel.Bind(FNext, 0, Output);
    var Cmd := FSlots[FNext].Commands;
    var Upload := FSlots[FNext].Upload;
    Cmd.Start;
    // All producers, readbacks and consumers submit on this device's
    // single queue. Order the shared input against the preceding scanout.
    Cmd.FullBarrier;
    if Changed > 0 then
    begin
      for var I := 0 to Changed - 1 do
      begin
        var Offset := Integer(FRegions[I].srcOffset);
        Move(FPending[Offset], Upload.Data[Offset], FRegions[I].Size);
      end;
      Upload.Flush(0, FSize);
      Cmd.Copy(Upload, FInput, System.Copy(FRegions, 0, Changed));
    end;
    if Prior <> nil then
      Cmd.Copy(Prior, Output, 0, 0, Prior.Size);
    Cmd.FullBarrier;
    Cmd.Dispatch(FKernel, (Width + 7) div 8, (Height + 7) div 8, 1, Params, Size);
    Cmd.FullBarrier;
    FSlots[FNext].Frame := Frame;
    FSlots[FNext].Prior := Previous;
    Cmd.Submit;
    FNext := (FNext + 1) mod Length(FSlots);
    var Old := FResident;
    FResident := FPending;
    FPending := Old;
    FResidentSize := FSize;
    FSize := 0;
    FLast := nil;
    if Previous = nil then
    begin
      FLast := Frame;
      FLastWidth := Width;
      FLastHeight := Height;
      if Size > 0 then
        Move(Params, FParams[0], Size);
    end;
    Result := Frame;
  except
    on EVulkanError do
      FDisabled := True;
  end;
end;

function CreatePackedScanout(AdapterLUID: UInt64; const Source: string; PushSize: Integer; Shared: TVulkanScanout): IEmulationScanout;
begin
  Result := nil;
  if AdapterLUID = 0 then
    Exit;
  try
    Result := TPackedScanout.Create(AdapterLUID, Source, PushSize, Shared);
  except
    // An unsupported device or shader leaves the core's software renderer active.
    on Exception do
      Exit;
  end;
end;
{$ENDIF}

end.

