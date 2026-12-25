import SwiftUI

@main
struct WatchApp: App {
    @Environment(\.scenePhase) private var phase

    init() { Link.shared.start() }

    var body: some Scene {
        WindowGroup { TestView() }
            .onChange(of: phase) { _, now in SoundTest.shared.isAway = now != .active }
    }
}
