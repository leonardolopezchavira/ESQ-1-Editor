import Foundation
import CoreMIDI

struct MIDIEndpointInfo: Identifiable, Hashable {
    let id: MIDIUniqueID
    let name: String
    let ref: MIDIEndpointRef
}

/// Thin CoreMIDI wrapper: lists ports, sends raw MIDI (incl. long SysEx),
/// reassembles incoming SysEx and reports complete F0..F7 messages.
final class MIDIManager {
    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()
    private var inPort = MIDIPortRef()
    private var connectedSource: MIDIEndpointRef = 0
    private var sysexBuffer = [UInt8]()
    private var inSysex = false

    var onSysEx: (([UInt8]) -> Void)?
    var onSetupChanged: (() -> Void)?

    init() {
        MIDIClientCreateWithBlock("ESQ Multi" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.onSetupChanged?() }
        }
        MIDIOutputPortCreate(client, "ESQ Multi Out" as CFString, &outPort)
        MIDIInputPortCreateWithBlock(client, "ESQ Multi In" as CFString, &inPort) { [weak self] list, _ in
            self?.handle(list)
        }
    }

    static func name(of e: MIDIEndpointRef) -> String {
        var s: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &s) == noErr, let v = s?.takeRetainedValue() {
            return v as String
        }
        return "Unknown"
    }

    static func uid(of e: MIDIEndpointRef) -> MIDIUniqueID {
        var u: MIDIUniqueID = 0
        MIDIObjectGetIntegerProperty(e, kMIDIPropertyUniqueID, &u)
        return u
    }

    var sources: [MIDIEndpointInfo] {
        (0..<MIDIGetNumberOfSources()).map { i in
            let e = MIDIGetSource(i); return MIDIEndpointInfo(id: Self.uid(of: e), name: Self.name(of: e), ref: e)
        }
    }

    var destinations: [MIDIEndpointInfo] {
        (0..<MIDIGetNumberOfDestinations()).map { i in
            let e = MIDIGetDestination(i); return MIDIEndpointInfo(id: Self.uid(of: e), name: Self.name(of: e), ref: e)
        }
    }

    func connectSource(_ src: MIDIEndpointInfo?) {
        if connectedSource != 0 { MIDIPortDisconnectSource(inPort, connectedSource) }
        connectedSource = 0
        guard let src else { return }
        if MIDIPortConnectSource(inPort, src.ref, nil) == noErr { connectedSource = src.ref }
    }

    /// Send arbitrary bytes. Long SysEx is split into 256-byte packets.
    func send(_ bytes: [UInt8], to dest: MIDIEndpointInfo) {
        let bufferSize = bytes.count + 1024
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var packet = MIDIPacketListInit(list)
        var offset = 0
        while offset < bytes.count {
            let n = min(256, bytes.count - offset)
            let chunk = Array(bytes[offset..<(offset + n)])
            packet = chunk.withUnsafeBufferPointer { p in
                MIDIPacketListAdd(list, bufferSize, packet, 0, n, p.baseAddress!)
            }
            offset += n
        }
        MIDISend(outPort, dest.ref, list)
    }

    private func handle(_ list: UnsafePointer<MIDIPacketList>) {
        var completed = [[UInt8]]()
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.length)
            withUnsafeBytes(of: packet.pointee.data) { raw in
                // MIDIPacket.data is declared as a 256-byte tuple but may hold more.
                let base = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!)
                let bytes = base.assumingMemoryBound(to: UInt8.self)
                for i in 0..<count {
                    let b = bytes[i]
                    if b == 0xF0 { inSysex = true; sysexBuffer = [b]; continue }
                    if b >= 0xF8 { continue } // realtime may interleave
                    guard inSysex else { continue }
                    sysexBuffer.append(b)
                    if b == 0xF7 { inSysex = false; completed.append(sysexBuffer); sysexBuffer = [] }
                    else if b & 0x80 != 0 { inSysex = false; sysexBuffer = [] } // aborted
                }
                _ = raw
            }
        }
        guard !completed.isEmpty else { return }
        DispatchQueue.main.async { completed.forEach { self.onSysEx?($0) } }
    }
}
