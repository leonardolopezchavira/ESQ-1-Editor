import Foundation

/// Things the app and its plug-ins share: the data folder, MIDI ports and backup retention,
/// and the lock that lets only one of them drive the ESQ-1 at a time.
enum Shared {
    /// True inside the Audio Unit extension.
    static let isPlugin = Bundle.main.bundlePath.hasSuffix(".appex")

    /// The real home folder, also inside the plug-in's sandbox.
    static let realHome: URL = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return URL(fileURLWithPath: String(cString: dir)) }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    static let root: URL = realHome.appendingPathComponent("Library/Application Support/ESQ-1 Editor", isDirectory: true)
    private static var settingsURL: URL { root.appendingPathComponent("shared.json") }

    private static func readAll() -> [String: String] {
        guard let d = try? Data(contentsOf: settingsURL),
              let v = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return v
    }

    static func get(_ key: String) -> String? {
        if let v = readAll()[key] { return v }
        return isPlugin ? nil : UserDefaults.standard.string(forKey: key)   // older app versions
    }

    static func set(_ key: String, _ value: String) {
        var all = readAll(); all[key] = value
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: settingsURL, options: .atomic) }
    }
}

/// "Only one editor at a time": the app and a plug-in each refresh a small file while
/// they own the ESQ-1. Whoever finds a fresh file from the other waits.
@MainActor
final class EditorLock {
    let me: String
    private var timer: DispatchSourceTimer?
    private var url: URL { Shared.root.appendingPathComponent("active.json") }

    init() { me = (Shared.isPlugin ? "plugin:" : "app:") + "\(getpid())" }

    struct Entry: Codable { var owner: String; var time: Date }

    /// The other owner, if it is alive, else nil.
    func otherOwner() -> String? {
        guard let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode(Entry.self, from: d) else { return nil }
        if e.owner == me || Date().timeIntervalSince(e.time) > 5 { return nil }
        return e.owner
    }

    /// Takes the lock if it is free. Returns the blocking owner's kind otherwise.
    func acquire() -> String? {
        if let o = otherOwner() { return o.hasPrefix("plugin") ? "PLUGIN ACTIVE" : "STANDALONE ACTIVE" }
        touch()
        timer?.cancel()
        // a dispatch timer, not a Timer: plug-in processes may not run the main run loop
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.touch() } }
        t.resume()
        timer = t
        return nil
    }

    private func touch() {
        if let d = try? JSONEncoder().encode(Entry(owner: me, time: Date())) { try? d.write(to: url, options: .atomic) }
    }

    func release() {
        timer?.cancel(); timer = nil
        if otherOwner() == nil { try? FileManager.default.removeItem(at: url) }
    }
}
