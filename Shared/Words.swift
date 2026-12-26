import SwiftUI
import TawnyKit

func readable(_ tag: String) -> String { tag.replacingOccurrences(of: "_", with: " ") }

func clock(_ seconds: Double) -> String {
    let all = Int(seconds.rounded())
    return all >= 3600 ? String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
}

func megabytes(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

/// The site's markup without its marks.
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: #"\[quote\][\s\S]*?\[/quote\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\[/?[a-z]+(=[^\]]*)?\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #""([^"]+)":\S+"#, with: "$1", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

extension Only {
    var word: String { ["all": "Everything", "pictures": "Pictures", "video": "Video", "sound": "With sound"][rawValue] ?? "" }
}

/// Which of the two this is.
enum Device {
    #if os(watchOS)
    static let name = "Watch", isPhone = false
    /// Posts asked for at a time.
    static let page = 40, appetite = Appetite.watch
    #else
    static let name = "iPhone", isPhone = true
    static let page = 100, appetite = Appetite.phone
    #endif
}
