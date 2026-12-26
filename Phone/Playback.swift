import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import TawnyKit
import UIKit

/// Files that play must not be cleared away.
enum Player { @MainActor static var files: Set<String> = [] }

/// The video that is on, on screen or only in the ears. Shared by every page: the large view, the
/// small player above the tabs, and the lock screen go on with the same one.
@MainActor
final class Playback: ObservableObject {
    static let shared = Playback()

    let player = AVPlayer()
    @Published private(set) var post: Post?
    /// Started, or waiting for a connection: what the button says "Pause" to.
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var position: Double = 0
    @Published private(set) var length: Double = 0
    /// How much of the video has arrived, for the bar behind the timeline.
    @Published private(set) var buffered: Double = 0
    @Published private(set) var failed: String?
    @Published private(set) var canPiP = false
    @Published var isMuted = false { didSet { player.isMuted = isMuted; nowPlaying() } }

    /// The list the video came from: the next and previous videos of it, and back to the large view.
    private(set) var list: FeedModel?
    private var clock: Any?
    private var end: NSObjectProtocol?
    private var state: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var commands: [(MPRemoteCommand, Any)] = []
    private var picture: AVPictureInPictureController?
    private var naming: Task<Void, Never>?
    private var namedAt = Date.distantPast
    /// A seek is on its way: the clock must not pull the bar and the time back first.
    private var settled = Date.distantPast
    private var interrupted = false
    private var wasPlaying = false
    /// The saved file on: the library must not clear it away while it plays.
    private var playingFile: String?

    private init() {
        observe()
        register()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    // MARK: Opening and stopping

    /// Shows this post. The same post goes on where it is; another one begins from its remembered place.
    func open(_ post: Post, in list: FeedModel? = nil) {
        if let list { self.list = list }
        if self.post?.id == post.id, failed == nil { return }
        load(post)
    }

    private func load(_ post: Post) {
        self.post = post
        failed = nil
        isLoading = true
        isPlaying = false
        position = 0
        buffered = 0
        length = post.duration ?? 0
        settled = Date.distantPast
        interrupted = false
        player.pause()
        end.map { NotificationCenter.default.removeObserver($0) }
        end = nil
        state?.invalidate()
        state = nil
        picture = nil
        canPiP = false
        if let playingFile { Player.files.remove(playingFile); self.playingFile = nil }
        let saved = Library.shared.file(for: post)
        let side = UserDefaults.standard.integer(forKey: Prefs.streamSide)
        guard let source = saved ?? post.stream(shortSide: side > 0 ? side : 720)?.url else {
            isLoading = false
            failed = "No video to play"
            player.replaceCurrentItem(with: nil)
            nowPlaying()
            return
        }
        if saved != nil { playingFile = source.lastPathComponent; Player.files.insert(source.lastPathComponent) }
        let id = post.id
        let item = AVPlayerItem(url: source)
        state = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.post?.id == id else { return }
                if item.status == .readyToPlay { self.isLoading = false }
                if item.status == .failed { self.fail() }
            }
        }
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, item === self.player.currentItem else { return }; self.ended() }
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.replaceCurrentItem(with: item)
        player.isMuted = isMuted
        player.actionAtItemEnd = .none
        if let place = Places.of(post) {
            position = place
            item.seek(to: CMTime(seconds: place, preferredTimescale: 600), completionHandler: nil)
        }
        player.play()
        isPlaying = true
        startClock()
        keepNamed()
    }

    private func fail() {
        failed = "Could not play"
        isLoading = false
        isPlaying = false
        naming?.cancel()
        nowPlaying()
    }

    /// Swiped away from in the large view: it stops and leaves nothing behind.
    func leave(_ post: Post) { if self.post?.id == post.id { stop() } }

    /// Also when the large view closes on a paused video; a playing one goes on in the small player.
    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        stopClock()
        end.map { NotificationCenter.default.removeObserver($0) }
        end = nil
        state?.invalidate()
        state = nil
        picture = nil
        canPiP = false
        naming?.cancel()
        if let playingFile { Player.files.remove(playingFile); self.playingFile = nil }
        post = nil
        isPlaying = false
        isLoading = false
        failed = nil
        position = 0
        length = 0
        buffered = 0
        interrupted = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // MARK: Playing

    func toggle() { if isPlaying { pause() } else { play() } }

    /// Again from the start of the same video.
    func retry() { if let post { load(post) } }

    func play() {
        guard post != nil, failed == nil, player.currentItem != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        keepNamed()
    }

    func pause() {
        player.pause()
        isPlaying = false
        remember()
        keepNamed()
    }

    func replay() {
        seek(to: 0)
        play()
    }

    func skip(_ by: Double) { seek(to: position + by) }

    func seek(to second: Double) {
        guard player.currentItem != nil else { return }
        let top = length > 0 ? max(0, length - 0.05) : second
        let target = max(0, min(second, top))
        position = target
        settled = Date().addingTimeInterval(0.6)
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.nowPlaying() }
        }
        nowPlaying()
    }

    /// Another video of the list; "next" goes round at the end, like on the Watch.
    func step(_ by: Int) {
        guard let post else { return }
        if by < 0, position > 3 { return replay() }
        guard let list, let next = neighbour(of: post, in: list, by: by) else { return }
        if next.id == post.id { replay() } else { load(next) }
    }

    private func neighbour(of post: Post, in list: FeedModel, by: Int) -> Post? {
        let posts = list.posts
        guard let at = posts.firstIndex(where: { $0.id == post.id }), !posts.isEmpty else { return nil }
        var place = at
        for _ in 0..<posts.count {
            place = (place + by + posts.count) % posts.count
            if posts[place].kind == .video { return posts[place] }
        }
        return nil
    }

    private func ended() {
        guard let post else { return }
        if UserDefaults.standard.string(forKey: Prefs.atEnd) == "next", let list, let next = neighbour(of: post, in: list, by: 1), next.id != post.id {
            load(next)
        } else {
            replay()
        }
    }

    private func remember() { if let post, length >= 120 { Places.set(post, position, of: length) } }

    // MARK: Picture in Picture

    /// Called with the layer the video is drawn into. The layer changes when the large view opens again.
    func attach(_ layer: AVPlayerLayer) {
        if picture?.playerLayer !== layer, AVPictureInPictureController.isPictureInPictureSupported() {
            picture = AVPictureInPictureController(playerLayer: layer)
        }
        canPiP = picture != nil
    }

    func togglePiP() {
        guard let picture else { return }
        if picture.isPictureInPictureActive { picture.stopPictureInPicture() } else { picture.startPictureInPicture() }
    }

    // MARK: The clock and the end

    private func startClock() {
        guard clock == nil else { return }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopClock() {
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
    }

    private func tick() {
        guard let item = player.currentItem, post != nil else { return }
        let duration = item.duration.seconds
        if duration.isFinite, duration > 0 { length = duration }
        if Date() >= settled {
            let now = player.currentTime().seconds
            if now.isFinite { position = max(0, min(now, length > 0 ? length : now)) }
        }
        let loaded = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
        if length > 0 { buffered = min(1, max(0, loaded / length)) }
        let going = player.timeControlStatus != .paused
        if going != isPlaying {
            isPlaying = going
            if going { isLoading = item.status != .readyToPlay; keepNamed() } else { remember(); keepNamed() }
        }
        if item.status == .failed, failed == nil { fail() }
        if item.status == .readyToPlay, isLoading { isLoading = false }
        if Date().timeIntervalSince(namedAt) > 5 { namedAt = Date(); nowPlaying() }
    }

    // MARK: Sessions, headphones, calls

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in self?.interruption(type, goOn: options.contains(.shouldResume)) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            Task { @MainActor in if reason == .oldDeviceUnavailable { self?.pause() } }
        })
    }

    private func interruption(_ type: AVAudioSession.InterruptionType?, goOn: Bool) {
        guard post != nil else { return }
        if type == .began {
            interrupted = true
            wasPlaying = isPlaying
            player.pause()
        } else if type == .ended, goOn, interrupted, wasPlaying {
            interrupted = false
            play()
        }
    }

    // MARK: The lock screen and the buttons on headphones

    private func register() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Playback) -> Void) {
            command.isEnabled = true
            commands.append((command, command.addTarget { [weak self] _ in
                Task { @MainActor in guard let self, self.post != nil else { return }; action(self) }
                return .success
            }))
        }
        on(center.playCommand) { $0.play() }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        on(center.nextTrackCommand) { $0.step(1) }
        on(center.previousTrackCommand) { $0.step(-1) }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        on(center.skipForwardCommand) { $0.skip(10) }
        on(center.skipBackwardCommand) { $0.skip(-10) }
    }

    /// Nothing about the post: only "Tawny", as chosen.
    private func nowPlaying() {
        guard post != nil else { return }
        namedAt = Date()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: "Tawny",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if length > 0 { info[MPMediaItemPropertyPlaybackDuration] = length }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// The system writes its own entry when a video starts; ours is written again after it.
    private func keepNamed() {
        nowPlaying()
        naming?.cancel()
        naming = Task {
            for wait in [0.3, 0.8] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                nowPlaying()
            }
        }
    }
}

/// Turning the phone pages the iPhone too, but only the video is ever sideways.
@MainActor
enum Orientation {
    static var allowed: UIInterfaceOrientationMask = .portrait

    /// Turns to the one asked for; afterwards `then` is what the phone may turn to by itself.
    static func turn(_ mask: UIInterfaceOrientationMask, then: UIInterfaceOrientationMask? = nil) {
        allowed = then ?? mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

/// Where long videos were left, by their number.
private enum Places {
    private static let key = "places"
    private static var all: [String: Double] { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }

    static func of(_ post: Post) -> Double? { (post.duration ?? 0) >= 120 ? all["\(post.id)"] : nil }

    static func set(_ post: Post, _ second: Double, of length: Double) {
        guard length >= 120 else { return }
        var places = all
        places["\(post.id)"] = second > 10 && second < length - 10 ? second : nil
        for old in places.keys.sorted(by: { Int($0) ?? 0 > Int($1) ?? 0 }).dropFirst(100) { places[old] = nil }
        UserDefaults.standard.set(places, forKey: key)
    }
}
