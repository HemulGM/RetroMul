unit Arcade.MD;

interface

uses
  System.SysUtils, Core.Snapshots, Core.Emulation.Types, HW.SegaArcade.Cartridge,
  HW.PIC16C5x, HW.MD.ProgramLatch, MD.Console, Arcade.Board;

type
  TMDBaseBoard = class abstract(TArcadeBoard)
  protected
    FSystem: TMDConsole;
    FBus: TMDArcadeBus;
    function BusRead(Address: Cardinal; Time: Int64; out Data: Word): Boolean; virtual; abstract;
    function BusWrite(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean; virtual; abstract;
    procedure Attach(const ROM: TBytes; SixButton: Boolean = False);
    procedure CopyVideo;
    function Pad(Index: Integer): TMDButtons;
    function Coins: Byte;
  public
    destructor Destroy; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    function FrameRate: Double; override;
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

  TMDBoard = class(TMDBaseBoard)
  private
    FGame: string;
    FProgram, FRaw: TBytes;
    FLatch, FSecond: TMDProgramLatch;
    FShared: array[0..8] of Byte;
    FPIC: TPIC16C57;
    FNextPIC: Int64;
    FPortA, FPortC, FBank, FPrevious: Byte;
    FRequest, FReply: Word;
    FCreditPending: Boolean;
    function PICRead(Port: Integer): Byte;
    procedure PICWrite(Port: Integer; Value: Byte);
    procedure SyncPIC(Time: Int64);
  protected
    function BusRead(Address: Cardinal; Time: Int64; out Data: Word): Boolean; override;
    function BusWrite(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean; override;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure Reset; override;
    procedure RunFrame; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  System.Classes, System.Math, Core.InputConfig;

type
  TBoardBus = class(TMDArcadeBus)
    Board: TMDBaseBoard;
    function Read(Address: Cardinal; Time: Int64; out Data: Word): Boolean; override;
    function Write(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean; override;
  end;

function TBoardBus.Read(Address: Cardinal; Time: Int64; out Data: Word): Boolean;
begin
  Result := Board.BusRead(Address, Time, Data);
end;

function TBoardBus.Write(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean;
begin
  Result := Board.BusWrite(Address, Time, Data, Hi, Lo);
end;

procedure TMDBaseBoard.Attach(const ROM: TBytes; SixButton: Boolean);
begin
  FBus := TBoardBus.Create;
  TBoardBus(FBus).Board := Self;
  FSystem := TMDConsole.Create(ROM, '', nil, FBus);
  // Three-button interfaces never enter the extended TH handshake.
  var Ports := TCoreInputPorts.Defaults;
  for var I := 0 to 1 do
    if SixButton then
      Ports.Devices[I] := 'pad6'
    else
      Ports.Devices[I] := 'pad3';
  FSystem.ConfigureInputPorts(Ports);
  SetLength(FPixels, ScreenWidth * ScreenHeight);
end;

destructor TMDBaseBoard.Destroy;
begin
  FSystem.Free;
  FBus.Free;
  inherited;
end;

function TMDBaseBoard.ScreenWidth: Integer;
begin
  Result := 320;
end;

function TMDBaseBoard.ScreenHeight: Integer;
begin
  Result := 224;
end;

function TMDBaseBoard.FrameRate: Double;
begin
  Result := 53693175 / (3420 * 262);
end;

function TMDBaseBoard.Pad(Index: Integer): TMDButtons;
const
  Map: array[TMDButton] of TEmulatorButton = (TEmulatorButton.Up, TEmulatorButton.Down,
    TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
    TEmulatorButton.C, TEmulatorButton.Start, TEmulatorButton.X, TEmulatorButton.Y,
    TEmulatorButton.Z, TEmulatorButton.Mode);
begin
  Result := [];
  var K := FInput.PortButtons(Index);
  for var B := Low(TMDButton) to High(TMDButton) do
    if Map[B] in K then
      Include(Result, B);
end;

function TMDBaseBoard.Coins: Byte;
begin
  Result := Ord((FCoins[0] > 0) or (TEmulatorButton.Select in FInput.Buttons)) or
    (Ord((FCoins[1] > 0) or (TEmulatorButton.Select in FInput.Buttons2)) shl 1);
end;

procedure TMDBaseBoard.CopyVideo;
begin
  var W := FSystem.Width;
  for var Y := 0 to 223 do
    if W = 320 then
      Move(FSystem.Pixels[Y * 320], FPixels[Y * 320], 320 * 4)
    else
      for var X := 0 to 319 do
        FPixels[Y * 320 + X] := FSystem.Pixels[Y * 320 + X * W div 320];
  FSamples := Copy(FSystem.Samples, 0, FSystem.SampleFrames * 2);
end;

function TMDBaseBoard.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  Result := FSystem.ReadAchievementRAM(Address, Buffer, Count);
end;

procedure TMDBaseBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  FSystem.SerializeState(State);
end;

procedure Unscramble(var ROM: TBytes; Size: Integer; Mask: Byte; const Lines: array of Integer; Offset: Integer = 0);
begin
  // Only the high data lane is crossed on these boards.
  for var I := 0 to Size div 2 - 1 do
  begin
    var V := ROM[Offset + 2 * I] xor Mask;
    var D := 0;
    for var Bit in Lines do
      D := (D shl 1) or ((V shr Bit) and 1);
    ROM[Offset + 2 * I] := D;
  end;
end;

constructor TMDBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  FGame := Cart.RomSet.Inputs;
  FRaw := Cart['maincpu'];
  FProgram := Copy(FRaw);
  // Reset wiring inferred independently from vectors and the loader in
  // each dump. The running data maps follow megadriv_acbl.cpp.
  if FGame = 'srmdb' then
  begin
    FLatch.Configure([4, 5, 7, 1, 0, 3, 2, 6], [$1994, $1919, $1111, $9999, 0]);
    Unscramble(FProgram, $40000, $FF, [5, 1, 6, 2, 4, 3, 7, 0]);
    Unscramble(FProgram, $40000, 0, [2, 6, 1, 5, 0, 7, 3, 4], $40000);
  end
  else if FGame = 'biohzdmb' then
  begin
    FLatch.Configure([3, 1, 7, 4, 5, 0, 2, 6], [$1994, $1919, $1111, $9999, 0]);
    Unscramble(FProgram, $80000, $FF, [0, 3, 2, 5, 4, 6, 7, 1]);
    Unscramble(FProgram, $80000, 0, [6, 4, 0, 5, 1, 3, 2, 7], $80000);
  end
  else if FGame = 'mk3mdb' then
  begin
    FLatch.Configure([5, 1, 6, 2, 4, 3, 7, 0], [$1994, $9876, $5432, $1919, $1111, $9999, 0, $1234]);
    Unscramble(FProgram, $80000, $FF, [4, 0, 7, 1, 3, 6, 2, 5]);
    Unscramble(FProgram, $80000, $FF, [0, 3, 2, 5, 4, 6, 7, 1], $80000);
    for var I := 1 to 3 do
    begin
      Unscramble(FProgram, $80000, 0, [6, 1, 4, 2, 7, 0, 3, 5], I * $100000);
      Unscramble(FProgram, $80000, $FF, [2, 7, 5, 4, 1, 0, 3, 6], I * $100000 + $80000);
    end;
  end
  else if FGame = 'barek2ch' then
  begin
    FLatch.Configure([7, 6, 5, 4, 3, 2, 1, 0], [0, $1000, $1196, $9996, $7811, $1110, $6600,
        $0066, $15F0, $6666, $19FF, $0FF0, $2880]);
    Unscramble(FProgram, $200000, 0, [0, 3, 2, 5, 4, 6, 7, 1]);
  end;
  if FGame = 'barekch' then
    Unscramble(FProgram, $80000, $FF, [7, 1, 4, 0, 6, 5, 3, 2])
  else if FGame = 'barek3' then
    Unscramble(FProgram, $300000, 0, [6, 2, 4, 0, 7, 1, 3, 5]);
  if FGame = 'bk3ssrmb' then
  begin
    Unscramble(FProgram, $80000, $FF, [3, 1, 6, 4, 7, 0, 2, 5]);
    Unscramble(FProgram, $80000, 0, [3, 7, 0, 5, 1, 6, 2, 4], $80000);
    Unscramble(FProgram, $200000, 0, [1, 7, 6, 4, 5, 2, 3, 0], $100000);
    Unscramble(FProgram, $80000, $FF, [3, 1, 6, 4, 7, 0, 2, 5], $300000);
  end
  else if FGame = 'srssf2mb' then
  begin
    FLatch.Configure([4, 0, 2, 1, 6, 7, 5, 3], [$1994, $5432, $1919, $1111]);
    FSecond.Configure([4, 0, 2, 1, 6, 7, 5, 3], [$1994, $1919, $1111, $9999, 0]);
    for var I := $80000 to $37FFFF do
    begin
      var V := FProgram[2 * I];
      FProgram[2 * I] := FProgram[2 * I + 1];
      FProgram[2 * I + 1] := V;
    end;
    Unscramble(FProgram, $100000, $FF, [3, 1, 6, 4, 7, 0, 2, 5]);
    Unscramble(FProgram, $80000, $FF, [2, 4, 0, 7, 1, 3, 5, 6], $100000);
    Unscramble(FProgram, $80000, 0, [3, 7, 0, 5, 1, 6, 2, 4], $180000);
    Unscramble(FProgram, $500000, 0, [1, 7, 6, 4, 5, 2, 3, 0], $200000);
  end;
  if Length(Cart['mcu']) > 0 then
  begin
    FPIC := TPIC16C57.Create(Copy(Cart['mcu'], 0, $1000), 4000000, False);
    FPIC.OnReadPort := PICRead;
    FPIC.OnWritePort := PICWrite;
  end;
  if FGame = 'sonic2mb' then
    SetLength(FRAM, $2400);
  FBank := 1;
  Attach(FProgram, (FGame = 'mk3mdb') or (FGame = 'barekch') or (FGame = 'ssf2mdb') or
    (FGame = 'bk3ssrmb') or (FGame = 'srssf2mb'));
  Reset;
end;

destructor TMDBoard.Destroy;
begin
  FPIC.Free;
  inherited;
end;

procedure TMDBoard.Reset;
begin
  FFrameNumber := 0;
  FBank := 1;
  FLatch.Reset;
  FSecond.Reset;
  FillChar(FShared, SizeOf(FShared), 0);
  FPrevious := 0;
  FPortA := 0;
  FPortC := 0;
  FRequest := 0;
  FReply := 0;
  FNextPIC := 0;
  FCreditPending := False;
  FillChar(FCoins, SizeOf(FCoins), 0);
  if FPIC <> nil then
    FPIC.Reset;
  FSystem.Reset;
end;

function TMDBoard.PICRead(Port: Integer): Byte;
begin
  Result := $FF;
  if Port = 1 then
    Exit($FF xor Byte(Coins <> 0));
  if Port = 2 then
  begin
    if FPortA and 8 = 0 then
      Result := DIP[0];
    if FPortA and 2 = 0 then
      Result := Result and Byte(FRequest shr (8 * (FPortA and 1)));
  end;
end;

procedure TMDBoard.PICWrite(Port: Integer; Value: Byte);
begin
  case Port of
    0:
      begin
        FPortA := Value;
        case Value and 7 of
          2:
            FReply := (FReply and $FF00) or FPortC;
          3:
            FReply := (FReply and $FF) or (Word(FPortC) shl 8);
        end;
      end;
    2:
      FPortC := Value;
  end;
end;

procedure TMDBoard.SyncPIC(Time: Int64);
begin
  // 4 MHz oscillator, four clocks per PIC instruction cycle.
  while FNextPIC < Time * 1000000 do
    Inc(FNextPIC, Int64(FPIC.Step) * 53693175);
end;

function TMDBoard.BusRead(Address: Cardinal; Time: Int64; out Data: Word): Boolean;
begin
  Result := True;
  if (FGame = 'barek2ch') then
    case Address of
      $380070:
        begin
          Data := $FF xor (Coins shl 6);
          Exit;
        end;
      $380078:
        begin
          Data := DIP[0];
          Exit;
        end;
      $38007A:
        begin
          Data := DIP[1];
          Exit;
        end;
    end;
  if (FGame = 'biohzdmb') and (Address = $770078) then
  begin
    Data := $FF xor ((Coins and 1) shl 7) xor ((Coins and 2) shl 5);
    Exit;
  end;
  if FGame = 'srssf2mb' then
  begin
    // Low-byte registers shared by both games across bank changes.
    if (Address >= $780000) and (Address <= $780010) then
    begin
      Data := FShared[(Address - $780000) shr 1];
      Exit;
    end;
    if (FBank = 0) and (Address < $80000) then
    begin
      Inc(Address, $80000);
      if FSecond.Locked then
      begin
        Data := FSecond.Fetch(FRaw, Address);
        Exit;
      end;
    end
    else if (Address >= $80000) and (Address < $500000) then
      Inc(Address, $100000);
  end;
  if (FBank = 1) and FLatch.Locked and (Address < Cardinal(Length(FRaw))) then
  begin
    Data := FLatch.Fetch(FRaw, Address);
    Exit;
  end;
  if (FGame = 'conny3in1') and (Address < $100000) then
    Address := Address or (Cardinal(FBank) shl 20);
  if Address < Cardinal(Length(FProgram)) then
  begin
    if (Address = $300000) or (Address = $330000) then
    begin
      if FPIC <> nil then
      begin
        SyncPIC(Time);
        Data := FReply;
        Exit;
      end;
      // Undumped credit MCUs. Model the latch, acknowledgement and
      // switch lines visible on the bus. Coin edges persist until ACK.
      if (Address = $300000) and (FGame = 'picword') then
      begin
        if FRequest = 0 then
          Data := $57
        else if FCreditPending then
          Data := $88
        else
          Data := 0;
        Exit;
      end;
      if (Address = $300000) and (FGame = 'picvdp') then
      begin
        if FRequest = $94 then
          Data := $300 or DIP[0]
        else if FCreditPending then
          Data := $201
        else
          Data := 0;
        Exit;
      end;
      // Command interface of the undumped credit controller. Only the
      // switch read, active coin lines and release handshake are known.
      if (Address = $300000) and (FGame = 'sonic3mb') then
      begin
        case FRequest of
          $33:
            Data := $300 or DIP[0];
          $00:
            Data := (Ord(Coins <> 0) shl 9) or Ord(Odd(Coins)) or (Coins shr 1);
          $66:
            Data := Ord(Coins <> 0);
        else
          Data := $FFFF;
        end;
        Exit;
      end;
      if (Address = $300000) and (FGame = 'sonic2mb') then
      begin
        Data := (Word(DIP[0]) shl 8) or ($FF xor Coins);
        Exit;
      end;
    end;
    if (Address >= $200000) and (Address < $202400) and (FRAM <> nil) then
    begin
      Data := (Word(FRAM[Address - $200000]) shl 8) or FRAM[Address - $1FFFFF];
      Exit;
    end;
    if FGame = 'barek3' then
      case Address of
        $380070:
          begin
            Data := $FFFF xor ((Coins and 1) shl 7) xor ((Coins and 2) shl 5);
            Exit;
          end;
        $380078:
          begin
            Data := DIP[0];
            Exit;
          end;
      end;
    Data := (Word(FProgram[Address]) shl 8) or FProgram[Address + 1];
  end
  else if (FPIC <> nil) and ((Address = $300000) or (Address = $330000)) then
  begin
    SyncPIC(Time);
    Data := FReply;
  end
  else if FCart.RomSet.Crypto <> 0 then
  begin
    var Lines := FCart.RomSet.Crypto;
    if Address = Cardinal(Lines and $FFFFFE) then
      Data := $40 shl (Lines and 1)
    else if Address = $800000 then
      Data := $FF00 or DIP[0]
    else if Address = $840000 then
      Data := Ord(Coins <> 0)
    else
      Exit(False);
  end
  else if (FGame = 'srmdb') or (FGame = 'mk3mdb') or (FGame = 'biohzdmb') or
    (FGame = 'barekch') or (FGame = 'ssf2mdb') or (FGame = 'bk3ssrmb') or (FGame = 'srssf2mb') then
    case Address of
      $A10006:
        Data := ($7F xor Coins) * $101;
      $770070:
        Data := DIP[0];
      $770072:
        Data := DIP[1];
      $770074:
        Data := $FF;
    else
      Exit(False);
    end
  else
    Exit(False);
end;

function TMDBoard.BusWrite(Address: Cardinal; Time: Int64; Data: Word; Hi, Lo: Boolean): Boolean;
begin
  Result := True;
  if (Address = $100) and Hi and Lo then
  begin
    if FBank = 0 then
      FSecond.Clock(Data)
    else
      FLatch.Clock(Data);
    Exit;
  end;
  if (FGame = 'srssf2mb') and Lo then
    case Address of
      $77007A:
        begin
          FBank := Data and 1;
          if FBank = 0 then
            FSecond.Reset
          else
            FLatch.Reset;
          Exit;
        end;
      $780000..$780010:
        begin
          FShared[(Address - $780000) shr 1] := Byte(Data);
          Exit;
        end;
    end;
  if (FGame = 'picvdp') and (Address = $C00000) and Hi then
  begin
    // The daughterboard samples the high lane on VDP data writes.
    // The original write still reaches the VDP.
    FRequest := Data shr 8;
    if FRequest = $11 then
      FCreditPending := False;
    Exit(False);
  end;
  if (FGame = 'picword') and (Address = $100000) and Lo then
  begin
    FRequest := Data;
    if FRequest = $8080 then
      FCreditPending := False;
  end
  else if (FGame = 'sonic3mb') and (Address = $200000) and Hi then
    FRequest := Data shr 8
  else if (FPIC <> nil) and ((Address = $100000) or (Address = $200000) or (Address = $220000)) then
  begin
    SyncPIC(Time);
    FRequest := Data;
  end
  else if (Address >= $200000) and (Address < $202400) and (FRAM <> nil) then
  begin
    if Hi then
      FRAM[Address - $200000] := Data shr 8;
    if Lo then
      FRAM[Address - $1FFFFF] := Byte(Data);
  end
  else if (FGame = 'conny3in1') and (Address = $820000) and Hi then
    FBank := (Data shr 8) and 3
  else
    Result := (Address < $400000) or ((Address and $FFFFF0) = $A130F0);
end;

procedure TMDBoard.RunFrame;
begin
  if (FCart.RomSet.Crypto <> 0) and (Coins <> 0) and (FPrevious = 0) then
    FSystem.PulseLevel7;
  if ((FGame = 'picword') or (FGame = 'picvdp')) and (Coins <> 0) and (FPrevious = 0) then
    FCreditPending := True;
  FPrevious := Coins;
  FSystem.SetInput(Pad(0), Pad(1));
  FSystem.RunFrame;
  if FPIC <> nil then
    SyncPIC(FSystem.MasterTime);
  CopyVideo;
  FinishFrame;
end;

procedure TMDBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FPrevious, 1);
  State.Field(FBank, 1);
  if (FGame = 'picword') or (FGame = 'picvdp') then
  begin
    State.Field(FRequest, 2);
    State.Field(FCreditPending, SizeOf(FCreditPending));
  end;
  FLatch.SerializeState(State);
  FSecond.SerializeState(State);
  if FGame = 'sonic3mb' then
    State.Field(FRequest, 2);
  if FGame = 'srssf2mb' then
    State.Field(FShared, SizeOf(FShared));
  if (FGame = 'srssf2mb') and (FBank > 1) then
    raise EReadError.Create('MD program bank');
  if FBank > 3 then
    raise EReadError.Create('MD bank');
  if FPIC <> nil then
  begin
    State.Field(FPortA, 1);
    State.Field(FPortC, 1);
    State.Field(FRequest, 2);
    State.Field(FReply, 2);
    State.Field(FNextPIC, 8);
    if (FNextPIC < 0) or (Abs(FNextPIC div 1000000 - FSystem.MasterTime) > 53693175) then
      raise EReadError.Create('PIC16C57');
    FPIC.SerializeState(State);
  end;
end;

end.

