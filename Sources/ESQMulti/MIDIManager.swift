import Foundation
import CoreMIDI

struct MIDIEndpointInfo: Identifiable, Hashable {
    let id: MIDIUniqueID
    let name: String
    let ref: MIDIEndpointRef
}

/// Where an incoming message came from.
enum MIDIOrigin { case esq, controller, bridge }

/// CoreMIDI wrapper: the ESQ-1 in/out pair, an optional controller input,
/// and the virtual "MIDI BRIDGE" ports for a DAW. Delivers whole SysEx
/// messages and single channel messages on the main thread.
final class MIDIManager {
    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()
    private var inPort = MIDIPortRef()
    private var connected: [MIDIEndpointRef: MIDIOrigin] = [:]
    private var bridgeIn = MIDIEndpointRef()    // virtual destination (DAW -> us)
    private var bridgeOut = MIDIEndpointRef()   // virtual source (us -> DAW)
    private var parsers: [Int: StreamParser] = [:]

    var onSysEx: (([UInt8], MIDIOrigin) -> Void)?
    var onMessage: (([UInt8], MIDIOrigin) -> Void)?
    var onSetupChanged: (() -> Void)?

    static let bridgeInName = "ESQ-1 Editor BRIDGE In"
    static let bridgeOutName = "ESQ-1 Editor BRIDGE Out"

    init() {
        MIDIClientCreateWithBlock("ESQ-1 Editor" as CFString, &client) { [weak self] n in
            if n.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.onSetupChanged?() }
            }
        }
        MIDIOutputPortCreate(client, "ESQ-1 Editor Out" as CFString, &outPort)
        MIDIInputPortCreateWithBlock(client, "ESQ-1 Editor In" as CFString, &inPort) { [weak self] list, src in
            guard let self else { return }
            let origin = src.map { Unmanaged<OriginBox>.fromOpaque($0).takeUnretainedValue().origin } ?? .esq
            self.handle(list, origin: origin)
        }
    }

    final class OriginBox { let origin: MIDIOrigin; init(_ o: MIDIOrigin) { origin = o } }
    private let boxes: [MIDIOrigin: OriginBox] = [.esq: OriginBox(.esq), .controller: OriginBox(.controller), .bridge: OriginBox(.bridge)]

    // MARK: Endpoints

    static func name(of e: MIDIEndpointRef) -> String {
        var s: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &s) == noErr, let v = s?.takeRetainedValue() { return v as String }
        return "Unknown"
    }
    static func uid(of e: MIDIEndpointRef) -> MIDIUniqueID {
        var u: MIDIUniqueID = 0; MIDIObjectGetIntegerProperty(e, kMIDIPropertyUniqueID, &u); return u
    }

    var sources: [MIDIEndpointInfo] {
        (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != bridgeOut }
            .map { MIDIEndpointInfo(id: Self.uid(of: $0), name: Self.name(of: $0), ref: $0) }
    }
    var destinations: [MIDIEndpointInfo] {
        (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.filter { $0 != bridgeIn }
            .map { MIDIEndpointInfo(id: Self.uid(of: $0), name: Self.name(of: $0), ref: $0) }
    }

    func connect(_ src: MIDIEndpointInfo?, as origin: MIDIOrigin) {
        for (ref, o) in connected where o == origin {
            MIDIPortDisconnectSource(inPort, ref); connected[ref] = nil
        }
        guard let src, connected[src.ref] == nil else { return }
        let box = Unmanaged.passUnretained(boxes[origin]!).toOpaque()
        if MIDIPortConnectSource(inPort, src.ref, box) == noErr { connected[src.ref] = origin }
    }

    // MARK: Bridge

    var bridgeEnabled: Bool { bridgeIn != 0 }

    func setBridge(_ on: Bool) {
        if on, bridgeIn == 0 {
            MIDIDestinationCreateWithBlock(client, Self.bridgeInName as CFString, &bridgeIn) { [weak self] list, _ in
                self?.handle(list, origin: .bridge)
            }
            MIDISourceCreate(client, Self.bridgeOutName as CFString, &bridgeOut)
        } else if !on, bridgeIn != 0 {
            MIDIEndpointDispose(bridgeIn); MIDIEndpointDispose(bridgeOut)
            bridgeIn = 0; bridgeOut = 0
        }
    }

    /// Sends bytes out of the Bridge Out virtual source (to the DAW).
    func sendToBridge(_ bytes: [UInt8]) {
        guard bridgeOut != 0 else { return }
        withPacketList(bytes) { MIDIReceived(bridgeOut, $0) }
    }

    // MARK: Send

    func send(_ bytes: [UInt8], to dest: MIDIEndpointInfo) {
        withPacketList(bytes) { MIDISend(outPort, dest.ref, $0) }
    }

    private func withPacketList(_ bytes: [UInt8], _ body: (UnsafePointer<MIDIPacketList>) -> Void) {
        let size = bytes.count + 1024
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var packet = MIDIPacketListInit(list)
        var o = 0
        while o < bytes.count {
            let n = min(256, bytes.count - o)
            packet = bytes[o..<(o + n)].withContiguousStorageIfAvailable { p in
                MIDIPacketListAdd(list, size, packet, 0, n, p.baseAddress!)
            } ?? packet
            o += n
        }
        body(list)
    }

    // MARK: Receive

    /// Running-status aware byte stream parser, one per origin.
    final class StreamParser {
        var sysex: [UInt8]? = nil
        var running: UInt8 = 0
        var pending: [UInt8] = []

        func feed(_ b: UInt8, sysexOut: ([UInt8]) -> Void, msgOut: ([UInt8]) -> Void) {
            if b >= 0xF8 { msgOut([b]); return }                 // realtime
            if b == 0xF0 { sysex = [b]; return }
            if b == 0xF7 { if var s = sysex { s.append(b); sysexOut(s) }; sysex = nil; return }
            if sysex != nil {
                if b & 0x80 != 0 { sysex = nil } else { sysex!.append(b); return }
            }
            if b & 0x80 != 0 {
                if b >= 0xF0 {   // system common
                    running = 0
                    if b == 0xF6 { msgOut([b]); return }
                    pending = [b]; return
                }
                running = b; pending = [b]; return
            }
            if pending.isEmpty { if running == 0 { return }; pending = [running] }
            pending.append(b)
            let st = pending[0]
            let need: Int
            switch st & 0xF0 {
            case 0xC0, 0xD0: need = 2
            case 0xF0: need = (st == 0xF1 || st == 0xF3) ? 2 : 3
            default: need = 3
            }
            if pending.count == need { msgOut(pending); pending = [] }
        }
    }

    private func handle(_ list: UnsafePointer<MIDIPacketList>, origin: MIDIOrigin) {
        var sysexes = [[UInt8]](), msgs = [[UInt8]]()
        let key: Int = origin == .esq ? 0 : origin == .controller ? 1 : 2
        objc_sync_enter(self)
        let parser = parsers[key] ?? StreamParser()
        parsers[key] = parser
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.length)
            let base = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!)
                .assumingMemoryBound(to: UInt8.self)
            for i in 0..<count {
                parser.feed(base[i], sysexOut: { sysexes.append($0) }, msgOut: { msgs.append($0) })
            }
        }
        objc_sync_exit(self)
        guard !sysexes.isEmpty || !msgs.isEmpty else { return }
        DispatchQueue.main.async {
            for s in sysexes { self.onSysEx?(s, origin) }
            for m in msgs { self.onMessage?(m, origin) }
        }
    }
}
