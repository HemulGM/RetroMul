unit RM.Platforms.Flash.Gamepads;

interface

uses
  RM.Gamepad.Base;

const
  FlashPadNES = 'pad';
  FlashPadSega3 = 'pad-sega3';
  FlashPadSega6 = 'pad-sega6';
  FlashPadPS1 = 'pad-ps1';
  FlashPadL2Index = 0;

type
  TFlashNESGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TFlashSega3Gamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TFlashSega6Gamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TFlashPS1Gamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

implementation

uses
  System.Types, Core.Emulation, RM.VirtualController;

procedure TFlashNESGamepad.BuildLayout;
begin
  AddPad;
  AddMenus;
  AddButton(TEmulatorButton.B, 'B', TVirtualSide.Right, 52, 208, 72, 72);
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 144, 172, 72, 72);
end;

procedure TFlashSega3Gamepad.BuildLayout;
begin
  AddPad;
  AddMenus('', 'START');
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 12, 216, 64, 64);
  AddButton(TEmulatorButton.B, 'B', TVirtualSide.Right, 88, 196, 64, 64);
  AddButton(TEmulatorButton.C, 'C', TVirtualSide.Right, 164, 176, 64, 64);
end;

procedure TFlashSega6Gamepad.BuildLayout;
begin
  AddPad;
  AddMenus('', 'START');
  AddButton(TEmulatorButton.Mode, 'MODE', TVirtualSide.Left, 16, 74, 88, 36, True);
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 12, 220, 60, 60);
  AddButton(TEmulatorButton.B, 'B', TVirtualSide.Right, 88, 220, 60, 60);
  AddButton(TEmulatorButton.C, 'C', TVirtualSide.Right, 164, 220, 60, 60);
  AddButton(TEmulatorButton.X, 'X', TVirtualSide.Right, 12, 148, 60, 60);
  AddButton(TEmulatorButton.Y, 'Y', TVirtualSide.Right, 88, 148, 60, 60);
  AddButton(TEmulatorButton.Z, 'Z', TVirtualSide.Right, 164, 148, 60, 60);
end;

procedure TFlashPS1Gamepad.BuildLayout;
begin
  AddPad;
  AddMenus;
  AddButton(TEmulatorButton.C, 'L1', TVirtualSide.Left, 16, 20, 96, 36, True);
  AddAuxiliaryButton(FlashPadL2Index, 'L2', TVirtualSide.Left, RectF(128, 20, 224, 56));
  AddButton(TEmulatorButton.Mode, 'R2', TVirtualSide.Right, 16, 20, 96, 36, True);
  AddButton(TEmulatorButton.Z, 'R1', TVirtualSide.Right, 128, 20, 96, 36, True);
  AddButton(TEmulatorButton.Y, 'Tri', TVirtualSide.Right, 88, 120, 60, 60, False, VirtualIconTriangle);
  AddButton(TEmulatorButton.X, 'Sq', TVirtualSide.Right, 16, 184, 60, 60, False, VirtualIconSquare);
  AddButton(TEmulatorButton.B, 'O', TVirtualSide.Right, 160, 184, 60, 60, False, VirtualIconCircle);
  AddButton(TEmulatorButton.A, 'X', TVirtualSide.Right, 88, 248, 60, 60, False, VirtualIconCross);
end;

end.
