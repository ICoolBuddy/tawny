import AVFoundation
import MediaPlayer

/// Loops one minute of Opus sound and counts how much of it ran while the app was not in front, and which headphone presses arrived.
@MainActor
final class SoundTest: ObservableObject {
    static let shared = SoundTest()

    @Published private(set) var isRunning = false
    @Published private(set) var status = "Not started"
    /// Set by the app: the wrist is down or another app is in front.
    var isAway = false

    private let player = AVPlayer()
    private var counting: Task<Void, Never>?
    private var looping: Task<Void, Never>?
    private var commands: [(MPRemoteCommand, Any)] = []
    private var presses: [String] = []
    private var asked = 0.0, ran = 0.0, awayAsked = 0.0, awayRan = 0.0

    /// True once sound may play. On the Watch this is the session that goes on in the background.
    static func openSession() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            #if os(watchOS)
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            let ok = try await session.activate(options: [])
            if !ok { Report.shared.add("sound session refused") }
            return ok
            #else
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            return true
            #endif
        } catch {
            Report.shared.add("sound session: \(describe(error))")
            return false
        }
    }

    /// Port types only, never the headphones' name.
    private var route: String {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue)
        return ports.isEmpty ? "no output" : ports.joined(separator: "+")
    }

    func start() async {
        guard !isRunning, let url = Clip.long.url else { return }
        isRunning = true
        status = "Asking for sound"
        let ok = await SoundTest.openSession()
        guard isRunning else { return }
        (asked, ran, awayAsked, awayRan, presses) = (0, 0, 0, 0, [])
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        listen()
        player.play()
        nowPlaying()
        Report.shared.add("sound test started, session \(ok ? "yes" : "no"), \(route)")
        looping = Task { [player] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                await player.seek(to: .zero)
                player.play()
            }
        }
        counting = Task { [weak self] in
            var last = 0.0, clock = Date.now, next = 30.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let now = self.player.currentTime().seconds, wall = Date.now.timeIntervalSince(clock)
                // Starting over is a step back: that second counts as played.
                let step = now >= last ? now - last : min(now, wall)
                clock = .now
                last = now
                self.asked += wall
                self.ran += step
                if self.isAway {
                    self.awayAsked += wall
                    self.awayRan += step
                }
                self.status = self.summary
                if self.asked >= next {
                    next += 30
                    Report.shared.add("sound test: \(self.summary)")
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        counting?.cancel()
        looping?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        for (command, target) in commands { command.removeTarget(target) }
        commands = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        Report.shared.add("sound test ended: \(summary)")
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private var summary: String {
        String(format: "played %.0f of %.0f s, with the app away %.0f of %.0f s", ran, asked, awayRan, awayAsked)
            + ", \(route), presses: \(presses.isEmpty ? "none" : presses.joined(separator: " "))"
    }

    private func listen() {
        guard commands.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        func on(_ name: String, _ command: MPRemoteCommand, _ action: @escaping @MainActor (AVPlayer) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.presses.append(name)
                    action(self.player)
                    self.nowPlaying()
                }
                return .success
            }
            commands.append((command, target))
        }
        on("play", center.playCommand) { $0.play() }
        on("pause", center.pauseCommand) { $0.pause() }
        on("toggle", center.togglePlayPauseCommand) { $0.rate > 0 ? $0.pause() : $0.play() }
        on("next", center.nextTrackCommand) { _ in }
        on("previous", center.previousTrackCommand) { _ in }
    }

    private func nowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Sound test",
            MPMediaItemPropertyPlaybackDuration: 60,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime().seconds,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
        ]
    }
}
