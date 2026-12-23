import Foundation

/// Everything the bench can change about a print, and nothing else. A star, a caption or whether the caption
/// shows is never in here, so undoing an edit cannot touch one.
struct PrintSettings: Equatable {
    let look: String
    let edits: Edits?
    let finish: String?
    let finishSeed: UInt8?
    let dateStamp: Bool

    init(_ record: PhotoRecord) {
        look = record.lookID
        edits = record.edits
        finish = record.finish
        finishSeed = record.finishSeed
        dateStamp = record.dateStampOn
    }

    func apply(to record: inout PhotoRecord) {
        record.lookID = look
        record.edits = edits
        record.finish = finish
        record.finishSeed = finishSeed
        record.dateStampOn = dateStamp
    }
}

/// Which print is in hand and how it is made, to tell work done on it from another print being picked up.
struct PrintInHand: Equatable {
    let id: UUID
    let settings: PrintSettings

    init(_ record: PhotoRecord) {
        id = record.id
        settings = PrintSettings(record)
    }

    static func edited(from before: PrintInHand?, to now: PrintInHand?) -> Bool {
        guard let before, let now else { return false }
        return before.id == now.id && before.settings != now.settings
    }
}

/// The steps taken at the bench on one print, one for each finished gesture, kept while the drawer is open.
struct EditHistory: Equatable {
    struct Step: Equatable {
        let id = UUID()
        /// What was changed, in a word: "crop", "light".
        let name: String
        /// How the print was before it, or for a step to do again, after it.
        let settings: PrintSettings
    }

    private var done: [Step] = []
    private var undone: [Step] = []

    var toUndo: String? { done.last?.name }
    var toRedo: String? { undone.last?.name }

    /// A new change starts from here, so whatever had been undone is gone.
    mutating func add(_ step: Step) {
        done.append(step)
        undone = []
    }

    /// A change that could not be saved never happened, so what it stopped from being done again can be, unless
    /// something else has been done since. `before` is the history as it was without it.
    mutating func forget(_ id: UUID, restoring before: EditHistory? = nil) {
        if done.last?.id == id, undone.isEmpty, let before { undone = before.undone }
        done.removeAll { $0.id == id }
    }

    /// Takes back the last step and says how the print should be now. Steps that would change nothing are passed over.
    mutating func undo(from now: PrintSettings) -> Step? { Self.move(from: &done, to: &undone, now: now) }
    mutating func redo(from now: PrintSettings) -> Step? { Self.move(from: &undone, to: &done, now: now) }

    private static func move(from: inout [Step], to: inout [Step], now: PrintSettings) -> Step? {
        while let step = from.popLast() {
            guard step.settings != now else { continue }
            to.append(Step(name: step.name, settings: now))
            return step
        }
        return nil
    }
}
