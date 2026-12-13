unit Naomi.Layout;

// Descriptions only. The DIMM assembles these into the same address space
// used by flat dumps. No host paths are taken from cartridge metadata.
{$POINTERMATH ON}
interface

uses
  System.Classes, System.SysUtils, Core.Storage, Core.Archive.Container;

type
  TChipMode = (cmLinear, cmLane, cmCopy, cmBlank);

  TNaomiPart = record
    Name: string;
    Offset, Size, Value: Cardinal; // Value = CRC32 or source address for cmCopy
    Mode: TChipMode;
    Archive: IArchiveContainer;
    Index: Integer;
    Verify: Boolean;
  end;

  TNaomiLayout = record
    const
      MaxSize = 512 * 1024 * 1024;
  public
    Name: string;
    Size: Cardinal;
    Parts: TArray<TNaomiPart>;
    class function Identify(const Storage: IStorage; const Location, Source: string; const Archive: IArchiveContainer; Input: TStream; out Layout: TNaomiLayout): Boolean; static;
  end;

function ValidNaomiBoardID(Data: PByte): Boolean;

function NaomiSibling(const Storage: IStorage; const Location, Name: string): string;

function NaomiArchive(const Storage: IStorage; const Path: string): IArchiveContainer;

procedure InvalidNaomiFile(const Name: string);

implementation

uses
  System.StrUtils, System.IOUtils, Core.CD.Disc, Core.MediaArchive;

type
  TChipInfo = record
    Name: string;
    Offset, Size, Value: Cardinal;
    Mode: TChipMode;
  end;

  TBoardInfo = record
    Name, Parent: string;
    Size: Cardinal;
    First, Count: Integer;
  end;

const
  {$I Naomi.Cartridges.inc}

function ValidNaomiBoardID(Data: PByte): Boolean;
const
  Signature: AnsiString = 'NAOMI';
begin
  // Exclude NAOMI2 and other boards with a common prefix.
  Result := CompareMem(Data, PAnsiChar(Signature), Length(Signature));
  if Result then
    for var I := Length(Signature) to 15 do
      if not (Data[I] in [0, 32]) then
        Exit(False);
end;

procedure InvalidNaomiFile(const Name: string);
begin
  raise EReadError.CreateFmt('Invalid or missing NAOMI file "%s"', [Name]);
end;

function NaomiSibling(const Storage: IStorage; const Location, Name: string): string;
begin
  // CDSibling also resolves case differences and Android document URIs.
  try
    Result := CDSibling(Storage, Location, Name);
  except
    on E: EReadError do
      Result := '';
  end;
end;

function NaomiArchive(const Storage: IStorage; const Path: string): IArchiveContainer;
begin
  var Input := Storage.OpenRead(Path);
  try
    Result := OpenMediaArchive(Input, Path, Storage);
  finally
    Input.Free;
  end;
end;

function ParseHex(const S: string; out Value: Cardinal): Boolean;
begin
  var Hex := S.Trim;
  if Hex.StartsWith('0x', True) then
    Delete(Hex, 1, 2);
  if Hex.StartsWith('$') then
    Delete(Hex, 1, 1);
  Result := (Length(Hex) in [1..8]) and TryStrToUInt('$' + Hex, Value);
end;

function ReadList(const Storage: IStorage; const Location, Source: string; const Archive: IArchiveContainer; Input: TStream; out Layout: TNaomiLayout): Boolean;
begin
  Result := False;
  if (Input.Size < 8) or (Input.Size > 256 * 1024) then
    Exit;
  var Lines := TStringList.Create;
  var Saved := Input.Position;
  try
    Input.Position := 0;
    Lines.LoadFromStream(Input, TEncoding.UTF8);
    Layout := Default(TNaomiLayout);
    Layout.Name := ChangeFileExt(ExtractFileName(Source.Replace('/', PathDelim)), '');
    var Dir := ExtractFilePath(Source.Replace('/', PathDelim));
    var Header := False;
    var TitleAllowed := True;
    for var I := 0 to Lines.Count - 1 do
    begin
      var Line := Lines[I].Trim;
      if (Line = '') or Line.StartsWith('#') or Line.StartsWith(';') or Line.StartsWith('//') then
        Continue;
      if TitleAllowed and not Line.StartsWith('"') then
      begin
        TitleAllowed := False;
        Continue;
      end;
      TitleAllowed := False;
      var Last := PosEx('"', Line, 2);
      if not Line.StartsWith('"') or (Last < 3) or (Length(Layout.Parts) >= 512) then
        Exit;
      var Fields := Copy(Line, Last + 1, MaxInt).Split([',']);
      var Part := Default(TNaomiPart);
      if (Length(Fields) <> 3) or (Fields[0].Trim <> '') or
        not ParseHex(Fields[1], Part.Offset) or not ParseHex(Fields[2], Part.Size) or
        (Part.Size = 0) or (Int64(Part.Offset) + Part.Size > TNaomiLayout.MaxSize) then
        Exit;
      var Limit := Part.Offset + Part.Size;
      for var Other in Layout.Parts do
        if (Part.Offset < Other.Offset + Other.Size) and (Limit > Other.Offset) then
          Exit;
      var FileName := Copy(Line, 2, Last - 2).Replace('\', '/');
      if SameText(FileName, 'null') then
        Part.Mode := cmBlank
      else
      begin
        if FileName.StartsWith('/') or FileName.Contains(':') or FileName.Contains(#0) then
          Exit;
        for var Component in FileName.Split(['/']) do
          if (Component = '') or (Component.TrimRight = '..') then
            Exit;
        if Archive <> nil then
        begin
          Part.Name := Dir + FileName;
          Part.Archive := Archive;
          Part.Index := Archive.FindName(Part.Name);
          if (Part.Index < 0) or (Archive.Entries[Part.Index].Size <> Part.Size) then
            InvalidNaomiFile(FileName);
        end
        else
        begin
          Part.Name := NaomiSibling(Storage, Location, FileName);
          if Part.Name = '' then
            InvalidNaomiFile(FileName);
        end;
        if Part.Offset = 0 then
          Header := True;
      end;
      if Limit > Layout.Size then
        Layout.Size := Limit;
      Layout.Parts := Layout.Parts + [Part];
    end;
    if not Header or (Layout.Size < $1000) then
      Exit;
    // Do not claim other machines' manifests based on their syntax alone.
    for var Part in Layout.Parts do
      if Part.Offset = 0 then
      begin
        var ProgramROM: TStream;
        if Archive <> nil then
          ProgramROM := Archive.OpenRead(Part.Index)
        else
          ProgramROM := Storage.OpenRead(Part.Name);
        try
          if ProgramROM.Size <> Part.Size then
            InvalidNaomiFile(Part.Name);
          var ID: array[0..15] of Byte;
          if ProgramROM.Read(ID, SizeOf(ID)) <> SizeOf(ID) then
            Exit;
          Exit(ValidNaomiBoardID(@ID[0]));
        finally
          ProgramROM.Free;
        end;
      end;
  finally
    Lines.Free;
    Input.Position := Saved;
  end;
end;

function ChipIndex(const Archive: IArchiveContainer; const Chip: TChipInfo): Integer;
begin
  Result := -1;
  for var I := 0 to Archive.Count - 1 do
  begin
    var Item := Archive.Entries[I];
    if Item.IsDirectory or (Item.Size <> Chip.Size) then
      Continue;
    if Item.HasCRC then
    begin
      if Item.CRC32 = Chip.Value then
        Exit(I);
    end
    else if SameText(ExtractFileName(Item.Name.Replace('/', PathDelim)), Chip.Name) then
      Exit(I);
  end;
end;

function FindBoard(const Source: string; const Archive: IArchiveContainer): Integer;
begin
  Result := -1;
  var Base := ExtractFileName(Source);
  var Stem := ChangeFileExt(Base, '');
  // Prefer the requested revision in merged archives. A renamed archive
  // can still be identified by the checksum of its program ROM.
  for var I := 0 to High(Boards) do
  begin
    var Boot := Chips[Boards[I].First];
    if Archive = nil then
    begin
      if SameText(Base, Boot.Name) then
        Exit(I);
    end
    else if SameText(Stem, Boards[I].Name) and (ChipIndex(Archive, Boot) >= 0) then
      Exit(I);
  end;
  if Archive = nil then
    Exit;
  for var J := 0 to Archive.Count - 1 do
  begin
    var Entry := Archive.Entries[J];
    if Entry.IsDirectory or (Entry.Size < $100000) or (Entry.Size > $800000) then
      Continue;
    for var I := 0 to High(Boards) do
    begin
      var Boot := Chips[Boards[I].First];
      if (Boot.Size = Entry.Size) and
        ((Entry.HasCRC and (Boot.Value = Entry.CRC32)) or
        (not Entry.HasCRC and SameText(ExtractFileName(Entry.Name.Replace('/', PathDelim)), Boot.Name))) then
        Exit(I);
    end;
  end;
end;

class function TNaomiLayout.Identify(const Storage: IStorage; const Location, Source: string; const Archive: IArchiveContainer; Input: TStream; out Layout: TNaomiLayout): Boolean;
begin
  Result := False;
  Layout := Default(TNaomiLayout);
  if Archive <> nil then
  begin
    for var I := 0 to Archive.Count - 1 do
    begin
      var Entry := Archive.Entries[I];
      if Entry.IsDirectory or (Entry.Size > 256 * 1024) or not SameText(ExtractFileExt(Entry.Name), '.lst') then
        Continue;
      var List := Archive.OpenRead(I);
      try
        if ReadList(Storage, Location, Entry.Name, Archive, List, Layout) then
          Exit(True);
      finally
        List.Free;
      end;
    end;
  end
  else if SameText(ExtractFileExt(Source), '.lst') then
    Exit(ReadList(Storage, Location, Source, nil, Input, Layout))
  else if not MatchText(ExtractFileExt(Source), ['.ic22', '.ic11', '.2f']) then
    Exit;

  var BoardIndex := FindBoard(Source, Archive);
  if BoardIndex < 0 then
    Exit;
  Layout := Default(TNaomiLayout);
  var Board := Boards[BoardIndex];
  Layout.Name := Board.Name;
  Layout.Size := Board.Size;
  SetLength(Layout.Parts, Board.Count);
  var Parent: IArchiveContainer := nil;
  for var I := 0 to Board.Count - 1 do
  begin
    var Chip := Chips[Board.First + I];
    var Part := Default(TNaomiPart);
    Part.Name := Chip.Name;
    Part.Size := Chip.Size;
    Part.Offset := Chip.Offset;
    Part.Value := Chip.Value;
    Part.Mode := Chip.Mode;
    Part.Verify := Chip.Mode <> cmCopy;
    if Part.Verify then
    begin
      if Archive = nil then
      begin
        if I = 0 then
          Part.Name := Location
        else
          Part.Name := NaomiSibling(Storage, Location, Chip.Name);
        if Part.Name = '' then
          InvalidNaomiFile(Chip.Name);
      end
      else
      begin
        Part.Archive := Archive;
        Part.Index := ChipIndex(Archive, Chip);
        if (Part.Index < 0) and (Board.Parent <> '') then
        begin
          if Parent = nil then
            for var Ext in MediaArchiveExtensions do
            begin
              var Path := NaomiSibling(Storage, Location, Board.Parent + Ext);
              if Path <> '' then
              begin
                Parent := NaomiArchive(Storage, Path);
                Break;
              end;
            end;
          if Parent <> nil then
          begin
            Part.Archive := Parent;
            Part.Index := ChipIndex(Parent, Chip);
          end;
        end;
        if Part.Index < 0 then
          InvalidNaomiFile(Chip.Name);
      end;
    end;
    Layout.Parts[I] := Part;
  end;
  Result := True;
end;

end.

