import AVFoundation
import SwiftUI
import TawnyKit
import UIKit

/// One switch for the sound of all videos, in the lists and large. Off at each start of the app.
@MainActor
final class Sound: ObservableObject {
    static let shared = Sound()
    @Published var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            // One sound at a time: a tap on a video's speaker is about that video.
            if isOn, Playback.shared.listens { Playback.shared.stop() }
            settle()
        }
    }
    private var isLoud = false
    private var fading: Task<Void, Never>?

    /// Silent videos leave the music of other apps alone; what is heard takes its place.
    func settle() {
        let loud = isOn && (Playback.shared.post != nil || Reel.shared.playing != nil) || Playback.shared.listens, session = AVAudioSession.sharedInstance()
        fading?.cancel()
        // Between a list and the large view, or two videos, there is a moment without one: no reason to let the music in.
        if !loud, isLoud, isOn {
            fading = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { self.fade() } }
            return quiet()
        }
        if loud, !isLoud {
            try? session.setCategory(.playback, mode: .moviePlayback)
            try? session.setActive(true)
            isLoud = true
        } else if !loud, isLoud { fade() }
        quiet()
    }

    private func quiet() { Reel.shared.quiet(); Playback.shared.quiet() }

    private func fade() {
        let session = AVAudioSession.sharedInstance()
        // Other apps may go on only when nothing of ours plays for that moment.
        let running = Reel.shared.players.filter { $0.rate > 0 } + (Playback.shared.player.rate > 0 ? [Playback.shared.player] : [])
        running.forEach { $0.pause() }
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        try? session.setCategory(.ambient)
        running.forEach { $0.play() }
        isLoud = false
    }

    func start() { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
}

/// The videos in the lists. One plays, the next one is ready. The players are made once and handed around: also to the large view and back, so that a video goes on where it is.
@MainActor
final class Reel: ObservableObject {
    static let shared = Reel()

    /// Where a video or GIF stands on the screen.
    @MainActor
    final class Spot {
        let post: Post
        weak var list: FeedModel?
        var frame = CGRect.null
        init(_ post: Post, _ list: FeedModel?) { self.post = post; self.list = list }
    }

    @MainActor
    final class Slot: ObservableObject {
        fileprivate(set) var player = AVPlayer()
        fileprivate(set) var post: Post?
        fileprivate(set) var file: String?
        @Published fileprivate(set) var left: Double?
        @Published fileprivate(set) var failed = false
        /// It waits for the connection, and longer than one notices.
        @Published fileprivate(set) var isStuck = false
        fileprivate var clock: Any?
        fileprivate var end: NSObjectProtocol?
        fileprivate var state: NSKeyValueObservation?
        fileprivate var used = Date.distantPast
        fileprivate var waitsSince: Date?
        /// Where it is drawn.
        fileprivate weak var layer: AVPlayerLayer?
        func drawn(into layer: AVPlayerLayer) { self.layer = layer }
    }

    private let slots = [Slot(), Slot(), Slot()]
    var players: [AVPlayer] { slots.map(\.player) }
    /// The post that plays in a list.
    @Published private(set) var playing: Int?
    /// Rises when a player got another video: the cards look for theirs again.
    @Published private(set) var round = 0
    /// The part of the screen between the bars.
    var room = CGRect.zero
    private var spots: [ObjectIdentifier: Spot] = [:]
    /// Where each video was left, while the app runs.
    private var places: [Int: Double] = [:]
    private var pending: (id: Int, task: Task<Void, Never>)?
    /// Started by hand while nothing plays by itself.
    private var byHand: Int?
    private var isForward = true
    private var movedAt = Date.distantPast
    /// Something lies over the lists, or the app is not in front.
    private var covers: Set<String> = []
    /// A video that has just come back from the large view: its card may not stand there yet.
    private var holds = Date.distantPast

    private init() {
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.checkAllowed() } }
        }
    }

    // MARK: Which one

    static let key = "autoplay"
    var allows: Bool {
        let wish = Autoplay(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .always, process = ProcessInfo.processInfo
        return wish.allows(.init(systemAllows: UIAccessibility.isVideoAutoplayEnabled, isCalm: UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning, savesPower: process.isLowPowerModeEnabled,
                                 savesData: Net.shared.isConstrained, isHot: process.thermalState == .serious || process.thermalState == .critical, isMobile: Net.shared.isExpensive))
    }

    /// The largest GIF that comes by itself: they are heavy for what they show.
    private func isLight(_ post: Post) -> Bool { post.kind != .gif || Library.shared.file(for: post) != nil || post.size <= (Net.shared.isExpensive ? 3_000_000 : 10_000_000) }

    func moved(_ spot: Spot, to frame: CGRect) {
        let now = Date(), before = spot.frame
        spot.frame = frame
        spots[ObjectIdentifier(spot)] = spot
        var isFast = false
        if !before.isNull, abs(before.minX - frame.minX) < 1, before.minY != frame.minY {
            isForward = frame.minY < before.minY
            // Flicked past: more than a screen a second.
            isFast = abs(frame.minY - before.minY) > max(room.height, 400) * max(0.008, min(0.2, now.timeIntervalSince(movedAt)))
            movedAt = now
        }
        look(isFast: isFast)
    }

    func gone(_ spot: Spot) {
        spots[ObjectIdentifier(spot)] = nil
        look()
    }

    func cover(_ name: String, _ on: Bool) {
        if on { covers.insert(name) } else { covers.remove(name) }
        look()
    }

    private func checkAllowed() { if !allows, playing != byHand { rest() } else { look() } }

    private func look(isFast: Bool = false) {
        if playing != nil, Date() < holds { return }
        guard covers.isEmpty, room.height > 0 else { return rest() }
        let near = spots.values.filter { abs($0.frame.midX - room.midX) < room.width / 4 }
        let places = near.map { FeedStage.Place(id: $0.post.id, top: $0.frame.minY, bottom: $0.frame.maxY) }
        let winner = FeedStage.winner(places, top: room.minY, bottom: room.maxY, now: playing)
        if let playing, playing != winner, !(places.first { $0.id == playing }.map { FeedStage.goesOn($0, top: room.minY, bottom: room.maxY) } ?? false) { rest() }
        guard let winner, winner != playing, allows, let spot = near.first(where: { $0.post.id == winner }), isLight(spot.post) else { pending?.task.cancel(); pending = nil; return }
        if pending?.id == winner, !isFast { return }
        pending?.task.cancel()
        pending = (winner, Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.start(spot.post, in: spot.list)
        })
    }

    /// Nothing plays any more; what is loaded stays for the way back.
    private func rest() {
        pending?.task.cancel()
        pending = nil
        byHand = nil
        guard playing != nil else { return }
        for slot in slots { pause(slot) }
        playing = nil
        Sound.shared.settle()
    }

    // MARK: Playing

    /// A tap on a video that does not play by itself. True: it plays now. False: it does already, or would; the tap wants it large.
    func playsByHand(_ spot: Spot) -> Bool {
        guard playing != spot.post.id, !allows || !isLight(spot.post) else { return false }
        byHand = spot.post.id
        start(spot.post, in: spot.list)
        return true
    }

    func retry(_ post: Post) {
        guard let slot = slot(post) else { return }
        load(post, into: slot)
        play(slot)
    }

    func slot(_ post: Post) -> Slot? { slots.first { $0.post?.id == post.id } }

    private func start(_ post: Post, in list: FeedModel?) {
        if post.kind == .video {
            let mine = slot(post) ?? free(but: [])
            if mine.post?.id != post.id { load(post, into: mine) }
            for other in slots where other !== mine { pause(other) }
            playing = post.id
            Sound.shared.settle()
            play(mine)
        } else {
            slots.forEach(pause)
            playing = post.id
            Sound.shared.settle()
        }
        // The one that comes: without this each begins with a wait of half a second.
        guard allows, ProcessInfo.processInfo.thermalState == .nominal, let list, let next = FeedStage.next(after: post.id, in: list.posts, forward: isForward), slot(next) == nil else { return }
        load(next, into: free(but: [post.id]))
    }

    /// The player that was not needed for the longest time.
    private func free(but kept: [Int]) -> Slot {
        let able = slots.filter { slot in slot.post.map { !kept.contains($0.id) && $0.id != playing } ?? true }
        return able.first { $0.post == nil } ?? able.min { $0.used < $1.used } ?? slots[0]
    }

    private func play(_ slot: Slot) {
        slot.used = Date()
        slot.player.isMuted = isSilent
        slot.player.play()
    }

    private func pause(_ slot: Slot) {
        remember(slot)
        slot.player.pause()
        slot.waitsSince = nil
        slot.isStuck = false
    }

    private func remember(_ slot: Slot) {
        guard let post = slot.post, slot.player.currentItem?.status == .readyToPlay else { return }
        let now = slot.player.currentTime().seconds
        if now.isFinite { places[post.id] = now }
    }

    private var isSilent: Bool { !Sound.shared.isOn || Playback.shared.listens }
    func quiet() { for slot in slots { slot.player.isMuted = isSilent } }

    // MARK: Players

    private func load(_ post: Post, into slot: Slot) {
        empty(slot)
        slot.used = Date()
        guard let (url, file) = Playback.source(of: post) else { slot.post = post; slot.failed = true; round += 1; return }
        let item = AVPlayerItem(url: url)
        // Enough to begin; the rest comes while it plays.
        item.preferredForwardBufferDuration = 5
        if let place = places[post.id] ?? Places.of(post), place > 0.5 { item.seek(to: CMTime(seconds: place, preferredTimescale: 600), completionHandler: nil) }
        slot.player.replaceCurrentItem(with: item)
        fill(slot, with: post, file: file)
    }

    /// The slot has its player and item; from here on it is watched.
    private func fill(_ slot: Slot, with post: Post, file: String?) {
        slot.post = post
        slot.file = file
        if let file { Player.files.insert(file) }
        slot.failed = false
        slot.left = post.duration
        let player = slot.player, item = player.currentItem
        player.isMuted = isSilent
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        slot.end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
            Task { @MainActor in player?.seek(to: .zero, completionHandler: { _ in }) }
        }
        slot.state = item?.observe(\.status, options: [.new]) { [weak slot] item, _ in
            Task { @MainActor in if item.status == .failed, slot?.player.currentItem === item { slot?.failed = true } }
        }
        slot.clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self, weak slot] time in
            Task { @MainActor in if let slot { self?.tick(slot, time.seconds) } }
        }
        round += 1
    }

    private func tick(_ slot: Slot, _ now: Double) {
        guard let item = slot.player.currentItem else { return }
        let length = item.duration.seconds
        if length.isFinite, length > 0, now.isFinite {
            let left = max(0, (length - now).rounded())
            if left != slot.left { slot.left = left }
        }
        let waits = slot.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if !waits { slot.waitsSince = nil } else if slot.waitsSince == nil { slot.waitsSince = Date() }
        let stuck = slot.waitsSince.map { Date().timeIntervalSince($0) > 2 } ?? false
        if stuck != slot.isStuck { slot.isStuck = stuck }
    }

    private func unwatch(_ slot: Slot) {
        if let clock = slot.clock { slot.player.removeTimeObserver(clock) }
        slot.clock = nil
        slot.end.map { NotificationCenter.default.removeObserver($0) }
        slot.end = nil
        slot.state?.invalidate()
        slot.state = nil
        slot.waitsSince = nil
        slot.isStuck = false
    }

    private func empty(_ slot: Slot) {
        remember(slot)
        unwatch(slot)
        slot.player.pause()
        slot.player.replaceCurrentItem(with: nil)
        if let file = slot.file { Player.files.remove(file) }
        slot.file = nil
        slot.post = nil
    }

    // MARK: To the large view and back

    func canLend(_ post: Post) -> Bool { slot(post).map { !$0.failed && $0.player.currentItem != nil } ?? false }

    /// Gives the player of this post away, with its video running, and takes an empty one for it.
    func lend(_ post: Post, for empty: AVPlayer) -> (player: AVPlayer, file: String?)? {
        guard let slot = slot(post), !slot.failed, slot.player.currentItem != nil else { return nil }
        unwatch(slot)
        let running = slot.player, file = slot.file
        // First let go here: of two layers on one player only one shows the video.
        slot.layer?.player = nil
        slot.player = empty
        slot.file = nil
        slot.post = nil
        if playing == post.id { playing = nil }
        round += 1
        return (running, file)
    }

    /// The large view has closed: its video goes on in the list when it is in sight there. Returns an empty player for the next time.
    func takeBack(_ post: Post, _ player: AVPlayer, file: String?) -> AVPlayer {
        let slot = slot(post) ?? free(but: [])
        empty(slot)
        let other = slot.player
        slot.player = player
        player.currentItem?.preferredForwardBufferDuration = 5
        fill(slot, with: post, file: file)
        slot.used = Date()
        playing = post.id
        byHand = post.id
        // The list first scrolls to it.
        holds = Date().addingTimeInterval(0.8)
        Task { try? await Task.sleep(for: .milliseconds(850)); look() }
        return other
    }

    func place(of post: Post) -> Double? { places[post.id] }
    func remember(_ post: Post, _ second: Double) { places[post.id] = second }

    /// Another account, or no memory.
    func clear() {
        holds = .distantPast
        rest()
        slots.forEach(empty)
        round += 1
    }
}

/// The video or GIF of a card. Its still picture lies under it until there is something to see.
struct Moving: View {
    let post: Post
    @ObservedObject private var reel = Reel.shared

    var body: some View {
        if post.kind == .video { if let slot = reel.slot(post) { SlotVideo(slot: slot, isOn: reel.playing == post.id) } } else if reel.playing == post.id, let url = Library.shared.file(for: post) ?? post.original.url {
            MovingPicture(url: url, small: post.small(webp: Pictures.readsWebp), mode: .fill, isQuiet: true)
        }
    }
}

private struct SlotVideo: View {
    @ObservedObject var slot: Reel.Slot
    let isOn: Bool
    @State private var isReady = false

    var body: some View {
        VideoSurface(player: slot.player, fills: true, ready: { isReady = $0 }, attach: { slot.drawn(into: $0) })
            .opacity(isReady ? 1 : 0).animation(.easeOut(duration: 0.12), value: isReady)
            .overlay {
                if isOn, slot.failed {
                    Button("This video did not load. Try again") { if let post = slot.post { Reel.shared.retry(post) } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.words).padding(.horizontal, 16).frame(height: 44).background(.black.opacity(0.72), in: Capsule())
                } else if isOn, slot.isStuck { ProgressView().tint(.white).accessibilityLabel("Loading the video") }
            }
    }
}

/// What a card says on its picture: how long, a GIF, part of a comic; and the sound of all videos.
struct MovingMarks: View {
    let post: Post
    @ObservedObject private var reel = Reel.shared
    @ObservedObject private var sound = Sound.shared

    var body: some View {
        HStack(alignment: .bottom) {
            if post.kind != .picture || !post.pools.isEmpty {
                HStack(spacing: 5) {
                    if !post.pools.isEmpty { Image(systemName: "book.closed.fill").font(.system(size: 11)) }
                    if post.kind == .gif { Text("GIF") }
                    if post.kind == .video { if let slot = reel.slot(post) { Left(slot: slot, post: post) } else if let seconds = post.duration, seconds > 0 { Text(clock(seconds)) } else { Image(systemName: "play.fill").font(.system(size: 11)) } }
                }
                .numerals(13).foregroundStyle(Color.words).padding(.horizontal, 9).frame(minHeight: 28).background(.black.opacity(0.6), in: Capsule())
                .accessibilityHidden(true).allowsHitTesting(false)
            }
            Spacer(minLength: 0)
            if post.kind == .video, post.hasSound {
                Button { sound.isOn.toggle() } label: {
                    Image(systemName: sound.isOn ? "speaker.wave.2.fill" : "speaker.slash.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.words).contentTransition(.symbolEffect(.replace))
                        .frame(width: 34, height: 34).background(.black.opacity(0.6), in: Circle()).padding(7).contentShape(Rectangle())
                }
                .buttonStyle(.safe).padding(-7)
                .accessibilityLabel(sound.isOn ? "Sound off" : "Sound on").accessibilityIdentifier("sound.\(post.id)")
            }
        }
        .padding(10)
    }

    private struct Left: View {
        @ObservedObject var slot: Reel.Slot
        let post: Post
        var body: some View { Text(clock(slot.left ?? post.duration ?? 0)) }
    }
}
