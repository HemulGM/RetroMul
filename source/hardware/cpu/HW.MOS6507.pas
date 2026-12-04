unit HW.MOS6507;

interface

uses
  HW.MOS6510, Core.Snapshots;

type
  // The 6507 shares the NMOS instruction/bus engine and decimal arithmetic.
  // Its 13-bit address decoding and unconnected interrupt pins belong to the bus.
  TCPU6507 = class(TCPU6510)
  public
    procedure SerializeState(State: TStateArchive);
  end;

implementation

procedure TCPU6507.SerializeState(State: TStateArchive);
begin
  SerializeWrappedState(State);
end;

end.
