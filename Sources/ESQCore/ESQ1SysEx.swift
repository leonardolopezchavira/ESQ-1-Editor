import Foundation

/// Ensoniq ESQ-1 / SQ-80 System Exclusive protocol.
///
/// Source: "ESQ-1 MIDI Implementation Specifications (Software v. 2.0)",
/// Ensoniq Musician's Manual, Appendix 2 (pages A-3 .. A-12).
///
/// Every message: F0 0F 02 0n <code> [data] F7, where n = MIDI base channel - 1.
/// Data bytes are "nybble-ized": each 8-bit byte goes out as two MIDI bytes,
/// LOW nybble first, then HIGH nybble.
public enum ESQ1 {
    public static let sysexStart: UInt8 = 0xF0
    public static let sysexEnd: UInt8 = 0xF7
    public static let ensoniqID: UInt8 = 0x0F
    public static let esqProductID: UInt8 = 0x02

    /// Message codes (byte after the 4-byte header).
    public enum Code: UInt8, CustomStringConvertible {
        case singleProgramDump      = 0x01
        case allProgramDump         = 0x02
        case allSequenceDumpAlert   = 0x03
        case sequenceAccept         = 0x04
        case sequenceReject         = 0x05
        case allSequenceDump        = 0x06
        case oneSequenceDumpAlert   = 0x07
        case oneSequenceDump        = 0x08
        case currentProgramRequest  = 0x09
        case allProgramRequest      = 0x0A
        case allSequenceRequest     = 0x0B
        case oneSequenceRequest     = 0x0C
        case noFreeSequence         = 0x0D
        case keypadCommand          = 0x0E

        public var description: String {
            switch self {
            case .singleProgramDump: return "Single Program Dump"
            case .allProgramDump: return "All Program Dump"
            case .allSequenceDumpAlert: return "All Sequence Dump Alert"
            case .sequenceAccept: return "Sequence Accept"
            case .sequenceReject: return "Sequence Reject (not enough memory)"
            case .allSequenceDump: return "All Sequence Dump"
            case .oneSequenceDumpAlert: return "One Sequence Dump Alert"
            case .oneSequenceDump: return "One Sequence Dump"
            case .currentProgramRequest: return "Current Program Request"
            case .allProgramRequest: return "All Program Request"
            case .allSequenceRequest: return "All Sequence Request"
            case .oneSequenceRequest: return "One Sequence Request"
            case .noFreeSequence: return "No Free Sequence"
            case .keypadCommand: return "Keypad Command"
            }
        }
    }

    /// Front-panel button codes for the virtual keypad (Appendix 2, A-11/A-12).
    /// "Up" code = down code + 0x33.
    public enum Button: UInt8, CaseIterable {
        case env1 = 0x01, env2, env3, env4, lfo1, lfo2, lfo3, osc1, osc2, osc3
        case dca1, dca2, dca3, dca4, filter, modes, splitLayer, master, midi, control
        case storage, write, compare, inc, dec, create, edit, tracksSelect, locate, tracksMixMidi
        case record, stop, play, bank1, bank2, bank3, bank4, internalBank, cartA, cartB
        case seq, softkey0, softkey1, softkey2, softkey3, softkey4, softkey5, softkey6, softkey7, softkey8, softkey9

        public var downCode: UInt8 { rawValue }
        public var upCode: UInt8 { rawValue + 0x33 }

        public static func softkey(_ i: Int) -> Button {
            Button(rawValue: Button.softkey0.rawValue + UInt8(max(0, min(9, i))))!
        }
    }

    // MARK: Nybbles

    /// Each byte -> [low nybble, high nybble].
    public static func nybblize(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(b & 0x0F)
            out.append(b >> 4)
        }
        return out
    }

    /// Pairs of [low, high] -> bytes. A trailing odd nybble is ignored.
    public static func denybblize(_ nybbles: ArraySlice<UInt8>) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(nybbles.count / 2)
        var i = nybbles.startIndex
        while i + 1 < nybbles.endIndex {
            out.append((nybbles[i] & 0x0F) | ((nybbles[i + 1] & 0x0F) << 4))
            i += 2
        }
        return out
    }

    // MARK: Builders

    public static func header(channel: Int) -> [UInt8] {
        [sysexStart, ensoniqID, esqProductID, UInt8((channel - 1) & 0x0F)]
    }

    public static func message(_ code: Code, channel: Int, payload: [UInt8] = []) -> [UInt8] {
        header(channel: channel) + [code.rawValue] + payload + [sysexEnd]
    }

    /// One Sequence Dump Alert (07): 16-bit sequence size in bytes, sent as
    /// low byte (2 nybbles, low first) then high byte (2 nybbles, low first).
    public static func oneSequenceDumpAlert(size: Int, channel: Int) -> [UInt8] {
        let lo = UInt8(size & 0xFF), hi = UInt8((size >> 8) & 0xFF)
        return message(.oneSequenceDumpAlert, channel: channel, payload: nybblize([lo, hi]))
    }

    public static func oneSequenceDump(data: [UInt8], channel: Int) -> [UInt8] {
        message(.oneSequenceDump, channel: channel, payload: nybblize(data))
    }

    public static func accept(channel: Int) -> [UInt8] { message(.sequenceAccept, channel: channel) }
    public static func oneSequenceRequest(channel: Int) -> [UInt8] { message(.oneSequenceRequest, channel: channel) }
    public static func allProgramRequest(channel: Int) -> [UInt8] { message(.allProgramRequest, channel: channel) }
    public static func currentProgramRequest(channel: Int) -> [UInt8] { message(.currentProgramRequest, channel: channel) }

    /// Virtual keypad: each button pressed and released inside one message.
    public static func keypad(_ buttons: [Button], channel: Int) -> [UInt8] {
        var data = [UInt8]()
        for b in buttons { data.append(b.downCode); data.append(b.upCode) }
        return message(.keypadCommand, channel: channel, payload: data)
    }

    /// MIDI Song Select value that selects sequence `n` (1-based) on the ESQ-1.
    /// Spec A-12: Song Select 0..19 = songs, 20+ = sequences ("20 selects SEQ-1").
    public static func songSelectValue(forSequence n: Int) -> UInt8 { UInt8(clamping: 19 + n) }

    // MARK: Parsing

    public struct Message: CustomStringConvertible {
        public let channel: Int        // 1-based
        public let rawCode: UInt8
        public let payload: ArraySlice<UInt8> // raw MIDI bytes between code and F7
        public var code: Code? { Code(rawValue: rawCode) }

        public var description: String {
            "ch\(channel) \(code.map { "\($0)" } ?? String(format: "code 0x%02X", rawCode)) (\(payload.count) bytes)"
        }

        /// For 07 / 03 alerts: the announced size in bytes.
        public var alertSize: Int? {
            guard rawCode == Code.oneSequenceDumpAlert.rawValue || rawCode == Code.allSequenceDumpAlert.rawValue,
                  payload.count >= 4 else { return nil }
            let b = ESQ1.denybblize(payload.prefix(4))
            return Int(b[0]) | (Int(b[1]) << 8)
        }

        public var decodedData: [UInt8] { ESQ1.denybblize(payload) }
    }

    /// Parse a complete F0..F7 message; returns nil if it is not an ESQ message.
    public static func parse(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 6, bytes.first == sysexStart, bytes.last == sysexEnd,
              bytes[1] == ensoniqID, bytes[2] == esqProductID else { return nil }
        return Message(channel: Int(bytes[3] & 0x0F) + 1, rawCode: bytes[4], payload: bytes[5..<(bytes.count - 1)])
    }

    // MARK: Programs

    /// Program name = first 6 bytes of the 102-byte program, ASCII.
    public static func programName(_ program: ArraySlice<UInt8>) -> String {
        let chars = program.prefix(6).map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : " " }
        return String(chars).trimmingCharacters(in: .whitespaces)
    }

    public static let programSize = 102
}
