unit Core.EmbeddedFirmware;

interface

uses
  System.Classes;

function OpenEmbeddedFirmware(Module: NativeUInt; const Name: string): TBytesStream;

implementation

uses
  System.Hash, System.SysUtils;

const
  FormatVersion = 1;
  NonceSize = 12;
  HeaderSize = 1 + NonceSize;
  TagSize = 32;
  BlockSize = 64;

  // The executable needs both keys to load its own firmware.
  CipherKey: array[0..31] of Byte = (
    $22, $11, $BB, $5D, $7B, $E5, $80, $AB,
    $ED, $8E, $67, $2B, $CD, $24, $5F, $E6,
    $E0, $DF, $1E, $F4, $D2, $35, $2C, $7C,
    $12, $A5, $A1, $5D, $C3, $00, $AA, $B5);
  AuthenticationKey: array[0..31] of Byte = (
    $3A, $E5, $CA, $AA, $86, $A4, $D3, $40,
    $14, $BD, $B7, $0D, $30, $54, $30, $E1,
    $6C, $E6, $06, $47, $D3, $EA, $55, $57,
    $36, $A9, $3B, $C6, $16, $F5, $D7, $A8);

type
  TChaChaState = array[0..15] of UInt32;

function ReadLE32(const Data: array of Byte; Offset: Integer): UInt32;
begin
  Result := UInt32(Data[Offset]) or (UInt32(Data[Offset + 1]) shl 8) or
    (UInt32(Data[Offset + 2]) shl 16) or (UInt32(Data[Offset + 3]) shl 24);
end;

function RotateLeft(Value: UInt32; Count: Integer): UInt32; inline;
begin
  Result := (Value shl Count) or (Value shr (32 - Count));
end;

{$IFOPT Q+}
  {$DEFINE RestoreOverflowChecks}
  {$Q-}
{$ENDIF}
procedure QuarterRound(var A, B, C, D: UInt32); inline;
begin
  A := A + B;
  D := RotateLeft(D xor A, 16);
  C := C + D;
  B := RotateLeft(B xor C, 12);
  A := A + B;
  D := RotateLeft(D xor A, 8);
  C := C + D;
  B := RotateLeft(B xor C, 7);
end;

procedure ApplyChaCha20(var Data: TBytes; const Header: TBytes);
var
  State, Block: TChaChaState;
begin
  // RFC 8439 state, with a 32-bit block counter and 96-bit nonce.
  State[0] := $61707865;
  State[1] := $3320646E;
  State[2] := $79622D32;
  State[3] := $6B206574;
  for var I := 0 to 7 do
    State[I + 4] := ReadLE32(CipherKey, I * 4);
  State[12] := 1;
  for var I := 0 to 2 do
    State[I + 13] := ReadLE32(Header, 1 + I * 4);

  var Offset := 0;
  while Offset < Length(Data) do
  begin
    Block := State;
    for var Round := 1 to 10 do
    begin
      QuarterRound(Block[0], Block[4], Block[8], Block[12]);
      QuarterRound(Block[1], Block[5], Block[9], Block[13]);
      QuarterRound(Block[2], Block[6], Block[10], Block[14]);
      QuarterRound(Block[3], Block[7], Block[11], Block[15]);
      QuarterRound(Block[0], Block[5], Block[10], Block[15]);
      QuarterRound(Block[1], Block[6], Block[11], Block[12]);
      QuarterRound(Block[2], Block[7], Block[8], Block[13]);
      QuarterRound(Block[3], Block[4], Block[9], Block[14]);
    end;
    for var I := 0 to High(Block) do
      Block[I] := Block[I] + State[I];

    var Count := Length(Data) - Offset;
    if Count > BlockSize then
      Count := BlockSize;
    for var I := 0 to Count - 1 do
      Data[Offset + I] := Data[Offset + I] xor Byte(Block[I div 4] shr ((I mod 4) * 8));
    Inc(Offset, Count);
    Inc(State[12]);
  end;
end;
{$IFDEF RestoreOverflowChecks}
  {$Q+}
  {$UNDEF RestoreOverflowChecks}
{$ENDIF}

function OpenEmbeddedFirmware(Module: NativeUInt; const Name: string): TBytesStream;
begin
  // The envelope is version byte, nonce, ciphertext and HMAC-SHA-256.
  // The HMAC covers the header, ciphertext and uppercase resource identifier.
  var Resource := TResourceStream.Create(Module, Name, PChar(10));
  var Envelope: TBytes;
  try
    if (Resource.Size <= HeaderSize + TagSize) or (Resource.Size > MaxInt div 2) then
      raise EReadError.CreateFmt('Invalid embedded firmware size: %s', [Name]);
    SetLength(Envelope, Resource.Size);
    Resource.ReadBuffer(Envelope[0], Length(Envelope));
  finally
    Resource.Free;
  end;

  if Envelope[0] <> FormatVersion then
    raise EReadError.CreateFmt('Unsupported embedded firmware version: %s', [Name]);

  var TagOffset := Length(Envelope) - TagSize;
  var SignedData := Copy(Envelope, 0, TagOffset) + TEncoding.UTF8.GetBytes(Name.ToUpperInvariant);
  var Key: TBytes;
  SetLength(Key, SizeOf(AuthenticationKey));
  Move(AuthenticationKey[0], Key[0], Length(Key));
  var Tag := THashSHA2.GetHMACAsBytes(SignedData, Key);
  var Difference := 0;
  for var I := 0 to TagSize - 1 do
    Difference := Difference or (Tag[I] xor Envelope[TagOffset + I]);
  if Difference <> 0 then
    raise EReadError.CreateFmt('Embedded firmware integrity check failed: %s', [Name]);

  var Payload := Copy(Envelope, HeaderSize, TagOffset - HeaderSize);
  ApplyChaCha20(Payload, Envelope);
  Result := TBytesStream.Create(Payload);
end;

end.
