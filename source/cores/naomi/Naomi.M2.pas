unit Naomi.M2;

// 315-5881 cartridge data port. See Naomi.M2.Tables.inc for the source
// and license of the chip tables. The stream is independent of GD-ROM DES.
{$Q-}{$R-}

interface

uses
  System.SysUtils, System.Classes, Core.Snapshots;

type
  TNaomiReadWord = function(Address: Cardinal): Word of object;

  TNaomiM2 = class
  private
    type
      TKeys = array[0..3] of Cardinal;

      TLine = array[0..511] of Byte;

      TPortState = packed record
        Count: Word; // previous snapshot layout ended with this field
        Address: Cardinal;
        Sequence, History, Bits: Word;
        BitCount, Remaining, Width, Cursor: Integer;
        Current, Previous: TLine;
        RAM: array[0..65535] of Byte;
      end;
  private
    FState: TPortState;
    FKey: Cardinal;
    FReadWord: TNaomiReadWord;
    FAddressKeys, FDataKeys: TKeys;
    procedure Schedule;
    function NextWord: Word;
    function NextBit: Integer;
    procedure StartBlock;
    procedure DecodeLine;
  public
    constructor Create(Key: Cardinal; ReadWord: TNaomiReadWord);
    procedure Reset;
    procedure Write(Port: Cardinal; Data: Word);
    function Read: Word;
    procedure SerializeState(Archive: TStateArchive; var Count: Word);
    class function Lookup(CRC: Cardinal; out Key: Cardinal): Boolean; static;
  end;

implementation

type
  TWire = array[0..1] of Byte;

  TBox = record
    Inputs: array[0..5] of ShortInt;
    Values: array[0..63] of Byte;
  end;

const
  // Sega 315-5881 substitutions, bit wiring and line decoding tables.
  Boxes: array[0..31] of TBox = (
    (Inputs: (3, 4, 5, 7, -1, -1); Values: (
      0, 17, 16, 16, 1, 17, 1, 16, 17, 16, 1, 16, 1, 16, 17, 1,
      17, 16, 16, 0, 16, 1, 17, 0, 0, 17, 16, 17, 16, 1, 16, 0,
      16, 17, 1, 1, 16, 16, 1, 1, 1, 0, 16, 17, 17, 0, 16, 1,
      1, 1, 1, 1, 17, 0, 17, 16, 1, 0, 1, 16, 0, 17, 1, 17)),
    (Inputs: (0, 1, 2, 5, 6, 7); Values: (
      64, 64, 64, 0, 66, 66, 0, 2, 64, 64, 66, 64, 66, 0, 64, 64,
      2, 2, 0, 66, 66, 64, 0, 64, 0, 2, 0, 2, 64, 66, 2, 2,
      0, 2, 66, 66, 2, 66, 66, 2, 64, 66, 64, 0, 0, 0, 64, 64,
      0, 66, 2, 66, 0, 66, 64, 64, 0, 66, 0, 66, 2, 2, 0, 64)),
    (Inputs: (0, 2, 5, 6, 7, -1); Values: (
      0, 4, 12, 0, 12, 4, 4, 4, 4, 8, 12, 4, 12, 0, 8, 12,
      12, 8, 0, 8, 4, 4, 8, 4, 4, 12, 4, 0, 0, 8, 0, 4,
      4, 12, 4, 0, 0, 12, 8, 12, 8, 0, 12, 12, 0, 0, 0, 0,
      4, 8, 12, 12, 8, 0, 12, 8, 4, 0, 0, 0, 8, 8, 12, 12)),
    (Inputs: (1, 2, 3, 4, 6, 7); Values: (
      160, 128, 32, 128, 32, 128, 160, 128, 0, 160, 128, 128, 160, 32, 160, 160,
      0, 128, 160, 0, 160, 160, 128, 32, 32, 32, 128, 0, 128, 128, 0, 32,
      32, 160, 160, 0, 0, 160, 0, 160, 0, 128, 32, 160, 128, 32, 0, 0,
      0, 32, 32, 128, 0, 32, 0, 0, 0, 32, 160, 160, 128, 0, 160, 160)),
    (Inputs: (0, 1, 3, 4, 5, 7); Values: (
      17, 17, 1, 16, 0, 0, 16, 16, 16, 1, 16, 1, 17, 1, 1, 17,
      17, 0, 0, 17, 0, 17, 17, 16, 1, 1, 17, 16, 17, 16, 1, 17,
      16, 17, 0, 1, 17, 16, 0, 1, 16, 1, 17, 1, 16, 16, 17, 17,
      17, 1, 16, 16, 0, 17, 1, 16, 16, 1, 17, 0, 17, 0, 1, 17)),
    (Inputs: (0, 1, 3, 4, 6, -1); Values: (
      32, 0, 2, 0, 0, 34, 32, 0, 34, 34, 2, 32, 2, 34, 0, 32,
      0, 32, 0, 0, 0, 32, 34, 2, 34, 2, 2, 32, 34, 0, 34, 0,
      34, 0, 32, 0, 0, 32, 32, 2, 0, 32, 34, 34, 2, 34, 2, 0,
      2, 34, 34, 0, 0, 2, 34, 2, 0, 32, 0, 34, 32, 2, 0, 2)),
    (Inputs: (1, 2, 5, 6, 7, 6); Values: (
      128, 128, 128, 132, 4, 4, 0, 4, 132, 132, 4, 4, 128, 128, 128, 0,
      0, 132, 128, 132, 132, 0, 128, 4, 128, 128, 132, 0, 4, 132, 0, 0,
      132, 128, 0, 132, 128, 0, 4, 0, 0, 4, 128, 128, 132, 132, 0, 128,
      128, 4, 132, 4, 4, 4, 4, 128, 0, 132, 4, 0, 0, 128, 132, 128)),
    (Inputs: (2, 3, 4, 5, 6, 7); Values: (
      0, 8, 72, 72, 72, 8, 72, 72, 8, 0, 64, 0, 64, 0, 0, 72,
      8, 64, 8, 72, 8, 64, 72, 64, 64, 0, 8, 72, 0, 72, 72, 72,
      0, 0, 0, 64, 8, 8, 64, 72, 64, 64, 72, 8, 8, 64, 0, 64,
      0, 64, 8, 72, 8, 8, 72, 72, 8, 8, 72, 0, 64, 72, 0, 0)),
    (Inputs: (1, 2, 3, 4, 5, 7); Values: (
      0, 0, 1, 0, 1, 0, 0, 33, 32, 0, 0, 33, 0, 1, 0, 32,
      0, 33, 0, 0, 32, 0, 33, 32, 32, 1, 33, 32, 32, 1, 1, 32,
      0, 0, 0, 33, 0, 1, 1, 0, 0, 32, 1, 0, 33, 1, 32, 32,
      32, 0, 33, 1, 33, 0, 1, 32, 32, 1, 1, 1, 0, 32, 33, 1)),
    (Inputs: (0, 2, 4, 5, 6, 7); Values: (
      2, 64, 2, 0, 66, 2, 2, 64, 0, 0, 64, 66, 64, 66, 2, 66,
      64, 0, 66, 64, 64, 66, 2, 2, 2, 2, 0, 66, 64, 0, 0, 2,
      2, 0, 0, 2, 66, 2, 64, 66, 0, 0, 64, 66, 66, 0, 2, 0,
      0, 64, 66, 0, 2, 64, 0, 2, 66, 66, 66, 2, 64, 0, 64, 2)),
    (Inputs: (0, 2, 4, 6, 7, -1); Values: (
      0, 12, 0, 8, 4, 8, 0, 0, 4, 4, 0, 0, 12, 4, 4, 0,
      0, 12, 0, 0, 8, 12, 12, 8, 12, 4, 8, 0, 0, 8, 12, 0,
      12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12,
      12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12)),
    (Inputs: (0, 1, 2, 3, 6, -1); Values: (
      0, 0, 16, 0, 0, 16, 0, 128, 144, 144, 0, 144, 144, 128, 144, 0,
      128, 128, 128, 0, 144, 128, 0, 144, 16, 0, 0, 144, 144, 0, 0, 0,
      128, 128, 16, 0, 128, 0, 144, 128, 0, 0, 144, 16, 144, 144, 0, 0,
      128, 16, 16, 128, 16, 0, 16, 16, 0, 144, 16, 128, 0, 128, 0, 144)),
    (Inputs: (0, 1, 3, 4, 5, 6); Values: (
      0, 33, 33, 33, 33, 33, 32, 0, 0, 1, 32, 0, 32, 32, 32, 32,
      1, 1, 0, 32, 32, 1, 33, 32, 33, 32, 0, 1, 32, 33, 32, 1,
      33, 32, 32, 33, 1, 0, 1, 0, 0, 32, 0, 1, 32, 1, 32, 33,
      1, 32, 1, 1, 32, 32, 1, 0, 1, 33, 32, 33, 32, 0, 33, 1)),
    (Inputs: (0, 1, 2, 3, 5, 7); Values: (
      0, 130, 0, 0, 128, 0, 130, 2, 2, 2, 128, 128, 128, 2, 130, 2,
      128, 128, 2, 130, 128, 128, 130, 130, 0, 130, 2, 0, 130, 128, 0, 2,
      130, 0, 128, 0, 2, 0, 128, 2, 130, 130, 2, 128, 128, 0, 128, 130,
      130, 128, 130, 0, 2, 2, 130, 130, 0, 128, 2, 130, 0, 128, 128, 130)),
    (Inputs: (2, 3, 4, 5, 6, 7); Values: (
      0, 4, 8, 12, 12, 12, 12, 4, 8, 0, 8, 12, 8, 4, 0, 4,
      8, 8, 4, 8, 0, 12, 8, 0, 4, 4, 0, 4, 12, 4, 12, 4,
      12, 4, 0, 0, 4, 0, 0, 0, 0, 4, 8, 8, 4, 4, 12, 12,
      4, 8, 12, 12, 12, 8, 12, 0, 8, 8, 4, 12, 12, 0, 8, 0)),
    (Inputs: (0, 1, 2, 4, 6, 7); Values: (
      0, 64, 16, 16, 80, 64, 0, 80, 16, 0, 16, 0, 80, 64, 16, 16,
      64, 64, 0, 80, 16, 0, 16, 64, 64, 64, 80, 80, 0, 0, 0, 0,
      16, 64, 16, 0, 64, 16, 64, 64, 64, 80, 64, 80, 0, 16, 80, 0,
      0, 16, 80, 0, 0, 16, 16, 0, 16, 0, 0, 0, 0, 64, 0, 16)),
    (Inputs: (1, 3, 4, 5, 6, 7); Values: (
      129, 129, 0, 1, 0, 1, 0, 0, 0, 129, 0, 0, 1, 129, 1, 128,
      0, 129, 129, 129, 128, 1, 0, 1, 1, 1, 128, 128, 128, 129, 128, 128,
      128, 1, 129, 129, 1, 129, 1, 1, 0, 0, 1, 128, 0, 128, 128, 1,
      1, 128, 129, 1, 128, 1, 129, 1, 128, 128, 0, 1, 129, 0, 128, 128)),
    (Inputs: (0, 3, 5, 6, 5, 0); Values: (
      0, 2, 6, 0, 2, 2, 4, 6, 4, 0, 0, 6, 4, 2, 6, 2,
      6, 6, 0, 0, 2, 0, 0, 6, 0, 6, 6, 4, 6, 4, 0, 2,
      6, 4, 6, 4, 4, 2, 6, 2, 2, 2, 0, 6, 6, 4, 4, 2,
      2, 4, 0, 4, 0, 2, 2, 0, 2, 0, 2, 2, 4, 0, 6, 0)),
    (Inputs: (0, 2, 3, 4, 7, -1); Values: (
      0, 16, 16, 8, 0, 8, 16, 8, 16, 0, 8, 16, 24, 24, 0, 8,
      24, 8, 8, 16, 8, 16, 8, 24, 24, 16, 24, 24, 16, 8, 0, 8,
      0, 8, 0, 16, 0, 8, 8, 24, 16, 0, 24, 16, 8, 8, 8, 24,
      16, 24, 0, 16, 24, 0, 16, 16, 8, 24, 0, 8, 8, 16, 16, 16)),
    (Inputs: (1, 2, 5, 6, -1, -1); Values: (
      64, 96, 32, 96, 64, 0, 32, 64, 0, 0, 96, 96, 96, 96, 96, 32,
      64, 0, 64, 32, 64, 96, 0, 64, 0, 32, 0, 96, 0, 64, 32, 0,
      64, 96, 0, 32, 96, 0, 96, 64, 96, 32, 64, 0, 96, 32, 32, 64,
      0, 96, 0, 0, 64, 0, 64, 32, 64, 64, 96, 64, 32, 64, 96, 32)),
    (Inputs: (0, 1, 4, 5, 6, 7); Values: (
      128, 129, 1, 129, 1, 0, 129, 129, 129, 128, 129, 129, 128, 0, 0, 129,
      128, 129, 0, 129, 1, 1, 128, 129, 1, 1, 128, 128, 0, 1, 0, 0,
      128, 1, 0, 1, 128, 0, 1, 128, 0, 129, 1, 1, 128, 129, 1, 128,
      0, 128, 0, 1, 129, 0, 1, 0, 128, 128, 129, 0, 129, 128, 129, 0)),
    (Inputs: (0, 2, 3, 6, 7, -1); Values: (
      0, 32, 32, 0, 32, 32, 0, 34, 32, 34, 32, 2, 34, 32, 34, 34,
      2, 2, 0, 0, 34, 0, 32, 2, 2, 34, 34, 32, 34, 32, 0, 2,
      2, 32, 34, 0, 2, 0, 34, 0, 34, 2, 0, 32, 2, 32, 0, 34,
      32, 34, 2, 32, 32, 0, 34, 32, 34, 0, 0, 2, 32, 34, 34, 34)),
    (Inputs: (2, 3, 4, 6, 7, 2); Values: (
      4, 0, 12, 0, 0, 4, 8, 4, 0, 0, 4, 0, 0, 0, 8, 12,
      8, 8, 0, 8, 0, 4, 12, 0, 8, 0, 4, 12, 8, 12, 0, 4,
      4, 8, 8, 8, 4, 12, 0, 12, 0, 4, 4, 0, 12, 8, 12, 12,
      8, 0, 0, 12, 4, 8, 4, 12, 12, 8, 4, 0, 8, 4, 8, 12)),
    (Inputs: (1, 2, 3, 4, 5, 6); Values: (
      64, 80, 16, 80, 16, 16, 64, 80, 80, 16, 16, 0, 16, 0, 64, 80,
      64, 16, 0, 0, 64, 64, 0, 16, 0, 64, 64, 64, 0, 64, 16, 0,
      80, 16, 64, 80, 16, 80, 0, 64, 16, 0, 16, 0, 0, 16, 64, 64,
      80, 64, 80, 16, 80, 64, 16, 16, 64, 0, 64, 16, 80, 80, 16, 0)),
    (Inputs: (1, 4, 5, 6, 7, 5); Values: (
      0, 33, 0, 1, 33, 0, 0, 32, 1, 0, 1, 33, 32, 32, 32, 0,
      33, 33, 33, 0, 32, 32, 0, 33, 0, 0, 32, 33, 0, 33, 32, 1,
      33, 33, 0, 33, 0, 32, 33, 33, 1, 1, 1, 0, 32, 32, 1, 1,
      33, 0, 33, 1, 32, 0, 32, 0, 0, 0, 33, 32, 1, 1, 0, 0)),
    (Inputs: (0, 2, 3, 4, 6, 7); Values: (
      0, 130, 0, 2, 130, 0, 130, 2, 130, 128, 128, 128, 130, 0, 130, 128,
      128, 2, 128, 128, 0, 130, 128, 128, 0, 0, 128, 2, 2, 130, 128, 130,
      128, 130, 130, 2, 128, 0, 2, 128, 128, 2, 0, 0, 0, 0, 128, 130,
      2, 128, 0, 130, 2, 130, 2, 128, 130, 128, 2, 0, 130, 0, 0, 128)),
    (Inputs: (1, 2, 4, 7, 2, -1); Values: (
      16, 16, 0, 20, 0, 20, 4, 0, 4, 4, 16, 20, 16, 20, 4, 0,
      0, 0, 20, 16, 16, 0, 16, 20, 4, 20, 16, 0, 20, 20, 4, 20,
      20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20,
      20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20, 20)),
    (Inputs: (0, 1, 2, 3, 5, 7); Values: (
      0, 64, 72, 8, 72, 8, 8, 0, 0, 8, 72, 0, 64, 8, 72, 72,
      64, 0, 64, 8, 8, 64, 72, 72, 0, 0, 0, 64, 0, 64, 72, 0,
      72, 72, 72, 72, 64, 72, 72, 64, 72, 0, 8, 0, 64, 72, 72, 64,
      0, 8, 72, 8, 0, 8, 64, 72, 72, 0, 64, 0, 72, 0, 72, 72)),
    (Inputs: (0, 1, 2, 4, 7, -1); Values: (
      0, 1, 1, 0, 0, 1, 0, 32, 33, 33, 0, 1, 32, 33, 0, 32,
      1, 0, 33, 33, 32, 0, 33, 0, 0, 32, 1, 0, 1, 0, 1, 33,
      0, 33, 33, 1, 32, 0, 33, 0, 1, 33, 32, 0, 33, 33, 1, 33,
      0, 32, 33, 33, 32, 1, 1, 32, 32, 1, 32, 1, 32, 0, 1, 1)),
    (Inputs: (0, 1, 3, 5, 6, -1); Values: (
      8, 0, 0, 8, 10, 0, 8, 10, 10, 2, 2, 2, 8, 2, 2, 0,
      0, 8, 2, 0, 0, 10, 2, 0, 0, 10, 10, 0, 2, 0, 2, 8,
      0, 8, 0, 8, 0, 2, 8, 10, 8, 2, 2, 0, 10, 10, 10, 10,
      10, 10, 2, 0, 10, 0, 0, 8, 0, 10, 8, 0, 8, 8, 0, 2)),
    (Inputs: (0, 2, 3, 4, 5, 7); Values: (
      0, 4, 4, 128, 4, 132, 4, 4, 0, 0, 132, 4, 4, 4, 128, 0,
      132, 128, 0, 4, 4, 128, 132, 132, 132, 0, 132, 0, 0, 128, 0, 132,
      132, 128, 0, 0, 132, 128, 132, 4, 128, 132, 0, 132, 128, 0, 4, 128,
      128, 128, 0, 128, 0, 4, 128, 128, 132, 4, 128, 128, 4, 4, 4, 4)),
    (Inputs: (2, 3, 4, 5, 6, 7); Values: (
      0, 16, 64, 0, 80, 80, 0, 80, 64, 16, 80, 80, 0, 80, 16, 16,
      80, 64, 80, 64, 80, 0, 0, 0, 80, 0, 64, 64, 80, 64, 64, 80,
      64, 64, 80, 16, 64, 80, 16, 64, 0, 80, 0, 64, 80, 16, 0, 0,
      80, 64, 16, 64, 16, 64, 16, 80, 16, 0, 64, 80, 80, 16, 80, 64)));
  Codes: array[0..8, 0..1, 0..31] of Byte = (
    (($01, $10, $0F, $05, $C4, $13, $87, $0A, $CC, $81, $CE, $0C, $86, $0E, $84, $C2, $11, $C1, $C3, $CF, $15, $C8, $CD, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C7, $02, $03, $04, $80, $06, $07, $08, $09, $C9, $0B, $0D, $82, $83, $85, $C0, $12, $C6, $C5, $14, $16, $CA, $CB, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($02, $80, $05, $04, $81, $10, $15, $82, $09, $83, $0B, $0C, $0D, $DC, $0F, $DE, $1C, $CF, $C5, $DD, $86, $16, $87, $18, $19, $1A, $DA, $CA, $C9, $1E, $CE, $FF),
    ($01, $17, $03, $0A, $08, $06, $07, $C2, $D9, $C4, $D8, $C8, $0E, $84, $CB, $85, $11, $12, $13, $14, $CD, $1B, $DB, $C7, $C0, $C1, $1D, $DF, $C3, $C6, $CC, $FF)),
    (($C6, $80, $03, $0B, $05, $07, $82, $08, $15, $DC, $DD, $0C, $D9, $C2, $14, $10, $85, $86, $18, $16, $C5, $C4, $C8, $C9, $C0, $CC, $FF, $FF, $FF, $FF, $FF, $FF),
    ($01, $02, $12, $04, $81, $06, $83, $C3, $09, $0A, $84, $11, $0D, $0E, $0F, $19, $CA, $C1, $13, $D8, $DA, $DB, $17, $DE, $CD, $CB, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $80, $0D, $04, $05, $15, $83, $08, $D9, $10, $0B, $0C, $84, $0E, $C0, $14, $12, $CB, $13, $CA, $C8, $C2, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C5, $02, $03, $07, $81, $06, $82, $CC, $09, $0A, $C9, $11, $C4, $0F, $85, $D8, $DA, $DB, $C3, $DC, $DD, $C1, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $80, $06, $0C, $05, $81, $D8, $84, $09, $DC, $0B, $0F, $0D, $0E, $10, $DB, $11, $CA, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C4, $02, $03, $04, $CB, $0A, $07, $08, $D9, $82, $C8, $83, $C0, $C1, $DA, $C2, $C9, $C3, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $02, $06, $0A, $83, $0B, $07, $08, $09, $82, $D8, $0C, $D9, $DA, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C3, $80, $03, $04, $05, $81, $CA, $C8, $DB, $C9, $C0, $C1, $0D, $C2, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $02, $03, $04, $81, $07, $08, $D8, $DA, $D9, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C2, $80, $05, $C9, $C8, $06, $82, $C0, $09, $C1, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $80, $04, $C8, $C0, $D9, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C1, $02, $03, $81, $05, $D8, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)),
    (($01, $D8, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF),
    ($C0, $80, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)));
  AddressKey: array[0..37] of TWire = (
    (1, 29), (1, 71), (2, 4), (2, 54), (3, 8), (4, 56), (4, 73),
    (5, 11), (6, 51), (7, 92), (8, 89), (9, 9), (9, 39), (9, 58),
    (10, 90), (11, 6), (12, 64), (13, 49), (14, 44), (15, 40), (16, 69),
    (17, 15), (18, 23), (18, 43), (19, 82), (20, 81), (21, 32), (22, 5),
    (23, 66), (24, 13), (24, 45), (25, 12), (25, 35), (26, 61), (27, 10),
    (27, 59), (28, 25), (29, 86));
  DataKey: array[0..31] of TWire = (
    (0, 0), (1, 3), (2, 11), (3, 20), (4, 22), (5, 23), (6, 29),
    (7, 38), (8, 39), (9, 55), (9, 86), (9, 87), (10, 50), (11, 57),
    (12, 59), (13, 61), (14, 63), (15, 67), (16, 72), (17, 83), (18, 88),
    (19, 94), (20, 35), (21, 17), (22, 6), (23, 85), (24, 16), (25, 25),
    (26, 92), (27, 47), (28, 28), (29, 90));
  AddressSequence: array[0..19] of TWire = (
    (0, 52), (1, 34), (2, 17), (3, 36), (4, 84), (4, 88), (5, 57),
    (6, 48), (6, 68), (7, 76), (8, 83), (9, 30), (10, 22), (10, 41),
    (11, 38), (12, 55), (13, 74), (14, 19), (14, 80), (15, 26));
  DataSequence: array[0..15] of TWire = (
    (0, 77), (1, 34), (2, 8), (3, 42), (4, 36), (5, 27), (6, 69),
    (7, 66), (8, 13), (9, 9), (10, 79), (11, 31), (12, 49), (13, 7),
    (14, 24), (15, 64));
  DataMix: array[0..15] of TWire = (
    (0, 1), (1, 10), (2, 44), (3, 68), (4, 74), (5, 78), (6, 81),
    (7, 95), (8, 2), (9, 4), (10, 30), (11, 40), (12, 41), (13, 51),
    (14, 53), (15, 58));

var
  Inputs: array[0..31, 0..255] of Byte;
  AddressBits, DataBits, OutputBits: array[0..65535] of Word;

procedure InitTables;

  function Permute(Value: Integer; const Order: array of Byte): Word;
  begin
    Result := 0;
    for var Bit in Order do
      Result := (Result shl 1) or ((Value shr Bit) and 1);
  end;

begin
  for var I := 0 to High(Boxes) do
    for var V := 0 to 255 do
      for var J := 0 to 5 do
      begin
        var Bit := Boxes[I].Inputs[J];
        if (Bit >= 0) and ((V and (1 shl Bit)) <> 0) then
          Inputs[I, V] := Inputs[I, V] or (1 shl J);
      end;
  for var I := 0 to 65535 do
  begin
    AddressBits[I] := Permute(I, [5, 12, 14, 13, 9, 3, 6, 4, 8, 1, 15, 11, 0, 7, 10, 2]);
    DataBits[I] := Permute(I, [14, 3, 8, 12, 13, 7, 15, 4, 6, 2, 9, 5, 11, 0, 1, 10]);
    OutputBits[I] := Permute(I, [15, 7, 6, 14, 13, 12, 5, 4, 3, 2, 11, 10, 9, 1, 0, 8]);
  end;
end;

class function TNaomiM2.Lookup(CRC: Cardinal; out Key: Cardinal): Boolean;
begin
  // Program ROM CRC32 and 315-5881 key by cartridge.
  case CRC of
    $A15C54B5:
      Key := $000E2010; // cspike
      $3DBF8EB2:
      Key := $00000000; // capsnk
      $FE00650F:
      Key := $00000000; // capsnka
      $8717DA61:
      Key := $00000000; // capsnkb
      $D628DBCE:
      Key := $28103347; // csmash
      $F8597496:
      Key := $28103347; // csmasho
      $EDC20E44:
      Key := $000B64D0; // deathcoxo
      $B60E113E:
      Key := $000B64D0; // deathcoxj
      $0580A27E:
      Key := $000B64D0; // deathcox
      $30F93B5E:
      Key := $0008AD01; // doa2a
      $313D0E55:
      Key := $0008AD01; // doa2
      $94B16F08:
      Key := $0008AD01; // doa2m
      $5E708879:
      Key := $280FEE35; // derbyoc
      $FCAC20EB:
      Key := $2A436BB7; // derbyoc2
      $BA61E248:
      Key := $280E6AE1; // dybbnao
      $6D0E0785:
      Key := $2804AE71; // dybb99
      $5784F970:
      Key := $28048A01; // smlg99
      $08F22BAB:
      Key := $28070E41; // alpilotj
      $0A198278:
      Key := $28074A61; // ggram2
      $8639D1E5:
      Key := $281A6263; // ntvmys
      $DBEEE93C:
      Key := $28028EA5; // tduno
      $BA0EE505:
      Key := $281C2347; // crackndj
      $54FAFF5C:
      Key := $28428247; // crakndj2
      $8B6FED00:
      Key := $281702CF; // samba2k
      $2303D764:
      Key := $28174343; // alienfnt
      $0FEA04FC:
      Key := $28174343; // alienfnta
      $ED2D289F:
      Key := $00076110; // ggx
      $C5CB0D3B:
      Key := $00038510; // hmgeo
      $876B3C97:
      Key := $000B25D0; // gwing2
      $335C9E25:
      Key := $000368E1; // suchie3
      $96038276:
      Key := $0002C840; // mvsc2u
      $DBC76493:
      Key := $2802CA85; // toyfight
      $678C3D50:
      Key := $281E1242; // tokyobus
      $F1DE77B7:
      Key := $280D2F45; // crzytaxi
      $18F8F3BC:
      Key := $280FAB95; // jambo
      $BD910478:
      Key := $2807CF54; // 18wheelro
      $219B29B0:
      Key := $2807CF54; // 18wheelr
      $67B0122D:
      Key := $2807CF54; // 18wheelrt
      $BFAF8302:
      Key := $2807CF54; // 18wheels
      $A540BDEE:
      Key := $2807CF54; // 18wheelu
      $6F4ACC31:
      Key := $280B8EF5; // marstv
      $F3FD304B:
      Key := $28132303; // sstrkfgt
      $C24E4A70:
      Key := $28132303; // sstrkfgta
      $486B2FDF:
      Key := $2808AE51; // sgtetris
      $477FA123:
      Key := $281A66CA; // slasho
      $D0DBDF40:
      Key := $000725D0; // pjustic
      $F4CCF1EC:
      Key := $000725D0; // pjustica
      $62C7ACC0:
      Key := $000E69C1; // pstone
      $185761D6:
      Key := $000B8DC0; // pstone2
      $3BDAFB6A:
      Key := $280FEA94; // otrigger
      $893116B8:
      Key := $280A8B5D; // samba
      $AD99BA06:
      Key := $280A8B5D; // sambaa
      $CA069449:
      Key := $280A8B5D; // sambap
      $814FF5D1:
      Key := $00078D01; // spawn
      $FD91447E:
      Key := $28068B58; // virnbao
      $5BBF7A45:
      Key := $28068B58; // virnbap
      $B389295A:
      Key := $28068B58; // virnbapa
      $9E883138:
      Key := $28088B08; // vs2_2ko
      $831AF08A:
      Key := $28088B08; // vs2_2k
      $89781723:
      Key := $2803EB15; // vtennis
      $60E5A6CD:
      Key := $281627C3; // wwfroyal
      $4DAA11E9:
      Key := $28012B41; // zombrvno
      $C067AF92:
      Key := $28012B41; // zombrvn
      $BF43A22D:
      Key := $28012B41; // zombrvne
      $121EA283:
      Key := $000680D0; // gunsur2j
      $756E0DE6:
      Key := $000680D0; // gunsur2
      $862E673D:
      Key := $052E2901; // toukon4
      $F7A4D5E6:
      Key := $284AE7C3; // wrungpo
      $03E8600D:
      Key := $000E8010; // gundmct
      $3882DD01:
      Key := $000ACD40; // puyoda
      $BA42267C:
      Key := $0007C010; // zerogu2
      $BC3A1397:
      Key := $294BC3E3; // inunoos
      $4756BFC5:
      Key := $280B1E40; // ringouto
      $1D419767:
      Key := $280B1E40; // ringout
      $9852EDA2:
      Key := $28010715; // vonot
  else
    Exit(False);
  end;
  Result := True;
end;

constructor TNaomiM2.Create(Key: Cardinal; ReadWord: TNaomiReadWord);
begin
  inherited Create;
  FKey := Key;
  FReadWord := ReadWord;
  Reset;
end;

procedure TNaomiM2.Reset;
begin
  FillChar(FState, SizeOf(FState), 0);
  Schedule;
end;

procedure Mix(var Keys: TNaomiM2.TKeys; Value: Cardinal; const Wires: array of TWire);
begin
  for var Wire in Wires do
    if Value and (Cardinal(1) shl Wire[0]) <> 0 then
    begin
      var Round := Wire[1] div 24;
      Keys[Round] := Keys[Round] xor (Cardinal(1) shl (Wire[1] mod 24));
    end;
end;

procedure TNaomiM2.Schedule;
begin
  FAddressKeys := Default(TKeys);
  FDataKeys := Default(TKeys);
  Mix(FAddressKeys, FKey, AddressKey);
  Mix(FAddressKeys, FState.Sequence, AddressSequence);
  Mix(FDataKeys, FKey, DataKey);
  Mix(FDataKeys, FState.Sequence, DataSequence);
end;

function Transform(Value: Word; Base: Integer; const Keys: TNaomiM2.TKeys): Word;
begin
  var A := Byte(Value);
  var B := Byte(Value shr 8);
  for var Round := 0 to 3 do
  begin
    var K := Keys[Round];
    for var I := Base to Base + 3 do
    begin
      A := A xor Boxes[I].Values[Inputs[I, B] xor (K and 63)];
      K := K shr 6;
    end;
    var Swap := A;
    A := B;
    B := Swap;
    Inc(Base, 4);
  end;
  Result := A or (Word(B) shl 8);
end;

function TNaomiM2.NextWord: Word;
begin
  var Addr := FState.Address;
  Inc(FState.Address);
  var Data: Word;
  if Addr shr 16 = $100 then
  begin
    var P := (Addr and $7FFF) * 2;
    Data := (Word(FState.RAM[P]) shl 8) or FState.RAM[P + 1];
  end
  else
    Data := FReadWord(Addr);
  var Keys := FDataKeys;
  Mix(Keys, Transform(AddressBits[Word(Addr)], 0, FAddressKeys), DataMix);
  var Plain := OutputBits[Transform(DataBits[Data], 16, Keys)];
  // The stream starts two bits before the next aligned word.
  Result := (FState.History and $FFFC) or (Plain and 3);
  FState.History := Plain;
end;

function TNaomiM2.NextBit: Integer;
begin
  if FState.BitCount = 0 then
  begin
    FState.Bits := NextWord;
    FState.BitCount := 16;
  end;
  Dec(FState.BitCount);
  Result := (FState.Bits shr FState.BitCount) and 1;
end;

procedure TNaomiM2.StartBlock;
begin
  var Flags: Word;
  if FState.BitCount >= 2 then
    Flags := FState.Bits and 3
  else
    Flags := NextWord and 3;
  var Header := NextWord;
  var Width := Integer(Header shr 8) + ((Flags and 1) shl 8) + 1;
  FState.Remaining := Width * (Integer(Byte(Header)) + 1);
  if Flags and 2 = 0 then
    FState.Width := 0
  else
    FState.Width := Width;
  FState.Cursor := FState.Width;
  FState.BitCount := 0;
end;

procedure TNaomiM2.DecodeLine;
const
  Delta: array[0..3] of Integer = (0, 1, 0, -1);
begin
  FState.Previous := FState.Current;
  var Width := FState.Width;
  var Pos := 0;
  while Pos < Width do
  begin
    var Tree := 1;
    if Pos = 0 then
      Tree := 0
    else if Width - Pos <= 7 then
      Tree := (Pos and 7) + 1;
    var Code := 0;
    repeat
      Code := Codes[Tree, NextBit, Code];
    until Code >= $80;
    var Count := (Code and 7) + 1;
    if (Code = $FF) or (Count > Width - Pos) then
      raise EReadError.Create('Invalid NAOMI DIMM image');
    if Code and $40 <> 0 then
    begin
      var Shift := Delta[(Code shr 3) and 3];
      for var I := Pos to Pos + Count - 1 do
        FState.Current[I] := FState.Previous[(I + Width + Shift) mod Width];
    end
    else
    begin
      var Value := 0;
      for var I := 1 to 8 do
        Value := Value * 2 + NextBit;
      FillChar(FState.Current[Pos], Count, Value);
    end;
    Inc(Pos, Count);
  end;
  FState.Cursor := 0;
end;

function TNaomiM2.Read: Word;
begin
  if FState.Remaining = 0 then
    StartBlock;
  if FState.Width = 0 then
    Result := NextWord
  else
  begin
    if FState.Cursor = FState.Width then
      DecodeLine;
    Result := Word(FState.Current[FState.Cursor]) shl 8;
    Inc(FState.Cursor);
    if FState.Remaining > 1 then
    begin
      if FState.Cursor = FState.Width then
        DecodeLine;
      Result := Result or FState.Current[FState.Cursor];
      Inc(FState.Cursor);
    end;
  end;
  Dec(FState.Remaining, 2);
  if FState.Remaining < 0 then
    FState.Remaining := 0;
end;

procedure TNaomiM2.Write(Port: Cardinal; Data: Word);
begin
  if Port and $20000 <> 0 then
  begin
    var Index := Port and $FFFE;
    FState.RAM[Index] := Byte(Data);
    FState.RAM[Index + 1] := Data shr 8;
    Exit;
  end;
  case Port and $1FFFF of
    $1FFF8:
      FState.Address := (FState.Address and $FFFF0000) or Data;
    $1FFFA:
      FState.Address := (Cardinal(Data) shl 16) or Word(FState.Address);
    $1FFFC:
      begin
        FState.Sequence := Data;
        Schedule;
      end;
  else
    Exit;
  end;
  FState.Remaining := 0;
  FState.BitCount := 0;
end;

procedure TNaomiM2.SerializeState(Archive: TStateArchive; var Count: Word);
begin
  FState.Count := Count;
  Archive.CompatibleField(FState, SizeOf(FState), SizeOf(Count));
  if Archive.Loading then
  begin
    if (Cardinal(FState.Width) > 512) or (Cardinal(FState.Cursor) > Cardinal(FState.Width)) or
      (Cardinal(FState.BitCount) > 16) or (Cardinal(FState.Remaining) > 131072) then
      raise EReadError.Create('Invalid NAOMI DIMM image');
    Count := FState.Count;
    Schedule;
  end;
end;

initialization
  InitTables;

end.

