import Foundation

/// The colours of a picture in 4 x 5 points: they stand in for it until it is here, and tint what belongs to its post.
public struct Wash: Equatable, Sendable {
    public static let width = 4, height = 5
    /// A hue from 0 to 1 and how strong it is.
    public struct Tone: Equatable, Sendable {
        public var hue: Double
        public var strength: Double
        /// Hardly any colour: then no tint is made up.
        public var isGrey: Bool { strength < 0.08 }
    }

    /// Red, green and blue of each point, by rows from the top.
    public let pixels: [UInt8]
    public let left: Tone
    public let right: Tone

    public init?(pixels: [UInt8]) {
        guard pixels.count == Self.width * Self.height * 3 else { return nil }
        self.pixels = pixels
        left = Self.tone(pixels, columns: 0..<Self.width / 2)
        right = Self.tone(pixels, columns: Self.width / 2..<Self.width)
    }

    /// Hues lie on a circle, so they are added as directions; bright strong points count more.
    private static func tone(_ pixels: [UInt8], columns: Range<Int>) -> Tone {
        var x = 0.0, y = 0.0, weights = 0.0, strength = 0.0
        for row in 0..<height {
            for column in columns {
                let at = (row * width + column) * 3, r = Double(pixels[at]) / 255, g = Double(pixels[at + 1]) / 255, b = Double(pixels[at + 2]) / 255
                let top = max(r, g, b), span = top - min(r, g, b)
                guard top > 0, span > 0 else { weights += 0.02; continue }
                let part = top == r ? (g - b) / span : top == g ? 2 + (b - r) / span : 4 + (r - g) / span
                let saturation = span / top, weight = saturation * top + 0.02, angle = part / 6 * 2 * .pi
                x += cos(angle) * weight * saturation
                y += sin(angle) * weight * saturation
                strength += saturation * weight
                weights += weight
            }
        }
        let hue = atan2(y, x) / (2 * .pi)
        return Tone(hue: hue < 0 ? hue + 1 : hue, strength: weights > 0 ? strength / weights : 0)
    }
}

/// The three colours of somebody's portrait: always the same for one name.
public func portraitHue(_ name: String) -> Double {
    // Swift's own hash is another one at every start.
    var hash: UInt32 = 2_166_136_261
    for byte in name.lowercased().utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
    return Double(hash % 360) / 360
}

/// 986, 1.2k, 34k
public func short(_ number: Int) -> String {
    let size = abs(number)
    if size < 1000 { return "\(number)" }
    if size < 9950 { return String(format: "%.1fk", Double(number) / 1000).replacingOccurrences(of: ".0k", with: "k") }
    return size < 999_500 ? "\(Int((Double(number) / 1000).rounded()))k" : String(format: "%.1fM", Double(number) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
}

/// 5m, 2h, 3d, 7w, 2y
public func age(of date: Date, at now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    switch minutes {
    case ..<1: return "now"
    case ..<60: return "\(minutes)m"
    case ..<1440: return "\(minutes / 60)h"
    case ..<(1440 * 14): return "\(minutes / 1440)d"
    case ..<(1440 * 365): return "\(minutes / 10080)w"
    default: return "\(minutes / 525_600)y"
    }
}

/// "38 min", "1 h 5 min", "45 s"
public func span(_ seconds: Double) -> String {
    let all = Int(seconds.rounded())
    if all < 60 { return "\(all) s" }
    let minutes = Int((seconds / 60).rounded())
    return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}
