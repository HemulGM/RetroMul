unit Naomi.JVS;

// Maple bridge with one two-player JVS I/O board (837-13551).
{$POINTERMATH ON}{$R-}{$Q-}

interface

uses
  DC.Maple, Core.Snapshots;

type
  TNaomiJVS = class(TDCMapleDevice)
  private
    FRepeat: ShortString;
    FPending: array[0..31] of ShortString;
    procedure Transmit(Channel, Node, Mode: Byte; Data: PByte; Count: Integer);
    function Receive(Channel: Byte; Reply: PCardinal): Integer;
  public
    EEPROM: array[0..127] of Byte;
    Buttons, Coins: array[0..1] of Word;
    Test: Boolean;
    procedure Reset;
    function Handle(Command, Address: Byte; Data: PCardinal; Words: Integer; Reply: PCardinal; out Response: Byte): Integer; override;
    procedure SerializeState(Archive: TStateArchive); override;
  end;

implementation

uses
  System.SysUtils, System.Math;

procedure TNaomiJVS.Reset;
begin
  FillChar(FPending, SizeOf(FPending), 0);
  FillChar(FRepeat, SizeOf(FRepeat), 0);
  FillChar(Coins, SizeOf(Coins), 0);
end;

procedure TNaomiJVS.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(FPending, SizeOf(FPending));
  Archive.Field(FRepeat, SizeOf(FRepeat));
  Archive.Field(EEPROM, SizeOf(EEPROM));
  Archive.Field(Coins, SizeOf(Coins));
end;

procedure TNaomiJVS.Transmit(Channel, Node, Mode: Byte; Data: PByte; Count: Integer);
const
  Board = 'SEGA ENTERPRISES,LTD.;I/O BD JVS;837-13551 ;Ver1.00;98/10';
var
  Request, Packet: ShortString;
  Pos: Integer;

  function Next: Byte;
  begin
    Result := 0;
    if Pos <= Length(Request) then
      Result := Byte(Request[Pos]);
    Inc(Pos);
  end;

  procedure Put(Value: Integer);
  begin
    Packet := Packet + AnsiChar(Value and $FF);
  end;

begin
  FPending[Channel] := '';
  if (Node <> 1) and (Node <> $FF) then
    Exit;
  SetLength(Request, Count);
  if Count > 0 then
    Move(Data^, Request[1], Count);
  if (Mode <> $17) and (Node = 1) then
    if Mode = $19 then
      Request := FRepeat + Request
    else
      Request := Request + FRepeat;
  if (Request = '') or (Byte(Request[1]) = $F0) then
    Exit;
  Packet := #$E0#0#0#1;
  Pos := 1;
  while Pos <= Length(Request) do
  begin
    var Cmd := Next;
    Put(1);
    case Cmd of
      $F1:
        begin
          if Next <> 1 then
            Exit;
          Put(5);
        end;
      $10:
        Packet := Packet + Board + #0;
      $11:
        Put($11);
      $12:
        Put($20);
      $13:
        Put($10);
      $14:
        Packet := Packet + #1#2#13#0#2#2#0#0#3#8#16#0#$12#6#0#0#0;
      $15:
        Break;
      $20:
        begin
          var Players := Next;
          var Width := Next;
          Put(Ord(Test) shl 7);
          for var I := 0 to Min(2, Integer(Players)) - 1 do
          begin
            Put(Buttons[I] shr 8);
            if Width > 1 then
              Put(Buttons[I]);
          end;
        end;
      $21:
        for var I := 0 to Min(2, Integer(Next)) - 1 do
        begin
          Put((Coins[I] shr 8) and $3F);
          Put(Coins[I]);
        end;
      $22:
        for var I := 1 to Min(8, Integer(Next)) do
        begin
          Put($80);
          Put(0);
        end;
      $30, $35:
        begin
          var Slot := Integer(Next) - 1;
          var N := Integer(Next) shl 8;
          Inc(N, Next);
          if Slot in [0, 1] then
            if Cmd = $30 then
              Coins[Slot] := Max(0, Integer(Coins[Slot]) - N)
            else
              Coins[Slot] := (Coins[Slot] + N) and $3FFF;
        end;
      $32, $33:
        begin
          var Size := Next;
          Inc(Pos, Size);
        end;
    else
      Packet[Length(Packet)] := #2;
      Break;
    end;
  end;
  if Length(Packet) > 254 then
    Exit;
  Packet[3] := AnsiChar(Length(Packet) - 2);
  var Sum := 0;
  for var I := 2 to Length(Packet) do
    Inc(Sum, Byte(Packet[I]));
  Put(Sum);
  FPending[Channel] := Packet;
end;

function TNaomiJVS.Receive(Channel: Byte; Reply: PCardinal): Integer;
begin
  var N := Length(FPending[Channel]);
  Result := 5;
  Reply[0] := $FFFFFF32;
  Reply[1] := $FFFFFF00;
  if N = 0 then
    Exit;
  Reply[0] := $FFFFFF16;
  Reply[4] := $018E0000 or (Cardinal(Channel) shl 8);
  Reply[5] := N shl 8;
  Move(FPending[Channel][1], PByte(Reply)[22], N);
  FPending[Channel] := '';
  Result := (N + 25) div 4;
end;

function TNaomiJVS.Handle(Command, Address: Byte; Data: PCardinal; Words: Integer; Reply: PCardinal; out Response: Byte): Integer;
const
  ID: AnsiString = '315-6149    COPYRIGHT SEGA ENTERPRISES CO,LTD.  1998';
begin
  Result := 0;
  ExtraWords := 0;
  Response := 7;
  var B := PByte(Data);
  var Bytes := Words * 4;
  FillChar(Reply^, 80 * 4, 0);
  case Command of
    1:
      Response := 5;
    2:
      Response := 6;
    3, 4:
      Exit;
    $80:
      if (Bytes >= 28) and (B[1] <> $FF) then
      begin
        Response := $80;
        for var I := 0 to 27 do
          Inc(Reply[0], B[I]);
        Reply[0] := Byte(Reply[0]);
        Reply[1] := $00200007;
        ExtraWords := 1;
        Result := 1;
      end;
    $82:
      begin
        Response := $83;
        Move(ID[1], Reply[0], 28);
        Reply[7] := $05200083;
        Move(ID[29], Reply[8], 20);
        ExtraWords := 6;
        Result := 7;
      end;
    $84:
      begin
        Response := $85;
        Result := 1;
      end;
    $86:
      begin
        if Bytes < 4 then
          Exit;
        Response := $87;
        Result := 1;
        var Offset := B[1] and 127;
        var Mode := B[0];
        case Mode of
          1:
            Reply[0] := 2;
          3:
            begin
              Move(EEPROM[Offset], Reply[0], 128 - Offset);
              Result := 32;
            end;
          $0B:
            begin
              var Count := Min(Bytes - 4, Min(Integer(B[2]), 128 - Offset));
              if Count > 0 then
                Move(B[4], EEPROM[Offset], Count);
              Move(EEPROM[0], Reply[0], 4);
            end;
          $13:
            begin
              var N := Min(Integer(B[2]), Bytes - 3);
              SetLength(FRepeat, N);
              if N > 0 then
                Move(B[3], FRepeat[1], N);
              Reply[0] := $14 or ((N + 1) shl 16);
            end;
          $15:
            Result := Receive(B[1] and 31, Reply);
          $17, $19, $21, $27, $33, $35:
            begin
              var Channel := 0;
              var Start := 1;
              if Bytes >= 8 then
              begin
                Channel := B[5] and 31;
                Start := 6;
              end;
              var Ack := $008E0018 or (Channel shl 8);
              if Mode in [$27, $35] then
              begin
                Inc(Start);
                Ack := $008E0026 or (Channel shl 8);
              end;
              if Mode in [$33, $35] then
              begin
                Result := Receive(Channel, Reply);
                Reply[Result] := $01200087;
                Reply[Result + 1] := Ack;
                ExtraWords := 2;
              end
              else
                Reply[0] := Ack;
              if (Start + 2 <= Bytes) and (Start + 2 + B[Start + 1] <= Bytes) then
                Transmit(Channel, B[Start], Mode, B + Start + 2, B[Start + 1]);
            end;
          $31:
            begin
              Reply[0] := $FFFFFF32;
              Reply[1] := $FFF9FF00;
              Result := 5;
            end;
        end;
      end;
  else
    Response := $FD;
  end;
end;

end.

