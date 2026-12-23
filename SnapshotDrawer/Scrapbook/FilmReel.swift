import AVFoundation
import Combine
import SwiftUI

/// Where a finger pulling the film has got to.
enum FilmTimeline {
    /// The playhead keeps under the finger, and stops at each end of the clip.
    static func time(from start: Double, pulled: CGFloat, width: CGFloat, length: Double) -> Double {
        guard length.isFinite, length > 0, width > 0 else { return 0 }
        return min(length, max(0, start + Double(pulled / width) * length))
    }

    /// One spoken step: a second, or a twentieth of a long clip.
    static func step(length: Double) -> Double { max(1, length / 20) }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds)
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// Whether clips are heard when the phone is on silent. One that starts by itself keeps to the switch, like
/// every click in the app. One somebody has asked for is heard.
enum FilmSound {
    private static let queue = DispatchQueue(label: "app.snapshotdrawer.film-sound", qos: .userInitiated)

    static func aloud(_ on: Bool) {
        queue.async {
            _ = FeedbackAudioSession.configureAmbient
            let session = AVAudioSession.sharedInstance()
            guard let next = change(from: session.category, aloud: on) else { return }
            // Music already playing goes on underneath, as it does for a clip that starts by itself.
            try? session.setCategory(next, mode: .default, options: next == .playback ? [.mixWithOthers] : [])
        }
    }

    /// Nil leaves things alone. The microphone sets the sound up its own way for filming, and that is never undone here.
    static func change(from now: AVAudioSession.Category, aloud: Bool) -> AVAudioSession.Category? {
        if aloud { return now == .ambient || now == .soloAmbient ? .playback : nil }
        return now == .playback ? .ambient : nil
    }
}

/// A clip on its way through the gate. Pulling the film shows each frame it stops at. While one is being found
/// the finger moves on, so only the newest place asked for is ever looked up.
@MainActor @Observable final class FilmReel {
    let player: AVPlayer
    private(set) var length: Double
    /// Known once the clip has been measured.
    private(set) var hasSound = false
    @ObservationIgnored private let url: URL
    /// Where the finger has pulled to. Nil while nobody is pulling.
    private(set) var pulledTo: Double?
    @ObservationIgnored private var from = 0.0
    /// The place being looked up.
    private(set) var seeking: Double?
    @ObservationIgnored private var wanted: Double?

    init(url: URL, length: Double) {
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        self.player = player
        self.url = url
        self.length = max(0, length)
    }

    var now: Double {
        if let place = pulledTo ?? seeking { return place }
        let time = player.currentTime().seconds
        return time.isFinite ? time : 0
    }

    /// The file knows its own length better than the record made when it was filmed.
    func measure() async {
        if let asset = player.currentItem?.asset, let time = try? await asset.load(.duration),
           time.seconds.isFinite, time.seconds > 0 { length = time.seconds }
        hasSound = await Self.findSound(in: url)
    }

    private nonisolated static func findSound(in url: URL) async -> Bool {
        guard let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio) else { return false }
        return !tracks.isEmpty
    }

    func take() {
        player.pause()
        from = now
        pulledTo = from
    }

    func pull(_ distance: CGFloat, across width: CGFloat) {
        guard let before = pulledTo, length > 0 else { return }
        let time = FilmTimeline.time(from: from, pulled: distance, width: width, length: length)
        guard time != before else { return }
        // Each second is felt as it goes by.
        if Int(time) != Int(before) { UISelectionFeedbackGenerator().selectionChanged() }
        pulledTo = time
        show(time)
    }

    func letGo() { pulledTo = nil }

    func jump(to time: Double) {
        // Until the clip has been measured only its start is known, and going anywhere else would end up there.
        guard length > 0 || time <= 0 else { return }
        show(min(length, max(0, time)))
    }

    private func show(_ time: Double) {
        let idle = seeking == nil
        // Not quite the last frame: from there it can still play out and begin again.
        let time = min(time, max(0, length - 0.05))
        wanted = time
        seeking = time
        guard idle else { return }
        Task {
            while let next = wanted {
                wanted = nil
                _ = await player.seek(to: CMTime(seconds: next, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            seeking = nil
        }
    }
}

/// The clip in the frame, and along its lower edge the film to pull it by.
struct FilmGate: View {
    let url: URL
    let length: Double
    let playing: Bool
    /// Asked for by somebody, by pressing play or the loudspeaker.
    @Binding var aloud: Bool
    let ended: () -> Void
    let failed: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var reel: FilmReel?

    var body: some View {
        ZStack(alignment: .bottom) {
            if let reel, let item = reel.player.currentItem {
                let running = playing && scenePhase == .active && reel.pulledTo == nil
                FilmSurface(player: reel.player)
                    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                        .receive(on: DispatchQueue.main)) { _ in
                        // Pulled to the very end is not played to the end.
                        guard reel.pulledTo == nil else { return }
                        reel.player.pause()
                        reel.jump(to: 0)
                        ended()
                    }
                    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                        .receive(on: DispatchQueue.main)) { _ in failed() }
                    .onReceive(item.publisher(for: \.status).filter { $0 == .failed }.receive(on: DispatchQueue.main)) { _ in failed() }
                    .onChange(of: running, initial: true) { _, running in
                        if running { reel.player.play() } else { reel.player.pause() }
                    }
                    .onChange(of: running && aloud, initial: true) { _, heard in FilmSound.aloud(heard) }
                    .onDisappear {
                        reel.player.pause()
                        FilmSound.aloud(false)
                    }
                FilmEdge(reel: reel, running: running)
                if running, reel.hasSound, !aloud { loudspeaker }
            }
        }
        .task(id: url) {
            let made = FilmReel(url: url, length: length)
            reel = made
            await made.measure()
        }
    }

    /// A clip that started by itself says nothing on a silenced phone, and would seem to have been filmed without sound.
    private var loudspeaker: some View {
        Button { aloud = true } label: {
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(.black.opacity(0.45), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play with sound")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// The sprocketed edge of the film. Pull it along to find a moment.
private struct FilmEdge: View {
    let reel: FilmReel
    let running: Bool
    /// Clears itself when the phone takes the touch away, which ends a gesture without a word.
    @GestureState private var held = false

    var body: some View {
        GeometryReader { box in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
                edge(width: box.size.width, now: reel.now)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            // Taken before the print's own drag, which would deal the next one.
            .highPriorityGesture(DragGesture(minimumDistance: 4)
                .updating($held) { _, held, _ in held = true }
                .onChanged { value in
                    if reel.pulledTo == nil { reel.take() }
                    reel.pull(value.translation.width, across: box.size.width)
                }
                .onEnded { _ in reel.letGo() })
            .onChange(of: held) { _, held in if !held { reel.letGo() } }
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Place in the video")
        .accessibilityValue("\(FilmTimeline.clock(reel.now)) of \(FilmTimeline.clock(reel.length))")
        .accessibilityHint("Swipe up or down to move along the film.")
        .accessibilityAdjustableAction { direction in
            let step = FilmTimeline.step(length: reel.length)
            switch direction {
            case .increment: reel.jump(to: reel.now + step)
            case .decrement: reel.jump(to: reel.now - step)
            @unknown default: break
            }
        }
    }

    private func edge(width: CGFloat, now: Double) -> some View {
        let done = reel.length > 0 ? min(1, max(0, now / reel.length)) : 0
        let pulling = reel.pulledTo != nil
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(pulling ? 0.8 : 0.45)
            // The holes go by as the film does.
            Canvas { context, size in
                let pitch: CGFloat = 14
                var x = -pitch + (width * done).truncatingRemainder(dividingBy: pitch)
                while x < size.width {
                    context.fill(Path(roundedRect: CGRect(x: x, y: 7, width: 7, height: 5), cornerRadius: 1), with: .color(.white.opacity(0.32)))
                    x += pitch
                }
            }
            Rectangle().fill(Color(red: 0.91, green: 0.78, blue: 0.29)).frame(width: width * done, height: 3)
            Circle().fill(Color(red: 0.91, green: 0.78, blue: 0.29))
                .frame(width: pulling ? 16 : 11, height: pulling ? 16 : 11)
                .position(x: min(width - 6, max(6, width * done)), y: 1.5)
            if pulling {
                Text(FilmTimeline.clock(now)).font(.custom("AvenirNext-Bold", size: 14)).monospacedDigit().foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 2).background(.black.opacity(0.8), in: Capsule())
                    .position(x: min(width - 28, max(28, width * done)), y: -22)
            }
        }
        .frame(width: width, height: 18)
        .allowsHitTesting(false)
    }
}

/// The moving picture alone, filling its frame.
private struct FilmSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        (view.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
