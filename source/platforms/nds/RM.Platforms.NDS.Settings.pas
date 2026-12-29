unit RM.Platforms.NDS.Settings;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  RM.Settings.Platform, RM.Settings.Builder;

type
  TNDSSettings = class(TSettingsPlatform)
    procedure Video(Context: TSettingsPageBuilder); override;
  end;

implementation

uses
  HW.JIT;

procedure TNDSSettings.Video(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupNDSSystem', 'Nintendo DS system');
  if JitSupported then
    Context.AddChoice('RowNDSExecution', 'CPU execution',
      'Compile frequently executed ARM9 and ARM7 code. Unsupported instructions run in the interpreter. Reopen the game to apply.',
      'Emulation', 'Execution', SettingChoices(['Interpreter', 'Recompiler (JIT, experimental)'],
      ['interpreter', 'jit']), 'interpreter', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowNDSLanguage', 'System language', 'Language in the emulated firmware. Applies on a fresh boot.',
    'System', 'Language', SettingChoices(['Japanese', 'English', 'French', 'German', 'Italian', 'Spanish'],
    ['0', '1', '2', '3', '4', '5']), '1', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddText('RowNDSNickname', 'Nickname', 'Up to ten characters in the emulated firmware. Applies on a fresh boot.',
    'System', 'Nickname', '', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.Heading('GroupNDSDisplay', 'Nintendo DS screens');
  {$IFDEF VULKAN_PRESENT}
  Context.AddChoice('RowNDSRenderer', 'Renderer',
    'Vulkan LLE mixes scanlines at native resolution. Vulkan HLE also rasterizes supported 3D polygons on the GPU. Unsupported effects use software. Reopen the game to apply.',
    'Video', 'Renderer', SettingChoices(['CPU (software)', 'Vulkan LLE (experimental)', 'Vulkan HLE (experimental)'],
    ['cpu', 'vulkan', 'vulkan-hle']), 'cpu', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowNDSResolution', 'Internal resolution',
    'Render 3D at a multiple of 256x192 per screen in Vulkan HLE. Reopen the game to apply.', 'Video', 'Resolution',
    SettingChoices(['1x (native)', '2x', '3x', '4x', '6x', '8x'], ['1', '2', '3', '4', '6', '8']),
    '1', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowNDSTextureScale', 'Texture scaling',
    'Enlarge static 3D textures in Vulkan HLE above native resolution. Reopen the game to apply.', 'Video', 'TextureScale',
    SettingChoices(['Off', '2x', '3x', '4x', '5x', '6x'], ['0', '2', '3', '4', '5', '6']),
    '0', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowNDSTextureFilter', 'Texture filter',
    'xBRZ preserves edges, bicubic smooths painted details, and hybrid combines both. Reopen the game to apply.',
    'Video', 'TextureFilter', SettingChoices(['xBRZ (sharp edges)', 'Hybrid (xBRZ and bicubic)', 'Bicubic (smooth)'],
    ['xbrz', 'hybrid', 'bicubic']), 'xbrz', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  {$ENDIF}
  Context.AddChoice('RowNDSScreenLayout', 'Screen arrangement', 'Place the upper screen above or to the left of the touch screen.',
    'Video', 'ScreenLayout', SettingChoices(['Stacked', 'Side by side'], ['stacked', 'side-by-side']), 'stacked', True);
  var Gap := Context.AddSlider('RowNDSScreenGap', 'Screen gap', 'Space between the screens, scaled with the picture.',
    'Video', 'ScreenGap', 0, 0, 128, 1, True);
  Gap.UnitCaption := 'px';
  Context.Heading('GroupNDSCartridge', 'Nintendo DS cartridge');
  Context.AddChoice('RowNDSSaveSize', 'Save memory', 'Auto uses known cartridge hardware and defaults to 64 KiB for unlisted games. Existing save files retain their size. Restart emulation after changing this setting.',
    'Cartridge', 'SaveSize', SettingChoices(['Auto', '512 bytes', '8 KiB', '64 KiB', '128 KiB', '256 KiB', '512 KiB', '1 MiB', '8 MiB'],
      ['0', '512', '8192', '65536', '131072', '262144', '524288', '1048576', '8388608']), '0', True);
end;

end.

