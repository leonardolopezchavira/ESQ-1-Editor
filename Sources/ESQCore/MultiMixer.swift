import Foundation

/// One of the nine Synths of Multi mode. Synth 1 is the ESQ-1's own voice on channel 1;
/// Synths 2-9 are sequencer tracks 1-8 on channels 2-9.
public struct SynthStrip: Codable, Equatable {
    public var program: Int          // 0-119: INT / CART A / CART B location
    public var level: Int            // 0-127, sent as CC 7 on the Synth's channel
    public var mute: Bool
    public var transpose: Int        // -63...63 semitones
    public var splitLow: Int         // MIDI note
    public var splitHigh: Int
    public var x: Bool               // wheel / pedal / bend reach this Synth
    /// Synth 1 only: a program from the library sent to the edit buffer instead of `program`.
    public var editBuffer: ESQ1Program?

    public init(program: Int, level: Int = 100, mute: Bool = false, transpose: Int = 0,
                splitLow: Int = 0, splitHigh: Int = 127, x: Bool = true, editBuffer: ESQ1Program? = nil) {
        self.program = program; self.level = level; self.mute = mute; self.transpose = transpose
        self.splitLow = splitLow; self.splitHigh = splitHigh; self.x = x; self.editBuffer = editBuffer
    }

    public func contains(_ note: Int) -> Bool { note >= splitLow && note <= splitHigh }
}

public struct MultiSetupV2: Codable, Equatable {
    public var name: String              // up to 6 characters on the ESQ-1 display; we allow 16
    public var synths: [SynthStrip]      // 9
    public var solo: Int?                // 0-8, exclusive

    public static func `default`(name: String = "MULTI") -> MultiSetupV2 {
        MultiSetupV2(name: name, synths: (0..<9).map { SynthStrip(program: $0, mute: $0 != 0) }, solo: nil)
    }

    public static func channel(ofSynth i: Int) -> Int { i + 1 }

    /// The 8 sequencer tracks that make Synths 2-9 play their programs on channels 2-9.
    /// BOTH, because on a real ESQ-1 LOCAL and SEQ tracks stay silent when notes come in over MIDI.
    public var trackSetups: [TrackSetup] {
        (1..<9).map { i in TrackSetup(program: synths[i].program, channel: i + 1, status: .both, volume: 63, inUse: false) }
    }

    public func isAudible(_ i: Int) -> Bool {
        if let s = solo { return s == i }
        return !synths[i].mute
    }
}

/// 12 banks (A1-A4, B1-B4, C1-C4) x 10 setups = 120 slots, MLT000-MLT119.
public struct MultiSetupStore: Codable, Equatable {
    public static let bankNames = ["A1", "A2", "A3", "A4", "B1", "B2", "B3", "B4", "C1", "C2", "C3", "C4"]
    public var slots: [MultiSetupV2]

    public init() {
        slots = (0..<120).map { i in MultiSetupV2.default(name: String(format: "MLT%03d", i)) }
    }

    public static func label(_ index: Int) -> String {
        "\(bankNames[index / 10])-\(index % 10)"
    }
}

/// Routes the mixer input (keyboard or DAW on the mixer channel) to the nine Synths,
/// applying split, transpose, mute/solo and X. Messages on other channels pass through.
public final class MultiRouter: @unchecked Sendable {
    /// Setup and note state are guarded by a lock: a plug-in routes on its render thread.
    private let lock = NSLock()
    private var _setup: MultiSetupV2
    public var setup: MultiSetupV2 {
        get { lock.lock(); defer { lock.unlock() }; return _setup }
        set { lock.lock(); _setup = newValue; lock.unlock() }
    }
    public var mixerChannel: Int = 1     // 1-based input channel that feeds the mixer
    public var passThroughOtherChannels = true

    /// Sounding notes: input note -> [(output channel, output note)]
    private var active: [Int: [(Int, Int)]] = [:]

    public init(setup: MultiSetupV2) { self._setup = setup }

    /// Returns the MIDI messages to send for one incoming channel message.
    public func route(_ msg: [UInt8]) -> [[UInt8]] {
        lock.lock(); defer { lock.unlock() }
        return routeLocked(msg, targets: nil, bypass: false)
    }

    /// For a satellite track: sends its notes to the chosen Synths only. With `bypass`,
    /// notes go straight to those channels, skipping transpose, mute, solo and split.
    public func route(_ msg: [UInt8], toSynths targets: Set<Int>, bypass: Bool) -> [[UInt8]] {
        lock.lock(); defer { lock.unlock() }
        guard let status = msg.first, status & 0x80 != 0, status < 0xF0 else { return [msg] }
        var m = msg; m[0] = (status & 0xF0) | UInt8(mixerChannel - 1)   // treat as mixer input
        return routeLocked(m, targets: targets, bypass: bypass, key: Int(status & 0x0F) << 8)
    }

    private func routeLocked(_ msg: [UInt8], targets: Set<Int>?, bypass: Bool, key: Int = 0) -> [[UInt8]] {
        let setup = _setup
        guard let status = msg.first, status & 0x80 != 0, status < 0xF0 else { return [msg] }
        let kind = status & 0xF0
        let ch = Int(status & 0x0F) + 1
        guard ch == mixerChannel else { return passThroughOtherChannels ? [msg] : [] }

        switch kind {
        case 0x90 where msg.count >= 3 && msg[2] > 0:
            let note = Int(msg[1])
            var outs = [(Int, Int)]()
            var result = [[UInt8]]()
            for i in 0..<9 where (targets?.contains(i) ?? true) && (bypass || (setup.isAudible(i) && setup.synths[i].contains(note))) {
                let n = note + (bypass ? 0 : setup.synths[i].transpose)
                guard (0...127).contains(n) else { continue }
                let c = MultiSetupV2.channel(ofSynth: i)
                outs.append((c, n))
                result.append([0x90 | UInt8(c - 1), UInt8(n), msg[2]])
            }
            // a retriggered key first releases what it played before
            var pre = [[UInt8]]()
            if let old = active[key | note] { pre = old.map { [0x80 | UInt8($0.0 - 1), UInt8($0.1), 0] } }
            active[key | note] = outs
            return pre + result
        case 0x80, 0x90:
            let note = Int(msg[1])
            guard let outs = active.removeValue(forKey: key | note) else { return [] }
            return outs.map { [0x80 | UInt8($0.0 - 1), UInt8($0.1), msg.count > 2 ? msg[2] : 0] }
        case 0xB0 where msg.count >= 3 && msg[1] == 123:   // all notes off
            active.removeAll()
            return (0..<9).map { [0xB0 | UInt8($0), 123, 0] }
        case 0xB0, 0xE0, 0xD0, 0xA0:
            // controllers, bend and pressure go to every audible Synth with X on
            return (0..<9).filter { (targets?.contains($0) ?? true) && setup.synths[$0].x && (bypass || setup.isAudible($0)) }.map { i in
                var m = msg; m[0] = kind | UInt8(i); return m
            }
        case 0xC0:
            return []   // program changes on the mixer channel are handled by the app
        default:
            return [msg]
        }
    }

    /// Note-offs for everything that is sounding (used before a setup change).
    public func releaseAll() -> [[UInt8]] {
        lock.lock(); defer { active.removeAll(); lock.unlock() }
        return active.values.flatMap { $0.map { [0x80 | UInt8($0.0 - 1), UInt8($0.1), 0] } }
    }
}

/// Unsoniq-compatible automation controllers (sent on each Synth's own channel).
public enum MultiAutomation {
    public static let level: UInt8 = 7
    public static let x: UInt8 = 113
    public static let solo: UInt8 = 114      // any channel: 0 none, 1-9 Synth
    public static let mute: UInt8 = 115
    public static let transpose: UInt8 = 116 // 0-126, 63 = none
    public static let splitLow: UInt8 = 117
    public static let splitHigh: UInt8 = 118
    public static let setupSwitch: UInt8 = 119 // any channel: 0-119

    public enum Action: Equatable {
        case level(Int, Int), x(Int, Bool), solo(Int?), mute(Int, Bool), transpose(Int, Int)
        case splitLow(Int, Int), splitHigh(Int, Int), switchSetup(Int)
    }

    /// Interprets a CC arriving on the automation input. Channel 1-9 = Synth 1-9.
    public static func action(for msg: [UInt8]) -> Action? {
        guard msg.count >= 3, msg[0] & 0xF0 == 0xB0 else { return nil }
        let synth = Int(msg[0] & 0x0F), v = Int(msg[2])
        switch msg[1] {
        case solo: return .solo(v == 0 ? nil : min(9, v) - 1)
        case setupSwitch: return .switchSetup(v)
        default: break
        }
        guard synth < 9 else { return nil }
        switch msg[1] {
        case level: return .level(synth, v)
        case x: return .x(synth, v >= 64)
        case mute: return .mute(synth, v >= 64)
        case transpose: return .transpose(synth, max(-63, min(63, v - 63)))
        case splitLow: return .splitLow(synth, v)
        case splitHigh: return .splitHigh(synth, v)
        default: return nil
        }
    }

    public static func apply(_ a: Action, to s: inout MultiSetupV2) {
        switch a {
        case .level(let i, let v): s.synths[i].level = v
        case .x(let i, let v): s.synths[i].x = v
        case .solo(let i): s.solo = i
        case .mute(let i, let v): s.synths[i].mute = v
        case .transpose(let i, let v): s.synths[i].transpose = v
        case .splitLow(let i, let v): s.synths[i].splitLow = v
        case .splitHigh(let i, let v): s.synths[i].splitHigh = v
        case .switchSetup: break
        }
    }
}
