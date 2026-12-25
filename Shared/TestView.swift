import AVFoundation
import AVKit
import SwiftUI

/// The whole test, the same on both devices. Only the iPhone sends the file.
struct TestView: View {
    @StateObject private var tester = Tester()
    @ObservedObject private var sound = SoundTest.shared
    @ObservedObject private var report = Report.shared
    @ObservedObject private var link = Link.shared

    var body: some View {
        NavigationStack {
            List {
                Section("1. All clips") {
                    if tester.isRunning {
                        VideoPlayer(player: tester.player).aspectRatio(16 / 9, contentMode: .fit)
                        Text(tester.current)
                    } else {
                        Button("Run") { Task { await tester.runAll() } }
                    }
                }
                Section("2. Look and listen") {
                    ForEach(Clip.all) { clip in
                        NavigationLink(clip.title, value: clip)
                    }
                }
                Section("3. Sound with the app away") {
                    Button(sound.isRunning ? "Stop" : "Start") {
                        if sound.isRunning { sound.stop() } else { Task { await sound.start() } }
                    }
                    Text(sound.status).font(.footnote).foregroundStyle(.secondary)
                }
                #if os(iOS)
                Section("4. Send 50 MB to the Watch") {
                    Button("Send") { link.sendTestFile() }
                    if !link.transfer.isEmpty { Text(link.transfer).foregroundStyle(.secondary) }
                }
                #endif
                Section("Report") {
                    #if os(iOS)
                    ShareLink("Share", item: report.text)
                    #endif
                    ForEach(Array(report.lines.enumerated().reversed()), id: \.offset) { _, line in
                        Text(line).font(.footnote)
                    }
                    if !report.lines.isEmpty {
                        Button("Clear", role: .destructive) { report.clear() }
                    }
                }
            }
            .navigationTitle("Tawny")
            .navigationDestination(for: Clip.self) { EyeTest(clip: $0) }
        }
        .task {
            if UserDefaults.standard.bool(forKey: "TawnyAutorun") { await tester.runAll() }
        }
    }
}

/// One clip in a loop, with sound: only a person can say whether it is smooth.
struct EyeTest: View {
    let clip: Clip
    @State private var player = AVPlayer()
    @State private var answer: String?

    var body: some View {
        ScrollView {
            VStack {
                VideoPlayer(player: player).aspectRatio(16 / 9, contentMode: .fit)
                Text(answer ?? "How is it?").font(.footnote)
                ForEach(["Smooth, with sound", "Stutters", "No picture", "No sound"], id: \.self) { choice in
                    Button(choice) {
                        answer = "Noted: \(choice)"
                        Report.shared.add("\(clip.id) by eye: \(choice)")
                    }
                }
            }
        }
        .navigationTitle(clip.title)
        .task {
            guard let url = clip.url else { return }
            SoundTest.shared.stop()
            _ = await SoundTest.openSession()
            guard !Task.isCancelled else { return }
            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            player.play()
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                await player.seek(to: .zero)
                player.play()
            }
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }
}
