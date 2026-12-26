import SwiftUI
import TawnyKit

/// An icon over a word or a number, as wide as there is room.
struct PaneLabel: View {
    let image: String
    let text: String
    var color = Color.words
    var second = Color.wordsSecond
    var height: CGFloat = 58

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: image).font(.system(size: 19, weight: .semibold)).foregroundStyle(color).frame(height: 24)
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(second).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: height)
    }
}

/// A row that leads somewhere or does something.
struct RowLabel: View {
    var image: String?
    let title: String
    var detail: String?
    var value: String?
    var isNew = false
    var color = Color.amber
    var height: CGFloat = 56
    var words = Color.words
    /// It leads to another page.
    var leads = false

    var body: some View {
        HStack(spacing: 14) {
            if let image { Image(systemName: image).font(.system(size: 19, weight: .semibold)).foregroundStyle(color).frame(width: 28) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.wordsSecond).lineLimit(2).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 4)
            if let value {
                Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(isNew ? Color.ink : .wordsSecond)
                    .padding(.horizontal, isNew ? 8 : 0).padding(.vertical, isNew ? 3 : 0).background(isNew ? Color.amber : .clear, in: RoundedRectangle(cornerRadius: 9))
            }
            if leads { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.wordsThird) }
        }
        .foregroundStyle(words)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
    }
}

struct SectionName: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.wordsSecond).padding(.leading, 16).padding(.top, 20).padding(.bottom, 5)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Two or three choices, set in place.
struct Choice<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var value: Value

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { at in
                let on = options[at].0 == value
                Button { value = options[at].0 } label: {
                    Text(options[at].1).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Color.ink : .words).lineLimit(2).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .pane((at == 0 ? Outer.left : []).union(at == options.count - 1 ? .right : []), on ? Color.amber : .pane)
                }
                .buttonStyle(.safe)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.12), value: value)
    }
}

/// A page made of blocks of panes.
struct PanePage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { LazyVStack(spacing: 3) { content }.padding(.horizontal, 8).padding(.bottom, 24) }.background(Color.black)
    }
}

/// Every button of the app: plain, gives way a little when pressed.
struct SafeButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var isCalm
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !isCalm ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SafeButtonStyle { static var safe: SafeButtonStyle { SafeButtonStyle() } }

extension View {
    func screenTitle(_ title: String) -> some View { navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
    /// Sheets are covered by the window of `Cover`; nothing to do here.
    func privacyCover() -> some View { self }
}

/// Few, and each means something: a heart or a vote, a tile passed while sliding, something finished, something taken back.
enum Haptics {
    enum Kind { case takenBack, finished, passed, tick }
    @MainActor static func play(_ kind: Kind) {
        guard Prefs.isOn(Prefs.haptics) else { return }
        switch kind {
        case .takenBack: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .finished: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .passed, .tick: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}
