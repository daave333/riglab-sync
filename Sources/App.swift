import SwiftUI

@main
struct RigLabSyncApp: App {
    @StateObject private var engine = SyncEngine()

    var body: some Scene {
        MenuBarExtra {
            ContentView().environmentObject(engine)
        } label: {
            Image(nsImage: menuImage)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuImage: NSImage {
        if engine.isBusy { return engine.blink ? MenuIcon.filled : MenuIcon.none }
        switch engine.role {
        case .a: return engine.currentPeer != nil ? MenuIcon.filled : MenuIcon.ring
        case .b: return engine.listening && engine.folder != nil ? MenuIcon.filled : MenuIcon.ring
        }
    }
}
