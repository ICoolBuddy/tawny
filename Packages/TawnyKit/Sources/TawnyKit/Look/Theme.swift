import Foundation

/// The colours of the app, as 0xRRGGBB. The background is always black: the display ends where the picture does.
public struct Palette: Equatable, Sendable {
    /// What is chosen, playing, new; `ink` stands on it.
    public let accent, ink, inkSecond: UInt32
    public let pane, paneHigh: UInt32
    public let words, second, third: UInt32
    /// The three panes of the mark, light to dark.
    public let mark: [UInt32]
    /// From one corner to the other of a picture nothing is known of.
    public let blank: [UInt32]
}

public enum Theme: String, Codable, Sendable, CaseIterable {
    case amber, navy, mint, rose, violet, mono

    public var title: String { ["amber": "Amber", "navy": "Navy", "mint": "Mint", "rose": "Rose", "violet": "Violet", "mono": "Mono"][rawValue] ?? rawValue }

    public var palette: Palette {
        switch self {
        case .amber: Palette(accent: 0xFFB347, ink: 0x241300, inkSecond: 0x5B3405, pane: 0x1D1A17, paneHigh: 0x332D27, words: 0xFFF8EE, second: 0xBDB1A2, third: 0x968B7E,
                             mark: [0xFFC56E, 0xF0963A, 0xB9622B], blank: [0x4A2A12, 0x2A1A24])
        // The colours of the site.
        case .navy: Palette(accent: 0xFFC93D, ink: 0x221700, inkSecond: 0x543C00, pane: 0x14223B, paneHigh: 0x243C62, words: 0xF4F7FF, second: 0xAEBCD3, third: 0x8B9BB8,
                            mark: [0xFFDA7A, 0xE8AC2B, 0x4A7AB8], blank: [0x1C3963, 0x101C33])
        case .mint: Palette(accent: 0x63DDB0, ink: 0x00231A, inkSecond: 0x0A4A38, pane: 0x141D1A, paneHigh: 0x24352F, words: 0xF1FFFA, second: 0xA7BDB4, third: 0x84998F,
                            mark: [0x8CEBC8, 0x3FBF92, 0x23785C], blank: [0x12382D, 0x14211F])
        case .rose: Palette(accent: 0xFF8FB0, ink: 0x2C0513, inkSecond: 0x63142F, pane: 0x211619, paneHigh: 0x3A272D, words: 0xFFF4F7, second: 0xC8AEB6, third: 0x9F868E,
                            mark: [0xFFB3CA, 0xEF6F95, 0xA63C5E], blank: [0x47182A, 0x271A2C])
        case .violet: Palette(accent: 0xB9A2FF, ink: 0x160A38, inkSecond: 0x3B2674, pane: 0x1A1722, paneHigh: 0x2F2A3F, words: 0xF8F5FF, second: 0xB6AFC8, third: 0x8E87A1,
                              mark: [0xD0C0FF, 0x9476EE, 0x5C41B0], blank: [0x2B1D55, 0x1C1A2E])
        case .mono: Palette(accent: 0xF2F2F2, ink: 0x111111, inkSecond: 0x444444, pane: 0x1B1B1C, paneHigh: 0x313133, words: 0xFFFFFF, second: 0xB5B5B8, third: 0x8F8F93,
                            mark: [0xFFFFFF, 0xB8B8BC, 0x6E6E73], blank: [0x2C2C2E, 0x1A1A1C])
        }
    }
}

/// How the reader wants the app to look.
public struct LookChoices: Codable, Equatable, Sendable {
    public enum Start: String, Codable, Sendable { case first, menu, last }
    public var theme = Theme.amber
    /// Steps on top of the size set in the system.
    public var textSteps = 0
    public var tintsPanes = true
    /// Pictures in lists are never cut off.
    public var showsWhole = false
    public var showsNumbers = true
    public var start = Start.first

    public static let textSizes = [-2, 0, 2, 4]
    public init() {}

    private enum CodingKeys: CodingKey { case theme, textSteps, tintsPanes, showsWhole, showsNumbers, start }
    /// What is missing or unknown is as usual; the rest is kept.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? box.decode(T.self, forKey: key)) ?? usual }
        theme = get(.theme, .amber)
        textSteps = min(4, max(-2, get(.textSteps, 0)))
        tintsPanes = get(.tintsPanes, true)
        showsWhole = get(.showsWhole, false)
        showsNumbers = get(.showsNumbers, true)
        start = get(.start, .first)
    }
}
