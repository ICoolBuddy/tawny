import SwiftUI
import VideoToolbox

@main
struct PhoneApp: App {
    @Environment(\.scenePhase) private var phase

    init() {
        // VP9 is not switched on by itself.
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        Link.shared.start()
    }

    var body: some Scene {
        WindowGroup { TestView() }
            .onChange(of: phase) { _, now in SoundTest.shared.isAway = now != .active }
    }
}
