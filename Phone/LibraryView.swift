import SwiftUI
import TawnyKit

/// Everything saved on this iPhone.
struct LibraryView: View {
    enum Order: String, CaseIterable {
        case newest, largest, artist
        var word: String { ["newest": "Newest first", "largest": "Largest first", "artist": "By artist"][rawValue] ?? "" }
    }

    @ObservedObject private var library = Library.shared
    @ObservedObject private var sync = Sync.shared
    @AppStorage("libraryOrder") private var order = Order.newest
    @State private var kind = Only.all
    @State private var opened: Opened?
    /// Nil: a tap opens a post. Otherwise it chooses one.
    @State private var picking: Picking?
    @State private var width: CGFloat = 1
    @State private var asks = false
    /// Where the finger went first: sideways chooses, up or down scrolls.
    @State private var slides: Bool?
    /// Lifting the finger after a short slide is a tap for the tile it began on, too, which would take that one back.
    @State private var slidAt = Date.distantPast
    @Namespace private var pictures

    private static let grid = GridPlaces(columns: 3, gap: 3, aspect: 0.82)

    private var entries: [Library.Entry] {
        let shown = library.shelf.newest.filter { kind.shows($0.post) }
        switch order {
        case .newest: return shown
        case .largest: return shown.sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) }
        // Without a name at the end.
        case .artist: return shown.sorted { ($0.post.artists.first ?? "\u{10FFFF}", $1.id) < ($1.post.artists.first ?? "\u{10FFFF}", $0.id) }
        }
    }

    var body: some View {
        let entries = entries
        ScrollView {
            VStack(spacing: 3) {
                if library.isEmpty { empty } else {
                    Choice(options: [(Only.all, "All"), (.pictures, "Pictures"), (.video, "Video"), (.sound, "Sound")], value: $kind)
                    if picking == nil, sync.hasWatch { NavigationLink(value: Route.watch) { WatchRow().pane(.all, corner: 16) }.accessibilityIdentifier("library.watch").padding(.top, 5) }
                    line(entries)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: Self.grid.columns), spacing: 3) {
                        ForEach(entries) { entry in button(entry, entries) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .coordinateSpace(.named("library"))
                    .simultaneousGesture(slide(entries.map(\.id)), isEnabled: picking != nil)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 30)
        }
        .scrollDisabled(slides == true)
        .background(Color.black).buttonStyle(.safe)
        .navigationTitle(title)
        .toolbar {
            if !library.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(picking == nil ? "Choose" : "Done") { withAnimation(.snappy) { picking = picking == nil ? Picking() : nil }; slides = nil }.accessibilityIdentifier("library.choose")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if let picking { bar(picking) } }
        .viewer($opened, from: pictures)
        .onChange(of: Set(library.shelf.items.keys)) { _, there in
            picking?.keep(only: there)
            if there.isEmpty { picking = nil }
        }
        // What is not shown is not chosen: nobody shall remove what cannot be seen.
        .onChange(of: kind) { picking?.keep(only: Set(self.entries.map(\.id))) }
    }

    // MARK: Choosing

    private var chosen: [Library.Entry] { library.entries(Array(picking?.ids ?? [])) }
    private var title: String { picking.map { $0.ids.isEmpty ? "Choose" : "\($0.ids.count) chosen" } ?? "Library" }

    private var question: String {
        let ids = picking?.ids ?? [], lists = library.shelf.comics.map(\.posts) + library.shelf.playlists.map(\.posts)
        let isUsed = lists.contains { !ids.isDisjoint(with: $0) }
        return "Remove \(ids.count == 1 ? "this post" : "\(ids.count) posts") from this iPhone?" + (isUsed ? " They leave their comics and playlists, too." : "")
    }

    private func slide(_ order: [Int]) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("library"))
            .onChanged { value in
                if slides == nil { slides = abs(value.translation.width) > abs(value.translation.height) }
                guard slides == true, let place = Self.grid.place(x: value.location.x, y: value.location.y, width: width, count: order.count) else { return }
                let before = picking?.ids
                if picking?.isSliding == false, let start = Self.grid.place(x: value.startLocation.x, y: value.startLocation.y, width: width, count: order.count) { picking?.begin(at: start, in: order) }
                picking?.slide(to: place, in: order)
                slidAt = Date()
                if picking?.ids != before { Haptics.play(.tick) }
            }
            .onEnded { _ in
                if slides == true { slidAt = Date() }
                slides = nil
                picking?.end()
            }
    }

    private func bar(_ picking: Picking) -> some View {
        HStack(spacing: 8) {
            if sync.hasWatch {
                Button {
                    // In the order of the page: what stands first is loaded first.
                    sync.send(entries.filter { picking.ids.contains($0.id) }.map(\.post))
                    withAnimation(.snappy) { self.picking = nil }
                } label: { choice("applewatch", "To Watch", .amber, picking) }.accessibilityIdentifier("library.toWatch")
            }
            Button { asks = true } label: { choice("trash", picking.ids.isEmpty ? "Remove" : "Remove, \(megabytes(chosen.reduce(0) { $0 + $1.bytes }))", .down, picking) }.accessibilityIdentifier("library.remove")
        }
        .buttonStyle(.safe).disabled(picking.ids.isEmpty).padding(.horizontal, 8).padding(.bottom, 6)
        // Here, so that it opens beside the button.
        .confirmationDialog(question, isPresented: $asks, titleVisibility: .visible) {
            let there = Set(chosen.map(\.id)).filter { sync.list.wishes[$0] != nil }
            Button(there.isEmpty ? "Remove" : "Remove from this iPhone", role: .destructive) { removeChosen() }
            if !there.isEmpty { Button("From the iPhone and the Watch", role: .destructive) { sync.takeOff(there); removeChosen() } }
        }
    }

    private func removeChosen() {
        library.remove(chosen.map(\.post))
        withAnimation(.snappy) { picking = nil }
    }

    private func choice(_ image: String, _ text: String, _ color: Color, _ picking: Picking) -> some View {
        HStack(spacing: 10) { Image(systemName: image).font(.system(size: 18, weight: .semibold)); Text(text).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
            .foregroundStyle(picking.ids.isEmpty ? Color.wordsThird : color).frame(maxWidth: .infinity, minHeight: 58).pane(.all, corner: 26)
    }

    // MARK: Parts

    /// How much there is, and in which order.
    private func line(_ entries: [Library.Entry]) -> some View {
        HStack {
            Text(picking != nil ? "Slide across pictures to choose many" : "\(entries.count == 1 ? "1 post" : "\(entries.count) posts"), \(megabytes(entries.reduce(0) { $0 + $1.bytes }))").foregroundStyle(Color.wordsSecond)
            Spacer()
            Menu { Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.word).tag($0) } } } label: { Text(order.word).foregroundStyle(Color.amber).frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("library.order")
        }
        .font(.subheadline.weight(.semibold)).padding(.horizontal, 8)
    }

    @ViewBuilder private func button(_ entry: Library.Entry, _ entries: [Library.Entry]) -> some View {
        let isChosen = picking?.ids.contains(entry.id) == true
        Button {
            if picking != nil {
                guard slides != true, Date().timeIntervalSince(slidAt) > 0.3 else { return }
                picking?.toggle(entry.id)
                return
            }
            let list = FeedModel(feed: nil)
            list.show(entries.filter { $0.file != nil }.map(\.post))
            opened = Opened(post: entry.post, list: list)
        } label: { tile(entry, isChosen) }
        .disabled(picking == nil && entry.file == nil)
        .contextMenu {
            if picking == nil {
                NavigationLink(value: Route.post(entry.post)) { Label("Open post", systemImage: "text.below.photo") }
                if sync.hasWatch {
                    if sync.list.wishes[entry.id] == nil || sync.state(entry.id) == .removed { Button("Send to the Watch", systemImage: "applewatch") { sync.send([entry.post]) } } else { Button("Take off the Watch", systemImage: "applewatch.slash") { sync.takeOff([entry.id]) } }
                }
                Button("Remove", systemImage: "trash", role: .destructive) { library.remove(entry.post) }
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("saved.\(entry.id)")
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line").font(.system(size: 40, weight: .semibold)).foregroundStyle(Color.amber)
            Text("Nothing saved yet").font(.title3.weight(.bold))
            Text("Tap Save below a post. It stays here, also without a connection.").foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center)
        }
        .foregroundStyle(Color.words).padding(.top, 140).padding(.horizontal, 30)
    }

    private func tile(_ entry: Library.Entry, _ isChosen: Bool) -> some View {
        let part = entry.file != nil ? 1 : library.progress[entry.id] ?? 0
        return Color.clear.aspectRatio(Self.grid.aspect, contentMode: .fit)
            .overlay { PostPicture(post: entry.post, url: library.poster(for: entry.post), pixels: 420).opacity(entry.file == nil ? 0.45 : 1) }
            .overlay(alignment: .bottom) { if entry.file == nil { GeometryReader { space in Color.amber.opacity(0.35).frame(height: space.size.height * part).frame(maxHeight: .infinity, alignment: .bottom) } } }
            .overlay(alignment: .bottomTrailing) { Badge(post: entry.post, isSaved: false) }
            .overlay { if let problem = entry.problem { Text(problem).font(.caption.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(Color.warn).padding(6) } }
            .overlay(alignment: .topLeading) { if picking != nil { mark(isChosen) } }
            .overlay(alignment: .topTrailing) { WatchSign(state: sync.state(entry.id)).padding(6) }
            .cut(RoundedRectangle(cornerRadius: 10))
            .matchedTransitionSource(id: entry.id, in: pictures)
    }

    private func mark(_ isChosen: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9).fill(isChosen ? Color.amber : .black.opacity(0.35)).frame(width: 30, height: 30)
            .overlay { if isChosen { Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.ink) } else { RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.65), lineWidth: 2) } }
            .padding(7).accessibilityHidden(true)
    }
}
