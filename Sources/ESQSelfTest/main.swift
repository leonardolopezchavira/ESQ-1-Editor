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
let t = TrackSetup(program: 45, channel: 9, status: .both, volume: 63, inUse: true)
check(t.headerBytes == [45, 0xC0 | 0x10 | 0x08, 126], "track header bytes \(hex(t.headerBytes))")
check(TrackSetup(headerBytes: ArraySlice(t.headerBytes)) == t, "track header round trip")

// Sequence build / parse.
let setup = MultiSetup.default()
var seq = ESQ1SequenceData.empty(sequenceNumber: 25, tempo: 120, tracks: setup.tracks)
check(seq.bytes.count == 36 && seq.declaredLength == 36, "empty sequence length 36")
check(seq.sequenceNumber == 25 && seq.bars == 1 && seq.timeSignatureCode == 10 && seq.looped, "header fields")
check(seq.tracks == setup.tracks, "tracks survive")
check(Array(seq.bytes.suffix(3)) == [0xF5, 96, 0xF3], "one bar of silence, end marker")

let dump = ESQ1.oneSequenceDump(data: seq.bytes, channel: 1)
let parsed = ESQ1.parse(dump)!
check(parsed.code == .oneSequenceDump && parsed.decodedData == seq.bytes, "dump round trip (\(dump.count) MIDI bytes)")
check(dump.dropFirst().dropLast().allSatisfy { $0 < 0x80 }, "all data bytes are 7-bit")

// Patching tracks on a template keeps its events.
var tmpl = ESQ1SequenceData(bytes: seq.bytes.dropLast(3) + [0x10, 0x00, 0x30, 0x30, 0xF3])
tmpl.fixLength()
var t2 = setup.tracks; t2[0].program = 99
tmpl.setTracks(t2)
check(tmpl.tracks[0].program == 99 && Array(tmpl.bytes.suffix(5)) == [0x10, 0x00, 0x30, 0x30, 0xF3], "template patch keeps events")


// Program codec.
var prog = ESQ1Program.initProgram()
check(prog.trimmedName == "INIT" && prog[.osc(0, .level)] == 63 && prog[.prog(.freq)] == 127, "init program")
prog[.osc(1, .oct)] = -2; prog[.osc(1, .semi)] = 7
check(prog[.osc(1, .oct)] == -2 && prog[.osc(1, .semi)] == 7, "osc oct/semi share a byte")
prog[.env(2, .l1)] = -40
check(prog[.env(2, .l1)] == -40 && prog.bytes[6 + 20] == UInt8(truncatingIfNeeded: -80), "signed half level")
prog[.lfo(1, .mod)] = 13
check(prog[.lfo(1, .mod)] == 13, "LFO mod source split over two bytes")
prog[.prog(.fdepth1)] = -20; prog[.prog(.vc)] = 1
check(prog[.prog(.fdepth1)] == -20 && prog[.prog(.vc)] == 1, "filter depth keeps VC bit")
prog[.prog(.glide)] = 50
prog.tag = .lead
check(prog.tag == .lead && prog[.prog(.glide)] == 50 && prog[.prog(.res)] == 0, "tag bits leave GLIDE/RES alone")
var prog2 = prog; prog2.tag = .pad
check(prog.soundEquals(prog2) && prog != prog2, "soundEquals ignores tag")
prog.name = "piano1x"
check(prog.name == "PIANO1", "name upper-cased, 6 chars")
let bank = ESQ1Bank(name: "TEST", programs: [prog, prog2])
let bankSyx = bank.allProgramDump(channel: 1)
check(bankSyx.count == 5 + 40 * 204 + 1, "all program dump size \(bankSyx.count)")
let back = SyxFile.programs(in: bankSyx)
check(back.count == 40 && back[0] == prog && back[1].tag == .pad, "bank .syx round trip")
check(SyxFile.programs(in: SyxFile.singleProgram(prog, channel: 1)) == [prog], "single program round trip")

// Multi router.
var ms = MultiSetupV2.default()
for i in 0..<9 { ms.synths[i].mute = false }
ms.synths[0].splitHigh = 59
ms.synths[1].splitLow = 60; ms.synths[1].transpose = 12
for i in 2..<9 { ms.synths[i].mute = true }
let router = MultiRouter(setup: ms)
check(router.route([0x90, 48, 100]) == [[0x90, 48, 100]], "low note -> synth 1")
check(router.route([0x90, 64, 90]) == [[0x91, 76, 90]], "high note -> synth 2 transposed")
check(router.route([0x80, 64, 0]) == [[0x81, 76, 0]], "note off follows the note on")
check(router.route([0x90, 48, 0]) == [[0x80, 48, 0]], "velocity-0 note off")
check(router.route([0xB0, 1, 64]) == [[0xB0, 1, 64], [0xB1, 1, 64]], "mod wheel to X synths")
check(router.route([0x93, 60, 100]) == [[0x93, 60, 100]], "other channels pass through")
check(router.route([0x95, 40, 100], toSynths: [1, 4], bypass: true) == [[0x91, 40, 100], [0x94, 40, 100]], "sat bypass: straight to synths 2 and 5")
check(router.route([0x85, 40, 0], toSynths: [1, 4], bypass: true) == [[0x81, 40, 0], [0x84, 40, 0]], "sat bypass note off")
check(router.route([0x95, 40, 100], toSynths: [1], bypass: false) == [], "sat through mixer: split keeps low note off synth 2")
check(router.route([0x95, 70, 100], toSynths: [1], bypass: false) == [[0x91, 82, 100]], "sat through mixer: transposed")
router.setup.solo = 1
check(router.route([0x90, 40, 100]) == [], "solo synth 2: low note silent")
check(MultiAutomation.action(for: [0xB2, 116, 75]) == .transpose(2, 12), "CC116 transpose")
check(MultiAutomation.action(for: [0xB5, 119, 37]) == .switchSetup(37), "CC119 setup switch")
check(MultiAutomation.action(for: [0xB0, 114, 0]) == .solo(nil), "CC114 solo off")
check(ms.trackSetups.map(\.channel) == Array(2...9), "tracks on channels 2-9")

print("\nExample upload for the default setup (ch1):")
print("ALERT: " + hex(ESQ1.oneSequenceDumpAlert(size: seq.bytes.count, channel: 1)))
print("DUMP : " + hex(dump))
print(failures == 0 ? "\nALL TESTS PASSED" : "\n\(failures) FAILURE(S)")
exit(failures == 0 ? 0 : 1)

import Foundation
