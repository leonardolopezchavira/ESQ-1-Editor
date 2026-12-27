# ESQ-1 Editor

A Mac app for the Ensoniq ESQ-1 (and SQ-80) that recreates Unsoniq: a librarian and program editor (Basic mode), and a 9-part multitimbral mixer (Multi mode).

![The Panel page](docs/panel.jpg)

## Install

1. Download `ESQ-1-Editor-….dmg` from the [latest release](https://github.com/leonardolopezchavira/ESQ-1-Editor/releases/latest). It needs macOS 14 or later, on an Apple Silicon or Intel Mac.
2. Open it and drag **ESQ-1 Editor** onto the Applications folder.
3. Open the app once from Applications. It is not signed with an Apple Developer ID, so macOS stops it the first time: go to **System Settings > Privacy & Security** and click **Open Anyway**. Opening it also registers the Audio Unit plug-ins.
4. On the ESQ-1's MIDI page set **ENABLE = KEYS+CT+PC+SS+SX** (again after every power-up), then pick the MIDI ports on the app's **Setup** page.

## Build and run

The app needs only the Xcode Command Line Tools. With Xcode installed, the same script also builds the Audio Unit plug-ins into the app.

```bash
./build-app.sh
open "ESQ-1 Editor.app"
```

`build-app.sh` runs the self-test first, then builds `ESQ-1 Editor.app` in this folder (and `build-plugin.sh` for the plug-ins).

`UNIVERSAL=1 ./build-app.sh` builds for both Apple Silicon and Intel Macs, and `./make-dmg.sh 1.0` packages the app as `ESQ-1-Editor-1.0.dmg`.

### Installers from GitHub

Every push to `main` builds the app on GitHub (see **Actions**), and the disk image is kept as a download on that run. To publish a release, push a version tag:

```bash
git tag v1.0
git push origin v1.0
```

GitHub then builds `ESQ-1-Editor-1.0.dmg` and attaches it to a new release, with the text of `RELEASE_NOTES.md`. Update that file first. Publishing a release with a new tag on the GitHub website does the same.

This code runs only on Apple platforms, because it uses SwiftUI, CoreMIDI and Audio Units. A separate Windows version is planned; `windows` holds its first test programs.

## Startup

Like Unsoniq, the app waits for MIDI and the ESQ-1, then reads the Internal bank and backs it up to `~/Library/Application Support/ESQ-1 Editor/Backups`. With **CARTRIDGE DUMP** on, it also reads Cart A and Cart B one program at a time (keypad CART, BANK, soft key, then a current program request) and backs them up. Before Multi mode uploads its own sequence, it backs up the whole sequencer memory (**BACKUP SEQ**).

## Front panel

The **Panel** page (the first page, and the plug-in's first page) is a recreation of the ESQ-1's front:

- **Display:** 2 × 40 slanted sixteen-segment characters with the unlit segments faintly visible, and the ESQ-1's underline cursor. Ten grey soft keys sit above and below it, over the five fields of each row. The other pages have the same display and soft keys at their top.
- **Program select** shows the bank (INT 1, CRA 2 …) and its 10 names; a soft key plays that program. **Internal / Cart A / Cart B** and **1-4** pick the bank, the arrows step through programs.
- **VOICE:** OSC 1-3, DCA 1-3, Filter, DCA 4, LFO 1-3, ENV 1-4, Mono (MODES page) and Split open ESQ-1 style edit pages. A soft key selects a field, then the arrows or the DATA ENTRY slider change it. Sync, AM, Mono and RESTART VC/ENV/OSC/CYC show their state on LEDs; Sync, AM and RESTART toggle directly. Pressing a page button again goes back to program select.
- **Write:** WRITE PROGRAM, name with the arrows and LEFT/RIGHT, then *NEXT* and a soft key for the destination slot. **Compare** has an LED.
- **Multi** (in Multi mode) shows the 9-strip mixer: name, key range, transpose and level cells over M/S/X buttons and a fader. A muted Synth's **M** turns bone and its text dims. The display shows the setups of a bank (MLTA1 …; **A/B/C** and **1-4** pick the bank, a soft key loads a setup). Click a Synth's name to choose its program on the display, or its range, transpose or level cell to change it with the arrows. **Voice** goes back to the program pages; **Setup** opens the Setup page. Outside Multi mode, Multi offers to restart in Multi mode.
- **MOD** wheel sends CC 1 (into the mixer in Multi mode, on the ESQ-1's channel in Basic).

The look is dark polished metal, brushed from side to side, with the green display as the main light. A red bar marks what is selected, a green LED marks what is switched on, bone keys store or change a value, and the soft keys are grey as on the ESQ-1. **Voice** and **Multi** keep the ESQ-1's yellow and blue as stripes. The yellow signal lines and their arrows follow the ESQ-1's front. The panel is drawn in SwiftUI on a grid taken from the soft keys. The other pages share its colors, typefaces and controls from `Look.swift`; the typefaces and brushed metal are in `Resources`. **Graphs** keeps the earlier editor with envelope, filter and LFO graphs, and **Mixer** the earlier list view of Multi.

## Basic mode

- **Library:** BANKS (Internal, carts, your own library banks), TAGS (BASS, FX, KEYS, LEAD, PAD, PERC, WIND, stored in the spare program bits the way Unsoniq does), FOLDERS (folders of `.syx` files, read-only) and BACKUPS (program or sequence backups). Click a program to hear it, double-click to edit, arrow keys step through it. Right-click for copy, paste, tag, write and export. The Bank menu has new bank, `.syx` import/export, copy/paste whole bank and write a bank to Internal.
- **Program editor:** every parameter, on ESQ-1 style pages (ENV1-4, LFO1-3, OSC1-3, DCA1-3, DCA4, FILTER, MODES, SPLIT/LAYER). The envelope, filter and LFO pages have a graph; drag the handles. Edits play live on the ESQ-1 through its edit buffer. **COMPARE** toggles between the edit and the original. **WRITE** stores the program in Internal (with a backup first), a cartridge, or a library bank.

## Multi mode

- 9 Synths on channels 1-9. Synth 1 is the ESQ-1's own program; Synths 2-9 are the 8 tracks of a small silent sequence the app uploads once, with its tracks set to BOTH on channels 2-9. The ESQ-1 puts it in its last free slot; the app remembers the slot and reuses it. Choosing another program sends a Program Change to that track, after checking that the app's own sequence is the selected one.
- Mixer per Synth: level (CC 7), mute (M), exclusive solo (S), X (mod wheel, pedal and bend reach it), transpose, and key range. **SPLIT MAP** shows and drags the key ranges, and can take the last key you played on the ESQ-1.
- Notes on the mixer channel (default 1) go to every audible Synth in range, transposed. Channels 2-9 reach their Synth directly.
- 120 setups in banks A1-C4. Edits show `*C*`; **COMPARE** plays the stored setup; **WRITE** saves.
- Automation on any input: CC 7 level, CC 113 X, CC 114 solo, CC 115 mute, CC 116 transpose (63 = 0), CC 117/118 key range low/high, CC 119 setup switch, Program Change on channels 1-9 sets that Synth's program.
- Set MODE = MULTI on the ESQ-1's MIDI page. The app stops the ESQ-1's sequencer when Multi mode starts, because a playing ESQ-1 ignores uploads.

## Setup page extras

- **MIDI BRIDGE:** virtual ports "ESQ-1 Editor BRIDGE In/Out" for a DAW. The ESQ-1 keyboard goes out on Bridge Out; what the DAW sends back on Bridge In goes through the mixer.
- **Hi-Res Filter:** resonance 0-63 using the hidden sixth bit.
- **Hidden Waves:** offers waves 32-74; rename them.
- **Backup retention:** deletes old backups and always keeps the newest of each kind.
- **Workspace save/open:** library, backups, setups, edit buffer, settings and folders in one file.

## Audio Unit plug-ins

Open `ESQ-1 Editor.app` once after building so macOS registers the plug-ins. There are six AUv3 plug-ins (manufacturer "ESQ-1 Editor"):

- MIDI effects: **ESQ-1 Editor: Basic**, **ESQ-1 Editor: Multi**, **ESQ-1 Editor: Sat**. Put one in the MIDI FX slot of a track with Logic's External Instrument, whose MIDI Destination is the ESQ-1 and whose Input is the audio input the ESQ-1 returns on.
- Instruments for hosts without MIDI effects: **Basic Instr.**, **Multi Instr.**, **Sat Instr.** These send straight to the ESQ-1 port chosen in Setup and output silence; hear the ESQ-1 on an audio input (Logic's I/O plug-in or an audio track).

What they do:

- The plug-in window is the full app (library, editor, mixer, setup). The mode comes from the plug-in you insert.
- **Basic:** notes pass through. Parameters: Program (0-119) and Volume (CC 7). Program Change from the track also selects a program. One per project.
- **Multi:** the track's notes go through the 9-Synth mixer. Automation lanes: Synth 1-9 Volume, Mute, Transpose, Split Lo, Split Hi and eXpression, plus Multi Set and Solo. CC 7, CC 113-119 and Program Change on channels 1-9 from the track work as in the app. One per project.
- **Sat:** nine Synth buttons and BYPASS ROUTING. Its track plays the chosen Synths of the Multi plug-in in the same project, through the mixer or straight to their channels.
- The project keeps the whole state, including an unsaved edit and the current Multi setup. Host values sent before READY are ignored; tracks stay silent until READY.
- The app and the plug-ins share the library, backups, MIDI ports and backup retention (in `~/Library/Application Support/ESQ-1 Editor`). Only one of them drives the ESQ-1 at a time: the other shows PLUGIN ACTIVE or STANDALONE ACTIVE and continues a few seconds after the first one closes.

Tested with `auval` (all six pass) and a small AU host against the fake ESQ-1: Multi startup and SEQ 25 upload, automation, split and transpose routing, Program Change re-upload, Sat through Multi, Basic Instr. sending to the ESQ-1 port, project state, the plug-in window and the app/plug-in lock. Not yet tried inside Logic or MainStage. Sat finds Multi only when the host runs both in the same plug-in process; if it says NEEDS ESQ-1 EDITOR while Multi is loaded, the host keeps them apart.

## What Unsoniq does (findings)

Unsoniq 1.0.4 (`co.uk.animaion.unsoniq`) is a native Swift/SwiftUI arm64 app with an Audio Unit MIDI processor ("Unsoniq Basic" and "Unsoniq Multi") and a satellite extension. It is a full editor and librarian. Its Multi mode, according to the app's own text:

- reads the Internal bank (and optionally both cartridges);
- sets the ESQ-1 keyboard and MIDI MODE to MULTI;
- uses MIDI channels 1-9;
- uses **SEQ25 and SEQ30**, backing up their contents and then replacing them;
- uses the sequence handshake codes 04 (ACK), 05 (Reject), 07 (Alert) and 0D (No Free Sequence);
- drives the front panel through virtual keypad presses (softkeys, TRACKS-SELECT, MODES, and so on).

The binary is stripped. The Hopper demo could not run REA's Python bridge, and Ghidra and IDA are not installed, so no decompiled code was used. These findings come from the binary's strings plus the published Ensoniq spec. ESQ-1 Editor follows the same protocol but is an independent implementation.

## Protocol reference

From Ensoniq's *ESQ-1 MIDI Implementation Specifications (Software v2.0)*, Appendix 2:

- Header `F0 0F 02 0n` (n = base channel - 1), data nybble-ized **low nybble first**, ends with `F7`.
- Codes: 01 single program, 02 all programs, 03 all-seq alert, 04 accept, 05 reject, 06 all-seq dump, 07 one-seq alert, 08 one-seq dump, 09 / 0A program requests, 0B / 0C sequence requests, 0D no free sequence, 0E keypad.
- Keypad: button down code, then up code = down + 0x33 (for example SEQ = 0x29 / 0x5C).
- Song Select 20+ selects sequences (20 = SEQ 1).

Sequence data layout (Margus Kliimask, 2005): 9-byte header (length, bars, seq#-1, packet counter, time signature and loop, tempo), then 8 × 3-byte track headers (program 0-119; channel-1 | in-use bit4 | status bits 6-7; volume 0-63 <<1), then events ending in `F3` (Kliimask's notes say `F3 00`; a real ESQ-1 sends one `F3`). A bar is 96 ticks, so an empty 4/4 bar is `F5 60 F3`. The ESQ-1 ignores the sequence number in the header and uses its last free slot.

## Verified on a real ESQ-1 (2026-12-23, UM-ONE interface)

- Reading the current program and the Internal bank, the automatic backup, choosing programs from the panel, live edits through the edit buffer, and storing a program in Internal (only the chosen slot changed; restoring the backup gave back an identical bank).
- The ESQ-1 takes a Single Program Dump only while it shows a program bank page. It then opens WRITE PROGRAM / NEW NAME and ignores further dumps until *EXIT* (soft key 5) is pressed. The app reads each edit back and presses *EXIT* only when the edit arrived, because that soft key can select or store a program on other pages. If an edit is refused, the app shows INTERNAL on the ESQ-1 and tries once more, then asks you to press *EXIT*.
- Messages that arrive within about 0.2 s of the ESQ-1's last answer are lost, so the app waits 0.4 s. A live edit takes about 0.8 s.
- The ESQ-1 turns SysEx off at power-up: set ENABLE = KEYS+CT+PC+SS+SX each time.
- Multi mode: uploading the 8-track sequence, reusing it after a restart, and changing a Synth's program. Existing sequences keep their notes. On a listening test, tracks set to BOTH or MIDI played and tracks set to LOCAL or SEQ were silent. CC 7 sets each track's volume separately, and the ESQ-1 stores it (0-63) in the selected sequence. Splits and transpose through the app's mixer work from a MIDI controller input, and the mixer plays from the ESQ-1's own keyboard.
- An all-sequences backup can be sent back (alert, wait for accept, dump; the app has no button for it yet). It replaces the whole sequencer. All notes and used tracks came back identical; tracks without notes took over the last used channel and volume.

## Not yet verified on real hardware

- The plug-ins inside Logic, MainStage or another host, with the synth connected.
- The cartridge read: it relies on the ESQ-1 answering a current program request right after a soft key press. Raise "Cartridge read settle time" if programs come back wrong.
- Writing to a cartridge uses the keypad WRITE sequence and checks the result; if the check fails, cartridge writing is turned off for the session.
- Hi-Res resonance bit and hidden waves come from Unsoniq's manual and the SQ-80 wave list; they may do nothing on some ESQ-1 ROMs.

## Testing without the synth

```bash
swift run -c release FakeESQ
```

This starts a virtual "Fake ESQ-1" MIDI port with Internal, Cart A and Cart B banks. It answers program, bank and sequence requests, follows keypad bank and soft key presses, and prints what it receives. `FakeESQ play 90,28,64 …` plays messages from a virtual "Fake Controller" port.

Tested against it: startup with cartridge read and backups, live edits, WRITE to Internal, Multi startup with SEQ 25/30 backup and upload, mixer levels, split map, notes through the mixer, Program Change on channel 2 re-uploading the sequence, and the Bridge ports.

## Layout

- `Sources/ESQCore`: SysEx, sequence data, program codec (from sq80-fm1's parameter map), banks, tags, mixer router and automation (no UI).
- `Sources/ESQMulti`: SwiftUI app and CoreMIDI. `VFD.swift` is the display, `PanelModel.swift` its pages and button logic, `PanelView.swift` the front panel, `Look.swift` the colors, type and controls every page shares.
- `Sources/ESQSelfTest`: protocol self-test.
- `Sources/FakeESQ`: virtual ESQ-1 for testing.
- `Plugin`: the AUv3 extension (built by `build-plugin.sh` with the app's model and views).
- `Resources`: the panel's typefaces and brushed metal texture, copied into the app and the plug-ins, and the app icon.

## License

MIT, see [LICENSE](LICENSE). The Oswald and Barlow Condensed typefaces are under the SIL Open Font License (texts in `Resources/Fonts`). The program parameter map is ported from [sq80-fm1](https://github.com/leonardolopezchavira/sq80-fm1) (MIT). The sequence layout follows Margus Kliimask's notes (`docs-ESQ1-Sequencer-Format.txt`, no copyright claimed). Ensoniq and ESQ-1 are names of their owners; this project is not affiliated with Ensoniq or with Unsoniq.
