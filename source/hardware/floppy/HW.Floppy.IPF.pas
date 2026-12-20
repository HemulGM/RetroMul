unit HW.Floppy.IPF;

interface

uses
  System.SysUtils, System.Classes, System.Math;

const
  IPFWeakCell = 2; // Only emitted when the drive requests unstable cells.

type
  TIPFTrack = record
    Blocks, Offset, Size: Integer;
    StartBit, Density: Cardinal;
  end;

  TIPFImage = record
  private
    FImage: TBytes;
    FEncoder: Integer;
    function BE32(P: Integer): Cardinal;
  public
    Tracks: array[0..85, 0..1] of TIPFTrack;
    procedure Load(const Image: TBytes);
    function CellPeriods(const Track: TIPFTrack): TArray<Word>;
    function Decode(const Track: TIPFTrack; MarkWeak: Boolean = False): TBytes;
  end;

implementation

uses
  System.ZLib;

procedure Invalid;
begin
  raise EReadError.Create('Invalid IPF floppy image');
end;

function TIPFImage.BE32(P: Integer): Cardinal;
begin
  if (P < 0) or (P > Length(FImage) - 4) then
    Invalid;
  Result := Cardinal(FImage[P]) shl 24 or Cardinal(FImage[P + 1]) shl 16 or
    Cardinal(FImage[P + 2]) shl 8 or FImage[P + 3];
end;

procedure TIPFImage.Load(const Image: TBytes);
type
  TIndex = record
    C, H: Integer;
    Known, Found: Boolean;
  end;
var
  Entries: array[0..511] of TIndex;
  Zero: Cardinal;
begin
  Self := Default(TIPFImage);
  FImage := Image;
  if (BE32(0) <> $43415053) or (BE32(4) <> 12) then
    Invalid;
  FillChar(Entries, SizeOf(Entries), 0);
  Zero := 0;
  var HasData := False;
  var P := 0;
  while P < Length(FImage) do
  begin
    var Kind := BE32(P);
    var Len := BE32(P + 4);
    if (Len < 12) or (Len > Cardinal(Length(FImage) - P)) then
      Invalid;
    var CRC := crc32(0, @FImage[P], 8);
    CRC := crc32(CRC, @Zero, 4);
    if Len > 12 then
      CRC := crc32(CRC, @FImage[P + 12], Len - 12);
    if CRC <> BE32(P + 8) then
      Invalid;
    var Payload := P + 12;
    Inc(P, Integer(Len));
    case Kind of
      $494E464F:
        begin // INFO
          if Len < 64 then
            Invalid;
          FEncoder := BE32(Payload + 4);
          if not (FEncoder in [1, 2]) then
            Invalid;
        end;
      $494D4745:
        begin // IMGE
          if Len < 80 then
            Invalid;
          var C := BE32(Payload);
          var H := BE32(Payload + 4);
          var ID := BE32(Payload + 52);
          var Count := BE32(Payload + 40);
          if (C > High(Self.Tracks)) or (H > 1) or (ID > High(Entries)) or
            Entries[ID].Known or (Count > 256) then
            Invalid;
          Entries[ID].Known := True;
          Entries[ID].C := C;
          Entries[ID].H := H;
          Self.Tracks[C, H].Blocks := Count;
          Self.Tracks[C, H].Density := BE32(Payload + 8);
          Self.Tracks[C, H].StartBit := BE32(Payload + 24);
        end;
      $44415441:
        begin // DATA
          if Len <> 28 then
            Invalid;
          var Size := BE32(Payload);
          var ID := BE32(Payload + 12);
          if (ID > High(Entries)) or not Entries[ID].Known or Entries[ID].Found or
            (Size > Cardinal(Length(FImage) - P)) then
            Invalid;
          Entries[ID].Found := True;
          var Track: ^TIPFTrack := @Self.Tracks[Entries[ID].C, Entries[ID].H];
          if Size < Cardinal(Track.Blocks * 32) then
            Invalid;
          if (Size > 0) and (crc32(0, @FImage[P], Size) <> BE32(Payload + 8)) then
            Invalid;
          Track.Offset := P;
          Track.Size := Size;
          // Data disks can intentionally leave cylinder zero unformatted.
          if Track.Blocks > 0 then
            HasData := True;
          Inc(P, Integer(Size));
        end;
    end;
  end;
  if (FEncoder = 0) or not HasData then
    Invalid;
  for var Entry in Entries do
    if Entry.Known and not Entry.Found then
      Invalid;
end;

// IMGE variable density. Each band covers the gap leading into its
// data block and the block itself. Periods are in ns before normalization.
function TIPFImage.CellPeriods(const Track: TIPFTrack): TArray<Word>;
const
  Period: array[0..2] of Word = (1890, 1990, 2090);
begin
  Result := nil;
  if (Track.Density < 3) or (Track.Density > 9) then
    Exit;
  var EndData: TArray<Integer>;
  SetLength(EndData, Track.Blocks);
  var Total: Int64 := 0;
  for var I := 0 to Track.Blocks - 1 do
  begin
    var Header := Track.Offset + I * 32;
    Inc(Total, BE32(Header));
    if Total > 1024 * 1024 then
      Invalid;
    EndData[I] := Total;
    Inc(Total, BE32(Header + 4));
    if Total > 1024 * 1024 then
      Invalid;
  end;
  SetLength(Result, Total);
  for var I := 0 to High(Result) do
    Result[I] := 2000;
  // Density profiles 5..9 (IMGE) affect data only. Gaps keep the nominal period.
  if Track.Density >= 5 then
  begin
    var First := 0;
    for var I := 0 to Track.Blocks - 1 do
    begin
      var Duration := 2000;
      case Track.Density of
        5:
          if I = 5 then
            Duration := 2100;
        6:
          case I of
            1:
              Duration := 2200;
            2:
              Duration := 1800;
          end;
        7:
          if I = 1 then
            Duration := 2100;
        8:
          case I of
            1:
              Duration := 2200;
            2:
              Duration := 2100;
            4:
              Duration := 1900;
            5:
              Duration := 1800;
            6:
              Duration := 1700;
          end;
        9:
          if (I > 0) and (I <= 32) then
            if BE32(Track.Offset + 24) and (Cardinal(1) shl (I - 1)) <> 0 then
              Duration := 1900
            else
              Duration := 2100;
      end;
      for var K := First to EndData[I] - 1 do
        Result[K] := Duration;
      First := EndData[I] + Integer(BE32(Track.Offset + I * 32 + 4));
    end;
    Exit;
  end;
  var Base := 0;
  if Track.Density = 3 then
    Base := 4;
  for var J := 0 to High(Period) do
  begin
    var N := Base + J;
    if N >= Track.Blocks then
      Break;
    var First := 0;
    if N > 0 then
      First := EndData[N - 1]
    else
      for var K := EndData[Track.Blocks - 1] to High(Result) do
        Result[K] := Period[J];
    for var K := First to EndData[N] - 1 do
      Result[K] := Period[J];
  end;
end;

function TIPFImage.Decode(const Track: TIPFTrack; MarkWeak: Boolean): TBytes;
const
  MaxCells = 1024 * 1024;
type
  TGapSample = record
    Offset, Bits, Span: Integer;
  end;

  TGapList = TArray<TGapSample>;
var
  Cells: TBytes;
  Cursor, Limit, LastData: Integer;

  function ElementSize(var P: Integer; Tag: Byte): Integer;
  begin
    var Width := Tag shr 5;
    if (Width = 0) or (Width > 4) or (P > Limit - Width) then
      Invalid;
    Result := 0;
    for var I := 1 to Width do
    begin
      if Result > MaxCells then
        Invalid;
      Result := Result * 256 + FImage[P];
      Inc(P);
    end;
    if Result > MaxCells then
      Invalid;
  end;

  function ImageBit(Base, BitIndex: Integer): Byte;
  begin
    Result := (FImage[Base + BitIndex div 8] shr (7 - (BitIndex and 7))) and 1;
  end;

  procedure PutCell(Bit: Byte);
  begin
    if Cursor >= Length(Cells) then
      Invalid;
    Cells[Cursor] := Bit;
    Inc(Cursor);
  end;

  procedure PutData(Bit: Byte);
  begin
    PutCell(1 xor (LastData or Bit));
    PutCell(Bit);
    LastData := Bit;
  end;

  procedure ReadGapList(var P: Integer; out Samples: TGapList; out Fixed: Integer);
  begin
    Samples := nil;
    Fixed := 0;
    var Span := 0;
    while P < Limit do
    begin
      var Tag := FImage[P];
      Inc(P);
      if Tag = 0 then
        Exit;
      var N := ElementSize(P, Tag);
      case Tag and 31 of
        1:
          Span := N * 2; // The stored length counts data bits, before MFM encoding.
          2:
          begin
            if (N = 0) or (P > Limit - (N + 7) div 8) or (Length(Samples) >= 1024) then
              Invalid;
            var J := Length(Samples);
            SetLength(Samples, J + 1);
            Samples[J].Offset := P;
            Samples[J].Bits := N;
            Samples[J].Span := Span;
            Inc(Fixed, Span);
            if Fixed > MaxCells then
              Invalid;
            Span := 0;
            Inc(P, (N + 7) div 8);
          end;
      else
        Invalid;
      end;
    end;
    Invalid;
  end;

  procedure GapPattern(const Sample: TGapSample; Count: Integer; FromEnd: Boolean);
  begin
    var Phase := 0;
    if FromEnd then
      Phase := (Sample.Bits - (Count div 2 mod Sample.Bits)) mod Sample.Bits;
    for var I := 1 to Count div 2 do
    begin
      PutData(ImageBit(Sample.Offset, Phase));
      Inc(Phase);
      if Phase = Sample.Bits then
        Phase := 0;
    end;
    if Odd(Count) then
      PutCell(0);
  end;

  procedure Gap(Header, Count, Flags: Integer);
  begin
    if Count = 0 then
      Exit;
    var P: Integer;
    var ForwardList, BackwardList: TGapList;
    var F, B: Integer;
    F := 0;
    B := 0;
    if (FEncoder = 2) and (Flags and 3 <> 0) then
    begin
      var Offset := BE32(Header + 8);
      if (Offset < Cardinal(Track.Blocks * 32)) or (Offset >= Cardinal(Track.Size)) then
        Invalid;
      P := Track.Offset + Integer(Offset);
      if Odd(Flags) then
        ReadGapList(P, ForwardList, F);
      if Flags and 2 <> 0 then
        ReadGapList(P, BackwardList, B);
    end;
    var Extra := Count - F - B;
    if Extra < 0 then
      Invalid;
    var FinalGap := Cursor + Count = Length(Cells);
    var Dual := (Length(ForwardList) > 0) and (Length(BackwardList) > 0);
    var Left := Extra;
    if Length(BackwardList) > 0 then
    begin
      // Only a list with an open span can absorb the variable part of the gap.
      // Splitting it across a fixed suffix shifts the MFM phase inside the
      // repeated pattern when a sector extends past the last block.
      if Length(ForwardList) = 0 then
        Left := 0
      else if BackwardList[0].Span = 0 then
        if ForwardList[High(ForwardList)].Span = 0 then
          Left := Extra div 2
        else
          Left := 0;
    end;
    // The final splice lies near the index, within the space left by
    // both fixed descriptions. Keep the two MFM runs distinct even
    // when the same pattern repeats on both sides of the splice.
    if Dual and FinalGap and (Count >= 32) and (Track.StartBit >= 16) and (Track.StartBit <= Cardinal(Count - 16)) then
      Left := EnsureRange(Count - Integer(Track.StartBit) - F, 0, Extra) and not 1;
    for var I := 0 to High(ForwardList) do
      GapPattern(ForwardList[I], ForwardList[I].Span + Ord(I = High(ForwardList)) * Left, False);
    var Splice := -1;
    if Dual then
      Splice := Cursor
    else if (Length(ForwardList) = 0) and (Length(BackwardList) = 0) then
    begin
      var DefaultSample: TGapSample;
      DefaultSample.Offset := Header + 27;
      DefaultSample.Bits := 8;
      // The unpaired cell belongs at the write splice. Anchor both
      // ends to the adjacent blocks so the suffix keeps its MFM phase.
      var Prefix := (Extra div 2) and not 1;
      if FinalGap and (Track.StartBit < Cardinal(Extra)) then
      begin
        var Index := Extra - Integer(Track.StartBit);
        if (Index >= 16) and (Index <= Extra - 16) then
          Prefix := Index and not 1;
      end;
      GapPattern(DefaultSample, Prefix, False);
      Splice := Cursor;
      if Odd(Extra) then
        PutCell(0);
      GapPattern(DefaultSample, (Extra - Prefix) and not 1, True);
    end;
    for var I := 0 to High(BackwardList) do
      GapPattern(BackwardList[I], BackwardList[I].Span + Ord(I = 0) * (Extra - Left), True);
    // A short flux disturbance at the join breaks the clock pattern.
    if FinalGap and (Count >= 16) and (Splice >= 0) and (Splice + 3 <= Cursor) then
      for var K := Splice to Splice + 2 do
        Cells[K] := Cells[K] xor 1;
  end;

begin
  Limit := Track.Offset + Track.Size;
  Cursor := 0;
  LastData := 0;
  var Total: Int64 := 0;
  for var Block := 0 to Track.Blocks - 1 do
  begin
    var Header := Track.Offset + Block * 32;
    Inc(Total, Int64(BE32(Header)) + BE32(Header + 4));
    if Total > MaxCells then
      Invalid;
  end;
  SetLength(Cells, Total);
  for var Block := 0 to Track.Blocks - 1 do
  begin
    var Header := Track.Offset + Block * 32;
    var EndData := Cursor + Integer(BE32(Header));
    var Flags := BE32(Header + 20);
    if EndData > Cursor then
    begin
      var Offset := BE32(Header + 28);
      if (Offset >= Cardinal(Track.Size)) or (Offset < Cardinal(Track.Blocks * 32)) then
        Invalid;
      var P := Track.Offset + Integer(Offset);
      while P < Limit do
      begin
        var Tag := FImage[P];
        Inc(P);
        if Tag = 0 then
          Break;
        var N := ElementSize(P, Tag);
        if (FEncoder <> 2) or (Flags and 4 = 0) then
          N := N * 8;
        var Kind := Tag and 31;
        if not (Kind in [1..5]) then
          Invalid;
        if (Kind <> 5) and (P > Limit - (N + 7) div 8) then
          Invalid;
        for var I := 0 to N - 1 do
          case Kind of
            1, 4:
              begin
                LastData := ImageBit(P, I);
                PutCell(LastData);
              end;
            2, 3:
              PutData(ImageBit(P, I));
            5:
              if MarkWeak then
              begin
                PutCell(IPFWeakCell);
                PutCell(IPFWeakCell);
                LastData := 0;
              end
              else
                PutData(0);
          end;
        if Kind <> 5 then
          Inc(P, (N + 7) div 8);
      end;
      if Cursor <> EndData then
        Invalid;
    end;
    Gap(Header, BE32(Header + 4), Flags);
  end;
  Result := Cells;
end;

end.

