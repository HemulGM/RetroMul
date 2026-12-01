unit NES.Netplay;

interface

uses
  System.Classes, System.SysUtils, System.Types, Core.Netplay, NES.Console,
  NES.Controller, NES.FamicomKeyboardDevice, NES.MiraclePianoDevice, NES.Types,
  NES.Cartridge;

const
  NES_NETPLAY_POINTER = $01;
  NES_NETPLAY_TRIGGER = $02;
  NES_NETPLAY_IR_ACTIVE = $04;
  NES_NETPLAY_IR_FELL = $08;
  NES_NETPLAY_RESET = $10;
  NES_NETPLAY_DISK_SELECTED = $20;
  NES_NETPLAY_TAPE_SELECTED = $40;

type
  TNesNetplayInput = packed record
    Pad, ExtraPad, Flags, Coins, Microphone, TapeAction: Byte;
    DiskChange: SmallInt; // 0 = none, -1 = eject, 1..n = insert side 0..n-1
    PointerX, PointerY: SmallInt;
    PowerPad: TPowerPadButtons;
    SuborKeys: TSuborKeys;
    FamicomKeys: TFamicomKeys;
    PianoKeys: TMiracleKeys;
    FcnsKeys, FcnsAlternateKeys: Word;
    DiskDigest, TapeDigest: array[0..31] of Byte;
  end;

  TNesNetplay = class
  private
    FSession: TNetplaySession;
    FState: TMemoryStream;
    FConsole: TNesConsole;
    FRole: TNetplayRole;
    FPointer: TPoint;
    FUsesPointer: Boolean;
    FSelectedDisk: TNesDiskImage;
    FSelectedTape, FSelectedTapeDigest: TBytes;
    FSelectedTapePath: string;
    function StateHash: TBytes;
    procedure ApplyInputs(const Host, Guest: TNesNetplayInput);
  public
    constructor Create(Console: TNesConsole; const Options: TNetplayOptions; Mmc3IrqRevision: TMmc3IrqRevision; const Cancelled: TFunc<Boolean> = nil);
    destructor Destroy; override;
    procedure SelectDisk(const FileName: string);
    procedure SelectTape(const FileName: string; AllowMissing: Boolean);
    procedure ApplyFrame(LocalPad: Byte); overload;
    procedure ApplyFrame(const Input: TNesNetplayInput); overload;
  end;

implementation

uses
  System.Hash, System.Math, NES.State, NES.FamicomDataRecorder;

const
  CheckInterval = 120;

procedure ApplyPad(Controller: TController; Buttons: Byte);
begin
  for var Button := Low(TNesButton) to High(TNesButton) do
    Controller.SetButton(Button, (Buttons and (1 shl Ord(Button))) <> 0);
end;

constructor TNesNetplay.Create(Console: TNesConsole; const Options: TNetplayOptions; Mmc3IrqRevision: TMmc3IrqRevision; const Cancelled: TFunc<Boolean>);
begin
  inherited Create;
  if not Console.HasCartridge then
    raise ENetplay.Create('No NES game is loaded');
  FConsole := Console;
  FRole := Options.Role;
  FState := TMemoryStream.Create;
  var Profile := TEncoding.UTF8.GetBytes(Format('nes/3/%d/%d/%d/%d/%s',
      [NES_SNAPSHOT_VERSION, SizeOf(Pointer), SizeOf(TNesNetplayInput),
        Ord(Mmc3IrqRevision), Console.NetplayIdentity]));
  FSession := TNetplaySession.Create(Options, Profile + StateHash, Cancelled);

  FUsesPointer := Console.Zapper.Enabled or Console.Zapper.SerialMouse or Console.Zapper.DrawingTablet;
  FPointer := Point(-1, -1);
  if FUsesPointer then
  begin
    Console.Zapper.OnReadPosition :=
      function: TPoint
      begin
        Result := FPointer;
      end;
    Console.Zapper.OnReadLight :=
      function(const Mask: TNesZapperMask): Boolean
      begin
        Result := TZapper.ReadMask(Mask, FPointer.X, FPointer.Y);
      end;
  end;
end;

destructor TNesNetplay.Destroy;
begin
  if FUsesPointer then
  begin
    FConsole.Zapper.OnReadPosition := nil;
    FConsole.Zapper.OnReadLight := nil;
  end;
  FSelectedDisk.Free;
  FSession.Free;
  FState.Free;
  inherited;
end;

function TNesNetplay.StateHash: TBytes;
begin
  FState.Clear;
  FConsole.SaveMemoryState(FState, False);
  FState.Position := 0;
  Result := THashSHA2.GetHashBytes(FState);
end;

procedure TNesNetplay.SelectDisk(const FileName: string);
begin
  var Image := FConsole.PrepareDisk(FileName);
  FSelectedDisk.Free;
  FSelectedDisk := Image;
end;

procedure TNesNetplay.SelectTape(const FileName: string; AllowMissing: Boolean);
begin
  var Tape := FConsole.DataRecorder.ReadTape(FileName, AllowMissing);
  var Hash := THashSHA2.Create;
  Hash.Update(Tape);
  FSelectedTapeDigest := Hash.HashAsBytes;
  FSelectedTape := Tape;
  FSelectedTapePath := FileName;
end;

procedure TNesNetplay.ApplyInputs(const Host, Guest: TNesNetplayInput);
begin
  var Flags := Host.Flags or Guest.Flags;
  ApplyPad(FConsole.Controller1, Host.Pad);
  var Port2 := Guest.Pad;
  if FConsole.UsesMiraclePiano then
    Port2 := Host.Pad or Guest.Pad;
  ApplyPad(FConsole.Controller2, Port2);
  ApplyPad(FConsole.Controller3, Host.ExtraPad);
  ApplyPad(FConsole.Controller4, Guest.ExtraPad);

  if FConsole.UsesPowerPad then
  begin
    var Panels := Host.PowerPad + Guest.PowerPad;
    for var Button := Low(TPowerPadButton) to High(TPowerPadButton) do
      FConsole.Controller2.SetPowerPadButton(Button, Button in Panels);
  end;
  if FConsole.SuborKeyboard.Connected then
    FConsole.SuborKeyboard.SetScreenKeys(Host.SuborKeys + Guest.SuborKeys);
  if FConsole.FamicomKeyboard.Connected then
    FConsole.FamicomKeyboard.SetScreenKeys(Host.FamicomKeys + Guest.FamicomKeys);
  if FConsole.UsesMiraclePiano then
    FConsole.MiraclePiano.ApplyKeys(Host.PianoKeys + Guest.PianoKeys);
  FConsole.ApplyFcnsKeys(Host.FcnsKeys or Guest.FcnsKeys, Host.FcnsAlternateKeys or Guest.FcnsAlternateKeys);

  if FUsesPointer then
  begin
    // Port 2 belongs to the guest. The host can aim when the guest is
    // offscreen, or fire when the guest is not firing.
    var PointerInput := Guest;
    if ((Guest.Flags and NES_NETPLAY_TRIGGER) = 0) and
      (((Host.Flags and NES_NETPLAY_TRIGGER) <> 0) or ((Guest.Flags and NES_NETPLAY_POINTER) = 0)) then
      PointerInput := Host;
    FPointer := Point(-1, -1);
    if (PointerInput.Flags and NES_NETPLAY_POINTER) <> 0 then
      FPointer := Point(PointerInput.PointerX, PointerInput.PointerY);
    FConsole.Zapper.TriggerPressed := (PointerInput.Flags and NES_NETPLAY_TRIGGER) <> 0;
  end;

  if FConsole.UsesGameinisInfrared then
    FConsole.SetGameinisInfrared((Flags and NES_NETPLAY_IR_ACTIVE) <> 0,
      (Flags and NES_NETPLAY_IR_FELL) <> 0);
  FConsole.ApplyMicrophoneLevel(Max(Host.Microphone, Guest.Microphone));

  var Coins := Host.Coins or Guest.Coins;
  if FConsole.HasCoinAcceptor then
  begin
    if (Coins and 1) <> 0 then
      FConsole.InsertCoin1;
    if (Coins and 2) <> 0 then
      FConsole.InsertCoin2;
  end;

  var DiskChange := Host.DiskChange;
  if DiskChange = 0 then
    DiskChange := Guest.DiskChange;
  if DiskChange <> 0 then
  begin
    var Disk := FConsole.DiskSystem;
    var Floppy := FConsole.PcFloppy;
    if (Floppy <> nil) and (DiskChange <= 1) and (DiskChange >= -1) then
      Floppy.Inserted := DiskChange > 0
    else if (Disk <> nil) and (DiskChange >= -1) and (DiskChange <= Disk.Media.SideCount) then
    begin
      if DiskChange = -1 then
        Disk.Eject
      else
        Disk.InsertSide(DiskChange - 1);
    end
    else
      raise ENetplay.Create('Invalid NES disk change');
  end;

  var TapeAction := Host.TapeAction;
  if TapeAction = 0 then
    TapeAction := Guest.TapeAction;
  var Recorder := FConsole.DataRecorder;
  if (TapeAction <> 0) and Recorder.Connected then
    case TTapeAction(TapeAction - 1) of
      TapePlay:
        if (Recorder.GetProgress.TapeBytes <> 0) and not Recorder.Recording then
          Recorder.ResumeTape;
      TapeRecord:
        Recorder.RecordInMemory;
      TapeStop:
        Recorder.Stop;
      TapeRewind, TapeForward:
        if not Recorder.Recording then
        begin
          var Step := Max(Int64(1), Int64(Recorder.GetProgress.TapeBytes div 20));
          if TTapeAction(TapeAction - 1) = TapeRewind then
            Step := -Step;
          Recorder.SeekRelative(Step);
        end;
    end;
end;

procedure TNesNetplay.ApplyFrame(LocalPad: Byte);
begin
  var Input := Default(TNesNetplayInput);
  Input.Pad := LocalPad;
  ApplyFrame(Input);
end;

procedure TNesNetplay.ApplyFrame(const Input: TNesNetplayInput);
begin
  var Frame := FSession.Frame;
  var LocalInput := Input;
  if FSelectedDisk <> nil then
  begin
    LocalInput.Flags := LocalInput.Flags or NES_NETPLAY_DISK_SELECTED;
    var Digest := FSelectedDisk.Digest;
    Move(Digest[0], LocalInput.DiskDigest[0], SizeOf(LocalInput.DiskDigest));
  end;
  if FSelectedTapeDigest <> nil then
  begin
    LocalInput.Flags := LocalInput.Flags or NES_NETPLAY_TAPE_SELECTED;
    Move(FSelectedTapeDigest[0], LocalInput.TapeDigest[0], SizeOf(LocalInput.TapeDigest));
  end;
  var local: TBytes;
  SetLength(local, SizeOf(LocalInput));
  Move(LocalInput, local[0], SizeOf(LocalInput));
  if (Frame > 0) and (Frame mod CheckInterval = 0) then
    local := local + StateHash;
  var Remote := FSession.ExchangeFrame(local);
  if Length(Remote) <> Length(local) then
    raise ENetplay.CreateFmt('Invalid NES input payload at frame %d', [Frame]);
  if (Length(local) > SizeOf(Input)) and
    not CompareMem(@local[SizeOf(Input)], @Remote[SizeOf(Input)], Length(local) - SizeOf(Input)) then
    raise ENetplay.CreateFmt('NES LAN netplay desynchronized before frame %d', [Frame]);

  var RemoteInput: TNesNetplayInput;
  Move(Remote[0], RemoteInput, SizeOf(RemoteInput));
  if ((RemoteInput.Flags and not $7F) <> 0) or (RemoteInput.Coins > 3) or
    (RemoteInput.Microphone > 63) or (RemoteInput.TapeAction > Ord(TapeForward) + 1) then
    raise ENetplay.CreateFmt('Invalid NES peripheral input at frame %d', [Frame]);
  if ((LocalInput.Flags or RemoteInput.Flags) and NES_NETPLAY_RESET) <> 0 then
    FConsole.Reset;
  // Both workers have validated and loaded their own copy before mounting.
  if (FSelectedDisk <> nil) and ((RemoteInput.Flags and NES_NETPLAY_DISK_SELECTED) <> 0) and
    CompareMem(@LocalInput.DiskDigest[0], @RemoteInput.DiskDigest[0], SizeOf(LocalInput.DiskDigest)) then
  begin
    FConsole.MountDisk(FSelectedDisk);
    FreeAndNil(FSelectedDisk);
    // Side requests sampled before the swap refer to the previous disk.
    LocalInput.DiskChange := 0;
    RemoteInput.DiskChange := 0;
  end;
  if (FSelectedTapeDigest <> nil) and ((RemoteInput.Flags and NES_NETPLAY_TAPE_SELECTED) <> 0) and
    CompareMem(@LocalInput.TapeDigest[0], @RemoteInput.TapeDigest[0], SizeOf(LocalInput.TapeDigest)) then
  begin
    FConsole.DataRecorder.MountTape(FSelectedTape, FSelectedTapePath);
    FSelectedTape := nil;
    FSelectedTapeDigest := nil;
    FSelectedTapePath := '';
  end;
  if FRole = TNetplayRole.Host then
    ApplyInputs(LocalInput, RemoteInput)
  else
    ApplyInputs(RemoteInput, LocalInput);
end;

end.

