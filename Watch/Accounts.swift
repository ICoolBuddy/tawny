import SwiftUI
import TawnyKit

/// Who is on, and turning on somebody else. Accounts are added on the iPhone, where the key can be pasted.
struct AccountsView: View {
    @ObservedObject private var session = Session.shared
    @State private var message: String?
    @State private var isAsking = false
    @State private var asks = false

    var body: some View {
        PanePage {
            ForEach(spots("account", session.names)) { spot in
                let at = spot.at
                let name = session.names[at], on = name == session.name
                Button { session.turnOn(name) } label: {
                    HStack(spacing: 9) {
                        Portrait(name: name)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                            if on, let count = session.account?.favorite_count { Text("\(short(count)) favourites").font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                        Spacer(minLength: 0)
                        if on { Tick(number: 0) }
                    }
                    .foregroundStyle(Color.words).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 54)
                    .pane(Outer.row(at, of: session.names.count))
                }
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("account.\(name)")
            }
            HStack(spacing: 2) {
                Button {
                    isAsking = true
                    message = nil
                    Task { message = await session.askPhone() ?? "Up to date."; isAsking = false }
                } label: { PaneLabel(image: "iphone", text: isAsking ? "Asking" : "Update", color: .amber).pane(.left) }
                    .disabled(isAsking).accessibilityIdentifier("accounts.update")
                Button { asks = true } label: { PaneLabel(image: "rectangle.portrait.and.arrow.right", text: "Sign out", color: .down).pane(.right) }
            }
            .padding(.top, 6)
            Text(message ?? "Add and remove accounts in Tawny on your iPhone. They appear here by themselves.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(8)
        }
        .buttonStyle(.safe)
        .screenTitle("Accounts")
        .confirmationDialog(session.names.count > 1 ? "Sign out all accounts on this Watch? Downloads and playlists stay." : "Sign out on this Watch? Downloads and playlists stay.", isPresented: $asks, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { session.staysOut = true; session.signOut() }
        }
    }
}

/// Says for a moment whose favourites a heart goes to now.
struct SwitchSign: View {
    let name: String
    @State private var isTogether = false
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: portraitHue(name), saturation: 0.7, brightness: 0.42), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 8) {
                Portrait(name: name, size: 74).scaleEffect(isTogether || isCalm ? 1 : 0.7).opacity(isTogether || isCalm ? 1 : 0)
                Text(name).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text("Favourites and votes go here").font(.footnote).foregroundStyle(Color.words.opacity(0.74)).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 10)
        }
        .foregroundStyle(Color.words)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.spring(duration: 0.3, bounce: 0.25)) { isTogether = true } }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("switched")
    }
}

// MARK: Settings

struct SettingsView: View {
    @AppStorage(Prefs.streamSide) private var streamSide = 720
    @AppStorage(Prefs.atEnd) private var atEnd = "repeat"
    @AppStorage(Prefs.playsOn) private var playsOn = true
    @AppStorage(Prefs.originalSound) private var originalSound = true
    @AppStorage(Prefs.haptics) private var haptics = true
    @ObservedObject private var library = Library.shared
    @ObservedObject private var session = Session.shared
    @ObservedObject private var lists = Lists.shared
    @State private var cached: Int64 = 0
    @State private var logSent = false

    var body: some View {
        PanePage {
            NavigationLink(value: Route.storage) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("\(megabytes(library.bytes + cached)) used").font(.body.weight(.semibold)); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.wordsThird) }
                    SpaceBar(downloads: library.bytes, seen: cached)
                    Text("\(megabytes(Library.free)) free").font(.footnote).foregroundStyle(Color.wordsSecond)
                }
                .foregroundStyle(Color.words).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .pane()
            }
            .accessibilityIdentifier("settings.storage")
            VStack(spacing: 2) {
                NavigationLink(value: Route.look) { RowLabel(image: "paintpalette", title: "Look", detail: "Text size, theme, posts").pane(.top) }.accessibilityIdentifier("settings.look")
                NavigationLink(value: Route.timelines) { RowLabel(image: "rectangle.stack", title: "Timelines", detail: lists.timelines.entries.map(\.title).joined(separator: ", ")).pane(.bottom) }.accessibilityIdentifier("settings.timelines")
            }
            .padding(.top, 4)
            SectionName("Streaming quality")
            Choice(options: [(480, "480"), (720, "720"), (100_000, "Best")], value: $streamSide)
            SectionName("When a video ends")
            Choice(options: [("repeat", "Play it again"), ("next", "Next video")], value: $atEnd)
            SectionName("Video and sound")
            Switch("Goes on with the wrist down", $playsOn, .top)
            Switch("Original sound in downloads", $originalSound, .bottom, "A second, larger download")
            SectionName("Watch")
            Switch("Taps on the wrist", $haptics, .top)
            NavigationLink(value: Route.hidden) { RowLabel(title: "Hidden tags", value: session.hiddenTags.isEmpty ? "None" : "\(session.hiddenTags.count)").pane([]) }.accessibilityIdentifier("settings.hidden")
            Button { Link.shared.send(log: Log.text); logSent = true } label: { RowLabel(title: logSent ? "Log sent" : "Send playback log", detail: "Times and button presses, nothing about posts").pane(.bottom) }.disabled(logSent)
        }
        .buttonStyle(.safe)
        .screenTitle("Settings")
        .onAppear { cached = Store.shared.bytes }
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
        Button { isOn.toggle(); Haptics.play(.click) } label: {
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

struct StorageView: View {
    @AppStorage(Prefs.cacheSize) private var limit = 500_000_000
    @ObservedObject private var library = Library.shared
    @State private var cached: Int64 = 0
    @State private var picked: Set<Int> = []

    var body: some View {
        let largest = Array(library.shelf.largest.prefix(12))
        PanePage {
            HStack(alignment: .firstTextBaseline) {
                Text(megabytes(library.bytes + cached)).font(.title3.weight(.bold))
                Spacer()
                Text("\(megabytes(Library.free)) free").font(.footnote).foregroundStyle(Color.wordsSecond)
            }
            .padding(.horizontal, 6)
            SpaceBar(downloads: library.bytes, seen: cached).padding(.horizontal, 6).padding(.bottom, 8)
            part(.amber, "Downloads", library.shelf.items.count == 1 ? "1 post" : "\(library.shelf.items.count) posts", library.bytes, .top)
            part(Look.shared.colours.mark[2], "Seen posts", "Automatic", cached, .bottom)
            SectionName("Keep seen posts, at most")
            Choice(options: Store.sizes.map { (Int($0), $0 >= 1_000_000_000 ? "\($0 / 1_000_000_000) GB" : "\($0 / 1_000_000)") }, value: $limit)
            Text("What you have not looked at for the longest time goes first. Downloads are never touched.").font(.footnote).foregroundStyle(Color.wordsSecond).padding(.horizontal, 10).padding(.vertical, 6)
            Button { Pictures.shared.clear(); cached = 0; Haptics.play(.success) } label: { RowLabel(image: "trash", title: "Clear seen posts", color: .down).pane() }.disabled(cached == 0).accessibilityIdentifier("storage.clear")
            if !largest.isEmpty {
                SectionName("Largest downloads")
                ForEach(spots("large", largest.map(\.id))) { spot in
                    let at = spot.at
                    let id = largest[at].id
                    Button { if picked.remove(id) == nil { picked.insert(id) }; Haptics.play(.click) } label: {
                        HStack(spacing: 8) {
                            Color.clear.frame(width: 56, height: 40).overlay { SavedPicture(post: largest[at].post, pixels: 130) }.clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(megabytes(largest[at].bytes)).font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(Color.words)
                            Spacer(minLength: 0)
                            Tick(number: picked.contains(id) ? 0 : nil)
                        }
                        .padding(4).padding(.trailing, 6).pane(Outer.row(at, of: largest.count))
                    }
                }
                if !picked.isEmpty {
                    Button { for id in picked { if let post = library.shelf.items[id]?.post { library.remove(post) } }; picked = []; Haptics.play(.success) } label: {
                        RowLabel(image: "trash", title: "Remove \(picked.count), \(megabytes(library.entries(Array(picked)).reduce(0) { $0 + $1.bytes }))", color: .down).pane()
                    }
                    .padding(.top, 4)
                }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Storage")
        .onAppear { cached = Store.shared.bytes }
        .onChange(of: limit) { Store.shared.makeRoom(); cached = Store.shared.bytes }
    }

    private func part(_ color: Color, _ title: String, _ detail: String, _ bytes: Int64, _ outer: Outer) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) { Text(title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8); Text(detail).font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(1) }
            Spacer(minLength: 0)
            Text(megabytes(bytes)).font(.footnote.weight(.semibold)).fixedSize()
        }
        .foregroundStyle(Color.words).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 46).pane(outer)
        .accessibilityElement(children: .combine)
    }
}

/// Tags left out on this Watch alone.
struct HiddenView: View {
    @ObservedObject private var session = Session.shared
    var body: some View {
        let tags = session.hiddenTags
        PanePage {
            if tags.isEmpty { Text("Hold a tag on a post to hide everything with it on this Watch. The blacklist of your account stays as it is.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10) }
            ForEach(spots("tag", tags)) { spot in
                let at = spot.at
                Button { session.show(tags[at]) } label: { RowLabel(title: readable(tags[at]), value: "Show").pane(Outer.row(at, of: tags.count)) }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Hidden tags")
    }
}
