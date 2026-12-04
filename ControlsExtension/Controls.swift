import SwiftUI
import WidgetKit

@main struct JunkDrawerControls: WidgetBundle {
    var body: some Widget { CameraControl() }
}

/// A button for the lock screen, Control Centre and the Action button that opens the cameras.
struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.snapshotdrawer.camera") {
            ControlWidgetButton(action: OpenCameraIntent()) {
                Label("HandMeDown", systemImage: "camera.fill")
            }
        }
        .displayName("HandMeDown")
        .description("Pick up one of the old cameras.")
    }
}
