import Foundation

/// One round of asking for several pieces of a file at once, and what of the answers can be used: only what follows without a gap.
public struct Round: Sendable {
    public struct Answer: Sendable {
        let status: Int, range: ContentRange?, data: Data
        public init(status: Int, range: ContentRange?, data: Data) { self.status = status; self.range = range; self.data = data }
    }

    public enum End: Sendable {
        /// Go on after these pieces.
        case more
        /// The server sent the whole file.
        case whole(Data)
        /// Nothing is at this place: the file is shorter than thought.
        case tooFar
        case gone
        /// Too much was asked for, or the server is not well: not this file's fault.
        case busy(Int)
        /// An answer nobody can use, and what it was.
        case refused(String)
        case broken(Error)
    }

    /// To be put behind each other, in this order.
    public private(set) var pieces: [Data] = []
    public private(set) var total: Int64?
    public private(set) var end = End.more
    /// The server has had enough of several at once.
    public private(set) var isCrowded = false
    /// One of them broke off.
    public private(set) var hasBreak = false
    public var bytes: Int64 { pieces.reduce(0) { $0 + Int64($1.count) } }

    public static func ask(_ ranges: [Range<Int64>], _ load: @escaping @Sendable (Range<Int64>, Int) async throws -> Answer) async -> Round {
        var answers: [Int: Result<Answer, Error>] = [:]
        await withTaskGroup(of: (Int, Result<Answer, Error>).self) { group in
            for (number, range) in ranges.enumerated() {
                group.addTask { do { return (number, .success(try await load(range, number))) } catch { return (number, .failure(error)) } }
            }
            for await (number, answer) in group { answers[number] = answer }
        }
        return Round(ranges, ranges.indices.compactMap { answers[$0] })
    }

    /// 421 is the site's own word for it.
    private static func isBusy(_ status: Int) -> Bool { status == 421 || status == 429 || status >= 500 }

    init(_ ranges: [Range<Int64>], _ answers: [Result<Answer, Error>]) {
        for case .success(let answer) in answers where ranges.count > 1 && Self.isBusy(answer.status) { isCrowded = true }
        for case .failure in answers { hasBreak = true }
        // Asked for the same address at once, the Watch was handed the answer to another of the requests (2026-12-26): what counts is what an answer says it is.
        var parts: [(held: Range<Int64>, data: Data, total: Int64)] = []
        for (range, answer) in zip(ranges, answers) {
            guard case .success(let answer) = answer, answer.status == 206, let its = answer.range else { continue }
            let got = Int64(answer.data.count)
            if let held = ([range] + ranges).lazy.compactMap({ its.held(asked: $0, got: got) }).first { parts.append((held, answer.data, its.total)) }
        }
        var place = ranges.first?.lowerBound ?? 0
        for part in parts.sorted(by: { $0.held.lowerBound < $1.held.lowerBound }) where part.held.lowerBound == place {
            pieces.append(part.data)
            place = part.held.upperBound
            total = part.total
        }
        // What came before a gap counts; the next round shows whether it stays that way.
        guard pieces.isEmpty, let range = ranges.first, let answer = answers.first else { return }
        switch answer {
        case .failure(let error): end = .broken(error)
        case .success(let answer):
            switch answer.status {
            case 206: end = .refused("206, \(answer.range.map { "\($0.start)+\($0.count)/\($0.total)" } ?? "no range"), \(answer.data.count) bytes for \(range.lowerBound)+\(range.count)")
            case 200: end = .whole(answer.data)
            case 416: end = .tooFar
            case 403, 404, 410: end = .gone
            case let status: end = Self.isBusy(status) ? .busy(status) : .refused("\(status)")
            }
        }
    }
}
