// A pretend ESQ-1 for testing without hardware: creates virtual MIDI ports
// "Fake ESQ-1" (source + destination), accepts sequence dumps, answers
// sequence / program requests, and prints everything it receives.
import Foundation
import CoreMIDI
import ESQCore

var client = MIDIClientRef(), src = MIDIEndpointRef(), dst = MIDIEndpointRef()
MIDIClientCreateWithBlock("FakeESQ" as CFString, &client, nil)
MIDISourceCreate(client, "Fake ESQ-1" as CFString, &src)

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

func reply(_ bytes: [UInt8]) {
    let size = bytes.count + 1024
    let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8); defer { raw.deallocate() }
    let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
    var p = MIDIPacketListInit(list)
    var o = 0
    while o < bytes.count {
        let n = min(256, bytes.count - o)
        p = Array(bytes[o..<(o + n)]).withUnsafeBufferPointer { MIDIPacketListAdd(list, size, p, 0, n, $0.baseAddress!) }
        o += n
    }
    MIDIReceived(src, list)
    print("  -> " + hex(Array(bytes.prefix(16))) + (bytes.count > 16 ? " … (\(bytes.count) bytes)" : "")); fflush(stdout)
}

var buf = [UInt8](), inSx = false, pending = 0
let stored = ESQ1SequenceData.empty(sequenceNumber: 3, tempo: 100,
    tracks: (0..<8).map { TrackSetup(program: 40 + $0, channel: 11, status: .both, volume: 80, inUse: $0 == 0) })

func handle(_ m: [UInt8]) {
    guard let msg = ESQ1.parse(m) else { print("<- non-ESQ " + hex(m)); return }
    print("<- \(msg)  [\(hex(Array(m.prefix(16))))\(m.count > 16 ? " …" : "")]")
    let ch = msg.channel
    switch msg.code {
    case .oneSequenceDumpAlert:
        pending = msg.alertSize ?? 0
        reply(ESQ1.accept(channel: ch))
    case .oneSequenceDump:
        let s = ESQ1SequenceData(bytes: msg.decodedData)
        print("   SEQUENCE RECEIVED: \(s.bytes.count) bytes (alert said \(pending)), SEQ \(s.sequenceNumber), declared len \(s.declaredLength)")
        for (i, t) in s.tracks.enumerated() {
            print("   T\(i + 1): \(ProgramLocation.describe(t.program)) ch\(t.channel) \(t.status.label) vol \(t.volume) inUse \(t.inUse)")
        }
    case .oneSequenceRequest:
        reply(ESQ1.oneSequenceDumpAlert(size: stored.bytes.count, channel: ch))
    case .sequenceAccept:
        reply(ESQ1.oneSequenceDump(data: stored.bytes, channel: ch))
    case .allProgramRequest:
        var data = [UInt8]()
        for i in 0..<40 { var p = [UInt8](repeating: 0, count: 102); let n = Array(String(format: "PROG%02d", i).utf8); p.replaceSubrange(0..<6, with: n); data += p }
        reply(ESQ1.message(.allProgramDump, channel: ch, payload: ESQ1.nybblize(data)))
    default: break
    }
}

MIDIDestinationCreateWithBlock(client, "Fake ESQ-1" as CFString, &dst) { list, _ in
    for packet in list.unsafeSequence() {
        let n = Int(packet.pointee.length)
        let base = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!).assumingMemoryBound(to: UInt8.self)
        for i in 0..<n {
            let b = base[i]
            if b == 0xF0 { inSx = true; buf = [b]; continue }
            if inSx { buf.append(b); if b == 0xF7 { inSx = false; handle(buf) } ; continue }
            if b & 0x80 != 0 { print("<- channel/system msg starting " + hex(Array(UnsafeBufferPointer(start: base + i, count: min(3, n - i))))) }
        }
    }
    fflush(stdout)
}
print("Fake ESQ-1 ready."); fflush(stdout)
RunLoop.main.run()
