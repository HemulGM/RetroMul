unit ST.Firmware;

interface

uses
  System.SysUtils, ST.Disk;

type
  TSTFirmwareProfile = (US256, US192, UK256, UK192, UK192Legacy, Atari104UK, Atari102UK);

function STFirmware(Profile: TSTFirmwareProfile): TBytes; overload;

function STFirmware(Classic: Boolean = False): TBytes; overload;

function STBootProfile(Disk: TSTDisk): TSTFirmwareProfile;

implementation

uses
  System.Classes, System.Hash, Core.EmbeddedFirmware;

{$R 'ST.Firmware.res' 'ST.Firmware.rc'}

function LoadROM(const Name: string; Count: Integer): TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    if Stream.Size <> Count then
      raise EReadError.CreateFmt('Invalid Atari firmware size (%s)', [Name]);
    SetLength(Result, Count);
    Stream.ReadBuffer(Result[0], Count);
  finally
    Stream.Free;
  end;
end;

function STFirmware(Profile: TSTFirmwareProfile): TBytes;
begin
  case Profile of
    US256:
      Result := LoadROM('RF1FE68360DB34555', $40000);
    US192:
      Result := LoadROM('R8FBBF8B44FC3E342', $30000);
    UK256:
      Result := LoadROM('R3BFDC561EB193A8F', $40000);
    UK192:
      Result := LoadROM('R2D6F3F6F304C9BA3', $30000);
    Atari102UK:
      Result := LoadROM('REE16750D11299B3E', $30000);
    Atari104UK:
      Result := LoadROM('RC005B0AE8CCD5BF2', $30000);
    UK192Legacy:
      Result := LoadROM('RB3223B01CFF960E5', $30000);
  end;
end;

function STFirmware(Classic: Boolean): TBytes;
begin
  if Classic then
    Result := STFirmware(US192)
  else
    Result := STFirmware(US256);
end;

function STBootProfile(Disk: TSTDisk): TSTFirmwareProfile;
const
  // Beach Volley calls BIOS Rwabs(0,$9000,4,1,0) and jumps there even on E_CHNG.
  ReadAndJump: array[0..39] of Byte = (
    $3F, $3C, 0, 0, $3F, $3C, 0, 1, $3F, $3C, 0, 4, $2F, $3C, 0, 0, $90, 0,
    $3F, $3C, 0, 0, $3F, $3C, 0, 4, $4E, $4D, $DF, $FC, 0, 0, 0, $0E, $4E, $F9, 0, 0, $90, 0);
  // Different IPF releases can share a boot sector. Match the entire unpacked
  // boot disk, independently of archive name, compression and member order.
  Italy1990 = '52d25bc44fc86bb803742fa3733ed4326d4f82c8226a1d52249e39dfe6ed0b8f';
  // Wanted reads a keyboard variable via a displacement in the TOS 1.02 timer handler.
  Wanted = '7c9f1d9c01217e3d0852fb4eedd7902207aa497dd1ac4eaf400542681f804fbd';
  Trinity = '8409cfc0e9edb51e1f00a998eac394e1e05a5f3e863faa2fafbccb350d15c019';
  TOS104Disks: array[0..32] of string = (
    '2979e5568acf3e0e0fa760be0de7f6fef8698e1583984e1e04eef68b46d8cf0b', // 500cc Grand Prix
    '61538279a9294cb6c121d0e9a32463b818341c6f262ace596345c5db33d43c4c', // Advanced Fruit Machine Simulator
    'bf7055ae25d0b7ee73a37d4ae1c77c97c3b6f3e081858094cbd5931b6f354c4b', // Apprentice
    'abf815fca57b4ca527df8a16f15635ae69684e8040ea569ff24ef47d05ef26f6', // Bob Winner
    '3b827fef457327eff5aa8360b2e088835a67c6fe4cd2e133eada6f9754f00057', // Chessmaster 2000, The
    'c7d668a2b6f0a80feefc8df9b8e70946aab87dcfc269dc3bbc0e4c6310a38175', // Crack Down
    '1acb10854e97ab5a9c04a403dd3e70a2b69fab0fd6c0ab0f3d87573953b009ca', // Deja Vu - A Nightmare Comes True!
    '46d65a1ade6a320867467089f767130cd449737ee61cb5466a5fffab5b40f56c', // Double Dragon
    '3c052ecad3516b82e719127b94cf8992b98d238ee6fbb88873a4bdabc5e85ab5', // Game Over II
    '0bd20165198dcb659fd21e627f2d803d295bdff662dc7968b5f7fe7eaf91723c', // Ghouls 'n' Ghosts
    '95a975182263aa97764a859e046fa099cf229741d70a7dad5bbdec789fb4ebf4', // Heroes of the Lance
    '4d660b513da91af44cf0efdfe9615177ad6c6bea2ac3285159d5ee0035267831', // Kick Off 2 - Return to Europe
    '5bfb9804f4a86f3845a16d8236eabffcc5fe5c52337cd56ffd00fa0cce08b4ce', // Kick Off 2 - The Final Whistle
    '776be8d07d6d3aef4373e3c3a861e92de7a94b5c8b38cd7e5565d6c6ed749a7f', // Kick Off 2
    '1dc6382c10d4c1ef7098f06a15acb0166d2a151270b399205c37264829c365f2', // Light Corridor, The
    'c97b1a23b4c03340b0e21142379d50c2b60d6ab80cb27229e0fab598b89aa96f', // Mean 18
    '8b010020134aab7874a73dce02ea4d69f4cd9cb504ce1e5d44c470cf5c238a87', // Nitro Boost Challenge
    'c14be78f8290986c3f76fddd42124511a3018ca853eeee997a11acf899f99172', // No Excuses
    '26c8f139ca80d81bea87581da6008d35ea53718566a37b1bcbb63ab5040f5053', // Obliterator
    'dd6b243705744fb5fc96fd3abe0e39d1523923248662fe2300bcf6e853da18ad', // Pharaoh III
    'c6463be382b39b03d6170fe0afe8d6ca93e084932c3af3981105625602dbe21f', // Player Manager
    'd15f9762d3b58fb3ccfdba735489f166c875e62286e42037e7e3505f0a6b1fa6', // Rally Cross Challenge
    'c23939e6f7c56b11f9b6c090a940a56f0b5863ab0d77cb20828931ad237295fd', // RoboCop
    'c0e43009b95cc87bb55f44f518b2cd3db4b5d9025bb691c074e276705d026a41', // Shadowgate
    '783cb6eca595a2519aa5f81d981441fdf03a00d5b0c77904adcb9bf8a1516d79', // Spidertronic
    'f3c10a0acc3ee3813ec42f7ab7e8e009e2afaa22fde210158047845b287a5504', // Steel
    '60cdbbd0002065eb0d60a468f6c5eb8e2f13b3813db6a6982cecf43c0509f9da', // Tass Times in Tonetown
    '3a80e8ab1ab984e3b7e6e0816a54cfa97ce17f0363f6354fab773a18eb40a52b', // The Immortal
    'fc9b70828039cf0f5e4fce219a1051d6696c98fbe4daef16594741c3772c814e', // ThunderWing
    'df3b2f234ad0a1dcf3f6843939b1b671c980e6b67ea732e108e0dee870601f5c', // Trauma
    'dbd4b1db2aca162f4f66153436faa342210104a49a5c0dea9da298ea61d6106f', // Treble Champions
    'f4358a0ac1b692eaed26f1696e9696ed2a48b6bd547f9f26a9f459eaaf213d90', // Turrican II - The Final Fight
    'bf1c063a829db9de1046de320e4a82b8ae57b5e042bfab32d5bedd28378d5102'); // Wanderer 3D
var
  Sector: TSTSector;
begin
  Result := UK256;
  if Disk.ReadSector(0, 0, 0, 1, Sector) and (Sector.Status = 0) and
    (Length(Sector.Data) = 512) and (Sector.Data[0] = $60) and (Sector.Data[1] = $1C) and
    CompareMem(@Sector.Data[$26], @ReadAndJump, SizeOf(ReadAndJump)) then
    Exit(Atari104UK);

  var Hash := THashSHA2.Create;
  Hash.Update(Disk.RawImage);
  var Digest := Hash.HashAsString;
  if SameText(Digest, Wanted) then
    Exit(Atari102UK);
  if SameText(Digest, Trinity) then
    Exit(US256);
  if SameText(Digest, Italy1990) then
    Exit(UK192);
  for var ID in TOS104Disks do
    if SameText(Digest, ID) then
      Exit(Atari104UK);
end;

end.

