// Run from the repository root with swift scripts/make-pack-shutters.swift.
// These are short cuts of the CC0 recordings credited in docs/CREDITS.md.
// Only the ten pack-*.wav files are generated. Playback uses the existing bank.
import AVFoundation
import Foundation

let sounds = URL(fileURLWithPath: "SnapshotDrawer/Sounds", isDirectory: true)
let rate = 44_100
func frame(_ ms: Int) -> Int { ms * rate / 1000 }

func read(_ name: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: sounds.appendingPathComponent(name + ".wav"))
    let format = file.processingFormat
    precondition(format.sampleRate == Double(rate) && format.channelCount == 1)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

func write(_ samples: [Float], to url: URL) throws {
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
    buffer.frameLength = buffer.frameCapacity
    buffer.floatChannelData![0].update(from: samples, count: samples.count)
    try file.write(from: buffer)
}

struct Cut {
    let samples: [Float]
    let start: Int
    let range: Range<Int>
    let speed: Double
    let volume: Float
    let damping: Float

    // Times in milliseconds. Damping softens the metal click inside a heavy housing.
    init(_ source: [Float], _ part: Range<Int>, at: Int, speed: Double, volume: Float, damping: Float = 0) {
        samples = source
        start = frame(at)
        range = frame(part.lowerBound)..<min(frame(part.upperBound), source.count - 1)
        self.speed = speed
        self.volume = volume
        self.damping = damping
    }

    func add(to mix: inout [Float]) {
        let length = Int(Double(range.count) / speed)
        if start + length > mix.count {
            mix.append(contentsOf: repeatElement(0, count: start + length - mix.count))
        }
        var filtered: Float = 0
        for i in 0..<length {
            let position = Double(i) * speed
            let j = range.lowerBound + Int(position)
            let fraction = Float(position - floor(position))
            let value = samples[j] + (samples[j + 1] - samples[j]) * fraction
            filtered += (value - filtered) * (1 - damping)
            let fade = min(1, Float(i) / Float(frame(1)), Float(length - 1 - i) / Float(frame(10)))
            mix[start + i] += filtered * volume * fade
        }
    }
}

func shutter(_ name: String, _ cuts: Cut...) throws {
    var mix = [Float]()
    for cut in cuts { cut.add(to: &mix) }
    let peak = mix.map(abs).max()!
    precondition(peak > 0.01)
    try write(mix.map { $0 * (0.61 / peak) }, to: sounds.appendingPathComponent("pack-" + name + ".wav"))
}

let motor = try read("shutter-motor"), plastic = try read("shutter-plastic")
let digital = try read("shutter-digital"), wheel = try read("wind-click")
let camcorder = try read("shutter-camcorder"), button = try read("button-click")
let eject = try read("instant-eject"), paper = try read("print-pick")
let lens = try read("lens-open"), zoom = try read("zoom-motor")

// A heavy latch, a short motor run and a positive stop.
try shutter("marquee",
    Cut(motor, 127..<210, at: 0, speed: 0.68, volume: 1, damping: 0.39),
    Cut(zoom, 185..<345, at: 40, speed: 0.75, volume: 0.22, damping: 0.52),
    Cut(motor, 588..<700, at: 222, speed: 0.84, volume: 0.51))
try shutter("storybook",
    Cut(plastic, 14..<110, at: 0, speed: 0.89, volume: 0.8),
    Cut(button, 72..<140, at: 66, speed: 0.82, volume: 0.62),
    Cut(wheel, 0..<116, at: 123, speed: 0.78, volume: 0.4))
try shutter("nocturne",
    Cut(camcorder, 0..<181, at: 0, speed: 0.78, volume: 1, damping: 0.65),
    Cut(lens, 104..<283, at: 55, speed: 0.93, volume: 0.12))
try shutter("reverie",
    Cut(button, 70..<144, at: 0, speed: 1.14, volume: 1, damping: 0.55),
    Cut(plastic, 14..<105, at: 34, speed: 1.34, volume: 0.27, damping: 0.68))
// Three teeth of the pull-down with a little less energy on each turn.
try shutter("ripcord",
    Cut(motor, 0..<80, at: 0, speed: 1.17, volume: 1),
    Cut(wheel, 0..<93, at: 11, speed: 1.19, volume: 0.83),
    Cut(wheel, 8..<107, at: 93, speed: 1.1, volume: 0.63),
    Cut(wheel, 0..<119, at: 174, speed: 0.96, volume: 0.43))
try shutter("sitter",
    Cut(eject, 34..<125, at: 0, speed: 0.79, volume: 0.84),
    Cut(motor, 585..<737, at: 118, speed: 0.8, volume: 1, damping: 0.3))
try shutter("spark",
    Cut(digital, 0..<188, at: 0, speed: 1.26, volume: 1),
    Cut(button, 74..<142, at: 106, speed: 1.13, volume: 0.38))
try shutter("attic",
    Cut(plastic, 11..<155, at: 0, speed: 0.71, volume: 1, damping: 0.27),
    Cut(wheel, 52..<117, at: 46, speed: 0.85, volume: 0.51))
// A manual pull on a peel-apart print, with no long powered ejection.
try shutter("peel",
    Cut(eject, 29..<189, at: 0, speed: 1.06, volume: 0.82),
    Cut(paper, 3..<290, at: 136, speed: 0.72, volume: 0.78),
    Cut(button, 76..<145, at: 389, speed: 0.9, volume: 0.46))
try shutter("ember",
    Cut(lens, 41..<124, at: 0, speed: 1.09, volume: 0.94),
    Cut(camcorder, 83..<226, at: 66, speed: 0.73, volume: 1))
