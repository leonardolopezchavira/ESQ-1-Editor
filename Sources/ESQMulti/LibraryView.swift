import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ESQCore

enum LibTab: String, CaseIterable, Identifiable { case banks = "BANKS", tags = "TAGS", folders = "FOLDERS", backups = "BACKUPS"; var id: String { rawValue } }

/// A bank as shown in the browser, from any source.
struct BankView: Identifiable {
    let id: String
    let name: String
    let programs: [ESQ1Program]
    let ref: (Int) -> ProgramRef
    let kind: Kind
    enum Kind { case hardware(Int), library(UUID), folder, backup }
    var editable: Bool { if case .folder = kind { return false }; if case .backup = kind { return false }; return true }
}

struct LibraryView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var store: LibraryStore
    var onEdit: () -> Void

    @StateObject private var ui = LibraryViewUI()
    var hardwareBanks: [BankView] {
        (0..<3).compactMap { g in
            guard let p = m.hardware[g] else { return nil }
            return BankView(id: "hw\(g)", name: ProgramLocation.groups[g], programs: p,
                            ref: { .hardware(group: g, index: $0) }, kind: .hardware(g))
        }
    }
    var libraryBanks: [BankView] {
        store.banks.map { b in BankView(id: b.id.uuidString, name: b.name, programs: b.programs, ref: { .library(bank: b.id, index: $0) }, kind: .library(b.id)) }
    }
    var folderBanks: [BankView] {
        store.folderBanks.map { f in BankView(id: f.id, name: f.name, programs: f.programs, ref: { .folder(id: f.id, index: $0) }, kind: .folder) }
    }
    var backupBanks: [BankView] {
        store.backups.filter { $0.isSequence == ui.showSequenceBackups }.map { b in
            BankView(id: b.id, name: "\(b.date.formatted(date: .abbreviated, time: .shortened)) \(b.kind)",
                     programs: b.isSequence ? [] : store.programs(of: b), ref: { .backup(id: b.id, index: $0) }, kind: .backup)
        }
    }

    var visibleBanks: [BankView] {
        switch ui.tab {
        case .banks: return hardwareBanks + libraryBanks
        case .folders: return folderBanks
        case .backups: return backupBanks
        case .tags: return []
        }
    }
    var currentBank: BankView? { visibleBanks.first { $0.id == ui.selectedBank } ?? visibleBanks.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                KeyRow(selection: $ui.tab, options: LibTab.allCases.map { ($0, $0.rawValue.capitalized) })
                    .onChange(of: ui.tab) { old, new in
                        if old == .backups && new == .backups { ui.showSequenceBackups.toggle() }
                        ui.selectedBank = nil; ui.selectedSlot = nil
                    }
                if ui.tab == .backups {
                    Toggle("Sequence backups", isOn: $ui.showSequenceBackups).padding(.leading, 10)
                }
                Spacer()
                tabMenu
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Groove()
            if ui.tab == .tags { tagsList } else {
                GeometryReader { g in      // the bank list gives way first, so the ten soft-key columns always fit
                    HStack(spacing: 0) {
                        bankList.frame(width: max(170, min(270, g.size.width - 600)))
                        Face.groove.frame(width: 2)
                        Face.edge.opacity(0.28).frame(width: 1)
                        programGrid.frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .sheet(item: Binding(get: { ui.writeTarget.map { WriteRef(ref: $0) } }, set: { ui.writeTarget = $0?.ref })) { w in
            VStack(alignment: .leading, spacing: 12) {
                PageHeading("Write edit buffer to \(m.label(w.ref))")
                TextField("Name (6 characters)", text: $ui.writeName).displayField().frame(width: 200)
                    .onChange(of: ui.writeName) { _, v in if v.count > 6 { ui.writeName = String(v.prefix(6)) } }
                HStack {
                    Button("Cancel") { ui.writeTarget = nil }
                    Button("Write") { let r = w.ref; ui.writeTarget = nil; Task { await m.write(name: ui.writeName, to: r) } }
                        .keyboardShortcut(.defaultAction).buttonStyle(PanelButtonStyle(bone: true))
                }
            }.frame(minWidth: 280, alignment: .leading).sheetLook()
        }
    }

    struct WriteRef: Identifiable { let ref: ProgramRef; var id: String { "\(ref)" } }

    // MARK: Menus

    @ViewBuilder var tabMenu: some View {
        switch ui.tab {
        case .banks:
            Menu {
                Button("New Bank") { let b = store.addBank(name: "NEW BANK", programs: []); ui.selectedBank = b.id.uuidString }
                Button("Import .syx…") { importSyx() }
                if let b = currentBank {
                    Button("Export “\(b.name)” as .syx…") { exportBank(b) }
                    Button("Copy Whole Bank") { m.clip = .bank(b.programs, b.name) }
                    Button("Duplicate into Library") { store.addBank(name: b.name, programs: b.programs) }
                    if case .library(let id) = b.kind {
                        Button("Paste Whole Bank Here") { Task { await m.paste(at: .library(bank: id, index: 0)) } }.disabled(!isBankClip)
                        Button("Rename…") { ui.renaming = id; ui.renameText = b.name }
                        Button("Write Bank to ESQ-1 Internal") { Task { m.clip = .bank(b.programs, b.name); await m.paste(at: .hardware(group: 0, index: 0)) } }
                        Divider()
                        Button("Delete Bank", role: .destructive) { store.banks.removeAll { $0.id == id }; store.save() }
                    }
                    if case .hardware(0) = b.kind {
                        Button("Paste Whole Bank into Internal") { Task { await m.paste(at: .hardware(group: 0, index: 0)) } }.disabled(!isBankClip)
                    }
                }
            } label: { menuLabel("Bank") }.menuKey()
        case .folders:
            Menu {
                Button("Add Folder…") { addFolder() }
                ForEach(store.folders, id: \.self) { f in
                    Menu(f.lastPathComponent) {
                        Button("Locate in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                        Button("Remove", role: .destructive) { store.removeFolder(f) }
                    }
                }
                Button("Rescan") { store.rescanFolders() }
            } label: { menuLabel("Folders") }.menuKey()
        case .backups:
            Menu {
                if let b = currentBank, let e = store.backups.first(where: { $0.id == b.id }) {
                    Button("Export…") { exportBackup(e) }
                    if !e.isSequence {
                        Button("Write to ESQ-1 Internal") { Task { m.clip = .bank(b.programs, b.name); await m.paste(at: .hardware(group: 0, index: 0)) } }
                        Button("Import into Library") { store.addBank(name: e.kind + " " + e.date.formatted(date: .numeric, time: .omitted), programs: b.programs) }
                    }
                }
                Button("Show Backups Folder") { NSWorkspace.shared.open(store.backupDir) }
            } label: { menuLabel("Backup") }.menuKey()
        case .tags: EmptyView()
        }
    }

    func menuLabel(_ t: String) -> some View {
        HStack(spacing: 8) { Text(t); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Face.quiet) }
    }

    var isBankClip: Bool { if case .bank = m.clip { return true }; return false }

    // MARK: Bank list

    var bankList: some View {
        PanelList(items: visibleBanks, selection: currentBank?.id, select: { ui.selectedBank = $0.id; ui.selectedSlot = nil }) { b in
            HStack(spacing: 9) {
                Image(systemName: icon(b.kind)).font(.system(size: 12)).foregroundStyle(Face.quiet).frame(width: 18)
                if case .library(let id) = b.kind, ui.renaming == id {
                    TextField("", text: $ui.renameText, onCommit: {
                        if let i = store.banks.firstIndex(where: { $0.id == id }) { store.banks[i].name = String(ui.renameText.prefix(16)); store.save() }
                        ui.renaming = nil
                    }).displayField()
                } else {
                    Text(b.name).lineLimit(1).help(b.name)
                }
            }
        }
    }

    func icon(_ k: BankView.Kind) -> String {
        switch k {
        case .hardware(0): return "pianokeys"
        case .hardware: return "sdcard"
        case .library: return "folder"
        case .folder: return "externaldrive"
        case .backup: return "clock.arrow.circlepath"
        }
    }

    // MARK: Program grid (4 banks of 10, as on the ESQ-1)

    var programGrid: some View {
        Group {
            if let b = currentBank, !b.programs.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(0..<((b.programs.count + 9) / 10), id: \.self) { row in
                            HStack(spacing: 6) {
                                Text("\(row + 1)").foregroundStyle(Face.quiet).frame(width: 14)
                                ForEach(0..<10, id: \.self) { col in
                                    let i = row * 10 + col
                                    if i < b.programs.count { cell(b, i) }
                                }
                            }
                        }
                    }.padding(14)
                }
                .onKeyPress(.rightArrow) { step(b, 1) }
                .onKeyPress(.leftArrow) { step(b, -1) }
                .onKeyPress(.downArrow) { step(b, 10) }
                .onKeyPress(.upArrow) { step(b, -10) }
                .focusable()
            } else if currentBank != nil {
                Text("Sequence backup: use Backup ▸ Export to save it as .syx.").foregroundStyle(Face.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(emptyText).foregroundStyle(Face.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    var emptyText: String {
        switch ui.tab {
        case .folders: return "Add a folder of .syx files with Folders ▸ Add Folder."
        case .backups: return "Backups appear here after each startup."
        default: return "Waiting for the ESQ-1…"
        }
    }
    func step(_ b: BankView, _ d: Int) -> KeyPress.Result {
        let n = max(0, min(b.programs.count - 1, (ui.selectedSlot ?? -1) + d))
        ui.selectedSlot = n
        // rapid presses only send the last program
        ui.auditionTask?.cancel()
        ui.auditionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            if !Task.isCancelled { m.audition(b.ref(n)) }
        }
        return .handled
    }

    func cell(_ b: BankView, _ i: Int) -> some View {
        let p = b.programs[i]
        let r = b.ref(i)
        let selected = ui.selectedSlot == i
        let playing: Bool = { if case .hardware(let g, let idx) = r { return m.currentHardwareProgram == g * 40 + idx }; return false }()
        return VStack(spacing: 0) {
            Text(p.trimmedName.isEmpty ? "------" : p.trimmedName).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(playing ? Face.yellow : Face.vfd)
            Text(p.tag == .none ? " " : p.tag.title).font(PanelAssets.small).foregroundStyle(Face.vfdQuiet)
        }
        .frame(minWidth: 44, maxWidth: 76, minHeight: 46, maxHeight: 46)
        .background(Glass())
        .overlay(alignment: .bottom) { if selected { RedBar(height: 3).padding(.horizontal, 6).padding(.bottom, 3) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { m.audition(r); onEdit() }
        .onTapGesture { ui.selectedSlot = i; m.audition(r) }
        .contextMenu {
            Button("Edit") { m.audition(r); onEdit() }
            Button("Copy") { m.clip = .program(p) }
            if b.editable {
                Button("Paste") { Task { await m.paste(at: r) } }.disabled(!isProgramClip)
                Button("Write Edit Buffer Here…") { ui.writeName = m.edit.trimmedName; ui.writeTarget = r }
                Menu("Tag") {
                    ForEach(ProgramTag.allCases.dropFirst()) { t in
                        Button((p.tag == t ? "✓ " : "") + t.label) { Task { await m.setTag(t, at: r) } }
                    }
                }
            }
            Button("Export Program as .syx…") { exportProgram(p) }
        }
        .help(m.label(r))
    }

    var isProgramClip: Bool { if case .program = m.clip { return true }; return false }

    // MARK: Tags ui.tab

    var tagsList: some View {
        let all: [(ProgramRef, ESQ1Program, String)] = (hardwareBanks + libraryBanks).flatMap { b in
            b.programs.indices.map { (b.ref($0), b.programs[$0], b.name) }
        }
        let filtered = all.filter { ui.tagFilter == nil || $0.1.tag == ui.tagFilter }
            .sorted { $0.1.trimmedName < $1.1.trimmedName }
        return VStack(alignment: .leading) {
            HStack {
                ForEach(ProgramTag.allCases) { t in
                    Button(t.title) { ui.tagFilter = (ui.tagFilter == t) ? nil : t }
                        .buttonStyle(PanelButtonStyle(on: ui.tagFilter == t))
                }
            }.padding(.horizontal, 14).padding(.vertical, 6)
            ScrollView { LazyVStack(spacing: 0) { ForEach(filtered, id: \.0) { item in
                HStack {
                    Text(item.1.trimmedName).foregroundStyle(Face.vfd).frame(width: 90, alignment: .leading)
                    Text(item.1.tag == .none ? "" : item.1.tag.title).frame(width: 60, alignment: .leading)
                    Text(item.2).foregroundStyle(Face.quiet)
                    Spacer()
                    Button("Edit") { m.audition(item.0); onEdit() }.buttonStyle(PanelButtonStyle(small: true))
                }
                .padding(.horizontal, 12).frame(height: 32)
                .contentShape(Rectangle())
                .onTapGesture { m.audition(item.0) }
                Face.vfd.opacity(0.1).frame(height: 1)
            } }.padding(.vertical, 4) }
            .background(Glass()).padding([.horizontal, .bottom], 14)
        }.padding(.top, 8)
    }

    // MARK: Files

    func importSyx() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data, .data]
        guard p.runModal() == .OK else { return }
        var n = 0
        for u in p.urls { n += store.importSyx(u) }
        m.display = "IMPORTED \(n) PROGRAMS"
    }

    func exportBank(_ b: BankView) {
        save(name: "\(b.name).syx", data: Data(ESQ1Bank(name: b.name, programs: b.programs).allProgramDump(channel: 1)))
    }
    func exportProgram(_ p: ESQ1Program) { save(name: "\(p.trimmedName).syx", data: Data(SyxFile.singleProgram(p, channel: 1))) }
    func exportBackup(_ e: BackupEntry) { if let d = try? Data(contentsOf: e.url) { save(name: e.url.lastPathComponent, data: d) } }

    func save(name: String, data: Data) {
        let p = NSSavePanel(); p.nameFieldStringValue = name
        p.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data]
        if p.runModal() == .OK, let u = p.url { try? data.write(to: u) }
    }

    func addFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        if p.runModal() == .OK, let u = p.url { store.addFolder(u) }
    }
}

final class LibraryViewUI: ObservableObject {
    @Published var selectedBank: String? = nil
    @Published var selectedSlot: Int? = nil
    @Published var tagFilter: ProgramTag? = nil
    @Published var renaming: UUID? = nil
    @Published var writeTarget: ProgramRef? = nil
    @Published var auditionTask: Task<Void, Never>? = nil
    @Published var tab : LibTab = .banks
    @Published var showSequenceBackups = false
    @Published var renameText = ""
    @Published var writeName = ""
}

private extension View {
    /// A menu that looks like a key.
    func menuKey() -> some View { menuStyle(.button).menuIndicator(.hidden).buttonStyle(PanelButtonStyle()).fixedSize() }
}
