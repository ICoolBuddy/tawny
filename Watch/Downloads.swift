import SwiftUI
import TawnyKit

/// Everything that is on the Watch, as pictures: names look all the same when an artist is saved often.
struct LibraryView: View {
    enum Part: Hashable { case all, video, pictures, comics }
    @ObservedObject private var library = Library.shared
    @State private var part = Part.all
    @State private var opened: Opened?
    @State private var held: Library.Entry?
    @State private var heldComic: Shelf.Comic?

    var body: some View {
        let entries = library.entries(library.shelf.alone).filter { part == .all || (part == .video) == ($0.post.kind == .video) }
        PanePage {
            if library.isEmpty {
                Image(systemName: "arrow.down.to.line").font(.title2.weight(.semibold)).foregroundStyle(Color.amber).padding(.top, 14)
                Text("Nothing saved yet").font(.body.weight(.semibold))
                Text("Open a post and tap the arrow. It is here without a connection then.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(.horizontal, 8)
            } else {
                Choice(options: [(Part.all, "All"), (.video, "Video"), (.pictures, "Pics"), (.comics, "Comics")], value: $part)
                if library.isWaitingForNetwork { Label("Waiting for a connection", systemImage: "wifi.slash").font(.footnote).foregroundStyle(Color.warn).padding(4) }
                if part != .comics, part != .pictures, library.list.posts.contains(where: \.hasSound) {
                    Button { if let first = library.list.posts.first(where: \.hasSound) { opened = Opened(post: first, list: library.list, listens: true) } } label: { RowLabel(image: "headphones", title: "Listen").pane() }
                        .accessibilityIdentifier("library.listen").padding(.vertical, 4)
                }
                if part == .all || part == .comics {
                    let comics = library.shelf.comics
                    ForEach(spots("comic", comics.map(\.id))) { spot in
                        let at = spot.at
                        NavigationLink(value: Route.comic(comics[at].id)) { row(comics[at]).pane(Outer.row(at, of: comics.count)) }
                            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in SwipeGuard.hold(); heldComic = comics[at] })
                            .accessibilityIdentifier("comic.\(comics[at].id)")
                    }
                    if comics.isEmpty, part == .comics { Text("Save a whole comic with the … button while you read it.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10) }
                }
                if part != .comics {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)], spacing: 2) {
                        ForEach(entries) { entry in
                            Button { if entry.problem != nil { library.tryAgain([entry.id]) } else { opened = Opened(post: entry.post, list: library.list) } } label: { tile(entry) }
                                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in SwipeGuard.hold(); held = entry })
                                .accessibilityLabel("\(entry.post.artists.first.map(readable) ?? "Unknown artist"), \(status(entry))")
                                .accessibilityIdentifier("saved.\(entry.id)")
                        }
                    }
                    .padding(.top, 4)
                }
                Text("\(megabytes(library.bytes)) saved, \(megabytes(Library.free)) free").font(.footnote).foregroundStyle(Color.wordsSecond).padding(.top, 8)
            }
        }
        .buttonStyle(.safe)
        .animation(.snappy(duration: 0.25), value: part)
        .screenTitle("Downloads")
        .onAppear { library.isLookedAt = true }.onDisappear { library.isLookedAt = false }
        .viewer($opened)
        .confirmationDialog(held.map { "\($0.post.artists.first.map(readable) ?? "Post"), \(megabytes($0.bytes))" } ?? "", isPresented: Binding { held != nil } set: { if !$0 { held = nil } }, titleVisibility: .visible) {
            if let held { Button("Remove", role: .destructive) { library.removeFromList([held.id]) } }
        }
        .confirmationDialog(heldComic?.title ?? "", isPresented: Binding { heldComic != nil } set: { if !$0 { heldComic = nil } }, titleVisibility: .visible) {
            if let heldComic {
                let broken = library.entries(heldComic.posts).filter { $0.problem != nil }.map(\.id)
                if !broken.isEmpty { Button("Try Again") { library.tryAgain(broken) } }
                Button("Remove", role: .destructive) { library.remove(comic: heldComic.id) }
            }
        }
    }

    /// While it loads the picture is dark and gets light from below.
    private func tile(_ entry: Library.Entry) -> some View {
        let part = entry.file != nil ? 1 : library.progress[entry.id] ?? 0
        return Color.clear.frame(height: 70)
            .overlay { SavedPicture(post: entry.post) }
            .overlay(alignment: .top) { if part < 1 { GeometryReader { space in Color.black.opacity(0.62).frame(height: space.size.height * (1 - part)) } } }
            .overlay(alignment: .bottomTrailing) {
                if entry.problem != nil || part < 1 || entry.post.duration != nil {
                    Group {
                        if entry.problem != nil { Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(Color.warn) } else if part < 1 { Text("\(Int(part * 100)) %") } else if let seconds = entry.post.duration { Text(clock(seconds)) }
                    }
                    .numerals(11).foregroundStyle(Color.words)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).padding(4)
                }
            }
            .cut(RoundedRectangle(cornerRadius: 9))
            .animation(.linear(duration: 0.3), value: part)
    }

    private func row(_ comic: Shelf.Comic) -> some View {
        let pages = library.entries(comic.posts), ready = pages.filter { $0.stage != .media }.count, failed = pages.contains { $0.problem != nil }
        return HStack(spacing: 9) {
            Color.paneHigh.frame(width: 40, height: 50).overlay { if let first = pages.first { SavedPicture(post: first.post, pixels: 130) } }.clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(comic.title).font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(2).multilineTextAlignment(.leading)
                Text(ready < pages.count ? "\(ready) of \(pages.count) pages" : "\(ready) pages, \(megabytes(pages.reduce(0) { $0 + $1.bytes }))").font(.footnote).foregroundStyle(failed ? Color.warn : .wordsSecond)
                if ready < pages.count, !failed { Parts(lengths: [1], at: 0, part: Double(ready) / Double(max(1, pages.count)), height: 4) }
            }
            Spacer(minLength: 0)
        }
        .padding(5).padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func status(_ entry: Library.Entry) -> String {
        if let problem = entry.problem { return problem }
        return entry.file == nil ? library.progress[entry.id].map { "Loading, \(Int($0 * 100)) %" } ?? "Loading" : [entry.post.duration.map(span), megabytes(entry.bytes)].compactMap { $0 }.joined(separator: ", ")
    }
}
