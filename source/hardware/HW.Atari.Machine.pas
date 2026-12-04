unit HW.Atari.Machine;

interface

uses
  HW.Video.ANTIC, HW.Video.GTIA, Core.Emulation.Types, Core.Snapshots,
  Core.InputConfig;

type
  TAtariFrameMachine = class
  protected
    FFrame: TEmulatorFrame;
    FSamples: TArray<SmallInt>;
    procedure RenderVideoCycle(ANTIC: TANTIC; GTIA: TGTIA; Line, Cycle: Integer);
  public
    procedure Reset; virtual; abstract;
    procedure SetInput(const Input: TEmulatorInput); virtual; abstract;
    procedure SetKeypad(Port: Integer; Mask: Word); virtual;
    procedure SetKeyboard(Keys: Word); virtual;
    procedure SetDiskReadMuted(Muted: Boolean); virtual;
    procedure SetInputPorts(const Ports: TCoreInputPorts); virtual;
    procedure FlushMedia; virtual;
    procedure RunFrame; virtual; abstract;
    procedure SerializeState(State: TStateArchive); virtual; abstract;
    function GetRate: Double; virtual; abstract;
    property Frame: TEmulatorFrame read FFrame;
    property Samples: TArray<SmallInt> read FSamples;
    property Rate: Double read GetRate;
  end;

implementation

uses
  System.UITypes, HW.Atari.Timing;

procedure TAtariFrameMachine.RenderVideoCycle(ANTIC: TANTIC; GTIA: TGTIA; Line, Cycle: Integer);
begin
  for var ColorClock := Cycle * 2 to Cycle * 2 + 1 do
  begin
    GTIA.ClockObjects(ColorClock);
    if ANTIC.GraphicsActive and (ColorClock >= 32) and (ColorClock < 224) then
      for var Pixel := ColorClock * 2 to ColorClock * 2 + 1 do
      begin
        var Color: TAlphaColor := $FF000000;
        if (ColorClock >= $22) and (ColorClock < $DE) then
          Color := GTIA.Pixel(Pixel, ANTIC.PixelAt(Pixel));
        if Line < 248 then
          FFrame.Pixels[(Line - 8) * AtariFrameWidth + Pixel - 64] := Color;
      end;
  end;
end;

procedure TAtariFrameMachine.SetInputPorts(const Ports: TCoreInputPorts);
begin
end;

procedure TAtariFrameMachine.FlushMedia;
begin
end;

procedure TAtariFrameMachine.SetKeyboard(Keys: Word);
begin
end;

procedure TAtariFrameMachine.SetDiskReadMuted(Muted: Boolean);
begin
end;

procedure TAtariFrameMachine.SetKeypad(Port: Integer; Mask: Word);
begin
end;

end.
