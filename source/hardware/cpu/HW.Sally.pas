unit HW.Sally;

interface

uses
  HW.MOS6510, Core.Snapshots;

type
  // Sally uses the NMOS instruction engine; ANTIC stalls its bus externally.
  TCPUSally = class(TCPU6510)
  public
    procedure SerializeState(State: TStateArchive);
  end;

implementation

procedure TCPUSally.SerializeState(State: TStateArchive);
begin
  SerializeWrappedState(State);
end;

end.
