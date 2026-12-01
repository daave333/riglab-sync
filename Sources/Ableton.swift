import AppKit
import Foundation

// Lädt Ableton Live auf dem Backup-Rechner nach einem Sync neu:
// Live beenden, dann das zuletzt gespeicherte Set aus dem Zielordner wieder öffnen.

enum AbletonError: LocalizedError {
    case noSet
    case stillRunning

    var errorDescription: String? {
        switch self {
        case .noSet: return "Kein Ableton-Set (.als) im Zielordner gefunden."
        case .stillRunning: return "Ableton lässt sich nicht beenden. Wartet ein Dialog auf Bestätigung?"
        }
    }
}

enum AbletonReloader {
    static func runningLive() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            ($0.bundleIdentifier ?? "").lowercased().hasPrefix("com.ableton.live") && !$0.isTerminated
        }
    }

    /// Das zuletzt gespeicherte .als im Ordner. Abletons automatische „Backup“-Ordner werden ignoriert.
    static func newestSet(in root: URL) -> URL? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles]) else { return nil }
        var best: (URL, Date)?
        for case let url as URL in en {
            if url.lastPathComponent == "Backup" { en.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "als",
                  let rv = try? url.resourceValues(forKeys: Set(keys)), rv.isRegularFile == true else { continue }
            let d = rv.contentModificationDate ?? .distantPast
            if best == nil || d > best!.1 { best = (url, d) }
        }
        return best?.0
    }

    /// Gibt das geöffnete Set zurück, oder nil, wenn Live gar nicht lief (dann passiert nichts).
    @MainActor
    static func reload(root: URL, status: @escaping (String) -> Void) async throws -> URL? {
        guard let app = runningLive() else { return nil }
        guard let set = newestSet(in: root) else { throw AbletonError.noSet }
        let appURL = app.bundleURL

        status("Ableton wird beendet …")
        app.terminate()
        let start = Date()
        var hinted = false
        while !app.isTerminated {
            let waited = Date().timeIntervalSince(start)
            if waited > 12, !hinted {
                hinted = true
                status("Ableton wartet – bitte Dialog am Backup bestätigen …")
            }
            if waited > 90 { throw AbletonError.stillRunning }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)

        status("Öffne \(set.deletingPathExtension().lastPathComponent) …")
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let appURL {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                NSWorkspace.shared.open([set], withApplicationAt: appURL, configuration: cfg) { _, err in
                    if let err { cont.resume(throwing: err) } else { cont.resume() }
                }
            }
        } else {
            NSWorkspace.shared.open(set)
        }
        return set
    }
}
