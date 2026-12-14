unit RM.Version;

interface

uses
  RA.Protocol;

const
  {$I RM.Build.inc}
  RetroMulVersionLabel = 'v' + RetroMulVersion;
  RetroMulUserAgent = 'RetroMul/' + RetroMulVersion + ' ' + RAUserAgentClause;

implementation

end.
