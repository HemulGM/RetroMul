unit RM.Tune.Playlists;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, Audio.Types;

const
  TuneQueue = 0;
  TuneRecent = 1;
  TuneFavorites = 2;
  FirstUserPlaylist = 3;
  RecentTrackLimit = 50;
  // Some chip music loops forever and has no end marker.
  DefaultTuneSeconds = 180;

type
  TTuneRepeat = (Off, All, One);
  // Ordinals match ComboBoxVisualization and the persisted mode.

  TTuneVisualization = (Bars, Curve, Spectrogram, Peaks, Mirrored, Radial, LED,
    StereoBars, StereoCurves, Phase, Meters);

  TTuneTrack = record
    Location, FileName, Title, Game, Artist, platform: string;
    Index: Integer;
    Seconds: Double;
    function SameTrack(const Other: TTuneTrack): Boolean;
    function Matches(const Query: string): Boolean;
    function Extension: string;
    class function FromInfo(const Path, Name: string; const Info: TAudioInfo; Track: Integer): TTuneTrack; static;
  end;

  TTuneRowKind = (Track, Group, Child);

  TTuneRow = record
    Kind: TTuneRowKind;
    Index, TrackCount: Integer;
    Expanded: Boolean;
  end;

  TTunePlaylist = class(TList<TTuneTrack>)
  public
    Name: string;
    function FindTrack(const Track: TTuneTrack): Integer;
    function IncludeTrack(const Track: TTuneTrack): Integer;
    procedure Merge(const Tracks: TList<TTuneTrack>);
    procedure RemoveFileTracks(const Location: string);
    function Rows(const Query: string; Toggled: TStrings): TArray<TTuneRow>;
  end;

  TTuneLibrary = class
  private
    FLists: TObjectList<TTunePlaylist>;
    FOrder: TArray<TTuneTrack>;
    FSource: TTunePlaylist;
    FPosition: Integer;
    FShuffle: Boolean;
    procedure SetShuffle(Value: Boolean);
    procedure ShuffleOrder;
  public
    Selected, Volume: Integer;
    Visualization: TTuneVisualization;
    RepeatMode: TTuneRepeat;
    constructor Create;
    destructor Destroy; override;
    function AddPlaylist(const Name: string): Integer;
    procedure DeletePlaylist(Index: Integer);
    procedure Remember(const Track: TTuneTrack);
    procedure Start(List: TTunePlaylist; Index: Integer);
    procedure Changed(List: TTunePlaylist);
    function Step(Direction: Integer; Automatic: Boolean; out Track: TTuneTrack): Boolean;
    procedure Load(const Text: string);
    function Snapshot: TTuneLibrary;
    function Serialize: string;
    property Lists: TObjectList<TTunePlaylist> read FLists;
    property Source: TTunePlaylist read FSource;
    property Shuffle: Boolean read FShuffle write SetShuffle;
  end;

implementation

uses
  System.JSON, System.Math, System.StrUtils;

function TTuneTrack.SameTrack(const Other: TTuneTrack): Boolean;
begin
  Result := (Index = Other.Index) and SameFileName(Location, Other.Location);
end;

function TTuneTrack.Matches(const Query: string): Boolean;
begin
  Result := (Query = '') or ContainsText(Title + ' ' + Game + ' ' + Artist + ' ' + platform + ' ' + FileName, Query);
end;

function TTuneTrack.Extension: string;
begin
  Result := ExtractFileExt(FileName).ToLower;
end;

class function TTuneTrack.FromInfo(const Path, Name: string; const Info: TAudioInfo; Track: Integer): TTuneTrack;
begin
  Result := Default(TTuneTrack);
  Result.Location := Path;
  Result.FileName := Name;
  Result.Index := Track;
  Result.Seconds := -1;
  if Track < Length(Info.TrackDurations) then
    Result.Seconds := Info.TrackDurations[Track];
  Result.Title := Info.Title;
  if Result.Title = '' then
    Result.Title := ChangeFileExt(Name, '');
  Result.Artist := Info.Artist;
  if Info.TrackCount > 1 then
  begin
    Result.Game := Info.Title;
    if (Track < Length(Info.TrackNames)) and (Info.TrackNames[Track] <> '') then
      Result.Title := Info.TrackNames[Track]
    else
      Result.Title := Result.Title + Format(' · %.2d', [Track + 1]);
  end;
  case IndexStr(Result.Extension, ['.nsf', '.nsfe', '.spc', '.gbs', '.sid', '.hes', '.dsf', '.minidsf']) of
    0, 1:
      Result.platform := 'NES';
    2:
      begin
        Result.platform := 'SNES';
        Result.Game := Info.CopyrightText;
      end;
    3:
      Result.platform := 'Game Boy';
    4:
      Result.platform := 'Commodore 64';
    5:
      Result.platform := 'PC Engine';
    6, 7:
      Result.platform := 'Dreamcast';
  end;
  for var Field in Info.Metadata do
    if SameText(Field.Name, 'Game') then
      Result.Game := Field.Value
    else if SameText(Field.Name, 'System') then
      Result.platform := Field.Value;
end;

function TTunePlaylist.FindTrack(const Track: TTuneTrack): Integer;
begin
  for var I := 0 to Count - 1 do
    if Items[I].SameTrack(Track) then
      Exit(I);
  Result := -1;
end;

function TTunePlaylist.IncludeTrack(const Track: TTuneTrack): Integer;
begin
  Result := FindTrack(Track);
  if Result < 0 then
    Result := Add(Track)
  else
    Items[Result] := Track;
end;

function FileKey(const Path: string): string;
begin
  {$IFDEF MSWINDOWS}
  Result := AnsiUpperCase(Path);
  {$ELSE}
  Result := Path;
  {$ENDIF}
end;

procedure TTunePlaylist.RemoveFileTracks(const Location: string);
begin
  // Tracks from the same file can be interleaved in history and favorites.
  var Key := FileKey(Location);
  var Kept := 0;
  for var I := 0 to Count - 1 do
    if FileKey(Items[I].Location) <> Key then
    begin
      if Kept <> I then
        Items[Kept] := Items[I];
      Inc(Kept);
    end;
  if Kept < Count then
    DeleteRange(Kept, Count - Kept);
end;

procedure TTunePlaylist.Merge(const Tracks: TList<TTuneTrack>);

  function Key(const Item: TTuneTrack): string;
  begin
    Result := FileKey(Item.Location) + #0 + Item.Index.ToString;
  end;

begin
  // Index once for the whole batch, including duplicates within the selection.
  var Positions := TDictionary<string, Integer>.Create(Count + Tracks.Count);
  try
    for var I := 0 to Count - 1 do
      Positions.TryAdd(Key(Items[I]), I);
    for var Item in Tracks do
    begin
      var K := Key(Item);
      var I: Integer;
      if Positions.TryGetValue(K, I) then
        Items[I] := Item
      else
        Positions.Add(K, Add(Item));
    end;
  finally
    Positions.Free;
  end;
end;

function TTunePlaylist.Rows(const Query: string; Toggled: TStrings): TArray<TTuneRow>;
type
  TLink = record
    Next, Count: Integer;
  end;
var
  Links: TArray<TLink>;
  RowsUsed: Integer;

  procedure Append(Kind: TTuneRowKind; Index: Integer);
  begin
    Result[RowsUsed] := Default(TTuneRow);
    Result[RowsUsed].Kind := Kind;
    Result[RowsUsed].Index := Index;
    Inc(RowsUsed);
  end;

begin
  // Link tracks by full location. The stored playlist and playback order stay flat.
  SetLength(Links, Count);
  var Heads := TDictionary<string, Integer>.Create(Count);
  try
    for var I := Count - 1 downto 0 do
    begin
      var K := FileKey(Items[I].Location);
      var Next: Integer;
      if Heads.TryGetValue(K, Next) then
      begin
        Links[I].Next := Next;
        Links[I].Count := Links[Next].Count + 1;
        Links[Next].Count := 0;
      end
      else
      begin
        Links[I].Next := -1;
        Links[I].Count := 1;
      end;
      Heads.AddOrSetValue(K, I);
    end;
  finally
    Heads.Free;
  end;

  SetLength(Result, Count + Count div 2);
  RowsUsed := 0;
  for var I := 0 to Count - 1 do
    if Links[I].Count = 1 then
    begin
      if Items[I].Matches(Query) then
        Append(TTuneRowKind.Track, I);
    end
    else if Links[I].Count > 1 then
    begin
      var Header := RowsUsed;
      var Expanded := (Query <> '') xor (Toggled.IndexOf(Items[I].Location) >= 0);
      var J := I;
      while J >= 0 do
      begin
        if Items[J].Matches(Query) then
        begin
          if Header = RowsUsed then
          begin
            Append(TTuneRowKind.Group, I);
            Result[Header].Expanded := Expanded;
            Result[Header].TrackCount := Links[I].Count;
          end;
          if Expanded then
            Append(TTuneRowKind.Child, J);
        end;
        J := Links[J].Next;
      end;
    end;
  SetLength(Result, RowsUsed);
end;

constructor TTuneLibrary.Create;
begin
  inherited;
  FLists := TObjectList<TTunePlaylist>.Create;
  for var I := 0 to FirstUserPlaylist - 1 do
    AddPlaylist('');
  Volume := 80;
end;

destructor TTuneLibrary.Destroy;
begin
  FLists.Free;
  inherited;
end;

function TTuneLibrary.AddPlaylist(const Name: string): Integer;
begin
  var List := TTunePlaylist.Create;
  List.Name := Name;
  Result := FLists.Add(List);
end;

procedure TTuneLibrary.DeletePlaylist(Index: Integer);
begin
  if Index < FirstUserPlaylist then
    Exit;
  if FSource = FLists[Index] then
  begin
    FSource := nil;
    FOrder := nil;
  end;
  FLists.Delete(Index);
  if Selected = Index then
    Selected := TuneQueue
  else if Selected > Index then
    Dec(Selected);
end;

procedure TTuneLibrary.Remember(const Track: TTuneTrack);
begin
  var Recent := FLists[TuneRecent];
  var I := Recent.FindTrack(Track);
  if I >= 0 then
    Recent.Delete(I);
  Recent.Insert(0, Track);
  while Recent.Count > RecentTrackLimit do
    Recent.Delete(Recent.Count - 1);
  // Do not rebuild FOrder. Playing the history itself moves its current row.
end;

procedure TTuneLibrary.ShuffleOrder;
begin
  for var I := High(FOrder) downto 1 do
  begin
    var J := Random(I + 1);
    var Temp := FOrder[J];
    FOrder[J] := FOrder[I];
    FOrder[I] := Temp;
  end;
end;

procedure TTuneLibrary.Start(List: TTunePlaylist; Index: Integer);
begin
  FSource := List;
  FOrder := List.ToArray;
  FPosition := Index;
  if FShuffle then
  begin
    ShuffleOrder;
    for var I := 0 to High(FOrder) do
      if FOrder[I].SameTrack(List[Index]) then
      begin
        FOrder[I] := FOrder[0];
        FOrder[0] := List[Index];
        Break;
      end;
    FPosition := 0;
  end;
end;

procedure TTuneLibrary.Changed(List: TTunePlaylist);
begin
  if (FSource <> List) or (Length(FOrder) = 0) then
    Exit;
  var Index := List.FindTrack(FOrder[FPosition]);
  if Index >= 0 then
    Start(List, Index)
  else
  begin
    FOrder := nil;
    FSource := nil;
  end;
end;

procedure TTuneLibrary.SetShuffle(Value: Boolean);
begin
  if FShuffle = Value then
    Exit;
  FShuffle := Value;
  if FSource <> nil then
    Changed(FSource);
end;

function TTuneLibrary.Step(Direction: Integer; Automatic: Boolean; out Track: TTuneTrack): Boolean;
begin
  Result := False;
  if Length(FOrder) = 0 then
    Exit;
  if not (Automatic and (RepeatMode = TTuneRepeat.One)) then
  begin
    var Next := FPosition + Direction;
    if (Next < 0) or (Next > High(FOrder)) then
    begin
      if Automatic and (RepeatMode <> TTuneRepeat.All) then
        Exit;
      Next := (Next + Length(FOrder)) mod Length(FOrder);
      if FShuffle and (Next = 0) and (Length(FOrder) > 1) then
      begin
        var Last := FOrder[FPosition];
        ShuffleOrder;
        if FOrder[0].SameTrack(Last) then
        begin
          FOrder[0] := FOrder[1];
          FOrder[1] := Last;
        end;
      end;
    end;
    FPosition := Next;
  end;
  Track := FOrder[FPosition];
  Result := True;
end;

function TTuneLibrary.Snapshot: TTuneLibrary;
begin
  Result := TTuneLibrary.Create;
  try
    Result.Selected := Selected;
    Result.Volume := Volume;
    Result.Visualization := Visualization;
    Result.RepeatMode := RepeatMode;
    Result.Shuffle := Shuffle;
    for var I := 0 to FLists.Count - 1 do
    begin
      if I >= FirstUserPlaylist then
        Result.AddPlaylist(FLists[I].Name);
      Result.Lists[I].AddRange(FLists[I]);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TTuneLibrary.Serialize: string;
begin
  var Root := TJSONObject.Create;
  try
    Root.AddPair('selected', Selected);
    Root.AddPair('shuffle', Shuffle);
    Root.AddPair('repeat', Ord(RepeatMode));
    Root.AddPair('visualization', Ord(Visualization));
    Root.AddPair('volume', Volume);
    var Groups := TJSONArray.Create;
    Root.AddPair('lists', Groups);
    for var List in FLists do
    begin
      var Tracks := TJSONArray.Create;
      Groups.AddElement(TJSONObject.Create.AddPair('name', List.Name).AddPair('tracks', Tracks));
      for var Track in List do
        Tracks.AddElement(TJSONObject.Create.AddPair('path', Track.Location).AddPair('file', Track.FileName)
          .AddPair('index', Track.Index).AddPair('title', Track.Title).AddPair('game', Track.Game)
          .AddPair('artist', Track.Artist).AddPair('platform', Track.platform).AddPair('seconds', Track.Seconds));
    end;
    Result := Root.ToJSON;
  finally
    Root.Free;
  end;
end;

procedure TTuneLibrary.Load(const Text: string);
begin
  var Root := TJSONObject.ParseJSONValue(Text);
  try
    if not (Root is TJSONObject) then
      raise EConvertError.Create('Invalid RetroTune playlist data');
    var Groups := Root.GetValue<TJSONArray>('lists');
    for var I := 0 to Groups.Count - 1 do
    begin
      var Group := Groups.Items[I];
      if I >= FirstUserPlaylist then
        AddPlaylist(Group.GetValue<string>('name'));
      var List := FLists[I];
      for var Item in Group.GetValue<TJSONArray>('tracks') do
      begin
        var Track: TTuneTrack;
        Track.Location := Item.GetValue<string>('path');
        Track.FileName := Item.GetValue<string>('file');
        Track.Index := Item.GetValue<Integer>('index');
        Track.Title := Item.GetValue<string>('title');
        Track.Game := Item.GetValue<string>('game', '');
        Track.Artist := Item.GetValue<string>('artist', '');
        Track.platform := Item.GetValue<string>('platform', '');
        Track.Seconds := Item.GetValue<Double>('seconds', -1);
        if (Track.Index >= 0) and (Track.Location <> '') then
          List.Add(Track);
        if (I = TuneRecent) and (List.Count = RecentTrackLimit) then
          Break;
      end;
    end;
    Selected := EnsureRange(Root.GetValue<Integer>('selected', 0), 0, FLists.Count - 1);
    Shuffle := Root.GetValue<Boolean>('shuffle', False);
    RepeatMode := TTuneRepeat(EnsureRange(Root.GetValue<Integer>('repeat', 0), 0, 2));
    var Mode := Root.GetValue<Integer>('visualization', 0);
    if InRange(Mode, 0, Ord(High(TTuneVisualization))) then
      Visualization := TTuneVisualization(Mode);
    Volume := EnsureRange(Root.GetValue<Integer>('volume', 80), 0, 100);
  finally
    Root.Free;
  end;
end;

end.

