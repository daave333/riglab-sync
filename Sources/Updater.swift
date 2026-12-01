import AppKit
import Foundation

// Sucht auf GitHub nach neueren Releases, lädt RigLab-Sync.zip, ersetzt die App und startet sie neu.

struct ReleaseInfo: Sendable, Equatable {
    var version: String
    var zipURL: URL
    var prerelease: Bool
}

enum UpdateError: LocalizedError {
    case http(Int)
    case noApp
    case translocated
    case notWritable(String)
    case unzip

    var errorDescription: String? {
        switch self {
        case .http(let c): return "GitHub antwortet nicht (HTTP \(c))."
        case .noApp: return "Im Download wurde keine App gefunden."
        case .translocated: return "Bitte RigLab Sync zuerst in den Ordner „Programme“ ziehen und von dort starten."
        case .notWritable(let p): return "Keine Schreibrechte für \(p). Bitte die App manuell ersetzen."
        case .unzip: return "Download konnte nicht entpackt werden."
        }
    }
}

enum Updater {
    static let repo = "daave333/riglab-sync"
    static let assetName = "RigLab-Sync.zip"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// true, wenn a neuer als b ist (1.10.0 > 1.9.3)
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private struct GHAsset: Decodable { let name: String; let browser_download_url: String }
    private struct GHRelease: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [GHAsset]
    }

    /// Neuestes Release mit App-Download, falls neuer als die laufende Version.
    static func check() async throws -> ReleaseInfo? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=15")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("RigLabSync/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw UpdateError.http(h.statusCode) }
        let releases = try JSONDecoder().decode([GHRelease].self, from: data)
        var best: ReleaseInfo?
        for r in releases where !r.draft {
            guard let asset = r.assets.first(where: { $0.name == assetName }),
                  let url = URL(string: asset.browser_download_url) else { continue }
            let v = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
            if best == nil || isNewer(v, than: best!.version) {
                best = ReleaseInfo(version: v, zipURL: url, prerelease: r.prerelease)
            }
        }
        guard let best, isNewer(best.version, than: currentVersion) else { return nil }
        return best
    }

    /// Lädt das Update, bereitet den Austausch vor und beendet die App. Ein Hilfsskript ersetzt
    /// die App, sobald sie beendet ist, und startet die neue Version.
    @MainActor
    static func install(_ release: ReleaseInfo) async throws {
        let target = Bundle.main.bundleURL.standardizedFileURL
        if target.path.contains("/AppTranslocation/") { throw UpdateError.translocated }
        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.notWritable(parent.path)
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("riglab-sync-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let (tmpZip, resp) = try await URLSession.shared.download(from: release.zipURL)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw UpdateError.http(h.statusCode) }
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmpZip, to: zip)

        let unzipDir = work.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, unzipDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError.unzip }

        let items = try FileManager.default.contentsOfDirectory(at: unzipDir, includingPropertiesForKeys: nil)
        guard let newApp = items.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.noApp }

        let pid = ProcessInfo.processInfo.processIdentifier
        let script = work.appendingPathComponent("install.sh")
        let sh = """
        #!/bin/sh
        T=\(shellQuote(target.path))
        N=\(shellQuote(newApp.path))
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf "$T.old"
        if mv "$T" "$T.old" && /usr/bin/ditto "$N" "$T"; then
          rm -rf "$T.old"
        else
          rm -rf "$T"; mv "$T.old" "$T"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$T" 2>/dev/null
        /usr/bin/open "$T"
        rm -rf \(shellQuote(work.path))
        """
        try sh.write(to: script, atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path]
        try p.run()
        NSApp.terminate(nil)
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
