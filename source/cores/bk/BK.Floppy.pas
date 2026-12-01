unit BK.Floppy;

interface

uses
  System.SysUtils, Core.Snapshots;

const
  BKFloppyMaxSize = 84 * 2 * 10 * 512;

type
  TBKFloppy = class
  private
    const
      SectorSize = 512;
      TrackWords = 3125;
      Motor = $10;
      SideSelect = $20;
      StepIn = $40;
      StepHead = $80;
      ReadSync = $100;
      WriteMarker = $200;
      ReadyWord = $80;
      CRCGood = $4000;
  private
    type
      TControllerState = packed record
        Command, Status, Data: Word;
        Track: array[0..3] of Byte;
        Position, Phase: Integer;
        SearchMarker: Boolean;
        FieldRemaining: Integer;
        Writing, ShiftFull, BufferFull, MarkNext, ShiftMarked, BufferMarked: Boolean;
        WriteCRCActive: Boolean;
        Shift, Buffer, WriteCRC: Word;
      end;
  private
    FState: TControllerState;
    FImage, FOriginalImage: TBytes;
    FImageChanged, FTrackChanged, FOverlayLoaded: Boolean;
    FSides: Integer;
    FWordCycles: Integer;
    FWriteProtected: Boolean;
    FTrack: array[0..TrackWords - 1] of Word;
    FFields: array[0..TrackWords - 1] of Word;
    FTrackNumber, FTrackSide: Integer;
    function Drive: Integer;
    procedure EncodeTrack(Track, Side: Integer);
    procedure ShiftWord;
    procedure ShiftWriteWord;
    procedure FlushTrack;
    class function AddCRC(CRC, Value: Word): Word; static;
  public
    constructor Create(const Image: TBytes; Clock: Integer; const Overlay: TBytes = nil; WriteProtected: Boolean = False);
    class function ValidSize(Size: Int64): Boolean; static;
    procedure Reset(Cold: Boolean = False);
    procedure Advance(Cycles: Integer);
    function ReadStatus: Word;
    function ReadData: Word;
    procedure WriteCommand(Value, Mask: Word);
    procedure WriteData(Value, Mask: Word);
    function ChangedImage: TBytes;
    procedure TransferState(State: TStateArchive);
    property Command: Word read FState.Command;
  end;

implementation

uses
  System.Classes, System.Math;

class function TBKFloppy.ValidSize(Size: Int64): Boolean;
begin
  Result := (Size >= SectorSize) and (Size <= BKFloppyMaxSize);
end;

constructor TBKFloppy.Create(const Image: TBytes; Clock: Integer; const Overlay: TBytes; WriteProtected: Boolean);
begin
  inherited Create;
  if not ValidSize(Length(Image)) then
    raise EArgumentException.Create('Invalid BK floppy image size.');
  FOriginalImage := Image;
  FWriteProtected := WriteProtected;
  FImage := Image;
  FOverlayLoaded := Length(Overlay) > 0;
  if FOverlayLoaded then
  begin
    if not ValidSize(Length(Overlay)) then
      raise EArgumentException.Create('Invalid BK floppy save image size.');
    FImage := Overlay;
    FImageChanged := True;
  end;
  FWordCycles := Clock div 15625;
  FSides := 2;
  if Length(Image) = 80 * 10 * SectorSize then
    FSides := 1;
  Reset(True);
end;

procedure TBKFloppy.Reset(Cold: Boolean);
begin
  FlushTrack;
  var Previous := FState;
  FState := Default(TControllerState);
  if not Cold then
  begin
    FState.Track := Previous.Track;
    FState.Position := Previous.Position;
  end;
  FTrackNumber := -1;
  FTrackSide := -1;
end;

function TBKFloppy.Drive: Integer;
begin
  var Selection := FState.Command and $F;
  for var Index := 0 to 3 do
    if (Selection and (1 shl Index)) <> 0 then
      Exit(Index);
  Result := -1;
end;

class function TBKFloppy.AddCRC(CRC, Value: Word): Word;
begin
  var Accumulator := Integer(CRC) xor Value;
  for var Bit := 1 to 16 do
    if (Accumulator and $8000) = 0 then
      Accumulator := (Accumulator shl 1) and $FFFF
    else
      Accumulator := ((Accumulator shl 1) xor $1021) and $FFFF;
  Result := Accumulator;
end;

procedure TBKFloppy.FlushTrack;
begin
  if not FTrackChanged then
    Exit;
  FTrackChanged := False;
  if (FTrackNumber < 0) or (FTrackSide < 0) or (FTrackSide >= FSides) then
    Exit;
  // Match a data field to its preceding, valid sector header.
  var Sector := 0;
  for var Index := Low(FTrack) to High(FTrack) - 258 do
  begin
    if FTrack[Index] <> $A1A1 then
      Continue;
    if FTrack[Index + 1] = $A1FE then
    begin
      Sector := 0;
      if (FTrack[Index + 2] <> ((FTrackNumber shl 8) or FTrackSide)) or
        ((FTrack[Index + 3] and $FF) <> 2) then
        Continue;
      var CRC := Word($FFFF);
      for var Header := Index to Index + 4 do
        CRC := AddCRC(CRC, FTrack[Header]);
      if CRC = 0 then
        Sector := FTrack[Index + 3] shr 8;
    end
    else if (FTrack[Index + 1] = $A1FB) and (Sector >= 1) and (Sector <= 10) then
    begin
      var CRC := Word($FFFF);
      for var DataIndex := Index to Index + 258 do
        CRC := AddCRC(CRC, FTrack[DataIndex]);
      if CRC = 0 then
      begin
        var Offset := ((FTrackNumber * FSides + FTrackSide) * 10 + Sector - 1) * SectorSize;
        SetLength(FImage, Max(Length(FImage), Offset + SectorSize));
        FImageChanged := True;
        for var DataIndex := 0 to SectorSize div 2 - 1 do
        begin
          var Value := FTrack[Index + 2 + DataIndex];
          FImage[Offset + 2 * DataIndex] := Value shr 8;
          FImage[Offset + 2 * DataIndex + 1] := Value and $FF;
        end;
      end;
      Sector := 0;
    end;
  end;
end;

function TBKFloppy.ChangedImage: TBytes;
begin
  FlushTrack;
  if FImageChanged or FOverlayLoaded then
    Result := FImage
  else
    Result := nil;
end;

procedure TBKFloppy.EncodeTrack(Track, Side: Integer);
var
  Position: Integer;

  procedure Put(Value: Byte);
  begin
    if Odd(Position) then
      FTrack[Position div 2] := FTrack[Position div 2] or Value
    else
      FTrack[Position div 2] := Word(Value) shl 8;
    Inc(Position);
  end;

  procedure Fill(Count: Integer; Value: Byte);
  begin
    for var Index := 1 to Count do
      Put(Value);
  end;

  procedure BeginField(Tag: Byte; BodySize: Integer; out Start: Integer);
  begin
    Start := Position;
    FFields[Position div 2] := (4 + BodySize + 2) div 2;
    Put($A1);
    Put($A1);
    Put($A1);
    Put(Tag);
  end;

  procedure FinishField(Start: Integer);
  begin
    var CRC := Word($FFFF);
    for var Index := Start div 2 to Position div 2 - 1 do
      CRC := AddCRC(CRC, FTrack[Index]);
    Put(CRC shr 8);
    Put(CRC and $FF);
  end;

begin
  FlushTrack;
  FillChar(FFields, SizeOf(FFields), 0);
  Position := 0;
  var SectorOffset := (Track * FSides + Side) * 10 * SectorSize;
  for var Sector := 1 to 10 do
  begin
    Fill(36 + 6 * Ord(Sector = 1), $4E);
    Fill(12, 0);
    var Start: Integer;
    BeginField($FE, 4, Start);
    Put(Track);
    Put(Side);
    Put(Sector);
    Put(2);
    FinishField(Start);
    Fill(22, $4E);
    Fill(12, 0);
    BeginField($FB, SectorSize, Start);
    for var ByteIndex := SectorOffset to SectorOffset + SectorSize - 1 do
      if (Side < FSides) and (ByteIndex < Length(FImage)) then
        Put(FImage[ByteIndex])
      else
        Put(0);
    FinishField(Start);
    Inc(SectorOffset, SectorSize);
  end;
  Fill(TrackWords * 2 - Position, $4E);
  FTrackNumber := Track;
  FTrackSide := Side;
end;

procedure TBKFloppy.ShiftWriteWord;
begin
  if not FState.ShiftFull then
  begin
    if FState.WriteCRCActive then
    begin
      FTrack[FState.Position] := FState.WriteCRC;
      FTrackChanged := True;
      FFields[FState.Position] := 0;
      FState.WriteCRCActive := False;
      FState.Status := FState.Status or CRCGood;
    end;
    Exit;
  end;

  var Value := Swap(FState.Shift);
  FTrack[FState.Position] := Value;
  FTrackChanged := True;
  if FState.ShiftMarked then
  begin
    FState.WriteCRC := $FFFF;
    FState.WriteCRCActive := True;
    FFields[FState.Position] := 1;
  end
  else
    FFields[FState.Position] := 0;
  if FState.WriteCRCActive then
    FState.WriteCRC := AddCRC(FState.WriteCRC, Value);

  FState.Shift := FState.Buffer;
  FState.ShiftMarked := FState.BufferMarked;
  FState.ShiftFull := FState.BufferFull;
  FState.BufferFull := False;
  FState.Status := FState.Status or ReadyWord;
end;

procedure TBKFloppy.ShiftWord;
begin
  Inc(FState.Position);
  if FState.Position = TrackWords then
    FState.Position := 0;
  if Drive <> 0 then
    Exit;
  var Side := Ord((FState.Command and SideSelect) <> 0);
  if (FTrackNumber <> FState.Track[0]) or (FTrackSide <> Side) then
    EncodeTrack(FState.Track[0], Side);
  if FState.Writing then
  begin
    ShiftWriteWord;
    Exit;
  end;
  var Position := FState.Position;
  if FState.SearchMarker then
  begin
    if FFields[Position] = 0 then
      Exit;
    FState.SearchMarker := False;
    FState.FieldRemaining := FFields[Position];
  end;
  FState.Data := FTrack[Position];
  FState.Status := FState.Status or ReadyWord;
  if FState.FieldRemaining > 0 then
  begin
    Dec(FState.FieldRemaining);
    if FState.FieldRemaining = 0 then
      FState.Status := FState.Status or CRCGood;
  end;
end;

procedure TBKFloppy.Advance(Cycles: Integer);
begin
  if (FState.Command and Motor) = 0 then
    Exit;
  Inc(FState.Phase, Cycles);
  while FState.Phase >= FWordCycles do
  begin
    Dec(FState.Phase, FWordCycles);
    ShiftWord;
  end;
end;

function TBKFloppy.ReadStatus: Word;
begin
  var Selected := Drive;
  if Selected < 0 then
    Exit(0);
  Result := Ord(FState.Track[Selected] = 0);
  if Selected <> 0 then
    Exit(Result or $8000);
  if FWriteProtected then
    Result := Result or 4;
  if FState.Position < 15 then
    Result := Result or $8000;
  if (FState.Command and Motor) <> 0 then
    Result := Result or 2 or FState.Status;
end;

function TBKFloppy.ReadData: Word;
begin
  FState.Status := FState.Status and not ReadyWord;
  FState.SearchMarker := False;
  if FState.Writing then
  begin
    FState.Writing := False;
    FState.ShiftFull := False;
    FState.BufferFull := False;
    FState.MarkNext := False;
    FState.WriteCRCActive := False;
    FlushTrack;
    FTrackNumber := -1;
  end;
  if Drive = 0 then
    Result := FState.Data
  else
    Result := 0;
end;

procedure TBKFloppy.WriteCommand(Value, Mask: Word);
begin
  var Previous := FState.Command;
  var OldDrive := Drive;
  FState.Command := (Previous and not Mask) or Value;
  var Selected := Drive;
  if (Selected <> OldDrive) or (((Previous xor FState.Command) and (Motor or SideSelect)) <> 0) then
  begin
    FState.Status := 0;
    FState.FieldRemaining := 0;
    FState.SearchMarker := False;
    FState.Writing := False;
    FState.ShiftFull := False;
    FState.BufferFull := False;
    FState.MarkNext := False;
    FState.WriteCRCActive := False;
    FlushTrack;
  end;
  if FState.Writing and ((Value and WriteMarker) <> 0) then
  begin
    FState.MarkNext := True;
    FState.Status := FState.Status and not CRCGood;
  end;
  if Selected < 0 then
    Exit;
  if (Value and StepHead) <> 0 then
  begin
    if (FState.Command and StepIn) <> 0 then
    begin
      if FState.Track[Selected] < 83 then
        Inc(FState.Track[Selected]);
    end
    else if FState.Track[Selected] > 0 then
      Dec(FState.Track[Selected]);
    FState.Status := 0;
    FState.FieldRemaining := 0;
  end;
  if ((Previous and ReadSync) <> 0) and ((FState.Command and ReadSync) = 0) then
  begin
    FState.SearchMarker := True;
    FState.FieldRemaining := 0;
    FState.Status := 0;
  end;
end;

procedure TBKFloppy.WriteData(Value, Mask: Word);
begin
  if FWriteProtected or (Drive <> 0) or ((FState.Command and Motor) = 0) then
    Exit;
  FState.Writing := True;
  FState.SearchMarker := False;
  FState.FieldRemaining := 0;
  if not FState.ShiftFull then
  begin
    FState.Shift := (FState.Shift and not Mask) or Value;
    FState.ShiftMarked := FState.MarkNext;
    FState.ShiftFull := True;
    FState.Status := FState.Status or ReadyWord;
  end
  else
  begin
    FState.Buffer := (FState.Buffer and not Mask) or Value;
    FState.BufferMarked := FState.MarkNext;
    FState.BufferFull := True;
    FState.Status := FState.Status and not ReadyWord;
  end;
  FState.MarkNext := False;
end;

procedure TBKFloppy.TransferState(State: TStateArchive);
begin
  var Saved := FState;
  var Track := FTrack;
  var Fields := FFields;
  var TrackNumber := FTrackNumber;
  var TrackSide := FTrackSide;
  var DirtyTrack := FTrackChanged;
  var Image: TBytes;
  if FImageChanged then
    Image := FImage;
  State.Field(Saved, SizeOf(Saved));
  State.Field(Track, SizeOf(Track));
  State.Field(Fields, SizeOf(Fields));
  State.Field(TrackNumber, SizeOf(TrackNumber));
  State.Field(TrackSide, SizeOf(TrackSide));
  State.Field(DirtyTrack, SizeOf(DirtyTrack));
  State.OptionalBytes(Image, BKFloppyMaxSize);
  if State.Loading then
  begin
    if (Saved.Position < 0) or (Saved.Position >= TrackWords) or
      (Saved.Phase < 0) or (Saved.Phase >= FWordCycles) or
      (Saved.FieldRemaining < 0) or (Saved.FieldRemaining > (SectorSize + 6) div 2) then
      raise EReadError.Create('Invalid BK floppy state.');
    for var Cylinder in Saved.Track do
      if Cylinder > 83 then
        raise EReadError.Create('Invalid BK floppy head position.');
    if (TrackNumber < -1) or (TrackNumber > 83) or (TrackSide < -1) or (TrackSide > 1) then
      raise EReadError.Create('Invalid BK floppy track cache.');
    for var FieldLength in Fields do
      if FieldLength > (SectorSize + 6) div 2 then
        raise EReadError.Create('Invalid BK floppy field length.');
    FState := Saved;
    if FWriteProtected then
    begin
      FState.Writing := False;
      FState.ShiftFull := False;
      FState.BufferFull := False;
      FState.MarkNext := False;
      FState.WriteCRCActive := False;
    end;
    FTrack := Track;
    FFields := Fields;
    FTrackNumber := TrackNumber;
    FTrackSide := TrackSide;
    FTrackChanged := DirtyTrack;
    FImageChanged := Length(Image) <> 0;
    if FImageChanged then
      FImage := Image
    else
      FImage := FOriginalImage;
  end;
end;

end.

