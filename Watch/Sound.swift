import AVFoundation
import WatchKit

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

/// The long-form audio session that lets a video go on with the wrist down. Never look at the route before asking: headphones that are connected to the iPhone are not in the
/// Watch's route until an app activates; the Watch then borrows them (WWDC19, 716).
@MainActor
enum Sound {
    private enum Phase { case off, asking, on }
    private static var phase = Phase.off
    private static var isHeld = false
    private static var waiting: [@MainActor (Bool) -> Void] = []
    /// A video plays meanwhile, without the session.
    private static var gaveWay = false
    /// Which request an answer belongs to.
    private static var round = 0
    private(set) static var askedAt = Date.distantPast
    private static var releasing: Task<Void, Never>?
    private static var observers: [NSObjectProtocol] = []
    private static var headphones = false
    private static var lookedAt = Date.distantPast

    static var isWanted: Bool { Prefs.isOn(Prefs.playsOn) }

    /// The session is active and plays through headphones or a Bluetooth speaker.
    static var isReady: Bool { phase == .on && hasHeadphones() }

    static func hasHeadphones(fresh: Bool = false) -> Bool {
        if fresh || Date().timeIntervalSince(lookedAt) > 1 {
            let bluetooth: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
            headphones = AVAudioSession.sharedInstance().currentRoute.outputs.contains { bluetooth.contains($0.portType) }
            lookedAt = Date()
        }
        return headphones
    }

    private static var route: String {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue)
        return ports.isEmpty ? "none" : ports.joined(separator: "+")
    }

    /// `then(true)` once the session is active, `then(false)` when it could not start: the video then plays with the app in front only.
    static func hold(then: @escaping @MainActor (Bool) -> Void) {
        isHeld = true
        releasing?.cancel()
        releasing = nil
        observe()
        guard isWanted else { return then(false) }
        if phase == .on, hasHeadphones(fresh: true) { return then(true) }
        waiting.append(then)
        if phase == .asking, Date().timeIntervalSince(askedAt) < 20 { return }
        ask()
    }

    private static func ask() {
        Log.add("ask, route \(route)")
        let session = AVAudioSession.sharedInstance()
        round += 1
        let this = round
        phase = .asking
        gaveWay = false
        askedAt = Date()
        do { try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: []) } catch {
            return answered(this, ok: false, code: (error as NSError).code)
        }
        session.activate(options: []) { ok, error in
            let code = (error as NSError?)?.code ?? 0
            Task { @MainActor in answered(this, ok: ok, code: code) }
        }
    }

    private static func answered(_ this: Int, ok: Bool, code: Int) {
        Log.add("answer \(ok ? "yes" : "no \(code)") \(Int(Date().timeIntervalSince(askedAt) * 1000)) ms, \(route)\(gaveWay ? ", late" : "")")
        guard this == round else { return }
        // The category was taken back for the video that plays meanwhile. The headphones are here now, so this second request is a short one.
        if ok, gaveWay, isHeld { return ask() }
        gaveWay = false
        phase = ok ? .on : .off
        if !ok { try? AVAudioSession.sharedInstance().setCategory(.soloAmbient) }
        _ = hasHeadphones(fresh: true)
        let all = waiting
        waiting = []
        for then in all { then(ok) }
        if !isHeld { release() }
    }

    /// The answer takes too long: play like any app does. The request stays open.
    static func playMeanwhile() {
        guard phase == .asking, !gaveWay else { return }
        gaveWay = true
        Log.add("no answer yet, playing without")
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient)
    }

    /// A little later, so that the next video does not have to win the headphones again.
    static func release() {
        isHeld = false
        releasing?.cancel()
        releasing = Task {
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { letGo() }
        }
    }

    /// Whatever played before (music on the iPhone) may go on.
    private static func letGo() {
        guard !isHeld, phase == .on else { return }
        phase = .off
        Log.add("session released")
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient)
    }

    private static func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                Log.add("interruption \(began ? "began" : "ended")")
                if began, phase == .on { phase = .off }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in
                _ = hasHeadphones(fresh: true)
                Log.add("route \(route), reason \(reason)")
            }
        })
        observers.append(center.addObserver(forName: WKApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in Task { @MainActor in letGo() } })
    }
}

/// Silence, looped while paused: watchOS then keeps the headphones on the Watch instead of giving them back to a nearby iPhone.
@MainActor
final class Silence {
    private var player: AVAudioPlayer?
    private var limit: Task<Void, Never>?
    var isOn: Bool { player != nil }

    func start() {
        guard player == nil, Sound.isReady, let new = try? AVAudioPlayer(data: Self.wave) else { return }
        new.numberOfLoops = -1
        guard new.prepareToPlay(), new.play() else { return Log.add("hold failed") }
        player = new
        Log.add("hold on")
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.stop("5 min") }
        }
    }

    func stop(_ why: String) {
        limit?.cancel()
        limit = nil
        guard let player else { return }
        self.player = nil
        player.stop()
        Log.add("hold off, \(why)")
    }

    /// One second, 16-bit mono.
    private static let wave: Data = {
        let rate = 44_100, bytes = rate * 2
        var data = Data()
        func number(_ value: Int, _ size: Int) { for i in 0..<size { data.append(UInt8(value >> (8 * i) & 255)) } }
        data += Data("RIFF".utf8); number(36 + bytes, 4); data += Data("WAVEfmt ".utf8)
        number(16, 4); number(1, 2); number(1, 2); number(rate, 4); number(rate * 2, 4); number(2, 2); number(16, 2)
        data += Data("data".utf8); number(bytes, 4)
        return data + Data(count: bytes)
    }()
}
