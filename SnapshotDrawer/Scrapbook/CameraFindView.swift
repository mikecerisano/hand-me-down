import SwiftUI

/// A newly found camera and a test print made from the newest photo in the drawer.
struct CameraFindView: View {
    let camera: CameraSpec
    let cameras: CameraModel
    let drawer: ScrapbookModel
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sample: CGImage?
    @State private var showingPrint = false

    var body: some View {
        GeometryReader { space in
            let width = min(460, max(1, space.size.width - 52), max(160, space.size.height * 0.64))
            ScrollView {
                VStack(spacing: 14) {
                    Text("YOU FOUND THE \(camera.name.uppercased())")
                        .modifier(Taped(tape: .red, size: 17, lean: -1))
                    ZStack {
                        if showingPrint, let sample {
                            testPrint(sample)
                                .rotationEffect(.degrees(-2))
                                .padding(8)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Your latest photo as a \(camera.name) test print")
                                .transition(reduceMotion ? .opacity : .offset(y: -14).combined(with: .opacity))
                        } else {
                            FoundCamera(camera: camera, model: cameras, width: width)
                        }
                    }
                    .frame(width: width, height: width * 466 / 678)
                    Text(story)
                        .font(.custom("AvenirNext-Medium", size: 16))
                        .multilineTextAlignment(.center)
                    HStack(spacing: 16) {
                        if sample != nil {
                            Button(showingPrint ? "SEE CAMERA" : "TRY SHUTTER") {
                                if showingPrint { Feedback.print() } else { Feedback.shutter(for: camera) }
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { showingPrint.toggle() }
                            }
                            .buttonStyle(LabelTape(tape: .blue, size: 15, lean: -0.6))
                            .accessibilityHint(showingPrint ? "Show the camera body" : "Preview your latest photo with this camera")
                        }
                        Button("GOT IT") {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            done()
                        }
                        .buttonStyle(LabelTape(tape: .green, size: 16, lean: 0.6))
                    }
                    Text(Device.say(duo: "Close the phone to use it.", phone: "Press CAMERA to use it.", pad: "Press CAMERA to use it."))
                        .font(.custom("AvenirNext-Medium", size: 14))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(20)
                .frame(maxWidth: .infinity)
                .frame(minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.black.opacity(0.90).ignoresSafeArea())
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { UIAccessibility.post(notification: .screenChanged, argument: "You found the \(camera.name)") }
        .task(id: drawer.testPicture?.id) {
            sample = nil
            showingPrint = false
            guard let picture = drawer.testPicture else { return }
            let edits = CameraDefaults.shared.edits(for: camera.id) ?? Edits()
            let image = await drawer.testPrint(from: picture, camera: camera.id, edits: edits)
            if !Task.isCancelled { sample = image }
        }
    }

    private var story: String {
        let trait = camera.trait.prefix(1).uppercased() + camera.trait.dropFirst()
        return "From \(camera.era). \(trait)."
    }

    private func testPrint(_ image: CGImage) -> some View {
        let paper = Paper.stock(for: camera.id)
        return VStack(spacing: 4) {
            Image(decorative: image, scale: 1)
                .resizable().interpolation(camera.look.pixelated ? .none : .high).scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: paper.pictureCorner))
                .overlay { PaperOverPicture(paper: paper) }
            Text("\(camera.name.uppercased())  /  TEST PRINT")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(paper.ink)
        }
        .padding(.horizontal, paper.side)
        .padding(.vertical, paper.top)
        .background { PaperSheet(paper: paper) }
    }
}
