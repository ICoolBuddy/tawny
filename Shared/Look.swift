import SwiftUI
import TawnyKit

// MARK: Colours

extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }

    // These come from the chosen theme.
    static var pane: Color { Look.shared.colours.pane }
    static var paneHigh: Color { Look.shared.colours.paneHigh }
    static var words: Color { Look.shared.colours.words }
    static var wordsSecond: Color { Look.shared.colours.second }
    static var wordsThird: Color { Look.shared.colours.third }
    /// Chosen, playing, saved, new. Amber unless another theme is on.
    static var amber: Color { Look.shared.colours.accent }
    static var ink: Color { Look.shared.colours.ink }
    static var inkSecond: Color { Look.shared.colours.inkSecond }
    static let heart = Color(hex: 0xFF6B93), heartPane = Color(hex: 0x5A1E33), heartWords = Color(hex: 0xFFC2D2)
    static let up = Color(hex: 0x5CC46B), upInk = Color(hex: 0x06230B), down = Color(hex: 0xFF7A6B), downInk = Color(hex: 0x2A0703)
    static let warn = Color(hex: 0xFFA45C), saving = Color(hex: 0x7A4B12)

    /// The site's colours for the kinds of tags, made lighter for black.
    static func category(_ name: String) -> Color {
        switch name {
        case "artist": Color(hex: 0xF2B53A)
        case "contributor": Color(hex: 0xC8C6D0)
        case "copyright": Color(hex: 0xEC7BEF)
        case "character": Color(hex: 0x5FCB6A)
        case "species": Color(hex: 0xFF8D55)
        case "lore": Color(hex: 0x5DB37E)
        case "meta": Color(hex: 0xF1ECE4)
        case "invalid": Color(hex: 0xFF6B6B)
        default: Color(hex: 0xB4C7D9)
        }
    }
}

/// What a post's panes are coloured with: taken from its picture, or plain when that has no colour.
struct Tint: Equatable {
    var left = Color.pane, right = Color.pane, handle = Color.paneHigh

    static var plain: Tint { Tint() }
    init() {}
    init(_ wash: Wash?) {
        guard let wash, Look.shared.choices.tintsPanes else { return }
        if !wash.left.isGrey { left = Self.pane(wash.left) }
        if !wash.right.isGrey {
            right = Self.pane(wash.right)
            handle = Color(hue: wash.right.hue, saturation: min(0.74, max(0.4, wash.right.strength)), brightness: 0.48)
        }
    }
    private static func pane(_ tone: Wash.Tone) -> Color { Color(hue: tone.hue, saturation: min(0.74, tone.strength), brightness: 0.23) }
}

/// The colours of posts that were seen: 60 bytes each, kept for the next start.
final class Washes: @unchecked Sendable {
    static let shared = Washes()
    private let lock = NSLock()
    private let file = URL.cachesDirectory.appending(path: "washes.bin")
    private static let most = 2000, entry = 68
    private var known: [Int: Wash] = [:]
    private var order: [Int] = []
    private let images = NSCache<NSNumber, UIImage>()
    private var hasNew = false

    private init() {
        images.countLimit = 60
        guard let data = try? Data(contentsOf: file) else { return }
        let bytes = [UInt8](data)
        for start in stride(from: 0, to: bytes.count - bytes.count % Self.entry, by: Self.entry) {
            var id = 0
            for at in 0..<8 { id |= Int(bytes[start + at]) << (8 * at) }
            if known[id] == nil, let wash = Wash(pixels: Array(bytes[(start + 8)..<(start + Self.entry)])) { known[id] = wash; order.append(id) }
        }
    }

    subscript(_ id: Int) -> Wash? { lock.withLock { known[id] } }

    /// Draws the picture into its few points.
    @discardableResult
    func learn(_ id: Int, _ image: UIImage) -> Wash? {
        if let there = self[id] { return there }
        guard let picture = image.cgImage,
              let context = CGContext(data: nil, width: Wash.width, height: Wash.height, bitsPerComponent: 8, bytesPerRow: Wash.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: Wash.width, height: Wash.height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: Wash.width * Wash.height * 4)
        var pixels: [UInt8] = []
        for at in 0..<(Wash.width * Wash.height) { pixels += [bytes[at * 4], bytes[at * 4 + 1], bytes[at * 4 + 2]] }
        guard let wash = Wash(pixels: pixels) else { return nil }
        lock.withLock {
            if known[id] == nil { order.append(id) }
            known[id] = wash
            hasNew = true
        }
        return wash
    }

    /// The few points as a picture, to be drawn large and soft.
    func image(_ id: Int) -> UIImage? {
        if let ready = images.object(forKey: NSNumber(value: id)) { return ready }
        guard let wash = self[id] else { return nil }
        var bytes: [UInt8] = []
        for at in 0..<(Wash.width * Wash.height) { bytes += [wash.pixels[at * 3], wash.pixels[at * 3 + 1], wash.pixels[at * 3 + 2], 255] }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let picture = CGImage(width: Wash.width, height: Wash.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Wash.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: picture)
        images.setObject(image, forKey: NSNumber(value: id))
        return image
    }

    func write() {
        let data = lock.withLock { () -> Data? in
            guard hasNew else { return nil }
            hasNew = false
            if order.count > Self.most { for id in order.prefix(order.count - Self.most) { known[id] = nil }; order.removeFirst(order.count - Self.most) }
            var bytes: [UInt8] = []
            for id in order {
                guard let wash = known[id] else { continue }
                for at in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: id >> (8 * at))) }
                bytes += wash.pixels
            }
            return Data(bytes)
        }
        if let data { try? data.write(to: file, options: .atomic) }
    }

    func clear() {
        lock.withLock { known = [:]; order = []; hasNew = false }
        images.removeAllObjects()
        try? FileManager.default.removeItem(at: file)
    }
}

// MARK: Panes

/// Which corners of a pane lie at the outside of its block: these are round, the others nearly square.
struct Outer: OptionSet {
    let rawValue: Int
    static let topLeft = Outer(rawValue: 1), topRight = Outer(rawValue: 2), bottomLeft = Outer(rawValue: 4), bottomRight = Outer(rawValue: 8)
    static let all: Outer = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    static let left: Outer = [.topLeft, .bottomLeft], right: Outer = [.topRight, .bottomRight], top: Outer = [.topLeft, .topRight], bottom: Outer = [.bottomLeft, .bottomRight]

    /// Of a row in a block of `count` rows.
    static func row(_ at: Int, of count: Int) -> Outer { (at == 0 ? Outer.top : []).union(at == count - 1 ? .bottom : []) }

    /// Of a corner at the outside, and of one inside a block.
    static let big: CGFloat = Device.isPhone ? 24 : 20, small: CGFloat = Device.isPhone ? 6 : 5

    func shape(_ big: CGFloat = Outer.big) -> UnevenRoundedRectangle {
        func radius(_ corner: Outer) -> CGFloat { contains(corner) ? big : Self.small }
        return UnevenRoundedRectangle(cornerRadii: RectangleCornerRadii(topLeading: radius(.topLeft), bottomLeading: radius(.bottomLeft), bottomTrailing: radius(.bottomRight), topTrailing: radius(.topRight)), style: .continuous)
    }
}

extension View {
    /// Cuts a picture to its frame, also for the finger: what hangs over is not seen, but would take the taps meant for its neighbour.
    func cut(_ shape: some Shape) -> some View { clipShape(shape).contentShape(shape) }

    func pane(_ outer: Outer = .all, _ fill: some ShapeStyle = Color.pane, corner: CGFloat = Outer.big) -> some View {
        background(fill, in: outer.shape(corner)).clipShape(outer.shape(corner)).contentShape(outer.shape(corner))
    }
}

/// A row of a page. Two loops of one lazy stack that both count from 0 get mixed up: a row is drawn in the place of another one. So each has a name of its own.
struct Spot: Identifiable {
    let at: Int
    let id: String
}

func spots(_ name: String, _ ids: [some Hashable]) -> [Spot] { ids.enumerated().map { Spot(at: $0.offset, id: "\(name) \($0.element)") } }

func videoCount(_ count: Int) -> String { count == 1 ? "1 video" : "\(count) videos" }

// MARK: The mark

/// Three uneven panes. It says nothing about the content: the icon, the cover with the wrist down, pulling, loading, the end of a list.
struct Mark: View {
    var size: CGFloat = 30
    /// Light to dark; those of the theme when nothing is said.
    var colours: [Color]?
    /// 0 to 1: the panes light up one after the other.
    var lit = 1.0
    var opacity = 1.0

    var body: some View {
        let colours = colours ?? Look.shared.colours.mark
        let gap = size * 0.07, left = size * 0.54, right = size - left - gap, top = size * 0.36, corner = size * 0.24, inner = size * 0.05
        HStack(spacing: gap) {
            UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: corner, bottomTrailingRadius: inner, topTrailingRadius: inner).fill(colours[0]).frame(width: left).opacity(light(0))
            VStack(spacing: gap) {
                UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: inner, bottomTrailingRadius: inner, topTrailingRadius: corner).fill(colours[1]).frame(height: top).opacity(light(1))
                UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: inner, bottomTrailingRadius: corner, topTrailingRadius: inner).fill(colours[2]).opacity(light(2))
            }
            .frame(width: right)
        }
        .frame(width: size, height: size)
        .opacity(opacity)
        .accessibilityHidden(true)
    }

    private func light(_ pane: Int) -> Double { lit >= Double(pane + 1) / 3 - 0.01 ? 1 : 0.18 }
}

/// The mark while something loads: one pane after the other, three drawings in 0.9 seconds.
struct LoadingMark: View {
    var size: CGFloat = 30
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        TimelineView(.periodic(from: .now, by: isDimmed || isCalm ? 60 : 0.3)) { time in
            let step = Int(time.date.timeIntervalSinceReferenceDate / 0.3) % 3
            Mark(size: size, lit: isDimmed || isCalm ? 1 : Double(step + 1) / 3)
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// Somebody's portrait: three panes in the colours of the name. Not the site's picture, which can show anything.
struct Portrait: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        let hue = portraitHue(name), gap = size * 0.06, left = size * 0.54, corner = size * 0.3, inner = size * 0.08
        HStack(spacing: gap) {
            UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: corner, bottomTrailingRadius: inner, topTrailingRadius: inner).fill(color(hue, 0)).frame(width: left)
                .overlay { Text(name.prefix(1).uppercased()).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white) }
            VStack(spacing: gap) {
                UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: inner, bottomTrailingRadius: inner, topTrailingRadius: corner).fill(color(hue, 24)).frame(height: size * 0.36)
                UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: inner, bottomTrailingRadius: corner, topTrailingRadius: inner).fill(color(hue, -22))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func color(_ hue: Double, _ shift: Double) -> Color { Color(hue: (hue + shift / 360 + 1).truncatingRemainder(dividingBy: 1), saturation: 0.72, brightness: shift < 0 ? 0.66 : 0.76) }
}

/// One pane for each part, as long as the part is: what is over is amber.
struct Parts: View {
    let lengths: [Double]
    let at: Int
    /// Of the one that is on.
    let part: Double
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { space in
            let all = max(0.001, lengths.reduce(0, +))
            if lengths.count > 24 || lengths.isEmpty {
                let done = lengths.prefix(at).reduce(0, +) + (lengths.indices.contains(at) ? lengths[at] * part : 0)
                bar(space.size.width, done / all)
            } else {
                let free = space.size.width - 2 * CGFloat(lengths.count - 1)
                HStack(spacing: 2) { ForEach(lengths.indices, id: \.self) { bar(max(2, free * lengths[$0] / all), $0 < at ? 1 : $0 == at ? part : 0) } }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func bar(_ width: CGFloat, _ filled: Double) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.2)).frame(width: width, height: height)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(Color.amber).frame(width: width * min(1, max(0, filled)), height: height) }
    }
}

// MARK: Tags that flow

/// One after the other, in as many lines as it takes.
struct Flow: Layout {
    var gap: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = place(subviews, proposal.width ?? 200)
        return CGSize(width: proposal.width ?? 200, height: places.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, _ width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(ProposedViewSize(width: width, height: nil)), size = CGSize(width: min(width, ideal.width), height: ideal.height)
            if x > 0, x + size.width > width { x = 0; y += line + gap; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap
            line = max(line, size.height)
        }
        return (frames, y + line)
    }
}
