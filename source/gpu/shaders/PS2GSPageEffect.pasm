// A PSMCT32 block (8x8) and its PSMT8 view (16x16) occupy the same
// 256 bytes. The host excludes reads outside that block. Snapshot all
// words before any writes, even for a partially covered page.
{$I PS2GSLLETables.pasm}
type
  TPush = record
    Base, DataAt, Mask, Blend: Cardinal;
  end;
  TBlock = array[0..63] of Cardinal;
var
  [Binding(0, 0)]
  RAM: array of Cardinal;
  [Binding(0, 1), ReadOnly]
  Data: array of Cardinal;
  [Binding(0, 2), ReadOnly]
  Fixed: array of Cardinal;
  [PushConstant]
  PC: TPush;
  [Shared]
  Snapshot: TBlock;

[Vulkan11, LocalSize(8, 8, 1)]
procedure Main;
begin
  var G := WorkgroupID.X + 8 * WorkgroupID.Y;
  var Base := PC.Base + (Blocks[G] shl 6);
  var L := LocalInvocationIndex;
  Snapshot[L] := RAM[Base + L];
  Barrier;
  var X := L and 7;
  var Y := L shr 3;
  // Four 8x2 strips per block, encoded as local U, V and region bit.
  var Strip := Data[PC.DataAt + 256 + G * 4 + (Y shr 1)];
  if Strip <> 0 then
  begin
    var U := (((Strip and 15) + X) and 7) or ((Strip shr 8) and 8);
    var V := ((Strip shr 4) and 15) + (Y and 1);
    var ByteAt := GSColumn8[V * 16 + U];
    var Index := (Snapshot[ByteAt shr 2] shr ((ByteAt and 3) * 8)) and 255;
    var C := Data[PC.DataAt + Index];
    var At := (X and 1) + ((Y and 1) shl 1) + ((X shr 1) shl 2) + ((Y shr 1) shl 4);
    var Old := Snapshot[At];
    if PC.Blend >= 2 then
    begin
      var Start := (PC.Blend - 2) shl 16;
      var R := Fixed[Start + (C and 255) + ((Old and 255) shl 8)];
      var Gc := Fixed[Start + ((C shr 8) and 255) + (Old and $FF00)];
      var B := Fixed[Start + ((C shr 16) and 255) + ((Old shr 8) and $FF00)];
      C := (R and 255) or (Gc and $FF00) or (B and $FF0000);
    end
    else if PC.Blend <> 0 then
    begin
      var RGB := Integer3(Integer(C and 255), Integer((C shr 8) and 255), Integer((C shr 16) and 255));
      var D := Integer3(Integer(Old and 255), Integer((Old shr 8) and 255), Integer((Old shr 16) and 255));
      RGB := Clamp(ArithmeticShiftRight((RGB - D) * Integer(Old shr 24), 7) + D, 0, 255);
      C := (C and $FF000000) or Cardinal(RGB.R) or (Cardinal(RGB.G) shl 8) or (Cardinal(RGB.B) shl 16);
    end;
    RAM[Base + At] := (Old and PC.Mask) or (C and not PC.Mask);
  end;
end;
