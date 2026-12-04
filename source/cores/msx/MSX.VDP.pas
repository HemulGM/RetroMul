unit MSX.VDP;

interface

uses
  HW.Video.V99xx, MSX.Machine;

type
  TMSXSpriteFetch = HW.Video.V99xx.TMSXSpriteFetch;

  TMSXStatusTransition = HW.Video.V99xx.TMSXStatusTransition;

  TMSXVideoRead = HW.Video.V99xx.TMSXVideoRead;

  TMSXLineTiming = HW.Video.V99xx.TMSXLineTiming;

  TMSXVideoAccessTrace = HW.Video.V99xx.TMSXVideoAccessTrace;

  TMSXCPUAccessTrace = HW.Video.V99xx.TMSXCPUAccessTrace;

  TMSXCommandAccessTrace = HW.Video.V99xx.TMSXCommandAccessTrace;

  TMSXVDP = class(TV99xxVDP)
  public
    constructor Create(Model: TMSXModel; PAL: Boolean = False; Clocked: Boolean = False);
  end;

implementation

constructor TMSXVDP.Create(Model: TMSXModel; PAL, Clocked: Boolean);
const
  Profiles: array[TMSXModel] of TVDPProfile = (VDPTMSCompatible, VDPV9938Compatible, VDPV9958Only);
begin
  inherited Create(Profiles[Model], PAL, Clocked);
end;

end.

