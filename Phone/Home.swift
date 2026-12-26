import SwiftUI
import TawnyKit

/// The reader's lists side by side; the name of the one that is on is the title.
struct HomeView: View {
    let again: Int
    @ObservedObject private var lists = Lists.shared
    @State private var page = HomeView.start

    private static var start: String {
        let all = Lists.shared.timelines.entries.map(\.id), last = UserDefaults.standard.string(forKey: "lastPage") ?? ""
        return Look.shared.choices.start == .last && all.contains(last) ? last : all[0]
    }

    private var entry: Timelines.Entry { lists.timelines.entries.first { $0.id == page } ?? lists.timelines.entries[0] }

    var body: some View {
        VStack(spacing: 0) {
            HomeBar(page: $page, entry: entry)
            TabView(selection: $page) {
                ForEach(lists.timelines.entries) { entry in FeedView(model: .of(entry.feed), again: entry.id == page ? again : 0).tag(entry.id) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.black)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: page) { _, now in UserDefaults.standard.set(now, forKey: "lastPage") }
        .onChange(of: lists.timelines) { _, new in if !new.entries.contains(where: { $0.id == page }) { page = new.entries[0].id } }
        .onAppear { if !lists.timelines.entries.contains(where: { $0.id == page }) { page = lists.timelines.entries[0].id } }
    }
}

private struct HomeBar: View {
    @Binding var page: String
    let entry: Timelines.Entry
    @ObservedObject private var lists = Lists.shared

    var body: some View {
        HStack(spacing: 10) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(lists.timelines.entries) { one in
                            Button { withAnimation(.snappy) { page = one.id } } label: { PageName(title: one.title, isOn: one.id == page, model: .of(one.feed)) }.buttonStyle(.safe).id(one.id).accessibilityIdentifier("list.\(one.id)")
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 60)
                }
                .scrollIndicators(.hidden)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
                .onChange(of: page, initial: true) { _, now in withAnimation(.snappy) { reader.scrollTo(now, anchor: UnitPoint(x: 0.04, y: 0.5)) } }
            }
            ListMenu(model: .of(entry.feed), title: entry.title)
        }
        .padding(.trailing, 12)
        .frame(height: 54)
        .background { LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
    }
}

/// A name that also says what its list has to say.
private struct PageName: View {
    let title: String
    let isOn: Bool
    @ObservedObject var model: FeedModel
    @State private var isSlow = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(isOn ? Color.words : .wordsThird)
            if isOn {
                if isSlow { LoadingMark(size: 15) } else if let new = model.arrived {
                    Button { model.showArrived(); Haptics.play(.click) } label: { Text("\(new.count) new").font(.footnote.weight(.bold)).foregroundStyle(Color.ink).padding(.horizontal, 9).padding(.vertical, 4).background(Color.amber, in: Capsule()) }.buttonStyle(.safe).accessibilityIdentifier("arrived")
                } else if model.isOffline { Image(systemName: "wifi.slash").font(.footnote.weight(.bold)).foregroundStyle(Color.warn).accessibilityLabel("Offline") }
            }
        }
        .lineLimit(1).fixedSize()
        .task(id: model.state == .loading) {
            guard model.state == .loading else { isSlow = false; return }
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { isSlow = true }
        }
    }
}

/// What can be done with a whole list.
struct ListMenu: View {
    @ObservedObject var model: FeedModel
    let title: String
    @ObservedObject private var lists = Lists.shared
    @ObservedObject private var session = Session.shared
    @State private var asks = false

    /// A single tag can be followed.
    private var tag: String? {
        guard case .search(let text)? = model.feed, !text.contains(" "), !text.contains(":"), !text.contains("*"), !text.hasPrefix("-") else { return nil }
        return text
    }

    /// The videos with sound of this list, without their picture.
    private func listen() async {
        let answered = await model.load { model.posts.contains(where: Playback.canListen) }
        guard model.posts.contains(where: Playback.canListen) else { session.notice = answered ? "No videos with sound here." : "No connection. Try again."; return }
        Playback.shared.listen(to: model)
        Door.shared.isOpen = true
    }

    var body: some View {
        Menu {
            Picker("Show only", selection: Binding { model.only } set: { model.show(only: $0) }) { ForEach(Only.allCases, id: \.self) { Text($0.word).tag($0) } }.pickerStyle(.menu)
            Button("Listen", systemImage: "headphones") { Task { await listen() } }
            if let feed = model.feed {
                let on = lists.timelines.contains(feed)
                Button(on ? "Take off Home" : "Keep in Home", systemImage: on ? "rectangle.stack.badge.minus" : "rectangle.stack.badge.plus") { lists.change { if on { $0.remove(feed.key) } else { $0.add(.init(feed, title)) } } }
                    .disabled(on ? lists.timelines.entries.count == 1 : lists.timelines.isFull)
            }
            if let tag, let follows = session.follows {
                Button(follows[tag] != nil ? "Stop following" : "Follow \(readable(tag))", systemImage: follows[tag] != nil ? "bell.slash" : "bell") { Task { await session.toggleFollow(tag) } }
            }
            if let query = model.feed?.savable, session.searches != nil {
                Button(session.isSaved(query) ? "Remove from saved searches" : "Save this search", systemImage: session.isSaved(query) ? "bookmark.slash" : "bookmark") { if session.isSaved(query) { asks = true } else { Task { await session.toggleSaved(query) } } }
            }
            NavigationLink(value: Route.timelines) { Label("Change the lists", systemImage: "slider.horizontal.3") }
        } label: { Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.words).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle()) }
        .accessibilityLabel("More").accessibilityIdentifier("more")
        .task { if tag != nil { await session.loadFollows() }; if model.feed?.savable != nil { await session.loadSearches() } }
        .confirmationDialog("Remove it from the saved searches of your account?", isPresented: $asks, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let query = model.feed?.savable { Task { await session.toggleSaved(query) } } }
        }
    }
}

/// A list that was opened from somewhere.
struct FeedPage: View {
    let feed: Feed
    let title: String
    @StateObject private var model: FeedModel

    init(feed: Feed, title: String) {
        self.feed = feed
        self.title = title
        _model = StateObject(wrappedValue: .of(feed))
    }

    var body: some View {
        FeedView(model: model).screenTitle(title).toolbar { ToolbarItem(placement: .topBarTrailing) { ListMenu(model: model, title: title) } }
    }
}
