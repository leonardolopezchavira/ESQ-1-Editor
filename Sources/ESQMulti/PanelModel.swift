import SwiftUI
import ESQCore

/// What the front panel's display shows, and what its soft keys and data entry do.
/// Fields follow the ESQ-1: a 5-character label, then 5 soft-key fields per row,
/// at columns 5, 12, 19, 26 and 33, 7 characters each.
@MainActor
final class PanelModel: ObservableObject {
    enum Page: Equatable {
        case select                 // program select: the 10 programs of a bank
        case param(EditPage)        // an edit page
        case write(dest: Bool)      // WRITE PROGRAM: name, then destination
        case multiSetups            // Multi: 10 setups of a bank
        case multiProgram           // Multi: programs for the selected Synth
        case multiWrite(dest: Bool)
    }

    enum StripField { case level, low, high, transpose }

    static let fieldCols = [5, 12, 19, 26, 33]

    @Published private var storedPage: Page = .select
    /// The page on show. With the Multi mixer up, a Basic page reads as the setup list.
    var page: Page {
        get {
            if m.runningMode == .multi && showMixer {
                switch storedPage { case .select, .param, .write: return .multiSetups; default: break }
            }
            return storedPage
        }
        set { storedPage = newValue }
    }
    @Published var selField: Int?          // 0-4 top row, 5-9 bottom row
    @Published var group = 0               // 0 INT, 1 CART A, 2 CART B
    @Published var bank = 0                // 0-3
    @Published var multiLetter = 0         // A, B, C
    @Published var multiNumber = 0         // 1-4
    @Published var showMixer = true
    @Published var stripField: StripField?
    @Published var writeName: [Character] = Array("      ")
    @Published var cursor = 0
    @Published var message: String?
    private var messageTask: Task<Void, Never>?

    unowned let m: AppModel
    init(model: AppModel) { m = model }

    var multiBank: Int { multiLetter * 4 + multiNumber }

    // MARK: Layout of the edit pages

    struct Slot { let param: Param; let short: String }

    static func slots(_ p: EditPage) -> (label: String, top: [Slot?], bottom: [Slot?]) {
        func s(_ p: Param, _ n: String) -> Slot { Slot(param: p, short: n) }
        switch p {
        case .env(let n):
            return ("ENV\(n + 1)", [s(.env(n, .l1), "L1"), s(.env(n, .l2), "L2"), s(.env(n, .l3), "L3"), s(.env(n, .lv), "LV"), s(.env(n, .t1v), "T1V")],
                    [s(.env(n, .t1), "T1"), s(.env(n, .t2), "T2"), s(.env(n, .t3), "T3"), s(.env(n, .t4), "T4"), s(.env(n, .tk), "TK")])
        case .lfo(let n):
            return ("LFO\(n + 1)", [s(.lfo(n, .freq), "FREQ"), s(.lfo(n, .reset), "RESET"), s(.lfo(n, .human), "HUMAN"), s(.lfo(n, .wave), "WAV"), nil],
                    [s(.lfo(n, .l1), "L1"), s(.lfo(n, .delay), "DLY"), s(.lfo(n, .l2), "L2"), s(.lfo(n, .mod), "MOD"), nil])
        case .osc(let n):
            return ("OSC\(n + 1)", [s(.osc(n, .oct), "OCT"), s(.osc(n, .semi), "SEMI"), s(.osc(n, .fine), "FINE"), s(.osc(n, .wave), "WAV"), nil],
                    [s(.osc(n, .mod1), "M1"), s(.osc(n, .depth1), "DP1"), s(.osc(n, .mod2), "M2"), s(.osc(n, .depth2), "DP2"), nil])
        case .dca(let n):
            return ("DCA\(n + 1)", [s(.osc(n, .level), "LVL"), s(.osc(n, .output), "OUT"), nil, nil, nil],
                    [s(.osc(n, .dmod1), "M1"), s(.osc(n, .ddepth1), "DP1"), s(.osc(n, .dmod2), "M2"), s(.osc(n, .ddepth2), "DP2"), nil])
        case .dca4:
            return ("DCA4", [s(.prog(.final), "FINAL"), s(.prog(.pan), "PAN"), nil, nil, nil],
                    [s(.prog(.panmod), "PMOD"), s(.prog(.pandepth), "PDP"), nil, nil, nil])
        case .filter:
            return ("FILTR", [s(.prog(.freq), "FREQ"), s(.prog(.res), "RES"), s(.prog(.keybd), "KBD"), nil, nil],
                    [s(.prog(.fmod1), "M1"), s(.prog(.fdepth1), "DP1"), s(.prog(.fmod2), "M2"), s(.prog(.fdepth2), "DP2"), nil])
        case .modes:
            return ("MODES", [s(.prog(.sync), "SYNC"), s(.prog(.am), "AM"), s(.prog(.mono), "MONO"), s(.prog(.glide), "GLIDE"), nil],
                    [s(.prog(.vc), "VC"), s(.prog(.envrs), "ENV"), s(.prog(.oscrs), "OSC"), s(.prog(.cyc), "CYC"), nil])
        case .splitLayer:
            return ("SPLIT", [s(.prog(.layer), "LAYER"), s(.prog(.split), "SPLIT"), s(.prog(.splitLayer), "SPLAY"), nil, nil],
                    [s(.prog(.splitKey), "KEY"), nil, nil, nil, nil])
        }
    }

    func slot(_ i: Int) -> Slot? {
        guard case .param(let p) = page else { return nil }
        let l = Self.slots(p)
        return i < 5 ? l.top[i] : l.bottom[i - 5]
    }

    func valueText(_ p: Param) -> String {
        if p == .prog(.res) && m.hiResFilter { return "\(m.edit.resonanceHiRes)" }
        if case .osc(_, .wave) = p {
            let w = m.edit[p]
            return m.store.waveNames[w] ?? (w < ESQ1Program.waveNames.count ? ESQ1Program.waveNames[w] : "\(w)")
        }
        return m.edit.display(p)
    }

    func fieldText(_ s: Slot) -> String {
        let v = valueText(s.param)
        let full = "\(s.short)=\(v)"
        if full.count <= 6 { return full }
        if v.count >= 4 { return String(v.prefix(6)) }
        return String((String(s.short.prefix(max(1, 5 - v.count))) + "=" + v).prefix(6))
    }

    // MARK: Display

    func flash(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { message = nil }
        }
    }

    func lines() -> (VFDLine, VFDLine) {
        var t = VFDLine(), b = VFDLine()
        if !m.ready {
            return Self.wrapped(m.display)
        }
        func names(_ get: (Int) -> String, selected: Int?) {
            for k in 0..<10 {
                var line = k < 5 ? t : b
                line.put(Self.fieldCols[k % 5] + 1, get(k), underline: selected == k)
                if k < 5 { t = line } else { b = line }
            }
        }
        switch page {
        case .select, .write(dest: true):
            let short = ["INT", "CRA", "CRB"][group]
            t.put(0, "\(short)\(group == 0 ? " " : "")\(bank + 1)")
            if case .write = page { b.put(0, "WRITE") } else if m.editIsModified || m.comparing { b.put(0, m.comparing ? "*CMP*" : "*C*") }
            let cur: Int? = m.currentHardwareProgram.flatMap { $0 / 40 == group && ($0 % 40) / 10 == bank ? $0 % 10 : nil }
            names({ k in m.hardware[group]?[bank * 10 + k].trimmedName ?? "------" }, selected: cur)
        case .param(let p):
            let l = Self.slots(p)
            t.put(0, l.label)
            if m.comparing { b.put(0, "*CMP*") } else if m.editIsModified { b.put(0, "*C*") }
            for k in 0..<10 {
                guard let s = k < 5 ? l.top[k] : l.bottom[k - 5] else { continue }
                if k < 5 { t.put(Self.fieldCols[k] + 1, fieldText(s), underline: selField == k) }
                else { b.put(Self.fieldCols[k - 5] + 1, fieldText(s), underline: selField == k) }
            }
        case .write(dest: false), .multiWrite(dest: false):
            t.put(0, page == .write(dest: false) ? "WRITE PROGRAM" : "WRITE MULTI")
            t.put(19, "NAME=")
            for (i, c) in writeName.enumerated() { t.put(26 + i, String(c), underline: i == cursor) }
            b.put(Self.fieldCols[0], "*EXIT*"); b.put(Self.fieldCols[1], "*NEXT*")
            b.put(Self.fieldCols[3] + 1, "LEFT"); b.put(Self.fieldCols[4] + 1, "RIGHT")
        case .multiSetups, .multiWrite(dest: true):
            t.put(0, "MLT" + MultiSetupStore.bankNames[multiBank])
            if case .multiWrite = page { b.put(0, "WRITE") } else if m.multiEdited { b.put(0, m.multiComparing ? "*CMP*" : "*C*") }
            let cur = m.multiIndex / 10 == multiBank ? m.multiIndex % 10 : nil
            names({ k in String(m.store.multi.slots[multiBank * 10 + k].name.prefix(6)) }, selected: cur)
        case .multiProgram:
            t.put(0, "SYN\(m.selectedSynth + 1)")
            b.put(0, ["INT", "CRA", "CRB"][group] + "\(bank + 1)")
            let p = m.multiEdit.synths[m.selectedSynth].program
            let cur: Int? = p / 40 == group && (p % 40) / 10 == bank ? p % 10 : nil
            names({ k in m.hardware[group]?[bank * 10 + k].trimmedName ?? "------" }, selected: cur)
        }
        if let msg = message {
            let w = Self.wrapped(msg)
            t = w.0
            if msg.count > 40 { b = w.1 }
        }
        return (t, b)
    }

    /// A message over the display's two rows, broken between words.
    static func wrapped(_ text: String) -> (VFDLine, VFDLine) {
        guard text.count > 40 else { return (VFDLine(text), VFDLine()) }
        let end = text.index(text.startIndex, offsetBy: 40)
        let cut = text[end] == " " ? end : text[..<end].lastIndex(of: " ") ?? end
        return (VFDLine(String(text[..<cut])), VFDLine(text[cut...].trimmingCharacters(in: .whitespaces)))
    }

    // MARK: Soft keys (0-4 above the display, 5-9 below)

    func softKey(_ k: Int) {
        guard m.ready else { return }
        switch page {
        case .select:
            m.audition(.hardware(group: group, index: bank * 10 + k))
        case .param:
            if slot(k) != nil { selField = k }
        case .write(dest: false), .multiWrite(dest: false):
            switch k {
            case 5: page = page == .write(dest: false) ? .select : .multiSetups
            case 6: page = page == .write(dest: false) ? .write(dest: true) : .multiWrite(dest: true)
            case 8: cursor = max(0, cursor - 1)
            case 9: cursor = min(5, cursor + 1)
            default: break
            }
        case .write(dest: true):
            let r = ProgramRef.hardware(group: group, index: bank * 10 + k)
            let name = String(writeName).trimmingCharacters(in: .whitespaces)
            page = .select
            Task { await m.write(name: name, to: r) }
        case .multiSetups:
            m.loadMultiSetup(multiBank * 10 + k)
        case .multiWrite(dest: true):
            m.writeMulti(to: multiBank * 10 + k, name: String(writeName).trimmingCharacters(in: .whitespaces))
            page = .multiSetups
        case .multiProgram:
            m.multiEdit.synths[m.selectedSynth].program = group * 40 + bank * 10 + k
            m.multiEdit.synths[m.selectedSynth].editBuffer = nil
            m.markMultiEdited(); m.applyMultiPrograms()
        }
    }

    /// Soft keys that do something on this page (lit grey caps).
    func softKeyActive(_ k: Int) -> Bool {
        switch page {
        case .param: return slot(k) != nil
        case .write(dest: false), .multiWrite(dest: false): return [5, 6, 8, 9].contains(k)
        default: return true
        }
    }

    // MARK: Panel buttons

    func openPage(_ p: EditPage) {
        if m.runningMode == .multi && showMixer { showMixer = false }
        if page == .param(p) { selField = nil; page = .select; return }   // a second press goes back
        page = .param(p)
        if selField == nil || slot(selField!) == nil { selField = (0..<10).first { slot($0) != nil } }
    }

    func bankButton(_ b: Int) {
        if m.runningMode == .multi && showMixer {
            multiNumber = b
            if page != .multiProgram, !isMultiWrite { page = .multiSetups }
            if page == .multiProgram { bank = b }
        } else {
            bank = b
            if case .param = page { page = .select }
            if page != .write(dest: true) { page = .select }
        }
    }

    func groupButton(_ g: Int) {
        if m.runningMode == .multi && showMixer {
            if page == .multiProgram { group = g } else { multiLetter = g; if !isMultiWrite { page = .multiSetups } }
        } else {
            guard g == 0 || m.hardware[g] != nil else { flash(g == 1 ? "CART A NOT READ - TURN ON CARTRIDGE DUMP" : "CART B NOT READ - TURN ON CARTRIDGE DUMP"); return }
            group = g
            if page != .write(dest: true) { page = .select }
        }
    }

    /// Another page opens, with the same display and soft keys at its top. A write in progress ends,
    /// so that a soft key there never stores a program by surprise. The Mixer page shows the setups.
    func leavePanel(toMixer: Bool) {
        switch storedPage {
        case .write: page = .select
        case .multiWrite: page = .multiSetups
        default: break
        }
        if toMixer { showMixer = true }
    }

    var isMultiWrite: Bool { if case .multiWrite = page { return true }; return false }

    func writeButton() {
        if m.runningMode == .multi && showMixer {
            if isMultiWrite { page = .multiSetups; return }
            writeName = Array(String(m.multiEdit.name.prefix(6)).uppercased().padding(toLength: 6, withPad: " ", startingAt: 0))
            cursor = 0; page = .multiWrite(dest: false)
        } else {
            if case .write = page { page = .select; return }
            writeName = Array(m.edit.trimmedName.uppercased().padding(toLength: 6, withPad: " ", startingAt: 0))
            cursor = 0; page = .write(dest: false)
            if case .hardware(let g, let i) = m.editOrigin { group = g; bank = i / 10 }
        }
    }

    func compareButton() {
        if m.runningMode == .multi && showMixer { m.toggleMultiCompare() } else { m.toggleCompare() }
    }

    func selectStrip(_ i: Int, field: StripField?) {
        m.selectedSynth = i
        stripField = field
        if field == nil {
            if page == .multiProgram { page = .multiSetups }
            else {
                let p = m.multiEdit.synths[i].program
                group = p / 40; bank = (p % 40) / 10; page = .multiProgram
            }
        }
    }

    // MARK: Data entry

    static let nameChars: [Character] = Array(" ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-+*/#&!?.'")

    func step(_ d: Int) {
        guard m.ready else { return }
        switch page {
        case .param:
            guard let k = selField, let s = slot(k) else { return }
            setParam(s.param, current(s.param) + d)
        case .write(dest: false), .multiWrite(dest: false):
            let i = Self.nameChars.firstIndex(of: writeName[cursor]) ?? 0
            writeName[cursor] = Self.nameChars[(i + d + Self.nameChars.count) % Self.nameChars.count]
        case .select:
            let p = (m.currentHardwareProgram ?? group * 40 + bank * 10) + d
            guard (0..<120).contains(p), m.hardware[p / 40] != nil else { return }
            group = p / 40; bank = (p % 40) / 10
            m.audition(.hardware(group: group, index: p % 40))
        default:
            stepStrip(d)
        }
    }

    private func stepStrip(_ d: Int) {
        guard let f = stripField else { return }
        let i = m.selectedSynth
        switch f {
        case .level: m.multiEdit.synths[i].level = max(0, min(127, m.multiEdit.synths[i].level + d))
        case .low: m.multiEdit.synths[i].splitLow = max(0, min(m.multiEdit.synths[i].splitHigh, m.multiEdit.synths[i].splitLow + d))
        case .high: m.multiEdit.synths[i].splitHigh = max(m.multiEdit.synths[i].splitLow, min(127, m.multiEdit.synths[i].splitHigh + d))
        case .transpose: m.multiEdit.synths[i].transpose = max(-63, min(63, m.multiEdit.synths[i].transpose + d))
        }
        m.markMultiEdited(); m.applyMixerLive()
    }

    func range(_ p: Param) -> ClosedRange<Int> {
        if p == .prog(.res) && m.hiResFilter { return 0...63 }
        if case .osc(_, .wave) = p, !m.hiddenWaves { return 0...31 }
        return p.info.min...p.info.max
    }

    func current(_ p: Param) -> Int { p == .prog(.res) && m.hiResFilter ? m.edit.resonanceHiRes : m.edit[p] }

    func setParam(_ p: Param, _ v: Int) {
        let r = range(p)
        let c = max(r.lowerBound, min(r.upperBound, v))
        if p == .prog(.res) && m.hiResFilter { m.edit.resonanceHiRes = c } else { m.edit[p] = c }
        m.editChanged()
    }

    /// The data entry slider, 0...1, for the selected field.
    var sliderValue: Double? {
        guard case .param = page, let k = selField, let s = slot(k) else { return nil }
        let r = range(s.param)
        return Double(current(s.param) - r.lowerBound) / Double(max(1, r.upperBound - r.lowerBound))
    }

    func setSlider(_ f: Double) {
        guard case .param = page, let k = selField, let s = slot(k) else { return }
        let r = range(s.param)
        setParam(s.param, r.lowerBound + Int((f * Double(r.upperBound - r.lowerBound)).rounded()))
    }

    func toggle(_ p: Param) { setParam(p, m.edit[p] == 0 ? 1 : 0) }
}
