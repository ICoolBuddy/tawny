import SwiftUI
import TawnyKit

/// Where each comic was left.
@MainActor
final class Comics: ObservableObject {
    static let shared = Comics()
    @Published private(set) var marks: [Bookmark] = []
    private var account = ""

    /// Everybody has their own.
    func load(_ account: String) {
        self.account = account
        marks = Own.data("comics", account).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
    }

    func mark(_ id: Int) -> Bookmark? { marks.first { $0.id == id } }

    func set(_ mark: Bookmark) { if marks.first != mark { store(marks.with(mark)) } }

    func forget(_ id: Int) { store(marks.filter { $0.id != id }) }

    private func store(_ new: [Bookmark]) {
        marks = new
        if !account.isEmpty { Own.set("comics", account, try? JSONEncoder().encode(new)) }
    }
}

/// What was played or read last, for the menu.
struct GoOn: Codable, Equatable {
    enum Kind: String, Codable { case playlist, comic }
    var kind: Kind
    var id: Int

    @MainActor static func set(_ new: GoOn) { if get() != new { Own.set("goOn", Session.shared.id, try? JSONEncoder().encode(new)) } }
    @MainActor static func get() -> GoOn? { Own.data("goOn", Session.shared.id).flatMap { try? JSONDecoder().decode(GoOn.self, from: $0) } }
}

/// What happened during playback, for finding faults. Never a title, a tag or the headphones' name.
@MainActor
enum Log {
    /// The system ends the app when it needs the room; what it did in the background would be forgotten.
    private static let kept = URL.cachesDirectory.appending(path: "log.txt")
    private static var lines = ((try? String(contentsOf: kept, encoding: .utf8)) ?? "").split(separator: "\n").suffix(300).map(String.init)
    static func keep() { try? Data(text.utf8).write(to: kept, options: .atomic) }
    static var text: String { lines.joined(separator: "\n") }

    static func add(_ line: String) {
        lines.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(line)")
        if lines.count > 400 { lines.removeFirst(100) }
    }
}
