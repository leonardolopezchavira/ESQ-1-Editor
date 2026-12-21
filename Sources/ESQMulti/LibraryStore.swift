import Foundation
import ESQCore

struct LibraryBank: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var programs: [ESQ1Program]
}

struct FolderBank: Identifiable, Equatable {
    var id: String { url.path + "#\(index)" }
    let url: URL
    let index: Int          // bank number inside the file
    let name: String
    let programs: [ESQ1Program]
}

struct BackupEntry: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let date: Date
    let kind: String        // INT, CART A, CART B, SEQ25, SEQ30
    var isSequence: Bool { kind.hasPrefix("SEQ") }
}

/// Everything the app keeps on disk, under ~/Library/Application Support/ESQ Multi.
@MainActor
final class LibraryStore: ObservableObject {
    @Published var banks: [LibraryBank] = []
    @Published var folders: [URL] = []
    @Published var folderBanks: [FolderBank] = []
    @Published var backups: [BackupEntry] = []
    @Published var multi = MultiSetupStore()
    @Published var waveNames: [Int: String] = [:]

    let root: URL
    var backupDir: URL { root.appendingPathComponent("Backups", isDirectory: true) }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("ESQ Multi", isDirectory: true)
        try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        load()
    }

    // MARK: Persistence

    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }

    func load() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: url("library.json")), let b = try? dec.decode([LibraryBank].self, from: d) { banks = b }
        if let d = try? Data(contentsOf: url("multi.json")), let m = try? dec.decode(MultiSetupStore.self, from: d) { multi = m }
        if let d = try? Data(contentsOf: url("folders.json")), let f = try? dec.decode([String].self, from: d) {
            folders = f.map { URL(fileURLWithPath: $0) }
        }
        if let d = try? Data(contentsOf: url("waves.json")), let w = try? dec.decode([Int: String].self, from: d) { waveNames = w }
        rescanFolders()
        rescanBackups()
    }

    func save() {
        let enc = JSONEncoder()
        try? enc.encode(banks).write(to: url("library.json"), options: .atomic)
        try? enc.encode(multi).write(to: url("multi.json"), options: .atomic)
        try? enc.encode(folders.map(\.path)).write(to: url("folders.json"), options: .atomic)
        try? enc.encode(waveNames).write(to: url("waves.json"), options: .atomic)
    }

    // MARK: Library banks

    func uniqueName(_ base: String) -> String {
        let b = String(base.prefix(16))
        if !banks.contains(where: { $0.name == b }) { return b }
        var n = 2
        while banks.contains(where: { $0.name == "\(b.prefix(13)) \(n)" }) { n += 1 }
        return "\(b.prefix(13)) \(n)"
    }

    @discardableResult
    func addBank(name: String, programs: [ESQ1Program]) -> LibraryBank {
        var p = Array(programs.prefix(40))
        while p.count < 40 { p.append(.initProgram()) }
        let b = LibraryBank(name: uniqueName(name), programs: p)
        banks.append(b); save()
        return b
    }

    /// Imports a .syx: every 40 programs become a bank (a short file becomes one padded bank).
    func importSyx(_ url: URL) -> Int {
        guard let d = try? Data(contentsOf: url) else { return 0 }
        let progs = SyxFile.programs(in: [UInt8](d))
        guard !progs.isEmpty else { return 0 }
        let base = url.deletingPathExtension().lastPathComponent
        let chunks = stride(from: 0, to: progs.count, by: 40).map { Array(progs[$0..<min($0 + 40, progs.count)]) }
        for (i, c) in chunks.enumerated() { addBank(name: chunks.count > 1 ? "\(base.prefix(12)) \(i + 1)" : base, programs: c) }
        return progs.count
    }

    // MARK: Folders (read in place)

    func addFolder(_ u: URL) { if !folders.contains(u) { folders.append(u); save(); rescanFolders() } }
    func removeFolder(_ u: URL) { folders.removeAll { $0 == u }; save(); rescanFolders() }

    func rescanFolders() {
        var out = [FolderBank]()
        for f in folders {
            let files = (FileManager.default.enumerator(at: f, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                .filter { $0.pathExtension.lowercased() == "syx" }
                .sorted { $0.path < $1.path }
            for file in files {
                guard let d = try? Data(contentsOf: file) else { continue }
                let progs = SyxFile.programs(in: [UInt8](d))
                guard !progs.isEmpty else { continue }
                let chunks = stride(from: 0, to: progs.count, by: 40).map { Array(progs[$0..<min($0 + 40, progs.count)]) }
                for (i, c) in chunks.enumerated() {
                    let n = file.deletingPathExtension().lastPathComponent
                    out.append(FolderBank(url: file, index: i, name: chunks.count > 1 ? "\(n) \(i + 1)" : n, programs: c))
                }
            }
        }
        folderBanks = out
    }

    // MARK: Backups

    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    /// Saves raw received SysEx as a backup file; `date` lets cartridge backups share Internal's timestamp.
    @discardableResult
    func writeBackup(kind: String, bytes: [UInt8], date: Date) -> URL? {
        let name = "\(Self.stamp.string(from: date)) \(kind).syx"
        let u = backupDir.appendingPathComponent(name)
        do { try Data(bytes).write(to: u, options: .atomic) } catch { return nil }
        rescanBackups()
        return u
    }

    func rescanBackups() {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)) ?? []
        backups = files.filter { $0.pathExtension == "syx" }.compactMap { u in
            let n = u.deletingPathExtension().lastPathComponent
            guard n.count > 20, let d = Self.stamp.date(from: String(n.prefix(19))) else { return nil }
            return BackupEntry(url: u, date: d, kind: String(n.dropFirst(20)))
        }.sorted { $0.date > $1.date }
    }

    func programs(of b: BackupEntry) -> [ESQ1Program] {
        guard let d = try? Data(contentsOf: b.url) else { return [] }
        return SyxFile.programs(in: [UInt8](d))
    }

    /// Deletes backups older than `days`, always keeping the newest of each kind.
    func applyRetention(days: Int) {
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        var newest = Set<String>()
        for b in backups { // sorted newest first
            if !newest.contains(b.kind) { newest.insert(b.kind); continue }
            if b.date < cutoff { try? FileManager.default.removeItem(at: b.url) }
        }
        rescanBackups()
    }

    // MARK: Workspace

    struct Workspace: Codable {
        var version = 1
        var banks: [LibraryBank]
        var multi: MultiSetupStore
        var folders: [String]
        var waveNames: [Int: String]
        var backups: [String: Data]        // file name -> bytes
        var editBuffer: ESQ1Program?
        var settings: [String: String]
    }

    func makeWorkspace(editBuffer: ESQ1Program?, settings: [String: String]) -> Data? {
        var bk = [String: Data]()
        for b in backups { bk[b.url.lastPathComponent] = try? Data(contentsOf: b.url) }
        let w = Workspace(banks: banks, multi: multi, folders: folders.map(\.path), waveNames: waveNames,
                          backups: bk, editBuffer: editBuffer, settings: settings)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        return try? enc.encode(w)
    }

    func applyWorkspace(_ w: Workspace) {
        banks = w.banks; multi = w.multi
        folders = w.folders.map { URL(fileURLWithPath: $0) }
        waveNames = w.waveNames
        for (name, data) in w.backups { try? data.write(to: backupDir.appendingPathComponent(name)) }
        save(); rescanFolders(); rescanBackups()
    }
}
