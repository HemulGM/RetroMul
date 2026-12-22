// A small 68k bootstrap and Exec vector table. Service calls use an otherwise
// read-only ROM address. The kernel and guest RAM are saved together.
const
  HleROM = $F80000;
  ExecBase = $1000;
  IORequest = $1800;
  BootBlock = $4000;
  IntuitionBase = $3E00;
  GraphicsBase = $2400;
  DosBase = $2C00;
  DosResident = $1B00;
  InputDevice = $1B40;

function AmigaHLEFirmware(Model: TAmigaModel; Legacy: Boolean): TBytes;
const
  Versions: array[TAmigaModel, Boolean] of Cardinal = (
    ($00220005, $002100B4), ($002500AF, $002500AF),
    ($0025012C, $00220005), ($00280044, $0027006A));
var
  Image: TBytes;
  Pos: Integer;

  procedure Emit(Value: Word);
  begin
    Image[Pos] := Byte(Value shr 8);
    Image[Pos + 1] := Byte(Value);
    Inc(Pos, 2);
  end;

  procedure Service(Number: Word);
  begin
    Emit($33FC); // MOVE.W #number,$F80000
    Emit(Number);
    Emit($00F8);
    Emit(0);
  end;

begin
  SetLength(Image, $80000);
  Pos := 0;
  Emit(0);
  Emit($8000);
  Emit($F8);
  Emit($100);
  Emit($524D); // RMHL
  Emit($484C);
  var Version := Versions[Model, Legacy];
  Emit(Version shr 16);
  Emit(Word(Version));
  Emit(4); // Kernel state layout revision, also part of the snapshot identity
  Pos := $FE;
  Emit($6000 or $7E); // reset-2 entry used by warm-start loaders
  Pos := $17E;
  Service($FFFE);
  Emit($4ED5); // JMP (A5)
  Pos := $100;
  Service(0);
  Emit($4A80); // TST.L D0
  Emit($67F4); // retry after disk insertion
  Emit($46FC);
  Emit($2000);
  Emit($7000);
  Emit($4EB9); // JSR bootblock+12
  Emit(0);
  Emit(BootBlock + 12);
  Emit($4A80);
  Emit($6606);
  Emit($2008); // MOVE.L A0,D0
  Emit($6702);
  Emit($4ED0); // JMP (A0)
  Emit($60FE);
  Pos := $200;
  Emit($4E73); // default RTE
  for var I := 1 to 128 do
  begin
    Pos := $1000 + I * 10;
    Service(I * 6);
    Emit($4E75);
  end;
  Pos := $300;
  Service($FFFF);
  Emit($2208); // MOVE.L A0,D1
  Emit($6708);
  Emit($2248); // MOVEA.L A0,A1
  Emit($41F8); // LEA command line,A0
  Emit($3000);
  Emit($4E91); // JSR (A1)
  Service($FFFD); // fetch the next startup command after CLI return
  Emit($2208);
  Emit($66EC);
  Emit($60FE);
  for var I := 1 to 128 do
  begin
    Pos := $2000 + I * 10;
    Service($8000 + I * 6);
    Emit($4E75);
  end;
  Pos := $400;
  Service($FFFC);
  Emit($60FE);
  Pos := $500;
  Emit($60FE);
  Pos := $508;
  Emit($7000);
  Emit($4E75);
  for var I := 1 to 176 do
  begin
    Pos := $3000 + I * 10;
    Service($4000 + I * 6);
    Emit($4E75);
    if I <= 144 then
    begin
      Pos := $4000 + I * 10;
      Service($6000 + I * 6);
      Emit($4E75);
    end;
  end;
  // Autovectors enter in supervisor mode. Preserve the interrupted context,
  // and test the server's Z flag before the next mailbox write changes it.
  for var Level := 1 to 6 do
  begin
    Pos := $5000 + Level * 64;
    Emit($48E7);
    Emit($FFFE);
    Service($FA0 + Level);
    Emit($220D);
    Emit($6718);
    Emit($4E95);
    Emit($660A);
    Service($FB0 + Level);
    Emit($60EE);
    Service($FC0 + Level);
    Emit($60E4);
    Emit($4CDF);
    Emit($7FFF);
    Emit($4E73);
  end;
  if Version shr 16 < 37 then
    Move(Image[0], Image[$40000], $40000);
  Result := Image;
end;

{$I Amiga.HLE.Schedule.inc}

procedure TAmigaMachine.HLECall(Vector: Word);

  function LongAt(A: Cardinal): Cardinal;
  begin
    Result := (Cardinal(Chip(A)) shl 16) or Chip(A + 2);
  end;

  procedure PutLong(A, Value: Cardinal);
  begin
    PutChip(A, Value shr 16);
    PutChip(A + 2, Word(Value));
  end;

  function Region(A, N: Cardinal): PByte;
  begin
    Result := nil;
    if (A < Cardinal(Length(FChip))) and (N <= Cardinal(Length(FChip)) - A) then
      Result := @FChip[A]
    else if (A >= $200000) and (A - $200000 < Cardinal(Length(FFast))) and
      (N <= Cardinal(Length(FFast)) - (A - $200000)) then
      Result := @FFast[A - $200000]
    else if (A >= $C00000) and (A - $C00000 < Cardinal(Length(FSlow))) and
      (N <= Cardinal(Length(FSlow)) - (A - $C00000)) then
      Result := @FSlow[A - $C00000];
  end;

  function ReadDisk(Offset, Count, Dest: Cardinal): Boolean;
  begin
    Result := False;
    var Target := Region(Dest, Count);
    if (FDisk = nil) or ((Offset or Count) and 511 <> 0) or
      (Offset > ADFSize) or (Count > ADFSize - Offset) or
      (Target = nil) then
      Exit;
    while Count > 0 do
    begin
      if not FDisk.ReadSector(Offset div 512, Target^) then
        Exit;
      Inc(Offset, 512);
      Inc(Target, 512);
      Dec(Count, 512);
    end;
    Result := True;
  end;

  {$I Amiga.HLE.Memory.inc}

  function GuestName(A: Cardinal): string;
  begin
    Result := '';
    if A >= Cardinal(Length(FChip)) then
      Exit;
    while (A < Cardinal(Length(FChip))) and (FChip[A] <> 0) and (Result.Length < 255) do
    begin
      Result := Result + Char(FChip[A]);
      Inc(A);
    end;
  end;

  procedure Unsupported(Number: Word);
  begin
    if K.Unsupported < High(Word) then
      Inc(K.Unsupported);
    K.UnknownVector := Number;
  end;

  {$I Amiga.HLE.Tasks.inc}
  {$I Amiga.HLE.Input.inc}
  {$I Amiga.HLE.Interrupts.inc}
  {$I Amiga.HLE.Exec.inc}
  {$I Amiga.HLE.Graphics.inc}
  {$I Amiga.HLE.Intuition.inc}
  {$I Amiga.HLE.RamDisk.inc}
  {$I Amiga.HLE.Shell.inc}

  {$I Amiga.HLE.Files.inc}

  procedure DosCall(LVO: Word);
  const
    Handles = $3200;
  begin
    var D1 := S.CPU.DataRegisters[1];
    var D2 := S.CPU.DataRegisters[2];
    var D3 := S.CPU.DataRegisters[3];
    S.CPU.DataRegisters[0] := 0;
    var Handle := D1 shl 2;
    var ValidHandle := (D1 >= Handles div 4) and (D1 < (Handles + $800) div 4) and
      (Handle and $FF = 0) and (FChip[Handle + 4] <> 0);
    case LVO of
      30: // The mounted disk is read-only. Only RAM: accepts writes.
        begin
          var RawName := GuestName(D1);
          if SameText(RawName, 'NIL:') then
          begin
            S.CPU.DataRegisters[0] := $C02;
            Exit;
          end;
          if RawName.ToUpperInvariant.StartsWith('CON:') then
          begin
            S.CPU.DataRegisters[0] := $C01;
            Exit;
          end;
          var Name := Resolve(RawName);
          K.Tasks[K.Current].ErrorCode := 205;
          var Data: TBytes;
          if (Name.Length > 250) or ((D2 <> 1005) and (D2 <> 1006) and (D2 <> 1004)) then Exit;
          var Found := VolumeRead(Name, Data);
          var CreateFile := (D2 = 1006) or ((D2 = 1004) and not Found);
          if not CreateFile and not Found then Exit;
          K.Tasks[K.Current].ErrorCode := 0;
          for var I := 0 to 7 do
          begin
            Handle := Handles + Cardinal(I) * 256;
            if FChip[Handle + 4] <> 0 then
              Continue;
            if CreateFile and not RamStore(Name, False, nil) then
            begin
              K.Tasks[K.Current].ErrorCode := 214;
              Exit;
            end;
            K.Writable[I] := (D2 <> 1005) and Name.StartsWith('RAM:', True);
            PutLong(Handle, 0);
            for var J := 1 to Name.Length do
              FChip[Handle + 3 + Cardinal(J)] := Byte(Ord(Name[J]));
            FChip[Handle + 4 + Cardinal(Name.Length)] := 0;
            S.CPU.DataRegisters[0] := Handle shr 2;
            Exit;
          end;
        end;
      36:
        if ValidHandle then
        begin
          FChip[Handle + 4] := 0;
          S.CPU.DataRegisters[0] := $FFFFFFFF;
        end;
      42, 66:
        begin
          if (D1 >= $C00) and (D1 <= $C02) then Exit;
          S.CPU.DataRegisters[0] := $FFFFFFFF;
          var Data: TBytes;
          if not ValidHandle or not VolumeRead(GuestName(Handle + 4), Data) then
            Exit;
          var Offset := LongAt(Handle);
          if Offset > Cardinal(Length(Data)) then
            Exit;
          if LVO = 42 then
          begin
            var N := Min(D3, Cardinal(Length(Data)) - Offset);
            var Buffer := Region(D2, N);
            if Buffer = nil then
              Exit;
            if N <> 0 then
              Move(Data[Offset], Buffer^, N);
            PutLong(Handle, Offset + N);
            S.CPU.DataRegisters[0] := N;
          end
          else
          begin
            var Target := Int64(Integer(D2));
            case Integer(D3) of
              -1: ;
              0: Inc(Target, Offset);
              1: Inc(Target, Length(Data));
            else
              Exit;
            end;
            if (Target < 0) or (Target > Length(Data)) then
              Exit;
            PutLong(Handle, Cardinal(Target));
            S.CPU.DataRegisters[0] := Offset;
          end;
        end;
      72: S.CPU.DataRegisters[0] := Cardinal(-Ord(RamDelete(Resolve(GuestName(D1)))));
      120:
        begin
          var Path := Resolve(GuestName(D1));
          if RamStore(Path, True, nil) then S.CPU.DataRegisters[0] := LockPath(Path);
        end;
      48:
        if ValidHandle and K.Writable[(Handle - Handles) shr 8] then
        begin
          var Data: TBytes;
          var Path := GuestName(Handle + 4);
          var Offset := LongAt(Handle);
          var Buf := Region(D2, D3);
          S.CPU.DataRegisters[0] := $FFFFFFFF;
          K.Tasks[K.Current].ErrorCode := 221;
          if (Buf = nil) or not VolumeRead(Path, Data) or (Offset > Cardinal(Length(Data))) or
            (D3 > Cardinal(Length(FChip)) - Offset) then Exit;
          if Offset + D3 > Cardinal(Length(Data)) then SetLength(Data, Offset + D3);
          if D3 <> 0 then Move(Buf^, Data[Offset], D3);
          if not RamStore(Path, False, Data) then Exit;
          PutLong(Handle, Offset + D3);
          K.Tasks[K.Current].ErrorCode := 0;
          S.CPU.DataRegisters[0] := D3;
        end
        else if (D1 = $C02) or ((D1 = $C01) and Valid(D2, D3) and (D3 <= 65536)) then
        begin
          if (D3 <> 0) and (D1 = $C01) then
          begin
            var Text: AnsiString;
            SetString(Text, PAnsiChar(@FChip[D2]), D3);
            ConsoleText(string(Text));
          end;
          S.CPU.DataRegisters[0] := D3;
        end
        else
        begin
          K.Tasks[K.Current].ErrorCode := 214;
          S.CPU.DataRegisters[0] := $FFFFFFFF;
        end;
      84, 90, 96, 102, 126, 210, 402, 564, 612: FileCall(LVO, D1, D2, D3);
      216: S.CPU.DataRegisters[0] := Cardinal(-Ord((D1 = $C00) or (D1 = $C01)));
      294, 300:
        begin
          var Addr := K.Tasks[K.Current].Address + 156;
          if LVO = 300 then Inc(Addr, 4);
          S.CPU.DataRegisters[0] := LongAt(Addr);
          PutLong(Addr, D1);
        end;
      54: S.CPU.DataRegisters[0] := LongAt(K.Tasks[K.Current].Address + 156);
      60: S.CPU.DataRegisters[0] := LongAt(K.Tasks[K.Current].Address + 160);
      132: S.CPU.DataRegisters[0] := Cardinal(K.Tasks[K.Current].ErrorCode);
      138:
        if (D3 > 0) and (D3 < Cardinal(Length(FChip) - 4) div 4) then
          S.CPU.DataRegisters[0] := Spawn((D3 shl 2) + 4, S.CPU.DataRegisters[4], 0, 0, D1, ShortInt(Byte(D2)));
      144: TerminateTask(K.Current);
      156: if D1 > 0 then ReleaseBlock((D1 shl 2) - 4);
      198:
        begin
          K.Tasks[K.Current].Wake := S.Frame + Max(Cardinal(1), D1);
          K.Switch := True;
        end;
      222:
        begin
          var Command := GuestName(D1);
          if SameText(WordToken(Command), 'execute') then
            S.CPU.DataRegisters[0] := Cardinal(-Ord(PushScript(Resolve(WordToken(Command)))));
        end;
      462:
        begin
          S.CPU.DataRegisters[0] := Cardinal(K.Tasks[K.Current].ErrorCode);
          K.Tasks[K.Current].ErrorCode := Integer(D1);
        end;
      492: S.CPU.DataRegisters[0] := LongAt(K.Tasks[K.Current].Address + 172);
      498:
        begin
          var Seg := TagValue(D1, $800003E9, 0);
          var Entry := TagValue(D1, $800003EB, 0);
          if Seg <> 0 then Entry := (Seg shl 2) + 4;
          var Port := Spawn(Entry, TagValue(D1, $800003F3, K.StackSize), 0, 0,
            TagValue(D1, $800003F4, 0), ShortInt(Byte(TagValue(D1, $800003F5, 0))));
          if Port <> 0 then S.CPU.DataRegisters[0] := Port - 92;
        end;
      534: S.CPU.DataRegisters[0] := $3000;
      150:
        begin
          var Entry := LoadProgram(Resolve(GuestName(D1)));
          if Entry <> 0 then
            S.CPU.DataRegisters[0] := (Entry - 4) shr 2;
        end;
    else
      Unsupported($8000 + LVO);
    end;
  end;

  procedure InitBoot;
  begin
    S.CPU.DataRegisters[0] := 0;
    if (FDisk = nil) or not S.Changed then
      Exit;
    S.Changed := False;
    if not ReadDisk(0, 1024, BootBlock) or (LongAt(BootBlock) shr 8 <> $444F53) then
      Exit;
    var Sum := UInt64(0);
    for var I := 0 to 255 do
    begin
      Inc(Sum, LongAt(BootBlock + 4 * I));
      Sum := (Sum and $FFFFFFFF) + (Sum shr 32);
    end;
    if Sum <> $FFFFFFFF then
      Exit;
    WriteBus($BFE000, 0, 1, 2);
    WriteBus($BFE200, 0, 1, 3);
    WriteBus($BFD100, 1, 0, $FF00);
    WriteBus($BFD300, 1, 0, $FF00);
    S.Overlay := False;
    S.Reg[DMA] := $200;
    S.Reg[Control] := $1000;
    PutLong(4, ExecBase);
    for var I := 2 to 255 do
      PutLong(I * 4, HleROM + $200);
    for var I := 1 to 176 do
    begin
      PutChip(GraphicsBase - I * 6, $4EF9);
      PutLong(GraphicsBase - I * 6 + 2, HleROM + $3000 + I * 10);
      if I <= 144 then
      begin
        PutChip(IntuitionBase - I * 6, $4EF9);
        PutLong(IntuitionBase - I * 6 + 2, HleROM + $4000 + I * 10);
      end;
    end;
    for var I := 1 to 128 do
    begin
      PutChip(DosBase - I * 6, $4EF9);
      PutLong(DosBase - I * 6 + 2, HleROM + $2000 + I * 10);
      PutChip(ExecBase - I * 6, $4EF9);
      PutLong(ExecBase - I * 6 + 2, HleROM + $1000 + I * 10);
    end;
    PutLong(ExecBase + 20, (Cardinal(BigWord(FRom, 12)) shl 16) or BigWord(FRom, 14));
    PutLong(DosResident + 22, HleROM + $300);
    PutLong(DosBase + 20, LongAt(ExecBase + 20));
    PutLong(GraphicsBase + 20, LongAt(ExecBase + 20));
    FillChar(FChip[$3200], $800, 0);
    PutLong(ExecBase + 38, not Cardinal(ExecBase));
    PutLong(ExecBase + 62, Length(FChip)); // MaxLocMem
    PutLong(ExecBase + 276, $1D00); // ThisTask
    PutChip(ExecBase + 296, IfThen(FModel = A1200, 3, 0));
    PutLong(IntuitionBase + 20, LongAt(ExecBase + 20));
    PutLong(InputDevice + 20, LongAt(ExecBase + 20));
    if Length(FFast) <> 0 then FFastBase := $200000;
    K.Tasks[0].Active := True;
    K.Tasks[0].Address := $1D00;
    K.Tasks[0].Allocated := $FFFF;
    K.Running := True;
    K.StackSize := 4096;
    K.FailAt := 10;
    K.Search := 'C';
    Define('RAM:', 'RAM:');
    Define('T:', 'RAM:');
    Define('C:', 'C');
    Define('S:', 'S');
    Define('L:', 'L');
    Define('LIBS:', 'Libs');
    InitList(ExecBase + 392);
    InitPort($1D00 + 92, $1D00, 8);
    PutLong($1D00 + 156, $C00);
    PutLong($1D00 + 160, $C01);
    PutLong($1D00 + 172, $1E00 shr 2);
    PutLong(IORequest + 20, $1900);
    PutLong(IORequest + 24, $1A00);
    PutChip(IORequest + 28, 2);
    PutLong(IORequest + 32, 1024);
    PutLong(IORequest + 36, 1024);
    PutLong(IORequest + 40, BootBlock);
    PutLong(IORequest + 44, 0);
    S.CPU.AddressRegisters[1] := IORequest;
    S.CPU.AddressRegisters[6] := ExecBase;
    S.CPU.DataRegisters[0] := 1;
  end;

  procedure DiskIO(RequestAddr: Cardinal);
  begin
    var Cmd := Chip(RequestAddr + 28) and $7FFF;
    var Count := LongAt(RequestAddr + 36);
    var Offset := LongAt(RequestAddr + 44);
    var Error := 0;
    var Actual := Cardinal(0);
    case Cmd of
      2:
        if ReadDisk(Offset, Count, LongAt(RequestAddr + 40)) then
          Actual := Count
        else
          Error := 21;
      4, 5: ; // Update, Clear
      9:
        begin
          Actual := Ord(S.Motor);
          S.Motor := Count <> 0;
        end;
      10:
        if Offset < ADFSize then
        begin
          S.Cylinder := Offset div (22 * 512);
          SelectTrack(True);
        end
        else
          Error := 30;
      13: Actual := Ord(FDisk = nil);
      14: Actual := Ord((FDisk = nil) or FDisk.WriteProtected);
      19: Actual := 160;
    else
      Error := -3;
    end;
    PutLong(RequestAddr + 32, Actual);
    PutChip(RequestAddr + 30, (Chip(RequestAddr + 30) and $FF00) or Byte(Error));
    S.CPU.DataRegisters[0] := Cardinal(Error);
  end;

begin
  var A1 := S.CPU.AddressRegisters[1];
  var D0 := S.CPU.DataRegisters[0];
  case Vector of
    0: InitBoot;
    96:
      if SameText(GuestName(A1), 'dos.library') then
        S.CPU.DataRegisters[0] := DosResident
      else
        S.CPU.DataRegisters[0] := 0;
    $FFFE:
      begin
        var Target := LongAt(ExecBase + 42);
        if (Target < $400) or (Target >= Cardinal(Length(FChip))) or Odd(Target) then
          Target := HleROM + $100;
        PutLong(ExecBase + 42, 0);
        S.CPU.AddressRegisters[5] := Target;
      end;
    $FA1..$FA6, $FB1..$FB6, $FC1..$FC6:
      NextServer(Vector and 15, Vector < $FB0, Vector >= $FC0);
    $FFFA:
      begin
        InputEvent(1, K.Key, 0, 0);
        SendEvent($400, K.Key);
      end;
    $FFFB: PollWindow;
    $FFFC:
      begin
        if K.Tasks[K.Current].Address = K.InputTask then K.InputTask := 0;
        TerminateTask(K.Current);
      end;
    $FFFD:
      begin
        K.ReturnCode := Integer(D0);
        if (K.ReturnCode >= K.FailAt) and (K.Depth > 0) then Dec(K.Depth);
        ReleaseBlock(K.Command);
        K.Command := 0;
        ReleaseBlock(K.CommandStack);
        K.CommandStack := 0;
        NextCommand;
        if S.CPU.AddressRegisters[0] = 0 then
          TerminateTask(0);
      end;
    $FFFF:
      begin
        PushScript('S/startup-sequence');
        NextCommand;
      end;
    $4006..$4420: GraphicsCall(Vector and $FFF);
    $6006..$6360: IntuitionCall(Vector and $FFF);
    $8006..$8300: DosCall(Vector and $7FFF);
    456, 462:
      begin
        if LongAt(A1 + 20) = InputDevice then
          InputIO(A1)
        else
          DiskIO(A1);
        if Vector = 462 then
          Post(LongAt(A1 + 14), A1, True);
      end;
    468: S.CPU.DataRegisters[0] := A1;
    474: S.CPU.DataRegisters[0] := Cardinal(ShortInt(Byte(Chip(A1 + 30))));
    624, 630:
      begin
        var Src := Region(S.CPU.AddressRegisters[0], D0);
        var Dest := Region(A1, D0);
        if (Src <> nil) and (Dest <> nil) then
          Move(Src^, Dest^, D0);
      end;
  else
    ExecCall(Vector);
  end;
end;
