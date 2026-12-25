import CryptoKit
import ImageIO
import SwiftUI
import TawnyKit

/// Loads pictures, keeps the files for a while and draws them no larger than needed: the Watch has little memory.
final class Pictures: @unchecked Sendable {
    static let shared = Pictures()

    private let memory = NSCache<NSString, UIImage>()
    private let folder = URL.cachesDirectory.appending(path: "Pictures", directoryHint: .isDirectory)
    private let gate = Gate(4)
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        configuration.timeoutIntervalForRequest = 25
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private init() {
        memory.totalCostLimit = 40_000_000
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task.detached(priority: .background) { self.trim(to: 200_000_000) }
    }

    func cached(_ url: URL, _ pixels: Int) -> UIImage? { memory.object(forKey: "\(pixels) \(url.absoluteString)" as NSString) }

    func image(_ url: URL, _ pixels: Int) async throws -> UIImage {
        if let ready = cached(url, pixels) { return ready }
        let file = try await file(url)
        let image = try await Task.detached(priority: .userInitiated) { try Self.draw(file, pixels) }.value
        memory.setObject(image, forKey: "\(pixels) \(url.absoluteString)" as NSString, cost: Int(image.size.width * image.size.height) * 4)
        return image
    }

    /// The untouched file, from the network when it is not here yet.
    func file(_ url: URL) async throws -> URL {
        if url.isFileURL { return url }
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let file = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        #if DEBUG
        if Demo.isOn { try Demo.picture(url).write(to: file); return file }
        #endif
        try await gate.enter()
        defer { Task { await gate.leave() } }
        let (loaded, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        _ = try? FileManager.default.replaceItemAt(file, withItemAt: loaded)
        return file
    }

    func clear() {
        memory.removeAllObjects()
        trim(to: 0)
    }

    private func trim(to limit: Int) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return (url: url, size: values?.fileSize ?? 0, date: values?.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.date < $1.date }) where total > limit {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    private static func draw(_ file: URL, _ pixels: Int) throws -> UIImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return UIImage(cgImage: image)
    }
}

/// Lets only a few in at a time.
private actor Gate {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { free = count }

    func enter() async throws {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        // Scrolled past meanwhile: give the place on.
        if Task.isCancelled { leave(); throw CancellationError() }
    }

    func leave() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
}

/// A picture from the site: the small one first, then the one asked for.
struct RemotePicture: View {
    let url: URL?
    var small: URL?
    let pixels: Int
    var mode: ContentMode = .fill
    @State private var shown: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let image = shown ?? url.flatMap({ Pictures.shared.cached($0, pixels) }) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: mode)
            } else if failed {
                Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
            }
        }
        .task(id: "\(url?.absoluteString ?? "") \(attempt)") { await load() }
        // Off the network when it was scrolled past: try again on the way back.
        .onAppear { if failed { failed = false; attempt += 1 } }
    }

    private func load() async {
        guard let url else { return }
        if let ready = Pictures.shared.cached(url, pixels) { shown = ready; return }
        if shown == nil, let small, let first = try? await Pictures.shared.image(small, 300), !Task.isCancelled { shown = first }
        do {
            let image = try await Pictures.shared.image(url, pixels)
            if !Task.isCancelled { shown = image }
        } catch { if !Task.isCancelled, shown == nil { failed = true } }
    }
}

/// A GIF, frame by frame.
struct MovingPicture: View {
    let url: URL
    @State private var frame: CGImage?

    var body: some View {
        ZStack { if let frame { Image(decorative: frame, scale: 1).resizable().aspectRatio(contentMode: .fit) } }
            .task(id: url) {
                guard let file = try? await Pictures.shared.file(url) else { return }
                let running = Running()
                await withTaskCancellationHandler {
                    CGAnimateImageAtURLWithBlock(file as CFURL, nil) { _, image, stop in
                        if running.isOver { stop.pointee = true } else { frame = image }
                    }
                    while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
                } onCancel: { running.isOver = true }
            }
    }

    private final class Running: @unchecked Sendable { var isOver = false }
}
