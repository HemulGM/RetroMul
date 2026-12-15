unit Core.Platforms.PS1.Video;

interface

uses
  System.IniFiles, Core.Emulation.Config;

const
  PS1RendererVulkan = 'vulkan';
  PS1RendererCPU = 'cpu';

type
  // Both boards default to Vulkan, including profiles predating this option.
  TPS1VideoConfig = class(TEmulatorConfigBase)
  private
    FSoftwareRenderer: Boolean;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    property SoftwareRenderer: Boolean read FSoftwareRenderer write FSoftwareRenderer;
  end;

implementation

uses
  System.SysUtils;

procedure TPS1VideoConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  FSoftwareRenderer := SameText(Ini.ReadString('Video', 'Renderer', PS1RendererVulkan).Trim, PS1RendererCPU);
end;

procedure TPS1VideoConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  if FSoftwareRenderer then
    Ini.WriteString('Video', 'Renderer', PS1RendererCPU)
  else
    Ini.WriteString('Video', 'Renderer', PS1RendererVulkan);
end;

end.
