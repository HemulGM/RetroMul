unit Naomi.Media;

interface

uses
  System.Classes, System.SysUtils, Core.Storage, Core.Archive.Container,
  Naomi.Console, Naomi.Layout, Naomi.DIMM;

type
  TNaomiSet = record
    Name, Disc, Pic, Parent: string;
    Layout: TNaomiLayout;
    LoosePic: Boolean;
    function LoadGD(const Storage: IStorage; const Location: string; const Archive: IArchiveContainer; out Identity, Eeprom: TBytes): TNaomiDIMM;
    class function IdentifyRaw(const Archive: IArchiveContainer; const SourceName: string; Input: TStream; out Game: TNaomiSet; out Index: Integer): Boolean; static;
    class function Identify(const Archive: IArchiveContainer; const SourceName: string; out Game: TNaomiSet; const Storage: IStorage = nil): Boolean; static;
    function Load(const Storage: IStorage; const Location, BiosPath: string; const Archive: IArchiveContainer; out Identity: TBytes; RawImage: TStream = nil): TNaomiConsole;
  end;

implementation

uses
  System.IOUtils, System.StrUtils, Core.MediaArchive, Core.ArchiveStorage,
  Core.CD.Disc;

type
  TDiscInfo = record
    Name, Disc, Pic, Parent: string;
  end;

const
  // Board layout facts. Offsets and lengths are in bytes.
  Discs: array[0..70] of TDiscInfo = (
    (Name: 'gundmgd'; Disc: 'gdl-0001'; Pic: '317-5069-com.pic'; Parent: ''),
    (Name: 'sfz3ugd'; Disc: 'gdl-0002'; Pic: '317-5072-com.pic'; Parent: ''),
    (Name: 'cvsgd'; Disc: 'gdl-0004'; Pic: '317-5076-jpn.pic'; Parent: ''),
    (Name: 'starseek'; Disc: 'gdl-0005'; Pic: '317-5077-jpn.pic'; Parent: ''),
    (Name: 'gundmxgd'; Disc: 'gdl-0006'; Pic: '317-5079-com.pic'; Parent: ''),
    (Name: 'cvs2mf'; Disc: 'gdl-0007a'; Pic: '317-5078-com.pic'; Parent: 'cvs2'),
    (Name: 'cvs2'; Disc: 'gdl-0008'; Pic: '317-5078-com.pic'; Parent: ''),
    (Name: 'ikaruga'; Disc: 'gdl-0010'; Pic: '317-5081-jpn.pic'; Parent: ''),
    (Name: 'ggxx'; Disc: 'gdl-0011'; Pic: '317-5082-com.pic'; Parent: ''),
    (Name: 'cleoftp'; Disc: 'gdl-0012'; Pic: '317-5083-com.pic'; Parent: ''),
    (Name: 'moeru'; Disc: 'gdl-0013'; Pic: '317-5084-jpn.pic'; Parent: ''),
    (Name: 'chocomk'; Disc: 'gdl-0014a'; Pic: '317-5085-jpn.pic'; Parent: ''),
    (Name: 'quizqgd'; Disc: 'gdl-0017'; Pic: '317-5090-jpn.pic'; Parent: ''),
    (Name: 'azumanga'; Disc: 'gdl-0018'; Pic: '317-5091-jpn.pic'; Parent: ''),
    (Name: 'ggxxrl'; Disc: 'gdl-0019a'; Pic: '317-5092-jpn.pic'; Parent: ''),
    (Name: 'ggxxrlo'; Disc: 'gdl-0019'; Pic: '317-5092-jpn.pic'; Parent: 'ggxxrl'),
    (Name: 'tetkiwam'; Disc: 'gdl-0020'; Pic: '317-5093-jpn.pic'; Parent: ''),
    (Name: 'shikgam2'; Disc: 'gdl-0021'; Pic: '317-5095-jpn.pic'; Parent: ''),
    (Name: 'usagiym'; Disc: 'gdl-0022'; Pic: '317-5096-jpn.pic'; Parent: ''),
    (Name: 'bdrdown'; Disc: 'gdl-0023a'; Pic: '317-5097-jpn.pic'; Parent: ''),
    (Name: 'psyvar2'; Disc: 'gdl-0024'; Pic: '317-5100-jpn.pic'; Parent: ''),
    (Name: 'cfield'; Disc: 'gdl-0025'; Pic: '317-5102-com.pic'; Parent: ''),
    (Name: 'trizeal'; Disc: 'gdl-0026'; Pic: '317-5103-jpn.pic'; Parent: ''),
    (Name: 'meltyblo'; Disc: 'gdl-0028'; Pic: '317-5104-jpn.pic'; Parent: 'meltybld'),
    (Name: 'meltybld'; Disc: 'gdl-0028c'; Pic: '317-5104-jpn.pic'; Parent: ''),
    (Name: 'senko'; Disc: 'gdl-0030a'; Pic: '317-5107-jpn.pic'; Parent: ''),
    (Name: 'senkoo'; Disc: 'gdl-0030'; Pic: '317-5107-jpn.pic'; Parent: 'senko'),
    (Name: 'ss2005o'; Disc: 'gdl-0031'; Pic: '317-5108-jpn.pic'; Parent: 'ss2005'),
    (Name: 'ss2005'; Disc: 'gdl-0031a'; Pic: '317-5108-jpn.pic'; Parent: ''),
    (Name: 'radirgyo'; Disc: 'gdl-0032'; Pic: '317-5110-jpn.pic'; Parent: 'radirgy'),
    (Name: 'radirgy'; Disc: 'gdl-0032a'; Pic: '317-5110-jpn.pic'; Parent: ''),
    (Name: 'ggxxsla'; Disc: 'gdl-0033a'; Pic: '317-5111-jpn.pic'; Parent: ''),
    (Name: 'kurucham'; Disc: 'gdl-0034'; Pic: '317-5115-jpn.pic'; Parent: ''),
    (Name: 'undefeat'; Disc: 'gdl-0035'; Pic: '317-5117-jpn.pic'; Parent: ''),
    (Name: 'trghearto'; Disc: 'gdl-0036'; Pic: '317-5121-jpn.pic'; Parent: 'trgheart'),
    (Name: 'trgheart'; Disc: 'gdl-0036a'; Pic: '317-5121-jpn.pic'; Parent: ''),
    (Name: 'jingystm'; Disc: 'gdl-0037'; Pic: '317-5122-jpn.pic'; Parent: ''),
    (Name: 'senkosp'; Disc: 'gdl-0038'; Pic: '317-5123-com.pic'; Parent: ''),
    (Name: 'meltybo'; Disc: 'gdl-0039'; Pic: '317-5124-jpn.pic'; Parent: 'meltyb'),
    (Name: 'meltyb'; Disc: 'gdl-0039a'; Pic: '317-5124-jpn.pic'; Parent: ''),
    (Name: 'karous'; Disc: 'gdl-0040'; Pic: '317-5125-com.pic'; Parent: ''),
    (Name: 'ggxxac'; Disc: 'gdl-0041'; Pic: '317-5126-jpn.pic'; Parent: ''),
    (Name: 'takoron'; Disc: 'gdl-0042'; Pic: '317-5127-jpn.pic'; Parent: ''),
    (Name: 'confmiss'; Disc: 'gds-0001'; Pic: '317-0298-com.pic'; Parent: ''),
    (Name: 'shaktam'; Disc: 'gds-0002b'; Pic: '317-0299-com.pic'; Parent: ''),
    (Name: 'sprtjam'; Disc: 'gds-0003'; Pic: '317-0300-com.pic'; Parent: ''),
    (Name: 'slashout'; Disc: 'gds-0004'; Pic: '317-0302-com.pic'; Parent: ''),
    (Name: 'spkrbtl'; Disc: 'gds-0005'; Pic: '317-0303-com.pic'; Parent: ''),
    (Name: 'monkeyba'; Disc: 'gds-0008'; Pic: '317-0307-com.pic'; Parent: ''),
    (Name: 'dygolf'; Disc: 'gds-0009a'; Pic: '317-0308-com.pic'; Parent: ''),
    (Name: 'wsbbgd'; Disc: 'gds-0010'; Pic: '317-0309-com.pic'; Parent: ''),
    (Name: 'vtennisg'; Disc: 'gds-0011'; Pic: '317-0312-com.pic'; Parent: ''),
    (Name: 'shaktmsp'; Disc: 'gds-0013'; Pic: '317-0315-com.pic'; Parent: ''),
    (Name: 'vtennis2'; Disc: 'gds-0015a'; Pic: '317-0318-com.pic'; Parent: ''),
    (Name: 'shaktamb'; Disc: 'gds-0016'; Pic: '317-0321-com.pic'; Parent: ''),
    (Name: 'keyboard'; Disc: 'gds-0017'; Pic: '317-0323-com.pic'; Parent: ''),
    (Name: 'lupinshoo'; Disc: 'gds-0018'; Pic: '317-0325-jpn.pic'; Parent: 'lupinsho'),
    (Name: 'lupinsho'; Disc: 'gds-0018a'; Pic: '317-0325-jpn.pic'; Parent: ''),
    (Name: 'vathlete'; Disc: 'gds-0019'; Pic: '317-0330-com.pic'; Parent: ''),
    (Name: 'luptype'; Disc: 'gds-0021a'; Pic: '317-0332-jpn.pic'; Parent: ''),
    (Name: 'mok'; Disc: 'gds-0022'; Pic: '317-0333-com.pic'; Parent: ''),
    (Name: 'ngdup23a'; Disc: 'gds-0023a'; Pic: '317-0314-com.pic'; Parent: ''),
    (Name: 'ngdup23c'; Disc: 'gds-0023c'; Pic: '317-0338-jpn.pic'; Parent: ''),
    (Name: 'ngdup23e'; Disc: 'gds-0023e'; Pic: '317-0387-com.pic'; Parent: ''),
    (Name: 'dragntra'; Disc: 'gds-0030a'; Pic: '317-0363-com.pic'; Parent: 'dragntr'),
    (Name: 'dragntr'; Disc: 'gds-0030b'; Pic: '317-0363-com.pic'; Parent: ''),
    (Name: 'puyofevj'; Disc: 'gds-0031'; Pic: '317-0375-com.pic'; Parent: 'puyofev'),
    (Name: 'puyofev'; Disc: 'gds-0034'; Pic: '317-0375-com.pic'; Parent: ''),
    (Name: 'dragntr2'; Disc: 'gds-0037a'; Pic: '317-0389-com.pic'; Parent: ''),
    (Name: 'dragntr3'; Disc: 'gds-0041a'; Pic: '317-0426-jpn.pic'; Parent: ''),
    (Name: 'ndcfboxa'; Disc: 'gds-0042a'; Pic: '317-0567-exp.pic'; Parent: ''));
  BiosName = 'epr-21576h.ic27';

function ValidPicSize(Size: UInt64): Boolean;
begin
  Result := (Size = $4000) or (Size = $800) or (Size = $50);
end;

class function TNaomiSet.IdentifyRaw(const Archive: IArchiveContainer; const SourceName: string; Input: TStream; out Game: TNaomiSet; out Index: Integer): Boolean;

  function HasHeader(Stream: TStream): Boolean;
  begin
    Result := False;
    if (Stream.Size < $1000) or (Stream.Size > TNaomiDIMM.MaxImageSize) then
      Exit;
    var Saved := Stream.Position;
    try
      Stream.Position := 0;
      var ID: array[0..15] of Byte;
      Stream.ReadBuffer(ID, SizeOf(ID));
      Result := ValidNaomiBoardID(@ID[0]);
    finally
      Stream.Position := Saved;
    end;
  end;

begin
  Result := False;
  Index := -1;
  var ImageName := SourceName;
  if Archive = nil then
  begin
    if not MatchText(ExtractFileExt(SourceName), ['.dat', '.bin', '.rom', '.raw', '.dimm']) or not HasHeader(Input) then
      Exit;
  end
  else
  begin
    // OpenRead caches the decompressed entry. Avoid buffering a large
    // GD dump twice through the generic cartridge image path.
    var BinCount := 0;
    var HasDescriptor := False;
    for var I := 0 to Archive.Count - 1 do
    begin
      var Member := Archive.Entries[I];
      if MatchText(ExtractFileExt(Member.Name), ['.lst', '.gdi', '.cue']) then
        HasDescriptor := True;
      if not Member.IsDirectory and (Member.Size >= $1000) and SameText(ExtractFileExt(Member.Name), '.bin') then
        Inc(BinCount);
    end;
    for var I := 0 to Archive.Count - 1 do
    begin
      var Member := Archive.Entries[I];
      if Member.IsDirectory or (Member.Size < $1000) or (Member.Size > TNaomiDIMM.MaxImageSize) then
        Continue;
      var Ext := ExtractFileExt(Member.Name);
      if not MatchText(Ext, ['.dat', '.rom', '.raw', '.dimm']) and
        not ((BinCount = 1) and not HasDescriptor and SameText(Ext, '.bin')) then
        Continue;
      var FileStream := Archive.OpenRead(I);
      try
        if not HasHeader(FileStream) then
          Continue;
      finally
        FileStream.Free;
      end;
      Index := I;
      ImageName := Member.Name.Replace('/', PathDelim);
      Break;
    end;
    if Index < 0 then
      Exit;
  end;

  Game := Default(TNaomiSet);
  Game.Name := ChangeFileExt(ExtractFileName(ImageName), '');
  Result := True;
end;

function MemberIndex(const Archive: IArchiveContainer; const FileName: string): Integer;
begin
  Result := Archive.FindName(FileName);
  if Result >= 0 then
    Exit;
  for var I := 0 to Archive.Count - 1 do
  begin
    var Item := Archive.Entries[I];
    if not Item.IsDirectory and SameText(ExtractFileName(Item.Name.Replace('/', PathDelim)), FileName) then
    begin
      if Result >= 0 then
        InvalidNaomiFile(FileName);
      Result := I;
    end;
  end;
end;

function FindPic(const Archive: IArchiveContainer; const InfoName, InfoPic: string): Integer;
begin
  Result := MemberIndex(Archive, InfoPic);
  if Result < 0 then
    Result := MemberIndex(Archive, InfoName + '.data');
  if Result < 0 then
    Result := MemberIndex(Archive, ChangeFileExt(InfoPic, '.data'));
end;

class function TNaomiSet.Identify(const Archive: IArchiveContainer; const SourceName: string; out Game: TNaomiSet; const Storage: IStorage): Boolean;
begin
  Game := Default(TNaomiSet);
  var FileName := ExtractFileName(SourceName);
  var Stem := ChangeFileExt(FileName, '');
  if Archive <> nil then
  begin
    var HasPic := False;
    for var I := 0 to Archive.Count - 1 do
    begin
      var Entry := Archive.Entries[I];
      if not Entry.IsDirectory and ValidPicSize(Entry.Size) and
        MatchText(ExtractFileExt(Entry.Name), ['.pic', '.data']) then
      begin
        HasPic := True;
        Break;
      end;
    end;
    if not HasPic then
      Exit(False);
  end;
  var Best := 0;
  for var Item in Discs do
  begin
    var Score := 0;
    if (Archive = nil) and MatchText(ExtractFileExt(FileName), ['.chd', '.gdi']) then
    begin
      if SameText(Stem, Item.Disc) then
        Score := 10;
    end
    else
    begin
      if Archive <> nil then
      begin
        if FindPic(Archive, Item.Name, Item.Pic) < 0 then
          Continue;
      end
      else if not MatchText(FileName, [Item.Pic, Item.Name + '.data', ChangeFileExt(Item.Pic, '.data')]) then
        Continue;
      // Some revisions use exactly the same PIC. Prefer a named set, then
      // an actual companion disc, then the parent rather than a random clone.
      Score := 1 + Ord(Item.Parent = '');
      if SameText(Stem, Item.Name) or SameText(Stem, Item.Disc) then
        Inc(Score, 6);
      if ((Archive <> nil) and ((MemberIndex(Archive, Item.Disc + '.chd') >= 0) or
        (MemberIndex(Archive, Item.Disc + '.gdi') >= 0))) or
        ((Storage <> nil) and ((NaomiSibling(Storage, SourceName, Item.Disc + '.chd') <> '') or
        (NaomiSibling(Storage, SourceName, Item.Disc + '.gdi') <> ''))) then
        Inc(Score, 3);
    end;
    if Score > Best then
    begin
      Game.LoosePic := (Archive = nil) and MatchText(ExtractFileExt(FileName), ['.pic', '.data']);
      Game.Name := Item.Name;
      Game.Disc := Item.Disc;
      Game.Pic := Item.Pic;
      Game.Parent := Item.Parent;
      Best := Score;
    end;
  end;
  Result := Best > 0;
end;

function TNaomiSet.LoadGD(const Storage: IStorage; const Location: string; const Archive: IArchiveContainer; out Identity, Eeprom: TBytes): TNaomiDIMM;

  function Companion(const FileName: string; Nested: Boolean): string;
  begin
    Result := NaomiSibling(Storage, Location, FileName);
    if (Result <> '') or Location.StartsWith('content://', True) then
      Exit;
    var Folder := ExcludeTrailingPathDelimiter(ExtractFilePath(Location));
    if Nested then
      Result := NaomiSibling(Storage, Location, Name + '/' + FileName)
    else if SameText(ExtractFileName(Folder), Name) then
      Result := NaomiSibling(Storage, Folder, FileName);
  end;

  function CompanionArchive(const Base: string): IArchiveContainer;
  begin
    Result := nil;
    if Base = '' then
      Exit;
    for var Ext in MediaArchiveExtensions do
    begin
      var Path := Companion(Base + Ext, False);
      if Path <> '' then
        Exit(NaomiArchive(Storage, Path));
    end;
  end;

begin
  var DiscPath := Location;
  var DiscStorage := Storage;
  var Cart := Archive;
  var PicPath := '';
  var Key: TBytes;
  if (Cart = nil) and not LoosePic then
  begin
    Cart := CompanionArchive(Name);
    if Cart = nil then
      Cart := CompanionArchive(Parent);
    if Cart = nil then
    begin
      PicPath := Companion(Pic, False);
      if PicPath = '' then
        PicPath := Companion(Name + '.data', False);
      if PicPath = '' then
        PicPath := Companion(ChangeFileExt(Pic, '.data'), False);
      if PicPath = '' then
        InvalidNaomiFile(Name + '.zip');
    end;
  end
  else
  begin
    if Cart = nil then
      PicPath := Location;
    DiscPath := '';
    for var Ext in TArray<string>.Create('.chd', '.gdi') do
    begin
      if Cart <> nil then
      begin
        var Index := MemberIndex(Cart, Disc + Ext);
        if Index >= 0 then
        begin
          var Root := TPath.Combine(Storage.Root, 'naomi-media');
          DiscStorage := ContainerStorage(Storage, Cart, Root);
          DiscPath := TPath.Combine(Root, Cart.Entries[Index].Name.Replace('/', PathDelim));
          Break;
        end;
      end;
      DiscPath := Companion(Disc + Ext, True);
      if DiscPath <> '' then
        Break;
    end;
    if DiscPath = '' then
      InvalidNaomiFile(Disc + '.chd');
  end;

  if Cart <> nil then
  begin
    var Index := FindPic(Cart, Name, Pic);
    if (Index < 0) or not ValidPicSize(Cart.Entries[Index].Size) then
      InvalidNaomiFile(Pic);
    Cart.Read(Index, Key);
    Index := MemberIndex(Cart, Name + '-default-eeprom.bin');
    if (Index < 0) and (Parent <> '') then
      Index := MemberIndex(Cart, Parent + '-default-eeprom.bin');
    if Index >= 0 then
    begin
      if Cart.Entries[Index].Size <> 128 then
        InvalidNaomiFile(Cart.Entries[Index].Name);
      Cart.Read(Index, Eeprom);
    end;
  end
  else
  begin
    var PicStream := Storage.OpenRead(PicPath);
    try
      if not ValidPicSize(PicStream.Size) then
        InvalidNaomiFile(PicPath);
      SetLength(Key, PicStream.Size);
      PicStream.ReadBuffer(Key[0], Length(Key));
    finally
      PicStream.Free;
    end;
  end;
  var Input := DiscStorage.OpenRead(DiscPath);
  var Image: TCDDisc;
  try
    Image := TCDDisc.Create(Input, DiscStorage, DiscPath);
  finally
    Input.Free;
  end;
  try
    Identity := Image.Identity + Key;
  except
    Image.Free;
    raise;
  end;
  Result := TNaomiDIMM.Create(Image, Key);
end;

function TNaomiSet.Load(const Storage: IStorage; const Location, BiosPath: string; const Archive: IArchiveContainer; out Identity: TBytes; RawImage: TStream): TNaomiConsole;
begin
  var Path := BiosPath;
  if Path = '' then
  begin
    Path := NaomiSibling(Storage, Location, 'naomi.zip');
    var Folder := ExcludeTrailingPathDelimiter(ExtractFilePath(Location));
    if (Path = '') and (Disc <> '') and not Location.StartsWith('content://', True) and
      SameText(ExtractFileName(Folder), Name) then
      Path := NaomiSibling(Storage, Folder, 'naomi.zip');
  end;
  if (Path = '') or not Storage.Exists(Path) then
    raise EReadError.Create('NAOMI requires naomi.zip with epr-21576h.ic27');
  var Bios: TBytes;
  var Zip := NaomiArchive(Storage, Path);
  var Index := MemberIndex(Zip, BiosName);
  if (Index < 0) or (Zip.Entries[Index].Size <> 2097152) or (Zip.Checksum(Index) <> $D4895685) then
    raise EReadError.Create('NAOMI requires naomi.zip with epr-21576h.ic27');
  Zip.Read(Index, Bios);

  var Eeprom: TBytes;
  var Dimm: TNaomiDIMM;
  if Length(Layout.Parts) <> 0 then
    Dimm := TNaomiDIMM.CreateMapped(Layout, Storage, Identity)
  else if RawImage <> nil then
    Dimm := TNaomiDIMM.CreateRaw(RawImage, Identity)
  else
    Dimm := LoadGD(Storage, Location, Archive, Identity, Eeprom);
  Result := TNaomiConsole.Create(Dimm, Bios);
  FillChar(Result.IO.EEPROM, 128, $FF);
  if Length(Eeprom) = 128 then
    Move(Eeprom[0], Result.IO.EEPROM, 128);
end;

end.

