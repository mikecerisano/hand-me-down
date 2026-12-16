/// Serialize restart with the previous camera's shutdown, including a pending shutter.
/// The capture itself is intentionally not cancelled when the app goes inactive.
@MainActor
final class CaptureSequence {
    private var stream: Task<Void, Never>?
    private var shot: Task<Void, Never>?

    func run(_ operation: @escaping @MainActor () async -> Void) async {
        guard !Task.isCancelled else {return}
        let previous = stream
        previous?.cancel()
        let next = Task {
            await previous?.value
            guard !Task.isCancelled else {return}
            await operation()
        }
        stream = next
        await withTaskCancellationHandler {
            await next.value
        } onCancel: {
            next.cancel()
        }
    }

    func capture(_ operation: @escaping @MainActor () async -> Void) {
        guard shot == nil else {return}
        shot = Task {
            defer {shot = nil}
            await operation()
        }
    }

    func finishCapture() async {
        await shot?.value
    }
}
