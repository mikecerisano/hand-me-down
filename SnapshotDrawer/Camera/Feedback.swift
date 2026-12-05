import AudioToolbox
import AVFoundation
import UIKit

/// What the cameras let you hear and feel.
/// Every sound is cut from a real recording of the real thing (see docs/CREDITS.md) and kept quiet: a compact
/// camera's shutter, buttons and lens, a disposable's shutter and wheel, an instant camera's motor, a drawer,
/// paper, a pen. Where no recording of that kind of camera could be had (the phone, the camcorder), one is
/// reshaped from the real ones. Nothing is synthesised from nothing: two attempts at that were harsh in the ear.
@MainActor enum Feedback {
    /// The camera in hand, which decides the shutter sound.
    static var camera = "pink-compact"

    // The system's own sounds, as used by the built-in Camera app.
    private static let systemShutter: SystemSoundID = 1108
    private static let systemBeginRecording: SystemSoundID = 1117
    private static let systemEndRecording: SystemSoundID = 1118

    static func shutter() {
        switch camera {
        case "disposable", "toy", "bw-rangefinder": Clips.shared.play(.plasticShutter, volume: 0.6)
        // A pocket film camera fires and then winds itself on with a whirr.
        case "superzoom": Clips.shared.play(.motorShutter, volume: 0.7)
        case "instant": Clips.shared.play(.instantEject, volume: 0.55)
        // A small leaf shutter: light and short.
        case "pink-compact", "silver-brick", "tough": Clips.shared.play(.digitalShutter, volume: 0.6)
        // A phone played a little recording of a shutter through a tiny speaker.
        case "flip-phone": Clips.shared.play(.phoneShutter, volume: 0.6)
        // A camcorder in photo mode: a low beep, then a soft click.
        case "camcorder": Clips.shared.play(.camcorderShutter, volume: 0.6)
        default: AudioServicesPlaySystemSound(systemShutter)
        }
        tap(.medium)
    }
    static func recordStart() { AudioServicesPlaySystemSound(systemBeginRecording); tap(.heavy) }
    static func recordStop() { AudioServicesPlaySystemSound(systemEndRecording); tap(.medium) }
    /// One click of the film wheel.
    static func windClick() { Clips.shared.play(.windClick, volume: 0.5); tap(.rigid) }
    /// A slow picture has finished gathering: felt only.
    static func released() { tap(.rigid) }
    /// The shutter pressed while it is locked: a dull knock, felt only.
    static func locked() { tap(.heavy) }

    /// A button on the body: the small click of a real compact's button, quietly, and a tap.
    static func button() { Clips.shared.play(.buttonClick, volume: 0.3); tap(.light) }
    /// Gets the clips ready before they are first wanted, so the first shutter press does not wait for them.
    static func startup() { _ = Clips.shared }
    /// The lens motor of a camera that has one, when it zooms.
    static func zoom() {
        // One recording of a real lens motor, run at each camera's own speed: the old silver one slower and
        // lower, the tough one quick and tight, the camcorder's long servo lowest and quietest.
        let motor: (Clips.Clip, Float)
        switch camera {
        case "pink-compact": motor = (.zoomMotor, 0.28)
        case "silver-brick": motor = (.zoomMotorLow, 0.28)
        case "tough": motor = (.zoomMotorHigh, 0.26)
        case "camcorder": motor = (.zoomMotorTape, 0.18)
        default: return
        }
        // The motor runs while the lens moves and winds down when it stops. Another press while it is
        // still running keeps it running: it never starts again from the top.
        Clips.shared.run(motor.0, volume: motor.1, for: 0.34)
    }
    /// The self-timer counting down.
    static func beep() { Clips.shared.play(.timerBeep, volume: 0.45); tap(.rigid) }
    /// Another camera picked up: felt in the hand, not heard. The lens motor on every swap grew tiresome.
    static func swap() { tap(.soft) }
    /// A print picked up, put down or turned over: paper against the desk.
    static func print() { Clips.shared.play(.printPick, volume: 0.4); tap(.light) }
    /// The drawer pulled open.
    static func drawer() { Clips.shared.play(.drawerOpen, volume: 0.16) }
    /// Words written on a print.
    static func write() { Clips.shared.play(.penWrite, volume: 0.4) }
    /// A single new print being fed out of the slot above the desk: the real instant-camera motor, very quietly.
    static func feedOut() { Clips.shared.play(.instantEject, volume: 0.3); tap(.soft) }
    /// A strip coming out of a little thermal printer, and being torn off.
    static func thermal() { Clips.shared.play(.thermalPrint, volume: 0.35) }
    /// A sticker pressed down.
    static func sticker() { Clips.shared.play(.stickerPress, volume: 0.35); tap(.medium) }
    /// A print flicked out of the lab's envelope onto the desk.
    static func deal() { Clips.shared.play(.printDeal, volume: 0.4); tap(.light) }
    /// A print rocked in the developer tray.
    static func tray() { Clips.shared.play(.traySlosh, volume: 0.3); tap(.soft) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }

    private static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// Short recorded clips, loaded once.
@MainActor final class Clips {
    enum Clip: String, CaseIterable {
        case plasticShutter = "shutter-plastic", windClick = "wind-click", instantEject = "instant-eject"
        case digitalShutter = "shutter-digital", phoneShutter = "shutter-phone"
        case camcorderShutter = "shutter-camcorder", zoomMotor = "zoom-motor", zoomMotorLow = "zoom-motor-low", zoomMotorHigh = "zoom-motor-high", zoomMotorTape = "zoom-motor-tape", motorShutter = "shutter-motor"
        case buttonClick = "button-click", lensOpen = "lens-open", timerBeep = "timer-beep"
        case drawerOpen = "drawer-open", printPick = "print-pick", penWrite = "pen-write"
        case thermalPrint = "thermal-print", stickerPress = "sticker-press", printDeal = "print-deal", traySlosh = "tray-slosh"
    }

    static let shared = Clips()
    private var players: [Clip: [AVAudioPlayer]] = [:]

    private init() {
        // Ambient: obeys the silent switch and plays alongside other audio.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        for clip in Clip.allCases {
            guard let url = Bundle.main.url(forResource: clip.rawValue, withExtension: "wav") else { continue }
            // Two players each, so a fast run of wheel clicks can overlap instead of cutting each other off.
            players[clip] = (0..<2).compactMap { _ in
                let player = try? AVAudioPlayer(contentsOf: url)
                player?.prepareToPlay()
                return player
            }
        }
    }

    /// Whether every clip was found in the app. Used by a test, so a missing file cannot go unnoticed.
    var allLoaded: Bool { Clip.allCases.allSatisfy { players[$0]?.count == 2 } }

    private var winding: Task<Void, Never>?

    /// Runs a motor's recording for a moment and fades it away. Asked again while it is still going, it
    /// carries on from where it is, and only goes back to the middle of the recording if it is about to run out.
    func run(_ clip: Clip, volume: Float, for seconds: TimeInterval) {
        guard let player = players[clip]?.first else { return }
        winding?.cancel()
        if player.isPlaying {
            player.setVolume(volume, fadeDuration: 0.03)
            if player.duration - player.currentTime < seconds + 0.2 { player.currentTime = player.duration * 0.3 }
        } else {
            player.volume = volume
            player.currentTime = 0
            player.play()
        }
        winding = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            player.setVolume(0, fadeDuration: 0.12)
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            player.stop()
        }
    }

    func play(_ clip: Clip, volume: Float) {
        guard let pair = players[clip], let player = pair.first(where: { !$0.isPlaying }) ?? pair.first else { return }
        player.volume = volume
        player.currentTime = 0
        player.play()
    }
}
