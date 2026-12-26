import ImageIO
import SwiftUI
import TawnyKit

/// Draws pictures no larger than needed: the Watch has little memory.
final class Pictures: @unchecked Sendable {
    static let shared = Pictures()
    static let smallPixels = Device.isPhone ? 600 : 300

    private let memory = NSCache<NSString, UIImage>()
    /// Two at a time: each one takes memory while it is drawn.
    private let gate = Gate(Device.isPhone ? 4 : 2)

    private init() { memory.totalCostLimit = Device.isPhone ? 400_000_000 : 40_000_000 }

    private func key(_ url: URL, _ pixels: Int) -> NSString { "\(pixels) \(url.absoluteString)" as NSString }
    func cached(_ url: URL, _ pixels: Int) -> UIImage? { memory.object(forKey: key(url, pixels)) }

    func image(_ url: URL, _ pixels: Int, _ rank: Want.Rank = .shownLarge) async throws -> UIImage {
        if let ready = cached(url, pixels) { return ready }
        let file = try await Loader.shared.file(url, rank)
        try await gate.enter()
        defer { Task { await gate.leave() } }
        // Two views may have asked for the same one.
        if let ready = cached(url, pixels) { return ready }
        let image = try await Task.detached(priority: rank <= .shownLarge ? .userInitiated : .utility) { try Self.draw(file, pixels) }.value
        // Whole originals for zooming are too large to be kept.
        if pixels <= (Device.isPhone ? 2600 : 1800) { memory.setObject(image, forKey: key(url, pixels), cost: Int(image.size.width * image.size.height) * 4) }
        return image
    }

    func clear() {
        memory.removeAllObjects()
        Store.shared.clear()
    }

    /// The site has every picture in a form that is 40 % smaller. Whether this Watch reads it is tried once, with a picture like the site's: no document says so.
    static let readsWebp: Bool = {
        guard (CGImageSourceCopyTypeIdentifiers() as? [String])?.contains("org.webmproject.webp") == true, let data = Data(base64Encoded: probe),
              let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
        return image.width == 8 && image.height == 8
    }()
    private static let probe = "UklGRpAAAABXRUJQVlA4WAoAAAAQAAAABwAABwAAQUxQSCsAAAABPyAQSPxhT2GNiIgRDAgh2UoKKaSQQgoppJC/xV5E/2NgVgu7OtXFqz4AAFZQOCA+AAAAcAIAnQEqCAAIAAKAQiWoAnRrgP4Bcf4HoAragAD3zD9S2OAgMd8/Lm77sV//pNnz2/cuMl/ZlKqv0VbsAAA="

    private static func draw(_ file: URL, _ pixels: Int) throws -> UIImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return UIImage(cgImage: image)
    }
}

/// Lets only a few in at a time.
actor Gate {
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

/// A picture from the site: whatever is here at once, the small one next, then the one asked for.
struct RemotePicture: View {
    let url: URL?
    var small: URL?
    let pixels: Int
    var mode: ContentMode = .fill
    @State private var shown: UIImage?
    @State private var isSharp = false
    @State private var failed = false
    @State private var attempt = 0

    private var ready: UIImage? { url.flatMap { Pictures.shared.cached($0, pixels) } ?? shown ?? small.flatMap { Pictures.shared.cached($0, Pictures.smallPixels) } }

    var body: some View {
        ZStack {
            if let image = ready {
                Image(uiImage: image).resizable().aspectRatio(contentMode: mode).transition(.opacity)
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
        isSharp = false
        if let ready = Pictures.shared.cached(url, pixels) { shown = ready; isSharp = true; return }
        // Both at once: the large one must not wait for the small one's way there and back.
        async let first: Void = showSmall()
        do {
            let image = try await Pictures.shared.image(url, pixels)
            guard !Task.isCancelled else { return }
            isSharp = true
            withAnimation(.easeOut(duration: 0.2)) { shown = image }
        } catch { if !Task.isCancelled { failed = true } }
        await first
    }

    private func showSmall() async {
        guard let small, small != url, let image = try? await Pictures.shared.image(small, Pictures.smallPixels, .shownSmall), !Task.isCancelled, !isSharp else { return }
        withAnimation(.easeOut(duration: 0.15)) { shown = image }
    }
}

/// A GIF, frame by frame. Until it is here its still picture is shown.
struct MovingPicture: View {
    let url: URL
    var small: URL?
    var mode = ContentMode.fit
    /// Over a picture that is there already: nothing shall say that it loads.
    var isQuiet = false
    @State private var frame: CGImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let frame { Image(decorative: frame, scale: 1).resizable().aspectRatio(contentMode: mode) } else if !isQuiet {
                RemotePicture(url: small, pixels: Pictures.smallPixels, mode: .fit)
                if failed { Button("Try Again", systemImage: "arrow.clockwise") { failed = false; attempt += 1 }.fixedSize() } else {
                    LoadingLine().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
                }
            }
        }
        .task(id: "\(url.absoluteString) \(attempt)") {
            guard let file = try? await Loader.shared.file(url, .shownLarge, .motion) else { if !Task.isCancelled { failed = true }; return }
            Store.shared.pin(url)
            defer { Store.shared.unpin(url) }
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
