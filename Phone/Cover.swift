import LocalAuthentication
import SwiftUI
import UIKit

/// The mark over everything while the app is not in front, and Face ID on the way back. A window of its own: whatever is open below, also a sheet or a large picture, is covered and stays as it was.
@MainActor
final class Cover: ObservableObject {
    static let shared = Cover()
    /// Coming back within a minute needs no new look at the phone (the owner's choice).
    static let grace: TimeInterval = 60

    @Published private(set) var isLocked = true
    @Published private(set) var isAsking = false
    private var window: UIWindow?
    private var leftAt: Date?

    func start(in scene: UIWindowScene) {
        guard window == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: CoverView())
        window.overrideUserInterfaceStyle = .dark
        self.window = window
        show(true)
    }

    private func show(_ on: Bool) { window?.isHidden = !on }

    /// Before the system takes its picture for the app switcher.
    func leaving() { show(true) }

    func left() { if !isLocked { leftAt = Date() } }

    func returned() {
        if let leftAt, Date().timeIntervalSince(leftAt) > Self.grace { isLocked = true }
        leftAt = nil
        if isLocked { ask() } else { show(false) }
    }

    func ask() {
        #if DEBUG
        if Demo.isOn { return open() }
        #endif
        guard !isAsking else { return }
        let context = LAContext()
        // Without a passcode on the iPhone there is nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return open() }
        isAsking = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open Tawny") { ok, _ in
            Task { @MainActor in
                self.isAsking = false
                if ok { self.open() }
            }
        }
    }

    private func open() { isLocked = false; show(false) }
}

private struct CoverView: View {
    @ObservedObject private var cover = Cover.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Mark(size: 84)
            if cover.isLocked, !cover.isAsking {
                Button { cover.ask() } label: { Text("Unlock").font(.body.weight(.semibold)).foregroundStyle(Color.ink).padding(.horizontal, 40).frame(minHeight: 54).pane(.all, Color.amber) }
                    .buttonStyle(.safe).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 40)
            }
        }
        .accessibilityIdentifier("cover")
    }
}
