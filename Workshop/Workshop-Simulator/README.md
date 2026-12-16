# Workshop iOS simulator lab

This is a separate development snapshot. The original app and its extensions stay at the repository root. The lab has its own bundle identifier. It has no public sharing service. Use disposable fixtures.

Read the [readiness review](Checks/Readiness.md) first. Use Xcode with the matching simulators, XcodeGen, Python 3 and Node.js. Run the scripts from this directory. Build with `bash build.sh`. For simulator tests, `bash ui.sh phone` also builds the app. The scripts create dedicated lab devices and only start them from Shutdown. To defer launches on a shared computer, set WORKSHOP_HOLD_FILE to a local marker path.

## Try it in the main app

1. Open **+ Workshop** in the bag. Move a part or choose a flare under Lens. The sample image stays in the editor.
2. **Try** opens the live camera. Tap the shutter to save a photo in the drawer. The simulator supplies a moving synthetic scene.
3. On Duo, close the phone while trying the camera. Check the **Workshop** badge, swipe both ways and take a picture. Reopen to return to the same design and panel. Closing outside Try should still bring up your regular cameras.
4. **Edit** returns to the builder. **Add to bag** saves a camera without starting capture. Open a saved camera to shoot with it or resume a draft to keep editing.
5. **Submit** opens a confirmation. Cancel here during local testing. The following step opens a GitHub draft and only the author can post it.

Use the root Xcode scheme for these steps. The lab snapshot and its recorded results below predate the current native controls.

## Simulator evidence

- iPhone 17, iOS 27.0. The automated fixture drove the editor and native bridge. The lab reopened Gumdrop from the bag. Two immediate shutter events added one print. Removing Gumdrop left two prints in the drawer across relaunch.
- iPad Pro 11-inch M5, iOS 27.0.
- iPhone Duo, iOS 27.1. Pier 88 developed the night scene and survived relaunch. The inner display screenshots were black. They do not establish visual coverage of the open Duo.
- The native thumbnail rendered at reference size from the stored PNG matched the independent call to the Swift reference renderer on all three records with zero RGB differences. JPEG generation returned nonempty data. This compares two native paths, not a screenshot to an iPhone sensor capture or a lossy export to a raw image.

## Source updates after the simulator run

The current source adds per-camera print numbering, opens the selected camera directly without prebuilding default swatches, shows loading and error feedback, and adds **Share Camera** when a handmade print is flipped over. This shares the original settings and optional credit. A later edit to a print doesn't change that recipe. See the readiness review for current verification limits.

## Reproduce locally

Run these small checks in this directory. They read the recorded lab data, without a simulator.

    /bin/bash verify-local.sh

The app is under App/SnapshotDrawer, with iOS integration in Workshop, rendering hooks in Looks and the Library and Scrapbook changes in the copied tree. Bridge/assemble.py combines Bridge/Web with Mobile.js and Mobile.css and stages sample assets. Edit these sources, not the generated Mobile.html. The checks in App/WorkshopUITests use real accessibility taps once run.

Once the shared CPU is available, run one bounded batch at a time. The scripts check the exclusive-use marker. Use the lab devices only. The fixture named remove deletes the lab's sample Gumdrop design, so keep fixture data separate from any design you care about.

    /bin/bash ui.sh phone
    /bin/bash run.sh phone audit-live
    /bin/bash ui.sh pad
    /bin/bash run.sh phone print saved shelf twice remove viewer
    /bin/bash run.sh duo canvas wide viewer
    /bin/bash run.sh pad layout inner innerLens lens

Fresh screenshots and record snapshots go in Checks/current. The audit-live run needs the same simulator used by the native capture test. Never point this lab at a personal library.

Before treating this as a shipping feature, check the Duo inner display, VoiceOver and real touches, recipe sharing and reimport through Files, memory pressure, device performance, and live native camera integration.
