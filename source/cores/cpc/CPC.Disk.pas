unit CPC.Disk;

interface

uses
  System.SysUtils, System.Classes, Core.Snapshots;

const
  CPCMaxDiskSize = $400000;

type
  TCPCSector = record
    C, H, R, N: Byte;
    Offset, Size, Header: Integer;
  end;

  TCPCDisk = class
  private
    type
      TPhase = (Command, ReadData, WriteData, Reply);

      TRegisters = packed record
        Phase: TPhase;
        Motor, Dirty: Boolean;
        Cylinder, Rotation: array[0..1] of Byte;
        SeekPending: Byte;
        Command: array[0..8] of Byte;
        Reply: array[0..6] of Byte;
        CommandCount, CommandSize, ReplySize, ReplyIndex: Integer;
        Offset, Count: Integer;
        WeakRead: Cardinal;
        ST1, ST2: Byte;
      end;
  private
    FImage, FBase: TBytes;
    FTracks: TArray<TArray<TCPCSector>>;
    FSides: Integer;
    FState: TRegisters;
    FWriteProtected: Boolean;
    function TrackIndex: Integer;
    function Ready: Boolean;
    procedure Execute;
    procedure SelectSector;
    procedure FinishSector;
    procedure Reply(ST0, ST1, ST2, C, H, R, N: Byte);
  public
    constructor Create(const Image: TBytes; WriteProtected: Boolean);
    procedure Reset;
    procedure SetMotor(Value: Boolean);
    procedure ReplaceInDrive(Previous: TCPCDisk);
    function Status: Byte;
    function ReadByte: Byte;
    procedure WriteByte(Value: Byte);
    function AutoCommand(const Title: string): string;
    function ChangedImage: TBytes;
    procedure TransferState(State: TStateArchive);
  end;

function CPCDiskHeader(const Data: TBytes): Boolean;

implementation

uses
  System.Math;

function HasMagic(const Data: TBytes; Offset: Integer; const Magic: AnsiString): Boolean;
begin
  Result := (Offset >= 0) and (Offset <= Length(Data) - Length(Magic)) and
    CompareMem(@Data[Offset], PAnsiChar(Magic), Length(Magic));
end;

function CPCDiskHeader(const Data: TBytes): Boolean;
begin
  Result := HasMagic(Data, 0, 'MV - CPCEMU') or HasMagic(Data, 0, 'EXTENDED CPC DSK');
end;

constructor TCPCDisk.Create(const Image: TBytes; WriteProtected: Boolean);
begin
  inherited Create;
  FWriteProtected := WriteProtected;
  if Image = nil then
    Exit;
  if not CPCDiskHeader(Image) or (Length(Image) < 256) or (Length(Image) > CPCMaxDiskSize) then
    raise EReadError.Create('Invalid Amstrad CPC disk image.');
  var Extended := Image[0] = Ord('E');
  FSides := Image[$31];
  var TrackCount := Integer(Image[$30]) * FSides;
  if (TrackCount = 0) or (TrackCount > 204) or (FSides > 2) then
    raise EReadError.Create('Invalid Amstrad CPC disk geometry.');
  SetLength(FTracks, TrackCount);
  var TrackOffset := 256;
  for var Track := 0 to TrackCount - 1 do
  begin
    var TrackSize := Integer(Image[$32]) + (Integer(Image[$33]) shl 8);
    if Extended then
      TrackSize := Integer(Image[$34 + Track]) shl 8;
    if TrackSize = 0 then
      Continue;
    // Some original-format images omit their unused final tracks.
    if not Extended and (TrackOffset = Length(Image)) then
      Break;
    if (TrackSize < 256) or (TrackOffset > Length(Image) - 256) or
      (Extended and (TrackOffset > Length(Image) - TrackSize)) or
      not HasMagic(Image, TrackOffset, 'Track-Info') then
      raise EReadError.Create('Invalid Amstrad CPC disk track.');
    var NumSectors := Image[TrackOffset + $15];
    if NumSectors > 29 then
      raise EReadError.Create('Invalid Amstrad CPC sector table.');
    SetLength(FTracks[Track], NumSectors);
    var DataOffset := TrackOffset + 256;
    for var Index := 0 to NumSectors - 1 do
    begin
      var Header := TrackOffset + $18 + Index * 8;
      var Sector: TCPCSector;
      Sector.C := Image[Header];
      Sector.H := Image[Header + 1];
      Sector.R := Image[Header + 2];
      Sector.N := Image[Header + 3];
      Sector.Offset := DataOffset;
      Sector.Header := Header;
      if Extended then
        Sector.Size := Integer(Image[Header + 6]) + (Integer(Image[Header + 7]) shl 8)
      else
        Sector.Size := 128 shl Min(7, Image[TrackOffset + $14]);
      if DataOffset > TrackOffset + TrackSize - Sector.Size then
        raise EReadError.Create('Truncated Amstrad CPC disk sector.');
      var NominalSize := Sector.Size;
      Sector.Size := Min(Sector.Size, Max(0, Length(Image) - DataOffset));
      if Sector.Size <> NominalSize then
        Sector.Size := 0;
      FTracks[Track][Index] := Sector;
      Inc(DataOffset, NominalSize);
    end;
    Inc(TrackOffset, TrackSize);
    if TrackOffset >= Length(Image) then
      Break;
  end;
  FBase := Image;
  FImage := Copy(Image);
end;

procedure TCPCDisk.Reset;
begin
  var Dirty := FState.Dirty;
  FState := Default(TRegisters);
  FState.Dirty := Dirty;
end;

procedure TCPCDisk.ReplaceInDrive(Previous: TCPCDisk);
begin
  FState.Motor := Previous.FState.Motor;
  FState.Cylinder := Previous.FState.Cylinder;
  FState.SeekPending := Previous.FState.SeekPending;
end;

procedure TCPCDisk.SetMotor(Value: Boolean);
begin
  FState.Motor := Value;
end;

function TCPCDisk.Ready: Boolean;
begin
  Result := FState.Motor and (FImage <> nil) and ((FState.Command[1] and 3) = 0);
end;

function TCPCDisk.TrackIndex: Integer;
begin
  Result := -1;
  if not Ready then
    Exit;
  var Side := (FState.Command[1] shr 2) and 1;
  if Side < FSides then
    Result := FState.Cylinder[0] * FSides + Side;
  if Result >= Length(FTracks) then
    Result := -1;
end;

function TCPCDisk.Status: Byte;
begin
  case FState.Phase of
    TPhase.ReadData:
      Result := $F0;
    TPhase.WriteData:
      Result := $B0;
    TPhase.Reply:
      Result := $D0;
  else
    Result := $80 or (Ord(FState.CommandCount <> 0) shl 4);
  end;
end;

procedure TCPCDisk.Reply(ST0, ST1, ST2, C, H, R, N: Byte);
begin
  FState.Reply[0] := ST0;
  FState.Reply[1] := ST1;
  FState.Reply[2] := ST2;
  FState.Reply[3] := C;
  FState.Reply[4] := H;
  FState.Reply[5] := R;
  FState.Reply[6] := N;
  FState.ReplyIndex := 0;
  FState.ReplySize := 7;
  FState.Phase := TPhase.Reply;
end;

procedure TCPCDisk.SelectSector;
begin
  var Drive := FState.Command[1] and 7;
  if not Ready then
  begin
    Reply($48 or Drive, 0, 0, FState.Command[2], FState.Command[3], FState.Command[4], FState.Command[5]);
    Exit;
  end;
  var Reading := (FState.Command[0] and $1F) in [2, 6, 12];
  if not Reading and FWriteProtected then
  begin
    Reply($40 or Drive, 2, 0, FState.Command[2], FState.Command[3], FState.Command[4], FState.Command[5]);
    Exit;
  end;
  var Track := TrackIndex;
  if Track >= 0 then
  begin
    var Sectors := FTracks[Track];
    var Side := (Drive shr 2) and 1;
    for var Index := 0 to High(Sectors) do
    begin
      var Rotated := (Index + FState.Rotation[Side]) mod Length(Sectors);
      var Sector := Sectors[Rotated];
      if (Sector.C <> FState.Command[2]) or (Sector.H <> FState.Command[3]) or
        (Sector.R <> FState.Command[4]) or (Sector.N <> FState.Command[5]) or (Sector.Size = 0) then
        Continue;
      FState.Rotation[Side] := Byte((Rotated + 1) mod Length(Sectors));
      FState.Offset := Sector.Offset;
      var Nominal := 128 shl Min(7, Sector.N);
      if Sector.N = 0 then
        Nominal := Min(128, Max(1, FState.Command[8]));
      FState.Count := Min(Nominal, Sector.Size);
      if Reading then
      begin
        if (Sector.Size > Nominal) and (Sector.Size mod Nominal = 0) then
        begin
          Inc(FState.Offset, Integer(FState.WeakRead mod Cardinal(Sector.Size div Nominal)) * Nominal);
          FState.WeakRead := (FState.WeakRead + 1) and $FFFF;
        end;
        FState.ST1 := FImage[Sector.Header + 4];
        FState.ST2 := FImage[Sector.Header + 5];
        FState.Phase := TPhase.ReadData;
      end
      else
      begin
        FImage[Sector.Header + 4] := 0;
        FImage[Sector.Header + 5] := $40 * Ord((FState.Command[0] and $1F) = 9);
        FState.ST1 := 0;
        FState.ST2 := 0;
        FState.Phase := TPhase.WriteData;
      end;
      Exit;
    end;
  end;
  Reply($40 or Drive, 4, 0, FState.Command[2], FState.Command[3], FState.Command[4], FState.Command[5]);
end;

procedure TCPCDisk.FinishSector;
begin
  var Drive := FState.Command[1] and 7;
  if (FState.ST1 <> 0) or (FState.ST2 <> 0) then
    Reply($40 or Drive, FState.ST1, FState.ST2, FState.Command[2], FState.Command[3], FState.Command[4], FState.Command[5])
  else if FState.Command[4] = FState.Command[6] then
    Reply($40 or Drive, $80, 0, FState.Command[2], FState.Command[3], FState.Command[4], FState.Command[5])
  else
  begin
    FState.Command[4] := Byte((Integer(FState.Command[4]) + 1) and $FF);
    SelectSector;
  end;
end;

procedure TCPCDisk.Execute;
begin
  var Drive := FState.Command[1] and 7;
  var UnitNumber := Drive and 3;
  case FState.Command[0] and $1F of
    2, 5, 6, 9, 12:
      SelectSector;
    3:
      Exit;
    4:
      begin
        Reply(Drive or (Ord(Ready) shl 5) or (Ord(FWriteProtected) shl 6) or
          (Ord((UnitNumber = 0) and (FState.Cylinder[0] = 0)) shl 4), 0, 0, 0, 0, 0, 0);
        FState.ReplySize := 1;
      end;
    7, 15:
      if UnitNumber < 2 then
      begin
        if FState.Command[0] and $1F = 7 then
          FState.Cylinder[UnitNumber] := 0
        else
          FState.Cylinder[UnitNumber] := FState.Command[2];
        FState.SeekPending := FState.SeekPending or (1 shl UnitNumber);
      end;
    8:
      begin
        for var Index := 0 to 1 do
          if FState.SeekPending and (1 shl Index) <> 0 then
          begin
            FState.SeekPending := FState.SeekPending and not (1 shl Index);
            Reply($20 or Index, FState.Cylinder[Index], 0, 0, 0, 0, 0);
            FState.ReplySize := 2;
            Exit;
          end;
        Reply($80, 0, 0, 0, 0, 0, 0);
        FState.ReplySize := 1;
      end;
    10:
      begin
        var Track := TrackIndex;
        if (Track < 0) or (Length(FTracks[Track]) = 0) then
        begin
          Reply($40 or Drive or (Ord(not Ready) shl 3), 4, 0, 0, 0, 0, 0);
          Exit;
        end;
        var Side := (Drive shr 2) and 1;
        var Index := FState.Rotation[Side] mod Length(FTracks[Track]);
        var Sector := FTracks[Track][Index];
        FState.Rotation[Side] := Byte((Index + 1) mod Length(FTracks[Track]));
        Reply(Drive, 0, 0, Sector.C, Sector.H, Sector.R, Sector.N);
      end;
    13:
      Reply($40 or Drive, $02, 0, 0, 0, 0, 0);
  else
    Reply($80, 0, 0, 0, 0, 0, 0);
    FState.ReplySize := 1;
  end;
end;

function TCPCDisk.ReadByte: Byte;
begin
  Result := $FF;
  case FState.Phase of
    TPhase.ReadData:
      begin
        Result := FImage[FState.Offset];
        Inc(FState.Offset);
        Dec(FState.Count);
        if FState.Count = 0 then
          FinishSector;
      end;
    TPhase.Reply:
      begin
        Result := FState.Reply[FState.ReplyIndex];
        Inc(FState.ReplyIndex);
        if FState.ReplyIndex = FState.ReplySize then
          FState.Phase := TPhase.Command;
      end;
  end;
end;

procedure TCPCDisk.WriteByte(Value: Byte);
const
  Lengths: array[0..31] of Byte = (1, 1, 9, 3, 2, 9, 9, 2, 1, 9, 2, 1, 9, 6, 1, 3,
    1, 9, 1, 1, 1, 1, 1, 1, 1, 9, 1, 1, 1, 9, 1, 1);
begin
  case FState.Phase of
    TPhase.Command:
      begin
        if FState.CommandCount = 0 then
          FState.CommandSize := Lengths[Value and $1F];
        FState.Command[FState.CommandCount] := Value;
        Inc(FState.CommandCount);
        if FState.CommandCount = FState.CommandSize then
        begin
          FState.CommandCount := 0;
          Execute;
        end;
      end;
    TPhase.WriteData:
      begin
        FImage[FState.Offset] := Value;
        FState.Dirty := True;
        Inc(FState.Offset);
        Dec(FState.Count);
        if FState.Count = 0 then
          FinishSector;
      end;
  end;
end;

function CompactCPCName(const Name: string): string;
begin
  Result := '';
  for var Ch in Name.ToUpperInvariant do
    if CharInSet(Ch, ['A'..'Z', '0'..'9']) then
      Result := Result + Ch;
end;

function TCPCDisk.AutoCommand(const Title: string): string;
begin
  Result := '';
  if Length(FTracks) = 0 then
    Exit;
  var DirectoryTrack := 0;
  for var Sector in FTracks[0] do
  begin
    if Sector.R = $41 then
      DirectoryTrack := 2 * FSides;
    if Sector.R = $01 then
      DirectoryTrack := FSides;
  end;
  if DirectoryTrack >= Length(FTracks) then
    Exit;
  var BaseTitle := ChangeFileExt(ExtractFileName(Title.Replace('/', PathDelim)), '');
  var Metadata := Pos('(', BaseTitle);
  if Metadata > 0 then
    BaseTitle := Copy(BaseTitle, 1, Metadata - 1);
  var CompactTitle := CompactCPCName(BaseTitle);
  var Best := 0;
  for var Sector in FTracks[DirectoryTrack] do
  begin
    if ((Sector.R and $3F) < 1) or ((Sector.R and $3F) > 4) then
      Continue;
    for var Index := 0 to Min(Sector.Size, 512) div 32 - 1 do
    begin
      var Offset := Sector.Offset + Index * 32;
      if (FImage[Offset] <> 0) or (FImage[Offset + 12] <> 0) then
        Continue;
      var Name := '';
      for var I := 1 to 8 do
        Name := Name + Char(FImage[Offset + I] and $7F);
      Name := Name.TrimRight;
      if Name = '' then
        Continue;
      var Extension := '';
      for var I := 9 to 11 do
        Extension := Extension + Char(FImage[Offset + I] and $7F);
      Extension := Extension.TrimRight;
      var Score: Integer;
      if Extension = 'BAS' then
        Score := 30
      else if Extension = '' then
        Score := 20
      else if Extension = 'BIN' then
        Score := 10
      else
        Continue;
      var CompactName := CompactCPCName(Name);
      if (Length(CompactName) >= 3) and CompactTitle.StartsWith(CompactName) then
        Inc(Score, 20)
      else if (Name = 'DISC') or (Name = 'DISK') or (Name = 'MENU') or
        (Name = 'LOADER') or (Name = 'START') or (Name = 'BOOT') then
        Inc(Score, 12);
      if Score <= Best then
        Continue;
      var Valid := True;
      for var Ch in Name do
        if not CharInSet(Ch, ['A'..'Z', '0'..'9', ' ', '_', '-', '+', '!']) then
          Valid := False;
      if not Valid then
        Continue;
      Best := Score;
      Result := 'RUN"' + Name;
      if Extension <> '' then
        Result := Result + '.' + Extension;
    end;
  end;
  if (Best = 0) and (DirectoryTrack <> 0) then
    Result := '|CPM';
end;

function TCPCDisk.ChangedImage: TBytes;
begin
  if FState.Dirty then
    Result := FImage
  else
    Result := nil;
end;

procedure TCPCDisk.TransferState(State: TStateArchive);
begin
  State.Field(FState, SizeOf(FState));
  if (Ord(FState.Phase) > Ord(High(TPhase))) or (FState.CommandCount < 0) or
    (FState.CommandCount > High(FState.Command)) or (FState.CommandSize < 0) or
    (FState.CommandSize > Length(FState.Command)) or (FState.ReplySize < 0) or
    (FState.ReplySize > Length(FState.Reply)) or (FState.ReplyIndex < 0) or
    (FState.ReplyIndex > FState.ReplySize) or
    ((FState.Phase = TPhase.Reply) and (FState.ReplyIndex >= FState.ReplySize)) or
    (FState.Offset < 0) or (FState.Count < 0) or (FState.Offset > Length(FBase) - FState.Count) or
    ((FState.Phase in [TPhase.ReadData, TPhase.WriteData]) and (FState.Count = 0)) then
    raise EReadError.Create('Invalid Amstrad CPC disk state.');
  if State.Loading then
    FImage := Copy(FBase);
  if Length(FImage) <> 0 then
    State.Field(FImage[0], Length(FImage));
end;

end.

