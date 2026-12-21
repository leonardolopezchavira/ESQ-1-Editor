import Foundation

// ESQ-1 / SQ-80 102-byte program: every parameter read and written in place.
// Byte map ported from sq80-fm1 (src/sq80/sq80_params.c, MIT), which follows the SQ8L port's
// documentation and was checked against 5,343 real programs. Program tags follow Unsoniq's
// published Program Tag format (byte 90 bits 6-7, byte 95 bit 6).

public enum ParamKind: Equatable {
    case number, signed, onOff, source, wave, lfoWave, char, program, key
}

public struct ParamInfo {
    public let name: String
    public let min: Int
    public let max: Int
    public let kind: ParamKind
}

/// The value's position in the program bytes.
enum Field {
    case bits(off: Int, shift: Int, width: Int)
    case half(off: Int)     // signed byte / 2 (rounds toward zero)
    case s7(off: Int)       // low 7 bits, signed
    case oct(off: Int)      // low 7 bits = 12*(oct+3)+semi
    case semi(off: Int)
    case lfoMod(off: Int)   // bits 7-6 of this byte then of the next
    case char(off: Int)
    case link(off: Int)     // bit 7 on: bits 0-6 = place; 0 = OFF
}

/// Every editable parameter of a program, addressable by a stable key.
public enum Param: Hashable {
    case env(Int, EnvParam), lfo(Int, LfoParam), osc(Int, OscParam), prog(ProgParam)

    public enum EnvParam: Int, CaseIterable { case l1, l2, l3, lv, t1, t2, t3, t4, t1v, tk, r2 }
    public enum LfoParam: Int, CaseIterable { case freq, wave, l1, l2, delay, mod, human, reset }
    public enum OscParam: Int, CaseIterable { case oct, semi, fine, wave, mod1, depth1, mod2, depth2, level, output, dmod1, ddepth1, dmod2, ddepth2 }
    public enum ProgParam: Int, CaseIterable {
        case freq, res, keybd, fmod1, fdepth1, fmod2, fdepth2, final, pan, panmod, pandepth, sync, am, mono, glide, vc, envrs, oscrs, cyc
        case layer, split, splitLayer, splitKey
    }

    static let envInfo: [ParamInfo] = [
        .init(name: "L1", min: -63, max: 63, kind: .signed), .init(name: "L2", min: -63, max: 63, kind: .signed),
        .init(name: "L3", min: -63, max: 63, kind: .signed), .init(name: "LV", min: 0, max: 63, kind: .number),
        .init(name: "T1", min: 0, max: 63, kind: .number), .init(name: "T2", min: 0, max: 63, kind: .number),
        .init(name: "T3", min: 0, max: 63, kind: .number), .init(name: "T4", min: 0, max: 63, kind: .number),
        .init(name: "T1V", min: 0, max: 63, kind: .number), .init(name: "TK", min: 0, max: 63, kind: .number),
        .init(name: "2ND REL", min: 0, max: 1, kind: .onOff)]
    static let envField: [Field] = [.half(off: 0), .half(off: 1), .half(off: 2), .bits(off: 7, shift: 2, width: 6),
        .bits(off: 3, shift: 0, width: 6), .bits(off: 4, shift: 0, width: 6), .bits(off: 5, shift: 0, width: 6),
        .bits(off: 6, shift: 0, width: 6), .bits(off: 8, shift: 0, width: 6), .bits(off: 9, shift: 0, width: 6),
        .bits(off: 6, shift: 7, width: 1)]

    static let lfoInfo: [ParamInfo] = [
        .init(name: "FREQ", min: 0, max: 63, kind: .number), .init(name: "WAVE", min: 0, max: 3, kind: .lfoWave),
        .init(name: "L1", min: 0, max: 63, kind: .number), .init(name: "L2", min: 0, max: 63, kind: .number),
        .init(name: "DELAY", min: 0, max: 63, kind: .number), .init(name: "MOD", min: 0, max: 15, kind: .source),
        .init(name: "HUMAN", min: 0, max: 1, kind: .onOff), .init(name: "RESET", min: 0, max: 1, kind: .onOff)]
    static let lfoField: [Field] = [.bits(off: 0, shift: 0, width: 6), .bits(off: 0, shift: 6, width: 2),
        .bits(off: 1, shift: 0, width: 6), .bits(off: 2, shift: 0, width: 6), .bits(off: 3, shift: 0, width: 6),
        .lfoMod(off: 1), .bits(off: 3, shift: 6, width: 1), .bits(off: 3, shift: 7, width: 1)]

    static let oscInfo: [ParamInfo] = [
        .init(name: "OCT", min: -3, max: 5, kind: .signed), .init(name: "SEMI", min: 0, max: 11, kind: .number),
        .init(name: "FINE", min: 0, max: 31, kind: .number), .init(name: "WAVE", min: 0, max: 74, kind: .wave),
        .init(name: "MOD1", min: 0, max: 15, kind: .source), .init(name: "DEPTH1", min: -63, max: 63, kind: .signed),
        .init(name: "MOD2", min: 0, max: 15, kind: .source), .init(name: "DEPTH2", min: -63, max: 63, kind: .signed),
        .init(name: "LEVEL", min: 0, max: 63, kind: .number), .init(name: "OUTPUT", min: 0, max: 1, kind: .onOff),
        .init(name: "DMOD1", min: 0, max: 15, kind: .source), .init(name: "DDEPTH1", min: -63, max: 63, kind: .signed),
        .init(name: "DMOD2", min: 0, max: 15, kind: .source), .init(name: "DDEPTH2", min: -63, max: 63, kind: .signed)]
    static let oscField: [Field] = [.oct(off: 0), .semi(off: 0), .bits(off: 1, shift: 3, width: 5), .bits(off: 5, shift: 0, width: 8),
        .bits(off: 2, shift: 0, width: 4), .half(off: 3), .bits(off: 2, shift: 4, width: 4), .half(off: 4),
        .bits(off: 6, shift: 1, width: 6), .bits(off: 6, shift: 7, width: 1), .bits(off: 7, shift: 0, width: 4),
        .half(off: 8), .bits(off: 7, shift: 4, width: 4), .half(off: 9)]

    static let progInfo: [ParamInfo] = [
        .init(name: "FREQ", min: 0, max: 127, kind: .number), .init(name: "RES", min: 0, max: 31, kind: .number),
        .init(name: "KEYBD", min: 0, max: 63, kind: .number), .init(name: "MOD1", min: 0, max: 15, kind: .source),
        .init(name: "DEPTH1", min: -63, max: 63, kind: .signed), .init(name: "MOD2", min: 0, max: 15, kind: .source),
        .init(name: "DEPTH2", min: -63, max: 63, kind: .signed), .init(name: "FINAL", min: 0, max: 63, kind: .number),
        .init(name: "PAN", min: 0, max: 15, kind: .number), .init(name: "PANMOD", min: 0, max: 15, kind: .source),
        .init(name: "PANDPTH", min: -63, max: 63, kind: .signed), .init(name: "SYNC", min: 0, max: 1, kind: .onOff),
        .init(name: "AM", min: 0, max: 1, kind: .onOff), .init(name: "MONO", min: 0, max: 1, kind: .onOff),
        .init(name: "GLIDE", min: 0, max: 63, kind: .number), .init(name: "VC", min: 0, max: 1, kind: .onOff),
        .init(name: "ENV", min: 0, max: 1, kind: .onOff), .init(name: "OSC", min: 0, max: 1, kind: .onOff),
        .init(name: "CYC", min: 0, max: 1, kind: .onOff),
        .init(name: "LAYER", min: 0, max: 40, kind: .program), .init(name: "SPLIT", min: 0, max: 40, kind: .program),
        .init(name: "SPL LYR", min: 0, max: 40, kind: .program), .init(name: "SPL KEY", min: 0, max: 127, kind: .key)]
    // GLIDE is 6 bits so byte 95 bit 6 stays free for the program tag.
    static let progField: [Field] = [.bits(off: 0x59, shift: 0, width: 7), .bits(off: 0x5A, shift: 0, width: 5),
        .bits(off: 0x5E, shift: 1, width: 6), .bits(off: 0x5B, shift: 0, width: 4), .s7(off: 0x5C),
        .bits(off: 0x5B, shift: 4, width: 4), .s7(off: 0x5D), .bits(off: 0x58, shift: 1, width: 6),
        .bits(off: 0x64, shift: 4, width: 4), .bits(off: 0x64, shift: 0, width: 4), .s7(off: 0x65),
        .bits(off: 0x59, shift: 7, width: 1), .bits(off: 0x58, shift: 7, width: 1), .bits(off: 0x5D, shift: 7, width: 1),
        .bits(off: 0x5F, shift: 0, width: 6), .bits(off: 0x5C, shift: 7, width: 1), .bits(off: 0x5E, shift: 7, width: 1),
        .bits(off: 0x5F, shift: 7, width: 1), .bits(off: 0x65, shift: 7, width: 1),
        .link(off: 0x61), .link(off: 0x62), .link(off: 0x63), .bits(off: 0x60, shift: 0, width: 7)]

    public var info: ParamInfo {
        switch self {
        case .env(_, let p): return Self.envInfo[p.rawValue]
        case .lfo(_, let p): return Self.lfoInfo[p.rawValue]
        case .osc(_, let p): return Self.oscInfo[p.rawValue]
        case .prog(let p): return Self.progInfo[p.rawValue]
        }
    }

    var field: Field {
        func shifted(_ f: Field, by o: Int) -> Field {
            switch f {
            case .bits(let off, let s, let w): return .bits(off: off + o, shift: s, width: w)
            case .half(let off): return .half(off: off + o)
            case .s7(let off): return .s7(off: off + o)
            case .oct(let off): return .oct(off: off + o)
            case .semi(let off): return .semi(off: off + o)
            case .lfoMod(let off): return .lfoMod(off: off + o)
            case .char(let off): return .char(off: off + o)
            case .link(let off): return .link(off: off + o)
            }
        }
        switch self {
        case .env(let n, let p): return shifted(Self.envField[p.rawValue], by: 6 + 10 * n)
        case .lfo(let n, let p): return shifted(Self.lfoField[p.rawValue], by: 0x2E + 4 * n)
        case .osc(let n, let p): return shifted(Self.oscField[p.rawValue], by: 0x3A + 10 * n)
        case .prog(let p): return Self.progField[p.rawValue]
        }
    }
}

public enum ProgramTag: Int, CaseIterable, Codable, Identifiable {
    case none = 0, bass, fx, keys, lead, pad, perc, wind
    public var id: Int { rawValue }
    public var label: String { ["NONE", "BASS", "FX", "KEYS", "LEAD", "PAD", "PERC", "WIND"][rawValue] }
}

public struct ESQ1Program: Equatable, Hashable, Codable {
    public static let size = 102
    public var bytes: [UInt8]

    public init(bytes: [UInt8]) {
        precondition(bytes.count == Self.size)
        self.bytes = bytes
    }

    public static let sourceNames = ["LFO1", "LFO2", "LFO3", "ENV1", "ENV2", "ENV3", "ENV4", "VEL", "VEL-X",
                                     "KBD", "KBD2", "WHEEL", "PEDAL", "XCTRL", "PRESS", "OFF"]
    public static let lfoWaveNames = ["TRI", "SAW", "SQR", "NOIS"]
    /// Waves 0-31 exist on the ESQ-1; 32-74 are the SQ-80's (and the ESQ-1's hidden waves).
    public static let waveNames = ["SAW", "BELL", "SINE", "SQUARE", "PULSE", "NOISE1", "NOISE2", "NOISE3",
        "BASS", "PIANO", "EL PNO", "VOICE1", "VOICE2", "KICK", "REED", "ORGAN", "SYNTH1", "SYNTH2", "SYNTH3",
        "FORMT1", "FORMT2", "FORMT3", "FORMT4", "FORMT5", "PULSE2", "SQR 2", "4 OCTS", "PRIME", "BASS 2",
        "E PNO2", "OCTAVE", "OCT+5", "SAW 2", "TRIANG", "REED 2", "REED 3", "GRIT 1", "GRIT 2", "GRIT 3",
        "GLINT1", "GLINT2", "GLINT3", "CLAV", "BRASS", "STRING", "DIGIT1", "DIGIT2", "BELL 2", "ALIEN",
        "BREATH", "VOICE3", "STEAM", "METAL", "CHIME", "BOWING", "PICK 1", "PICK 2", "MALLET", "SLAP",
        "PLINK", "PLUCK", "PLUNK", "CLICK", "CHIFF", "THUMP", "LOGDRM", "KICK 2", "SNARE", "TOMTOM",
        "HI-HAT", "DRUMS1", "DRUMS2", "DRUMS3", "DRUMS4", "DRUMS5"]

    // MARK: Name

    public var name: String {
        get { String(bytes[0..<6].map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : " " }) }
        set {
            let chars = Array(newValue.uppercased().utf8.filter { (32...126).contains($0) }.prefix(6))
            for i in 0..<6 { bytes[i] = i < chars.count ? chars[i] : 32 }
        }
    }
    public var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    // MARK: Tag

    public var tag: ProgramTag {
        get {
            let b90 = bytes[90], b95 = bytes[95]
            let v = Int((b90 >> 6) & 1) | (Int((b90 >> 7) & 1) << 1) | (Int((b95 >> 6) & 1) << 2)
            return ProgramTag(rawValue: v) ?? .none
        }
        set {
            let v = UInt8(newValue.rawValue)
            bytes[90] = (bytes[90] & 0x3F) | ((v & 1) << 6) | ((v & 2) << 6)
            bytes[95] = (bytes[95] & 0xBF) | ((v & 4) << 4)
        }
    }

    /// Equality ignoring the tag bits.
    public func soundEquals(_ o: ESQ1Program) -> Bool {
        for i in 0..<Self.size {
            let m: UInt8 = i == 90 ? 0x3F : i == 95 ? 0xBF : 0xFF
            if bytes[i] & m != o.bytes[i] & m { return false }
        }
        return true
    }

    // MARK: Hi-Res filter (Unsoniq "Hi-Res Filter": RES uses 6 bits, 0-63)

    public var resonanceHiRes: Int {
        get { Int(bytes[0x5A] & 0x3F) }
        set { bytes[0x5A] = (bytes[0x5A] & 0xC0) | UInt8(max(0, min(63, newValue))) }
    }

    // MARK: Parameters

    private static func s8(_ b: UInt8) -> Int { b >= 128 ? Int(b) - 256 : Int(b) }

    public subscript(p: Param) -> Int {
        get {
            let info = p.info
            var v: Int
            switch p.field {
            case .bits(let o, let s, let w): v = (Int(bytes[o]) >> s) & ((1 << w) - 1)
            case .half(let o): v = Self.s8(bytes[o]) / 2
            case .s7(let o): let x = Int(bytes[o] & 0x7F); v = x >= 64 ? x - 128 : x
            case .oct(let o): v = Int(bytes[o] & 0x7F) / 12 - 3
            case .semi(let o): v = Int(bytes[o] & 0x7F) % 12
            case .lfoMod(let o): v = (Int(bytes[o] >> 6) << 2) | Int(bytes[o + 1] >> 6)
            case .char(let o): v = Int(bytes[o])
            case .link(let o): v = bytes[o] & 0x80 != 0 ? Int(bytes[o] & 0x7F) + 1 : 0
            }
            return max(info.min, min(info.max, v))
        }
        set {
            let info = p.info
            let v = max(info.min, min(info.max, newValue))
            switch p.field {
            case .bits(let o, let s, let w):
                let mask = ((1 << w) - 1) << s
                bytes[o] = UInt8((Int(bytes[o]) & ~mask) | ((v << s) & mask))
            case .half(let o): bytes[o] = UInt8(truncatingIfNeeded: v * 2)
            case .s7(let o): bytes[o] = (bytes[o] & 0x80) | UInt8(truncatingIfNeeded: v & 0x7F)
            case .oct(let o): bytes[o] = (bytes[o] & 0x80) | UInt8((v + 3) * 12 + Int(bytes[o] & 0x7F) % 12)
            case .semi(let o):
                let oct = min(8, Int(bytes[o] & 0x7F) / 12)
                bytes[o] = (bytes[o] & 0x80) | UInt8(oct * 12 + v)
            case .lfoMod(let o):
                bytes[o] = (bytes[o] & 0x3F) | UInt8((v >> 2) << 6)
                bytes[o + 1] = (bytes[o + 1] & 0x3F) | UInt8((v & 3) << 6)
            case .char(let o): bytes[o] = UInt8(v)
            case .link(let o): bytes[o] = v > 0 ? 0x80 | UInt8(v - 1) : bytes[o] & 0x7F
            }
        }
    }

    public func display(_ p: Param) -> String {
        let v = self[p]
        switch p.info.kind {
        case .onOff: return v != 0 ? "ON" : "OFF"
        case .source: return Self.sourceNames[v & 15]
        case .lfoWave: return Self.lfoWaveNames[v & 3]
        case .wave: return v < Self.waveNames.count ? Self.waveNames[v] : "\(v)"
        case .program: return v == 0 ? "OFF" : "\(v)"
        case .key: return Self.noteName(v)
        case .signed: return v > 0 ? "+\(v)" : "\(v)"
        default: return "\(v)"
        }
    }

    public static func noteName(_ n: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((n % 12) + 12) % 12])\(n / 12 - 1)"
    }

    /// A plain program: OSC1 SAW full level, filter open, ENV4 held, modulation off, named INIT.
    public static func initProgram() -> ESQ1Program {
        var p = ESQ1Program(bytes: [UInt8](repeating: 0, count: size))
        p.name = "INIT"
        for i in 0..<3 {
            p[.osc(i, .oct)] = 0
            for m in [Param.OscParam.mod1, .mod2, .dmod1, .dmod2] { p[.osc(i, m)] = 15 }
            p[.lfo(i, .mod)] = 15
        }
        p[.osc(0, .level)] = 63
        p[.osc(0, .output)] = 1
        for l in [Param.EnvParam.l1, .l2, .l3] { p[.env(3, l)] = 63 }
        p[.prog(.freq)] = 127
        p[.prog(.fmod1)] = 15; p[.prog(.fmod2)] = 15
        p[.prog(.final)] = 63
        p[.prog(.pan)] = 8
        p[.prog(.panmod)] = 15
        p[.prog(.splitKey)] = 60
        return p
    }
}

/// 40 programs, the size of Internal, a cartridge half, and an All Program Dump.
public struct ESQ1Bank: Equatable, Codable {
    public static let count = 40
    public var name: String
    public var programs: [ESQ1Program]

    public init(name: String, programs: [ESQ1Program]) {
        self.name = String(name.prefix(16))
        var p = Array(programs.prefix(Self.count))
        while p.count < Self.count { p.append(.initProgram()) }
        self.programs = p
    }

    public var flatBytes: [UInt8] { programs.flatMap(\.bytes) }

    public func allProgramDump(channel: Int) -> [UInt8] {
        ESQ1.message(.allProgramDump, channel: channel, payload: ESQ1.nybblize(flatBytes))
    }
}

public enum SyxFile {
    /// Every program in a .syx file (single-program and 40-program dumps), in order.
    public static func programs(in data: [UInt8]) -> [ESQ1Program] {
        var out = [ESQ1Program]()
        var i = 0
        while i < data.count {
            guard data[i] == 0xF0, let end = data[i...].firstIndex(of: 0xF7) else { i += 1; continue }
            if let m = ESQ1.parse(Array(data[i...end])),
               m.code == .singleProgramDump || m.code == .allProgramDump {
                let d = m.decodedData
                var o = 0
                while o + ESQ1Program.size <= d.count {
                    out.append(ESQ1Program(bytes: Array(d[o..<(o + ESQ1Program.size)])))
                    o += ESQ1Program.size
                }
            }
            i = end + 1
        }
        return out
    }

    public static func singleProgram(_ p: ESQ1Program, channel: Int) -> [UInt8] {
        ESQ1.message(.singleProgramDump, channel: channel, payload: ESQ1.nybblize(p.bytes))
    }
}
