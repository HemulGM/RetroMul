program RetromulTerm;

{$APPTYPE CONSOLE}

{$R *.res}

uses
  Core.Input.Touch in '..\..\source\runtime\Core.Input.Touch.pas',
  SWF.Reader in '..\..\source\media\swf\SWF.Reader.pas',
  SWF.Geometry in '..\..\source\media\swf\SWF.Geometry.pas',
  SWF.Bitmap in '..\..\source\media\swf\SWF.Bitmap.pas',
  SWF.Sound in '..\..\source\media\swf\SWF.Sound.pas',
  Audio.MP3.Metadata in '..\..\source\media\audio\codecs\mp3\Audio.MP3.Metadata.pas',
  Audio.MP3.Source in '..\..\source\media\audio\codecs\mp3\Audio.MP3.Source.pas',
  Audio.Format.AMR in '..\..\source\media\audio\Audio.Format.AMR.pas',
  Audio.AMR.FixedPoint in '..\..\source\media\audio\common\Audio.AMR.FixedPoint.pas',
  Audio.AMR.NB in '..\..\source\media\audio\codecs\amr-nb\Audio.AMR.NB.pas',
  Audio.AMR.WB in '..\..\source\media\audio\codecs\amr-wb\Audio.AMR.WB.pas',
  Audio.AMR.Storage in '..\..\source\media\audio\formats\amr\Audio.AMR.Storage.pas',
  SWF.Movie in '..\..\source\media\swf\SWF.Movie.pas',
  AVM1.Names in '..\..\source\vm\avm1\AVM1.Names.pas',
  AVM1.Numeric in '..\..\source\vm\avm1\AVM1.Numeric.pas',
  AVM1.Coercion in '..\..\source\vm\avm1\AVM1.Coercion.pas',
  AVM1.Runtime in '..\..\source\vm\avm1\AVM1.Runtime.pas',
  AVM2.ABC in '..\..\source\vm\avm2\AVM2.ABC.pas',
  AVM2.Runtime in '..\..\source\vm\avm2\AVM2.Runtime.pas',
  AVM1.Arrays in '..\..\source\vm\avm1\AVM1.Arrays.pas',
  AVM1.Strings in '..\..\source\vm\avm1\AVM1.Strings.pas',
  AVM1.Dates in '..\..\source\vm\avm1\AVM1.Dates.pas',
  AVM1.Colors in '..\..\source\vm\avm1\AVM1.Colors.pas',
  AVM1.Geometry in '..\..\source\vm\avm1\AVM1.Geometry.pas',
  AVM1.Transforms in '..\..\source\vm\avm1\AVM1.Transforms.pas',
  AVM1.Broadcaster in '..\..\source\vm\avm1\AVM1.Broadcaster.pas',
  AVM1.BitmapOps in '..\..\source\vm\avm1\AVM1.BitmapOps.pas',
  AVM1.BitmapData in '..\..\source\vm\avm1\AVM1.BitmapData.pas',
  AVM1.TextFormat in '..\..\source\vm\avm1\AVM1.TextFormat.pas',
  AVM1.Trigonometry in '..\..\source\vm\avm1\AVM1.Trigonometry.pas',
  Flash.Player in '..\..\source\cores\flash\Flash.Player.pas',
  Flash.Text in '..\..\source\cores\flash\Flash.Text.pas',
  Flash.Audio in '..\..\source\cores\flash\Flash.Audio.pas',
  Core.Platforms.Flash.Adapter in '..\..\source\platforms\flash\Core.Platforms.Flash.Adapter.pas',
  RM.Platforms.Flash in '..\..\source\platforms\flash\RM.Platforms.Flash.pas',

  Audio.Types, Core.Platforms.Bluetooth in '..\..\dependencies\Bluetooth\Core.Platforms.Bluetooth.pas',
  Core.Platforms.Bluetooth.Windows.IO in '..\..\dependencies\Bluetooth\Core.Platforms.Bluetooth.Windows.IO.pas',
  Core.Platforms.Bluetooth.Windows in '..\..\dependencies\Bluetooth\Core.Platforms.Bluetooth.Windows.pas',
  Core.Bluetooth.Service in '..\..\dependencies\Bluetooth\Core.Bluetooth.Service.pas',
  J2ME.Bluetooth.Transport in '..\..\source\cores\j2me\J2ME.Bluetooth.Transport.pas',
  Core.Messaging in '..\..\source\runtime\Core.Messaging.pas',
  Core.Messaging.Types in '..\..\source\runtime\Core.Messaging.Types.pas',
  Core.Messaging.Virtual in '..\..\source\runtime\Core.Messaging.Virtual.pas',
  J2ME.Messaging in '..\..\source\cores\j2me\J2ME.Messaging.pas',
  J2ME.DateField in '..\..\source\cores\j2me\J2ME.DateField.pas',
  Java.Calendars in '..\..\source\vm\java\Java.Calendars.pas',
  Java.Dates in '..\..\source\vm\java\Java.Dates.pas',
  Java.TimeZones in '..\..\source\vm\java\Java.TimeZones.pas',
  Java.Booleans in '..\..\source\vm\java\Java.Booleans.pas',
  Java.Math in '..\..\source\vm\java\Java.Math.pas',
  Java.Characters in '..\..\source\vm\java\Java.Characters.pas',
  Java.Unicode in '..\..\source\vm\java\Java.Unicode.pas',
  Java.Writers in '..\..\source\vm\java\Java.Writers.pas',
  J2ME.Device in '..\..\source\cores\j2me\J2ME.Device.pas',
  J2ME.Input in '..\..\source\cores\j2me\J2ME.Input.pas',
  J2ME.Screen in '..\..\source\cores\j2me\J2ME.Screen.pas',
  J2ME.Display in '..\..\source\cores\j2me\J2ME.Display.pas',
  J2ME.Nokia.OTA in '..\..\source\cores\j2me\J2ME.Nokia.OTA.pas',
  J2ME.Nokia.Sound in '..\..\source\cores\j2me\J2ME.Nokia.Sound.pas',
  J2ME.Nokia.UI in '..\..\source\cores\j2me\J2ME.Nokia.UI.pas',
  J2ME.Vodafone.Device in '..\..\source\cores\j2me\J2ME.Vodafone.Device.pas',
  J2ME.Vodafone.Micro3D in '..\..\source\cores\j2me\J2ME.Vodafone.Micro3D.pas',
  Java.Environment in '..\..\source\vm\java\Java.Environment.pas',
  Java.Builders in '..\..\source\vm\java\Java.Builders.pas',
  Java.Reflection in '..\..\source\vm\java\Java.Reflection.pas',
  J2ME.Bluetooth in '..\..\source\cores\j2me\J2ME.Bluetooth.pas',
  J2ME.Bluetooth.Data in '..\..\source\cores\j2me\J2ME.Bluetooth.Data.pas',
  Core.Bluetooth.SDP in '..\..\dependencies\Bluetooth\Core.Bluetooth.SDP.pas',
  Core.Bluetooth.Channel in '..\..\dependencies\Bluetooth\Core.Bluetooth.Channel.pas',
  Core.Bluetooth in '..\..\dependencies\Bluetooth\Core.Bluetooth.pas',
  Core.Bluetooth.Types in '..\..\dependencies\Bluetooth\Core.Bluetooth.Types.pas',
  Core.Emulation.Bluetooth in '..\..\source\runtime\Core.Emulation.Bluetooth.pas',
  J2ME.Network.HTTP in '..\..\source\cores\j2me\J2ME.Network.HTTP.pas',
  J2ME.Network.Datagram in '..\..\source\cores\j2me\J2ME.Network.Datagram.pas',
  J2ME.Network.TCP in '..\..\source\cores\j2me\J2ME.Network.TCP.pas',
  J2ME.Network in '..\..\source\cores\j2me\J2ME.Network.pas',
  J2ME.FileSystem.Store in '..\..\source\cores\j2me\J2ME.FileSystem.Store.pas',
  J2ME.FileSystem in '..\..\source\cores\j2me\J2ME.FileSystem.pas',
  J2ME.Form.Layout in '..\..\source\cores\j2me\J2ME.Form.Layout.pas',
  J2ME.Forms in '..\..\source\cores\j2me\J2ME.Forms.pas',
  J2ME.Item.Layout in '..\..\source\cores\j2me\J2ME.Item.Layout.pas',
  J2ME.Text in '..\..\source\cores\j2me\J2ME.Text.pas',
  J2ME.UI.Data in '..\..\source\cores\j2me\J2ME.UI.Data.pas',
  J2ME.Alert.Layout in '..\..\source\cores\j2me\J2ME.Alert.Layout.pas',
  J2ME.Items in '..\..\source\cores\j2me\J2ME.Items.pas',
  Java.Diagnostics in '..\..\source\vm\java\Java.Diagnostics.pas',
  Java.Readers in '..\..\source\vm\java\Java.Readers.pas',
  Java.Hashtable in '..\..\source\vm\java\Java.Hashtable.pas',
  Java.Numbers in '..\..\source\vm\java\Java.Numbers.pas',
  Java.Collections in '..\..\source\vm\java\Java.Collections.pas',
  Java.Timers in '..\..\source\vm\java\Java.Timers.pas',
  Media.Raster.Shapes in '..\..\source\media\image\Media.Raster.Shapes.pas',
  J2ME.LCDUI in '..\..\source\cores\j2me\J2ME.LCDUI.pas',
  J2ME.RMS in '..\..\source\cores\j2me\J2ME.RMS.pas',
  J2ME.RMS.Store in '..\..\source\cores\j2me\J2ME.RMS.Store.pas',
  J2ME.ToneSequence in '..\..\source\cores\j2me\J2ME.ToneSequence.pas',
  J2ME.IMelody in '..\..\source\cores\j2me\J2ME.IMelody.pas',
  J2ME.Media in '..\..\source\cores\j2me\J2ME.Media.pas',
  J2ME.Media.Video in '..\..\source\cores\j2me\J2ME.Media.Video.pas',
  Video.H263.Picture in '..\..\source\media\video\avc\Video.H263.Picture.pas',
  Video.H263.Tables in '..\..\source\media\video\avc\Video.H263.Tables.pas',
  Video.H263.Decoder in '..\..\source\media\video\avc\Video.H263.Decoder.pas',
  J2ME.Audio.State in '..\..\source\cores\j2me\J2ME.Audio.State.pas',
  J2ME.Effects in '..\..\source\cores\j2me\J2ME.Effects.pas',
  J2ME.Siemens.Game in '..\..\source\cores\j2me\J2ME.Siemens.Game.pas',
  J2ME.Sensor in '..\..\source\cores\j2me\J2ME.Sensor.pas',
  J2ME.Siemens.Graphics in '..\..\source\cores\j2me\J2ME.Siemens.Graphics.pas',
  J2ME.Resources in '..\..\source\cores\j2me\J2ME.Resources.pas',
  Core.Platforms.J2ME.Playback in '..\..\source\platforms\j2me\Core.Platforms.J2ME.Playback.pas',
  Audio.Decoder in '..\..\source\media\audio\Audio.Decoder.pas',
  Audio.Codec.GSM in '..\..\source\media\audio\formats\wav\Audio.Codec.GSM.pas',
  Audio.Format.WAV in '..\..\source\media\audio\formats\wav\Audio.Format.WAV.pas',
  Audio.Format.MIDI in '..\..\source\media\audio\formats\midi\Audio.Format.MIDI.pas',
  Audio.Binary in '..\..\source\media\audio\common\Audio.Binary.pas',
  Audio.Synthesis.SoundFont.Catalog in '..\..\source\media\audio\synthesis\soundfont\Audio.Synthesis.SoundFont.Catalog.pas',
  Audio.Synthesis.SoundFont in '..\..\source\media\audio\synthesis\soundfont\Audio.Synthesis.SoundFont.pas',
  Java.Charsets in '..\..\source\vm\java\Java.Charsets.pas',
  Java.Strings in '..\..\source\vm\java\Java.Strings.pas',
  J2ME.Game.Layers in '..\..\source\cores\j2me\J2ME.Game.Layers.pas',
  J2ME.GameCanvas in '..\..\source\cores\j2me\J2ME.GameCanvas.pas',
  J2ME.Font in '..\..\source\cores\j2me\J2ME.Font.pas',
  Media.Font.Hershey in '..\..\source\media\image\Media.Font.Hershey.pas',
  Media.Font.Bitmap in '..\..\source\media\image\Media.Font.Bitmap.pas',
  J2ME.Image in '..\..\source\cores\j2me\J2ME.Image.pas',
  Media.Image.PNG in '..\..\source\media\image\Media.Image.PNG.pas',
  Media.Image.PixelBuffer in '..\..\source\media\image\Media.Image.PixelBuffer.pas',
  J2ME.Graphics in '..\..\source\cores\j2me\J2ME.Graphics.pas',
  Java.Classes in '..\..\source\vm\java\Java.Classes.pas',
  Java.IO in '..\..\source\vm\java\Java.IO.pas',
  Java.Random in '..\..\source\vm\java\Java.Random.pas',
  JVM.Linker in '..\..\source\vm\jvm\JVM.Linker.pas',
  JVM.Verifier in '..\..\source\vm\jvm\JVM.Verifier.pas',
  JVM.Threading in '..\..\source\vm\jvm\JVM.Threading.pas',
  JVM.Bytecode in '..\..\source\vm\jvm\JVM.Bytecode.pas',
  J2ME.Screen.Code in '..\..\source\cores\j2me\J2ME.Screen.Code.pas',
  Java.Bootstrap in '..\..\source\vm\java\Java.Bootstrap.pas',
  JVM.ClassFile in '..\..\source\vm\jvm\JVM.ClassFile.pas',
  JVM.Runtime in '..\..\source\vm\jvm\JVM.Runtime.pas',
  JVM.StateIO in '..\..\source\vm\jvm\JVM.StateIO.pas',
  JVM.Types in '..\..\source\vm\jvm\JVM.Types.pas',
  J2ME.Micro3D in '..\..\source\cores\j2me\J2ME.Micro3D.pas',
  J2ME.Micro3D.Texture in '..\..\source\cores\j2me\J2ME.Micro3D.Texture.pas',
  J2ME.Micro3D.Figure in '..\..\source\cores\j2me\J2ME.Micro3D.Figure.pas',
  J2ME.Micro3D.Action in '..\..\source\cores\j2me\J2ME.Micro3D.Action.pas',
  J2ME.Micro3D.Graphics in '..\..\source\cores\j2me\J2ME.Micro3D.Graphics.pas',
  J2ME.Runtime in '..\..\source\cores\j2me\J2ME.Runtime.pas',
  J2ME.Compatibility in '..\..\source\cores\j2me\J2ME.Compatibility.pas',
  J2ME.Suite in '..\..\source\cores\j2me\J2ME.Suite.pas',
  J2ME.Metadata in '..\..\source\cores\j2me\J2ME.Metadata.pas',
  Core.Platforms.J2ME.Adapter in '..\..\source\platforms\j2me\Core.Platforms.J2ME.Adapter.pas',
  RM.Platforms.J2ME in '..\..\source\platforms\j2me\RM.Platforms.J2ME.pas',
  S32.Protection in '..\..\source\cores\system32\S32.Protection.pas',
  S32.BusProtection in '..\..\source\cores\system32\S32.BusProtection.pas',
  S32.CD in '..\..\source\cores\system32\S32.CD.pas',
  S32.DriveBoard in '..\..\source\cores\system32\S32.DriveBoard.pas',
  S32.IRQ in '..\..\source\cores\system32\S32.IRQ.pas',
  HW.V60 in '..\..\source\hardware\cpu\HW.V60.pas',
  S32.Cartridge in '..\..\source\cores\system32\S32.Cartridge.pas',
  S32.Console in '..\..\source\cores\system32\S32.Console.pas',
  S32.RomSets in '..\..\source\cores\system32\S32.RomSets.pas',
  S32.Sound in '..\..\source\cores\system32\S32.Sound.pas',
  S32.Video in '..\..\source\cores\system32\S32.Video.pas',
  Core.Platforms.System32.Adapter in '..\..\source\platforms\system32\Core.Platforms.System32.Adapter.pas',
  RM.Platforms.System32.Gamepads in '..\..\source\platforms\system32\RM.Platforms.System32.Gamepads.pas',
  RM.Platforms.System32 in '..\..\source\platforms\system32\RM.Platforms.System32.pas',
  HW.SegaCrypto in '..\..\source\hardware\cpu\HW.SegaCrypto.pas',
  SegaArcade.RomSets in '..\..\source\cores\sega-arcade\SegaArcade.RomSets.pas',
  SegaArcade.Cartridge in '..\..\source\cores\sega-arcade\SegaArcade.Cartridge.pas',
  SegaArcade.Video in '..\..\source\cores\sega-arcade\SegaArcade.Video.pas',
  SegaArcade.Console in '..\..\source\cores\sega-arcade\SegaArcade.Console.pas',
  Core.Platforms.SegaArcade.Adapter in '..\..\source\platforms\sega-arcade\Core.Platforms.SegaArcade.Adapter.pas',
  RM.Platforms.SegaArcade.Gamepads in '..\..\source\platforms\sega-arcade\RM.Platforms.SegaArcade.Gamepads.pas',
  RM.Platforms.SegaArcade in '..\..\source\platforms\sega-arcade\RM.Platforms.SegaArcade.pas',
  S16.Crypto in '..\..\source\cores\system16\S16.Crypto.pas',
  HW.I8751 in '..\..\source\hardware\cpu\HW.I8751.pas',
  S16.I8751 in '..\..\source\cores\system16\S16.I8751.pas',
  S16.UPD7751 in '..\..\source\cores\system16\S16.UPD7751.pas',
  S16.Cartridge in '..\..\source\cores\system16\S16.Cartridge.pas',
  S16.Console in '..\..\source\cores\system16\S16.Console.pas',
  S16.RomSets in '..\..\source\cores\system16\S16.RomSets.pas',
  S16.Sound in '..\..\source\cores\system16\S16.Sound.pas',
  S16.Video in '..\..\source\cores\system16\S16.Video.pas',
  Core.Platforms.System16.Adapter in '..\..\source\platforms\system16\Core.Platforms.System16.Adapter.pas',
  S18.Cartridge in '..\..\source\cores\system18\S18.Cartridge.pas',
  S18.RomSets in '..\..\source\cores\system18\S18.RomSets.pas',
  S18.Video in '..\..\source\cores\system18\S18.Video.pas',
  S18.Console in '..\..\source\cores\system18\S18.Console.pas',
  Core.Platforms.System18.Adapter in '..\..\source\platforms\system18\Core.Platforms.System18.Adapter.pas',
  RM.Platforms.System16.Gamepads in '..\..\source\platforms\system16\RM.Platforms.System16.Gamepads.pas',
  RM.Platforms.System18 in '..\..\source\platforms\system18\RM.Platforms.System18.pas',
  RM.Platforms.System16 in '..\..\source\platforms\system16\RM.Platforms.System16.pas',
  A7800.Cartridge in '..\..\source\cores\at7800\A7800.Cartridge.pas',
  A7800.Console in '..\..\source\cores\at7800\A7800.Console.pas',
  A7800.Emulation in '..\..\source\cores\at7800\A7800.Emulation.pas',
  A7800.MARIA in '..\..\source\cores\at7800\A7800.MARIA.pas',
  Core.Platforms.Atari7800.Adapter in '..\..\source\platforms\at7800\Core.Platforms.Atari7800.Adapter.pas',
  RM.Platforms.Atari7800.Gamepads in '..\..\source\platforms\at7800\RM.Platforms.Atari7800.Gamepads.pas',
  RM.Platforms.Atari7800 in '..\..\source\platforms\at7800\RM.Platforms.Atari7800.pas',
  RM.Platforms.Atari7800.Settings in '..\..\source\platforms\at7800\RM.Platforms.Atari7800.Settings.pas',
  Jaguar.CD in '..\..\source\cores\jaguar\Jaguar.CD.pas',
  Jaguar.Blitter in '..\..\source\cores\jaguar\Jaguar.Blitter.pas',
  Jaguar.Console in '..\..\source\cores\jaguar\Jaguar.Console.pas',
  Jaguar.Emulation in '..\..\source\cores\jaguar\Jaguar.Emulation.pas',
  Jaguar.Firmware in '..\..\source\cores\jaguar\Jaguar.Firmware.pas',
  Jaguar.Jerry in '..\..\source\cores\jaguar\Jaguar.Jerry.pas',
  Jaguar.RISC in '..\..\source\cores\jaguar\Jaguar.RISC.pas',
  Jaguar.Video in '..\..\source\cores\jaguar\Jaguar.Video.pas',
  Core.Platforms.Jaguar.Adapter in '..\..\source\platforms\jaguar\Core.Platforms.Jaguar.Adapter.pas',
  RM.Platforms.Jaguar.Gamepads in '..\..\source\platforms\jaguar\RM.Platforms.Jaguar.Gamepads.pas',
  RM.Platforms.Jaguar.Input in '..\..\source\platforms\jaguar\RM.Platforms.Jaguar.Input.pas',
  RM.Platforms.Jaguar in '..\..\source\platforms\jaguar\RM.Platforms.Jaguar.pas',
  RM.Platforms.Jaguar.Settings in '..\..\source\platforms\jaguar\RM.Platforms.Jaguar.Settings.pas',
  HW.V30MZ in '..\..\source\hardware\cpu\HW.V30MZ.pas',
  WS.Cartridge in '..\..\source\cores\ws\WS.Cartridge.pas',
  WS.Console in '..\..\source\cores\ws\WS.Console.pas',
  WS.EEPROM in '..\..\source\cores\ws\WS.EEPROM.pas',
  WS.Emulation in '..\..\source\cores\ws\WS.Emulation.pas',
  WS.Sound in '..\..\source\cores\ws\WS.Sound.pas',
  WS.Types in '..\..\source\cores\ws\WS.Types.pas',
  WS.Video in '..\..\source\cores\ws\WS.Video.pas',
  Core.Platforms.WS.Adapter in '..\..\source\platforms\ws\Core.Platforms.WS.Adapter.pas',
  RM.Platforms.WS.Gamepads in '..\..\source\platforms\ws\RM.Platforms.WS.Gamepads.pas',
  RM.Platforms.WS.Help in '..\..\source\platforms\ws\RM.Platforms.WS.Help.pas',
  RM.Platforms.WS in '..\..\source\platforms\ws\RM.Platforms.WS.pas',
  RM.Platforms.WS.Settings in '..\..\source\platforms\ws\RM.Platforms.WS.Settings.pas',
  HW.EEPROM93Cxx in '..\..\source\hardware\HW.EEPROM93Cxx.pas',
  HW.W65C02 in '..\..\source\hardware\cpu\HW.W65C02.pas',
  Lynx.Cartridge in '..\..\source\cores\lynx\Lynx.Cartridge.pas',
  Lynx.Console in '..\..\source\cores\lynx\Lynx.Console.pas',
  Lynx.Emulation in '..\..\source\cores\lynx\Lynx.Emulation.pas',
  Lynx.Firmware in '..\..\source\cores\lynx\Lynx.Firmware.pas',
  Lynx.Mikey in '..\..\source\cores\lynx\Lynx.Mikey.pas',
  Lynx.Suzy in '..\..\source\cores\lynx\Lynx.Suzy.pas',
  Lynx.Types in '..\..\source\cores\lynx\Lynx.Types.pas',
  Core.Platforms.Lynx.Adapter in '..\..\source\platforms\lynx\Core.Platforms.Lynx.Adapter.pas',
  RM.Platforms.Lynx in '..\..\source\platforms\lynx\RM.Platforms.Lynx.pas',
  RM.Platforms.Lynx.Settings in '..\..\source\platforms\lynx\RM.Platforms.Lynx.Settings.pas',
  RM.Platforms.Lynx.Gamepads in '..\..\source\platforms\lynx\RM.Platforms.Lynx.Gamepads.pas',
  NDS.BIOS in '..\..\source\cores\nds\NDS.BIOS.pas',
  NDS.RTC in '..\..\source\cores\nds\NDS.RTC.pas',
  NDS.Geometry in '..\..\source\cores\nds\NDS.Geometry.pas',
  RM.Platforms.NDS.Settings in '..\..\source\platforms\nds\RM.Platforms.NDS.Settings.pas',
  RM.Platforms.NDS in '..\..\source\platforms\nds\RM.Platforms.NDS.pas',
  RM.Platforms.NDS.Input in '..\..\source\platforms\nds\RM.Platforms.NDS.Input.pas',
  Core.Platforms.NDS.Adapter in '..\..\source\platforms\nds\Core.Platforms.NDS.Adapter.pas',
  Core.Platforms.NDS.Display in '..\..\source\platforms\nds\Core.Platforms.NDS.Display.pas',
  NDS.Video in '..\..\source\cores\nds\NDS.Video.pas',
  NDS.Sound in '..\..\source\cores\nds\NDS.Sound.pas',
  NDS.Console in '..\..\source\cores\nds\NDS.Console.pas',
  NDS.Cartridge in '..\..\source\cores\nds\NDS.Cartridge.pas',
  A8.Firmware in '..\..\source\cores\at8\A8.Firmware.pas',
  A8.Media in '..\..\source\cores\at8\A8.Media.pas',
  A8.Machine in '..\..\source\cores\at8\A8.Machine.pas',
  A8.POKEY in '..\..\source\cores\at8\A8.POKEY.pas',
  Core.Platforms.Atari8.Adapter in '..\..\source\platforms\at8\Core.Platforms.Atari8.Adapter.pas',
  RM.Platforms.Atari8 in '..\..\source\platforms\at8\RM.Platforms.Atari8.pas',
  A5200.ANTIC in '..\..\source\cores\at5200\A5200.ANTIC.pas',
  A5200.Arithmetic in '..\..\source\cores\at5200\A5200.Arithmetic.pas',
  A5200.ASAP.CPU in '..\..\source\cores\at5200\A5200.ASAP.CPU.pas',
  A5200.ASAP.Info in '..\..\source\cores\at5200\A5200.ASAP.Info.pas',
  A5200.ASAP in '..\..\source\cores\at5200\A5200.ASAP.pas',
  A5200.ASAP.Types in '..\..\source\cores\at5200\A5200.ASAP.Types.pas',
  A5200.Audio.MPT in '..\..\source\cores\at5200\A5200.Audio.MPT.pas',
  A5200.AudioMachine in '..\..\source\cores\at5200\A5200.AudioMachine.pas',
  A5200.Cartridge in '..\..\source\cores\at5200\A5200.Cartridge.pas',
  A5200.Console in '..\..\source\cores\at5200\A5200.Console.pas',
  A5200.Controller in '..\..\source\cores\at5200\A5200.Controller.pas',
  A5200.CPU in '..\..\source\cores\at5200\A5200.CPU.pas',
  A5200.Emulation in '..\..\source\cores\at5200\A5200.Emulation.pas',
  A5200.Firmware in '..\..\source\cores\at5200\A5200.Firmware.pas',
  A5200.GTIA in '..\..\source\cores\at5200\A5200.GTIA.pas',
  A5200.POKEY.Engine in '..\..\source\cores\at5200\A5200.POKEY.Engine.pas',
  A5200.POKEY in '..\..\source\cores\at5200\A5200.POKEY.pas',
  A5200.POKEY.Types in '..\..\source\cores\at5200\A5200.POKEY.Types.pas',
  A5200.Types in '..\..\source\cores\at5200\A5200.Types.pas',
  Core.Platforms.Atari5200.Adapter in '..\..\source\platforms\at5200\Core.Platforms.Atari5200.Adapter.pas',
  RM.Platforms.Atari5200.Gamepads in '..\..\source\platforms\at5200\RM.Platforms.Atari5200.Gamepads.pas',
  RM.Platforms.Atari5200.Input in '..\..\source\platforms\at5200\RM.Platforms.Atari5200.Input.pas',
  RM.Platforms.Atari5200 in '..\..\source\platforms\at5200\RM.Platforms.Atari5200.pas',
  RM.Platforms.Atari5200.Settings in '..\..\source\platforms\at5200\RM.Platforms.Atari5200.Settings.pas',
  A2600.Types in '..\..\source\cores\at2600\A2600.Types.pas',
  A2600.CPU in '..\..\source\cores\at2600\A2600.CPU.pas',
  A2600.Cartridge in '..\..\source\cores\at2600\A2600.Cartridge.pas',
  A2600.DPC in '..\..\source\cores\at2600\A2600.DPC.pas',
  A2600.Supercharger in '..\..\source\cores\at2600\A2600.Supercharger.pas',
  A2600.Controller in '..\..\source\cores\at2600\A2600.Controller.pas',
  A2600.Paddle in '..\..\source\cores\at2600\A2600.Paddle.pas',
  A2600.RIOT in '..\..\source\cores\at2600\A2600.RIOT.pas',
  A2600.Palette in '..\..\source\cores\at2600\A2600.Palette.pas',
  A2600.TIA in '..\..\source\cores\at2600\A2600.TIA.pas',
  A2600.State in '..\..\source\cores\at2600\A2600.State.pas',
  RM.Platforms.Atari2600.Settings in '..\..\source\platforms\at2600\RM.Platforms.Atari2600.Settings.pas',
  A2600.Console in '..\..\source\cores\at2600\A2600.Console.pas',
  A2600.Emulation in '..\..\source\cores\at2600\A2600.Emulation.pas',
  Core.Platforms.Atari2600.Adapter in '..\..\source\platforms\at2600\Core.Platforms.Atari2600.Adapter.pas',
  RM.Platforms.Atari2600 in '..\..\source\platforms\at2600\RM.Platforms.Atari2600.pas',
  RM.Platforms.Atari2600.Gamepads in '..\..\source\platforms\at2600\RM.Platforms.Atari2600.Gamepads.pas',
  CV.Audio in '..\..\source\cores\colecovision\CV.Audio.pas',
  CV.Controller in '..\..\source\cores\colecovision\CV.Controller.pas',
  CV.F18A.GPU in '..\..\source\cores\colecovision\CV.F18A.GPU.pas',
  CV.F18A in '..\..\source\cores\colecovision\CV.F18A.pas',
  CV.SSTFlash in '..\..\source\cores\colecovision\CV.SSTFlash.pas',
  CV.Cartridge in '..\..\source\cores\colecovision\CV.Cartridge.pas',
  CV.Console in '..\..\source\cores\colecovision\CV.Console.pas',
  CV.Emulation in '..\..\source\cores\colecovision\CV.Emulation.pas',
  CV.Firmware in '..\..\source\cores\colecovision\CV.Firmware.pas',
  Core.Platforms.ColecoVision.Adapter in '..\..\source\platforms\colecovision\Core.Platforms.ColecoVision.Adapter.pas',
  RM.Platforms.ColecoVision.Gamepads in '..\..\source\platforms\colecovision\RM.Platforms.ColecoVision.Gamepads.pas',
  RM.Platforms.ColecoVision.Input in '..\..\source\platforms\colecovision\RM.Platforms.ColecoVision.Input.pas',
  RM.Platforms.ColecoVision in '..\..\source\platforms\colecovision\RM.Platforms.ColecoVision.pas',
  RM.Platforms.ColecoVision.Settings in '..\..\source\platforms\colecovision\RM.Platforms.ColecoVision.Settings.pas',
  PS2.GS.PascalShaders in '..\..\source\gpu\shaders\PS2.GS.PascalShaders.pas',
  HW.CPU.CP1610 in '..\..\source\hardware\cpu\HW.CPU.CP1610.pas',
  HW.CPU.CP1600X.ALU in '..\..\source\hardware\cpu\HW.CPU.CP1600X.ALU.pas',
  INTV.ECS in '..\..\source\cores\intellivision\INTV.ECS.pas',
  INTV.Voice in '..\..\source\cores\intellivision\INTV.Voice.pas',
  INTV.LuigiImage in '..\..\source\cores\intellivision\INTV.LuigiImage.pas',
  INTV.Locutus in '..\..\source\cores\intellivision\INTV.Locutus.pas',
  INTV.JLP in '..\..\source\cores\intellivision\INTV.JLP.pas',
  INTV.Cartridge in '..\..\source\cores\intellivision\INTV.Cartridge.pas',
  INTV.STIC in '..\..\source\cores\intellivision\INTV.STIC.pas',
  INTV.Console in '..\..\source\cores\intellivision\INTV.Console.pas',
  INTV.Firmware in '..\..\source\cores\intellivision\INTV.Firmware.pas',
  INTV.KeyboardComponent in '..\..\source\cores\intellivision\INTV.KeyboardComponent.pas',
  INTV.KeyboardPeripherals in '..\..\source\cores\intellivision\INTV.KeyboardPeripherals.pas',
  INTV.PlayCable in '..\..\source\cores\intellivision\INTV.PlayCable.pas',
  INTV.Emulation in '..\..\source\cores\intellivision\INTV.Emulation.pas',
  Core.Platforms.Intellivision.Adapter in '..\..\source\platforms\intellivision\Core.Platforms.Intellivision.Adapter.pas',
  RM.Platforms.Intellivision in '..\..\source\platforms\intellivision\RM.Platforms.Intellivision.pas',
  BK.CPU in '..\..\source\cores\bk\BK.CPU.pas',
  BK.Media in '..\..\source\cores\bk\BK.Media.pas',
  BK.Floppy in '..\..\source\cores\bk\BK.Floppy.pas',
  BK.Machine in '..\..\source\cores\bk\BK.Machine.pas',
  Core.Platforms.BK.Adapter in '..\..\source\platforms\bk\Core.Platforms.BK.Adapter.pas',
  RM.Platforms.BK in '..\..\source\platforms\bk\RM.Platforms.BK.pas',
  RetroMul.Platforms in '..\retromul\RetroMul.Platforms.pas',
  HW.Sound.Y8950 in '..\..\source\hardware\audio\HW.Sound.Y8950.pas',

  HW.ARM in '..\..\source\hardware\cpu\HW.ARM.pas',
  Audio.ATRAC3.Decoder in '..\..\source\media\audio\codecs\atrac3\Audio.ATRAC3.Decoder.pas',
  Audio.ATRAC3 in '..\..\source\media\audio\codecs\atrac3\Audio.ATRAC3.pas',
  Core.Bitstream in '..\..\source\media\Core.Bitstream.pas',
  Video.AVC.Bitstream in '..\..\source\media\video\avc\Video.AVC.Bitstream.pas',
  Video.AVC.H264.CABAC in '..\..\source\media\video\avc\Video.AVC.H264.CABAC.pas',
  Video.AVC.H264.DSP in '..\..\source\media\video\avc\Video.AVC.H264.DSP.pas',
  Video.AVC.H264 in '..\..\source\media\video\avc\Video.AVC.H264.pas',
  Video.AVC.H264.Syntax in '..\..\source\media\video\avc\Video.AVC.H264.Syntax.pas',
  Video.AVC.H264.Tables in '..\..\source\media\video\avc\Video.AVC.H264.Tables.pas',
  Video.AVC.Types in '..\..\source\media\video\avc\Video.AVC.Types.pas',
  Video.AVC.MP4 in '..\..\source\media\video\avc\Video.AVC.MP4.pas',
  Audio.AAC.ER in '..\..\source\media\audio\codecs\aac\Audio.AAC.ER.pas',
  Audio.AAC.LD in '..\..\source\media\audio\codecs\aac\Audio.AAC.LD.pas',
  Audio.AAC in '..\..\source\media\audio\codecs\aac\Audio.AAC.pas',
  Audio.AAC.PS in '..\..\source\media\audio\codecs\aac\Audio.AAC.PS.pas',
  Audio.AAC.SBR in '..\..\source\media\audio\codecs\aac\Audio.AAC.SBR.pas',
  Audio.AAC.SSR in '..\..\source\media\audio\codecs\aac\Audio.AAC.SSR.pas',
  Audio.AAC.Tables in '..\..\source\media\audio\codecs\aac\Audio.AAC.Tables.pas',
  Audio.AAC.USAC.LPC in '..\..\source\media\audio\codecs\aac\Audio.AAC.USAC.LPC.pas',
  Audio.AAC.USAC.LPD in '..\..\source\media\audio\codecs\aac\Audio.AAC.USAC.LPD.pas',
  Audio.AAC.USAC in '..\..\source\media\audio\codecs\aac\Audio.AAC.USAC.pas',
  Audio.Bitstream in '..\..\source\media\audio\common\Audio.Bitstream.pas',
  Audio.Transform in '..\..\source\media\audio\processing\Audio.Transform.pas',
  Media.Types in '..\..\source\media\common\Media.Types.pas',
  Audio.ATRAC3Plus in '..\..\source\media\audio\codecs\atrac3plus\Audio.ATRAC3Plus.pas',
  Audio.ATRAC3Plus.Decoder in '..\..\source\media\audio\codecs\atrac3plus\Audio.ATRAC3Plus.Decoder.pas',
  Audio.ATRAC3Plus.Primitives in '..\..\source\media\audio\codecs\atrac3plus\Audio.ATRAC3Plus.Primitives.pas',
  Audio.ATRAC3Plus.Tables in '..\..\source\media\audio\codecs\atrac3plus\Audio.ATRAC3Plus.Tables.pas',
  System.SysUtils,
  System.Classes, System.UITypes,
  Winapi.Windows,
  FMX.Graphics,
  Core.Emulation,
  Core.EmulatorFactory, Core.PlatformServices,
  Core.Storage,
  Core.RomMetadata in '..\..\source\runtime\Core.RomMetadata.pas',
  Core.Platforms in '..\..\source\runtime\Core.Platforms.pas',
  Retromul.Terminal in 'Retromul.Terminal.pas';

var
  Running: Boolean;
  FEmulation: IEmulationCore;
  FUserPaused: Boolean;
  FKeysDown: array[0..255] of Boolean;
  FEmulationFaulted: Boolean;
  FRomDisplayName: string;

procedure SetStatus(const Text: string);
begin
  TRetromulTerminal.SetTitle('RetromulTerm - ' + Text);
end;

procedure StopOnError;
begin
  FEmulationFaulted := True;
  if FEmulation <> nil then
    FEmulation.Pause;
  SetStatus('Stopped after error - ' + FRomDisplayName);
end;

procedure LoadRom(const FileName: string; const DisplayName: string);
begin
  // Construct first: an invalid ROM leaves the current worker running.
  var NewEmulation: IEmulationCore;
  var Storage := TStorage.Default;
  var Stream := Storage.OpenRead(FileName);
  try NewEmulation := CreateEmulationCore(Stream, Storage, FileName);
  finally Stream.Free; end;
  try
    if FEmulation <> nil then
      FEmulation.Stop;
  except
    NewEmulation := nil;
    raise;
  end;
  FEmulation := nil;
  FEmulation := NewEmulation;
  FUserPaused := False;
  FillChar(FKeysDown, SizeOf(FKeysDown), 0);
  FRomDisplayName := DisplayName;
  if FRomDisplayName = '' then
    FRomDisplayName := ExtractFileName(FileName);
  try
    TRetromulTerminal.Clear;
    FEmulationFaulted := False;
    FEmulation.Start;
    SetStatus(FEmulation.Name + ' - ' + FRomDisplayName);
  except
    StopOnError;
    raise;
  end;
end;

procedure UpdateFrame;
begin
  if FEmulation = nil then
    Exit;
  var Frame: TEmulatorFrame;
  var NewFrame := FEmulation.TryGetFrame(Frame);
  var ErrorText := FEmulation.TakeError;
  if (ErrorText <> '') and not FEmulationFaulted then
  begin
    StopOnError;
    raise Exception.Create(ErrorText);
  end;
  if not FEmulationFaulted and NewFrame then
  begin
    SetStatus(Format('%s - %.1f FPS', [FEmulation.Name, Frame.FramesPerSecond]));
  end;
  if not NewFrame then
    Exit;

  TRetromulTerminal.DrawFrame(Frame, TTerminalRenderMode.trmAscii, TRetromulTerminal.Width, TRetromulTerminal.Height - 2);
end;

begin
  TRetromulTerminal.Initialize;
  try
    TRetromulTerminal.SetTitle('RetroMul');
    TRetromulTerminal.Clear;
    var RomName := ParamStr(1);

    if RomName.IsEmpty then
    begin
      Writeln('Set file name as param 1');
      Exit;
    end;
    LoadRom(RomName, '');

    Running := True;
    while Running do
    begin
      try
        UpdateFrame;
      except
        StopOnError;
        raise;
      end;

      var InputPolicy := TerminalInputPolicy(FEmulation);
      if InputPolicy.AllKeys then
      begin
        for var Code := 1 to 255 do
        begin
          var Down := TRetromulTerminal.IsKeyDown(Code);
          if Down <> FKeysDown[Code] then FEmulation.SetKeyState(Code, Down);
          FKeysDown[Code] := Down;
        end;
      end
      else
      begin
        FEmulation.SetKeyState(VK_LEFT, TRetromulTerminal.IsKeyDown(VK_LEFT));
        FEmulation.SetKeyState(VK_RIGHT, TRetromulTerminal.IsKeyDown(VK_RIGHT));
        FEmulation.SetKeyState(VK_UP, TRetromulTerminal.IsKeyDown(VK_UP));
        FEmulation.SetKeyState(VK_DOWN, TRetromulTerminal.IsKeyDown(VK_DOWN));
        FEmulation.SetKeyState(vkZ, TRetromulTerminal.IsKeyDown(vkZ));
        FEmulation.SetKeyState(vkX, TRetromulTerminal.IsKeyDown(vkX));
        FEmulation.SetKeyState(VK_RETURN, TRetromulTerminal.IsKeyDown(VK_RETURN));
        FEmulation.SetKeyState(VK_SPACE, TRetromulTerminal.IsKeyDown(VK_SPACE));
      end;

      if TRetromulTerminal.IsKeyDown(InputPolicy.ExitKey) then
        Running := False;

      Sleep(16);
    end;
  finally
    TRetromulTerminal.Finalize;
  end;
end.
