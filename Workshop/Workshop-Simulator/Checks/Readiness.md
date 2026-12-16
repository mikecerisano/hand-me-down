# HandMeDown Workshop · release review

December 15, 2026 · Hold for integration and device validation

The work is in the isolated [Workshop simulator project](../App/project.yml). Its bundle ID is local.handmedown.lab.workshop. The main repository, installed beta, website and real library were left alone. Neither a release archive nor a TestFlight upload was made.

## Evidence

| Scope | Result | What remains |
| --- | --- | --- |
| Updated Workshop source | [Focused Swift checks and local fixtures passed](verification.txt). The checks use simulator SDK module maps and validate changed files individually. | Fresh app build, device SDK build and current UI runs. |
| iPhone 17, iOS 27.0 | The first XCTest opened the builder and parts editor, then stopped on Lens. The accessibility tree identified a switch. Fixed the test selector to match by label. | Re-run on the new source. Check the new relaunch test and native shutter, including Again and Drawer. |
| iPad Pro 11-inch M5, iOS 27.0 | Earlier simulator proof of layout and Lens. | Re-run on new source. Exercise touch, share popover, keyboard, rotation and compact windows. |
| iPhone Duo, iOS 27.1 | Earlier sample print survived relaunch. [The audit](duo-viewer.stderr) confirmed identical rendered pixels. Inner-screen captures were black. | No visual sign-off. Inspect both displays, unfold while editing, refold during a save and reopen the drawer. A scaled 951 × 669 view on iPad only checks geometry. |
| Physical capture | No hardware coverage in this pass. | Compare finder, HEIC, edited print, original export and final export on each device family. Use a backlit face, small light against dark and a square composition with details near all four edges. |

Other work on the test machine prevented new heavy jobs after the first iPhone run. The dedicated test device was shut down and retired after confirming it contained only the disposable app and XCTest runner. No new runs were queued.

## Changes reviewed

- Fable and follow-up covered interrupted edits, file handoff and camera failure. Native draft files are independent and written atomically. The sample shutter awaits draft persistence. Camera tiles persist in Application Support. The live path bounds outstanding capture time and offers retry for a stalled finder.
- Muse and follow-up covered touch target size, focus, movement controls and WebKit eviction. On memory eviction, the editor can reopen the last valid design once. A completed sample goes to the drawer without replaying the shutter. This does not restore unsaved invalid fields, undo history or imported test images.
- Gemini examined camera interruptions. Shutdown now waits for an outstanding capture and a new session waits for shutdown. A synthetic suspension test verified one save before one restart.
- The native finder and shutter follow the custom body. Workshop skips the movie preview's landscape crop to preserve square framing on a portrait feed. Custom looks can be selected again in the print editor. A recipe is embedded alongside the original so deleting the camera does not remove the print's look.

The reviews were source reviews. None of the reviewers independently operated a device. Local tests covered 131 shell arrangements, 15 crop cases, four small cross-renderer comparisons, duplicate taps, simulated storage failure, restoration and interrupted capture. The archived sample records predate the numbering fix. Check fresh records independently.

## Before shipping

1. Run the bounded checks in the [lab instructions](../README.md). Require actual UI passes and a fresh HEIC audit. Keep any black or missing screenshots marked inconclusive.
2. Verify camera access denied, interrupted save during backgrounding, low disk, repeated editing, VoiceOver and importing a shared recipe from Files on hardware. Profile sustained capture memory, heat and finder latency. Verify an old library reopens unchanged. Use disposable copies.
3. The live path currently uses processed stills with no flash. Other custom controls are largely decorative. Review the 1,000-pixel processing stage before accepting export quality. A larger output file does not restore detail. Community submission and approval are not connected.
4. Integrate into the actual app and check the original camera lineup, extension, launch modes, rotation, and privacy disclosures before release. Keep lab fixtures and debug flags out of the shipping target.
