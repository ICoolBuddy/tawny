import SwiftUI
import TawnyKit

/// How the reader wants the app to look. Whatever draws with these colours is drawn again when they change.
@Observable
final class Look: @unchecked Sendable {
    static let shared = Look()
    private(set) var choices = LookChoices()
    private(set) var colours = Colours(Theme.amber.palette)

    /// Made once for each theme: they are asked for all the time.
    struct Colours {
        let accent, ink, inkSecond, pane, paneHigh, words, second, third: Color
        let mark, blank: [Color]
        init(_ p: Palette) {
            accent = Color(hex: p.accent); ink = Color(hex: p.ink); inkSecond = Color(hex: p.inkSecond); pane = Color(hex: p.pane); paneHigh = Color(hex: p.paneHigh)
            words = Color(hex: p.words); second = Color(hex: p.second); third = Color(hex: p.third)
            mark = p.mark.map { Color(hex: $0) }; blank = p.blank.map { Color(hex: $0) }
        }
    }

    private init() {
        #if DEBUG
        // Tests begin with the usual look, whatever the last one left.
        if Demo.isOn, !UserDefaults.standard.bool(forKey: "TawnyDemoKeeps") {
            if let theme = UserDefaults.standard.string(forKey: "TawnyDemoTheme").flatMap(Theme.init) { choices.theme = theme; colours = Colours(theme.palette) }
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: "look"), let old = try? JSONDecoder().decode(LookChoices.self, from: data) { choices = old; colours = Colours(old.theme.palette) }
    }

    @MainActor func change(_ change: (inout LookChoices) -> Void) {
        var new = choices
        change(&new)
        guard new != choices else { return }
        if new.theme != choices.theme { colours = Colours(new.theme.palette) }
        choices = new
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: "look")
    }

    @MainActor func binding<Value>(_ path: WritableKeyPath<LookChoices, Value>) -> Binding<Value> { Binding { self.choices[keyPath: path] } set: { new in self.change { $0[keyPath: path] = new } } }
}

/// The text size chosen here, on top of the one of the system.
struct OwnTextSize: ViewModifier {
    @Environment(\.dynamicTypeSize) private var system

    func body(content: Content) -> some View {
        let all = DynamicTypeSize.allCases, at = all.firstIndex(of: system) ?? 3
        content.environment(\.dynamicTypeSize, all[min(all.count - 1, max(0, at + Look.shared.choices.textSteps))])
    }
}

/// Small numbers with a size of their own that still grow with the rest.
private struct Numerals: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ size: CGFloat, _ weight: Font.Weight) { _size = ScaledMetric(wrappedValue: size, relativeTo: .footnote); self.weight = weight }
    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight).monospacedDigit()) }
}

extension View {
    func numerals(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View { modifier(Numerals(size, weight)) }
}

/// The lists of the main screen. Each account has its own.
@MainActor
final class Lists: ObservableObject {
    static let shared = Lists()
    @Published private(set) var timelines = Timelines.standard
    /// How each list looked the last time.
    private(set) var shapes = Shapes()
    private var account = ""

    var feeds: [Feed] { timelines.entries.map(\.feed) }

    /// Also runs while `Session.shared` is being made: nothing in here may ask for it.
    func load(_ account: String) {
        self.account = account
        timelines = .standard
        shapes = Shapes()
        #if DEBUG
        if Demo.isOn, !UserDefaults.standard.bool(forKey: "TawnyDemoKeeps") { return }
        #endif
        guard !account.isEmpty else { return }
        if let data = Own.data("timelines", account), let old = try? JSONDecoder().decode(Timelines.self, from: data) { timelines = old }
        if let data = Own.data("shapes", account), let old = try? JSONDecoder().decode(Shapes.self, from: data) { shapes = old }
    }

    func change(_ change: (inout Timelines) -> Void) {
        var new = timelines
        change(&new)
        guard new != timelines else { return }
        let gone = timelines.entries.filter { !new.contains($0.feed) }
        timelines = new
        Own.set("timelines", account, try? JSONEncoder().encode(new))
        for entry in gone { FeedModel.forget(entry.feed) }
    }

    func learn(_ feed: Feed, _ posts: [Post]) {
        let before = shapes
        shapes.learn(feed, posts)
        if shapes != before { Own.set("shapes", account, try? JSONEncoder().encode(shapes)) }
    }
}

extension Feed {
    var image: String {
        switch self {
        case .subscriptions: "bell"
        case .hot, .popular: "flame"
        case .newest: "clock"
        case .favourites: "heart"
        case .upvoted: "arrowshape.up"
        case .saved: "bookmark"
        case .search: "magnifyingglass"
        case .pool: "book.closed"
        }
    }
}

/// One light that passes over what is not there yet.
private struct Passing: ViewModifier {
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.accessibilityReduceMotion) private var isCalm

    func body(content: Content) -> some View {
        content.overlay {
            if !isCalm {
                TimelineView(.animation(minimumInterval: 1 / 20, paused: isDimmed)) { time in
                    let part = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                    LinearGradient(colors: [.clear, .white.opacity(0.1), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 90).offset(x: -160 + 320 * part)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

struct Blank: View {
    var body: some View { LinearGradient(colors: Look.shared.colours.blank, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

/// A list of posts before its posts are known: in the shapes it had the last time, or in those that are usual for it.
struct WaitingPosts: View {
    let feed: Feed?
    let only: Only

    var body: some View {
        if case .pool? = feed {
            // Pages of a comic: as wide as the screen, tall, with nothing under them.
            VStack(spacing: 2) { ForEach(0..<2, id: \.self) { _ in Blank().aspectRatio(0.72, contentMode: .fit).modifier(Passing()).clipShape(RoundedRectangle(cornerRadius: 5)) } }.modifier(Loading())
        } else {
            let shapes = Lists.shared.shapes.expected(feed, only: only)
            VStack(spacing: Device.isPhone ? 14 : 8) { ForEach(shapes.indices, id: \.self) { card(shapes[$0]) } }.modifier(Loading())
        }
    }

    #if os(iOS)
    private func card(_ shape: Shapes.Shape) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Blank().aspectRatio(Card.box(shape.aspect), contentMode: .fit).modifier(Passing())
            HStack(spacing: 10) { RoundedRectangle(cornerRadius: 9).frame(width: 30, height: 30); Capsule().frame(width: 120, height: 11) }.frame(height: 36).padding(.horizontal, 14)
            HStack(spacing: 26) { ForEach(0..<3, id: \.self) { _ in Capsule().frame(width: 46, height: 9) } }.frame(height: 36).padding(.horizontal, 14)
        }
        .foregroundStyle(Color.pane)
    }
    #else
    private func card(_ shape: Shapes.Shape) -> some View {
        VStack(spacing: 2) {
            Blank().aspectRatio(Card.box(shape.aspect), contentMode: .fit).modifier(Passing()).clipShape(Outer.top.shape())
                .overlay(alignment: .bottomTrailing) {
                    if shape.isVideo { Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(Color.wordsThird).frame(width: 40, height: 20).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 7)).padding(6) }
                }
            HStack(spacing: 2) {
                Outer.bottomLeft.shape().fill(Color.pane).frame(width: 50).overlay { Image(systemName: "heart").font(.system(size: 19, weight: .semibold)).foregroundStyle(Color.paneHigh) }
                Outer.bottomRight.shape().fill(Color.pane).overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 6) { Capsule().frame(width: 74, height: 9); Capsule().frame(width: 48, height: 6) }.foregroundStyle(Color.paneHigh).padding(.leading, 11)
                }
            }
            .frame(height: 48)
        }
    }
    #endif
}

/// Rows before they are known: with a picture, a portrait or a line only, like what comes.
struct WaitingRows: View {
    enum Kind { case plain, cover, comment }
    var kind = Kind.plain
    var count = 4

    var body: some View {
        VStack(spacing: 2) { ForEach(0..<count, id: \.self) { row($0).modifier(Passing()).pane(Outer.row($0, of: count)) } }.modifier(Loading())
    }

    private func row(_ at: Int) -> some View {
        let long = [96, 70, 112, 84][at % 4]
        return Group {
            switch kind {
            case .plain: bar(long, 10).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            case .cover:
                HStack(spacing: 9) { Blank().frame(width: 36, height: 44).clipShape(RoundedRectangle(cornerRadius: 8)); VStack(alignment: .leading, spacing: 7) { bar(long, 10); bar(50, 7) } }
                    .padding(4).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            case .comment:
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 6) { Circle().fill(Color.paneHigh).frame(width: 20, height: 20); bar(60, 8) }; bar(150, 8); bar(long, 8) }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func bar(_ width: Int, _ height: CGFloat) -> some View { Capsule().fill(Color.paneHigh).frame(width: CGFloat(width), height: height) }
}

private struct Loading: ViewModifier {
    func body(content: Content) -> some View { content.accessibilityElement(children: .ignore).accessibilityLabel("Loading").accessibilityIdentifier("waiting") }
}

/// The whole picture in a box, never cut. What stays free beside it takes its colours.
struct WholePicture: View {
    let post: Post
    var url: URL?
    /// Width by height of the box.
    let box: CGFloat

    var body: some View {
        let aspect = CGFloat(min(20, max(0.05, post.aspect)))
        Color.clear.aspectRatio(box, contentMode: .fit)
            .overlay {
                ZStack {
                    if abs(aspect - box) > 0.02 {
                        Color.pane
                        if let wash = Washes.shared.image(post.id) { Image(uiImage: wash).resizable().interpolation(.high).opacity(0.45) }
                    }
                    PostPicture(post: post, url: url, mode: .fit).aspectRatio(aspect, contentMode: .fit)
                }
            }
            .clipped()
    }
}
