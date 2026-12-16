unit Atomiswave.Cartridge;

{$POINTERMATH ON}
{$Q-}{$R-}

interface

uses
  System.SysUtils, System.Classes, DC.Holly, Core.Archive.Container,
  Core.Snapshots;

type
  TAtomiswaveCartridge = class(TG1Device)
  private
    FData: TArray<TBytes>;
    FPages: array[0..63] of PWord;
    FBlank: Word;
    FPermute, FAddress, FDecode: array[Word] of Word;
    FMPR: Cardinal;
    FState: packed record
      EPR, FileOffset, Position: Cardinal;
      FileIndex: Word;
      Bank: Byte;
    end;
    procedure InitDecoder(Key: Byte);
    function Raw(Address: Cardinal): Word; inline;
    function Decode(Address: Cardinal): Word; inline;
    function ReadLong(Address: Cardinal): Cardinal;
    function Banked(Address: Cardinal): Cardinal;
  public
    class function Identify(const Archive: IArchiveContainer): string; static;
    constructor Create(const Name: string; const Archive: IArchiveContainer);
    procedure Reset;
    function Read(Offset: Cardinal; Size: Integer): Cardinal; override;
    procedure Write(Offset, Value: Cardinal; Size: Integer); override;
    function DMARead(Dest: PByte; Count: Cardinal): Integer; override;
    procedure SerializeState(Archive: TStateArchive);
  end;

implementation

type
  TChip = record
    Name: string;
    Offset, Size, CRC: Cardinal;
  end;

  TBoard = record
    Name: string;
    Key, Fill: Byte;
    First, Count: Integer;
  end;

const
  // Chip positions, CRC32 and board keys
  Chips: array[0..177] of TChip = (
    (Name: 'ax1901p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $A06998B0),
    (Name: 'ax1901m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $FF5A1642),
    (Name: 'ax1902m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $D9AAE8A9),
    (Name: 'ax1903m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $1711B23D),
    (Name: 'ax1904m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $443BFB26),
    (Name: 'ax1905m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $EB1CADA0),
    (Name: 'ax1906m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $FE6DA168),
    (Name: 'ax1907m01.ic17'; Offset: $07000000; Size: $01000000; CRC: $9D3A0520),
    (Name: 'vm2001f01.u3'; Offset: $00000000; Size: $00800000; CRC: $4FB33380),
    (Name: 'vm2001f01.u4'; Offset: $01000000; Size: $00800000; CRC: $7CB2E7C3),
    (Name: 'vm2001f01.u2'; Offset: $01800000; Size: $00800000; CRC: $386070A1),
    (Name: 'vm2001f01.u15'; Offset: $02000000; Size: $00800000; CRC: $2BB1BE28),
    (Name: 'u3'; Offset: $00000000; Size: $01000000; CRC: $CD082AF3),
    (Name: 'u1'; Offset: $01000000; Size: $01000000; CRC: $4A2A01D3),
    (Name: 'u4'; Offset: $02000000; Size: $01000000; CRC: $646E9773),
    (Name: 'u2'; Offset: $03000000; Size: $01000000; CRC: $B9162D97),
    (Name: 'u3'; Offset: $00000000; Size: $01000000; CRC: $DEBAF8BD),
    (Name: 'u1'; Offset: $01000000; Size: $01000000; CRC: $CA097A3F),
    (Name: 'u4'; Offset: $02000000; Size: $01000000; CRC: $D235DD29),
    (Name: 'u2'; Offset: $03000000; Size: $01000000; CRC: $B9162D97),
    (Name: 'ax0401p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $195D6328),
    (Name: 'ax0401m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $5E5DCA57),
    (Name: 'ax0402m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $77DD4771),
    (Name: 'ax0403m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $911D0674),
    (Name: 'ax0404m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $F82A4CA3),
    (Name: 'ax0405m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $B88298D7),
    (Name: 'ax0601p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $0EFB38AD),
    (Name: 'ax0601m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $12FDA2C7),
    (Name: 'ax0602m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $AEA61FDF),
    (Name: 'ax0603m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $D5879D35),
    (Name: 'ax0604m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $A7B09048),
    (Name: 'ax0605m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $18D8437E),
    (Name: 'ax0606m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $42C81617),
    (Name: 'ax0607m01.ic17'; Offset: $07000000; Size: $01000000; CRC: $96E5AA84),
    (Name: 'ax1801p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $2F7FB163),
    (Name: 'ax1801m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $C38AA61C),
    (Name: 'ax1802m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $72E0EBC8),
    (Name: 'ax1803m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $D0F59D98),
    (Name: 'ax1804m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $15595CBA),
    (Name: 'ax1805m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $3D3F8E0D),
    (Name: 'ax1806m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $AC2751BB),
    (Name: 'ax1807m01.ic17'; Offset: $07000000; Size: $01000000; CRC: $3B2FBDB0),
    (Name: 'ic12'; Offset: $00000000; Size: $00800000; CRC: $79866072),
    (Name: 'ic13'; Offset: $00800000; Size: $00800000; CRC: $5630BC83),
    (Name: 'ic14'; Offset: $01000000; Size: $00800000; CRC: $BCD49846),
    (Name: 'ic15'; Offset: $01800000; Size: $00800000; CRC: $61257CFB),
    (Name: 'ic16'; Offset: $02000000; Size: $00800000; CRC: $C2EB7C61),
    (Name: 'ic17'; Offset: $02800000; Size: $00800000; CRC: $DCF673D3),
    (Name: 'ic18'; Offset: $03000000; Size: $00800000; CRC: $72C066BB),
    (Name: 'ic19'; Offset: $03800000; Size: $00800000; CRC: $B20BF301),
    (Name: 'ic20'; Offset: $04000000; Size: $00800000; CRC: $D27E7393),
    (Name: 'ic21'; Offset: $04800000; Size: $00800000; CRC: $C2DA1ECF),
    (Name: 'ic22'; Offset: $05000000; Size: $00800000; CRC: $730E0E1C),
    (Name: 'ic23'; Offset: $05800000; Size: $00800000; CRC: $D93AFCAC),
    (Name: 'ic24'; Offset: $06000000; Size: $00800000; CRC: $262D97B9),
    (Name: 'ic25'; Offset: $06800000; Size: $00800000; CRC: $E45CF169),
    (Name: 'ic26'; Offset: $07000000; Size: $00800000; CRC: $6421720D),
    (Name: 'ax3301en_p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $F7E24E67),
    (Name: 'ax3301m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $E6013DE9),
    (Name: 'ax3302m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $F7CFEF6C),
    (Name: 'ax3303m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $0CDF8647),
    (Name: 'ax3304m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $2F031DB0),
    (Name: 'ax3305m01.mrom5'; Offset: $0C000000; Size: $02000000; CRC: $F6668AAA),
    (Name: 'ax3306m01.mrom6'; Offset: $0E000000; Size: $02000000; CRC: $5CF32FBD),
    (Name: 'ax3307m01.mrom7'; Offset: $12000000; Size: $02000000; CRC: $26D9DA53),
    (Name: 'ax3301p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $6DD78275),
    (Name: 'ax3301m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $E6013DE9),
    (Name: 'ax3302m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $F7CFEF6C),
    (Name: 'ax3303m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $0CDF8647),
    (Name: 'ax3304m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $2F031DB0),
    (Name: 'ax3305m01.mrom5'; Offset: $0C000000; Size: $02000000; CRC: $F6668AAA),
    (Name: 'ax3306m01.mrom6'; Offset: $0E000000; Size: $02000000; CRC: $5CF32FBD),
    (Name: 'ax3307m01.mrom7'; Offset: $12000000; Size: $02000000; CRC: $26D9DA53),
    (Name: 'ax2201en_p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $27AAB918),
    (Name: 'ax2201m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $22EA665B),
    (Name: 'ax2202m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $7FAD1BEA),
    (Name: 'ax2203m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $78986CA4),
    (Name: 'ax2204m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $6FFBEB04),
    (Name: 'ax2205m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $2851B791),
    (Name: 'ax2206m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $E53EB965),
    (Name: 'ax2201jp_p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $ECC4A5C7),
    (Name: 'ax2201m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $22EA665B),
    (Name: 'ax2202m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $7FAD1BEA),
    (Name: 'ax2203m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $78986CA4),
    (Name: 'ax2204m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $6FFBEB04),
    (Name: 'ax2205m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $2851B791),
    (Name: 'ax2206m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $E53EB965),
    (Name: 'ax1301p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $6833A334),
    (Name: 'ax1301m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $58AE7CA1),
    (Name: 'ax1301m02.ic12'; Offset: $02000000; Size: $01000000; CRC: $871EA03F),
    (Name: 'ax1301m03.ic13'; Offset: $03000000; Size: $01000000; CRC: $ABC328BC),
    (Name: 'ax1301m04.ic14'; Offset: $04000000; Size: $01000000; CRC: $25A176D1),
    (Name: 'ax1301m05.ic15'; Offset: $05000000; Size: $01000000; CRC: $E6573A93),
    (Name: 'ax1301m06.ic16'; Offset: $06000000; Size: $01000000; CRC: $CB8CACB4),
    (Name: 'ax1301m07.ic17'; Offset: $07000000; Size: $01000000; CRC: $0CA92213),
    (Name: 'ax1201p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $0A78D52C),
    // IC10 contains the same 8 MiB twice. The following IC11 replaces its mirror.
    (Name: 'ax1201m01.ic10'; Offset: $00800000; Size: $01000000; CRC: $DF96CE30),
    (Name: 'ax1202m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $DFC6FD67),
    (Name: 'ax1203m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $BF623DF9),
    (Name: 'ax1204m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $C80C3930),
    (Name: 'ax1205m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $E99A269D),
    (Name: 'ax1206m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $807AB795),
    (Name: 'ax1207m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $6636D1B8),
    (Name: 'ax1208m01.ic17'; Offset: $07000000; Size: $01000000; CRC: $38BDA476),
    (Name: 'ax3201p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $6DBDD71B),
    (Name: 'ax3201m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $7F9D6AF9),
    (Name: 'ax3202m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $1AE40AFA),
    (Name: 'ax3203m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $8C5E3BFD),
    (Name: 'ax3204m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $BA97F80C),
    (Name: 'ax3205m01.mrom5'; Offset: $0C000000; Size: $02000000; CRC: $3C747067),
    (Name: 'ax3206m01.mrom6'; Offset: $0E000000; Size: $02000000; CRC: $CB81E5F5),
    (Name: 'ax3207m01.mrom7'; Offset: $12000000; Size: $02000000; CRC: $164F6329),
    (Name: 'ax3001p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $AF67DBCE),
    (Name: 'ax3001m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $E56417EE),
    (Name: 'ax3002m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $1BE3BBC1),
    (Name: 'ax3003m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $4FE37370),
    (Name: 'ax3004m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $2F4C4C6F),
    (Name: 'ax2901p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $58E0030B),
    (Name: 'ax2901m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $DBBBD90D),
    (Name: 'ax2902m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $A3BD7890),
    (Name: 'ax2903m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $56F50FDD),
    (Name: 'ax2904m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $8A3AE175),
    (Name: 'ax2905m01.mrom5'; Offset: $0C000000; Size: $02000000; CRC: $429877BA),
    (Name: 'ax2906m01.mrom6'; Offset: $0E000000; Size: $02000000; CRC: $CB95298D),
    (Name: 'ax2907m01.mrom7'; Offset: $12000000; Size: $02000000; CRC: $48015081),
    (Name: 'ax0801p01.ic18'; Offset: $00000000; Size: $00800000; CRC: $D920C6BB),
    (Name: 'ax0801m01.ic11'; Offset: $01000000; Size: $01000000; CRC: $61879B2D),
    (Name: 'ax0802m01.ic12'; Offset: $02000000; Size: $01000000; CRC: $C0FF124D),
    (Name: 'ax0803m01.ic13'; Offset: $03000000; Size: $01000000; CRC: $4400C89A),
    (Name: 'ax0804m01.ic14'; Offset: $04000000; Size: $01000000; CRC: $70F58AB4),
    (Name: 'ax0805m01.ic15'; Offset: $05000000; Size: $01000000; CRC: $72740E45),
    (Name: 'ax0806m01.ic16'; Offset: $06000000; Size: $01000000; CRC: $3BF8ECBA),
    (Name: 'ax0807m01.ic17'; Offset: $07000000; Size: $01000000; CRC: $E397DD79),
    (Name: 'ax3401p01.fmem1'; Offset: $00000000; Size: $00800000; CRC: $A33601CF),
    (Name: 'ax3401m01.mrom1'; Offset: $02000000; Size: $02000000; CRC: $60894D4C),
    (Name: 'ax3402m01.mrom2'; Offset: $04000000; Size: $02000000; CRC: $E4224CC9),
    (Name: 'ax3403m01.mrom3'; Offset: $06000000; Size: $02000000; CRC: $081C0EDB),
    (Name: 'ax3404m01.mrom4'; Offset: $0A000000; Size: $02000000; CRC: $A426B443),
    (Name: 'ax3405m01.mrom5'; Offset: $0C000000; Size: $02000000; CRC: $4766CE56),
    (Name: 'ic12'; Offset: $00000000; Size: $00800000; CRC: $1A0E74AB),
    (Name: 'ic13'; Offset: $00800000; Size: $00800000; CRC: $5630BC83),
    (Name: 'ic14'; Offset: $01000000; Size: $00800000; CRC: $7FCFC59C),
    (Name: 'ic15'; Offset: $01800000; Size: $00800000; CRC: $EEE00692),
    (Name: 'ic16'; Offset: $02000000; Size: $00800000; CRC: $CD029DB9),
    (Name: 'ic17'; Offset: $02800000; Size: $00800000; CRC: $223A5B58),
    (Name: 'ic18'; Offset: $03000000; Size: $00800000; CRC: $5E2D2F67),
    (Name: 'ic19'; Offset: $03800000; Size: $00800000; CRC: $3CFB2ADC),
    (Name: 'ic20'; Offset: $04000000; Size: $00800000; CRC: $2C216A05),
    (Name: 'ic21'; Offset: $04800000; Size: $00800000; CRC: $79540865),
    (Name: 'ic22'; Offset: $05000000; Size: $00800000; CRC: $C91D95A0),
    (Name: 'ic23'; Offset: $05800000; Size: $00800000; CRC: $5C39CA18),
    (Name: 'ic24'; Offset: $06000000; Size: $00800000; CRC: $858D2775),
    (Name: 'ic25'; Offset: $06800000; Size: $00800000; CRC: $975D35FB),
    (Name: 'ic26'; Offset: $07000000; Size: $00800000; CRC: $FF9A2C4C),
    (Name: 'u3'; Offset: $00000000; Size: $01000000; CRC: $7ACFB499),
    (Name: 'u1'; Offset: $01000000; Size: $01000000; CRC: $B3C1C3BB),
    (Name: 'u4'; Offset: $02000000; Size: $01000000; CRC: $646E9773),
    (Name: 'u2'; Offset: $03000000; Size: $01000000; CRC: $B9162D97),
    (Name: 'u3'; Offset: $00000000; Size: $00800000; CRC: $C42D3AD7),
    (Name: 'u4'; Offset: $01000000; Size: $00800000; CRC: $A158E741),
    (Name: 'u2'; Offset: $01800000; Size: $00800000; CRC: $861DD84E),
    (Name: 'u15'; Offset: $02000000; Size: $00800000; CRC: $C8305AB3),
    (Name: 'ic12'; Offset: $00000000; Size: $00800000; CRC: $06A2ED58),
    (Name: 'ic14'; Offset: $01000000; Size: $00800000; CRC: $4860F944),
    (Name: 'ic15'; Offset: $01800000; Size: $00800000; CRC: $7113506C),
    (Name: 'ic16'; Offset: $02000000; Size: $00800000; CRC: $77E8E39E),
    (Name: 'ic17'; Offset: $02800000; Size: $00800000; CRC: $0EBA54EA),
    (Name: 'ic18'; Offset: $03000000; Size: $00800000; CRC: $B9957C76),
    (Name: 'ic12'; Offset: $00000000; Size: $00800000; CRC: $537F7C61),
    (Name: 'ic14'; Offset: $01000000; Size: $00800000; CRC: $40C3DF38),
    (Name: 'ic15'; Offset: $01800000; Size: $00800000; CRC: $789CFC1D),
    (Name: 'ic16'; Offset: $02000000; Size: $00800000; CRC: $C72F0497),
    (Name: 'ic17'; Offset: $02800000; Size: $00800000; CRC: $1C7A01CA),
    (Name: 'ic18'; Offset: $03000000; Size: $00800000; CRC: $2A74E5DA),
    (Name: 'ic19'; Offset: $03800000; Size: $00800000; CRC: $24A59E7D),
    (Name: 'ic20'; Offset: $04000000; Size: $00800000; CRC: $3BAAE0E0),
    (Name: 'ic21'; Offset: $04800000; Size: $00800000; CRC: $824B16FE),
    (Name: 'ic22'; Offset: $05000000; Size: $00800000; CRC: $B04384FF));
  Boards: array[0..23] of TBoard = (
    (Name: 'fotns'; Key: $C2; Fill: 0; First: 0; Count: 8),
    (Name: 'anmlbskt'; Key: $45; Fill: $FF; First: 8; Count: 4),
    (Name: 'anmlbskta'; Key: $45; Fill: $FF; First: 12; Count: 4),
    (Name: 'blokpong'; Key: $45; Fill: $FF; First: 16; Count: 4),
    (Name: 'dolphin'; Key: $40; Fill: 0; First: 20; Count: 6),
    (Name: 'demofist'; Key: $90; Fill: 0; First: 26; Count: 8),
    (Name: 'rumblef'; Key: $AA; Fill: 0; First: 34; Count: 8),
    (Name: 'rumblefp'; Key: $25; Fill: $FF; First: 42; Count: 15),
    (Name: 'ngbc'; Key: $A0; Fill: $FF; First: 57; Count: 8),
    (Name: 'ngbcj'; Key: $A0; Fill: $FF; First: 65; Count: 8),
    (Name: 'kofnw'; Key: $99; Fill: 0; First: 73; Count: 7),
    (Name: 'kofnwj'; Key: $99; Fill: 0; First: 80; Count: 7),
    (Name: 'kov7sprt'; Key: $35; Fill: 0; First: 87; Count: 8),
    (Name: 'ggisuka'; Key: $ED; Fill: 0; First: 95; Count: 9),
    (Name: 'kofxi'; Key: $D3; Fill: $FF; First: 104; Count: 8),
    (Name: 'mslug6'; Key: $82; Fill: $FF; First: 112; Count: 5),
    (Name: 'samsptk'; Key: $1D; Fill: $FF; First: 117; Count: 8),
    (Name: 'ggx15'; Key: $C9; Fill: 0; First: 125; Count: 8),
    (Name: 'rumblef2'; Key: $07; Fill: 0; First: 133; Count: 6),
    (Name: 'rumblf2p'; Key: $25; Fill: $FF; First: 139; Count: 15),
    (Name: 'waidrive'; Key: $45; Fill: $FF; First: 154; Count: 4),
    (Name: 'mirstad'; Key: $45; Fill: $FF; First: 158; Count: 4),
    (Name: 'sushibar'; Key: $25; Fill: $FF; First: 162; Count: 6),
    (Name: 'prem11'; Key: $25; Fill: $FF; First: 168; Count: 10));

const
  // Atomiswave substitution and permutation data
  DataBits: array[0..3, 0..15] of Byte = (
    (14, 1, 11, 15, 7, 3, 8, 13, 0, 4, 2, 12, 6, 10, 5, 9),
    (8, 10, 1, 3, 7, 4, 11, 2, 5, 15, 6, 0, 12, 13, 9, 14),
    (4, 5, 9, 6, 1, 13, 7, 11, 10, 0, 14, 12, 8, 15, 2, 3),
    (12, 7, 11, 2, 0, 5, 15, 6, 1, 8, 14, 4, 9, 13, 3, 10));
  Box0: array[0..3, 0..31] of Byte = (
    (11, 8, 6, 25, 2, 7, 23, 28, 5, 10, 21, 20, 1, 26, 17, 19, 14, 27, 22, 30, 15, 4, 9, 24, 31, 3, 16, 12, 0, 18, 29, 13),
    (9, 15, 28, 7, 13, 24, 2, 23, 21, 1, 22, 16, 18, 8, 17, 31, 27, 6, 30, 12, 4, 20, 5, 19, 0, 25, 3, 29, 10, 14, 11, 26),
    (17, 25, 29, 27, 5, 11, 10, 21, 2, 8, 13, 0, 30, 3, 14, 16, 22, 1, 7, 15, 31, 18, 4, 20, 9, 19, 26, 24, 23, 28, 12, 6),
    (7, 21, 9, 20, 10, 28, 31, 11, 16, 15, 14, 30, 27, 23, 5, 25, 0, 22, 24, 2, 6, 17, 3, 18, 4, 12, 13, 19, 26, 1, 29, 8));
  Box1: array[0..3, 0..15] of Byte = (
    (13, 5, 9, 6, 4, 2, 11, 10, 12, 0, 8, 1, 3, 14, 15, 7),
    (5, 2, 13, 11, 8, 6, 12, 1, 4, 3, 0, 10, 14, 15, 7, 9),
    (15, 3, 2, 11, 7, 14, 6, 12, 1, 13, 0, 8, 9, 4, 10, 5),
    (10, 6, 5, 1, 13, 0, 9, 2, 15, 14, 7, 11, 8, 3, 12, 4));
  Box2: array[0..3, 0..15] of Byte = (
    (1, 13, 11, 3, 8, 7, 9, 10, 12, 15, 4, 14, 0, 5, 6, 2),
    (11, 6, 10, 0, 12, 1, 8, 14, 2, 9, 13, 3, 7, 4, 15, 5),
    (6, 12, 5, 7, 4, 8, 2, 3, 1, 14, 13, 11, 9, 10, 0, 15),
    (8, 6, 15, 13, 2, 7, 1, 3, 11, 0, 14, 10, 4, 5, 12, 9));
  Box3: array[0..3, 0..7] of Byte = (
    (3, 0, 5, 6, 2, 4, 1, 7),
    (1, 5, 6, 2, 4, 7, 3, 0),
    (5, 1, 0, 3, 4, 6, 2, 7),
    (6, 5, 4, 1, 0, 2, 3, 7));

const
  PageSize = $800000;
  BankSize = $8000000;

class function TAtomiswaveCartridge.Identify(const Archive: IArchiveContainer): string;
begin
  Result := '';
  if Archive = nil then
    Exit;
  // A merged set can contain several program ROMs. Prefer the parent.
  for var Board in Boards do
  begin
    var Chip := Chips[Board.First];
    for var I := 0 to Archive.Count - 1 do
    begin
      var Entry := Archive.Entries[I];
      if (Entry.Size = Chip.Size) and
        ((Entry.HasCRC and (Entry.CRC32 = Chip.CRC)) or
        (not Entry.HasCRC and SameText(ExtractFileName(Entry.Name), Chip.Name) and
        (Archive.Checksum(I) = Chip.CRC))) then
        Exit(Board.Name);
    end;
  end;
end;

constructor TAtomiswaveCartridge.Create(const Name: string; const Archive: IArchiveContainer);
begin
  inherited Create;
  for var Board in Boards do
    if SameText(Name, Board.Name) then
    begin
      FBlank := Board.Fill * $101;
      SetLength(FData, Board.Count);
      for var I := 0 to Board.Count - 1 do
      begin
        var Chip := Chips[Board.First + I];
        var Index := Archive.FindCRC(Chip.CRC);
        if (Index < 0) or (Archive.Entries[Index].Size <> Chip.Size) then
          raise EReadError.CreateFmt('Invalid or missing Atomiswave ROM "%s"', [Chip.Name]);
        Archive.Read(Index, FData[I]);
        for var Page := 0 to Integer(Chip.Size div PageSize) - 1 do
          FPages[Integer(Chip.Offset div PageSize) + Page] := @FData[I][Page * PageSize];
      end;
      InitDecoder(Board.Key);
      FMPR := ReadLong($58);
      if (ReadLong(0) <> $54535953) or (ReadLong(4) <> $585F4D45) or
        (FMPR = 0) or (FMPR >= BankSize) or Odd(FMPR) then
        raise EReadError.Create('Invalid Atomiswave cartridge header');
      Exit;
    end;
  raise EReadError.Create('Unknown Atomiswave cartridge');
end;

procedure TAtomiswaveCartridge.InitDecoder(Key: Byte);
const
  AddressBits: array[0..15] of Byte = (0, 3, 7, 8, 12, 1, 6, 11, 15, 4, 9, 10, 14, 2, 5, 13);
  Masks: array[0..15] of Word = (0, 0, $97CF, $4BE3, $2255, $8DD6, 0, $C6A2,
    $A1E8, $B3BF, $3B1A, $547A, 0, $935F, 0, 0);
begin
  // The key selects one data permutation, four simultaneous substitutions
  // and a fixed output mask. Only the low 16 word address bits participate.
  var Row := (Key shr 4) and 3;
  for var I := 0 to $FFFF do
  begin
    var Data := 0;
    var Addr := 0;
    for var Bit := 0 to 15 do
    begin
      Data := Data or (((I shr DataBits[Key shr 6, Bit]) and 1) shl Bit);
      Addr := Addr or (((I shr AddressBits[Bit]) and 1) shl Bit);
    end;
    FPermute[I] := Data;
    FAddress[I] := Addr;
    FDecode[I] := (Box0[Row, I and 31] or (Box1[Row, (I shr 5) and 15] shl 5) or
      (Box2[Row, (I shr 9) and 15] shl 9) or (Box3[Row, I shr 13] shl 13)) xor Masks[Key and 15];
  end;
end;

function TAtomiswaveCartridge.Raw(Address: Cardinal): Word;
begin
  var Page := FPages[(Address shr 23) and 63];
  if Page = nil then
    Exit(FBlank);
  Result := Page[(Address and (PageSize - 1)) shr 1];
end;

function TAtomiswaveCartridge.Decode(Address: Cardinal): Word;
begin
  Result := FDecode[FPermute[Raw(Address)] xor FAddress[Word(Address shr 1)]];
end;

function TAtomiswaveCartridge.ReadLong(Address: Cardinal): Cardinal;
begin
  Result := Decode(Address) or (Cardinal(Decode(Address + 2)) shl 16);
end;

function TAtomiswaveCartridge.Banked(Address: Cardinal): Cardinal;
begin
  Result := Address and (BankSize - 1);
  if Result >= FMPR then
    Inc(Result, FState.Bank * BankSize);
end;

procedure TAtomiswaveCartridge.Reset;
begin
  FillChar(FState, SizeOf(FState), 0);
end;

function TAtomiswaveCartridge.Read(Offset: Cardinal; Size: Integer): Cardinal;
begin
  if Offset = $80 then
    Result := Raw(Banked(FState.EPR * 2))
  else
    Result := 0;
end;

procedure TAtomiswaveCartridge.Write(Offset, Value: Cardinal; Size: Integer);
begin
  Value := Word(Value);
  with FState do
  begin
    case Offset of
      $00:
        EPR := (EPR and $FFFF0000) or Value;
      $04:
        EPR := (EPR and $FFFF) or (Value shl 16);
      $0C:
        Position := Banked(FMPR + Value * 64);
      $10:
        FileIndex := Value;
      $14:
        FileOffset := (FileOffset and $FFFF0000) or Value;
      $18:
        FileOffset := (FileOffset and $FFFF) or (Value shl 16);
      $80:
        if EPR = $7FFFFF then
          Bank := Value and 3;
    end;
    case Offset of
      $00, $04:
        Position := Banked(EPR * 2);
      $10, $14, $18:
        begin
          var RecordBase := Bank * BankSize + FMPR + FileIndex * 64;
          Position := Banked(FMPR + ReadLong(RecordBase + 8) + FileOffset * 2);
        end;
    end;
  end;
end;

function TAtomiswaveCartridge.DMARead(Dest: PByte; Count: Cardinal): Integer;
begin
  Result := Count and not Cardinal(1);
  var Address := FState.Position;
  for var I := 0 to Result div 2 - 1 do
  begin
    PWord(Dest)[I] := Decode(Address);
    Inc(Address, 2);
  end;
  FState.Position := Address;
end;

procedure TAtomiswaveCartridge.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(FState, SizeOf(FState));
  if Archive.Loading and (FState.Bank > 3) then
    raise EReadError.Create('Invalid Atomiswave cartridge state');
end;

end.

