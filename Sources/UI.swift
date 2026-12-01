import AppKit
import SwiftUI

// MARK: - RigLab CI

enum RL {
    static let black = Color(hex: 0x0A0A0A)
    static let surface = Color(hex: 0x111111)
    static let surfaceRaised = Color(hex: 0x141414)
    static let line = Color(hex: 0x1F1F1F)
    static let lineStrong = Color(hex: 0x2A2A2A)
    static let lineControl = Color(hex: 0x3A3A3A)
    static let white = Color.white
    static let textSecondary = Color(hex: 0xBDBDBD)
    static let textMuted = Color(hex: 0x9A9A9A)
    static let textSubtle = Color(hex: 0x7E7E7E)
    static let mint = Color(hex: 0x00F795)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Helvetica Neue", size: size).weight(weight)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

struct LED: View {
    var on: Bool
    var size: CGFloat = 8
    var body: some View {
        Circle()
            .fill(on ? RL.mint : RL.lineControl)
            .frame(width: size, height: size)
            .shadow(color: on ? RL.mint : .clear, radius: 3)
            .shadow(color: on ? RL.mint.opacity(0.7) : .clear, radius: 7)
    }
}

struct Eyebrow: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(RL.font(9.5))
            .tracking(2.1)
            .foregroundColor(RL.textSubtle)
    }
}

struct Wordmark: View {
    private var letters: Text {
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .bold]
        return zip("RIGLAB", weights).reduce(Text("")) { t, pair in
            t + Text(String(pair.0)).font(RL.font(17, pair.1))
        }
    }
    var body: some View {
        HStack(spacing: 7) {
            Text("[").font(RL.font(19, .ultraLight))
            letters.tracking(1.5)
            LED(on: true, size: 6).padding(.top, 1)
            Text("]").font(RL.font(19, .ultraLight))
        }
        .foregroundColor(RL.white)
    }
}

struct Panel<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RL.surface)
        .overlay(Rectangle().stroke(RL.lineStrong, lineWidth: 1))
    }
}

struct RackButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, selected }
    var kind: Kind
    var height: CGFloat = 30
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let filled = kind == .primary || kind == .selected
        return configuration.label
            .font(RL.font(11, filled ? .bold : .regular))
            .tracking(1.6)
            .foregroundColor(!enabled ? RL.textSubtle : (filled ? RL.black : RL.white))
            .frame(maxWidth: .infinity, minHeight: height)
            .background(!enabled ? RL.surfaceRaised : (filled ? RL.white : Color.clear))
            .overlay(Rectangle().stroke(filled && enabled ? Color.clear : RL.lineControl, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

struct SquareCheck: View {
    var on: Bool
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Rectangle().stroke(RL.lineControl, lineWidth: 1).frame(width: 12, height: 12)
                    if on { Rectangle().fill(RL.white).frame(width: 6, height: 6) }
                }
                Text(label).font(RL.font(11)).foregroundColor(RL.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ProgressLine: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(RL.lineStrong)
                Rectangle().fill(RL.white).frame(width: g.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: 2)
    }
}

// MARK: - Popover

struct ContentView: View {
    @EnvironmentObject var engine: SyncEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            rolePanel
            folderPanel
            statusPanel
            if engine.role == .a { syncButton }
            updatePanel
            footer
            updateLine
        }
        .padding(14)
        .frame(width: 330)
        .background(RL.black)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .center) {
            Wordmark()
            Spacer()
            Text("SYNC").font(RL.font(11, .light)).tracking(3).foregroundColor(RL.textSecondary)
        }
        .padding(.bottom, 4)
    }

    private var rolePanel: some View {
        Panel(title: "Dieser Rechner ist") {
            HStack(spacing: 8) {
                Button("A · MAIN") { engine.role = .a }
                    .buttonStyle(RackButtonStyle(kind: engine.role == .a ? .selected : .secondary))
                Button("B · BACKUP") { engine.role = .b }
                    .buttonStyle(RackButtonStyle(kind: engine.role == .b ? .selected : .secondary))
            }
            .disabled(engine.isBusy)
            Text(engine.role == .a
                 ? "Sendet den Ordner an den Backup-Rechner."
                 : "Empfängt Daten von Rechner A. Sichtbar als „\(engine.myName)“.")
                .font(RL.font(11, .light))
                .foregroundColor(RL.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var folderPanel: some View {
        Panel(title: engine.role == .a ? "Quellordner" : "Zielordner") {
            if let f = engine.folder {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.lastPathComponent).font(RL.font(14, .bold)).foregroundColor(RL.white)
                        .lineLimit(1).truncationMode(.middle)
                    Text(f.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(RL.font(10.5, .light)).foregroundColor(RL.textSubtle)
                        .lineLimit(1).truncationMode(.middle)
                }
            } else {
                Text("Noch kein Ordner gewählt").font(RL.font(13, .light)).foregroundColor(RL.textMuted)
            }
            HStack(spacing: 8) {
                Button(engine.folder == nil ? "ORDNER WÄHLEN" : "ÄNDERN") { engine.chooseFolder() }
                    .buttonStyle(RackButtonStyle(kind: .secondary, height: 26))
                if engine.folder != nil {
                    Button("IM FINDER") { engine.revealFolder() }
                        .buttonStyle(RackButtonStyle(kind: .secondary, height: 26))
                }
            }
            .disabled(engine.isBusy)
            if engine.role == .b {
                SquareCheck(on: engine.reloadAbleton, label: "Ableton nach Sync neu laden") {
                    engine.reloadAbleton.toggle()
                }
                .padding(.top, 2)
            }
        }
    }

    @ViewBuilder private var updatePanel: some View {
        if case .available(let r) = engine.updateState {
            HStack(spacing: 10) {
                LED(on: true, size: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text("UPDATE VERFÜGBAR").font(RL.font(9.5)).tracking(2).foregroundColor(RL.textSubtle)
                    Text("Version \(r.version)").font(RL.font(13, .bold)).foregroundColor(RL.white)
                }
                Spacer()
                Button("INSTALLIEREN") { engine.installUpdate() }
                    .buttonStyle(RackButtonStyle(kind: .primary, height: 28))
                    .frame(width: 120)
                    .disabled(engine.isBusy)
            }
            .padding(12)
            .background(RL.surface)
            .overlay(Rectangle().stroke(RL.lineStrong, lineWidth: 1))
        } else if case .installing = engine.updateState {
            HStack(spacing: 10) {
                LED(on: true, size: 7)
                Text("Update wird installiert, RigLab Sync startet neu …")
                    .font(RL.font(11, .light)).foregroundColor(RL.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RL.surface)
            .overlay(Rectangle().stroke(RL.lineStrong, lineWidth: 1))
        }
    }

    private var updateLine: some View {
        HStack(spacing: 8) {
            Text("v\(engine.appVersion)").font(RL.font(10)).tracking(1.2).foregroundColor(RL.textSubtle)
            Group {
                switch engine.updateState {
                case .checking: Text("· Suche …")
                case .upToDate: Text("· Aktuell")
                case .failed(let msg): Text("· \(msg)").lineLimit(1).truncationMode(.tail)
                default: EmptyView()
                }
            }
            .font(RL.font(10, .light)).foregroundColor(RL.textSubtle)
            Spacer()
            Button("NACH UPDATES SUCHEN") { engine.checkForUpdates() }
                .buttonStyle(.plain)
                .font(RL.font(10)).tracking(1.6)
                .foregroundColor(RL.textSecondary)
        }
    }

    private var statusPanel: some View {
        Panel(title: engine.role == .a ? "Backup-Rechner" : "Status") {
            if engine.role == .a { peerRows } else { receiverRow }

            if engine.isBusy {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressLine(value: engine.progress)
                    Text(engine.detail).font(RL.font(10.5, .light)).foregroundColor(RL.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            } else if let err = engine.errorText {
                Text(err).font(RL.font(11)).foregroundColor(RL.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(Rectangle().stroke(RL.white, lineWidth: 1))
            } else if let last = engine.lastResult {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow("Letzter Sync")
                    Text(last).font(RL.font(11, .light)).foregroundColor(RL.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var peerRows: some View {
        if engine.peers.isEmpty {
            HStack(spacing: 10) {
                LED(on: false)
                Text("Suche im Netzwerk …").font(RL.font(12, .light)).foregroundColor(RL.textMuted)
            }
            Text("Am Backup-Rechner RigLab Sync starten und „B · BACKUP“ wählen.")
                .font(RL.font(10.5, .light)).foregroundColor(RL.textSubtle)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 0) {
                ForEach(engine.peers) { p in
                    Button { engine.selectedPeerName = p.name } label: {
                        HStack(spacing: 10) {
                            LED(on: engine.selectedPeerName == p.name)
                            Text(p.name)
                                .font(RL.font(13, engine.selectedPeerName == p.name ? .bold : .light))
                                .foregroundColor(engine.selectedPeerName == p.name ? RL.white : RL.textMuted)
                            Spacer()
                            if engine.selectedPeerName == p.name {
                                Text("ONLINE").font(RL.font(9.5)).tracking(2).foregroundColor(RL.textSubtle)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.isBusy)
                }
            }
        }
    }

    private var receiverRow: some View {
        HStack(spacing: 10) {
            LED(on: engine.listening && engine.folder != nil)
            Text(engine.folder == nil ? "Bitte Zielordner wählen"
                 : engine.listening ? "Empfangsbereit" : "Starte Empfang …")
                .font(RL.font(13, .bold)).foregroundColor(RL.white)
        }
    }

    private var syncButton: some View {
        Button {
            engine.syncNow()
        } label: {
            HStack(spacing: 10) {
                if engine.isBusy { LED(on: engine.blink, size: 7) }
                Text(engine.isBusy ? "SYNC LÄUFT …" : "JETZT SYNCEN")
            }
        }
        .buttonStyle(RackButtonStyle(kind: .primary, height: 42))
        .disabled(!engine.canSync)
        .keyboardShortcut(.return, modifiers: [])
    }

    private var footer: some View {
        HStack {
            SquareCheck(on: engine.launchAtLogin, label: "Beim Anmelden starten") {
                engine.setLaunchAtLogin(!engine.launchAtLogin)
            }
            Spacer()
            Button("BEENDEN") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(RL.font(10)).tracking(1.8)
                .foregroundColor(RL.textSubtle)
                .keyboardShortcut("q")
        }
        .padding(.top, 4)
    }
}

// MARK: - Menüleisten-Symbol  [ ● ]

enum MenuIcon {
    static let filled = make(dot: .filled)
    static let ring = make(dot: .ring)
    static let none = make(dot: .none)

    enum Dot { case filled, ring, none }

    static func make(dot: Dot) -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let b = NSBezierPath()
            b.lineWidth = 1.5
            b.lineCapStyle = .square
            b.move(to: NSPoint(x: 6.5, y: 2)); b.line(to: NSPoint(x: 3, y: 2))
            b.line(to: NSPoint(x: 3, y: 14)); b.line(to: NSPoint(x: 6.5, y: 14))
            b.move(to: NSPoint(x: 15.5, y: 2)); b.line(to: NSPoint(x: 19, y: 2))
            b.line(to: NSPoint(x: 19, y: 14)); b.line(to: NSPoint(x: 15.5, y: 14))
            b.stroke()
            let r = NSRect(x: 8, y: 5, width: 6, height: 6)
            switch dot {
            case .filled: NSBezierPath(ovalIn: r).fill()
            case .ring:
                let o = NSBezierPath(ovalIn: r.insetBy(dx: 0.6, dy: 0.6))
                o.lineWidth = 1.2
                o.stroke()
            case .none: break
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
