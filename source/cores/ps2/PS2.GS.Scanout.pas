unit PS2.GS.Scanout;

interface

{$I ..\..\Core.Definitions.Inc}

{$IFDEF VULKAN_PRESENT}
uses
  Core.Emulation.Types;
{$ENDIF}

type
  TPS2PageQueueTimes = array[0..511] of Int64;

  PPS2PageQueueTimes = ^TPS2PageQueueTimes;

  TRGBDamage = array[0..15] of Cardinal;

  PRGBDamage = ^TRGBDamage;

var
  NextGSQueueId: Int64;

const
  TrackDisplayRGB = True;

// A display read may reuse scaled pixels only for pages owned by its queue
// through the required serial. The pointers belong to the active read scope.
threadvar
  GSWriterQueueId, GSReaderQueueId: Int64;
  GSCompletedPrefix: PInt64;
  GSDisplayPageTimes: PPS2PageQueueTimes;
  ChannelDamage: PRGBDamage;
  ChannelFrom, ChannelTo: Int64;

{$IFDEF VULKAN_PRESENT}
type
  TGSScanCircuit = record
    // Base is a word offset for scaled pixels, -1 for native pages or
    // -2 for pages overlaid on a scaled GPU surface.
    Width, Height, Left, Top, FB, DBX, DBY, Base: Integer;
  end;

  TGSScanParams = record
    Width, Height, Scale, Lines, Mode, Background: Integer;
    Front, Back: TGSScanCircuit;
  end;

const
  GSScanDirectory = 10240;
  GSScanHeaderWords = GSScanDirectory + 512;
  GSScanShader = '''
    var
      [Binding(0, 0), WriteOnly] Output: array of Cardinal;
      [Binding(0, 1), ReadOnly] Input: array of Cardinal;
      [PushConstant] P: record
        Width, Height, Scale, Lines, Mode, Background: Integer;
        W1, H1, Left1, Top1, FB1, DBX1, DBY1, Base1: Integer;
        W2, H2, Left2, Top2, FB2, DBX2, DBY2, Base2: Integer;
      end;

    // Native pages use the GS addressing tables. Scaled circuit data, when
    // provided by the high-resolution renderer, is already in raster order.
    function Pixel(X, Y, W, FB, DBX, DBY, Base: Integer): Cardinal;
    begin
      if Base >= 0 then Exit(Input[Base + Y * W + X]);
      var U := DBX + X div P.Scale;
      var V := DBY + Y div P.Scale;
      var Format := (FB shr 15) and 31;
      var Narrow := (Format = 2) or (Format = 10);
      var Row := V shr 5;
      if Narrow then Row := V shr 6;
      var Page := ((FB and 511) + Row * ((FB shr 9) and 63) + (U shr 6)) and 511;
      var Start := Integer(Input[10240 + Page]);
      if not Narrow then
      begin
        var Offset := Integer(Input[(V and 31) * 64 + (U and 63)]);
        var C := Input[Start + Offset];
        if Format <= 1 then C := C or $FF000000;
        Exit(C);
      end;
      var Table := 2048;
      if Format = 10 then Table := 6144;
      var Half := Integer(Input[Table + (V and 63) * 64 + (U and 63)]);
      var Bits := Input[Start + (Half shr 1)] shr Cardinal((Half and 1) * 16);
      Result := ((Bits and 31) shl 3) or ((Bits and 992) shl 6) or
        ((Bits and 31744) shl 9) or ((Bits and 32768) shl 16);
    end;

    function Blend(F, B, A: Cardinal): Cardinal;
    begin
      if A >= 128 then Exit(F);
      var K := 128 - A;
      var RB := (((F and $FF00FF) * A + (B and $FF00FF) * K) shr 7) and $FF00FF;
      var G := (((F and $FF00) * A + (B and $FF00) * K) shr 7) and $FF00;
      Result := RB or G;
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.Width) or (Y >= P.Height * P.Lines) then Exit;
      var I := Y * P.Width + X;
      if (P.Mode and 3) = 0 then
      begin
        Output[I] := 0;
        Exit;
      end;
      var Line := Y div P.Lines;
      // A mixed 32-bit circuit starts with a GPU copy of the scaled image.
      // Keep owned pages intact and only replace pages supplied by the GS.
      if P.Base1 = -2 then
      begin
        var Page := ((P.FB1 and 511) + ((P.DBY1 + Line div P.Scale) shr 5) *
          ((P.FB1 shr 9) and 63) + ((P.DBX1 + X div P.Scale) shr 6)) and 511;
        if Input[10240 + Page] = 0 then Exit;
      end;
      var C := Cardinal(P.Background);
      var U := X - P.Left2;
      var V := Line - P.Top2;
      if (U >= 0) and (V >= 0) and (U < P.W2) and (V < P.H2) then
        C := Pixel(U, V, P.W2, P.FB2, P.DBX2, P.DBY2, P.Base2);
      U := X - P.Left1;
      V := Line - P.Top1;
      if (U >= 0) and (V >= 0) and (U < P.W1) and (V < P.H1) then
      begin
        var F := Pixel(U, V, P.W1, P.FB1, P.DBX1, P.DBY1, P.Base1);
        var A := F shr 24;
        if (P.Mode and 32) <> 0 then A := Cardinal((P.Mode shr 8) and 255);
        C := Blend(F, C, A);
      end;
      Output[I] := $FF000000 or ((C and 255) shl 16) or (C and $FF00) or ((C shr 16) and 255);
    end;
    ''';

function RenderGSScanout(const Scanout: IEmulationScanout; const P: TGSScanParams; const Pages: array of Cardinal; Memory: PByte; const High1, High2: TArray<Cardinal>; const Scaled: IEmulationVideoSurface): IEmulationVideoSurface;
{$ENDIF}

implementation

{$IFDEF VULKAN_PRESENT}
uses
  PS2.GS.Memory;

var
  Offsets: array[0..GSScanDirectory - 1] of Cardinal;

{$POINTERMATH ON}
function RenderGSScanout(const Scanout: IEmulationScanout; const P: TGSScanParams; const Pages: array of Cardinal; Memory: PByte; const High1, High2: TArray<Cardinal>; const Scaled: IEmulationVideoSurface): IEmulationVideoSurface;
const
  PageWords = 2048;
begin
  Result := nil;
  if (Scanout = nil) or (Length(Pages) <> 16) or
    ((P.Front.Base = -2) and (Scaled = nil)) then
    Exit;
  var Words := GSScanHeaderWords;
  if P.Front.Base > 0 then
    Inc(Words, Length(High1));
  var Separate := (P.Back.Base > 0) and (P.Back.Base <> P.Front.Base);
  if Separate then
    Inc(Words, Length(High2));
  var Next := Words;
  for var Page := 0 to 511 do
    if (Pages[Page shr 5] and (Cardinal(1) shl (Page and 31))) <> 0 then
      Inc(Words, PageWords);
  var Data := Scanout.BeginUpload(Words * 4);
  if Data = nil then
    Exit;
  Move(Offsets, Data^, SizeOf(Offsets));
  FillChar(Data[GSScanDirectory * 4], 512 * 4, 0);
  if P.Front.Base > 0 then
    Move(High1[0], Data[P.Front.Base * 4], Length(High1) * 4);
  if Separate then
    Move(High2[0], Data[P.Back.Base * 4], Length(High2) * 4);
  // The async snapshot only owns the pages in this display cut.
  for var Page := 0 to 511 do
    if (Pages[Page shr 5] and (Cardinal(1) shl (Page and 31))) <> 0 then
    begin
      PCardinal(Data)[GSScanDirectory + Page] := Next;
      Move(Memory[Page * 8192], Data[Next * 4], 8192);
      Inc(Next, PageWords);
    end;
  Result := Scanout.Render(P.Width, P.Height * P.Lines, P, SizeOf(P), Scaled);
end;

procedure InitOffsets;
begin
  for var I := 0 to 4095 do
  begin
    var X := Cardinal(I and 63);
    var Y := Cardinal(I shr 6);
    if I < 2048 then
      Offsets[I] := TPS2GSMemory.Addr32(0, 1, X, Y);
    Offsets[2048 + I] := TPS2GSMemory.Addr16(0, 1, X, Y);
    Offsets[6144 + I] := TPS2GSMemory.Addr16S(0, 1, X, Y);
  end;
end;

initialization
  InitOffsets;
{$ENDIF}
end.

