import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import TawnyKit
import UIKit

/// Files that play must not be cleared away.
enum Player { @MainActor static var files: Set<String> = [] }

/// How far the video is. Apart from `Playback`: it changes five times a second, and only the bars and clocks shall be drawn again for it. An open menu that is drawn again cannot be tapped.
@MainActor
final class PlayTime: ObservableObject {
    @Published fileprivate(set) var position: Double = 0
    @Published fileprivate(set) var length: Double = 0
    /// How much of the video has arrived, for the bar behind the timeline.
    @Published fileprivate(set) var buffered: Double = 0
}

/// The video that is on, on screen or only in the ears. Shared by every page: the large view, the
/// small player above the tabs, and the lock screen go on with the same one.
@MainActor
final class Playback: ObservableObject {
    static let shared = Playback()

    /// Another one after each video that came from a list or went back to it.
    private(set) var player = AVPlayer()
    @Published private(set) var post: Post?
    /// Started, or waiting for a connection: what the button says "Pause" to.
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    let time = PlayTime()
    private(set) var position: Double { get { time.position } set { if newValue != time.position { time.position = newValue } } }
    private(set) var length: Double { get { time.length } set { if newValue != time.length { time.length = newValue } } }
    private var buffered: Double { get { time.buffered } set { if newValue != time.buffered { time.buffered = newValue } } }
    @Published private(set) var failed: String?
    @Published private(set) var canPiP = false
    /// Only the sound: from one video with sound to the next, in the order of `queue`.
    @Published private(set) var listens = false
    @Published private(set) var queue: PlayQueue?
    /// When it stops by itself.
    enum Sleep: Equatable { case off, minutes(Int, until: Date), endOfVideo }
    @Published private(set) var sleep = Sleep.off
    /// Videos in a row that could not be played while only listening.
    private var broken = 0
    var isMuted: Bool { !listens && !Sound.shared.isOn }
    /// The switch was used.
    func quiet() { player.isMuted = isMuted; nowPlaying() }

    /// The large view is open, or the small window of the system: only then a video goes on that is not just listened to.
    private(set) var isShown = false
    var isInWindow: Bool { picture?.isPictureInPictureActive ?? false }
    /// Rises when the small window asks for the app again.
    @Published private(set) var returns = 0
    /// A finger is on the timeline.
    @Published var isScrubbing = false
    private lazy var window = Window(self)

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
    }

    // MARK: Opening and stopping

    /// Shows this post. The same post goes on where it is; another one begins from its remembered place.
    func open(_ post: Post, in list: FeedModel? = nil) {
        if let list { self.list = list }
        if listens {
            // The picture again: the same video goes on where it is, in the size for the screen.
            let place = self.post?.id == post.id ? position : nil
            listens = false
            queue = nil
            // It was heard until now.
            Sound.shared.isOn = true
            return load(post, at: place)
        }
        if self.post?.id == post.id, failed == nil { return }
        if Reel.shared.canLend(post) {
            // This player goes into the list for the other one: empty.
            stopClock()
            player.pause()
            player.replaceCurrentItem(with: nil)
            if let running = Reel.shared.lend(post, for: player) { return take(running.player, post, running.file) }
        }
        load(post)
    }

    /// From a list, at the second it is at.
    private func take(_ running: AVPlayer, _ post: Post, _ file: String?) {
        clear(for: post)
        player = running
        playingFile = file
        running.currentItem?.preferredForwardBufferDuration = 0
        running.preventsDisplaySleepDuringVideoPlayback = true
        let now = running.currentTime().seconds
        if now.isFinite { position = now }
        if let item = running.currentItem { watch(item, post) }
        isLoading = running.currentItem?.status != .readyToPlay
        begin()
    }

    /// Where the file of a video is: saved, or on the site in the size for this connection.
    static func source(of post: Post, onlySound: Bool = false) -> (URL, String?)? {
        if let saved = Library.shared.file(for: post) { return (saved, saved.lastPathComponent) }
        // The best is seldom much larger: about 1 Mbit/s at the median (measured on 198 videos).
        let side = onlySound ? 1 : Net.shared.isExpensive || Net.shared.isConstrained ? 720 : 100_000
        return post.stream(shortSide: side)?.url.map { ($0, nil) }
    }

    private func load(_ post: Post, at second: Double? = nil) {
        clear(for: post)
        guard let (source, file) = Self.source(of: post, onlySound: listens) else {
            isLoading = false
            failed = "No video to play"
            player.replaceCurrentItem(with: nil)
            nowPlaying()
            return
        }
        if let file { playingFile = file; Player.files.insert(file) }
        let item = AVPlayerItem(url: source)
        watch(item, post)
        player.replaceCurrentItem(with: item)
        if let place = second ?? Reel.shared.place(of: post) ?? Places.of(post) {
            position = place
            item.seek(to: CMTime(seconds: place, preferredTimescale: 600), completionHandler: nil)
        }
        begin()
    }

    private func begin() {
        player.actionAtItemEnd = .none
        Sound.shared.settle()
        player.play()
        isPlaying = true
        startClock()
        keepNamed()
    }

    private func watch(_ item: AVPlayerItem, _ post: Post) {
        let id = post.id
        state = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.post?.id == id else { return }
                if item.status == .readyToPlay { self.isLoading = false; self.broken = 0 }
                if item.status == .failed { self.fail() }
            }
        }
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, item === self.player.currentItem else { return }; self.ended() }
        }
    }

    /// The last video is over, this one comes.
    private func clear(for post: Post) {
        if let last = self.post, !listens { Reel.shared.remember(last, position) }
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
    }

    private func fail() {
        failed = "Could not play"
        isLoading = false
        isPlaying = false
        naming?.cancel()
        nowPlaying()
        // Nobody looks: the next one, but not for ever when there is no connection.
        if listens, broken < 3, (queue?.order.count ?? 0) > 1 {
            broken += 1
            step(1)
        }
    }

    /// Swiped away from in the large view: it stops and leaves nothing behind.
    func leave(_ post: Post) { if self.post?.id == post.id { stop() } }

    func shown() { isShown = true; Reel.shared.cover("large", true) }
    /// The large view has closed. What goes on without it: only sound that was asked for, and the small window.
    func closed() {
        isShown = false
        isScrubbing = false
        if let post, !listens, !isInWindow {
            // Back into the list, when it stands there; otherwise it is over.
            if failed == nil, isPlaying, list?.posts.contains(where: { $0.id == post.id }) ?? false {
                remember()
                stopClock()
                end.map { NotificationCenter.default.removeObserver($0) }
                end = nil
                state?.invalidate()
                state = nil
                // Two layers on one player can freeze it.
                picture?.playerLayer.player = nil
                player = Reel.shared.takeBack(post, player, file: playingFile)
                playingFile = nil
            }
            stop()
        }
        Reel.shared.cover("window", isInWindow)
        Reel.shared.cover("large", false)
    }
    fileprivate func windowClosed() {
        if !isShown, !listens, post != nil { stop() }
        Reel.shared.cover("window", false)
    }
    fileprivate func windowReturns() { if !isShown { returns += 1 } }

    func stop() {
        if let post, player.currentItem != nil, !listens { Reel.shared.remember(post, position) }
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
        listens = false
        queue = nil
        sleep = .off
        player.volume = 1
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        Sound.shared.settle()
    }

    // MARK: Playing

    func toggle() { if isPlaying { pause() } else { play() } }

    /// Double speed while the finger is down.
    func hurry(_ on: Bool) { if isPlaying, player.rate > 0 { player.rate = on ? 2 : 1 } }

    /// Again from the start of the same video.
    func retry() { if let post { load(post) } }

    func play() {
        guard post != nil, failed == nil, player.currentItem != nil else { return }
        Sound.shared.settle()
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
        if listens {
            if by > 0 { queue?.next() } else { queue?.previous() }
            return showQueued()
        }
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
        if sleep == .endOfVideo { seek(to: 0); return fallAsleep() }
        if listens {
            if queue?.ended() != nil { showQueued() } else { seek(to: 0); pause() }
            return
        }
        if UserDefaults.standard.string(forKey: Prefs.atEnd) == "next", let list, let next = neighbour(of: post, in: list, by: 1), next.id != post.id {
            load(next)
        } else {
            replay()
        }
    }

    private func remember() { if let post, length >= 120 { Places.set(post, position, of: length) } }

    // MARK: Only the sound

    static func canListen(to post: Post) -> Bool { post.kind == .video && post.hasSound }

    /// The videos with sound of a list, one after the other. The one that is on goes on where it is.
    func listen(to list: FeedModel, first: Post? = nil, shuffles: Bool = false) {
        guard let queue = PlayQueue(list.posts.filter(Self.canListen).map(\.id), first: first?.id, shuffles: shuffles), let next = list.posts.first(where: { $0.id == queue.current }) else { return }
        let place = post?.id == next.id ? position : nil
        self.list = list
        self.queue = queue
        listens = true
        load(next, at: place)
        fill()
    }

    /// Of the list, in the order they come.
    var upcoming: [Post] { posts(queue?.upcoming ?? []) }
    var queued: [Post] { posts(queue?.order ?? []) }
    private func posts(_ ids: [Int]) -> [Post] {
        let all = Dictionary((list?.posts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { all[$0] }
    }

    func go(to id: Int) { queue?.go(to: id); showQueued() }
    func move(_ id: Int, before other: Int?) { queue?.move(id, before: other) }
    func shuffle() { if let on = queue?.shuffles { queue?.shuffle(!on) } }
    func changeRepeat() { if let again = queue?.again { queue?.again = again == .all ? .one : again == .one ? .off : .all } }

    private func showQueued() {
        guard let queue, let next = list?.posts.first(where: { $0.id == queue.current }) else { return }
        if next.id == post?.id { replay() } else { load(next) }
        fill()
    }

    /// The rest of the list is asked for before the last video is over: between two videos in the background there is no time for it.
    private func fill() {
        guard let list, let queue, queue.upcoming.count < 3, list.hasMore else { return }
        Task {
            for _ in 0..<4 where list.hasMore && (self.queue?.upcoming.count ?? 3) < 3 {
                await list.more()
                guard listens, self.list === list else { return }
                _ = self.queue?.change(to: list.posts.filter(Self.canListen).map(\.id))
            }
        }
    }

    /// 10, 20, 30 minutes, the end of this video, off.
    func nextSleep() {
        switch sleep {
        case .off: sleep = .minutes(10, until: Date().addingTimeInterval(600))
        case .minutes(10, _): sleep = .minutes(20, until: Date().addingTimeInterval(1200))
        case .minutes(20, _): sleep = .minutes(30, until: Date().addingTimeInterval(1800))
        case .minutes: sleep = .endOfVideo
        case .endOfVideo: sleep = .off
        }
        player.volume = 1
    }

    /// Quieter for the last ten seconds, then silent.
    private func watchSleep() {
        guard case .minutes(_, let until) = sleep else { return }
        let left = until.timeIntervalSinceNow
        if left <= 0 { fallAsleep() } else if left < 10 { player.volume = Float(left / 10) }
    }

    private func fallAsleep() {
        sleep = .off
        pause()
        player.volume = 1
    }

    // MARK: Picture in Picture

    /// Called with the layer the video is drawn into. The layer changes when the large view opens again.
    func attach(_ layer: AVPlayerLayer) {
        if picture?.playerLayer !== layer, AVPictureInPictureController.isPictureInPictureSupported() {
            picture = AVPictureInPictureController(playerLayer: layer)
            picture?.delegate = window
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
        watchSleep()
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
            Task { @MainActor in if reason == .oldDeviceUnavailable { self?.pause(); Sound.shared.isOn = false } }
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
        // What is not heard has nothing to do on the lock screen.
        guard !isMuted else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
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

/// Hears when the system's small window closes.
private final class Window: NSObject, AVPictureInPictureControllerDelegate {
    private weak var play: Playback?
    init(_ play: Playback) { self.play = play }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.play?.windowClosed() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping @Sendable (Bool) -> Void) {
        Task { @MainActor in
            self.play?.windowReturns()
            // The large view needs a moment to open; until then the video must not be taken for left.
            try? await Task.sleep(for: .milliseconds(350))
            done(true)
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
        // First everybody has to hear what is allowed now, also the pages on top; only then can it be asked for.
        for window in scene.windows {
            var page = window.rootViewController
            while let one = page { one.setNeedsUpdateOfSupportedInterfaceOrientations(); page = one.presentedViewController }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { Log.add("turning: \($0.localizedDescription)") }
    }
}

/// Where long videos were left, by their number.
enum Places {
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
