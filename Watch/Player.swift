import AVFoundation
import MediaPlayer
import TawnyKit
import WatchKit

/// The open viewer: which post is on, and its playback. AirPods, Now Playing and the end of a video can move it on with the wrist down, so it lives outside the views.
@MainActor
final class Player: ObservableObject {
    let list: FeedModel
    /// Only the sound: from one video with sound to the next, without a picture.
    @Published private(set) var listens: Bool
    /// A playlist plays: it says what comes next, and the list of the view does not.
    let play: PlayContext?
    /// When it stops by itself.
    enum Sleep: Equatable { case off, minutes(Int, until: Date), endOfVideo }
    @Published private(set) var sleep = Sleep.off
    private var placedAt = Date.distantPast
    let player = AVPlayer()
    @Published private(set) var post: Post
    /// Until the first frame has really been shown.
    @Published private(set) var loading = true
    @Published private(set) var stalled = false
    @Published private(set) var buffered = 0.0
    @Published private(set) var failed: String?
    @Published private(set) var volume = AVAudioSession.sharedInstance().outputVolume
    /// The saved file that is on: the library must not remove it now.
    private(set) static var file: URL?
    static var files: Set<String> { file.map { [$0.lastPathComponent] } ?? [] }
    /// A streamed file in the cache that is on: it has to stay there.
    private var pinned: URL? {
        didSet {
            if let oldValue { Store.shared.unpin(oldValue) }
            if let pinned { Store.shared.pin(pinned) }
        }
    }
    private var streamed: (url: URL, bytes: Int)?
    private var ahead = false
    private var startedAt: Double?

    private var open = false
    private var hasSound = false
    private(set) var position = 0.0
    private(set) var length = 0.0
    private var isPlaying = false
    /// Told to play, also while it still loads. Not asked of the player at a press: the system's player may have answered the same press already.
    private(set) var runs = false
    /// Paused by hand. Everything else that stops the player (the session changing, a call, Siri) is not the owner's wish, and the video goes on afterwards.
    private var pausedByHand = false
    private var interrupted = false
    private var asking = false
    private var question = 0
    private var refusals = 0
    private var joins = 0
    private var lastJoin = Date.distantPast
    private var wasReady = false
    private var retried = false
    private var stuckSince: Date?
    private var waitingSince: Date?
    private var named = Date.distantPast
    private var seek = 0
    private let silence = Silence()
    private var ticker: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var titling: Task<Void, Never>?
    private var moving: Task<Void, Never>?
    private var commands: [(MPRemoteCommand, Any)] = []
    private var observers: [NSObjectProtocol] = []
    private var volumeObserver: NSKeyValueObservation?

    init(_ post: Post, in list: FeedModel, listens: Bool = false, play: PlayContext? = nil) {
        self.play = play
        self.post = post
        self.list = list
        self.listens = listens
    }

    // MARK: Opening and moving

    func start() {
        guard !open else { return }
        open = true
        observe()
        load()
    }

    func close() {
        guard open else { return }
        open = false
        remember()
        silence.stop("closed")
        for task in [ticker, checking, titling, moving] { task?.cancel() }
        player.pause()
        player.replaceCurrentItem(with: nil)
        question += 1
        Sound.release()
        clearNowPlaying()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        volumeObserver = nil
        Self.file = nil
        pinned = nil
        Log.add("closed")
    }

    func canStep(_ by: Int) -> Bool { play != nil || listens || neighbour(by, videosOnly: false) != nil }

    private func neighbour(_ by: Int, videosOnly: Bool) -> Post? {
        let posts = list.posts
        guard var at = posts.firstIndex(where: { $0.id == post.id }) else { return nil }
        at += by
        while posts.indices.contains(at) {
            if fits(posts[at], videosOnly) { return posts[at] }
            at += by
        }
        return nil
    }

    private func fits(_ post: Post, _ videosOnly: Bool) -> Bool { listens ? post.hasSound : !videosOnly || post.kind == .video }

    /// Another post of the list. Headphones move between videos only and go round at the end.
    func step(_ by: Int, videosOnly: Bool = false) {
        guard open else { return }
        if let play {
            // Back means the beginning first, as everywhere.
            if by < 0, position > 3, !loading { return replay() }
            if by > 0 { play.queue.next() } else { play.queue.previous() }
            return showQueued()
        }
        if let next = neighbour(by, videosOnly: videosOnly) { return show(next) }
        guard videosOnly || listens else { return }
        moving?.cancel()
        moving = Task {
            if by > 0 {
                // The rest of the list may not be loaded yet.
                silence.start()
                for _ in 0..<4 where list.hasMore {
                    await list.more()
                    guard !Task.isCancelled, open else { return }
                    if let next = neighbour(by, videosOnly: true) { return show(next) }
                }
            }
            let videos = list.posts.filter { fits($0, true) }
            guard let next = by > 0 ? videos.first : videos.last else { return }
            if next.id == post.id { replay() } else { show(next) }
        }
    }

    /// Something of the playlist was chosen by hand.
    func go(to id: Int) {
        guard open, let play else { return }
        play.queue.go(to: id)
        showQueued()
    }

    private func showQueued() {
        guard let play else { return }
        // One that is gone or broken is passed over, but not for ever.
        for _ in 0..<play.queue.order.count {
            if let entry = Library.shared.shelf.items[play.queue.current], Library.shared.file(for: entry.post) != nil {
                if entry.id == post.id { replay() } else { show(entry.post) }
                return play.keep(at: 0)
            }
            play.queue.next()
        }
        pause()
    }

    /// The end of a video.
    private func ended() {
        if sleep == .endOfVideo { return fallAsleep() }
        if let play {
            // Off: the last one was played.
            if play.queue.ended() != nil { showQueued() } else { pause(); play.finish() }
        } else if listens || UserDefaults.standard.string(forKey: Prefs.atEnd) == "next" { step(1, videosOnly: true) } else { replay() }
    }

    /// Only the sound, or the picture as well: the same video goes on.
    func toggleListening() {
        let at = position
        listens.toggle()
        // Saved videos are one file for both; a stream changes to its smallest version or back.
        if Self.file == nil, let video = version(of: post), let url = video.url {
            let item = AVPlayerItem(url: Store.shared.find(url) ?? url)
            startedAt = at
            item.seek(to: CMTime(seconds: at, preferredTimescale: 600), completionHandler: nil)
            player.replaceCurrentItem(with: item)
            streamed = nil
            loading = true
            if runs { player.play() }
        }
        tick(every: 0.25)
    }

    // MARK: Falling asleep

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

    /// Quieter for the last ten seconds, then silent, and the headphones are free again.
    private func watchSleep() {
        guard case .minutes(_, let until) = sleep else { return }
        let left = until.timeIntervalSinceNow
        if left <= 0 { fallAsleep() } else if left < 10 { player.volume = Float(left / 10) }
    }

    private func fallAsleep() {
        sleep = .off
        pausedByHand = true
        runs = false
        player.pause()
        player.volume = 1
        silence.stop("asleep")
        remember()
        nowPlaying()
        Log.add("asleep")
    }

    private func show(_ next: Post) {
        remember()
        // Between two videos with the wrist down nothing plays, and the app would be put to sleep.
        if hasSound { silence.start() }
        post = next
        retried = false
        load()
        if let at = list.posts.firstIndex(where: { $0.id == next.id }), at + 5 > list.posts.count { Task { await list.more() } }
    }

    private func load() {
        list.lastOpened = post.id
        ticker?.cancel()
        checking?.cancel()
        loading = true
        stalled = false
        buffered = 0
        failed = nil
        position = 0
        length = 0
        isPlaying = false
        stuckSince = nil
        waitingSince = nil
        guard post.kind == .video else {
            silence.stop("no video")
            runs = false
            player.replaceCurrentItem(with: nil)
            Self.file = nil
            hasSound = false
            Sound.release()
            clearNowPlaying()
            return
        }
        let saved = Library.shared.file(for: post)
        Self.file = saved
        streamed = nil
        ahead = false
        let site = saved == nil ? version(of: post) : nil
        // Seen before, or loaded ahead: from here, at once.
        let kept = site?.url.flatMap { Store.shared.find($0) }
        pinned = kept == nil ? nil : site?.url
        guard let url = saved ?? kept ?? site?.url else {
            failed = "No video for the Watch"
            return
        }
        if saved == nil, kept == nil, let site { streamed = (url, site.size) }
        Log.add(saved != nil ? "open, saved" : kept != nil ? "open, cached" : "open, stream")
        let item = AVPlayerItem(url: url)
        startedAt = play?.takeSecond() ?? Places.of(post)
        if let place = startedAt { item.seek(to: CMTime(seconds: place, preferredTimescale: 600), completionHandler: nil) }
        player.replaceCurrentItem(with: item)
        player.volume = 1
        player.actionAtItemEnd = .none
        player.audiovisualBackgroundPlaybackPolicy = .automatic
        pausedByHand = false
        interrupted = false
        runs = true
        hasSound = post.hasSound
        tick(every: 0.25)
        if hasSound { withSound() } else { player.play() }
    }

    private func version(of post: Post) -> Post.Video? { post.stream(shortSide: listens ? 1 : UserDefaults.standard.integer(forKey: Prefs.streamSide)) }

    /// This one is here whole: the next video may come, so that it starts at once.
    private func loadAhead() {
        guard !ahead else { return }
        ahead = true
        guard let next = neighbour(1, videosOnly: true), Library.shared.file(for: next) == nil, let video = version(of: next), let url = video.url, video.size < 6_000_000 else { return }
        Task { if await Loader.shared.link.isFast() { _ = try? await Loader.shared.file(url, .later, .motion) } }
    }

    /// Looked at to the end: kept, so that it need not be streamed once more. The system's player does not give away what it has loaded, so this loads it a second time; only small ones.
    private func keepStreamed() {
        guard let now = streamed, now.bytes < 8_000_000 else { return }
        streamed = nil
        Task { if await !Loader.shared.link.isSaving { _ = try? await Loader.shared.file(now.url, .later, .motion) } }
    }

    /// Videos with sound play like music: through the long-form session, on with the wrist down.
    private func withSound() {
        joins = 0
        refusals = 0
        wasReady = false
        register()
        keepNamed()
        askForSession()
    }

    func retry() {
        retried = true
        load()
    }

    // MARK: Play and pause

    func toggle() { if runs { pause() } else { resume() } }

    private func pause() {
        pausedByHand = true
        runs = false
        checking?.cancel()
        silence.start()
        player.pause()
        // The system's player writes its own entry on a pause too, and the next press has to come here.
        keepNamed()
        Log.add("paused by hand")
    }

    /// While the silence runs the system may still count the sound as playing and send "pause" for the next press. That press means play, unless the headphones have left.
    private func pauseFromHeadphones() {
        guard silence.isOn, pausedByHand else { return pause() }
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard silence.isOn, open, pausedByHand, Sound.hasHeadphones(fresh: true) else { return }
            resume()
        }
    }

    private func resume() {
        guard post.kind == .video else { return }
        // A playlist that was over begins again.
        if let play, play.isOver { play.queue.next(); return showQueued() }
        silence.stop("play")
        pausedByHand = false
        runs = true
        player.play()
        // A call or Siri ended the session: without a new one the sound stays off.
        let again = interrupted
        interrupted = false
        if hasSound, !asking, again || (Sound.isWanted && !Sound.isReady && refusals < 2) { askForSession() }
        keepNamed()
        makeSure()
    }

    /// Play was pressed: it has to play. The headphones may have gone back to the iPhone during the pause.
    private func makeSure() {
        checking?.cancel()
        checking = Task {
            for (turn, wait) in [0.7, 2.5].enumerated() {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, open, runs, !interrupted, failed == nil, player.timeControlStatus == .paused else { return }
                Log.add("still paused")
                if turn == 0, hasSound {
                    if !asking { askForSession() }
                } else {
                    Sound.playMeanwhile()
                    player.play()
                }
            }
        }
    }

    private func replay() {
        silence.stop("replay")
        runs = true
        position = 0
        jump(to: 0, exact: true)
        player.play()
    }

    private func jump(to second: Double, exact: Bool = false) {
        position = second
        seek += 1
        let this = seek, slack = exact ? CMTime.zero : CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: second, preferredTimescale: 600), toleranceBefore: slack, toleranceAfter: slack) { [weak self] _ in
            Task { @MainActor in if let self, self.seek == this { self.seek = 0 } }
        }
    }

    // MARK: The audio session

    private func askForSession() {
        asking = true
        question += 1
        let asked = question
        Sound.hold { [weak self] ok in
            guard let self, self.question == asked else { return }
            self.asking = false
            self.lastJoin = Date()
            if !ok { self.refusals += 1 }
            self.noticeSession()
            guard self.open else { return }
            if self.runs { self.player.play() }
            // Paused before the headphones had answered: from now on they have to be kept.
            if self.pausedByHand { self.silence.start() }
            self.keepNamed()
        }
    }

    private func noticeSession() {
        let ready = Sound.isReady
        guard ready != wasReady else { return }
        wasReady = ready
        player.audiovisualBackgroundPlaybackPolicy = ready ? .continuesIfPossible : .automatic
        if ready { keepNamed() } else { silence.stop("session off") }
    }

    private func interruption(_ type: AVAudioSession.InterruptionType?, goOn: Bool) {
        guard hasSound, open else { return }
        if type == .began {
            silence.stop("interrupted")
            interrupted = true
        } else if type == .ended, goOn, interrupted, !pausedByHand { resume() }
    }

    /// Should the system have paused it all the same when the app went away.
    private func goOnOutside() {
        guard hasSound, open, runs else { return }
        Task {
            for wait in [0.5, 1, 2.5] {
                try? await Task.sleep(for: .seconds(wait))
                guard open, runs, !interrupted, WKApplication.shared().applicationState != .active else { return }
                if Sound.isReady, player.timeControlStatus == .paused { player.play(); Log.add("outside: play again") }
            }
        }
    }

    // MARK: Now Playing

    private func register() {
        guard commands.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        func on(_ name: String, _ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.isEnabled = true
            commands.append((command, command.addTarget { [weak self] _ in
                let press: @MainActor () -> Void = {
                    guard let self, self.open else { return }
                    Log.add("button \(name)")
                    action(self)
                    self.nowPlaying()
                }
                // At once: paused in the background the app may be put to sleep again right after this.
                if Thread.isMainThread { MainActor.assumeIsolated(press) } else { Task { @MainActor in press() } }
                return .success
            }))
        }
        on("play", center.playCommand) { $0.resume() }
        on("pause", center.pauseCommand) { $0.pauseFromHeadphones() }
        on("play/pause", center.togglePlayPauseCommand) { $0.toggle() }
        on("next", center.nextTrackCommand) { $0.step(1, videosOnly: true) }
        on("previous", center.previousTrackCommand) { $0.step(-1, videosOnly: true) }
    }

    /// Nothing about the video: this is on the lock screen, the watch face and the car.
    private func nowPlaying() {
        guard hasSound, open else { return }
        named = Date()
        var info: [String: Any] = [MPMediaItemPropertyTitle: "Tawny", MPNowPlayingInfoPropertyElapsedPlaybackTime: position, MPNowPlayingInfoPropertyPlaybackRate: player.rate > 0 ? 1.0 : 0.0]
        if length > 0 { info[MPMediaItemPropertyPlaybackDuration] = length }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        for (command, _) in commands where !command.isEnabled { command.isEnabled = true }
    }

    /// The system's player writes its own entry when a video starts, a moment later than we do. So ours is written again after it.
    private func keepNamed() {
        nowPlaying()
        titling?.cancel()
        titling = Task {
            for wait in [0.3, 0.7, 1.5] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                nowPlaying()
            }
        }
    }

    private func clearNowPlaying() {
        titling?.cancel()
        for (command, token) in commands { command.removeTarget(token) }
        commands = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Watching the player

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, self.open, let item, item === self.player.currentItem else { return }
                Places.forget(self.post)
                self.keepStreamed()
                self.ended()
                self.keepNamed()
            }
        })
        observers.append(center.addObserver(forName: WKApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.remember()
                self.nowPlaying()
                self.goOnOutside()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in self?.interruption(type, goOn: options.contains(.shouldResume)) }
        })
        volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            let value = session.outputVolume
            Task { @MainActor in self?.volume = value }
        }
    }

    private func tick(every seconds: Double) {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                // Often only while something moves on a screen that is on.
                let busy = (self?.isPlaying ?? false) || (self?.loading ?? false)
                try? await Task.sleep(for: .seconds(busy && WKApplication.shared().applicationState != .background ? seconds : 1))
                guard let self, !Task.isCancelled else { return }
                self.look()
            }
        }
    }

    private func look() {
        guard let item = player.currentItem else { return }
        if item.status == .failed { return failure(item.error as NSError?) }
        watchSleep()
        let duration = item.duration.seconds, now = player.currentTime().seconds
        if duration.isFinite, duration > 0 { length = duration }
        if seek == 0, now.isFinite { position = now }
        // The site's tag can be missing: then the file itself tells.
        if !hasSound, item.status == .readyToPlay, item.tracks.contains(where: { $0.assetTrack?.mediaType == .audio }) {
            hasSound = true
            withSound()
        }
        let playing = player.timeControlStatus == .playing
        // Play in the system's own controls does not come through here.
        if playing, player.rate > 0 { silence.stop("plays") }
        if !asking || playing { runs = player.timeControlStatus != .paused }
        if playing != isPlaying {
            isPlaying = playing
            if playing {
                let again = pausedByHand || interrupted
                pausedByHand = false
                interrupted = false
                if hasSound, again, !asking, !Sound.isReady, refusals < 2 { askForSession() }
            } else { noticePause() }
            Log.add(playing ? "plays" : "stopped")
            keepNamed()
        } else if Date().timeIntervalSince(named) > 4 { nowPlaying() }
        if let play, playing, !loading, Date().timeIntervalSince(placedAt) > 10 { placedAt = Date(); play.keep(at: position) }

        let loaded = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
        if loading, length > 0 {
            let fraction = min(1, max(0, loaded / length))
            if abs(fraction - buffered) > 0.01 { buffered = fraction }
            playIfStuck(item, playing, fraction)
        }
        // "Playing" is told a moment before the first frame is there.
        if loading, playing, now > (startedAt ?? 0) + 0.15 || (startedAt == nil && position > 1) { loading = false }
        if !loading, length > 0, loaded >= length - 0.3 { loadAhead() }
        if hasSound { noticeSession() }
        if playing { joinIfPossible() }
        if !loading, player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            let since = waitingSince ?? Date()
            waitingSince = since
            if !stalled, Date().timeIntervalSince(since) > 0.8 { stalled = true }
        } else {
            waitingSince = nil
            if stalled { stalled = false }
        }
    }

    /// Paused with the system player's own controls.
    private func noticePause() {
        guard player.timeControlStatus == .paused, !interrupted, !loading, !pausedByHand else { return }
        // A session being set up stops the player for a moment, and leaving the app is not a pause either.
        if asking, Date().timeIntervalSince(Sound.askedAt) < 1.5 { return }
        guard WKApplication.shared().applicationState == .active else { return }
        pausedByHand = true
        silence.start()
    }

    /// Loaded, and nothing happens: the headphones never answered, or the play was lost.
    private func playIfStuck(_ item: AVPlayerItem, _ playing: Bool, _ fraction: Double) {
        guard !playing, !pausedByHand, !interrupted, item.status == .readyToPlay, item.isPlaybackLikelyToKeepUp || fraction > 0.98 else { stuckSince = nil; return }
        let since = stuckSince ?? Date()
        stuckSince = since
        guard Date().timeIntervalSince(since) > (asking ? 3 : 2) else { return }
        stuckSince = nil
        if asking { Sound.playMeanwhile() }
        player.playImmediately(atRate: 1)
    }

    /// The answer was no, and now there are headphones.
    private func joinIfPossible() {
        guard hasSound, !Sound.isReady, !asking, joins < 3, Date().timeIntervalSince(lastJoin) > 3, Sound.isWanted, Sound.hasHeadphones() else { return }
        joins += 1
        lastJoin = Date()
        askForSession()
    }

    private func failure(_ error: NSError?) {
        guard failed == nil else { return }
        Log.add("failed: \(error?.domain ?? "?") \(error?.code ?? 0)")
        // A first request over the iPhone's Bluetooth times out now and then without anything being wrong.
        if !retried {
            retried = true
            load()
        } else {
            failed = error?.domain == NSURLErrorDomain ? "No connection" : "Could not play"
            silence.stop("failed")
        }
    }

    private func remember() {
        guard post.kind == .video, !loading else { return }
        Places.set(post, position, of: length)
        play?.keep(at: position)
    }
}

/// Where long videos were left.
enum Places {
    private static let key = "places"
    private static var all: [String: Double] { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }

    static func of(_ post: Post) -> Double? { (post.duration ?? 0) >= 120 ? all["\(post.id)"] : nil }

    static func set(_ post: Post, _ second: Double, of length: Double) {
        guard length >= 120 else { return }
        var places = all
        places["\(post.id)"] = second > 10 && second < length - 10 ? second : nil
        // The numbers rise with time, so the oldest posts go first.
        for old in places.keys.sorted(by: { Int($0) ?? 0 > Int($1) ?? 0 }).dropFirst(100) { places[old] = nil }
        UserDefaults.standard.set(places, forKey: key)
    }

    static func forget(_ post: Post) { set(post, 0, of: .infinity) }
}
