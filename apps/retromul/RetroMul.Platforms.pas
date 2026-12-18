unit RetroMul.Platforms;

interface

implementation

uses
  RM.Platforms.Flash, RM.Platforms.J2ME, RM.Platforms.System32,
  RM.Platforms.Arcade, RM.Platforms.SegaCE, RM.Platforms.System16,
  RM.Platforms.System18, RM.Platforms.Atari7800, RM.Platforms.Jaguar,
  RM.Platforms.Lynx, RM.Platforms.Amiga, RM.Platforms.AtariST,
  RM.Platforms.Atari8, RM.Platforms.Atari5200, RM.Platforms.Atari2600,
  RM.Platforms.Atomiswave, RM.Platforms.Naomi, RM.Platforms.CPS, RM.Platforms.DC,
  RM.Platforms.GameWatch, RM.Platforms.GB, RM.Platforms.NDS, RM.Platforms.GBA,
  RM.Platforms.GBC, RM.Platforms.MD, RM.Platforms.MSX, RM.Platforms.N64,
  RM.Platforms.NeoGeo, RM.Platforms.NES, RM.Platforms.WS, RM.Platforms.NGP,
  RM.Platforms.PCE, RM.Platforms.PS1, RM.Platforms.PSArcade, RM.Platforms.PS2,
  RM.Platforms.PSP, RM.Platforms.Saturn, RM.Platforms.SG1000, RM.Platforms.SMS,
  RM.Platforms.SNES, RM.Platforms.ZX, RM.Platforms.ColecoVision,
  RM.Platforms.Intellivision, RM.Platforms.BK, RM.Platforms.C64,
  RM.Platforms.CPC, RM.Platforms.GameCube;

initialization
  TGameCubePlatform.RegisterPlatform;
  TFlashPlatform.RegisterPlatform;
  TJ2MEPlatform.RegisterPlatform;
  TSystem32Platform.RegisterPlatform;
  TVSUniPlatform.RegisterPlatform;
  TVSDualPlatform.RegisterPlatform;
  TSG1000ArcadePlatform.RegisterPlatform;
  TMDArcadePlatform.RegisterPlatform;
  TMegaPlayPlatform.RegisterPlatform;
  TMegaTechPlatform.RegisterPlatform;
  TPlayChoice10Platform.RegisterPlatform;
  TSystem1Platform.RegisterPlatform;
  TSystem2Platform.RegisterPlatform;
  TSTVPlatform.RegisterPlatform;
  TSystemEPlatform.RegisterPlatform;
  TSystemCPlatform.RegisterPlatform;
  TSystemC2Platform.RegisterPlatform;
  TSystem16Platform.RegisterPlatform;
  TSystem18Platform.RegisterPlatform;
  TA7800Platform.RegisterPlatform;
  TJaguarPlatform.RegisterPlatform;
  TLynxPlatform.RegisterPlatform;
  TAmigaPlatform.RegisterPlatform;
  TSTPlatform.RegisterPlatform;
  TA8Platform.RegisterPlatform;
  TA5200Platform.RegisterPlatform;
  TA2600Platform.RegisterPlatform;
  TA2600Platform.RegisterSystemChanger;
  TColecoVisionPlatform.RegisterPlatform;
  TIntvPlatform.RegisterPlatform;
  TBKPlatform.RegisterPlatform;
  TC64Platform.RegisterPlatform;
  TCPCPlatform.RegisterPlatform;
  TCPSPlatform.RegisterPlatform;
  TAtomiswavePlatform.RegisterPlatform;
  TNaomiPlatform.RegisterPlatform;
  TDCPlatform.RegisterPlatform;
  TGWPlatform.RegisterPlatform;
  TGBPlatform.RegisterPlatform;
  TGBAPlatform.RegisterPlatform;
  TNDSPlatform.RegisterPlatform;
  TGBCPlatform.RegisterPlatform;
  TMDPlatform.RegisterPlatform;
  TMSXPlatform.RegisterPlatform;
  TN64Platform.RegisterPlatform;
  TNeoGeoPlatform.RegisterPlatform;
  TNESPlatform.RegisterPlatform;
  TNGPPlatform.RegisterPlatform;
  TWSPlatform.RegisterPlatform;
  TPCEPlatform.RegisterPlatform;
  TPS1Platform.RegisterPlatform;
  TPSArcadePlatform.RegisterPlatform;
  TPS2Platform.RegisterPlatform;
  TPSPPlatform.RegisterPlatform;
  TSaturnPlatform.RegisterPlatform;
  TSG1000Platform.RegisterPlatform;
  TSMSPlatform.RegisterPlatform;
  TSNESPlatform.RegisterPlatform;
  TZXPlatform.RegisterPlatform;

end.

