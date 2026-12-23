import Foundation

extension UserDefaults {
    /// Where the app keeps what it remembers: the camera in hand, the cameras found, how worn each is.
    /// The camera on the lock screen is a separate little program that the phone keeps apart from the app:
    /// it may not read this. What it needs is handed to it (see `CaptureContext`) and it keeps its own copy.
    static var shelf: UserDefaults { .standard }

    /// The date switch stays where it was left. On until somebody turns it off.
    static let dateStampKey = "dateStampOn"
    /// When somebody last moved it, to tell a newer choice on the Lock Screen from an older one.
    static let dateStampMovedKey = "dateStampMoved"
    var dateStampOn: Bool { object(forKey: Self.dateStampKey) == nil || bool(forKey: Self.dateStampKey) }
}
