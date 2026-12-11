import SwiftUI
import UIKit

enum AppMode: Equatable { case camera, scrapbook }

enum HingeReading: Equatable { case closed, partiallyOpen, fullyOpen, absent }

/// On a Duo, closing the phone makes it a camera and opening it shows the drawer. A phone with no hinge
/// does the same thing by turning: sideways is the camera, upright is the drawer.
func appMode(for reading: HingeReading, sideways: Bool) -> AppMode {
    switch reading {
    case .closed: .camera
    case .partiallyOpen, .fullyOpen: .scrapbook
    case .absent: sideways ? .camera : .scrapbook
    }
}

/// What kind of phone this is, once known. Bodies and the camera screen lay themselves out differently on
/// a phone with no hinge, which has no cover screen and no camera hole where a Duo's is.
@MainActor enum Device {
    static var hasHinge = true
    /// An iPad is too big to turn about like a phone: it has a label to press for the drawer and one for the camera.
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// True while an iPad is held upright. The camera on the screen stays a landscape camera, so a picture
    /// taken then is trimmed to what its finder showed.
    static var padUpright = false

    /// The same instruction, said for the device in hand.
    static func say(duo: String, phone: String, pad: String) -> String {
        hasHinge ? duo : isPad ? pad : phone
    }
}

extension EnvironmentValues {
    /// On an iPad, goes from the drawer back to the camera. Nil where the device itself does that.
    @Entry var backToCamera: (() -> Void)? = nil
}

@available(iOS 27.1, *)
extension HingeReading {
    /// A nil hinge means the device has no hinge. Apple recommends treating an unknown status as fully open.
    @MainActor init(_ hinge: UIHinge?) {
        guard let hinge else { self = .absent; return }
        switch hinge.status {
        case .closed: self = .closed
        case .partiallyOpen: self = .partiallyOpen
        default: self = .fullyOpen
        }
    }
}
