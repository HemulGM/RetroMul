unit PS1.Arcade.ROMs;

interface

uses
  System.SysUtils, System.Classes, Core.Archive.Container, Core.Storage;

type
  TPSArcadeBoard = (System11, System12, ZN1, ZN2);

  TPSArcadeGame = (Tekken, Tekken3, StreetFighterEX, StreetFighterEX2, MyAngel3,
    PocketRacer, PrimeGoalEX, KaiunQuiz, KartDuel, LiberoGrande, MrDriller,
    PacaPacaPassion, PacaPacaPassion2, PacaPacaPassionSpecial, PointBlank2, Unspecified);

  TPSArcadeRegion = (ProgramROM, DataROM, CountryROM, SoundProgram, Samples, MainKey, GameKey, SoundBIOS, DefaultEEPROM);

  TPSArcadeRegions = array[TPSArcadeRegion] of TBytes;

  TPSArcadeWiring = (Linear, Interleave, SwapBytes);

  TPSArcadeROMFile = record
    Name: string;
    Region: TPSArcadeRegion;
    Offset, Size: Integer;
    CRC: Cardinal;
    Wiring: TPSArcadeWiring;
    FileSize, MirrorOffset: Integer;
  end;

  TPSArcadeSet = record
    Name, Title, BIOSArchive: string;
    Board: TPSArcadeBoard;
    Game: TPSArcadeGame;
    NestedEntry: Integer;
    Sizes: array[TPSArcadeRegion] of Integer;
    Files: TArray<TPSArcadeROMFile>;
    class function Identify(const Archive: IArchiveContainer; const Name: string; out RomSet: TPSArcadeSet; const Storage: IStorage = nil): Boolean; static;
    function Load(const Archive: IArchiveContainer; const Storage: IStorage; const Location, FirmwareDirectory: string): TPSArcadeRegions;
  end;

implementation

uses
  Core.MediaArchive, System.IOUtils, Core.EmbeddedFirmware;

{$R 'PS1.Arcade.Firmware.res' 'PS1.Arcade.Firmware.rc'}

{$I PS1.Arcade.ROMData.inc}

function BuiltinROM(CRC: Cardinal): TBytes;
begin
  var Name: string;
  case CRC of
    $50033AF6:
      Name := 'R6827269F7229FD8B';
    $BB7BA033:
      Name := 'RACC5D160493DD159';
    $E860EA8B:
      Name := 'RF7745D6DC78EF914';
    $7808FCEF:
      Name := 'R3447C9210766A3A2';
    $399FAAC7:
      Name := 'R24CCF2A6EC4FD400';
  else
    Exit(nil);
  end;
  if FindResource(HInstance, PChar(Name), PChar(10)) = 0 then
    Exit(nil);
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    SetLength(Result, Stream.Size);
    Stream.ReadBuffer(Result[0], Length(Result));
  finally
    Stream.Free;
  end;
end;

function CopyFiles(const Files: array of TPSArcadeROMFile): TArray<TPSArcadeROMFile>;
begin
  SetLength(Result, Length(Files));
  for var I := 0 to High(Files) do
    Result[I] := Files[I];
end;

function DescribeSet(Game: TPSArcadeGame): TPSArcadeSet;
begin
  Result := Default(TPSArcadeSet);
  Result.Game := Game;
  case Game of
    TPSArcadeGame.Tekken:
      begin
        Result.Board := TPSArcadeBoard.System11;
        Result.Name := 'tekken';
        Result.Title := 'Tekken';
        Result.Files := CopyFiles(tekkenFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1000000;
      end;
    TPSArcadeGame.Tekken3:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'tekken3';
        Result.Title := 'Tekken 3';
        Result.Files := CopyFiles(tekken3Files);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1C00000;
      end;
    TPSArcadeGame.StreetFighterEX:
      begin
        Result.Board := TPSArcadeBoard.ZN1;
        Result.Name := 'sfex';
        Result.Title := 'Street Fighter EX';
        Result.BIOSArchive := 'coh1000c';
        Result.Files := CopyFiles(sfexFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $2400000;
      end;
    TPSArcadeGame.StreetFighterEX2:
      begin
        Result.Board := TPSArcadeBoard.ZN2;
        Result.Name := 'sfex2';
        Result.Title := 'Street Fighter EX2';
        Result.BIOSArchive := 'coh3002c';
        Result.Files := CopyFiles(sfex2Files);
        Result.Sizes[TPSArcadeRegion.DataROM] := $3000000;
      end;
    TPSArcadeGame.MyAngel3:
      begin
        Result.Board := TPSArcadeBoard.System11;
        Result.Name := 'myangel3';
        Result.Title := 'Kosodate Quiz My Angel 3';
        Result.Files := CopyFiles(myangel3Files);
        Result.Sizes[TPSArcadeRegion.DataROM] := $2000000;
      end;
    TPSArcadeGame.PocketRacer:
      begin
        Result.Board := TPSArcadeBoard.System11;
        Result.Name := 'pocketrc';
        Result.Title := 'Pocket Racer';
        Result.Files := CopyFiles(pocketrcFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1000000;
      end;
    TPSArcadeGame.PrimeGoalEX:
      begin
        Result.Board := TPSArcadeBoard.System11;
        Result.Name := 'primglex';
        Result.Title := 'Prime Goal EX';
        Result.Files := CopyFiles(primglexFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1000000;
      end;
    TPSArcadeGame.KaiunQuiz:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'kaiunqz';
        Result.Title := 'Kaiun Quiz';
        Result.Files := CopyFiles(kaiunqzFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $3000000;
      end;
    TPSArcadeGame.KartDuel:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'kartduel';
        Result.Title := 'Kart Duel';
        Result.Files := CopyFiles(kartduelFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1000000;
        Result.Sizes[TPSArcadeRegion.DefaultEEPROM] := $800;
      end;
    TPSArcadeGame.LiberoGrande:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'lbgrande';
        Result.Title := 'Libero Grande';
        Result.Files := CopyFiles(lbgrandeFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1C00000;
      end;
    TPSArcadeGame.MrDriller:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'mrdrillr';
        Result.Title := 'Mr. Driller';
        Result.Files := CopyFiles(mrdrillrFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $800000;
      end;
    TPSArcadeGame.PacaPacaPassion:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'pacapp';
        Result.Title := 'Paca Paca Passion';
        Result.Files := CopyFiles(pacappFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1800000;
      end;
    TPSArcadeGame.PacaPacaPassion2:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'pacapp2';
        Result.Title := 'Paca Paca Passion 2';
        Result.Files := CopyFiles(pacapp2Files);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1800000;
      end;
    TPSArcadeGame.PacaPacaPassionSpecial:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'pacappsp';
        Result.Title := 'Paca Paca Passion Special';
        Result.Files := CopyFiles(pacappspFiles);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1800000;
      end;
    TPSArcadeGame.PointBlank2:
      begin
        Result.Board := TPSArcadeBoard.System12;
        Result.Name := 'ptblank2';
        Result.Title := 'Point Blank 2';
        Result.Files := CopyFiles(ptblank2Files);
        Result.Sizes[TPSArcadeRegion.DataROM] := $1000000;
      end;
  end;

  if Result.BIOSArchive = '' then
  begin
    Result.Sizes[TPSArcadeRegion.ProgramROM] := $400000;
    Result.Sizes[TPSArcadeRegion.SoundProgram] := $80000;
    Result.Sizes[TPSArcadeRegion.Samples] := $1000000;
  end
  else
  begin
    Result.Sizes[TPSArcadeRegion.ProgramROM] := $80000;
    Result.Sizes[TPSArcadeRegion.CountryROM] := $80000;
    Result.Sizes[TPSArcadeRegion.SoundProgram] := $40000;
    Result.Sizes[TPSArcadeRegion.Samples] := $400000;
    Result.Sizes[TPSArcadeRegion.MainKey] := 8;
    Result.Sizes[TPSArcadeRegion.GameKey] := 8;
  end;
end;

function HasSignature(const Archive: IArchiveContainer; const RomSet: TPSArcadeSet): Boolean;
begin
  var Found := False;
  for var ROM in RomSet.Files do
    if (ROM.Region = TPSArcadeRegion.CountryROM) or
      ((RomSet.BIOSArchive = '') and (ROM.Region = TPSArcadeRegion.ProgramROM)) then
    begin
      if Archive.FindCRC(ROM.CRC) < 0 then
        Exit(False);
      Found := True;
    end;
  Result := Found;
end;

function OpenNestedArchive(const Archive: IArchiveContainer; Entry: Integer; const Storage: IStorage): IArchiveContainer;
const
  MaxNestedSize = 64 * 1024 * 1024;
begin
  if Archive.Entries[Entry].IsDirectory or (Archive.Entries[Entry].Size > MaxNestedSize) then
    Exit(nil);
  var Data: TBytes;
  Archive.Read(Entry, Data);
  var Stream := TBytesStream.Create(Data);
  try
    Result := OpenMediaArchive(Stream, Archive.Entries[Entry].Name, Storage);
  finally
    Stream.Free;
  end;
end;

class function TPSArcadeSet.Identify(const Archive: IArchiveContainer; const Name: string; out RomSet: TPSArcadeSet; const Storage: IStorage): Boolean;
begin
  RomSet := Default(TPSArcadeSet);
  if Archive = nil then
    Exit(False);
  var FileName := ChangeFileExt(ExtractFileName(Name.Replace('/', PathDelim)), '');
  for var Game := TPSArcadeGame.Tekken to TPSArcadeGame.PointBlank2 do
  begin
    var Candidate := DescribeSet(Game);
    if HasSignature(Archive, Candidate) then
    begin
      RomSet := Candidate;
      Exit(True);
    end;
    if SameText(Candidate.Name, FileName) then
      RomSet := Candidate;
    for var Entry := 0 to Archive.Count - 1 do
      if SameText(ExtractFileName(Archive.Entries[Entry].Name.Replace('/', PathDelim)), Candidate.Name + '.zip') then
      begin
        var Nested := OpenNestedArchive(Archive, Entry, Storage);
        if (Nested <> nil) and HasSignature(Nested, Candidate) then
        begin
          RomSet := Candidate;
          RomSet.NestedEntry := Entry + 1;
          Exit(True);
        end;
      end;
  end;
  Result := RomSet.Name <> '';
end;

function FindBoardArchive(const Storage: IStorage; const Location, Directory, ArchiveName: string): string;
begin
  if Directory <> '' then
  begin
    Result := TStorageFolder.Open(Storage, Directory).FindArchive(ArchiveName);
    if Result <> '' then
      Exit;
  end;
  if Location.StartsWith('content://', True) then
  begin
    var Folder := TStorageFolder.ForMedia(Storage, Location, 'psarcade');
    var Siblings := Folder.ContainingDocument(Location);
    Result := Siblings.FindArchive(ArchiveName);
    if Result = '' then
      Result := Folder.FindArchive(ArchiveName);
    if Result = '' then
      Result := TStorageFolder.Open(Storage, Folder.FindFolder('firmware')).FindArchive(ArchiveName);
    Exit;
  end;
  var GameFolder := ExtractFilePath(Location);
  Result := FindMediaArchive(Storage, TPath.Combine(GameFolder, ArchiveName));
  if Result = '' then
    Result := FindMediaArchive(Storage, TPath.Combine(TPath.Combine(GameFolder, 'firmware'), ArchiveName));
end;

function TPSArcadeSet.Load(const Archive: IArchiveContainer; const Storage: IStorage; const Location, FirmwareDirectory: string): TPSArcadeRegions;
begin
  for var Region := Low(TPSArcadeRegion) to High(TPSArcadeRegion) do
    SetLength(Result[Region], Sizes[Region]);

  var GameArchive := Archive;
  if NestedEntry <> 0 then
    GameArchive := OpenNestedArchive(Archive, NestedEntry - 1, Storage);
  var BoardArchive: IArchiveContainer := nil;
  var SearchedBoardArchive := False;
  for var ROM in Files do
  begin
    var BoardROM := (BIOSArchive <> '') and
      (ROM.Region in [TPSArcadeRegion.ProgramROM, TPSArcadeRegion.MainKey]);
    var Source := GameArchive;
    var FileSize := ROM.FileSize;
    if FileSize = 0 then
      FileSize := ROM.Size;
    var Index := Source.FindCRC(ROM.CRC);
    if (Index < 0) and BoardROM then
    begin
      if not SearchedBoardArchive then
      begin
        SearchedBoardArchive := True;
        var BIOSPath := FindBoardArchive(Storage, Location, FirmwareDirectory, BIOSArchive);
        if BIOSPath <> '' then
        begin
          var Input := Storage.OpenRead(BIOSPath);
          try
            BoardArchive := OpenMediaArchive(Input, BIOSPath, Storage);
          finally
            Input.Free;
          end;
        end;
      end;
      if BoardArchive <> nil then
      begin
        Source := BoardArchive;
        Index := Source.FindCRC(ROM.CRC);
      end;
    end;
    var Data: TBytes;
    if Index >= 0 then
    begin
      if Source.Entries[Index].Size <> UInt64(FileSize) then
        raise EReadError.CreateFmt('Incorrect size or checksum for ROM %s.', [ROM.Name]);
      Source.Read(Index, Data);
    end
    else if BoardROM then
    begin
      Data := BuiltinROM(ROM.CRC);
      if Length(Data) = 0 then
        raise EReadError.CreateFmt('%s requires %s. Place the BIOS archive beside the game or in the configured firmware folder.', [Title, BIOSArchive + '.zip']);
    end
    else
      raise EReadError.CreateFmt('%s is missing ROM %s (CRC %.8x).', [Title, ROM.Name, ROM.CRC]);
    var Reader := TBytesStream.Create(Data);
    try
      if (Length(Data) <> FileSize) or (ArchiveCRC(Reader) <> ROM.CRC) then
        raise EReadError.CreateFmt('Incorrect size or checksum for ROM %s.', [ROM.Name]);
    finally
      Reader.Free;
    end;
    var Destination := Result[ROM.Region];
    case ROM.Wiring of
      TPSArcadeWiring.Linear:
        Move(Data[0], Destination[ROM.Offset], ROM.Size);
      TPSArcadeWiring.Interleave:
        for var I := 0 to ROM.Size - 1 do
          Destination[ROM.Offset + I * 2] := Data[I];
      TPSArcadeWiring.SwapBytes:
        for var I := 0 to ROM.Size - 1 do
          Destination[ROM.Offset + I] := Data[I xor 1];
    end;
    if ROM.MirrorOffset <> 0 then
      Move(Destination[ROM.Offset], Destination[ROM.MirrorOffset], ROM.Size);
  end;
  if Board = TPSArcadeBoard.System11 then
  begin
    const C76CRC = $399FAAC7;
    var BIOS := BuiltinROM(C76CRC);
    var Reader := TBytesStream.Create(BIOS);
    try
      if (Length(BIOS) <> $4000) or (ArchiveCRC(Reader) <> C76CRC) then
        raise EReadError.CreateFmt('Incorrect size or checksum for ROM %s.', ['c76.bin']);
    finally
      Reader.Free;
    end;
    Result[TPSArcadeRegion.SoundBIOS] := BIOS;
  end;
end;

end.

