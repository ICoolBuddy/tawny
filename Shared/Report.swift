import Foundation

/// What was measured, as plain lines. Kept in Documents/report.txt; the Watch also sends its lines to the iPhone.
@MainActor
final class Report: ObservableObject {
    static let shared = Report()

    @Published private(set) var lines: [String]
    private let file = URL.documentsDirectory.appending(path: "report.txt")

    #if os(watchOS)
    static let device = "watch"
    #else
    static let device = "iphone"
    #endif

    private init() {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        lines = text.split(separator: "\n").map(String.init)
    }

    var text: String { lines.joined(separator: "\n") }

    func add(_ line: String) {
        let full = "\(Report.device) \(Date.now.formatted(date: .omitted, time: .standard)) | \(line)"
        append(full)
        #if os(watchOS)
        Link.shared.send(full)
        #endif
    }

    /// A finished line, also one that came from the Watch.
    func append(_ line: String) {
        lines.append(line)
        save()
    }

    func clear() {
        lines = []
        save()
    }

    private func save() {
        try? (text + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
