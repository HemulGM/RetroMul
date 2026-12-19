unit Core.EmulatorFactory;

interface

uses
  System.Classes, System.SysUtils, Core.Storage, Core.Emulation;

function CreateEmulationCore(const FileName: string): IEmulationCore; overload;

// The caller owns Stream. Cores retain their own media/storage when needed.
// RomName always identifies the original location, including an enclosing archive.
function CreateEmulationCore(Stream: TStream; const Storage: IStorage; const RomName: string = ''; const PlatformId: string = ''; const PreferredPlatformId: string = ''): IEmulationCore; overload;

// Returns nil and a diagnostic for invalid media. Platform selection and cancellation are unchanged.
function LoadEmulationCore(Stream: TStream; const Storage: IStorage; const RomName, PlatformId, PreferredPlatformId: string; out MediaError: string): IEmulationCore;

implementation

uses
  Core.EmulatorRegistry, Core.Platforms;

const
  MAX_UNRECOGNIZED_IMAGE_SIZE = 64 * 1024 * 1024;

function CreateEmulationCore(const FileName: string): IEmulationCore;
begin
  var Storage := TStorage.Default;
  var Stream := Storage.OpenRead(FileName);
  try
    Result := CreateEmulationCore(Stream, Storage, FileName);
  finally
    Stream.Free;
  end;
end;

function CreateEmulationCore(Stream: TStream; const Storage: IStorage; const RomName, PlatformId, PreferredPlatformId: string): IEmulationCore;
begin
  var MediaError: string;
  Result := LoadEmulationCore(Stream, Storage, RomName, PlatformId, PreferredPlatformId, MediaError);
  if MediaError <> '' then
    raise ECoreInvalidMedia.Create(MediaError);
end;

function LoadEmulationCore(Stream: TStream; const Storage: IStorage; const RomName, PlatformId, PreferredPlatformId: string; out MediaError: string): IEmulationCore;
begin
  MediaError := '';
  // Core constructors must read per-game hardware settings before boot.
  // The scope is local to this loader thread and is restored on every exit.
  var GameSettings := TStorage.BeginGameSettings(Storage, RomName);
  // Try the library platform first, then auto-detect among the other platforms.
  // Ask the user only when recognition cannot choose a single alternative.
  if (PreferredPlatformId <> '') and (PlatformId = '') then
  begin
    var Position := Stream.Position;
    var LoadError: string;
    try
      Exit(LoadEmulationCore(Stream, Storage, RomName, PreferredPlatformId, '', MediaError));
    except
      on E: EAbort do
        raise;
      on E: ECoreInvalidMedia do
        raise;
      on E: Exception do
        LoadError := E.Message;
    end;
    Stream.Position := Position;
    var AutoContext := TCoreLoadContext.Create(Stream, Storage, RomName);
    try
      var Match: TCoreMatch;
      try
        Match := ResolveEmulationCore(AutoContext, '', PreferredPlatformId);
      except
        on E: ECoreSelectionRequired do
          Match := nil;
      end;
      if Match <> nil then
      try
        // A definite match's load error is not a platform ambiguity.
        Exit(Match.CreateCore);
      finally
        Match.Free;
      end;
    finally
      AutoContext.Free;
    end;
    Stream.Position := Position;
    var Probe := TCoreLoadContext.Create(Stream, Storage, RomName);
    try
      var Choices := EmulationPlatformOptions(Probe);
      var Found := False;
      for var Choice in Choices do
        Found := Found or SameText(Choice.Id, PreferredPlatformId);
      var Info: TPlatformInfo;
      if not Found and TPlatformRegistry.Find(PreferredPlatformId, Info) then
      begin
        var Choice: TCorePlatformOption;
        Choice.Id := Info.Id;
        Choice.Name := Info.Name;
        Choices := Choices + [Choice];
      end;
      if Length(Choices) = 0 then
        raise EReadError.Create(LoadError);
      raise ECoreSelectionRequired.Create(Choices, PreferredPlatformId, LoadError);
    finally
      Probe.Free;
    end;
  end;
  var Context := TCoreLoadContext.Create(Stream, Storage, RomName);
  try
    // Android64 can halt while unwinding through the context cleanup.
    // Consume a definitive media failure before leaving this frame.
    var Match: TCoreMatch;
    try
      Match := ResolveEmulationCore(Context, PlatformId);
    except
      on E: ECoreInvalidMedia do
      begin
        MediaError := E.Message;
        if MediaError = '' then
          MediaError := E.ClassName;
        Exit(nil);
      end;
    end;
    if Match = nil then
    begin
      if PlatformId <> '' then
        raise EReadError.Create('Unrecognized ROM header or unsupported media');
      if Length(Context.Data) > MAX_UNRECOGNIZED_IMAGE_SIZE then
        raise EReadError.Create('ROM exceeds 64 MiB');
      raise EReadError.Create('Unrecognized ROM header or unsupported media');
    end;
    try
      Result := Match.CreateCore;
    finally
      Match.Free;
    end;
  finally
    Context.Free;
  end;
end;

end.

