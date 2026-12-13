unit Naomi.DIMM;

{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Classes, Core.CD.Disc, DC.Disc, DC.Holly,
  Core.Snapshots, Naomi.DES, Naomi.Layout, Core.Storage, Naomi.M2;

type
  TNaomiDIMM = class(TG1Device)
  private
    FPIO, FDMA: Cardinal;
    FCount: Word;
    FM2: TNaomiM2;
    FM2Checked: Boolean;
    FImage: TCDDisc;
    FDisc: TDCDisc;
    FCipher: TNaomiDES;
    FStart: Integer;
    FSize, FMask: Cardinal;
    FPages: TArray<TBytes>;
    procedure DetectM2;
    function ReadM2Word(Address: Cardinal): Word;
    procedure InitPages;
    function Page(Index: Integer): PByte;
  public
    const
      MaxImageSize = TNaomiLayout.MaxSize;
    constructor CreateMapped(const Layout: TNaomiLayout; const Storage: IStorage; out Identity: TBytes);
    constructor CreateRaw(Input: TStream; out Identity: TBytes);
    constructor Create(Image: TCDDisc; const Pic: TBytes);
    destructor Destroy; override;
    procedure CopyData(Offset: Cardinal; Dest: PByte; Count: Cardinal);
    function Read(Offset: Cardinal; Size: Integer): Cardinal; override;
    procedure Write(Offset, Value: Cardinal; Size: Integer); override;
    function DMARead(Dest: PByte; Count: Cardinal): Integer; override;
    procedure SerializeState(Archive: TStateArchive);
    procedure Reset;
    property Size: Cardinal read FSize;
  end;

implementation

uses
  System.Hash, Media.CRC32;

const
  PageSize = 65536;

constructor TNaomiDIMM.Create(Image: TCDDisc; const Pic: TBytes);
begin
  inherited Create;
  FImage := Image;
  if ((Length(Pic) <> $50) and (Length(Pic) < $800)) or not Image.HighDensity then
    raise EReadError.Create('Invalid NAOMI GD-ROM or PIC');
  FDisc := TDCDisc.Create(Image);
  // The compact PIC response table stores the same key and filename
  // as the full microcontroller dump, without the instruction bytes.
  var Compact := Length(Pic) = $50;
  var Key: UInt64;
  if Compact then
    Key := UInt64(Pic[$29]) shl 56
  else
    Key := UInt64(Pic[$7A0]) shl 56;
  for var I := 0 to 6 do
    if Compact then
      Key := Key or (UInt64(Pic[$31 + I]) shl (I * 8))
    else
      Key := Key or (UInt64(Pic[$780 + I * 2]) shl (I * 8));
  var Name := '';
  for var I := 0 to 13 do
  begin
    var Ch: Byte;
    if Compact then
      Ch := Pic[33 - (I div 7) * 8 + I mod 7]
    else
      Ch := Pic[$7C0 + (I div 7) * $20 + (I mod 7) * 2];
    if Ch = 0 then
      Break;
    Name := Name + Char(Ch);
  end;
  FCipher.Init(Key);
  if not FDisc.FindFile(Name, FStart, FSize) then
    raise EReadError.Create('NAOMI GD-ROM does not match PIC');
  if FSize = $100 then
  begin
    var Descriptor := FDisc.ReadFile(Name, 256);
    if Length(Descriptor) <> 256 then
      raise EReadError.Create('Invalid NAOMI DIMM image');
    Name := '';
    for var I := $C0 to $DF do
    begin
      if Descriptor[I] = 0 then
        Break;
      Name := Name + Char(Descriptor[I]);
    end;
    if not FDisc.FindFile(Name, FStart, FSize) then
      raise EReadError.Create('Missing NAOMI DIMM image');
  end;
  if (FSize < $1000) or (FSize > MaxImageSize) or (FStart < 0) or
    (Int64(FStart) + (FSize + 2047) div 2048 > Image.LeadOut) then
    raise EReadError.Create('Invalid NAOMI DIMM image');
  InitPages;
  if not ValidNaomiBoardID(Page(0)) then
    raise EReadError.Create('Invalid NAOMI DIMM header');
end;

procedure TNaomiDIMM.InitPages;
begin
  var Capacity := PageSize;
  while Cardinal(Capacity) < FSize do
    Capacity := Capacity * 2;
  FMask := Capacity - 1;
  SetLength(FPages, Capacity div PageSize);
end;

// A DAT already contains decrypted, bus-ordered data. Keep it in pages so
// the source stream can close and the last page can be safely zero-padded.
constructor TNaomiDIMM.CreateRaw(Input: TStream; out Identity: TBytes);
begin
  inherited Create;
  if (Input.Size < $1000) or (Input.Size > MaxImageSize) then
    raise EReadError.Create('Invalid NAOMI DIMM image');
  FSize := Input.Size;
  InitPages;
  Input.Position := 0;
  var Hash := THashSHA2.Create;
  var Left := FSize;
  for var I := 0 to High(FPages) do
  begin
    TStorage.CheckReadCancelled;
    if Left = 0 then
      Break;
    var N := Cardinal(PageSize);
    if N > Left then
      N := Left;
    SetLength(FPages[I], PageSize);
    Input.ReadBuffer(FPages[I][0], N);
    if (I = 0) and not ValidNaomiBoardID(@FPages[I][0]) then
      raise EReadError.Create('Invalid NAOMI DIMM header');
    Hash.Update(FPages[I][0], N);
    Dec(Left, N);
  end;
  Identity := Hash.HashAsBytes;
end;

constructor TNaomiDIMM.CreateMapped(const Layout: TNaomiLayout; const Storage: IStorage; out Identity: TBytes);
begin
  inherited Create;
  if (Layout.Size < $1000) or (Layout.Size > MaxImageSize) then
    raise EReadError.Create('Invalid NAOMI DIMM image');
  FSize := Layout.Size;
  InitPages;
  for var I := 0 to Integer((FSize - 1) div PageSize) do
  begin
    TStorage.CheckReadCancelled;
    SetLength(FPages[I], PageSize);
    FillChar(FPages[I][0], PageSize, $FF);
  end;

  for var Part in Layout.Parts do
  begin
    TStorage.CheckReadCancelled;
    var Pos := Part.Offset;
    var Left := Part.Size;
    var Limit := Int64(Pos) + Left;
    if Part.Mode = cmLane then
      Limit := Limit + Left - 2;
    if (Left = 0) or (Limit > FSize) or
      ((Part.Mode = cmLane) and (Odd(Pos) or Odd(Left))) or
      ((Part.Mode = cmCopy) and (Int64(Part.Value) + Left > FSize)) then
      raise EReadError.Create('Invalid NAOMI DIMM image');
    if Part.Mode = cmBlank then
      Continue;
    var Input: TStream := nil;
    var Data: TBytes := nil;
    if Part.Mode <> cmCopy then
      if Part.Archive <> nil then
        Input := Part.Archive.OpenRead(Part.Index)
      else
        Input := Storage.OpenRead(Part.Name);
    try
      if (Input <> nil) and (Input.Size <> Left) then
        InvalidNaomiFile(Part.Name);
      if Part.Verify then
      begin
        SetLength(Data, Left);
        Input.ReadBuffer(Data[0], Left);
        if CRC32(Data) <> Part.Value then
          InvalidNaomiFile(Part.Name);
      end;
      while Left > 0 do
      begin
        TStorage.CheckReadCancelled;
        var Dest: PByte := @FPages[Pos div PageSize][Pos mod PageSize];
        var N := Cardinal(PageSize) - Pos mod PageSize;
        if Part.Mode = cmLane then
        begin
          // The two ROMs drive alternate 16-bit lanes of a 32-bit bus.
          N := ((N + 2) div 4) * 2;
          if N > Left then
            N := Left;
          for var J := 0 to Integer(N div 2) - 1 do
            PWord(Dest + J * 4)^ := PWord(@Data[Part.Size - Left + Cardinal(J * 2)])^;
          Inc(Pos, N * 2);
        end
        else
        begin
          if N > Left then
            N := Left;
          if Part.Mode = cmCopy then
            CopyData(Part.Value + Part.Size - Left, Dest, N)
          else if Part.Verify then
            Move(Data[Part.Size - Left], Dest^, N)
          else
            Input.ReadBuffer(Dest^, N);
          Inc(Pos, N);
        end;
        Dec(Left, N);
      end;
    finally
      Input.Free;
    end;
  end;
  if not ValidNaomiBoardID(@FPages[0][0]) then
    raise EReadError.Create('Invalid NAOMI DIMM header');
  // Hash the assembled bus data so equivalent lists and flat dumps share saves.
  var Hash := THashSHA2.Create;
  var Left := FSize;
  for var I := 0 to Integer((FSize - 1) div PageSize) do
  begin
    TStorage.CheckReadCancelled;
    var N := Cardinal(PageSize);
    if N > Left then
      N := Left;
    Hash.Update(FPages[I][0], N);
    Dec(Left, N);
  end;
  Identity := Hash.HashAsBytes;
end;

destructor TNaomiDIMM.Destroy;
begin
  FM2.Free;
  FDisc.Free;
  FImage.Free;
  inherited;
end;

function TNaomiDIMM.Page(Index: Integer): PByte;
begin
  if FPages[Index] = nil then
  begin
    TStorage.CheckReadCancelled;
    var Data: TBytes;
    SetLength(Data, PageSize);
    var Count := 0;
    while (Count < PageSize) and (Cardinal(Index * PageSize + Count) < FSize) do
    begin
      if not FDisc.ReadData(FStart + (Index * PageSize + Count) div 2048, @Data[Count]) then
        raise EReadError.Create('NAOMI GD-ROM read failed');
      Inc(Count, 2048);
    end;
    if Count <> 0 then
      FCipher.Decrypt(@Data[0], Count);
    FPages[Index] := Data;
  end;
  Result := @FPages[Index][0];
end;

procedure TNaomiDIMM.CopyData(Offset: Cardinal; Dest: PByte; Count: Cardinal);
begin
  while Count > 0 do
  begin
    Offset := Offset and FMask;
    var Pos := Offset mod PageSize;
    var N := PageSize - Pos;
    if N > Count then
      N := Count;
    Move(Page(Offset div PageSize)[Pos], Dest^, N);
    Inc(Dest, N);
    Inc(Offset, N);
    Dec(Count, N);
  end;
end;

// The program ROM is the same at offset zero in a flat dump and
// in a chip set. Identify it on the first protected access only.
procedure TNaomiDIMM.DetectM2;
begin
  if FM2Checked or (FDisc <> nil) then
    Exit;
  for var Megabytes in [2, 4, 8] do
  begin
    var N := Cardinal(Megabytes) shl 20;
    if N > FSize then
      Break;
    var Data: TBytes;
    SetLength(Data, N);
    CopyData(0, @Data[0], N);
    var Key: Cardinal;
    if TNaomiM2.Lookup(CRC32(Data), Key) then
    begin
      FM2 := TNaomiM2.Create(Key, ReadM2Word);
      Break;
    end;
  end;
  FM2Checked := True;
end;

function TNaomiDIMM.ReadM2Word(Address: Cardinal): Word;
begin
  if Address >= FSize div 2 then
    Exit($FFFF);
  var Offset := Address * 2;
  var P := Page(Offset div PageSize) + (Offset mod PageSize);
  Result := (Word(P[0]) shl 8) or P[1];
end;

procedure TNaomiDIMM.Reset;
begin
  if FM2 <> nil then
    FM2.Reset;
  FPIO := 0;
  FDMA := 0;
  FCount := 0;
end;

function TNaomiDIMM.Read(Offset: Cardinal; Size: Integer): Cardinal;
begin
  case Offset of
    $00:
      Result := FPIO shr 16;
    $04:
      Result := Word(FPIO);
    $08:
      begin
        if (FPIO = $4001FFFE) and (FM2 <> nil) then
          Exit(FM2.Read);
        Result := 0;
        CopyData(FPIO, @Result, 2);
        if FPIO and $80000000 <> 0 then
          Inc(FPIO, 2);
      end;
    $0C:
      Result := FDMA shr 16;
    $10:
      Result := Word(FDMA);
    $14:
      Result := FCount;
    $4C:
      Result := $7FFF;
  else
    Result := $FFFF;
  end;
end;

procedure TNaomiDIMM.Write(Offset, Value: Cardinal; Size: Integer);
begin
  case Offset of
    $00:
      FPIO := Word(FPIO) or (Value shl 16);
    $04:
      FPIO := (FPIO and $FFFF0000) or Word(Value);
    $08:
      if FPIO and $40000000 <> 0 then
      begin
        DetectM2;
        if FM2 <> nil then
          FM2.Write(FPIO, Word(Value));
      end;
    $0C:
      FDMA := Word(FDMA) or (Value shl 16);
    $10:
      FDMA := (FDMA and $FFFF0000) or Word(Value);
    $14:
      FCount := Word(Value);
  end;
end;

function TNaomiDIMM.DMARead(Dest: PByte; Count: Cardinal): Integer;
begin
  CopyData(FDMA, Dest, Count);
  Inc(FDMA, Count);
  Result := Count;
end;

procedure TNaomiDIMM.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(FPIO, SizeOf(FPIO));
  Archive.Field(FDMA, SizeOf(FDMA));
  if Archive.Loading then
    DetectM2;
  if FM2 <> nil then
    FM2.SerializeState(Archive, FCount)
  else
    Archive.Field(FCount, SizeOf(FCount));
end;

end.

