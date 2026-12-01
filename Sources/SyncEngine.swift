import AppKit
import Foundation
import Network
import ServiceManagement

struct Peer: Identifiable, Hashable {
    let name: String
    let endpoint: NWEndpoint
    var id: String { name }
}

@MainActor
final class SyncEngine: ObservableObject {
    enum Role: String { case a, b }

    @Published var role: Role {
        didSet {
            guard oldValue != role else { return }
            UserDefaults.standard.set(role.rawValue, forKey: "role")
            applyRole()
        }
    }
    @Published var folder: URL? {
        didSet { UserDefaults.standard.set(folder?.path, forKey: "folder") }
    }
    @Published var peers: [Peer] = []
    @Published var selectedPeerName: String? {
        didSet { UserDefaults.standard.set(selectedPeerName, forKey: "peer") }
    }
    @Published var isBusy = false
    @Published var blink = false
    @Published var progress: Double = 0
    @Published var detail = ""
    @Published var lastResult: String? {
        didSet { UserDefaults.standard.set(lastResult, forKey: "lastResult") }
    }
    @Published var errorText: String?
    @Published var listening = false
    @Published var launchAtLogin = false
    @Published var reloadAbleton: Bool {
        didSet { UserDefaults.standard.set(reloadAbleton, forKey: "reloadAbleton") }
    }
    @Published var isReloading = false

    enum UpdateState: Equatable { case idle, checking, upToDate, available(ReleaseInfo), installing, failed(String) }
    @Published var updateState: UpdateState = .idle
    let appVersion = Updater.currentVersion

    let myName: String = Host.current().localizedName ?? "Mac"

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var blinkTimer: Timer?
    private var updateTimer: Timer?

    init() {
        let d = UserDefaults.standard
        role = Role(rawValue: d.string(forKey: "role") ?? "a") ?? .a
        if let p = d.string(forKey: "folder") { folder = URL(fileURLWithPath: p) }
        selectedPeerName = d.string(forKey: "peer")
        lastResult = d.string(forKey: "lastResult")
        launchAtLogin = SMAppService.mainApp.status == .enabled
        reloadAbleton = d.object(forKey: "reloadAbleton") as? Bool ?? true
        applyRole()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self?.checkForUpdates(silent: true)
        }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkForUpdates(silent: true) }
        }
    }

    // MARK: Rolle

    private func applyRole() {
        listener?.cancel(); listener = nil; listening = false
        browser?.cancel(); browser = nil; peers = []
        errorText = nil
        switch role {
        case .a: startBrowser()
        case .b: startListener()
        }
    }

    private func startListener() {
        do {
            let l = try NWListener(using: syncParameters())
            l.service = NWListener.Service(name: myName, type: serviceType)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: self.listening = true
                    case .failed(let e):
                        self.listening = false
                        self.errorText = "Empfang nicht möglich: \(e.localizedDescription)"
                    case .cancelled: self.listening = false
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in self?.accept(conn) }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            errorText = "Empfang nicht möglich: \(error.localizedDescription)"
        }
    }

    private func startBrowser() {
        let b = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: syncParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let found: [Peer] = results.compactMap { r in
                if case let .service(name, _, _, _) = r.endpoint { return Peer(name: name, endpoint: r.endpoint) }
                return nil
            }
            Task { @MainActor in self?.updatePeers(found) }
        }
        b.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .failed(let e) = state {
                    self?.errorText = "Netzwerksuche fehlgeschlagen: \(e.localizedDescription)"
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func updatePeers(_ found: [Peer]) {
        var seen = Set<String>()
        peers = found
            .filter { $0.name != myName && seen.insert($0.name).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if currentPeer == nil, peers.count == 1 { selectedPeerName = peers[0].name }
    }

    var currentPeer: Peer? {
        peers.first { $0.name == selectedPeerName }
    }

    // MARK: Ordner

    func chooseFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Auswählen"
        panel.message = role == .a
            ? "Welcher Ordner soll auf den Backup-Rechner gespiegelt werden?"
            : "In welchen Ordner sollen die Daten von Rechner A geschrieben werden?"
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func revealFolder() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    // MARK: Sync (A → B)

    var canSync: Bool { role == .a && !isBusy && folder != nil && currentPeer != nil }

    func syncNow() {
        guard role == .a, !isBusy else { return }
        guard let root = folder else { errorText = "Bitte zuerst einen Ordner wählen."; return }
        guard let peer = currentPeer else { errorText = "Kein Backup-Rechner im Netzwerk gefunden."; return }
        guard FileManager.default.fileExists(atPath: root.path) else {
            errorText = "Ordner nicht gefunden: \(root.path)"; return
        }
        begin("Vergleiche mit \(peer.name) …")
        let name = myName
        let engine = self
        Task.detached {
            do {
                let r = try await Sender.push(root: root, endpoint: peer.endpoint, myName: name) { done, total, file in
                    Task { @MainActor in engine.report(done: done, total: total, file: file) }
                }
                await MainActor.run {
                    engine.end(ok: r.files == 0
                        ? "Bereits identisch · \(Self.time())"
                        : "\(r.files) Dateien · \(Self.bytes(r.bytes)) → \(peer.name) · \(Self.time())"
                          + (r.remoteReload ? " · Ableton auf B wird neu geladen" : ""))
                }
            } catch {
                let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                await MainActor.run { engine.end(error: text) }
            }
        }
    }

    // MARK: Empfang (B)

    private func accept(_ conn: NWConnection) {
        let root = folder
        let reload = reloadAbleton && AbletonReloader.runningLive() != nil
        let engine = self
        Task.detached {
            await Receiver.handle(conn, root: root, reloadAbleton: reload) { ev in
                Task { @MainActor in engine.handle(ev) }
            }
        }
    }

    private func handle(_ ev: ReceiverEvent) {
        switch ev {
        case .started(let peer, let files, let bytes):
            begin(files == 0 ? "\(peer): bereits identisch" : "Empfange \(files) Dateien (\(Self.bytes(bytes))) von \(peer) …")
        case .progress(let done, let total, let file):
            report(done: done, total: total, file: file)
        case .finished(let peer, let files, let bytes):
            end(ok: files == 0
                ? "Bereits identisch mit \(peer) · \(Self.time())"
                : "\(files) Dateien · \(Self.bytes(bytes)) von \(peer) · \(Self.time())")
            if files > 0 && reloadAbleton { reloadLive() }
        case .failed(let peer, let message):
            end(error: "\(peer): \(message)")
        }
    }

    // MARK: Status

    private func begin(_ text: String) {
        isBusy = true
        errorText = nil
        progress = 0
        detail = text
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.blink.toggle() }
        }
    }

    private func report(done: Int64, total: Int64, file: String) {
        guard isBusy else { return }
        progress = total > 0 ? Double(done) / Double(total) : 1
        if !file.isEmpty {
            detail = "\(Self.bytes(done)) / \(Self.bytes(total)) · \((file as NSString).lastPathComponent)"
        }
    }

    private func end(ok text: String) {
        stopBusy()
        progress = 1
        lastResult = text
        detail = ""
        NSSound(named: "Glass")?.play()
    }

    private func end(error text: String) {
        stopBusy()
        errorText = text
        detail = ""
        NSSound(named: "Basso")?.play()
    }

    private func stopBusy() {
        isBusy = false
        blink = false
        blinkTimer?.invalidate()
        blinkTimer = nil
    }

    // MARK: Ableton neu laden (B)

    private func reloadLive() {
        guard role == .b, !isReloading, let root = folder, AbletonReloader.runningLive() != nil else { return }
        isReloading = true
        begin("Ableton wird neu geladen …")
        Task { @MainActor in
            do {
                let set = try await AbletonReloader.reload(root: root) { [weak self] text in
                    self?.detail = text
                }
                isReloading = false
                stopBusy()
                detail = ""
                if let set {
                    lastResult = (lastResult ?? "") + " · \(set.deletingPathExtension().lastPathComponent) neu geöffnet"
                }
            } catch {
                isReloading = false
                end(error: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    // MARK: Updates

    func checkForUpdates(silent: Bool = false) {
        if case .installing = updateState { return }
        if case .checking = updateState { return }
        if !silent { updateState = .checking }
        Task { @MainActor in
            do {
                if let r = try await Updater.check() {
                    updateState = .available(r)
                } else if !silent || updateState == .checking {
                    updateState = .upToDate
                }
            } catch {
                if !silent { updateState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
            }
        }
    }

    func installUpdate() {
        guard case .available(let r) = updateState, !isBusy else { return }
        updateState = .installing
        Task { @MainActor in
            do {
                try await Updater.install(r)
            } catch {
                updateState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    // MARK: Anmeldung

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorText = "Autostart: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Helfer

    nonisolated static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    nonisolated static func time() -> String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM. HH:mm"
        return f.string(from: Date())
    }
}
