unit Core.SavePaths;

interface

uses
  Core.Storage;

// An empty extension selects a snapshot directory; '.sav' selects a battery file.
// Existing paths are reused by hash alone, including legacy hash-only names.

const
  SNAPSHOT_EXTENSION = '.snapshot';
  SNAPSHOT_AUTOSAVE = 'autosave';

procedure ValidateSnapshotName(const Name: string);

function ResolveSnapshotPath(const Directory, Name: string): string;

function NextSnapshotName(const Storage: IStorage; const Directory: string): string;

function SnapshotUnchanged(const Storage: IStorage; const Directory: string; const Snapshot: TStorageSnapshot): Boolean;

procedure DeleteSnapshotFiles(const Storage: IStorage; const Location: string);

procedure CopySnapshotFiles(const Storage: IStorage; const Source: TStorageSnapshot; const Target: string);

function ValidSnapshotFileName(const Name: string): Boolean;

function RenameSnapshotFiles(const Storage: IStorage; const Source: TStorageSnapshot; const Name: string): TStorageSnapshot;

function GetDocumentsDirectory: string;

function ResolveDocumentsDirectory(const DocumentsPath, HomePath: string): string;

function GetSaveDirectory: string;

function GetSnapshotDirectory: string;

function ResolveGameSavePath(const Root, RomFileName, Hash, Extension: string): string;

function FindAutosave(const Storage: IStorage; const Directory: string): string;

function SnapshotDirectoryHasFiles(const Storage: IStorage; const Directory: string): Boolean;

implementation

uses
  System.SysUtils, System.IOUtils
  {$IFDEF MSWINDOWS}, Winapi.Windows{$ENDIF};

function FindAutosave(const Storage: IStorage; const Directory: string): string;
begin
  Result := '';
  if Directory = '' then
    Exit;
  var Path := ResolveSnapshotPath(Directory, SNAPSHOT_AUTOSAVE);
  if Storage.Exists(Path) then
    Result := Path;
end;

function SnapshotDirectoryHasFiles(const Storage: IStorage; const Directory: string): Boolean;
begin
  Result := False;
  if (Directory = '') or not Storage.FolderExists(Directory) then
    Exit;
  for var FileName in Storage.Files(Directory) do
    if SameText(ExtractFileExt(FileName), SNAPSHOT_EXTENSION) and Storage.Exists(FileName) then
      Exit(True);
end;

procedure ValidateSnapshotName(const Name: string);
begin
  // File dialogs supply absolute paths; portable slot names stay in the game folder.
  if TPath.IsPathRooted(Name) then
  begin
    if not SameText(ExtractFileExt(Name), SNAPSHOT_EXTENSION) or not SameText(TPath.GetFullPath(Name), Name) then
      raise EArgumentException.Create('Invalid snapshot file path');

    Exit;
  end;

  if (Name = '') or (Length(Name) > 80) then
    raise EArgumentException.Create('Invalid snapshot name');

  for var C in Name do
    if not CharInSet(C, ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      raise EArgumentException.Create('Snapshot names use letters, digits, - and _');
end;

function ResolveSnapshotPath(const Directory, Name: string): string;
begin
  ValidateSnapshotName(Name);
  if TPath.IsPathRooted(Name) then
    Result := Name
  else
    Result := TPath.Combine(Directory, Name + SNAPSHOT_EXTENSION);
end;

function NextSnapshotName(const Storage: IStorage; const Directory: string): string;
begin
  var Number := 1;
  repeat
    Result := Format('Save_%.3d', [Number]);
    Inc(Number);
  until not Storage.Exists(ResolveSnapshotPath(Directory, Result));
end;

function SnapshotUnchanged(const Storage: IStorage; const Directory: string; const Snapshot: TStorageSnapshot): Boolean;
begin
  Result := (Directory <> '') and SameFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Snapshot.Location)),
    ExcludeTrailingPathDelimiter(Directory)) and SameText(ExtractFileExt(Snapshot.Location), SNAPSHOT_EXTENSION) and
    Storage.Exists(Snapshot.Location) and (Storage.ModifiedTime(Snapshot.Location) = Snapshot.Modified);
end;

procedure DeleteSnapshotFiles(const Storage: IStorage; const Location: string);
begin
  Storage.Delete(Location);
  Storage.Delete(ChangeFileExt(Location, '.png'));
  Storage.Delete(ChangeFileExt(Location, '.bmp'));
end;

procedure CopySnapshotFiles(const Storage: IStorage; const Source: TStorageSnapshot; const Target: string);

  procedure CopyFile(const FromPath, ToPath: string);
  begin
    var Input := Storage.OpenRead(FromPath);
    try
      Storage.WriteAtomic(ToPath, Input);
    finally
      Input.Free;
    end;
  end;

begin
  ValidateSnapshotName(Target);
  if SameFileName(Source.Location, Target) or
    not SameFileName(ExtractFilePath(Source.Location), ExtractFilePath(Target)) then
    raise EArgumentException.Create('Invalid snapshot destination');
  CopyFile(Source.Location, Target);
  // Never leave an old frame attached to a different state, even for legacy saves.
  Storage.Delete(ChangeFileExt(Target, '.png'));
  Storage.Delete(ChangeFileExt(Target, '.bmp'));
  for var Ext in TArray<string>.Create('.png', '.bmp') do
    if Storage.Exists(ChangeFileExt(Source.Location, Ext)) then
    begin
      CopyFile(ChangeFileExt(Source.Location, Ext), ChangeFileExt(Target, Ext));
      Break;
    end;
end;

function ValidSnapshotFileName(const Name: string): Boolean;
begin
  if (Name = '') or (Name <> Name.Trim) or Name.EndsWith('.') or Name.EndsWith(SNAPSHOT_EXTENSION, True) then
    Exit(False);
  for var C in Name do
    if (Ord(C) < 32) or CharInSet(C, ['<', '>', '"', ':', '/', '\', '|', '?', '*']) then
      Exit(False);
  var Base := Name.Split(['.'])[0].Trim.ToUpper;
  Result := (Base <> '') and (Base <> 'CON') and (Base <> 'AUX') and (Base <> 'NUL') and (Base <> 'PRN') and
    not ((Length(Base) = 4) and (Base.StartsWith('COM') or Base.StartsWith('LPT')) and CharInSet(Base[4], ['1'..'9']));
end;

function RenameSnapshotFiles(const Storage: IStorage; const Source: TStorageSnapshot; const Name: string): TStorageSnapshot;
const
  Extensions: array[0..2] of string = ('.png', '.bmp', SNAPSHOT_EXTENSION);
var
  OldFiles, NewFiles: array[0..2] of string;

  procedure MoveFile(const FromPath, ToPath: string);
  begin
    {$IFDEF MSWINDOWS}
    // MoveFile also handles a case-only rename and never replaces an existing file.
    if not RenameFile(NativeStoragePath(FromPath), NativeStoragePath(ToPath)) then
      RaiseLastOSError;
    {$ELSE}
    TFile.Move(NativeStoragePath(FromPath), NativeStoragePath(ToPath));
    {$ENDIF}
  end;

begin
  if not ValidSnapshotFileName(Name) then
    raise EArgumentException.Create('Invalid snapshot name');
  var Directory := ExtractFilePath(Source.Location);
  Result := Source;
  Result.Name := Name;
  Result.Location := Directory + Name + ExtractFileExt(Source.Location);
  Result.PreviewLocation := ChangeFileExt(Result.Location, ExtractFileExt(Source.PreviewLocation));
  // Check all destinations first. Move the state last so a failed preview
  // move never removes the original state from the list.
  for var I := Low(Extensions) to High(Extensions) do
  begin
    OldFiles[I] := ChangeFileExt(Source.Location, Extensions[I]);
    NewFiles[I] := ChangeFileExt(Result.Location, Extensions[I]);
    if I = High(Extensions) then
    begin
      OldFiles[I] := Source.Location;
      NewFiles[I] := Result.Location;
    end;
    if Storage.Exists(NewFiles[I]) and not SameFileName(OldFiles[I], NewFiles[I]) then
      raise EInOutError.Create('A save with this name already exists.');
    if (I < High(Extensions)) and not Storage.Exists(OldFiles[I]) then
      OldFiles[I] := '';
  end;
  var Moved := 0;
  try
    for var I := Low(Extensions) to High(Extensions) do
    begin
      if OldFiles[I] <> '' then
        MoveFile(OldFiles[I], NewFiles[I]);
      Inc(Moved);
    end;
  except
    for var I := Moved - 1 downto 0 do
      if OldFiles[I] <> '' then
        MoveFile(NewFiles[I], OldFiles[I]);
    raise;
  end;
end;

function GetDocumentsDirectory: string;
begin
  Result := TStorage.Default.Root;
end;

function ResolveDocumentsDirectory(const DocumentsPath, HomePath: string): string;
begin
  // Linux may have no XDG Documents entry. Never turn that into a path
  // relative to the executable: It can then collide with the binary.
  var Root := DocumentsPath;
  if (Root = '') or not TPath.IsPathRooted(Root) then
    Root := HomePath;

  if (Root = '') or not TPath.IsPathRooted(Root) then
    raise EInOutError.Create('Cannot determine an absolute save directory');

  Result := TPath.Combine(Root, 'RetroMul');
end;

function GetSnapshotDirectory: string;
begin
  Result := TStorage.Default.SnapshotRoot;
end;

function GetSaveDirectory: string;
begin
  Result := TStorage.Default.SaveRoot;
end;

function ResolveGameSavePath(const Root, RomFileName, Hash, Extension: string): string;
begin
  Result := TStorage.Default.GamePath(Root, RomFileName, Hash, Extension);
end;

end.

