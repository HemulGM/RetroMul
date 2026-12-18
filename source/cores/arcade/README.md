# Arcade boards

Choose a separate ROM folder per system. Keep the MAME short name for each
archive. The library enumerates files in the chosen folder and applies names
and artwork from `gamelist.xml` when present. Filename-based catalogue titles
are the fallback. ZIP, 7z and RAR use RetroMul's archive readers.

| Hardware | Folder ID | Cabinet notes |
| --- | --- | --- |
| Nintendo VS. UniSystem | vsuni | Two controllers. Use the pointer and primary button for gun games. Two bootlegs use a 6502 with a separate Z80 and two PSGs. Raid on Bungeling Bay runs a second CPU with the 1A ROM. |
| Nintendo VS. DualSystem | vsdual | Two screens side by side. Ports 3 and 4 serve the second side. |
| SEGA SG-1000 Arcade | sg1000a | Champion Boxing, Champion Pro Wrestling and Doki Doki Penguin Land. |
| Mega Drive Arcade Bootlegs | mdarcade | Wiring and protection depend on the PCB. |
| Mega Play | megaplay | BIOS overlay, one installed game. |
| Mega-Tech | megatech | Game above the menu. One installed game. |
| Nintendo PlayChoice-10 | playch10 | Menu above the game. One installed game. Insert a coin and press Enter on the cabinet, then Start in the game. |
| SEGA System 1 / 2 | system1 / system2 | Two Z80s, two PSGs and a priority PROM. Some boards require a key or MCU dump. |
| SEGA ST-V | stv | One installed game. Select the BIOS region before starting. EEPROM is stored in the save directory. |

For a split set keep the matching parent beside the clone. Non-merged sets
can include all chips. The loader matches individual chip sizes and CRCs,
including chips in merged subdirectories. Opening a merged parent directly
selects its parent game. To choose another revision from the library, use a
separate archive named for that clone. No virtual rows are added for clones.

## Firmware

Arcade.Firmware always links Arcade.Firmware.res and reads the embedded
BIOS files through Core.EmbeddedFirmware. After changing firmware files,
run `brcc32 Arcade.Firmware.rc` in this directory to rebuild the resource.
The PlayChoice-10 game archive supplies its instruction ROM and security
chip. VS. palettes come from the game set.

| Archive | Program ROM CRC32 |
| --- | --- |
| megaplay | AA8DC2D8 |
| megatech | F71E9526 |
| playch10 | D52FA07A |
| stvbios | F688AE60 (Japan), D1BE2ADF (USA), F7722DA3 (Europe) |

The cartridge region check is active. For example, Puyo Puyo Sun requires
the Japan setting. A US or European BIOS rejects the Japanese cartridge.

ST-V also accepts a raw 512 KiB MAME BIOS dump matching the selected region
via the BIOS file setting. Firmware selection affects save-state identity.

## Cartridge and cabinet variants

* The Italian Hogan's Alley board runs two linked NES sides with one visible
  screen. Insert credit and shoot the player silhouette to start.
* The combined Sunset Riders and Super Street Fighter II board changes games
  during attract mode. Insert a coin while the desired game is showing.
  The program latch and shared registers are included in new save states.
  Start a fresh session with this set or the Italian Hogan's Alley set when
  upgrading from a build predating the additional hardware.
* The MAME Great Soccer cartridge (mt_gsocr, CRC32 9CF53703) contains four
  identical 32 KiB banks. It cannot provide the missing code. A separate
  local mt_gsocr.zip can contain the original epr-12368-05.ic2 menu chip
  and a complete 128 KiB World Soccer program (CRC32 72112B75). This is
  a compatible SMS program with the same first bank and a valid internal
  checksum. Its provenance as an exact arcade redump is unconfirmed.
  Only data supplied in the selected archive is considered for this
  alternative. The loader leaves the original set untouched.
  On Mega-Tech SMS games the two action buttons are B and C (X and C).

## Default controls

- Direction keys and Z, X, C control player one. Return starts a game.
- 5 and 6 supply coin inputs. F9 uses the frontend coin action. F2 is Service.
- A, S, D map to X, Y, Z. For PlayChoice-10 these are Channel select, Enter
  and Reset. Press S to accept the current channel. Mega-Tech also uses A
  and S for Select and Enter.
- On System 1 and 2, A drives Test. On ST-V, Mega-Tech and Mega Play, bind
  the second player's Mode input for Test. PlayChoice-10 uses DIP A bit 7.
- For Water Match the second stick uses Z, C, Y and B (left, right,
  up and down on the virtual pad). A turns the swimmer. Block Gal uses
  horizontal motion of the analog stick or Left and Right for the dial.
- DIP banks take -1 for the game default or an 8-bit value. Reopen after
  changing the settings. Meanings and switch polarity vary by set.
- Hold F7 to rewind in 12-frame steps. The RAM buffer holds at most 75 states
  or 48 MiB, whichever comes first. Hold F10 to accelerate. F8 takes a
  screenshot. F5 and F6 save and load a quick state.

## Limits

These drivers are experimental. A catalogue entry describes ROM layout,
not compatibility. Some bootlegs, protection devices, cabinet links,
special controls, printers, card dispensers, and additional cartridge slots
remain unsupported. The Super Derby satellites have no connected master.
The first satellite also lacks complete IC10 decoding. The undumped credit
controllers in Sonic 3, Twinkle Tale and the alternate Bare Knuckle III
use partial command protocols. Bank selection in bk3ssrmb is incomplete.
The third DIP bank of Mega Drive bootlegs is fixed at $FF. ST-V support
targets standard cartridge hardware. The common dual-screen output is one
composite frame. See MAME-NOTICE.txt for reference credits.
