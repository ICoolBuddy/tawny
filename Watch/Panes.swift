import SwiftUI
import TawnyKit
import WatchKit

extension View {
    /// watchOS draws a plain title in one fixed colour and ignores every tint.
    func screenTitle(_ title: String) -> some View {
        navigationTitle { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.amber) }
    }
}

/// An icon over a word or a number, as wide as there is room.
struct PaneLabel: View {
    let image: String
    let text: String
    var color = Color.words
    var second = Color.wordsSecond
    var height: CGFloat = 48

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: image).font(.system(size: 18, weight: .semibold)).foregroundStyle(color).frame(height: 21)
            Text(text).font(.caption2.weight(.semibold)).foregroundStyle(second).lineLimit(1).minimumScaleFactor(0.8)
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
    /// Something new: the value stands on amber.
    var isNew = false
    var color = Color.amber
    var height: CGFloat = 46
    /// Of the title. Dark where the row lies on the colour of the theme.
    var words = Color.words

    var body: some View {
        HStack(spacing: 9) {
            if let image { Image(systemName: image).font(.system(size: 17, weight: .semibold)).foregroundStyle(color).frame(width: 22) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold)).lineLimit(detail == nil ? 2 : 1).minimumScaleFactor(0.85)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(2) }
            }
            Spacer(minLength: 2)
            if let value {
                Text(value).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(isNew ? Color.ink : .wordsSecond)
                    .padding(.horizontal, isNew ? 6 : 0).padding(.vertical, isNew ? 2 : 0)
                    .background(isNew ? Color.amber : .clear, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .foregroundStyle(words)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
    }
}

struct SectionName: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Color.wordsSecond).padding(.leading, 12).padding(.top, 10).padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Two or three choices, set in place.
struct Choice<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var value: Value
    var outer = Outer.all

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { at in
                let on = options[at].0 == value
                Button { value = options[at].0 } label: {
                    Text(options[at].1).font(.footnote.weight(.semibold)).foregroundStyle(on ? Color.ink : .words).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                        .padding(.horizontal, 2)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .pane(corners(at), on ? Color.amber : .pane)
                }
                .buttonStyle(.safe)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.12), value: value)
    }

    private func corners(_ at: Int) -> Outer {
        var mine: Outer = []
        if at == 0 { mine.formUnion(.left) }
        if at == options.count - 1 { mine.formUnion(.right) }
        return mine.intersection(outer)
    }
}

struct PanePage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { LazyVStack(spacing: 2) { content }.padding(.horizontal, 4).padding(.bottom, 10) }
    }
}

/// The Watch vibrates for these and nothing else. What a tap changes on the screen is seen, so it is silent.
enum Haptics {
    enum Kind {
        /// Something shown as done was taken back.
        case takenBack
        /// Something long is over, and not on the screen.
        case finished
        /// A drag has passed the point from which letting go does something.
        case passed
        /// Of the iPhone alone.
        case tick
    }
    @MainActor static func play(_ kind: Kind) {
        guard Prefs.isOn(Prefs.haptics) else { return }
        switch kind {
        case .takenBack: WKInterfaceDevice.current().play(.failure)
        case .finished: WKInterfaceDevice.current().play(.success)
        case .passed: WKInterfaceDevice.current().play(.click)
        case .tick: break
        }
    }
}
