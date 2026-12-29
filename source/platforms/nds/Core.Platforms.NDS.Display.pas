unit Core.Platforms.NDS.Display;

interface

uses
  System.Types, Core.Emulation.Types;

const
  NDS_SCREEN_GAP_MAX = 128;

type
  TNDSDisplayMode = (Stacked, SideBySide);

  // Presentation geometry only. The hardware frame remains 256 x 384.
  TNDSDisplayLayout = record
    Mode: TNDSDisplayMode;
    Gap, Scale: Integer;
    class function Create(Mode: TNDSDisplayMode; Gap: Integer): TNDSDisplayLayout; static;
    function Width: Integer;
    function Height: Integer;
    function Screens: TArray<TRect>;
    function SameAs(const Other: TNDSDisplayLayout): Boolean;
    function TouchPoint(X, Y: Integer; out TouchX, TouchY: Integer): Boolean;
    procedure Compose(const Source: TEmulatorFrame; out Frame: TEmulatorFrame);
  end;

implementation

uses
  System.SysUtils, System.Math, System.UITypes;

class function TNDSDisplayLayout.Create(Mode: TNDSDisplayMode; Gap: Integer): TNDSDisplayLayout;
begin
  Result.Mode := Mode;
  Result.Gap := EnsureRange(Gap, 0, NDS_SCREEN_GAP_MAX);
  Result.Scale := 1;
end;

function TNDSDisplayLayout.Width: Integer;
begin
  Result := 256;
  if Mode = TNDSDisplayMode.SideBySide then
    Result := 512 + Gap;
  Result := Result * Scale;
end;

function TNDSDisplayLayout.Height: Integer;
begin
  Result := 192;
  if Mode = TNDSDisplayMode.Stacked then
    Result := 384 + Gap;
  Result := Result * Scale;
end;

function TNDSDisplayLayout.Screens: TArray<TRect>;
begin
  SetLength(Result, 2);
  Result[0] := Rect(0, 0, 256 * Scale, 192 * Scale);
  if Mode = TNDSDisplayMode.SideBySide then
    Result[1] := Rect((256 + Gap) * Scale, 0, Width, Height)
  else
    Result[1] := Rect(0, (192 + Gap) * Scale, Width, Height);
end;

function TNDSDisplayLayout.SameAs(const Other: TNDSDisplayLayout): Boolean;
begin
  Result := (Mode = Other.Mode) and (Gap = Other.Gap) and (Scale = Other.Scale);
end;

function TNDSDisplayLayout.TouchPoint(X, Y: Integer; out TouchX, TouchY: Integer): Boolean;
begin
  var Bounds := Screens[1];
  Result := Bounds.Contains(Point(X, Y));
  if Result then
  begin
    TouchX := (X - Bounds.Left) div Scale;
    TouchY := (Y - Bounds.Top) div Scale;
  end
  else
  begin
    TouchX := -1;
    TouchY := -1;
  end;
end;

procedure TNDSDisplayLayout.Compose(const Source: TEmulatorFrame; out Frame: TEmulatorFrame);
begin
  if (Scale < 1) or (Scale > 8) or (Source.Width <> 256 * Scale) or (Source.Height <> 384 * Scale) or
    (Length(Source.Pixels) <> Source.Width * Source.Height) then
    raise EArgumentException.Create('Invalid Nintendo DS hardware frame');
  Frame := Source;
  Frame.Width := Width;
  Frame.Height := Height;
  if (Mode = TNDSDisplayMode.Stacked) and (Gap = 0) then
    Exit;
  Frame.Pixels := nil;
  SetLength(Frame.Pixels, Frame.Width * Frame.Height);
  // Both screens cover the output except for the gap. Avoid painting over
  // the full scaled frame immediately before copying the LCDs into it.
  var Half := Length(Source.Pixels) div 2;
  var Space := Gap * Scale;
  if Mode = TNDSDisplayMode.Stacked then
  begin
    var Next := Half + Space * Frame.Width;
    Move(Source.Pixels[0], Frame.Pixels[0], Half * SizeOf(TAlphaColor));
    for var I := Half to Next - 1 do
      Frame.Pixels[I] := TAlphaColors.Black;
    Move(Source.Pixels[Half], Frame.Pixels[Next], Half * SizeOf(TAlphaColor));
    Exit;
  end;
  for var Y := 0 to Frame.Height - 1 do
  begin
    var Row := Y * Frame.Width;
    var Start := Y * Source.Width;
    Move(Source.Pixels[Start], Frame.Pixels[Row], Source.Width * SizeOf(TAlphaColor));
    for var I := 0 to Space - 1 do
      Frame.Pixels[Row + Source.Width + I] := TAlphaColors.Black;
    Move(Source.Pixels[Half + Start], Frame.Pixels[Row + Source.Width + Space], Source.Width * SizeOf(TAlphaColor));
  end;
end;

end.

