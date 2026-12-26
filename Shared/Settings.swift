import SwiftUI
import TawnyKit

struct LookView: View {
    private let look = Look.shared
    #if os(iOS)
    @AppStorage(Reel.key) private var autoplay = Autoplay.always
    #endif

    var body: some View {
        PanePage {
            SectionName("Text size")
            HStack(spacing: 2) {
                ForEach(LookChoices.textSizes.indices, id: \.self) { at in
                    let steps = LookChoices.textSizes[at], on = look.choices.textSteps == steps
                    Button { look.change { $0.textSteps = steps } } label: {
                        Text("A").font(.system(size: [13, 17, 22, 27][at], weight: .bold)).foregroundStyle(on ? Color.ink : .words).frame(maxWidth: .infinity, minHeight: 46)
                            .pane(at == 0 ? .left : at == LookChoices.textSizes.count - 1 ? .right : [], on ? Color.amber : .pane)
                    }
                    .accessibilityLabel(["Small", "Normal", "Large", "Largest"][at])
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("look.text.\(at)")
                }
            }
            SectionName("Theme")
            ForEach([0, 2, 4], id: \.self) { row in
                HStack(spacing: 2) { theme(row); theme(row + 1) }
            }
            SectionName("Posts")
            #if os(iOS)
            Switch("Whole pictures in lists", look.binding(\.showsWhole), .all, "Tall ones are not cut off")
            SectionName("Videos and GIFs play by themselves")
            Choice(options: [(Autoplay.always, "Always"), (.wifi, "On Wi-Fi"), (.never, "Never")], value: $autoplay)
            SectionName("Tawny opens with")
            Choice(options: [(LookChoices.Start.first, "First list"), (.last, "Last one")], value: look.binding(\.start))
            #else
            Switch("Colours of the picture", look.binding(\.tintsPanes), .top, "Behind the name and the heart")
            Switch("Whole pictures in lists", look.binding(\.showsWhole), [], "Tall ones are not cut off")
            Switch("Score, comments, age", look.binding(\.showsNumbers), .bottom, "Under the name")
            SectionName("Tawny opens with")
            Choice(options: [(LookChoices.Start.first, "First list"), (.menu, "Menu"), (.last, "Last one")], value: look.binding(\.start))
            #endif
        }
        .buttonStyle(.safe)
        .screenTitle("Look")
        .accessibilityIdentifier("look")
    }

    private func theme(_ at: Int) -> some View {
        let theme = Theme.allCases[at], colours = Look.Colours(theme.palette), on = look.choices.theme == theme
        let outer: Outer = [.topLeft, .topRight, [], [], .bottomLeft, .bottomRight][at]
        return Button { withAnimation(.easeOut(duration: 0.2)) { look.change { $0.theme = theme } } } label: {
            HStack(spacing: 8) {
                Mark(size: 22, colours: colours.mark)
                Text(theme.title).font(.footnote.weight(.semibold)).foregroundStyle(colours.words).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 46)
            .pane(outer, colours.pane)
            .overlay { if on { outer.shape().strokeBorder(colours.accent, lineWidth: 2) } }
        }
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("look.theme.\(theme.rawValue)")
    }
}

/// Which lists one swipes through, and in which order.
struct TimelinesView: View {
    @ObservedObject private var lists = Lists.shared
    @ObservedObject private var session = Session.shared
    @State private var lifted: String?
    @State private var saved: [Timelines.Entry] = []

    private static let usual: [Timelines.Entry] = [.init(.subscriptions, "Following"), .init(.hot, "Hot"), .init(.favourites, "Favourites"), .init(.newest, "Newest"), .init(.upvoted, "Upvoted"),
                                                   .init(.popular(.day), "Popular today"), .init(.popular(.week), "Popular this week"), .init(.popular(.month), "Popular this month")]

    private var recent: [Timelines.Entry] {
        (Own.string("recentSearches", session.id) ?? "").split(separator: "\n").prefix(6).map { .init(.search(String($0)), $0.split(separator: " ").map { readable(String($0)) }.joined(separator: ", ")) }
    }

    var body: some View {
        let mine = lists.timelines.entries
        PanePage {
            Text(lifted == nil ? "Tap a list to pick it up" : "Tap where it goes").font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).frame(maxWidth: .infinity, minHeight: 26)
            ForEach(spots("mine", mine.map(\.id))) { spot in
                let entry = mine[spot.at], outer = Outer.row(spot.at, of: mine.count)
                Button { tap(entry.id) } label: {
                    HStack(spacing: 0) {
                        RowLabel(image: entry.feed.image, title: entry.title)
                        Image(systemName: "line.3.horizontal").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.wordsThird).padding(.trailing, 12)
                    }
                    .pane(outer)
                }
                .overlay { if lifted == entry.id { outer.shape().stroke(Color.amber, lineWidth: 2) } }
                .scaleEffect(lifted == entry.id ? 1.03 : 1)
                .zIndex(lifted == entry.id ? 1 : 0)
                .accessibilityIdentifier("timeline.\(entry.id)")
                .accessibilityAction(named: "Move up") { lists.change { $0.move(entry.id, to: spot.at - 1) } }
                .accessibilityAction(named: "Move down") { lists.change { $0.move(entry.id, to: spot.at + 1) } }
            }
            if let lifted {
                Button { lists.change { $0.remove(lifted) }; self.lifted = nil } label: { RowLabel(image: "minus.circle", title: "Take out", color: .down).pane() }
                    .disabled(mine.count == 1).padding(.top, 4).accessibilityIdentifier("timeline.takeOut")
            }
            if lists.timelines.isFull {
                Text("Eight lists are the most. Take one out to add another.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10)
            } else {
                block("Add", Self.usual)
                block("Saved searches", saved)
                block("Followed tags", (session.follows ?? [:]).keys.sorted().prefix(60).map { .init(.search($0), readable($0)) })
                block("Recent searches", recent)
                #if os(watchOS)
                TextFieldLink(prompt: Text("Tag")) { RowLabel(image: "plus", title: "Another tag", height: 48).pane() } onSubmit: { add(typed: $0) }
                .padding(.top, 8)
                .accessibilityIdentifier("timelines.tag")
                #endif
            }
        }
        .buttonStyle(.safe)
        .animation(.snappy(duration: 0.25), value: lists.timelines)
        .animation(.snappy(duration: 0.2), value: lifted)
        .screenTitle("Timelines")
        .accessibilityIdentifier("timelines")
        .task {
            await session.loadFollows()
            if let all = try? await session.site.savedSearches() {
                saved = all.map { one in .init(.saved(one.id), readable([one.name, one.query].compactMap { $0 }.first { !$0.isEmpty } ?? "Search")) }
            }
        }
    }

    @ViewBuilder private func block(_ title: String, _ all: [Timelines.Entry]) -> some View {
        let free = all.filter { !lists.timelines.contains($0.feed) }
        if !free.isEmpty {
            SectionName(title)
            ForEach(spots(title, free.map(\.id))) { spot in
                let entry = free[spot.at]
                Button { add(entry) } label: {
                    HStack(spacing: 0) {
                        RowLabel(image: entry.feed.image, title: entry.title, color: .wordsSecond)
                        Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.amber).padding(.trailing, 12)
                    }
                    .pane(Outer.row(spot.at, of: free.count))
                }
                .accessibilityIdentifier("add.\(entry.id)")
            }
        }
    }

    private func add(typed text: String) {
        let tag = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "_")
        if !tag.isEmpty { add(.init(.search(tag), readable(tag))) }
    }

    private func add(_ entry: Timelines.Entry) { lists.change { $0.add(entry) } }

    private func tap(_ id: String) {
        guard let from = lifted else { lifted = id; return }
        if from != id, let at = lists.timelines.entries.firstIndex(where: { $0.id == id }) { lists.change { $0.move(from, to: at) } }
        lifted = nil
    }
}

/// On and off in a pane; the whole pane switches.
struct Switch: View {
    let title: String
    @Binding var isOn: Bool
    let outer: Outer
    let detail: String?

    init(_ title: String, _ isOn: Binding<Bool>, _ outer: Outer, _ detail: String? = nil) { self.title = title; _isOn = isOn; self.outer = outer; self.detail = detail }

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 2)
                Tick(number: isOn ? 0 : nil)
            }
            .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 46)
            .pane(outer)
        }
        .buttonStyle(.safe)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

struct SpaceBar: View {
    let downloads: Int64
    let seen: Int64

    var body: some View {
        GeometryReader { space in
            let all = Double(max(1, downloads + seen + Library.free)), width = space.size.width
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 3).fill(Color.amber).frame(width: part(downloads, all, width))
                RoundedRectangle(cornerRadius: 3).fill(Look.shared.colours.mark[2]).frame(width: part(seen, all, width))
                RoundedRectangle(cornerRadius: 3).fill(Color.paneHigh)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    /// Something that is there can be seen, however small it is.
    private func part(_ bytes: Int64, _ all: Double, _ width: CGFloat) -> CGFloat { bytes == 0 ? 0 : max(4, (width - 4) * Double(bytes) / all) }
}

/// Tags left out on this Watch alone.
struct HiddenView: View {
    @ObservedObject private var session = Session.shared
    var body: some View {
        let tags = session.hiddenTags
        PanePage {
            if tags.isEmpty { Text("Hold a tag on a post to hide everything with it on this \(Device.name). The blacklist of your account stays as it is.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10) }
            ForEach(spots("tag", tags)) { spot in
                let at = spot.at
                Button { session.show(tags[at]) } label: { RowLabel(title: readable(tags[at]), value: "Show").pane(Outer.row(at, of: tags.count)) }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Hidden tags")
    }
}

struct Tick: View {
    /// Nil: not ticked. 0: ticked without a number.
    let number: Int?
    var body: some View {
        RoundedRectangle(cornerRadius: 7).fill(number == nil ? .black.opacity(0.4) : Color.amber)
            .overlay { if number == nil { RoundedRectangle(cornerRadius: 7).stroke(Color.wordsThird, lineWidth: 1.5) } else if let number, number > 0 { Text("\(number)").font(.footnote.weight(.bold)).foregroundStyle(Color.ink) } else { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.ink) } }
            .frame(width: 24, height: 24)
            .animation(.easeOut(duration: 0.12), value: number)
    }
}
