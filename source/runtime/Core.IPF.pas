unit Core.IPF;

interface

uses
  System.SysUtils, Core.EmulatorRegistry;

function MatchesIPF(Context: TCoreLoadContext; const Header: TBytes; const PlatformId: string): Boolean;

implementation

uses
  Core.Platforms;

function MatchesIPF(Context: TCoreLoadContext; const Header: TBytes; const PlatformId: string): Boolean;
begin
  Result := False;
  if (Length(Header) < 88) or not CompareMem(@Header[0], PAnsiChar(AnsiString('CAPS')), 4) or
    not CompareMem(@Header[12], PAnsiChar(AnsiString('INFO')), 4) then
    Exit;
  var Amiga := False;
  var Atari := False;
  for var I := 0 to 3 do
  begin
    var P := 72 + 4 * I;
    if (Header[P] or Header[P + 1] or Header[P + 2]) <> 0 then
      Continue;
    case Header[P + 3] of
      1:
        Amiga := True;
      2:
        Atari := True;
    end;
  end;
  Result := (Amiga and SameText(PlatformId, 'amiga')) or (Atari and SameText(PlatformId, 'atarist'));
  // Only a multi-platform disk needs a tie-breaker. Keep explicit selection
  // and fallback after a failed library load under registry control.
  if not Result or not (Amiga and Atari) or (Context.ExcludedPlatform <> '') then
    Exit;
  if Context.SelectedPlatform <> '' then
    Exit(SameText(PlatformId, Context.SelectedPlatform));
  var Path := Context.RomName.Split(['/', '\']);
  for var I := High(Path) - 1 downto 0 do
  begin
    var Info: TPlatformInfo;
    if TPlatformRegistry.Find(Path[I], Info) and ((Info.Id = 'amiga') or (Info.Id = 'atarist')) then
      Exit(SameText(PlatformId, Info.Id));
  end;
end;

end.

