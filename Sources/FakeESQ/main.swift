// A pretend ESQ-1 for testing without hardware. Creates the virtual MIDI ports "Fake ESQ-1"
// (a source and a destination) and behaves like the synth's SysEx side: program and bank dumps,
// requests, keypad bank/softkey selection (so cartridges can be read), sequence handshakes.
// Everything it receives is printed. Run:  swift run -c release FakeESQ
// Optional: FakeESQ send <dest-name> <hex bytes...>   sends one message to a destination and exits.
import Foundation
import CoreMIDI
import ESQCore

var client = MIDIClientRef(), src = MIDIEndpointRef(), dst = MIDIEndpointRef(), outPort = MIDIPortRef()
MIDIClientCreateWithBlock("FakeESQ" as CFString, &client, nil)

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

func packetList(_ bytes: [UInt8], _ body: (UnsafePointer<MIDIPacketList>) -> Void) {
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
    body(list)
}

// "send" helper mode
let args = CommandLine.arguments
if args.count >= 3 && args[1] == "send" {
    MIDIOutputPortCreate(client, "out" as CFString, &outPort)
    let name = args[2]
    let bytes = args.dropFirst(3).compactMap { UInt8($0, radix: 16) }
    for i in 0..<MIDIGetNumberOfDestinations() {
        let d = MIDIGetDestination(i)
        var s: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(d, kMIDIPropertyDisplayName, &s)
        if (s?.takeRetainedValue() as String?) == name { packetList(bytes) { MIDISend(outPort, d, $0) }; usleep(200_000); exit(0) }
    }
    print("no destination named \(name)"); exit(1)
}

// "play" helper mode: a virtual controller that plays a short script of hex messages
if args.count >= 2 && args[1] == "play" {
    var ctl = MIDIEndpointRef()
    MIDISourceCreate(client, "Fake Controller" as CFString, &ctl)
    sleep(3)
    for m in args.dropFirst(2) {
        let bytes = m.split(separator: ",").compactMap { UInt8($0, radix: 16) }
        packetList(bytes) { MIDIReceived(ctl, $0) }
        print("ctl -> " + hex(bytes)); fflush(stdout)
        usleep(300_000)
    }
    sleep(2); exit(0)
}

MIDISourceCreate(client, "Fake ESQ-1" as CFString, &src)

func reply(_ bytes: [UInt8]) {
    packetList(bytes) { MIDIReceived(src, $0) }
    print("  -> " + hex(Array(bytes.prefix(16))) + (bytes.count > 16 ? " … (\(bytes.count) bytes)" : "")); fflush(stdout)
}

func named(_ s: String, _ i: Int) -> ESQ1Program {
    var p = ESQ1Program.initProgram(); p.name = String(format: "%@%02d", s, i); return p
}
var banks: [[ESQ1Program]] = [(0..<40).map { named("INT", $0) }, (0..<40).map { named("CRA", $0) }, (0..<40).map { named("CRB", $0) }]
var editBuffer = banks[0][0]
var selGroup = 0, selBank = 0
/// Like the real ESQ-1: a program dump is taken only on a bank page, and then opens WRITE PROGRAM.
var allRequested = false
enum Page { case bank, writeName, other }
var page = Page.bank
var buf = [UInt8](), inSx = false, pending = 0
var stored = ESQ1SequenceData.empty(sequenceNumber: 3, tempo: 100,
    tracks: (0..<8).map { TrackSetup(program: 40 + $0, channel: 11, status: .both, volume: 50, inUse: $0 == 0) })

func handle(_ m: [UInt8]) {
    guard let msg = ESQ1.parse(m) else { print("<- non-ESQ " + hex(m)); return }
    print("<- \(msg)  [\(hex(Array(m.prefix(12))))\(m.count > 12 ? " …" : "")]")
    let ch = msg.channel
    switch msg.code {
    case .oneSequenceDumpAlert:
        pending = msg.alertSize ?? 0
        reply(ESQ1.accept(channel: ch))
    case .oneSequenceDump:
        var s = ESQ1SequenceData(bytes: msg.decodedData)
        s.sequenceNumber = 30   // like the real one: the last free slot, whatever the header says
        stored = s
        print("   SEQUENCE RECEIVED: \(s.bytes.count) bytes (alert said \(pending)), SEQ \(s.sequenceNumber)")
        print("   " + s.tracks.enumerated().map { "T\($0 + 1) \(ProgramLocation.describe($1.program)) ch\($1.channel)" }.joined(separator: ", "))
    case .allSequenceRequest:
        allRequested = true
        reply(ESQ1.message(.allSequenceDumpAlert, channel: ch, payload: ESQ1.nybblize([UInt8(stored.bytes.count & 0xFF), UInt8(stored.bytes.count >> 8)])))
    case .oneSequenceRequest:
        allRequested = false
        reply(ESQ1.oneSequenceDumpAlert(size: stored.bytes.count, channel: ch))
    case .sequenceAccept:
        if allRequested { reply(ESQ1.message(.allSequenceDump, channel: ch, payload: ESQ1.nybblize([UInt8](repeating: 0, count: 0x132) + stored.bytes))); break }
        reply(ESQ1.oneSequenceDump(data: stored.bytes, channel: ch))
    case .allProgramRequest:
        reply(ESQ1Bank(name: "", programs: banks[0]).allProgramDump(channel: ch))
    case .currentProgramRequest:
        reply(SyxFile.singleProgram(editBuffer, channel: ch))
    case .singleProgramDump:
        guard page == .bank else { print("   DUMP IGNORED (page: \(page))"); break }
        page = .writeName
        editBuffer = ESQ1Program(bytes: Array(msg.decodedData.prefix(102)))
        print("   EDIT BUFFER = \(editBuffer.trimmedName)  FREQ \(editBuffer[.prog(.freq)])")
    case .allProgramDump:
        let p = SyxFile.programs(in: m)
        if p.count == 40 { banks[0] = p; print("   INTERNAL REPLACED, slot 0 = \(p[0].trimmedName)") }
    case .keypadCommand:
        for b in msg.payload where b < 0x34 {
            if page == .writeName {   // only *EXIT* leaves the naming page
                if b == 0x2F { page = .bank; print("   EXIT") }
                continue
            }
            if (0x22...0x28).contains(b) { page = .bank } else if b < 0x22 || b == 0x29 { page = .other }
            if page == .other { continue }
            switch b {
            case 0x26: selGroup = 0
            case 0x27: selGroup = 1
            case 0x28: selGroup = 2
            case 0x22...0x25: selBank = Int(b) - 0x22
            case 0x2A...0x33: editBuffer = banks[selGroup][selBank * 10 + Int(b) - 0x2A]
            default: break
            }
        }
        print("   keypad: " + msg.payload.filter { $0 < 0x34 }.map { String(format: "%02X", $0) }.joined(separator: " "))
    default: break
    }
}

func channelMessage(_ b: [UInt8]) {
    if b.first.map({ $0 & 0xF0 == 0xC0 }) == true, b.count > 1, Int(b[0] & 0x0F) == 0 {
        let p = Int(b[1]); editBuffer = banks[p / 40][p % 40]
    } else if b.first.map({ $0 & 0xF0 == 0xC0 }) == true, b.count > 1 {
        // MULTI mode: sets the program of the selected sequence's tracks on this channel (not LOCAL ones)
        var t = stored.tracks
        for i in t.indices where t[i].channel == Int(b[0] & 0x0F) + 1 && t[i].status != .local { t[i].program = Int(b[1]) }
        stored.setTracks(t)
    }
    print("<- MIDI " + hex(b)); fflush(stdout)
}

var running: UInt8 = 0, msgBuf = [UInt8]()
MIDIDestinationCreateWithBlock(client, "Fake ESQ-1" as CFString, &dst) { list, _ in
    for packet in list.unsafeSequence() {
        let n = Int(packet.pointee.length)
        let base = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!).assumingMemoryBound(to: UInt8.self)
        for i in 0..<n {
            let b = base[i]
            if b == 0xF0 { inSx = true; buf = [b]; continue }
            if inSx { buf.append(b); if b == 0xF7 { inSx = false; handle(buf) }; continue }
            if b & 0x80 != 0 { msgBuf = [b]; running = b; if b == 0xF6 || b >= 0xF8 { channelMessage(msgBuf); msgBuf = [] }; continue }
            if msgBuf.isEmpty && running != 0 { msgBuf = [running] }
            msgBuf.append(b)
            let st = msgBuf[0] & 0xF0
            let need = (st == 0xC0 || st == 0xD0 || msgBuf[0] == 0xF3 || msgBuf[0] == 0xF1) ? 2 : 3
            if msgBuf.count == need { channelMessage(msgBuf); msgBuf = [] }
        }
    }
    fflush(stdout)
}
print("Fake ESQ-1 ready."); fflush(stdout)
RunLoop.main.run()
