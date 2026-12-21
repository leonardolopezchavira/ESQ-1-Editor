# ESQ Multi

A small Mac app that turns an Ensoniq ESQ-1 (or SQ-80) into a 9-part multitimbral synth, recreating Unsoniq's "Multi" feature.

It builds a sequence whose 8 track headers each hold a program, a MIDI channel, a status and a volume, uploads it to the ESQ-1 over SysEx, selects it, and sets the keyboard program on the base channel. With **MIDI MODE = MULTI** on the ESQ-1, each track's channel plays that track's program, and the base channel plays the keyboard program. That makes 9 programs at once (channels 1-9 by default).

## Build and run

Needs only the Xcode Command Line Tools (no Xcode).

```bash
./build-app.sh
open "ESQ Multi.app"
```

`build-app.sh` runs the protocol self-test first, then builds `ESQ Multi.app` in this folder.

## Using it with the ESQ-1

1. On the ESQ-1 MIDI page, set **ENABLE = KEYS+CT+PC+SS+SX**, **MODE = MULTI**, and note the base channel (default 1).
2. In the app, pick your MIDI interface for "From ESQ-1" and "To ESQ-1". Set the base channel to match.
3. Pick a program, channel, status (LOCAL plays the ESQ-1 voices) and volume for each of the 8 tracks, plus the keyboard (9th) program.
4. Click **Send to ESQ-1**. The app:
   - presses STOP then SEQ on the virtual keypad (optional);
   - sends a One Sequence Dump Alert, waits for Accept, Reject or No Free Sequence;
   - sends the One Sequence Dump;
   - sends MIDI Song Select to choose that sequence (optional);
   - sends a Program Change for the keyboard program on the base channel (optional).
5. Play your DAW or controller on channels 1-9.

**Recommended first step:** on the ESQ-1, create an empty 1-bar sequence, select it, and click **Grab template from ESQ-1**. Later uploads reuse that real sequence and only patch its 8 track headers, so the sequence encoding is exactly what your ESQ-1 produced. Without a template, the app sends a fresh empty sequence it builds from the documented format.

Other buttons: **Read program names** (reads the 40 Internal programs), the ▶︎ buttons (play a test note on that channel), **All notes off**, `.syx` export/import, and saved setups (stored on this Mac, exportable as JSON).

## What Unsoniq does (findings)

Unsoniq 1.0.4 (`co.uk.animaion.unsoniq`) is a native Swift/SwiftUI arm64 app with an Audio Unit MIDI processor ("Unsoniq Basic" and "Unsoniq Multi") and a satellite extension. It is a full editor and librarian. Its Multi mode, according to the app's own text:

- reads the Internal bank (and optionally both cartridges);
- sets the ESQ-1 keyboard and MIDI MODE to MULTI;
- uses MIDI channels 1-9;
- uses **SEQ25 and SEQ30**, backing up their contents and then replacing them;
- uses the sequence handshake codes 04 (ACK), 05 (Reject), 07 (Alert) and 0D (No Free Sequence);
- drives the front panel through virtual keypad presses (softkeys, TRACKS-SELECT, MODES, and so on).

The binary is stripped. The Hopper demo could not run REA's Python bridge, and Ghidra and IDA are not installed, so no decompiled code was used. These findings come from the binary's strings plus the published Ensoniq spec. ESQ Multi follows the same protocol but is an independent implementation.

## Protocol reference

From Ensoniq's *ESQ-1 MIDI Implementation Specifications (Software v2.0)*, Appendix 2:

- Header `F0 0F 02 0n` (n = base channel - 1), data nybble-ized **low nybble first**, ends with `F7`.
- Codes: 01 single program, 02 all programs, 03 all-seq alert, 04 accept, 05 reject, 06 all-seq dump, 07 one-seq alert, 08 one-seq dump, 09 / 0A program requests, 0B / 0C sequence requests, 0D no free sequence, 0E keypad.
- Keypad: button down code, then up code = down + 0x33 (for example SEQ = 0x29 / 0x5C).
- Song Select 20+ selects sequences (20 = SEQ 1).

Sequence data layout (Margus Kliimask, 2005): 9-byte header (length, bars, seq#-1, packet counter, time signature and loop, tempo), then 8 × 3-byte track headers (program 0-119; channel-1 | in-use bit4 | status bits 6-7; volume<<1), then events ending in `F3 00`.

## Not yet verified on real hardware

- The exact encoding of a fresh empty sequence (use **Grab template** to avoid this risk).
- Whether a received sequence lands in the slot written in its header or in the first free slot. If Song Select picks the wrong one, select the sequence by hand on the ESQ-1.
- Whether empty tracks need the "in use" bit set to answer in MULTI mode. There is a checkbox for each track.

## Testing without the synth

```bash
swift run -c release FakeESQ
```

This starts a virtual "Fake ESQ-1" MIDI port that answers the handshakes and prints what it receives. The full round trip (names, template, upload, song select, program change) was tested against it.

## Layout

- `Sources/ESQCore`: SysEx builders and parsers, sequence data model (no UI).
- `Sources/ESQMulti`: SwiftUI app and CoreMIDI.
- `Sources/ESQSelfTest`: protocol self-test.
- `Sources/FakeESQ`: virtual ESQ-1 for testing.
