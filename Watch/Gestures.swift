import SwiftUI
import TawnyKit
import WatchKit

// MARK: Back

/// The pushed screens. Going back asks the top page for its own `dismiss`: it slides away with the one below behind it. Taking the route out of the path makes it vanish at once, over black
/// (measured in Perch).
@MainActor
final class Navigator: ObservableObject {
    @Published var path: [Route] = [] { didSet { leaving = nil } }
    private var pages: [(id: UUID, close: () -> Void)] = []
    /// A way back that has begun: a second one meanwhile would take the page below along.
    private var leaving: UUID?

    func back() {
        guard !path.isEmpty, leaving == nil else { return }
        guard let top = pages.last else { path.removeLast(); return }
        let this = UUID()
        leaving = this
        top.close()
        // Never stuck on a page. Well after the animation, or a slow one would cost two pages.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard leaving == this else { return }
            leaving = nil
            if !path.isEmpty { path.removeLast() }
        }
    }

    func appeared(_ id: UUID, close: @escaping () -> Void) {
        pages.removeAll { $0.id == id }
        pages.append((id, close))
    }
    func disappeared(_ id: UUID) { pages.removeAll { $0.id == id } }
}

/// A sideways swipe is under the finger, or has just been lifted: the button below it must not be pressed by it.
enum SwipeGuard {
    nonisolated(unsafe) private static var isSwiping = false
    nonisolated(unsafe) private static var liftedAt: UInt64 = 0
    static func begin() { isSwiping = true }
    static func end() {
        guard isSwiping else { return }
        isSwiping = false
        liftedAt = DispatchTime.now().uptimeNanoseconds
    }
    /// Something was held: letting go is not a tap.
    static func hold() { liftedAt = DispatchTime.now().uptimeNanoseconds &+ 600_000_000 }
    static var isActive: Bool { isSwiping || DispatchTime.now().uptimeNanoseconds < liftedAt &+ 80_000_000 }
}

/// Every button, link and text field link on a page that can be swiped away. Looks plain, or gives way a little when pressed.
struct SafeButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) { if !SwipeGuard.isActive { configuration.trigger() } } label: { configuration.label }.buttonStyle(Pressed())
    }

    private struct Pressed: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var isCalm
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !isCalm ? 0.96 : 1)
                .opacity(configuration.isPressed ? 0.75 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

extension PrimitiveButtonStyle where Self == SafeButtonStyle { static var safe: SafeButtonStyle { SafeButtonStyle() } }

/// Swipe right anywhere on the page to go back. Only clearly sideways movements count, so scrolling stays scrolling. A tap on the wrist tells when letting go will do it.
private struct SwipeBack: ViewModifier {
    let back: () -> Void
    @GestureState private var live: CGFloat?
    @State private var rest: CGFloat = 0
    @State private var isLeaving = false
    @State private var isFar = false

    private static let begins: CGFloat = 25, enough: CGFloat = 55

    func body(content: Content) -> some View {
        content
            .offset(x: live ?? rest)
            .simultaneousGesture(DragGesture(minimumDistance: Self.begins)
                .updating($live) { value, state, _ in
                    let x = value.translation.width
                    state = x > abs(value.translation.height) * 0.8 ? max(0, x - Self.begins) : 0
                }
                .onChanged { value in
                    if isSideways(value) { SwipeGuard.begin() } else { SwipeGuard.end() }
                    let far = isSideways(value) && value.translation.width > Self.enough
                    if far != isFar { isFar = far; if far { Haptics.play(.passed) } }
                }
                .onEnded { value in
                    SwipeGuard.end()
                    isFar = false
                    guard !isLeaving else { return }
                    let x = value.translation.width
                    rest = x > abs(value.translation.height) * 0.8 ? max(0, x - Self.begins) : 0
                    // A short quick flick is meant, too.
                    if isSideways(value), x > Self.enough || (x > 32 && value.predictedEndTranslation.width > 130) {
                        isLeaving = true
                        back()
                        Task {
                            // If the page is still there, it must not stay shifted.
                            try? await Task.sleep(for: .seconds(0.8))
                            isLeaving = false
                            settle()
                        }
                    } else { settle() }
                })
            // Cancelled without an end (the wrist went down).
            .onChange(of: live == nil) { _, over in if over { SwipeGuard.end(); isFar = false; if !isLeaving { settle() } } }
            .onAppear { rest = 0; isLeaving = false }
    }

    private func isSideways(_ value: DragGesture.Value) -> Bool { value.translation.width > Self.begins && value.translation.width > abs(value.translation.height) * 3 }
    private func settle() { if rest != 0 { withAnimation(.easeOut(duration: 0.2)) { rest = 0 } } }
}

/// Around every pushed page, in one place, so that none can be forgotten.
struct Page<Content: View>: View {
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID()
    @ViewBuilder let content: Content

    var body: some View {
        content
            .buttonStyle(.safe)
            .modifier(SwipeBack { navigator.back() })
            .onAppear { navigator.appeared(id) { dismiss() } }
            .onDisappear { navigator.disappeared(id) }
    }
}

// MARK: Refresh

/// How far a pull has come; only what draws it looks at this.
@MainActor
final class Pull: ObservableObject {
    @Published fileprivate(set) var progress = 0.0
    @Published fileprivate(set) var isReady = false
    fileprivate var machine = PullMachine()
    fileprivate var clock: Task<Void, Never>?

    fileprivate func apply(_ effects: PullMachine.Effects, _ refresh: () -> Void) {
        if abs(machine.progress - progress) > 0.01 || (machine.progress != progress && [0, 1].contains(machine.progress)) { progress = machine.progress }
        if isReady != machine.isReady { isReady = machine.isReady }
        if effects.contains(.click) { Haptics.play(.passed) }
        if effects.contains(.stopClock) { clock?.cancel() }
        if effects.contains(.startClock) {
            clock?.cancel()
            clock = Task {
                try? await Task.sleep(for: .seconds(PullMachine.patience))
                guard !Task.isCancelled else { return }
                machine.forget()
                apply([], {})
            }
        }
        if effects.contains(.refresh) { refresh() }
    }
}

/// Pull to refresh with the finger or the crown. watchOS takes `refreshable` and draws nothing. No gesture of our own here: with one the list did not follow the finger any more (Perch).
private struct PullToRefresh: ViewModifier {
    @ObservedObject var pull: Pull
    let isRefreshing: Bool
    let action: () async -> Void

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { -($0.contentOffset.y + $0.contentInsets.top) } action: { _, stretch in
                pull.apply(pull.machine.moved(to: stretch, at: ProcessInfo.processInfo.systemUptime), refresh)
            }
            .onScrollPhaseChange { _, phase in
                pull.apply(pull.machine.changed(to: phase == .interacting ? .moving : phase == .decelerating ? .coasting : .still, at: ProcessInfo.processInfo.systemUptime), refresh)
            }
            .onChange(of: isRefreshing) { _, on in pull.apply(pull.machine.refreshing(on), {}) }
    }

    private func refresh() { Task { await action() } }
}

extension View {
    func pullToRefresh(_ pull: Pull, isRefreshing: Bool, _ action: @escaping () async -> Void) -> some View { modifier(PullToRefresh(pull: pull, isRefreshing: isRefreshing, action: action)) }
}
