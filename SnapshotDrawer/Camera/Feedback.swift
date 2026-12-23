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
    private static var currentBody = CameraCatalog.camera(id: "pink-compact")

    // The system's own sounds, as used by the built-in Camera app.
    private static let systemBeginRecording: SystemSoundID = 1117
    private static let systemEndRecording: SystemSoundID = 1118

    static func pickUp(_ body: CameraSpec) {
        currentBody = body
        Clips.shared.prepare(for: body)
    }

    static func shutter() { shutter(for: currentBody) }

    static func shutter(for body: CameraSpec) {
        if let look = body.look as? WorkshopLook { workshopShutter(look.recipe); return }
        let sound = body.shutterSound
        Clips.shared.play(sound.clip, volume: sound.volume)
        switch body.body {
        case .pack(.blockbuster), .pack(.grindhouse): tap(.heavy)
        case .pack(.sitter), .pack(.storybook), .pack(.attic), .pack(.ember): tap(.rigid)
        case .pack(.dreamscape), .pack(.peel), .pack(.midnight): tap(.soft)
        case .pack(.spark): tap(.light)
        default: tap(.medium)
        }
    }

    static func workshopShutter(_ recipe: WorkshopRecipe) {
        let sound = recipe.shutterSound
        Clips.shared.play(sound.clip, volume: sound.volume)
        switch recipe.body {
        case "Instant": tap(.soft)
        case "Toy", "Compact": tap(.light)
        case "Rangefinder", "Studio": tap(.rigid)
        case "Cinema": tap(.heavy)
        default: tap(.medium)
        }
    }

    static func workshopZoom(_ recipe: WorkshopRecipe) {
        let motor: Clips.Clip = switch recipe.body {
        case "VHS": .zoomMotorTape
        case "Dive": .zoomMotorHigh
        default: .zoomMotor
        }
        Clips.shared.run(motor, volume: 0.16, for: 0.20)
    }

    static func detent(on camera: PackCamera) {
        switch camera {
        case .storybook, .grindhouse:
            Clips.shared.play(.windClick, volume: 0.26)
            tap(.rigid)
        case .dreamscape:
            Clips.shared.play(.buttonClick, volume: 0.18)
            tap(.soft)
        default: button()
        }
    }
    static func recordStart() { AudioServicesPlaySystemSound(systemBeginRecording); tap(.heavy) }
    static func recordStop() { AudioServicesPlaySystemSound(systemEndRecording); tap(.medium) }
    /// One click of the film wheel.
    static func windClick() { Clips.shared.play(.windClick, volume: 0.5); tap(.rigid) }
    /// A slow picture has finished gathering: felt only.
    static func released() { tap(.rigid) }

    /// A button on the body: the small click of a real compact's button, quietly, and a tap.
    static func button() { Clips.shared.play(.buttonClick, volume: 0.3); tap(.light) }
    /// The lens motor of a camera that has one, when it zooms.
    static func zoom() {
        // One recording of a real lens motor, run at each camera's own speed: the old silver one slower and
        // lower, the tough one quick and tight, the camcorder's long servo lowest and quietest.
        if let look = currentBody.look as? WorkshopLook { workshopZoom(look.recipe); return }
        guard let motor = currentBody.zoomSound else { return }
        // The motor runs while the lens moves and winds down when it stops. Another press while it is
        // still running keeps it running: it never starts again from the top.
        Clips.shared.run(motor.clip, volume: motor.volume, for: 0.34)
    }
    /// The lens has reached the end of its travel: felt only.
    static func zoomStop() { tap(.soft) }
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

/// Swift initializes this once. A microphone configuration takes precedence over feedback playback.
enum FeedbackAudioSession {
    static let configureAmbient: Void = {
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }()
}

/// The serial queue owns all players and preserves the order of wind clicks and shutter sounds.
final class Clips: @unchecked Sendable {
    enum Clip: String, CaseIterable {
        case plasticShutter = "shutter-plastic", windClick = "wind-click", instantEject = "instant-eject"
        case marquee = "pack-marquee", storybook = "pack-storybook", nocturne = "pack-nocturne"
        case reverie = "pack-reverie", ripcord = "pack-ripcord", sitter = "pack-sitter"
        case spark = "pack-spark", attic = "pack-attic", peel = "pack-peel", ember = "pack-ember"
        case digitalShutter = "shutter-digital", phoneShutter = "shutter-phone"
        case camcorderShutter = "shutter-camcorder", zoomMotor = "zoom-motor", zoomMotorLow = "zoom-motor-low", zoomMotorHigh = "zoom-motor-high", zoomMotorTape = "zoom-motor-tape", motorShutter = "shutter-motor"
        case buttonClick = "button-click", lensOpen = "lens-open", timerBeep = "timer-beep"
        case drawerOpen = "drawer-open", printPick = "print-pick", penWrite = "pen-write"
        case thermalPrint = "thermal-print", stickerPress = "sticker-press", printDeal = "print-deal", traySlosh = "tray-slosh"
    }

    static let shared = Clips()
    private let queue = DispatchQueue(label: "app.snapshotdrawer.feedback", qos: .userInitiated)
    private let bank = ClipPlayers()
    private var motorRequests: [Clip: Int] = [:]

    private init() {
        queue.async { _ = FeedbackAudioSession.configureAmbient }
    }

    func prepare(for body: CameraSpec) {
        queue.async { self.bank.prepare(for: body) }
    }

    func play(_ clip: Clip, volume: Float) {
        queue.async {
            guard let player = self.bank.playerToPlay(clip) else { return }
            player.volume = volume
            player.currentTime = 0
            player.play()
        }
    }

    /// Each press extends this motor's run, including a press during its fade.
    func run(_ clip: Clip, volume: Float, for seconds: TimeInterval) {
        queue.async {
            guard let player = self.bank.prepare(clip).first else { return }
            if player.isPlaying {
                player.setVolume(volume, fadeDuration: 0.03)
                if player.duration - player.currentTime < seconds + 0.2 { player.currentTime = player.duration * 0.3 }
            } else {
                player.volume = volume
                player.currentTime = 0
                player.play()
            }
            self.motorRequests[clip, default: 0] += 1
            let request = self.motorRequests[clip]
            self.queue.asyncAfter(deadline: .now() + seconds) {
                guard self.motorRequests[clip] == request else { return }
                self.bank.players[clip]?.first?.setVolume(0, fadeDuration: 0.12)
                self.queue.asyncAfter(deadline: .now() + 0.15) {
                    guard self.motorRequests[clip] == request else { return }
                    self.bank.players[clip]?.first?.stop()
                }
            }
        }
    }
}

/// Recorded sounds have one player until two copies need to overlap.
final class ClipPlayers {
    private(set) var players: [Clips.Clip: [AVAudioPlayer]] = [:]

    func prepare(for body: CameraSpec) {
        prepare(body.shutterSound.clip)
        if body.windsOn { prepare(.windClick, count: 2) }
    }

    @discardableResult func prepare(_ clip: Clips.Clip, count: Int = 1) -> [AVAudioPlayer] {
        var available = players[clip] ?? []
        guard available.count < count,
              let url = Bundle.main.url(forResource: clip.rawValue, withExtension: "wav") else { return available }
        while available.count < count {
            guard let player = try? AVAudioPlayer(contentsOf: url) else { break }
            player.prepareToPlay()
            available.append(player)
        }
        players[clip] = available
        return available
    }

    func playerToPlay(_ clip: Clips.Clip) -> AVAudioPlayer? {
        let available = prepare(clip)
        if let idle = available.first(where: { !$0.isPlaying }) { return idle }
        if available.count == 1 { return prepare(clip, count: 2).last }
        return available.first
    }
}
