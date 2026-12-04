unit C64.Media;

interface

uses
  System.SysUtils;

const
  C64MaxImageSize = 32 * 1024 * 1024;
  C64Extensions: TArray<string> = ['.c64', '.prg', '.d64', '.d81', '.g64', '.z64', '.t64', '.tap', '.crt'];
  C64OpenROMNames: array[0..2] of string =
    ('basic_generic.rom', 'kernal_generic.rom', 'chargen_openroms.rom');
  C64CommodoreROMNames: array[0..2] of string =
    ('basic-901226-01.bin', 'kernal-901227-03.bin', 'chargen-901225-01.bin');
  C64FirmwareSizes: array[0..2] of Integer = ($2000, $2000, $1000);

type
  TC64MediaKind = (Boot, ProgramFile, Disk, Disk1581, TapeFiles, TapePulses, Cartridge, DiskGCR);

  TC64Firmware = array[0..2] of TBytes;

  TC64File = record
    Name: AnsiString;
    Address: Word;
    Data: TBytes;
    Blocks: Integer;
    class function DecodePRG(const Image: TBytes): TC64File; static;
    function RunCommand: AnsiString;
  end;

  TC64Media = class
  private
    FKind: TC64MediaKind;
    FFiles: TArray<TC64File>;
    FImage, FDiskImage: TBytes;
    FPhysicalDrive: Boolean;
    FDiskName: AnsiString;
    FTapeVersion, FCartridgeType: Integer;
    FCartLow, FCartHigh: array[0..63] of TBytes;
    FGame, FExrom: Boolean;
    procedure ReadDisk(const Data: TBytes);
    procedure ReadTapeFiles(const Data: TBytes);
    procedure ReadCartridge(const Data: TBytes);
  public
    constructor Create(Kind: TC64MediaKind; const Data: TBytes; PhysicalDrive: Boolean = False);
    function DiskDirectory(Address: Word; out Image: TC64File): Boolean;
    function FindFile(const Name: AnsiString; out Image: TC64File): Boolean;
    function InitialCommand: AnsiString;
    function NextTapePulse(var Offset: Integer): Integer;
    function CartridgeRead(HighROM: Boolean; Bank, Offset: Integer): Byte;
    property Kind: TC64MediaKind read FKind;
    property DiskImage: TBytes read FDiskImage;
    property TapeData: TBytes read FImage;
    property CartridgeType: Integer read FCartridgeType;
    property Game: Boolean read FGame;
    property Exrom: Boolean read FExrom;
  end;

function C64ImageKind(const Extension: string; const Prefix: TBytes; Size: Int64; out Kind: TC64MediaKind): Boolean;

function C64DiskSectors(Size: Int64): Integer;

function DecodeC64ZipCode(const Parts: array of TBytes): TBytes;

implementation

uses
  System.Classes;

function LE16(const Data: TBytes; Offset: Integer): Word;
begin
  Result := Data[Offset] or (Word(Data[Offset + 1]) shl 8);
end;

function LE32(const Data: TBytes; Offset: Integer): Cardinal;
begin
  Result := LE16(Data, Offset) or (Cardinal(LE16(Data, Offset + 2)) shl 16);
end;

function BE16(const Data: TBytes; Offset: Integer): Word;
begin
  Result := (Word(Data[Offset]) shl 8) or Data[Offset + 1];
end;

function BE32(const Data: TBytes; Offset: Integer): Cardinal;
begin
  Result := (Cardinal(BE16(Data, Offset)) shl 16) or BE16(Data, Offset + 2);
end;

function HasMagic(const Data: TBytes; Offset: Integer; const Magic: AnsiString): Boolean;
begin
  Result := (Length(Data) - Offset >= Length(Magic)) and
    CompareMem(@Data[Offset], @Magic[1], Length(Magic));
end;

function SectorsOnTrack(Track: Integer): Integer;
begin
  case Track of
    1..17:
      Result := 21;
    18..24:
      Result := 19;
    25..30:
      Result := 18;
  else
    Result := 17;
  end;
end;

function DecodeC64ZipCode(const Parts: array of TBytes): TBytes;
const
  FirstTrack: array[0..5] of Integer = (1, 9, 17, 26, 36, 41);
var
  TrackOffsets: array[1..41] of Integer;
  Seen: TBytes;
begin
  if not (Length(Parts) in [4, 5]) then
    raise EReadError.Create('Incomplete C64 ZipCode disk image.');
  TrackOffsets[1] := 0;
  for var Track := 1 to 40 do
    TrackOffsets[Track + 1] := TrackOffsets[Track] + SectorsOnTrack(Track);
  var SectorCount := TrackOffsets[FirstTrack[Length(Parts)]];
  SetLength(Result, SectorCount * 256);
  SetLength(Seen, SectorCount);
  for var Part := 0 to High(Parts) do
  begin
    var Data := Parts[Part];
    if Data = nil then
      raise EReadError.Create('Incomplete C64 ZipCode disk image.');
    var Offset := 2;
    if Part = 0 then
      Offset := 4;
    if (Length(Data) <= Offset) or
      ((Part = 0) and (LE16(Data, 0) <> $03FE)) or
      ((Part <> 0) and (LE16(Data, 0) <> $0400)) then
      raise EReadError.Create('Invalid C64 ZipCode disk image.');
    while Offset < Length(Data) do
    begin
      if Length(Data) - Offset < 3 then
        raise EReadError.Create('Invalid C64 ZipCode disk image.');
      var Track := Data[Offset] and $3F;
      var Mode := Data[Offset] shr 6;
      var Sector := Data[Offset + 1];
      Inc(Offset, 2);
      if (Track < FirstTrack[Part]) or (Track >= FirstTrack[Part + 1]) or
        (Sector >= SectorsOnTrack(Track)) then
        raise EReadError.Create('Invalid C64 ZipCode disk image.');
      var Index := TrackOffsets[Track] + Sector;
      if Seen[Index] <> 0 then
        raise EReadError.Create('Invalid C64 ZipCode disk image.');
      Seen[Index] := 1;
      var Output := Index * 256;
      case Mode of
        0:
          begin
            if Length(Data) - Offset < 256 then
              raise EReadError.Create('Invalid C64 ZipCode disk image.');
            Move(Data[Offset], Result[Output], 256);
            Inc(Offset, 256);
          end;
        1:
          begin
            FillChar(Result[Output], 256, Data[Offset]);
            Inc(Offset);
          end;
        2:
          begin
            if Length(Data) - Offset < 2 then
              raise EReadError.Create('Invalid C64 ZipCode disk image.');
            var Limit := Offset + 2 + Data[Offset];
            var Marker := Data[Offset + 1];
            Inc(Offset, 2);
            if Limit > Length(Data) then
              raise EReadError.Create('Invalid C64 ZipCode disk image.');
            var Written := 0;
            while Offset < Limit do
            begin
              var Value := Data[Offset];
              var Count := 1;
              Inc(Offset);
              if Value = Marker then
              begin
                if Limit - Offset < 2 then
                  raise EReadError.Create('Invalid C64 ZipCode disk image.');
                Count := Data[Offset];
                Value := Data[Offset + 1];
                Inc(Offset, 2);
              end;
              if (Count = 0) or (Written + Count > 256) then
                raise EReadError.Create('Invalid C64 ZipCode disk image.');
              FillChar(Result[Output + Written], Count, Value);
              Inc(Written, Count);
            end;
            if Written <> 256 then
              raise EReadError.Create('Invalid C64 ZipCode disk image.');
          end;
      else
        raise EReadError.Create('Invalid C64 ZipCode disk image.');
      end;
    end;
  end;
  for var Present in Seen do
    if Present = 0 then
      raise EReadError.Create('Incomplete C64 ZipCode disk image.');
end;

function C64DiskSectors(Size: Int64): Integer;
begin
  for var Tracks := 35 to 42 do
  begin
    Result := 683 + (Tracks - 35) * 17;
    if (Size = Result * 256) or (Size = Result * 257) then
      Exit;
  end;
  Result := 0;
end;

function C64ImageKind(const Extension: string; const Prefix: TBytes; Size: Int64; out Kind: TC64MediaKind): Boolean;
begin
  Result := False;
  if (Size <= 0) or (Size > C64MaxImageSize) then
    Exit;
  if SameText(Extension, '.prg') then
  begin
    Kind := TC64MediaKind.ProgramFile;
    Exit((Size > 2) and (Length(Prefix) >= 2) and (LE16(Prefix, 0) + Size - 2 <= $10000));
  end;
  if SameText(Extension, '.d64') then
  begin
    Kind := TC64MediaKind.Disk;
    Exit(C64DiskSectors(Size) <> 0);
  end;
  if SameText(Extension, '.g64') then
  begin
    Kind := TC64MediaKind.DiskGCR;
    Exit((Size >= 20) and HasMagic(Prefix, 0, 'GCR-1541'));
  end;
  if SameText(Extension, '.d81') then
  begin
    Kind := TC64MediaKind.Disk1581;
    Exit((Size = 819200) or (Size = 822400));
  end;
  if SameText(Extension, '.t64') then
  begin
    Kind := TC64MediaKind.TapeFiles;
    Exit((Size >= 64) and (HasMagic(Prefix, 0, 'C64 tape image') or HasMagic(Prefix, 0, 'C64S tape ')));
  end;
  if SameText(Extension, '.tap') then
  begin
    Kind := TC64MediaKind.TapePulses;
    Exit((Size > 20) and HasMagic(Prefix, 0, 'C64-TAPE-RAW'));
  end;
  if SameText(Extension, '.crt') then
  begin
    Kind := TC64MediaKind.Cartridge;
    Exit((Size >= $50) and HasMagic(Prefix, 0, 'C64 CARTRIDGE   '));
  end;
  if SameText(Extension, '.c64') then
  begin
    Kind := TC64MediaKind.Boot;
    Exit((Size <= 32) and HasMagic(Prefix, 0, 'C64'));
  end;
end;

class function TC64File.DecodePRG(const Image: TBytes): TC64File;
begin
  if Length(Image) <= 2 then
    raise EReadError.Create('Invalid C64 program.');
  Result.Address := LE16(Image, 0);
  if Integer(Result.Address) + Length(Image) - 2 > $10000 then
    raise EReadError.Create('Invalid C64 program.');
  Result.Name := '*';
  Result.Blocks := 0;
  Result.Data := Copy(Image, 2);
end;

function TC64File.RunCommand: AnsiString;
begin
  if Address = $0801 then
    Result := 'RUN'
  else
    Result := AnsiString('SYS' + IntToStr(Address));
end;

function MediaName(const Data: TBytes; Offset: Integer): AnsiString;
begin
  SetLength(Result, 16);
  Move(Data[Offset], Result[1], 16);
  while (Length(Result) > 0) and (Byte(Result[Length(Result)]) in [0, $20, $A0]) do
    SetLength(Result, Length(Result) - 1);
end;

procedure TC64Media.ReadDisk(const Data: TBytes);
var
  SectorCount: Integer;
  Seen: TBytes;

  function SectorOffset(Track, Sector: Integer): Integer;
  begin
    if (Track <= 0) or (Track > 80) then
      raise EReadError.Create('Invalid C64 disk sector.');
    var Index := 0;
    for var Current := 1 to Track do
    begin
      var Count: Integer;
      if FKind = TC64MediaKind.Disk1581 then
        Count := 40
      else
        Count := SectorsOnTrack(Current);
      if Current = Track then
      begin
        if Sector >= Count then
          raise EReadError.Create('Invalid C64 disk sector.');
        Inc(Index, Sector);
      end
      else
        Inc(Index, Count);
    end;
    if Index >= SectorCount then
      raise EReadError.Create('Invalid C64 disk sector.');
    Result := Index * 256;
  end;

  function ReadFile(Track, Sector: Integer): TBytes;
  begin
    var Buffer := TBytesStream.Create;
    try
      var FileSeen: TBytes;
      SetLength(FileSeen, SectorCount);
      while Track <> 0 do
      begin
        var Offset := SectorOffset(Track, Sector);
        if FileSeen[Offset div 256] <> 0 then
          raise EReadError.Create('Circular C64 disk sector chain.');
        FileSeen[Offset div 256] := 1;
        Track := Data[Offset];
        Sector := Data[Offset + 1];
        var Count := 254;
        if Track = 0 then
          Count := Sector - 1;
        if Count < 0 then
          raise EReadError.Create('Invalid C64 disk sector.');
        Buffer.WriteBuffer(Data[Offset + 2], Count);
      end;
      Result := Copy(Buffer.Bytes, 0, Buffer.Size);
    finally
      Buffer.Free;
    end;
  end;

begin
  if FKind = TC64MediaKind.Disk1581 then
    SectorCount := 3200
  else
    SectorCount := C64DiskSectors(Length(Data));
  if (SectorCount = 0) or (Length(Data) < SectorCount * 256) then
    raise EReadError.Create('Invalid C64 disk size.');
  SetLength(Seen, SectorCount);
  var Track := 18;
  var Sector := 1;
  if FKind = TC64MediaKind.Disk1581 then
  begin
    Track := 40;
    Sector := 3;
  end;
  var HeaderOffset := SectorOffset(Track, 0);
  if FKind = TC64MediaKind.Disk1581 then
    FDiskName := MediaName(Data, HeaderOffset + 4)
  else
    FDiskName := MediaName(Data, HeaderOffset + $90);
  while Track <> 0 do
  begin
    var Offset := SectorOffset(Track, Sector);
    if Seen[Offset div 256] <> 0 then
      raise EReadError.Create('Circular C64 disk sector chain.');
    Seen[Offset div 256] := 1;
    Track := Data[Offset];
    Sector := Data[Offset + 1];
    for var Index := 0 to 7 do
    begin
      var Entry := Offset + Index * 32 + 2;
      if (Data[Entry] and $87 <> $82) or (Data[Entry + 1] = 0) then
        Continue;
      try
        var FileImage := TC64File.DecodePRG(ReadFile(Data[Entry + 1], Data[Entry + 2]));
        FileImage.Name := MediaName(Data, Entry + 3);
        FileImage.Blocks := LE16(Data, Entry + 28);
        FFiles := FFiles + [FileImage];
        if FPhysicalDrive then
          Exit;
      except
        on E: EReadError do
          Continue;
      end;
    end;
  end;
end;

procedure TC64Media.ReadTapeFiles(const Data: TBytes);
begin
  if Length(Data) < $40 then
    raise EReadError.Create('Invalid C64 tape image.');
  var Entries := LE16(Data, $22);
  if Entries > (Length(Data) - $40) div 32 then
    raise EReadError.Create('Invalid C64 tape directory.');
  for var Index := 0 to Entries - 1 do
  begin
    var Entry := $40 + Index * 32;
    if (Data[Entry] <> 1) or ((Data[Entry + 1] <> 1) and (Data[Entry + 1] and 7 <> 2)) then
      Continue;
    var Offset := LE32(Data, Entry + 8);
    var FileImage: TC64File;
    FileImage.Address := LE16(Data, Entry + 2);
    var EndAddress := LE16(Data, Entry + 4);
    var Count := Integer(EndAddress) - FileImage.Address;
    if (Offset > Cardinal(Length(Data))) or (Count <= 0) or
      (Count > Length(Data) - Integer(Offset)) then
      Continue;
    FileImage.Name := MediaName(Data, Entry + 16);
    FileImage.Data := Copy(Data, Offset, Count);
    FileImage.Blocks := 0;
    FFiles := FFiles + [FileImage];
  end;
end;

procedure TC64Media.ReadCartridge(const Data: TBytes);
begin
  if (Length(Data) < $40) or not HasMagic(Data, 0, 'C64 CARTRIDGE   ') then
    raise EReadError.Create('Invalid C64 cartridge.');
  var Offset := BE32(Data, $10);
  if (Offset < $40) or (Offset > Cardinal(Length(Data))) then
    raise EReadError.Create('Invalid C64 cartridge header.');
  FCartridgeType := BE16(Data, $16);
  if not (FCartridgeType in [0, 5, 8, 19]) then
    raise EReadError.Create('Unsupported C64 cartridge hardware.');
  FExrom := Data[$18] <> 0;
  FGame := Data[$19] <> 0;
  while Offset < Cardinal(Length(Data)) do
  begin
    if (Cardinal(Length(Data)) - Offset < 16) or not HasMagic(Data, Offset, 'CHIP') then
      raise EReadError.Create('Invalid C64 cartridge bank.');
    var PacketSize := BE32(Data, Offset + 4);
    var Bank := BE16(Data, Offset + 10);
    var Address := BE16(Data, Offset + 12);
    var Count := BE16(Data, Offset + 14);
    if (PacketSize < Cardinal(Count) + 16) or (PacketSize > Cardinal(Length(Data)) - Offset) or
      (Bank > High(FCartLow)) or ((FCartridgeType = 0) and (Bank <> 0)) then
      raise EReadError.Create('Invalid C64 cartridge bank.');
    if (Address = $8000) and ((Count = $2000) or (Count = $4000)) then
    begin
      FCartLow[Bank] := Copy(Data, Offset + 16, $2000);
      if Count = $4000 then
        FCartHigh[Bank] := Copy(Data, Offset + 16 + $2000, $2000);
    end
    else if ((Address = $A000) or (Address = $E000)) and (Count = $2000) then
      FCartHigh[Bank] := Copy(Data, Offset + 16, $2000)
    else
      raise EReadError.Create('Invalid C64 cartridge bank.');
    Inc(Offset, PacketSize);
  end;
  if (FCartLow[0] = nil) and (FCartHigh[0] = nil) then
    raise EReadError.Create('Invalid C64 cartridge bank.');
end;

constructor TC64Media.Create(Kind: TC64MediaKind; const Data: TBytes; PhysicalDrive: Boolean);
begin
  inherited Create;
  FKind := Kind;
  FPhysicalDrive := PhysicalDrive;
  FGame := True;
  FExrom := True;
  case Kind of
    TC64MediaKind.ProgramFile:
      FFiles := [TC64File.DecodePRG(Data)];
    TC64MediaKind.Disk:
      begin
        FDiskImage := Data;
        try
          ReadDisk(Data);
        except
          on E: EReadError do
            if not FPhysicalDrive then
              raise;
        end;
      end;
    TC64MediaKind.DiskGCR:
      FDiskImage := Data;
    TC64MediaKind.Disk1581:
      ReadDisk(Data);
    TC64MediaKind.TapeFiles:
      ReadTapeFiles(Data);
    TC64MediaKind.TapePulses:
      begin
        if Length(Data) <= 20 then
          raise EReadError.Create('Invalid C64 tape image.');
        FTapeVersion := Data[12];
        if (FTapeVersion > 1) or (LE32(Data, 16) <> Cardinal(Length(Data) - 20)) then
          raise EReadError.Create('Unsupported C64 tape image.');
        FImage := Copy(Data, 20);
        var Offset := 0;
        while Offset < Length(FImage) do
          if NextTapePulse(Offset) <= 0 then
            raise EReadError.Create('Invalid C64 tape pulse.');
      end;
    TC64MediaKind.Cartridge:
      ReadCartridge(Data);
  end;
  if (Kind = TC64MediaKind.TapeFiles) and (Length(FFiles) = 0) then
    raise EReadError.Create('No usable programs were found in the C64 image.');
end;

function TC64Media.DiskDirectory(Address: Word; out Image: TC64File): Boolean;
var
  Output: TBytesStream;

  procedure AddLine(Line: Word; const Content: AnsiString);
  begin
    var NextAddress: Word := Address + Output.Size + Length(Content) + 5;
    Output.WriteBuffer(NextAddress, SizeOf(NextAddress));
    Output.WriteBuffer(Line, SizeOf(Line));
    if Content <> '' then
      Output.WriteBuffer(Content[1], Length(Content));
    var Terminator: Byte := 0;
    Output.WriteBuffer(Terminator, SizeOf(Terminator));
  end;

begin
  Result := FKind in [TC64MediaKind.Disk, TC64MediaKind.Disk1581];
  if not Result then
    Exit;
  Output := TBytesStream.Create;
  try
    AddLine(0, #$12 + '"' + FDiskName + '"');
    for var FileImage in FFiles do
      AddLine(FileImage.Blocks, '"' + FileImage.Name + '" PRG');
    var EndOfListing: Word := 0;
    Output.WriteBuffer(EndOfListing, SizeOf(EndOfListing));
    Image.Address := Address;
    Image.Data := Copy(Output.Bytes, 0, Output.Size);
  finally
    Output.Free;
  end;
end;

function TC64Media.FindFile(const Name: AnsiString; out Image: TC64File): Boolean;
begin
  var Pattern := Name;
  if Copy(Pattern, 1, 2) = '0:' then
    Delete(Pattern, 1, 2);
  var Qualifier := Pos(AnsiString(','), Pattern);
  if Qualifier > 0 then
    SetLength(Pattern, Qualifier - 1);
  var Wildcard := Pos(AnsiString('*'), Pattern) <> 0;
  for var Candidate in FFiles do
  begin
    var Match := True;
    for var Index := 1 to Length(Pattern) do
    begin
      if Pattern[Index] = '*' then
        Break;
      if (Index > Length(Candidate.Name)) or
        ((Pattern[Index] <> '?') and (Pattern[Index] <> Candidate.Name[Index])) then
      begin
        Match := False;
        Break;
      end;
    end;
    if Match and ((Length(Pattern) = Length(Candidate.Name)) or Wildcard) then
    begin
      Image := Candidate;
      Exit(True);
    end;
  end;
  Result := False;
end;

function TC64Media.InitialCommand: AnsiString;
begin
  Result := '';
  if Length(FFiles) <> 0 then
    Result := FFiles[0].RunCommand
  else if (FKind = TC64MediaKind.DiskGCR) or ((FKind = TC64MediaKind.Disk) and FPhysicalDrive) then
    Result := 'RUN'
  else if FKind = TC64MediaKind.TapePulses then
    Result := 'LOAD"",1';
end;

function TC64Media.NextTapePulse(var Offset: Integer): Integer;
begin
  Result := 0;
  if Offset >= Length(FImage) then
    Exit;
  Result := Integer(FImage[Offset]) * 8;
  Inc(Offset);
  if Result <> 0 then
    Exit;
  if FTapeVersion = 0 then
    Exit(2048);
  if Length(FImage) - Offset < 3 then
  begin
    Offset := Length(FImage);
    Exit;
  end;
  Result := LE16(FImage, Offset) or (Integer(FImage[Offset + 2]) shl 16);
  Inc(Offset, 3);
end;

function TC64Media.CartridgeRead(HighROM: Boolean; Bank, Offset: Integer): Byte;
begin
  Result := $FF;
  if HighROM then
  begin
    if FCartHigh[Bank] <> nil then
      Result := FCartHigh[Bank][Offset];
  end
  else if FCartLow[Bank] <> nil then
    Result := FCartLow[Bank][Offset];
end;

end.

