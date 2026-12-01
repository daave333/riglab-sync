import Foundation
import Network

// MARK: - Protokoll
//
// RigLab Sync spricht ein einfaches Protokoll über TCP (Bonjour-Dienst _riglabsync._tcp):
// jede Nachricht = 4 Byte Länge (Big Endian) + JSON. Dateiinhalte folgen roh nach einer "file"-Nachricht.
//
//  A → B  hello     {name}
//  A → B  manifest  {files:[{p,s,m}]}
//  B → A  need      {need:[p]}            (oder error {text})
//  A → B  file      {file:{p,s,m}} + s Bytes   (für jede benötigte Datei)
//  A → B  done
//  B → A  ok                              (oder error {text})

let serviceType = "_riglabsync._tcp"
let protocolVersion = 1
let chunkSize = 1 << 20 // 1 MB

enum SyncError: LocalizedError {
    case closed
    case protocolError(String)
    case remote(String)
    case badPath(String)

    var errorDescription: String? {
        switch self {
        case .closed: return "Verbindung getrennt"
        case .protocolError(let s): return "Protokollfehler: \(s)"
        case .remote(let s): return s
        case .badPath(let p): return "Ungültiger Pfad: \(p)"
        }
    }
}

struct FileEntry: Codable, Hashable, Sendable {
    var p: String   // relativer Pfad
    var s: Int64    // Größe in Bytes
    var m: Double   // Änderungsdatum (Unix-Zeit)
}

struct Msg: Codable, Sendable {
    var t: String
    var v: Int? = nil
    var name: String? = nil
    var files: [FileEntry]? = nil
    var need: [String]? = nil
    var file: FileEntry? = nil
    var text: String? = nil
}

final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ block: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { block() }
    }
}

final class Wire: @unchecked Sendable {
    let conn: NWConnection
    private let queue = DispatchQueue(label: "systems.riglab.sync.wire")

    init(_ conn: NWConnection) { self.conn = conn }

    func start(timeout: TimeInterval = 8) async throws {
        let once = Once()
        let conn = self.conn
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { cont.resume() }
                case .failed(let e), .waiting(let e):
                    once.run { cont.resume(throwing: e) }
                case .cancelled:
                    once.run { cont.resume(throwing: SyncError.closed) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                once.run {
                    conn.cancel()
                    cont.resume(throwing: SyncError.remote("Backup-Rechner antwortet nicht"))
                }
            }
        }
    }

    func send(_ data: Data) async throws {
        let conn = self.conn
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }

    func receive(_ n: Int) async throws -> Data {
        if n == 0 { return Data() }
        let conn = self.conn
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            conn.receive(minimumIncompleteLength: n, maximumLength: n) { data, _, _, err in
                if let err { cont.resume(throwing: err); return }
                if let data, data.count == n { cont.resume(returning: data); return }
                cont.resume(throwing: SyncError.closed)
            }
        }
    }

    func sendMsg(_ msg: Msg) async throws {
        let body = try JSONEncoder().encode(msg)
        var len = UInt32(body.count).bigEndian
        var data = Data(bytes: &len, count: 4)
        data.append(body)
        try await send(data)
    }

    func recvMsg() async throws -> Msg {
        let head = try await receive(4)
        let len = head.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard len > 0, len < 256 << 20 else { throw SyncError.protocolError("Nachricht zu groß") }
        let body = try await receive(Int(len))
        return try JSONDecoder().decode(Msg.self, from: body)
    }

    func close() { conn.cancel() }
}

func syncParameters() -> NWParameters {
    let p = NWParameters.tcp
    if let tcp = p.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
        tcp.noDelay = true
        tcp.enableKeepalive = true
    }
    return p
}

// MARK: - Ordner scannen

enum FolderScanner {
    static func isIgnored(_ name: String) -> Bool {
        name == ".DS_Store" || name.hasPrefix("._") || name.hasSuffix(".riglabsync")
    }

    static func scan(_ root: URL) throws -> [FileEntry] {
        let fm = FileManager.default
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let en = fm.enumerator(at: URL(fileURLWithPath: base), includingPropertiesForKeys: keys) else {
            throw SyncError.remote("Ordner nicht lesbar: \(root.path)")
        }
        var out: [FileEntry] = []
        for case let url as URL in en {
            let name = url.lastPathComponent
            if isIgnored(name) { continue }
            let rv = try url.resourceValues(forKeys: Set(keys))
            guard rv.isRegularFile == true else { continue }
            let full = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard full.hasPrefix(prefix) else { continue }
            let rel = String(full.dropFirst(prefix.count))
            out.append(FileEntry(p: rel,
                                 s: Int64(rv.fileSize ?? 0),
                                 m: rv.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        return out
    }

    static func validate(_ rel: String) throws {
        let comps = rel.split(separator: "/", omittingEmptySubsequences: false)
        if rel.isEmpty || rel.hasPrefix("/") || comps.contains("..") || comps.contains("") {
            throw SyncError.badPath(rel)
        }
    }
}

// MARK: - Sender (Rechner A)

struct PushResult: Sendable {
    var files: Int
    var bytes: Int64
    var remoteReload: Bool
}

enum Sender {
    static func push(root: URL,
                     endpoint: NWEndpoint,
                     myName: String,
                     progress: @escaping @Sendable (Int64, Int64, String) -> Void) async throws -> PushResult {
        let files = try FolderScanner.scan(root)
        let wire = Wire(NWConnection(to: endpoint, using: syncParameters()))
        try await wire.start()
        defer { wire.close() }

        try await wire.sendMsg(Msg(t: "hello", v: protocolVersion, name: myName))
        try await wire.sendMsg(Msg(t: "manifest", files: files))

        let reply = try await wire.recvMsg()
        if reply.t == "error" { throw SyncError.remote(reply.text ?? "Fehler am Backup-Rechner") }
        guard reply.t == "need", let need = reply.need else { throw SyncError.protocolError("need erwartet") }

        let byPath = Dictionary(files.map { ($0.p, $0) }, uniquingKeysWith: { a, _ in a })
        let todo = need.compactMap { byPath[$0] }
        let total = todo.reduce(Int64(0)) { $0 + $1.s }
        var done: Int64 = 0
        var lastReport = Date.distantPast
        progress(0, total, "")

        for f in todo {
            try await wire.sendMsg(Msg(t: "file", file: f))
            let fh = try FileHandle(forReadingFrom: root.appendingPathComponent(f.p))
            defer { try? fh.close() }
            var remaining = f.s
            while remaining > 0 {
                let chunk = try fh.read(upToCount: Int(min(remaining, Int64(chunkSize)))) ?? Data()
                if chunk.isEmpty {
                    throw SyncError.remote("Datei hat sich während des Syncs geändert: \(f.p)")
                }
                try await wire.send(chunk)
                remaining -= Int64(chunk.count)
                done += Int64(chunk.count)
                if Date().timeIntervalSince(lastReport) > 0.1 {
                    lastReport = Date()
                    progress(done, total, f.p)
                }
            }
        }
        progress(total, total, "")

        try await wire.sendMsg(Msg(t: "done"))
        let fin = try await wire.recvMsg()
        if fin.t == "error" { throw SyncError.remote(fin.text ?? "Fehler am Backup-Rechner") }
        return PushResult(files: todo.count, bytes: total, remoteReload: fin.text == "reload")
    }
}

// MARK: - Empfänger (Rechner B)

enum ReceiverEvent: Sendable {
    case started(peer: String, files: Int, bytes: Int64)
    case progress(done: Int64, total: Int64, file: String)
    case finished(peer: String, files: Int, bytes: Int64)
    case failed(peer: String, message: String)
}

enum Receiver {
    static func handle(_ conn: NWConnection,
                       root: URL?,
                       reloadAbleton: Bool,
                       onEvent: @escaping @Sendable (ReceiverEvent) -> Void) async {
        let wire = Wire(conn)
        var peer = "Rechner A"
        do {
            try await wire.start()
            let hello = try await wire.recvMsg()
            guard hello.t == "hello" else { throw SyncError.protocolError("hello erwartet") }
            peer = hello.name ?? peer

            let manifest = try await wire.recvMsg()
            guard manifest.t == "manifest", let files = manifest.files else {
                throw SyncError.protocolError("manifest erwartet")
            }
            guard let root else {
                throw SyncError.remote("Am Backup-Rechner ist noch kein Ordner gewählt.")
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let local = Dictionary(try FolderScanner.scan(root).map { ($0.p, $0) },
                                   uniquingKeysWith: { a, _ in a })
            var need: [String] = []
            var total: Int64 = 0
            for f in files {
                try FolderScanner.validate(f.p)
                if let l = local[f.p], l.s == f.s, abs(l.m - f.m) < 1.0 { continue }
                need.append(f.p)
                total += f.s
            }
            try await wire.sendMsg(Msg(t: "need", need: need))
            onEvent(.started(peer: peer, files: need.count, bytes: total))

            let wanted = Set(need)
            var done: Int64 = 0
            var lastReport = Date.distantPast
            while true {
                let msg = try await wire.recvMsg()
                if msg.t == "done" { break }
                guard msg.t == "file", let f = msg.file else { throw SyncError.protocolError("file erwartet") }
                try FolderScanner.validate(f.p)
                guard wanted.contains(f.p) else { throw SyncError.protocolError("unerwartete Datei \(f.p)") }

                let dest = root.appendingPathComponent(f.p)
                let dir = dest.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let tmp = dir.appendingPathComponent("." + dest.lastPathComponent + ".riglabsync")
                FileManager.default.createFile(atPath: tmp.path, contents: nil)
                let fh = try FileHandle(forWritingTo: tmp)
                var remaining = f.s
                do {
                    while remaining > 0 {
                        let n = Int(min(remaining, Int64(chunkSize)))
                        let d = try await wire.receive(n)
                        try fh.write(contentsOf: d)
                        remaining -= Int64(n)
                        done += Int64(n)
                        if Date().timeIntervalSince(lastReport) > 0.1 {
                            lastReport = Date()
                            onEvent(.progress(done: done, total: total, file: f.p))
                        }
                    }
                    try fh.close()
                } catch {
                    try? fh.close()
                    try? FileManager.default.removeItem(at: tmp)
                    throw error
                }
                if FileManager.default.fileExists(atPath: dest.path) {
                    _ = try FileManager.default.replaceItemAt(dest, withItemAt: tmp)
                } else {
                    try FileManager.default.moveItem(at: tmp, to: dest)
                }
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: f.m)], ofItemAtPath: dest.path)
            }
            try await wire.sendMsg(Msg(t: "ok", text: (reloadAbleton && !need.isEmpty) ? "reload" : nil))
            onEvent(.finished(peer: peer, files: need.count, bytes: total))
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            try? await wire.sendMsg(Msg(t: "error", text: text))
            onEvent(.failed(peer: peer, message: text))
        }
        wire.close()
    }
}
