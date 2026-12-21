import ESQCore

var failures = 0
func check(_ cond: Bool, _ what: String) {
    print((cond ? "PASS  " : "FAIL  ") + what)
    if !cond { failures += 1 }
}
func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

// Nybbles: low first.
check(ESQ1.nybblize([0xA5, 0x3C]) == [0x05, 0x0A, 0x0C, 0x03], "nybblize low-then-high")
check(ESQ1.denybblize(ArraySlice(ESQ1.nybblize([0, 1, 0x7F, 0x80, 0xFF]))) == [0, 1, 0x7F, 0x80, 0xFF], "nybble round trip")

// Fixed messages from the spec.
check(ESQ1.oneSequenceRequest(channel: 1) == [0xF0, 0x0F, 0x02, 0x00, 0x0C, 0xF7], "one sequence request")
check(ESQ1.accept(channel: 3) == [0xF0, 0x0F, 0x02, 0x02, 0x04, 0xF7], "accept on ch3")
check(ESQ1.allProgramRequest(channel: 1) == [0xF0, 0x0F, 0x02, 0x00, 0x0A, 0xF7], "all program request")

// Alert: size 0x0123 -> lo byte 23 (3,2) hi byte 01 (1,0)
let alert = ESQ1.oneSequenceDumpAlert(size: 0x0123, channel: 1)
check(alert == [0xF0, 0x0F, 0x02, 0x00, 0x07, 0x03, 0x02, 0x01, 0x00, 0xF7], "alert size encoding: \(hex(alert))")
check(ESQ1.parse(alert)?.alertSize == 0x0123, "alert size parse")

// Keypad: SEQ button down 0x29 up 0x5C
check(ESQ1.keypad([.seq], channel: 1) == [0xF0, 0x0F, 0x02, 0x00, 0x0E, 0x29, 0x5C, 0xF7], "keypad SEQ")
check(ESQ1.Button.softkey9.downCode == 0x33 && ESQ1.Button.softkey9.upCode == 0x66, "softkey 9 codes")
check(ESQ1.Button.play.downCode == 0x21, "PLAY code")
check(ESQ1.songSelectValue(forSequence: 1) == 20 && ESQ1.songSelectValue(forSequence: 25) == 44, "song select mapping")

// Track header.
let t = TrackSetup(program: 45, channel: 9, status: .both, volume: 99, inUse: true)
check(t.headerBytes == [45, 0xC0 | 0x10 | 0x08, 198], "track header bytes \(hex(t.headerBytes))")
check(TrackSetup(headerBytes: ArraySlice(t.headerBytes)) == t, "track header round trip")

// Sequence build / parse.
let setup = MultiSetup.default()
var seq = ESQ1SequenceData.empty(sequenceNumber: 25, tempo: 120, tracks: setup.tracks)
check(seq.bytes.count == 35 && seq.declaredLength == 35, "empty sequence length 35")
check(seq.sequenceNumber == 25 && seq.bars == 1 && seq.timeSignatureCode == 10 && seq.looped, "header fields")
check(seq.tracks == setup.tracks, "tracks survive")
check(Array(seq.bytes.suffix(2)) == [0xF3, 0x00], "end marker")

let dump = ESQ1.oneSequenceDump(data: seq.bytes, channel: 1)
let parsed = ESQ1.parse(dump)!
check(parsed.code == .oneSequenceDump && parsed.decodedData == seq.bytes, "dump round trip (\(dump.count) MIDI bytes)")
check(dump.dropFirst().dropLast().allSatisfy { $0 < 0x80 }, "all data bytes are 7-bit")

// Patching tracks on a template keeps its events.
var tmpl = ESQ1SequenceData(bytes: seq.bytes.dropLast(2) + [0x10, 0x00, 0x30, 0x00, 0xF3, 0x00])
tmpl.fixLength()
var t2 = setup.tracks; t2[0].program = 99
tmpl.setTracks(t2)
check(tmpl.tracks[0].program == 99 && Array(tmpl.bytes.suffix(6)) == [0x10, 0x00, 0x30, 0x00, 0xF3, 0x00], "template patch keeps events")

print("\nExample upload for the default setup (ch1):")
print("ALERT: " + hex(ESQ1.oneSequenceDumpAlert(size: seq.bytes.count, channel: 1)))
print("DUMP : " + hex(dump))
print(failures == 0 ? "\nALL TESTS PASSED" : "\n\(failures) FAILURE(S)")
exit(failures == 0 ? 0 : 1)

import Foundation
