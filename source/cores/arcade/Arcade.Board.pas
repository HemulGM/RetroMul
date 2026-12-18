unit Arcade.Board;

interface

uses
  System.SysUtils, System.UITypes, Core.Emulation.Types, Core.Archive.Container,
  Core.Snapshots, HW.SegaArcade.Console, HW.SegaArcade.Cartridge,
  HW.SegaArcade.RomSets;

type
  TArcadeBoard = class abstract(TSegaArcadeMachine)
  protected
    FRAM: TBytes;
    FPixels: TArray<TAlphaColor>;
    FSamples: TArray<SmallInt>;
    procedure FinishFrame;
  public
    function ScreenPixels: TArray<TAlphaColor>; override;
    function AudioSamples: TArray<SmallInt>; override;
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal; override;
    function Battery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure SerializeState(State: TStateArchive); override;
  end;

function FindBoard(const Name: string; out Game: TSegaArcadeRomSet): Boolean;

function IdentifyBoard(const Archive: IArchiveContainer; const Hint: string; out Game: TSegaArcadeRomSet): Boolean;

implementation

{$I Arcade.Data.inc}

var
  Games: TArray<TSegaArcadeRomSet>;

function FindBoard(const Name: string; out Game: TSegaArcadeRomSet): Boolean;
begin
  for var G in Games do
    if SameText(G.Name, Name) then
    begin
      Game := G;
      Exit(True);
    end;
  Game := Default(TSegaArcadeRomSet);
  Result := False;
end;

function IdentifyBoard(const Archive: IArchiveContainer; const Hint: string; out Game: TSegaArcadeRomSet): Boolean;
begin
  Result := False;
  if Archive = nil then
    Exit;
  var Name := ChangeFileExt(ExtractFileName(Hint.Replace('/', PathDelim)), '');
  var Best := 0;
  for var G in Games do
  begin
    var ProgramBytes := 0;
    var Score := 0;
    var Named := SameText(Name, G.Name);
    for var F in G.Files do
    begin
      if (Archive.FindCRC(F.CRC) >= 0) or
        ((F.PreferredCRC <> 0) and (Archive.FindCRC(F.PreferredCRC) >= 0)) then
      begin
        // Shared BIOS chips alone cannot identify a game, even if an
        // archive has been renamed to match a cartridge.
        if (F.Region <> 'palette') and (F.Region <> 'menu') and (F.Region <> 'prom') and
          ((F.Region <> 'bios') or (F.Offset <> 0)) then
          Inc(Score, F.Size);
        if F.Region = 'maincpu' then
          Inc(ProgramBytes, F.Size);
      end
      else if (F.Region = 'maincpu') and not Named then
      begin
        ProgramBytes := 0;
        Break;
      end;
    end;
    // A named split set may contain only a replacement graphics chip.
    if Named and (Score > 0) then
    begin
      Game := G;
      Game.ArchiveProgramMatched := ProgramBytes > 0;
      Exit(True);
    end;
    if (ProgramBytes > 0) and (Score > Best) then
    begin
      Game := G;
      Game.ArchiveProgramMatched := True;
      Best := Score;
      Result := True;
    end;
  end;
end;

procedure TArcadeBoard.FinishFrame;
begin
  Inc(FFrameNumber);
  for var I := 0 to 1 do
    if FCoins[I] > 0 then
      Dec(FCoins[I]);
end;

function TArcadeBoard.ScreenPixels: TArray<TAlphaColor>;
begin
  Result := FPixels;
end;

function TArcadeBoard.AudioSamples: TArray<SmallInt>;
begin
  Result := FSamples;
end;

function TArcadeBoard.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  Result := ReadAchievementMemoryBlock(Address, Buffer, Count, Pointer(FRAM), Length(FRAM));
end;

function TArcadeBoard.Battery: TBytes;
begin
  Result := nil;
end;

procedure TArcadeBoard.LoadBattery(const Data: TBytes);
begin
end;

procedure TArcadeBoard.SerializeState(State: TStateArchive);
begin
  State.Field(FFrameNumber, SizeOf(FFrameNumber));
  State.Field(FCoins, SizeOf(FCoins));
  State.Field(DIP, SizeOf(DIP));
  if Length(FRAM) > 0 then
    State.Field(FRAM[0], Length(FRAM));
  State.Field(FPixels[0], Length(FPixels) * SizeOf(TAlphaColor));
end;

procedure LoadCatalog;
begin
  SetLength(Games, Length(Catalog));
  for var I := 0 to High(Games) do
    Games[I] := TSegaArcadeRomSet.Parse(Catalog[I]);
end;

initialization
  LoadCatalog;

end.

