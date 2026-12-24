import Foundation

/// Sequencer track output status (track header byte 1, bits 6-7).
public enum TrackStatus: Int, Codable, CaseIterable, Identifiable {
    case seq = 0, local = 1, midi = 2, both = 3
    public var id: Int { rawValue }
    public var label: String { ["SEQ", "LOCAL", "MIDI", "BOTH"][rawValue] }
}

/// One of the 8 sequencer tracks.
public struct TrackSetup: Codable, Equatable {
    public var program: Int      // 0...119 (0-39 INT, 40-79 CART A, 80-119 CART B)
    public var channel: Int      // 1...16
    public var status: TrackStatus
    public var volume: Int       // 0...63 (mix volume)
    public var inUse: Bool       // track activity bit

    public init(program: Int, channel: Int, status: TrackStatus = .local, volume: Int = 63, inUse: Bool = false) {
        self.program = program; self.channel = channel; self.status = status
        self.volume = volume; self.inUse = inUse
    }

    /// 3-byte track header.
    public var headerBytes: [UInt8] {
        let p = UInt8(max(0, min(119, program)))
        var b1 = UInt8((max(1, min(16, channel)) - 1) & 0x0F)
        if inUse { b1 |= 0x10 }
        b1 |= UInt8(status.rawValue) << 6
        let v = UInt8(max(0, min(63, volume)) << 1 & 0xFF)
        return [p, b1, v]
    }

    public init(headerBytes h: ArraySlice<UInt8>) {
        let a = Array(h)
        program = Int(a[0] & 0x7F)
        channel = Int(a[1] & 0x0F) + 1
        inUse = (a[1] & 0x10) != 0
        status = TrackStatus(rawValue: Int(a[1] >> 6)) ?? .local
        volume = Int(a[2] >> 1)
    }
}

/// The data part of a One Sequence Dump (code 08), already de-nybbled.
///
/// Layout (M. Kliimask, "ESQ-1 sequencer data format", 2005):
///   0-1  length of sequence data (big endian)
///   2-3  number of bars (big endian)
///   4    sequence number - 1
///   5-6  multi-packet byte counter (0 = single packet)
///   7    bits 0-4 time signature (10 = 4/4), bit 7: 0 = looped, 1 = not looped
///   8    tempo
///   9-32 eight 3-byte track headers
///   33-  events, terminated by F3. A 4-bar sequence read from a real ESQ-1 (2026-12-23) ends in a
///        single F3 (not F3 00), and its offsets add up to 96 ticks per 4/4 bar.
public struct ESQ1SequenceData: Equatable {
    public static let headerSize = 9
    public static let trackHeaderOffset = 9
    public static let eventsOffset = 33

    public var bytes: [UInt8]

    public init(bytes: [UInt8]) { self.bytes = bytes }

    public var isValid: Bool { bytes.count > Self.eventsOffset }

    public var declaredLength: Int { Int(bytes[0]) << 8 | Int(bytes[1]) }
    public var bars: Int { Int(bytes[2]) << 8 | Int(bytes[3]) }
    public var sequenceNumber: Int {
        get { Int(bytes[4]) + 1 }
        set { bytes[4] = UInt8(max(1, min(60, newValue)) - 1) }
    }
    public var timeSignatureCode: Int { Int(bytes[7] & 0x1F) }
    public var looped: Bool { (bytes[7] & 0x80) == 0 }
    public var tempo: Int {
        get { Int(bytes[8]) }
        set { bytes[8] = UInt8(max(0, min(255, newValue))) }
    }

    public var tracks: [TrackSetup] {
        (0..<8).map { i in
            let o = Self.trackHeaderOffset + i * 3
            return TrackSetup(headerBytes: bytes[o..<(o + 3)])
        }
    }

    /// Replace the 8 track headers; event data is untouched.
    public mutating func setTracks(_ t: [TrackSetup]) {
        for (i, tr) in t.prefix(8).enumerated() {
            let o = Self.trackHeaderOffset + i * 3
            bytes.replaceSubrange(o..<(o + 3), with: tr.headerBytes)
        }
    }

    /// Number of note-on events (ids 0x00-0x57). Rough scan, informational.
    public var hasEvents: Bool { bytes.count > Self.eventsOffset + 3 }

    /// A fresh empty sequence: 1 bar, 4/4, looped: one bar of silence (F5 60 = 96 ticks), then the end.
    public static func empty(sequenceNumber: Int, tempo: Int = 120, tracks: [TrackSetup]) -> ESQ1SequenceData {
        var b = [UInt8](repeating: 0, count: Self.eventsOffset)
        b[2] = 0; b[3] = 1                 // 1 bar
        b[4] = UInt8(max(1, sequenceNumber) - 1)
        b[7] = 10                          // 4/4, looped
        b[8] = UInt8(tempo)
        b += [0xF5, 96, 0xF3]              // one 4/4 bar of silence, sequence end
        var s = ESQ1SequenceData(bytes: b)
        s.setTracks(tracks)
        s.fixLength()
        return s
    }

    /// True for the sequence Multi mode uploads: one silent bar, 8 tracks on channels 2-9 that play from MIDI.
    public var isMultiSequence: Bool {
        guard bytes.count == Self.eventsOffset + 3, Array(bytes.suffix(3)) == [0xF5, 96, 0xF3] else { return false }
        return tracks.enumerated().allSatisfy { $1.channel == $0 + 2 && $1.status == .both }
    }

    public mutating func fixLength() {
        let n = bytes.count
        bytes[0] = UInt8((n >> 8) & 0xFF)
        bytes[1] = UInt8(n & 0xFF)
    }

    public var hexDump: String {
        stride(from: 0, to: bytes.count, by: 16).map { i in
            let row = bytes[i..<min(i + 16, bytes.count)].map { String(format: "%02X", $0) }.joined(separator: " ")
            return String(format: "%04X  ", i) + row
        }.joined(separator: "\n")
    }
}

/// Human-readable program location.
public enum ProgramLocation {
    public static let groups = ["INT", "CART A", "CART B"]

    public static func describe(_ p: Int) -> String {
        let g = p / 40, bank = (p % 40) / 10 + 1, slot = p % 10
        return "\(groups[max(0, min(2, g))]) B\(bank)-\(slot)"
    }
}

/// A complete multi setup: 8 track programs + the keyboard ("9th") program.
public struct MultiSetup: Codable, Equatable {
    public var name: String
    public var baseChannel: Int          // ESQ-1 MIDI base channel (plays the keyboard program)
    public var keyboardProgram: Int      // the 9th program, sent as Program Change on the base channel
    public var sequenceNumber: Int       // target sequence slot (Unsoniq uses 25 / 30)
    public var tempo: Int
    public var tracks: [TrackSetup]

    public static func `default`() -> MultiSetup {
        MultiSetup(name: "Multi 1", baseChannel: 1, keyboardProgram: 0, sequenceNumber: 25, tempo: 120,
                   tracks: (0..<8).map { TrackSetup(program: $0 + 1, channel: $0 + 2) })
    }
}
