import SwiftUI
import TawnyKit

/// Opens the page of the sound. Apart from `Playback`: the whole app is drawn again when this changes.
@MainActor
final class Door: ObservableObject {
    static let shared = Door()
    @Published var isOpen = false
    /// Asked for from the large view: opened when that has closed.
    var waits = false
    /// The eye was tapped: the large view follows when this page has closed.
    var wantsPicture = false

    func viewerClosed() { if waits { waits = false; isOpen = true } }
}

/// Videos without their picture: whose it is, how far, what comes next. The next ones are put in another order by dragging.
struct ListenPage: View {
    @ObservedObject private var play = Playback.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                if let post = play.post { head(post) }
                let upcoming = play.upcoming
                if !upcoming.isEmpty { SectionName("Up next") }
                ForEach(upcoming) { row($0) }
                    .onMove { from, to in
                        guard let from = from.first, upcoming.indices.contains(from) else { return }
                        play.move(upcoming[from].id, before: to < upcoming.count ? upcoming[to].id : nil)
                    }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain).listRowSpacing(3).scrollContentBackground(.hidden)
        .contentMargins(.top, 56, for: .scrollContent)
        .buttonStyle(.safe)
        .background {
            let tint = Tint(play.post.flatMap { Washes.shared[$0.id] })
            LinearGradient(colors: [tint.handle, .black], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.62)).background(Color.black).ignoresSafeArea().animation(.easeOut(duration: 0.4), value: play.post?.id)
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.words).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle()) }
                .buttonStyle(.plain).padding(.leading, 14).accessibilityLabel("Close").accessibilityIdentifier("listen.close")
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func head(_ post: Post) -> some View {
        let queued = play.queued, at = queued.firstIndex { $0.id == post.id } ?? 0
        VStack(spacing: 0) {
            Color.clear.frame(width: 246, height: 246)
                .overlay { PostPicture(post: post, url: Library.shared.poster(for: post), pixels: 800) }
                .cut(Outer.all.shape(30))
                .overlay(alignment: .bottomTrailing) {
                    Button { Door.shared.wantsPicture = true; dismiss() } label: { Image(systemName: "eye").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.words).frame(width: 48, height: 44).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 13)) }
                        .padding(8).accessibilityLabel("Show the video").accessibilityIdentifier("listen.eye")
                }
            Text(post.artists.first.map(readable) ?? "Unknown artist").font(.title2.weight(.bold)).foregroundStyle(Color.words).lineLimit(1).padding(.top, 18)
            Text("\(at + 1) of \(queued.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Color.words.opacity(0.74)).padding(.top, 2)
            HowFar(time: play.time, lengths: queued.map { max(1, $0.duration ?? 1) }, at: at, says: play.failed ?? (play.isLoading ? "Loading" : nil)).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 12)
            controls
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                step("backward.fill", "Previous video", "listen.previous", .topLeft, -1)
                Button { play.toggle(); Haptics.play(.click) } label: { Image(systemName: play.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 28, weight: .bold)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 74).pane([], Color.amber) }
                    .accessibilityLabel(play.isPlaying ? "Pause" : "Play").accessibilityIdentifier("listen.toggle")
                step("forward.fill", "Next video", "listen.next", .topRight, 1)
            }
            HStack(spacing: 3) {
                let shuffles = play.queue?.shuffles == true, again = play.queue?.again ?? .off
                mode("shuffle", "Shuffle", shuffles, .bottomLeft) { play.shuffle() }.accessibilityAddTraits(shuffles ? .isSelected : []).accessibilityIdentifier("listen.shuffle")
                mode(again == .one ? "repeat.1" : "repeat", again == .one ? "This one" : "Repeat", again != .off, []) { play.changeRepeat() }.accessibilityLabel(again == .all ? "Repeat, the list" : again == .one ? "Repeat, this video" : "Repeat, off").accessibilityIdentifier("listen.repeat")
                mode(asleep.0, asleep.1, play.sleep != .off, []) { play.nextSleep() }.accessibilityLabel(play.sleep == .off ? "Sleep timer" : "Sleep timer, \(asleep.1)").accessibilityIdentifier("listen.sleep")
                PaneLabel(image: "airplay.video", text: "AirPlay", height: 56).pane(.bottomRight, .white.opacity(0.1)).accessibilityHidden(true)
                    // The system's own button does the work; ours is what is seen.
                    .overlay { RoutePicker().opacity(0.02).accessibilityLabel("AirPlay") }
            }
        }
    }

    private var asleep: (String, String) {
        switch play.sleep {
        case .off: ("moon", "Sleep")
        case .minutes(let minutes, _): ("moon.fill", "\(minutes) min")
        case .endOfVideo: ("moon.zzz.fill", "This one")
        }
    }

    private func step(_ image: String, _ name: String, _ id: String, _ outer: Outer, _ by: Int) -> some View {
        Button { play.step(by); Haptics.play(.click) } label: { Image(systemName: image).font(.system(size: 23, weight: .bold)).foregroundStyle(Color.words).frame(maxWidth: .infinity, minHeight: 74).pane(outer, .white.opacity(0.13)) }
            .accessibilityLabel(name).accessibilityIdentifier(id)
    }

    private func mode(_ image: String, _ name: String, _ on: Bool, _ outer: Outer, _ run: @escaping () -> Void) -> some View {
        Button { run(); Haptics.play(.click) } label: { PaneLabel(image: image, text: name, color: on ? .amber : .words, second: on ? .amber : .wordsSecond, height: 56).pane(outer, .white.opacity(0.1)) }
    }

    private func row(_ post: Post) -> some View {
        Button { play.go(to: post.id); Haptics.play(.click) } label: {
            HStack(spacing: 13) {
                Color.clear.frame(width: 86, height: 58).overlay { PostPicture(post: post, url: Library.shared.poster(for: post), pixels: 260) }.clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.artists.first.map(readable) ?? "Unknown artist").font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1)
                    if let seconds = post.duration, seconds > 0 { Text(clock(seconds)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.wordsSecond) }
                }
                Spacer(minLength: 4)
                Image(systemName: "line.3.horizontal").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.wordsThird).accessibilityHidden(true)
            }
            .padding(6).padding(.trailing, 10).pane(.all, corner: 16)
        }
        .accessibilityIdentifier("next.\(post.id)")
    }
}

/// The bar and the clocks: all that moves with the time.
private struct HowFar: View {
    @ObservedObject var time: PlayTime
    let lengths: [Double]
    let at: Int
    let says: String?

    var body: some View {
        VStack(spacing: 5) {
            Parts(lengths: lengths, at: at, part: time.length > 0 ? time.position / time.length : 0, height: 7)
            HStack {
                Text(says ?? clock(time.position))
                Spacer()
                if time.length > 0 { Text("-\(clock(max(0, time.length - time.position)))") }
            }
            .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Color.words.opacity(0.74))
        }
    }
}
