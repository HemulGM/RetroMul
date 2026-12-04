unit MD.EEPROM;

interface

uses
  HW.EEPROM24Cxx;

function DetectMDEEPROM(const Serial: string; Checksum: Word; StackPointer: Cardinal = 0): TEEPROM24CxxConfig;

implementation

uses
  System.SysUtils;

// Board identification and wiring: EkeEke's cartridge investigation (2007),
// https://krikzz.com/pub/support/everdrive-md/v2/gen_eeprom.pdf .
// Independently checked against sanni/cartreader's physical cartridge reader.

function DetectMDEEPROM(const Serial: string; Checksum: Word; StackPointer: Cardinal): TEEPROM24CxxConfig;
type
  TBoard = (Sega, EA, Acclaim1, Acclaim2, Codemasters);

  TEntry = record
    Product: string;
    Checksum: Word; // Zero means all revisions of this product.
    Board: TBoard;
    Mode: TEEPROM24CxxMode;
    Size, PageSize: Integer;
  end;
const
  Entries: array[0..24] of TEntry = (
    (Product: 'T-12046'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'T-12053'; Checksum: $EA80; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'G-4060'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'MK-1215'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'G-4084'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'MK-1228'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'G-5538'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'PR-1993'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: '00001211'; Checksum: 0; Board: Sega; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'T-50396'; Checksum: 0; Board: EA; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'T-50176'; Checksum: 0; Board: EA; Mode: TEEPROM24CxxMode.Address7; Size: 128; PageSize: 4),
    (Product: 'T-081326'; Checksum: 0; Board: Acclaim1; Mode: TEEPROM24CxxMode.Address8; Size: 256; PageSize: 4),
    (Product: 'T-81033'; Checksum: 0; Board: Acclaim1; Mode: TEEPROM24CxxMode.Address8; Size: 256; PageSize: 4),
    (Product: 'T-81406'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address8; Size: 512; PageSize: 16),
    (Product: 'T-81143'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address8; Size: 512; PageSize: 16),
    (Product: 'T-081276'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address8; Size: 256; PageSize: 8),
    (Product: 'T-081586'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address8; Size: 2048; PageSize: 16),
    (Product: 'T-81576'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address16; Size: 8192; PageSize: 64),
    (Product: 'T-81476'; Checksum: 0; Board: Acclaim2; Mode: TEEPROM24CxxMode.Address16; Size: 8192; PageSize: 64),
    (Product: 'T-120096'; Checksum: 0; Board: Codemasters; Mode: TEEPROM24CxxMode.Address8; Size: 2048; PageSize: 16),
    (Product: '00000000'; Checksum: $168B; Board: Codemasters; Mode: TEEPROM24CxxMode.Address8; Size: 1024; PageSize: 16),
    (Product: '00000000'; Checksum: $CEE0; Board: Codemasters; Mode: TEEPROM24CxxMode.Address8; Size: 1024; PageSize: 16),
    (Product: '00000000'; Checksum: $165E; Board: Codemasters; Mode: TEEPROM24CxxMode.Address8; Size: 2048; PageSize: 16),
    (Product: '00000000'; Checksum: $2C41; Board: Codemasters; Mode: TEEPROM24CxxMode.Address8; Size: 2048; PageSize: 16),
    (Product: 'T-120146'; Checksum: 0; Board: Codemasters; Mode: TEEPROM24CxxMode.Address16; Size: 8192; PageSize: 64)
  );
begin
  Result := Default(TEEPROM24CxxConfig);
  for var Entry in Entries do
    if (Pos(Entry.Product, UpperCase(Serial)) > 0) and
      ((Entry.Checksum = 0) or (Entry.Checksum = Checksum)) and
      ((Entry.Product <> '00000000') or (StackPointer = $444E4C44)) then
    begin
      Result.Mode := Entry.Mode;
      Result.Size := Entry.Size;
      Result.PageSize := Entry.PageSize;
      Result.PageAlignment := Entry.PageSize;
      // 24C65 maps its 64-byte input cache from an 8-byte page boundary,
      // including across a 64-byte row. See Microchip DS21073J section 7.
      if Entry.Mode = TEEPROM24CxxMode.Address16 then
        Result.PageAlignment := 8;
      Result.SDAInAddress := $200001;
      Result.SDAOutAddress := $200001;
      Result.SCLAddress := $200001;
      Result.SDAInMask := 1;
      Result.SDAOutMask := 1;
      Result.SCLMask := 2;
      case Entry.Board of
        EA:
          begin
            Result.SDAInMask := $80;
            Result.SDAOutMask := $80;
            Result.SCLMask := $40;
          end;
        Acclaim1:
          Result.SDAOutMask := 2;
        Acclaim2:
          begin
            Result.SCLAddress := $200000;
            Result.SCLMask := 1;
          end;
        Codemasters:
          begin
            Result.SDAInAddress := $300000;
            Result.SCLAddress := $300000;
            Result.SDAOutAddress := $380001;
            Result.SDAOutMask := $80;
          end;
      end;
      Exit;
    end;
end;

end.
