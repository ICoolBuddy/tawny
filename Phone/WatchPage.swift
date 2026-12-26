import SwiftUI
import TawnyKit

extension WatchState {
    /// Each says only what is known from a real answer.
    var words: String {
        switch self {
        case .none: "Not on the Watch"
        case .queued: "Not handed over yet"
        case .sent: "The Watch has not looked at it yet"
        case .waiting: "Waits on the Watch"
        case .loading(let part): "Loading there, \(Int(part * 100)) %"
        case .here: "On the Watch"
        case .failed(let why): why
        case .removed: "Removed on the Watch"
        }
    }
    var isOnItsWay: Bool { switch self { case .queued, .sent, .waiting, .loading: true; default: false } }
}

/// On a tile: whether it is on the Watch, too.
struct WatchSign: View {
    let state: WatchState

    var body: some View {
        if state != .none {
            Image(systemName: image).font(.system(size: 12, weight: .semibold)).foregroundStyle(color).symbolRenderingMode(.hierarchical)
                .frame(width: 24, height: 24).background(.black.opacity(0.65), in: Circle())
                .overlay { if case .loading(let part) = state { Circle().trim(from: 0, to: max(0.04, part)).stroke(Color.amber, lineWidth: 2).rotationEffect(.degrees(-90)) } }
                .accessibilityLabel(state.words)
        }
    }

    private var image: String {
        switch state {
        case .here: "applewatch"
        case .failed: "exclamationmark.applewatch"
        case .removed: "applewatch.slash"
        default: "applewatch.radiowaves.left.and.right"
        }
    }
    private var color: Color { switch state { case .here: .amber; case .failed: .warn; default: .wordsSecond } }
}

/// In the Library: how it stands on the Watch, in one line.
struct WatchRow: View {
    @ObservedObject private var sync = Sync.shared

    var body: some View {
        let states = sync.list.wishes.keys.map(sync.state), here = states.filter { $0 == .here }.count, way = states.filter(\.isOnItsWay).count
        RowLabel(image: "applewatch", title: "Watch", detail: states.isEmpty ? "Send saved posts to it" : [way > 0 ? "\(way) on their way" : nil, "\(here) there"].compactMap { $0 }.joined(separator: ", "), leads: true)
    }
}

/// What was sent, how far it is, and everything saved in one go.
struct WatchPage: View {
    @ObservedObject private var sync = Sync.shared
    @ObservedObject private var library = Library.shared
    @State private var asks = false

    /// Saved here and not there: also what was removed there is not sent again by itself.
    private var missing: [Post] { library.shelf.newest.filter { $0.problem == nil && sync.state($0.id) == .none && $0.post.canBeSaved }.map(\.post) }
    /// The Watch loads its own files. A little less than the originals here.
    private func size(_ posts: [Post]) -> Int64 { posts.reduce(0) { $0 + Int64($1.kind == .video ? $1.mp4s.first { $0.url != nil }?.size ?? $1.size : $1.size) } }

    var body: some View {
        let missing = missing, posts = sync.posts
        PanePage {
            if !sync.hasWatch { Text("Tawny is not on the Watch yet.").font(.body).foregroundStyle(Color.wordsSecond).padding(.top, 60) } else {
                Button { asks = true } label: {
                    RowLabel(image: "applewatch.radiowaves.left.and.right", title: missing.isEmpty ? "Everything saved is on the list" : "Send everything saved",
                             detail: missing.isEmpty ? nil : "\(missing.count == 1 ? "1 post" : "\(missing.count) posts"), about \(megabytes(size(missing)))").pane()
                }
                .disabled(missing.isEmpty).accessibilityIdentifier("watch.sendAll").padding(.top, 8)
                .confirmationDialog(question(missing), isPresented: $asks, titleVisibility: .visible) { Button("Send") { sync.send(missing) } }
                Text("The Watch loads these itself, near the iPhone or on Wi-Fi. In the background watchOS decides when, and that can take hours. To load now, open Tawny on the Watch.")
                    .font(.footnote).foregroundStyle(Color.wordsSecond).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                if let report = sync.report {
                    Text("Last heard of the Watch \(report.at.formatted(.relative(presentation: .named))), \(megabytes(report.free)) free there").font(.footnote.weight(.semibold)).foregroundStyle(Color.wordsSecond)
                        .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("watch.heard")
                }
                if !posts.isEmpty { SectionName("Sent") }
                ForEach(Array(posts.enumerated()), id: \.element.id) { at, post in row(post).pane(Outer.row(at, of: posts.count)) }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Watch")
        .accessibilityIdentifier("watch")
        .onAppear { sync.connected() }
    }

    private func question(_ posts: [Post]) -> String {
        let need = size(posts), free = sync.report?.free
        // The Watch needs the place twice for a moment, and leaves some for the system.
        let isTight = free.map { need + 600_000_000 > $0 } ?? false
        return "Send \(posts.count == 1 ? "1 post" : "\(posts.count) posts"), about \(megabytes(need)), to the Watch?" + (free.map { " \(megabytes($0)) free there." } ?? "") + (isTight ? " Not all of it will fit." : "")
    }

    private func row(_ post: Post) -> some View {
        let state = sync.state(post.id)
        var again = false
        if case .failed = state { again = true } else if state == .removed { again = true }
        return HStack(spacing: 12) {
            Color.clear.frame(width: 48, height: 48).overlay { PostPicture(post: post, url: library.poster(for: post), pixels: 200) }.clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(post.artists.first.map(readable) ?? "Unknown artist").font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1)
                Text(state.words).font(.subheadline).foregroundStyle(again ? Color.warn : state == .here ? .amber : .wordsSecond).lineLimit(1)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("sent.\(post.id)")
            Spacer(minLength: 0)
            if again { Button("Again") { sync.send([post]) }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.amber).frame(minHeight: 44).padding(.horizontal, 6) }
            Button { sync.takeOff([post.id]) } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.wordsThird).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Take off the Watch").accessibilityIdentifier("sent.remove.\(post.id)")
        }
        .padding(.leading, 10).padding(.vertical, 5)
    }
}
