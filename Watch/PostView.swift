import SwiftUI
import TawnyKit

struct PostView: View {
    let post: Post
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared
    @StateObject private var list = FeedModel(feed: nil)
    @State private var opened: Opened?
    @State private var asksToRemove = false

    /// The kinds of tags worth a tap first.
    private static let kinds = [("artist", "Artists"), ("character", "Characters"), ("copyright", "Series"), ("species", "Species"), ("general", "Tags"), ("lore", "Lore"), ("meta", "About the file")]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Card(post: post, isComic: true) { list.show([post]); opened = Opened(post: post, list: list) }
                actions
                Text(facts).font(.footnote).foregroundStyle(.secondary)
                if post.comments > 0 { row("Comments", "\(post.comments)", .comments(post)) }
                ForEach(post.pools, id: \.self) { row("Comic or series", nil, .feed(.pool($0), "Comic")) }
                if let parent = post.parent { row("Belongs to", nil, .feed(.search("id:\(parent)"), "Original post")) }
                if !post.children.isEmpty { row("Versions", "\(post.children.count)", .feed(.search("parent:\(post.id)"), "Versions")) }
                ForEach(Self.kinds, id: \.0) { kind, title in
                    if let tags = post.tags[kind], !tags.isEmpty {
                        Text(title).font(.footnote.bold()).foregroundStyle(.secondary).padding(.top, 6)
                        ForEach(tags, id: \.self) { row(readable($0), nil, .feed(.search($0), readable($0))) }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("post")
        .navigationTitle("Post")
        .viewer($opened)
        .confirmationDialog("Remove the saved copy?", isPresented: $asksToRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { library.remove(post) }
        }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            action(marks.isFavourite(post) ? "heart.fill" : "heart", "Favourite", marks.isFavourite(post) ? .pink : nil) { marks.toggleFavourite(post) }
            action(marks.vote(post) == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", "Vote up", marks.vote(post) == 1 ? .green : nil) { marks.vote(1, post) }
            action(marks.vote(post) == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", "Vote down", marks.vote(post) == -1 ? .orange : nil) { marks.vote(-1, post) }
            download
        }
    }

    private func action(_ image: String, _ name: String, _ color: Color?, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: image).foregroundStyle(color ?? .primary).frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("action.\(name)")
        .accessibilityAddTraits(color == nil ? [] : .isSelected)
    }

    @ViewBuilder private var download: some View {
        if let entry = library.entry(post) {
            if entry.problem != nil {
                action("exclamationmark.arrow.circlepath", "Try the download again", .orange) { library.tryAgain(post) }
            } else if entry.stage == .media {
                action("ellipsis", "Loading, stop", .blue) { asksToRemove = true }
                    .overlay(alignment: .bottom) {
                        ProgressView(value: library.progress[post.id] ?? 0).labelsHidden().padding(.horizontal, 6).padding(.bottom, 4).allowsHitTesting(false)
                    }
            } else {
                action("checkmark.circle.fill", "Saved", .blue) { asksToRemove = true }
            }
        } else {
            action("arrow.down.to.line", "Download", nil) { library.add(post) }
        }
    }

    private var facts: String {
        var lines = [["\(post.score) points", "\(post.favourites) favourites"],
                     [["s": "Safe", "q": "Questionable", "e": "Explicit"][post.rating.rawValue] ?? "", post.ext.uppercased(), post.duration.map(clock) ?? ""],
                     ["\(post.original.width) × \(post.original.height)", megabytes(Int64(post.size))]]
        if let entry = library.entry(post) {
            lines.append([entry.problem ?? (entry.stage == .done ? (post.hasSound ? (entry.hasOriginalSound ? "Saved with the original sound" : "Saved with the site's sound") : "Saved")
                : entry.stage == .sound ? "Saved, getting the original sound" : "Loading")])
        }
        return lines.map { $0.filter { !$0.isEmpty }.joined(separator: " · ") }.joined(separator: "\n")
    }

    private func row(_ title: String, _ value: String?, _ route: Route) -> some View {
        NavigationLink(value: route) {
            HStack {
                Text(title).lineLimit(2)
                Spacer(minLength: 4)
                if let value { Text(value).foregroundStyle(.secondary) }
            }
            .font(.body)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct CommentsView: View {
    let post: Post
    @State private var comments: [TawnyKit.Comment]?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let problem { Text(problem) } else if comments == nil { ProgressView().frame(maxWidth: .infinity) }
                ForEach(comments ?? []) { comment in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(comment.creator_name ?? "Someone") · \(comment.score ?? 0)").font(.footnote).foregroundStyle(.secondary)
                        Text(plain(comment.body))
                    }
                }
            }
            .padding(.horizontal, 6)
        }
        .navigationTitle("Comments")
        .task {
            guard comments == nil else { return }
            do { comments = try await Session.shared.site.comments(on: post.id) } catch { problem = explain(error) }
        }
    }

    /// The site's markup without its marks.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[quote\][\s\S]*?\[/quote\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[/?[a-z]+(=[^\]]*)?\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #""([^"]+)":\S+"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
