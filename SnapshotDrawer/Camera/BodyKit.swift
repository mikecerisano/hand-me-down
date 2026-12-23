import CoreImage
import SwiftUI

/// What a camera body needs to lay itself out on the cover screen.
struct BodyContext {
    /// A hundredth of the body's height. Every size is a multiple of this, so bodies scale together.
    let unit: CGFloat
    let size: CGSize
    /// A circle centred on the phone's real camera hole and a little larger. Each body builds
    /// something around it (an eyepiece, a speaker, an eye) so the hole belongs to the camera.
    let hole: CGRect

    var u: CGFloat { unit }
}

/// Measures the screen and the camera hole, then hands them to a body to build.
struct BodyStage<Content: View>: View {
    @ViewBuilder var content: (BodyContext) -> Content
    /// Where the phone's camera hole is on the screen, measured by the camera screen itself. A body waiting
    /// off screen cannot measure it: from there the hole appears to be somewhere else, and the body would be
    /// built with its corner feature in the wrong place, only to jump when it slid into view.
    @Environment(\.screenCutout) private var screenCutout

    var body: some View {
        GeometryReader { geometry in
            let unit = geometry.size.height / 100
            let cutout = Self.cutout(reported: screenCutout ?? geometry.cameraHole)
            ZStack(alignment: .topLeading) {
                content(BodyContext(unit: unit, size: geometry.size,
                                    hole: Eyepiece.glassFrame(cutout: cutout, unit: unit)))
            }
        }
        .ignoresSafeArea()
    }

    private static func cutout(reported: CGRect?) -> CGRect? {
        #if DEBUG
        // `-cutout "x,y,w,h"` (points) stands in for the real phone's hole, which is a different shape from the simulator's.
        if let v = UserDefaults.standard.string(forKey: "cutout")?.split(separator: ",").compactMap({ Double($0) }), v.count == 4 {
            return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
        }
        #endif
        return reported
    }
}

extension GeometryProxy {
    /// Where the phone's camera hole cuts into this view, on a system that can say (iOS 27.1, which the Duo runs).
    var cameraHole: CGRect? {
        if #available(iOS 27.1, *) { return reservedRegions(kind: .occlusion).first?.frame }
        return nil
    }
}

/// How a camera's screen dresses its readouts.
struct ScreenStyle {
    var logo: String
    var tagline: String
    /// Shown top left in place of a megapixel badge.
    var badge: String
    var counterPrefix = "101-"
    var ink: Color = .white
    var corner: CGFloat = 0.8
    /// Extra text some cameras keep on screen, such as a camcorder's tape counter.
    var extra: String?
    /// The typeface of this maker's on-screen display, or nil for the plain fixed-width one.
    var font: String?
    /// How this maker drew its on-screen symbols. No two makers, and no two years, drew a battery alike.
    var symbols = ScreenSymbols.Family.rounded
}

/// The little status symbols on a camera's screen, drawn the way that kind of camera drew them in its day.
struct ScreenSymbols: View {
    enum Family {
        /// Late-2000s compact: smooth rounded battery with three bars; a bolt in a "no" circle.
        case rounded
        /// Early-2000s compact: coarse square pixels, a boxy battery filled solid; the bolt struck through.
        case blocky
        /// Camera phone: battery standing beside signal bars, all in fat pixels. Flash shows only when on.
        case phone
        /// Camcorder: an outlined battery with the minutes left written after it; the lamp named in words.
        case tape
        /// Toy: a fat cartoon battery, and a star for the flash.
        case chunky
        /// Tough camera: a stencil battery with four slanted bars; "OFF" spelled out beside the bolt.
        case rugged
        /// Enthusiast camera: thin single-line drawing, small and exact.
        case fine
    }
    enum Kind { case battery, flashOn, flashOff, front, review }

    var kind: Kind
    var family: Family
    /// The height of a line of the screen's text.
    var height: CGFloat
    var ink: Color

    var body: some View {
        Canvas { context, size in
            draw(&context, size)
        }
        .frame(width: width, height: height)
    }

    private var width: CGFloat {
        switch (kind, family) {
        case (.battery, .phone): height * 2.9
        case (.battery, _): height * 1.9
        case (.flashOn, .rugged): height * 1.95
        case (.flashOff, .rugged), (.flashOff, .tape), (.flashOn, .tape): height * 3.2
        case (.flashOff, .phone): 0.01
        default: height * 1.1
        }
    }

    /// The size of one "pixel" for the families drawn on a coarse grid.
    private var cell: CGFloat { height / 8 }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize) {
        let h = size.height, shade = GraphicsContext.Shading.color(ink)
        func text(_ string: String, at x: CGFloat, scale: CGFloat = 0.78) {
            c.draw(Text(string).font(.system(size: h * scale, weight: .heavy, design: .monospaced)).foregroundStyle(ink),
                   at: CGPoint(x: x, y: h / 2), anchor: .leading)
        }
        func grid(_ rows: [String], at origin: CGPoint = .zero) {
            // A picture typed as rows of characters: every "#" is one square pixel.
            for (y, row) in rows.enumerated() { for (x, mark) in row.enumerated() where mark == "#" {
                c.fill(Path(CGRect(x: origin.x + CGFloat(x) * cell, y: origin.y + CGFloat(y) * cell, width: cell + 0.3, height: cell + 0.3)), with: shade)
            } }
        }
        func bolt(in rect: CGRect) -> Path {
            Path { p in
                func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
                p.move(to: pt(0.62, 0.0)); p.addLine(to: pt(0.16, 0.56)); p.addLine(to: pt(0.46, 0.56))
                p.addLine(to: pt(0.36, 1.0)); p.addLine(to: pt(0.84, 0.42)); p.addLine(to: pt(0.54, 0.42)); p.closeSubpath()
            }
        }
        let line = max(1, h * 0.11)
        switch (kind, family) {
        // MARK: Batteries
        case (.battery, .rounded):
            let shell = CGRect(x: line / 2, y: h * 0.2, width: h * 1.6, height: h * 0.6)
            c.stroke(Path(roundedRect: shell, cornerRadius: h * 0.16), with: shade, lineWidth: line)
            c.fill(Path(roundedRect: CGRect(x: shell.maxX + line * 0.4, y: h * 0.38, width: h * 0.1, height: h * 0.24), cornerRadius: h * 0.04), with: shade)
            for bar in 0..<3 {
                c.fill(Path(roundedRect: CGRect(x: shell.minX + h * 0.14 + CGFloat(bar) * h * 0.46, y: shell.minY + h * 0.13, width: h * 0.36, height: shell.height - h * 0.26),
                            cornerRadius: h * 0.05), with: shade)
            }
        case (.battery, .blocky):
            grid(["",
                  "#############",
                  "#...........##",
                  "#.########..##",
                  "#.########..##",
                  "#...........##",
                  "#############"])
        case (.battery, .phone):
            // Signal first, as on every phone: five bars climbing.
            for bar in 0..<5 {
                let tall = CGFloat(bar + 2) * cell
                c.fill(Path(CGRect(x: CGFloat(bar) * cell * 1.5, y: h - cell - tall, width: cell, height: tall)), with: shade)
            }
            grid([".###########.",
                  "##.........##",
                  "#..##.##.##.#",
                  "#..##.##.##.#",
                  "##.........##",
                  ".###########."], at: CGPoint(x: h * 1.15, y: cell))
        case (.battery, .tape):
            let shell = CGRect(x: line / 2, y: h * 0.24, width: h * 1.25, height: h * 0.52)
            c.stroke(Path(shell), with: shade, lineWidth: line * 0.8)
            c.fill(Path(CGRect(x: shell.maxX, y: h * 0.38, width: h * 0.1, height: h * 0.24)), with: shade)
            c.fill(Path(CGRect(x: shell.minX + line, y: shell.minY + line, width: shell.width * 0.6, height: shell.height - line * 2)), with: shade)

        case (.battery, .chunky):
            let shell = CGRect(x: line, y: h * 0.1, width: h * 1.5, height: h * 0.8)
            c.fill(Path(roundedRect: shell, cornerRadius: h * 0.22), with: shade)
            c.fill(Path(roundedRect: CGRect(x: shell.maxX - 1, y: h * 0.32, width: h * 0.2, height: h * 0.36), cornerRadius: h * 0.08), with: shade)
            // A smile cut into it, because it is that kind of camera.
            c.blendMode = .destinationOut
            c.fill(Path(ellipseIn: CGRect(x: shell.minX + h * 0.3, y: h * 0.3, width: h * 0.16, height: h * 0.2)), with: .color(.black))
            c.fill(Path(ellipseIn: CGRect(x: shell.minX + h * 0.9, y: h * 0.3, width: h * 0.16, height: h * 0.2)), with: .color(.black))
            c.stroke(Path { p in
                p.move(to: CGPoint(x: shell.minX + h * 0.42, y: h * 0.6))
                p.addQuadCurve(to: CGPoint(x: shell.minX + h * 0.96, y: h * 0.6), control: CGPoint(x: shell.midX - h * 0.06, y: h * 0.84))
            }, with: .color(.black), style: StrokeStyle(lineWidth: line, lineCap: .round))
            c.blendMode = .normal
        case (.battery, .rugged):
            let shell = CGRect(x: line / 2, y: h * 0.16, width: h * 1.6, height: h * 0.68)
            c.stroke(Path(shell), with: shade, lineWidth: line * 1.2)
            c.fill(Path(CGRect(x: shell.maxX + line * 0.4, y: h * 0.34, width: h * 0.12, height: h * 0.32)), with: shade)
            for bar in 0..<4 {
                let x = shell.minX + h * 0.2 + CGFloat(bar) * h * 0.34
                c.fill(Path { p in
                    p.move(to: CGPoint(x: x + h * 0.1, y: shell.minY + line * 1.4)); p.addLine(to: CGPoint(x: x + h * 0.3, y: shell.minY + line * 1.4))
                    p.addLine(to: CGPoint(x: x + h * 0.2, y: shell.maxY - line * 1.4)); p.addLine(to: CGPoint(x: x, y: shell.maxY - line * 1.4)); p.closeSubpath()
                }, with: shade)
            }
        case (.battery, .fine):
            let shell = CGRect(x: 0.5, y: h * 0.26, width: h * 1.55, height: h * 0.48)
            c.stroke(Path(shell), with: shade, lineWidth: max(0.8, h * 0.06))
            c.fill(Path(CGRect(x: shell.maxX + 0.5, y: h * 0.4, width: h * 0.08, height: h * 0.2)), with: shade)
            for bar in 0..<3 {
                c.fill(Path(CGRect(x: shell.minX + h * 0.1 + CGFloat(bar) * h * 0.47, y: shell.minY + h * 0.09, width: h * 0.4, height: shell.height - h * 0.18)), with: shade)
            }

        // MARK: Flash
        case (.flashOn, .tape):
            text("LIGHT", at: 0, scale: 0.7)
        case (.flashOff, .tape):
            c.opacity = 0.45
            text("LIGHT", at: 0, scale: 0.7)
        case (.flashOff, .phone):
            break
        case (.flashOn, .chunky), (.flashOff, .chunky):
            // A star burst.
            c.fill(Path { p in
                for point in 0..<16 {
                    let a = Double(point) / 16 * 2 * .pi - .pi / 2, r = (point.isMultiple(of: 2) ? 0.5 : 0.24) * h
                    let at = CGPoint(x: h * 0.55 + cos(a) * r, y: h * 0.5 + sin(a) * r)
                    point == 0 ? p.move(to: at) : p.addLine(to: at)
                }
                p.closeSubpath()
            }, with: shade)
            if kind == .flashOff {
                c.stroke(Path { p in p.move(to: CGPoint(x: h * 0.08, y: h * 0.08)); p.addLine(to: CGPoint(x: h * 1.0, y: h * 0.92)) },
                         with: .color(.black), lineWidth: line * 2.2)
                c.stroke(Path { p in p.move(to: CGPoint(x: h * 0.08, y: h * 0.08)); p.addLine(to: CGPoint(x: h * 1.0, y: h * 0.92)) },
                         with: shade, lineWidth: line)
            }
        case (.flashOn, .blocky), (.flashOff, .blocky), (.flashOn, .phone):
            grid(["....###",
                  "...###.",
                  "..###..",
                  ".######",
                  "...###.",
                  "..###..",
                  ".##....",
                  "#......"], at: CGPoint(x: cell, y: 0))
            if kind == .flashOff {
                for step in 0..<8 { c.fill(Path(CGRect(x: CGFloat(step) * cell + cell * 0.5, y: CGFloat(step) * cell, width: cell + 0.3, height: cell + 0.3)), with: shade) }
            }
        case (.flashOn, .rugged), (.flashOff, .rugged):
            c.fill(bolt(in: CGRect(x: 0, y: 0, width: h * 0.75, height: h)), with: shade)
            text(kind == .flashOn ? "ON" : "OFF", at: h * 0.85, scale: 0.72)
        case (.flashOn, .fine), (.flashOff, .fine):
            c.fill(bolt(in: CGRect(x: h * 0.2, y: h * 0.1, width: h * 0.6, height: h * 0.8)), with: shade)
            if kind == .flashOff {
                c.stroke(Path { p in p.move(to: CGPoint(x: h * 0.1, y: h * 0.88)); p.addLine(to: CGPoint(x: h * 0.95, y: h * 0.12)) },
                         with: shade, lineWidth: max(0.8, h * 0.07))
            }
        case (.flashOn, .rounded), (.flashOff, .rounded):
            c.fill(bolt(in: CGRect(x: h * 0.25, y: h * 0.14, width: h * 0.56, height: h * 0.72)), with: shade)
            if kind == .flashOff {
                // The "no" sign: a ring with a bar through it.
                c.stroke(Path(ellipseIn: CGRect(x: line / 2, y: line / 2, width: h - line + h * 0.06, height: h - line)), with: shade, lineWidth: line)
                c.stroke(Path { p in p.move(to: CGPoint(x: h * 0.2, y: h * 0.2)); p.addLine(to: CGPoint(x: h * 0.86, y: h * 0.8)) }, with: shade, lineWidth: line)
            }

        // MARK: Facing you, and looking back at the last picture
        case (.front, _):
            c.fill(Path(ellipseIn: CGRect(x: h * 0.36, y: h * 0.08, width: h * 0.38, height: h * 0.38)), with: shade)
            c.fill(Path { p in
                p.move(to: CGPoint(x: h * 0.12, y: h * 0.95))
                p.addQuadCurve(to: CGPoint(x: h * 0.98, y: h * 0.95), control: CGPoint(x: h * 0.55, y: h * 0.2))
                p.closeSubpath()
            }, with: shade)
        case (.review, _):
            c.fill(Path { p in
                p.move(to: CGPoint(x: h * 0.2, y: h * 0.12)); p.addLine(to: CGPoint(x: h * 0.95, y: h * 0.5)); p.addLine(to: CGPoint(x: h * 0.2, y: h * 0.88)); p.closeSubpath()
            }, with: shade)
        }
    }
}

/// The moon is advisory. Only the shutter path controls the hold/release signal.
struct LowLightCue: View {
    let holding: Bool
    let font: Font
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.38) {
            Image(systemName: "moon.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.yellow)
                .shadow(color: .orange.opacity(0.65), radius: size * 0.24)
            if holding {
                Text("HOLD STILL").font(font).tracking(size * 0.055)
                    .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .padding(.horizontal, size * (holding ? 0.65 : 0.34))
        .padding(.vertical, size * 0.32)
        .background(.black.opacity(0.78), in: Capsule())
        .overlay { Capsule().strokeBorder(.yellow.opacity(holding ? 0.85 : 0.35), lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(holding ? "Hold still" : "Low light")
        .allowsHitTesting(false)
    }

    // Read exposure off the frame-rendering path. Ignore a single excursion
    // across the threshold while autoexposure is settling.
    static func monitor(_ dim: Binding<Bool>, sample: () async -> Bool) async {
        var previous: Bool?
        while !Task.isCancelled {
            let reading = await sample()
            guard !Task.isCancelled else { return }
            if previous == reading, dim.wrappedValue != reading { dim.wrappedValue = reading }
            previous = reading
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
    }
}

/// The live picture with the camera's readouts over it, behind glass. Fills whatever frame it is given.
struct LiveScreen: View {
    let model: CameraModel
    var unit: CGFloat
    var style: ScreenStyle
    /// Viewfinder-only cameras show the picture with no readouts at all.
    var bare = false
    @State private var showLogo = true
    @State private var shown = false
    @State private var dim = false
    /// False for a neighbouring camera that is only sliding past during a swipe.
    @Environment(\.bodyIsActive) private var isActive
    /// False for a camera waiting off screen, whose screen need not be redrawn every frame.
    @Environment(\.bodyIsLive) private var isLive
    @Environment(\.bodyOnShow) private var onShow

    private var metering: Bool {
        isActive && isLive && !onShow && shown && model.status == .ready &&
            !(model.flashOn && model.camera.hasFlash)
    }

    var body: some View {
        GeometryReader { lcd in
            ZStack {
                Color.black
                if onShow {
                    // Not in use: the screen a camera shows as it wakes, so it never looks dead.
                    if !bare {
                        message {
                            Text(style.logo).font(.system(size: unit * 11, weight: .heavy, design: .serif)).tracking(unit * 1.5)
                                .minimumScaleFactor(0.4).lineLimit(1)
                            Text(style.tagline).font(font(3))
                        }
                    }
                } else if isLive, let review = model.movieReview {
                    FilmPlayback(url: review.url, playing: true, fillsFrame: false, turnsBack: review.turns,
                                 ended: { model.finishMovieReview(review) },
                                 failed: { model.finishMovieReview(review, failed: true) })
                        .id(review.id)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Playing last video")
                        .accessibilityHint("Press Play again to return to the camera.")
                } else {
                    LCDView(image: isLive ? model.lcdImage : nil).opacity(shown ? 1 : 0)
                    if isLive { overlay.opacity(shown || showLogo || model.status == .starting || model.status.showsCameraError ? 1 : 0) }
                }
                LCDGlass(cornerRadius: unit * style.corner)
                // The screen sits a little below its bezel, which shades its upper and left edges: without
                // that it reads as a picture pasted on the body, not a panel set into it.
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom).frame(height: unit * 3.4)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.4), .black.opacity(0.1), .clear], startPoint: .leading, endPoint: .trailing).frame(width: unit * 2.8)
                    Spacer(minLength: 0)
                }
                if isActive && isLive && !onShow && (model.holdStill || (metering && dim && (bare || !showLogo))) {
                    LowLightCue(holding: model.holdStill, font: font(4.4), size: max(10, unit * 4))
                        .padding(.bottom, model.holdStill ? lcd.size.height * 0.17 : unit * 1.6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(width: lcd.size.width, height: lcd.size.height)
            .clipShape(RoundedRectangle(cornerRadius: unit * style.corner))
            .onChange(of: "\(lcd.size) \(isActive)", initial: true) { _, _ in
                // Render the live view at the screen's real pixel size, but no finer than an old LCD needs.
                guard isActive else { return }
                let scale = min(2, UITraitCollection.current.displayScale)
                model.lcdSize = CGSize(width: max(64, lcd.size.width * scale), height: max(48, lcd.size.height * scale))
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            showLogo = false
        }
        // The maker's name fills the wait for a picture. It never covers one that has arrived.
        .onChange(of: isLive ? model.lcdImage : nil) { _, picture in
            if picture != nil { showLogo = false }
        }
        .liveFade(model: model, isLive: isLive, shown: $shown)
        .task(id: metering) {
            guard metering else { dim = false; return }
            await LowLightCue.monitor($dim) { await model.needsHoldingStill }
        }
    }

    @ViewBuilder private var overlay: some View {
        switch model.status {
        case .permissionNeeded:
            message {
                // The way to put it right is on tape below the camera: a small finder has no room for it.
                Text(bare ? "Camera is off" : "Camera access is off").font(font(4.2))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                #if LOCKSCREEN
                if !bare {
                    Text("Unlock your phone and allow Camera for HandMeDown in Settings.")
                        .font(font(3.6)).multilineTextAlignment(.center)
                }
                #endif
            }
        case .failed(let text):
            message {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: unit * 8)).foregroundStyle(.yellow)
                Text(text.uppercased()).font(font(4.6))
            }
        default:
            if bare {
                if let remaining = model.timerRemaining {
                    Text("\(remaining)").font(font(18)).foregroundStyle(.white).shadow(color: .black, radius: 2)
                }
                if model.status == .recording, let since = model.recordingSince {
                    // No screen to print REC on: a red lamp blinks in the corner of the finder, with the time beside it.
                    TimelineView(.periodic(from: since, by: 0.5)) { tick in
                        let elapsed = tick.date.timeIntervalSince(since), seconds = Int(elapsed)
                        HStack(spacing: unit * 1.2) {
                            Circle().fill(Color(red: 1, green: 0.12, blue: 0.1))
                                .frame(width: unit * 3.4, height: unit * 3.4)
                                .shadow(color: .red.opacity(0.9), radius: unit * 1.6)
                                .opacity(Int(elapsed * 2) % 2 == 0 ? 1 : 0.3)
                            Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                                .font(.system(size: unit * 3.4, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white).shadow(color: .black, radius: 1.5)
                        }
                        .padding(unit * 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .accessibilityLabel("Recording")
                }
            } else if showLogo || model.status == .starting {
                message {
                    Text(style.logo).font(.system(size: unit * 11, weight: .heavy, design: .serif)).tracking(unit * 1.5)
                        .minimumScaleFactor(0.4).lineLimit(1)
                    Text(style.tagline).font(font(3))
                }
            } else {
                if model.showsGrid { grid }
                // A countdown or a recording is never hidden with the rest.
                if model.showsReadouts || model.timerRemaining != nil || model.status == .recording { readouts }
            }
        }
    }

    /// Thirds, as thin as a real screen drew them.
    private var grid: some View {
        GeometryReader { g in
            Path { p in
                for k in 1...2 {
                    let x = g.size.width * CGFloat(k) / 3, y = g.size.height * CGFloat(k) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.55), lineWidth: max(1, unit * 0.25))
            .shadow(color: .black.opacity(0.5), radius: 0.5)
        }
        .accessibilityHidden(true)
    }

    private func message(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: unit * 2.5, content: content)
            .foregroundStyle(.white)
            .padding(unit * 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
    }

    private var readouts: some View {
        VStack {
            HStack(spacing: unit * 2.5) {
                symbol(.battery).accessibilityHidden(true)
                Text(model.supportsRAW && model.zoom == 1 && model.status != .recording && !dim && !model.holdStill ? "RAW" : style.badge).lineLimit(1).minimumScaleFactor(0.5)
                if model.zoom > 1 { Text(String(format: "x%.1f", model.zoom)).lineLimit(1).fixedSize() }
                Spacer(minLength: 0)
                // Makes room for the clock while a video records, so nothing on a small screen wraps.
                if let extra = style.extra, model.status != .recording { Text(extra).lineLimit(1).minimumScaleFactor(0.5) }
                if model.status == .saving {
                    Circle().fill(.red).frame(width: unit * 2.4, height: unit * 2.4)
                }
                if model.status == .recording, let since = model.recordingSince {
                    // A blinking dot and a running clock while a video records.
                    TimelineView(.periodic(from: since, by: 0.5)) { tick in
                        let seconds = Int(tick.date.timeIntervalSince(since))
                        HStack(spacing: unit) {
                            Circle().fill(.red).frame(width: unit * 2.6, height: unit * 2.6)
                                .opacity(Int(tick.date.timeIntervalSince(since) * 2) % 2 == 0 ? 1 : 0.25)
                            Text(String(format: "REC %d:%02d", seconds / 60, seconds % 60)).lineLimit(1).fixedSize()
                        }
                    }
                }
                if model.isFront { symbol(.front).accessibilityElement().accessibilityAddTraits(.isImage).accessibilityLabel("Front camera") }
                if model.status == .reviewing { symbol(.review).accessibilityHidden(true) }
                if model.camera.hasFlash {
                    symbol(model.flashOn ? .flashOn : .flashOff)
                        .accessibilityElement().accessibilityAddTraits(.isImage).accessibilityLabel(model.flashOn ? "Flash on" : "Flash off")
                }
            }
            // One fixed line: the clock arriving must not make the row taller and push it down.
            .frame(height: unit * 4.4)
            Spacer(minLength: 0)
            HStack {
                Text(style.counterPrefix + String(format: "%04d", max(1, model.frameCount + (model.status == .reviewing ? 0 : 1))))
                Spacer()
            }
        }
        .overlay {
            if let remaining = model.timerRemaining {
                Text("\(remaining)").font(font(17)).monospacedDigit()
            }
        }
        .font(font(3.6))
        .foregroundStyle(style.ink)
        .shadow(color: .black, radius: 0, x: 1, y: 1)
        .padding(unit * 2.2)
    }

    private func symbol(_ kind: ScreenSymbols.Kind) -> some View {
        ScreenSymbols(kind: kind, family: style.symbols, height: unit * 3.4, ink: style.ink)
    }

    private func font(_ size: CGFloat) -> Font {
        if let name = style.font { return .custom(name, fixedSize: unit * size * 0.95) }
        return .system(size: unit * size, weight: .bold, design: .monospaced)
    }
}

private struct BodyIsActiveKey: EnvironmentKey { static let defaultValue = true }
private struct BodyIsLiveKey: EnvironmentKey { static let defaultValue = true }
private struct ScreenCutoutKey: EnvironmentKey { static let defaultValue: CGRect? = nil }
private struct BodyOnShowKey: EnvironmentKey { static let defaultValue = false }
private struct FlashIsOnKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True for a camera lying about to be looked at, not used: its screen shows its maker's name, as in a shop window.
    var bodyOnShow: Bool {
        get { self[BodyOnShowKey.self] }
        set { self[BodyOnShowKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Whether the flash is switched on: the flash control on every body glows while it is.
    var flashIsOn: Bool {
        get { self[FlashIsOnKey.self] }
        set { self[FlashIsOnKey.self] = newValue }
    }

    /// Whether a body is the camera in hand, as opposed to its neighbour sliding by mid-swipe.
    var bodyIsActive: Bool {
        get { self[BodyIsActiveKey.self] }
        set { self[BodyIsActiveKey.self] = newValue }
    }

    /// Whether a body's screens should show the live picture: the camera in hand, or a neighbour mid-swipe.
    var bodyIsLive: Bool {
        get { self[BodyIsLiveKey.self] }
        set { self[BodyIsLiveKey.self] = newValue }
    }
}

/// Tells a picture that has just arrived from one left over from before the camera was last put away,
/// which would pass for a live view of somewhere else.
struct FreshPicture {
    private(set) var isWatching = false
    private var leftOver: CIImage?

    /// The camera has only now been picked up, so whatever is on its screen is old.
    mutating func watch(from picture: CIImage?) {
        isWatching = true
        leftOver = picture
    }

    func isFresh(_ picture: CIImage?, status: CameraModel.Status) -> Bool {
        guard isWatching, status != .starting, let picture else { return false }
        return picture !== leftOver
    }
}

private struct LiveFade: ViewModifier {
    let model: CameraModel
    let isLive: Bool
    @Binding var shown: Bool
    @State private var fresh = FreshPicture()

    func body(content: Content) -> some View {
        content
            .onChange(of: model.status == .starting, initial: true) { _, starting in
                guard starting || !fresh.isWatching else { return }
                // A print being looked back at is meant to stay on the screen.
                fresh.watch(from: model.status == .reviewing ? nil : model.lcdImage)
            }
            .onChange(of: isLive && (model.status.showsCameraError || fresh.isFresh(model.lcdImage, status: model.status)), initial: true) { _, ready in
                withAnimation(ready ? .easeOut(duration: 0.12) : nil) { shown = ready }
            }
    }
}

extension View {
    /// The body still already covers the handoff. Reveal the finder as soon as its own frame arrives.
    func liveFade(model: CameraModel, isLive: Bool, shown: Binding<Bool>) -> some View {
        modifier(LiveFade(model: model, isLive: isLive, shown: shown))
    }
}

extension EnvironmentValues {
    /// The phone's camera hole in screen coordinates, shared with every camera body.
    var screenCutout: CGRect? {
        get { self[ScreenCutoutKey.self] }
        set { self[ScreenCutoutKey.self] = newValue }
    }
}
