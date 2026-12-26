#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import TawnyKit
import UniformTypeIdentifiers

/// Made-up posts with drawn pictures and test clips, for the simulator. Not in the real app.
enum Demo {
    static let isOn = UserDefaults.standard.bool(forKey: "TawnyDemo")
    /// Downloads come as from the system: the first one takes long, the others arrive in two pieces.
    static let arrives = UserDefaults.standard.bool(forKey: "TawnyDemoArrives")

    private static let sizes = [(1600, 1000), (1920, 1080), (1000, 1500), (1400, 1400), (1920, 1080), (900, 2400)]
    private static let artists = ["north_hill", "paper_lantern", "quiet_brush", "ember_studio"]

    /// 200 is the newest.
    private static func post(_ id: Int) -> [String: Any] {
        let kind = (200 - id) % 6, (width, height) = sizes[kind], isVideo = kind == 1 || kind == 4
        func picture(_ longest: Int) -> [String: Any] {
            let scale = min(1, Double(longest) / Double(max(width, height))), w = Int(Double(width) * scale), h = Int(Double(height) * scale)
            return ["width": w, "height": h, "jpg": "demo://picture/\(id)?w=\(w)&h=\(h)"]
        }
        var files: [String: Any] = ["meta": ["ext": isVideo ? "webm" : "png", "size": 2_400_000, "duration": isVideo ? 4.0 : NSNull()] as [String: Any],
                                    "original": ["width": width, "height": height, "url": isVideo ? clip("vp9-1080p30-opus-webm", "webm") : "demo://picture/\(id)?w=\(width)&h=\(height)"],
                                    "preview": picture(256), "sample": picture(1000)]
        if isVideo {
            files["video"] = ["original": ["codec": "vp9", "width": 1920, "height": 1080, "size": 2_400_000, "url": clip("vp9-1080p30-opus-webm", "webm")],
                              "variants": ["mp4": ["codec": "avc1.640028", "width": 1920, "height": 1080, "size": 900_000, "url": clip("h264-1080p30-aac", "mp4")]]]
        }
        return ["id": id, "created_at": "2026-12-20T10:00:00.000-05:00", "files": files, "rating": "s", "pools": id % 3 == 0 ? [7] : [], "description": "", "sources": [],
                "stats": ["score": ["total": 40 + id % 90, "up": 44 + id % 90, "down": -4], "fav_count": 20 + id % 50, "is_favorited": id % 5 == 0, "vote": 0, "comment_count": id % 4],
                "flags": ["deleted": false], "relationships": ["parent_id": NSNull(), "children": []],
                "tags": ["artist": [artists[id % artists.count]], "species": ["red_fox"], "general": ["hills", "evening_sky", "outside"], "meta": isVideo ? ["sound", "animated"] : ["digital_media"]]]
    }

    /// Thirty pages, pictures only.
    private static let comic = Array((100..<200).filter { [0, 2, 3, 5].contains((200 - $0) % 6) }.prefix(30))

    private static func clip(_ name: String, _ ext: String) -> String { Bundle.main.url(forResource: name, withExtension: ext)?.absoluteString ?? "file:///missing" }

    static let transport: Site.Transport = { request in
        // Slow enough to see what stands there meanwhile.
        try await Task.sleep(for: .milliseconds(UserDefaults.standard.bool(forKey: "TawnyDemoSlow") || (request.httpMethod != "GET" && UserDefaults.standard.bool(forKey: "TawnyDemoSlowWrites")) ? 9000 : 200))
        let parts = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        func value(_ name: String) -> String? { parts?.queryItems?.first { $0.name == name }?.value }
        let answer: Any
        switch parts?.path ?? "" {
        case "/saved_searches.json" where request.httpMethod == "POST": answer = ["id": 3, "query": "red_fox", "is_tracked": true] as [String: Any]
        case _ where request.httpMethod != "GET": answer = [String: Any]()
        case "/posts.json" where value("tags")?.hasPrefix("pool:") == true: answer = value("page").map { $0 == "1" } ?? true ? comic.map(post) : []
        case "/pools.json", "/pools/7.json":
            let pool: [String: Any] = ["id": 7, "name": "A_Walk_in_the_Hills", "post_ids": comic, "post_count": comic.count]
            answer = parts?.path == "/pools.json" ? [pool] : pool
        case "/posts.json" where value("tags")?.hasPrefix("id:") == true:
            answer = (value("tags") ?? "").dropFirst(3).split(separator: ",").compactMap { Int($0) }.filter { (100...200).contains($0) }.map(post)
        case "/posts.json", "/popular.json", "/favorites.json":
            let page = value("page") ?? "1", number = Int(page) ?? 1, count = 24
            let first = page.hasPrefix("b") ? (Int(page.dropFirst()) ?? 0) - 1 : 200 - (number - 1) * count - (value("tags") == "order:hot" ? 2 : 0)
            answer = first < 100 ? [] : (0..<count).map { post(first - $0) }
        case "/users/me.json": answer = ["id": 1, "name": (request.value(forHTTPHeaderField: "Authorization")?.hasSuffix(Data("demo:demo".utf8).base64EncodedString()) ?? true) ? "demo" : "second_demo", "favorite_count": 128, "blacklisted_tags": ""] as [String: Any]
        case "/saved_searches.json": answer = [["id": 1, "name": "Landscapes", "query": "hills", "new_count": 3], ["id": 2, "name": "Evening", "query": "evening_sky", "new_count": 0]] as [[String: Any]]
        case "/tag_subscriptions.json": answer = [["id": 1, "tag_name": "north_hill"], ["id": 2, "tag_name": "red_fox"]] as [[String: Any]]
        case "/tags/autocomplete.json": answer = [["id": 1, "name": "red_fox", "post_count": 72295], ["id": 2, "name": "red_sky", "post_count": 1840]] as [[String: Any]]
        case "/tags.json": answer = [["name": (value("search[name_matches]") ?? ""), "post_count": 214]] as [[String: Any]]
        case _ where parts?.path.hasSuffix("/similar/tags.json") == true: answer = ["results": (150..<158).map { ["post_id": $0] }] as [String: Any]
        case "/comments.json": answer = [["id": 1, "creator_name": "first_visitor", "body": "The light in this one is lovely.", "score": 4]] as [[String: Any]]
        default: return (Data(), 404)
        }
        return (try JSONSerialization.data(withJSONObject: answer), 200)
    }

    /// Hills under an evening sky, different for each number.
    static func picture(_ url: URL) throws -> Data {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let width = Double(query?.first { $0.name == "w" }?.value ?? "") ?? 400, height = Double(query?.first { $0.name == "h" }?.value ?? "") ?? 300
        let seed = Double(Int(url.lastPathComponent) ?? 1), space = CGColorSpaceCreateDeviceRGB(), hue = (seed * 0.137).truncatingRemainder(dividingBy: 1)
        func color(_ shift: Double, _ light: Double) -> CGColor {
            func part(_ offset: Double) -> Double { light * (0.55 + 0.45 * cos(2 * .pi * (hue + shift + offset))) }
            return CGColor(colorSpace: space, components: [part(0), part(0.33), part(0.67), 1])!
        }
        guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let sky = CGGradient(colorsSpace: space, colors: [color(0, 0.95), color(0.2, 0.45)] as CFArray, locations: [0, 1]) else { throw URLError(.cannotCreateFile) }
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: height * 0.3), end: CGPoint(x: 0, y: height), options: .drawsBeforeStartLocation)
        let sun = min(width, height) * 0.22
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0.93, 0.75, 0.95])!)
        context.fillEllipse(in: CGRect(x: width * (0.2 + 0.5 * hue), y: height * 0.55, width: sun, height: sun))
        for layer in 0..<4 {
            let base = height * (0.42 - 0.1 * Double(layer))
            context.setFillColor(color(0.45 + 0.05 * Double(layer), 0.5 - 0.11 * Double(layer)))
            context.move(to: .zero)
            for step in 0...60 {
                let x = Double(step) / 60
                context.addLine(to: CGPoint(x: x * width, y: base + height * 0.06 * sin(x * (5 + Double(layer) * 2) + seed + Double(layer) * 1.7)))
            }
            context.addLine(to: CGPoint(x: width, y: 0))
            context.fillPath()
        }
        let data = NSMutableData()
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw URLError(.cannotCreateFile) }
        CGImageDestinationAddImage(target, image, nil)
        CGImageDestinationFinalize(target)
        return data as Data
    }
}
#endif
