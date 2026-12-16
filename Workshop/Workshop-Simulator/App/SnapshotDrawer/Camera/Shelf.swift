import Foundation

extension UserDefaults {
    /// Where the app keeps what it remembers: the camera in hand, the cameras found, how worn each is.
    /// The camera on the lock screen is a separate little program that the phone keeps apart from the app:
    /// it may not read this. What it needs is handed to it (see `CaptureContext`) and it keeps its own copy.
    static var shelf: UserDefaults { .standard }
}
