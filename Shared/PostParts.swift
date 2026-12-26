import SwiftUI
import TawnyKit

/// A picture with its own colours under it until it is here.
struct PostPicture: View {
    let post: Post
    var url: URL?
    var pixels: Int?
    var mode = ContentMode.fill
    @State private var wash: UIImage?

    var body: some View {
        ZStack {
            if let image = wash ?? Washes.shared.image(post.id) {
                Image(uiImage: image).resizable().interpolation(.high)
            } else {
                Blank()
            }
            RemotePicture(url: url ?? post.still(webp: Pictures.readsWebp, for: Device.appetite), small: post.small(webp: Pictures.readsWebp), pixels: pixels ?? Card.pixels(post), mode: mode)
        }
        .task(id: post.id) { if await Self.learn(post) { wash = Washes.shared.image(post.id) } }
    }

    /// True when the colours were not known before.
    static func learn(_ post: Post) async -> Bool {
        guard Washes.shared[post.id] == nil, let small = post.small(webp: Pictures.readsWebp), let image = try? await Pictures.shared.image(small, Pictures.smallPixels, .shownSmall) else { return false }
        return Washes.shared.learn(post.id, image) != nil
    }
}

/// The heart jumps once when it is given, with a ring that runs away from it.
struct HeartBeat: View {
    let isOn: Bool
    let beats: Int
    var size: CGFloat = 19
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        Image(systemName: isOn ? "heart.fill" : "heart").font(.system(size: size, weight: .semibold)).foregroundStyle(isOn ? Color.heart : .words)
            .keyframeAnimator(initialValue: 1.0, trigger: isCalm ? 0 : beats) { view, scale in view.scaleEffect(scale) } keyframes: { _ in
                SpringKeyframe(1.4, duration: 0.14)
                SpringKeyframe(1, duration: 0.24)
            }
            .background {
                Circle().stroke(Color.heart, lineWidth: 2)
                    .keyframeAnimator(initialValue: Ring(), trigger: isCalm ? 0 : beats) { view, ring in view.frame(width: ring.size, height: ring.size).opacity(ring.opacity) } keyframes: { _ in
                        KeyframeTrack(\.size) { LinearKeyframe(18, duration: 0.01); CubicKeyframe(46, duration: 0.4) }
                        KeyframeTrack(\.opacity) { LinearKeyframe(0.6, duration: 0.01); LinearKeyframe(0, duration: 0.4) }
                    }
            }
            .frame(height: size + 3)
    }

    private struct Ring { var size: CGFloat = 18, opacity = 0.0 }
}

struct Badge: View {
    let post: Post
    let isSaved: Bool

    var body: some View {
        if post.kind != .picture || isSaved || !post.pools.isEmpty {
            HStack(spacing: 4) {
                if isSaved { Image(systemName: "arrow.down.to.line").foregroundStyle(Color.amber) }
                if !post.pools.isEmpty { Image(systemName: "book.closed.fill") }
                if post.kind == .video { Image(systemName: post.hasSound ? "speaker.wave.2.fill" : "play.fill") }
                if post.kind == .gif { Text("GIF") }
                if let seconds = post.duration, seconds > 0 { Text(clock(seconds)) }
            }
            .numerals(12)
            .foregroundStyle(Color.words)
            .padding(.horizontal, 7)
            .frame(minHeight: 20)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 7))
            .padding(6)
            .accessibilityHidden(true)
        }
    }
}

/// Something loads: a line that runs along.
struct LoadingLine: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { time in
            let part = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            Capsule().fill(.white.opacity(0.2)).frame(width: 80, height: 3)
                .overlay(alignment: .leading) { Capsule().fill(Color.amber).frame(width: 26, height: 3).offset(x: -26 + 106 * part) }
                .clipShape(Capsule())
        }
        .accessibilityLabel("Loading")
    }
}

struct TagChip: View {
    let name: String
    let kind: String

    var body: some View {
        let color = Color.category(kind)
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 3.5, height: 16)
            Text(readable(name)).font(.footnote.weight(.semibold)).foregroundStyle(color.mix(with: .white, by: 0.22)).lineLimit(1)
        }
        .padding(.leading, 8).padding(.trailing, 10)
        .frame(height: 36)
        .background(color.opacity(0.17), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle().inset(by: -2))
        .accessibilityElement(children: .combine)
    }
}

extension Post {
    /// What is worth knowing about the file, in a few lines.
    var facts: String {
        var lines = [[["s": "Safe", "q": "Questionable", "e": "Explicit"][rating.rawValue] ?? "", ext.uppercased(), duration.map(clock) ?? ""],
                     ["\(original.width) × \(original.height)", megabytes(Int64(size))],
                     [uploaderName.map { "Uploaded by \($0)" } ?? "", createdAt?.formatted(date: .abbreviated, time: .omitted) ?? ""]]
        let hosts = Array(Set(sources.compactMap { URL(string: $0)?.host()?.replacingOccurrences(of: "www.", with: "") })).sorted().prefix(3)
        if !hosts.isEmpty { lines.append(["From \(hosts.joined(separator: ", "))"]) }
        return lines.map { $0.filter { !$0.isEmpty }.joined(separator: " · ") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
