unit BK.Media;

interface

uses
  System.SysUtils;

type
  TBKModel = (BK0010, BK0010Basic, BK0011M);

  TBKFirmware = array[0..5] of TBytes;

  TBKTapeProgram = (None, Basic, Focal);

  TBKTapeFile = record
    Name: string;
    LoadAddress: Word;
    Data: TBytes;
  end;

  TBKProgram = record
    LoadAddress: Word;
    Entry: Word;
    Data: TBytes;
    TapeProgram: TBKTapeProgram;
    Companions: TArray<TBKTapeFile>;
    class function Recognize(const Header: TBytes; FileSize: Int64): Boolean; static;
    class function Decode(const Image: TBytes): TBKProgram; static;
  end;

const
  BKMaxBINSize = $C000 + $800;
  BKFirmwareNames: array[0..11] of string = ('monit10.rom', 'focal.rom',
    'tests.rom', 'basic10_1.rom', 'basic10_2.rom', 'basic10_3.rom',
    'basic11m_0.rom', 'basic11m_1.rom', 'b11m_ext.rom', 'b11m_bos.rom', 'b11m_mstd.rom', 'disk_326.rom');

implementation

function WordAt(const Data: TBytes; Offset: Integer): Word;
begin
  Result := Data[Offset] or (Word(Data[Offset + 1]) shl 8);
end;

class function TBKProgram.Recognize(const Header: TBytes; FileSize: Int64): Boolean;
begin
  Result := False;
  if Length(Header) < 4 then
    Exit;
  var Address := WordAt(Header, 0);
  var Size := WordAt(Header, 2);
  Result := (Size > 0) and (Address + Integer(Size) <= $C000) and
    ((FileSize = Size + 4) or (FileSize = Size + 6) or (FileSize = Size + 22) or
    ((FileSize mod 512 = 0) and (FileSize > Size + 4) and (FileSize - Size - 4 <= $800)));
end;

class function TBKProgram.Decode(const Image: TBytes): TBKProgram;
begin
  if not Recognize(Image, Length(Image)) then
    raise EArgumentException.Create('Invalid BK BIN header or program does not fit in RAM.');
  Result := Default(TBKProgram);
  Result.LoadAddress := WordAt(Image, 0);
  Result.Entry := Result.LoadAddress;
  var Size := WordAt(Image, 2);
  var Offset := 4;
  if Length(Image) = Size + 22 then
    Inc(Offset, 16); // Cassette filename field
  Result.Data := Copy(Image, Offset, Size);
  if (Length(Image) = Size + 6) or (Length(Image) = Size + 22) then
  begin
    var Checksum := 0;
    for var Value in Result.Data do
    begin
      Inc(Checksum, Value);
      Checksum := (Checksum and $FFFF) + (Checksum shr 16);
    end;
    if WordAt(Image, Offset + Size) <> Checksum then
      raise EArgumentException.Create('BK BIN checksum mismatch.');
  end;
  if (Length(Image) <> Size + 4) and (Length(Image) <> Size + 6) and
    (Length(Image) <> Size + 22) then
    for var Index := Size + 4 to High(Image) do
      if Image[Index] <> 0 then
        raise EArgumentException.Create('Invalid padding after BK BIN payload.');
  // Tape autostart images overwrite the monitor stack with repeated return addresses.
  if (Result.LoadAddress <= $01F8) and (Size >= 8) then
  begin
    var Entry := WordAt(Result.Data, 0);
    if not Odd(Entry) and (Entry >= $0200) and (Entry < Result.LoadAddress + Integer(Size)) and
      (Entry = WordAt(Result.Data, 2)) and (Entry = WordAt(Result.Data, 4)) and
      (Entry = WordAt(Result.Data, 6)) then
      Result.Entry := Entry;
  end;
end;

end.

