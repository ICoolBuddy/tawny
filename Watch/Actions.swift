import SwiftUI
import TawnyKit

/// Up, score, down: one shape in three panes. The vote fills its pane; the same arrow again takes it back.
struct VotePanes: View {
    let post: Post
    var outer = Outer.top
    var height: CGFloat = 52
    @ObservedObject private var marks = Marks.shared
    @State private var showsParts = false
    @State private var nudge = 0
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        let vote = marks.vote(post), score = marks.score(post)
        HStack(spacing: 2) {
            arrow(1, vote).pane(outer.intersection(.left), vote == 1 ? Color.up : .pane)
            Button { withAnimation(.easeOut(duration: 0.15)) { showsParts.toggle() } } label: {
                VStack(spacing: 5) {
                    if showsParts {
                        VStack(alignment: .leading, spacing: 0) {
                            Label("\(ups)", systemImage: "arrowtriangle.up.fill").foregroundStyle(Color.up)
                            Label("\(downs)", systemImage: "arrowtriangle.down.fill").foregroundStyle(Color.down)
                        }
                        .font(.footnote.weight(.semibold).monospacedDigit()).imageScale(.small)
                    } else {
                        Text("\(score)").font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(vote > 0 ? Color(hex: 0xA5E8AE) : vote < 0 ? Color(hex: 0xFFB9B1) : .words)
                            .contentTransition(.numericText(value: Double(score))).lineLimit(1).minimumScaleFactor(0.6)
                        share
                    }
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .pane([])
            }
            .buttonStyle(.safe)
            .accessibilityLabel("Score \(score), \(ups) up, \(downs) down")
            .accessibilityIdentifier("action.Score")
            arrow(-1, vote).pane(outer.intersection(.right), vote == -1 ? Color.down : .pane)
        }
        .animation(.easeOut(duration: 0.2), value: vote)
        .task(id: showsParts) {
            guard showsParts else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.15)) { showsParts = false } }
        }
    }

    private var ups: Int { max(0, post.up + (marks.vote(post) == 1 ? 1 : 0) - (post.vote == 1 ? 1 : 0)) }
    private var downs: Int { max(0, abs(post.down) + (marks.vote(post) == -1 ? 1 : 0) - (post.vote == -1 ? 1 : 0)) }

    /// How many of all votes went up.
    private var share: some View {
        let part = ups + downs > 0 ? CGFloat(ups) / CGFloat(ups + downs) : 0.5
        return HStack(spacing: 1) {
            Capsule().fill(ups + downs > 0 ? Color.up : .white.opacity(0.2)).frame(width: 45 * part)
            Capsule().fill(ups + downs > 0 ? Color.down : .white.opacity(0.2))
        }
        .frame(width: 46, height: 4)
        .clipShape(Capsule())
    }

    private func arrow(_ value: Int, _ vote: Int) -> some View {
        let on = vote == value, up = value == 1
        return Button {
            nudge += value
            marks.vote(value, post)
        } label: {
            Image(systemName: (up ? "arrowshape.up" : "arrowshape.down") + (on ? ".fill" : "")).font(.system(size: 24, weight: .semibold))
                .foregroundStyle(on ? (up ? Color.upInk : .downInk) : up ? .up : .down)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: isCalm ? 0 : up ? max(0, nudge) : min(0, nudge)) { view, y in view.offset(y: y) } keyframes: { _ in
                    SpringKeyframe(up ? -5 : 5, duration: 0.1)
                    SpringKeyframe(0, duration: 0.2)
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.safe)
        .accessibilityLabel(up ? "Vote up" : "Vote down")
        .accessibilityIdentifier(up ? "action.Vote up" : "action.Vote down")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Favourite, save, and for videos the playlist.
struct ActionPanes: View {
    let post: Post
    var outer = Outer.bottom
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared
    @State private var beats = 0
    @State private var asks = false
    @State private var picks = false

    var body: some View {
        let on = marks.isFavourite(post)
        HStack(spacing: 2) {
            Button { if !on { beats += 1 }; marks.toggleFavourite(post) } label: {
                VStack(spacing: 2) {
                    HeartBeat(isOn: on, beats: beats, size: 18)
                    Text(short(marks.favourites(post))).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(on ? Color.heartWords : .wordsSecond).contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .pane(outer.intersection(.left), on ? Color.heartPane : .pane)
                .animation(.easeOut(duration: 0.15), value: on)
            }
            .accessibilityLabel("Favourite")
            .accessibilityIdentifier("action.Favourite")
            .accessibilityAddTraits(on ? .isSelected : [])
            save.clipShape(outer.intersection(post.kind == .video ? [] : .right).shape())
            if post.kind == .video {
                Button { picks = true } label: { PaneLabel(image: isListed ? "checkmark" : "text.badge.plus", text: "Playlist", color: isListed ? .amber : .words).pane(outer.intersection(.right)) }
                    .accessibilityIdentifier("action.Playlist")
            }
        }
        .buttonStyle(.safe)
        .confirmationDialog(saved, isPresented: $asks, titleVisibility: .visible) {
            Button(library.entry(post)?.stage == .media ? "Stop" : "Remove", role: .destructive) { library.remove(post) }
        }
        .sheet(isPresented: $picks) { AddToPlaylist(posts: [post]).privacyCover() }
    }

    private var isListed: Bool { library.shelf.playlists.contains { $0.posts.contains(post.id) } }

    private var saved: String {
        guard let entry = library.entry(post) else { return "" }
        if entry.stage == .media { return "Stop loading this?" }
        let lists = library.shelf.playlists.filter { $0.posts.contains(post.id) }.count
        return "\(megabytes(entry.bytes)) on the Watch\(post.hasSound ? entry.hasOriginalSound ? ", with the original sound" : ", with the site's sound" : "").\(lists > 0 ? " It is in \(lists) \(lists == 1 ? "playlist" : "playlists")." : "")"
    }

    @ViewBuilder private var save: some View {
        if let entry = library.entry(post) {
            if entry.problem != nil {
                Button { library.tryAgain([post.id]) } label: { PaneLabel(image: "exclamationmark.arrow.circlepath", text: "Again", color: .warn).pane([]) }
                    .accessibilityLabel("Try the download again").accessibilityIdentifier("action.Try the download again")
            } else if entry.stage == .media {
                let part = library.progress[post.id] ?? 0
                Button { asks = true } label: {
                    PaneLabel(image: "arrow.down.to.line", text: "\(Int(part * 100)) %", color: .amber, second: .words)
                        .background(alignment: .bottom) { GeometryReader { space in Color.saving.frame(height: space.size.height * part).frame(maxHeight: .infinity, alignment: .bottom) } }
                        .pane([])
                        .animation(.linear(duration: 0.3), value: part)
                }
                .accessibilityLabel("Loading, stop").accessibilityIdentifier("action.Loading, stop")
            } else {
                Button { asks = true } label: { PaneLabel(image: "checkmark", text: "Saved", color: .amber).pane([]) }.accessibilityIdentifier("action.Saved")
            }
        } else {
            Button { library.add(post); Haptics.play(.click) } label: { PaneLabel(image: "arrow.down.to.line", text: "Save").pane([]) }
                .accessibilityLabel("Download").accessibilityIdentifier("action.Download")
        }
    }
}

/// What can be done with the post in the large view, without leaving it.
struct ViewerPanel: View {
    let post: Post
    /// Opens the post, or the artist's posts, when the large view has closed.
    let go: (Route) -> Void
    /// Only for a video.
    var listen: (() -> Void)?
    /// Only in a playlist.
    var queue: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                VotePanes(post: post)
                ActionPanes(post: post, outer: [])
                HStack(spacing: 2) {
                    Button { go(.post(post)) } label: { words("Open post").pane(.bottomLeft, Tint(Washes.shared[post.id]).handle) }.accessibilityIdentifier("panel.open")
                    if let artist = post.artists.first {
                        Button { go(.feed(.search(artist), readable(artist))) } label: { words("By artist").pane(.bottomRight) }.accessibilityIdentifier("panel.artist")
                    }
                }
                .buttonStyle(.safe)
                HStack(spacing: 2) {
                    if let listen { Button(action: listen) { PaneLabel(image: "headphones", text: "Sound only", color: .amber, second: .words).pane(queue == nil ? .all : .left) }.accessibilityIdentifier("panel.listen") }
                    if let queue { Button(action: queue) { PaneLabel(image: "list.triangle", text: "Up next", color: .amber, second: .words).pane(listen == nil ? .all : .right) }.accessibilityIdentifier("panel.queue") }
                }
                .buttonStyle(.safe)
                .padding(.top, 4)
            }
            .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("panel")
        .privacyCover()
    }

    private func words(_ text: String) -> some View { Text(text).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 46) }
}
