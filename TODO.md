# HandMeDown

## Before the first App Store release

- [x] Keep the FunSnap thumb wheel. A shutter press completes any remaining wind and takes one picture. Show the wheel turning, update the sleeve instructions, and keep the counter clear of the finder.
- [x] Let a held shutter start video during photo review. Finish an in-flight front-flash capture when the drawer opens. Prevent a cancelled self-timer from changing the next countdown.
- [x] Keep a temporarily unreadable library intact and retry the index read. Preserve movie playback when rebuilding from originals. Retry lock-screen handoff if the session cannot be read.
- [x] Separate the print viewer, edit bench, and thumbnail renderer. Discard a late render when its print has since changed.
- [x] Commit batch deletion and stars in one index write. Report failed edits and keep failed deletions selected for retry. Check the latest stars before removing Tidy suggestions.
- [x] Let a newly found camera make a test print from the newest photo. Use its real shutter sound and photo look. Keep the preview out of the saved drawer.
- [x] Register each built-in camera’s body, photo look, shutter, zoom sound and description together. Keep saved camera IDs and the original discovery order.
- [x] From drawer selection, share one picture directly or turn multiple photos into dated booth strips. Offer separate files for mixed photo and video selections.
- [x] Preserve healthy records when one print has damaged settings. Show a retry action if the drawer cannot read its index.
- [ ] On a phone, find the Pocketron after three photos. Compare its test-print shutter sound with its capture shutter, and try the discovery card with VoiceOver.
- [ ] On two phones, AirDrop a three-photo strip and share the same selection as individual photos. Check the paper feed with Reduce Motion on and off.
- [ ] Shoot a real sequence on an iPhone with the FunSnap. Alternate manual, partial, and automatic winding using both the screen shutter and Camera Control. Check that the wheel click and shutter sound feel like one action.
- [x] Clear the Lock Screen camera preview on access or startup failure. Show how to enable Camera after unlocking.
- [ ] On a locked iPhone, turn camera access off, verify the message, then grant access and take a picture.
- [ ] On hardware, shoot a front-flash portrait, open the drawer during exposure, record a clip with and without mic permission, then shoot from the locked phone and verify the originals and audio after unlock.
- [x] Review all ten camera bodies on the Duo cover, landscape iPhone 17 and upright iPad simulators. Check both the resting controls and the live self-timer and recording displays.
- [ ] Check finder visibility in sunlight, thumb reach on a small physical phone, VoiceOver shutter and wheel actions, and Reduce Motion while switching cameras.
- [x] Start capture independently of recorded sound preparation. Warm the current shutter on a dedicated queue, plus two wheel players on the FunSnap for overlapping clicks.
- [ ] Time a cold launch through the first saved photo on a real iPhone. Listen for the first shutter and wheel click with the silent switch on and off, then record a video and check its audio.
- [x] Release offscreen thumbnails in the drawer, filmstrip and Tidy. Cap the shared decoded thumbnail cache at 32 MiB and warm the twelve newest prints on launch.
- [ ] Profile total memory on a real phone while scrolling several hundred photos, opening the bench, and returning to capture. Use the measurements to tune the thumbnail budget.
- [x] Update the English [TestFlight description](https://testflight.apple.com/join/16udURQ9) to explain that photos stay on the phone unless saved or shared and that optional place-name lookup uses Apple.
- [ ] Install the next beta over the current TestFlight build on a phone with an existing drawer. Reopen a starred, captioned print and an edited print. Check their originals and applied looks, play an existing clip, and take one new photo.
- [ ] Build a separate ten-camera release candidate using the SnapshotDrawer scheme and test it through TestFlight before App Store submission. Keep the all-camera archive out of App Store review.

### Next beta checks

Use a test drawer with copies of photos for deletion and recovery checks.

- [ ] On Duo, take one shot and unfold it. Try Edit immediately. On the next print, cancel Delete, then delete it and check that it stays gone. Swipe another print into the drawer.
- [ ] With mic access denied, record a moving clock for 15 seconds and play the saved clip through the last second. Grant mic access, record again and check sound and duration. Repeat from the Lock Screen.
- [ ] On the first swipe after launch, hold Camera Control before the next camera settles. Release just after the first video frame appears. Repeat by opening the drawer while recording. Check for one playable clip per take with the original look, no extra still, and a working shutter on return.
- [ ] On iPad, start a video as you rotate from portrait to landscape. Turn back midway through and play it to the end. Check for continuous motion and the same framing as the finder.
- [ ] Take a geotagged shot with Allow Once, then flip it after the grant expires. Restore permission and flip it again. Check that the place appears and any handwritten caption stays put.
- [ ] Drag a ruler continuously on a detailed photo and in camera settings. Check that the image updates during the drag, then hold and release Compare and check the final settings.
- [ ] Pick a few edited prints and a movie. Save Originals, then save the finished versions. Check that the unfiltered JPEGs have the original framing, the edited copies keep their looks, and the movie only appears once.
- [ ] From a locked test phone, take two photos with different cameras and a short video. Unlock directly into the drawer, then quit and reopen it. Check for one copy of each, the right camera and flash settings, stable print numbers, and playable audio.
- [ ] Leave the drawer open, lock the phone, take a photo and unlock as a second shot finishes. Check that both arrive without reopening the drawer. Star and caption one, delete the other, then lock, unlock and relaunch. Only the edited print should remain.
- [ ] In a disposable drawer, interrupt a save after the original lands and before the index is replaced. Reopen, edit one recovered print, delete another, and relaunch twice. Check that the edit survives and the deleted print stays gone.
- [ ] Change warmth, crop the print, and immediately switch its look. Swipe away and back. Check that Share becomes available with the same crop and look shown in the viewer.
- [ ] Start a video, open the drawer immediately, and return to the camera. Check that the microphone indicator goes out, no extra photo appears, and the first press works. Repeat after several seconds, then record a second clip right away. Play both and check the first frames and sound.
- [ ] Open the drawer during a slow exposure. Watch the new print arrive without reopening the drawer. Start a caption, swipe to the next photo, and return. Check the writing, paper, look, and star after relaunch.
- [ ] Long-press a video and share it, then repeat from the viewer. Play both files. Share the same captioned photo both ways and compare paper, caption, and detail.
- [ ] Deny Photos access, select a mix of photos and videos, and try to save. Grant access in Settings and retry. Check that each item appears once and that the last row clears the progress message on a small screen.
- [ ] Deny location, import a geotagged picture, and turn it over. Check that no new place appears. Inspect a saved original copy for GPS metadata. Repeat after allowing location and check that the place can appear on the back. On a fresh print, revoke access during lookup and check both the place and the generated title.
- [ ] With VoiceOver, choose a different keeper in Tidy. Cancel once, then confirm. Check that the chosen original, stars, and videos survive a relaunch. Reopen Tidy and check that kept prints stay out of suggestions.
- [ ] Hold to compare a camera adjustment and leave without saving. Reopen that camera and check that the saved preview returns. While editing a photo, simulate a memory warning and check that the visible print stays sharp and shareable.

### Editor ideas for later

- [ ] Try Shadows and Highlights on a backlit face in both the editor and Camera Bag. Double-tap each to reset. Check Spark against small lamps, bright signs and faces with Star glints at minimum, default and maximum.
- [ ] Consider Undo for the most recent edit so a single adjustment can be reversed without resetting the print.

### Maintenance

- [x] Use AVAssetWriter input receivers in both camera targets. Keep late frames and sound out of the next clip and distinguish a quick release from an encoding failure.
- [x] Retry the back of a print when its original becomes readable. Regenerate automatic titles after recovery changes the capture time or location. Keep handwritten captions.
- [ ] Move the place-name lookup in `PrintMemory` to MapKit. The iOS SDK flags `CLGeocoder` as deprecated. Keep the permission check at the point of lookup and compare place names on existing prints before switching.
- [ ] Replace the simulator-only `usesCPUOnly` settings in Tidy with Vision's compute device selection. Verify that the simulator still returns feature prints and aesthetic scores.

### Local checks on December 13, 2026

The Duo simulator on iOS 27.1 passed 222 unit tests across 30 suites. A synthetic 12-second movie with no audio samples ended early before the fix. The same test now checks both a denied mic and an audio input that never delivers samples. Both files reached the expected duration. Check actual mic timing and playback on hardware before the next beta.

Lock Screen tests use disposable directories and simulate the system release. On a later import, a session with no tracked changes for an hour can release orphan markers and empty legacy HEICs after every original is accounted for. Unreadable nonempty files still hold the session. A damaged print counter rebuilds from surviving records, so numbers belonging only to deleted prints may be lost.

Five targeted Duo UI tests passed across two runs, including a forced missing snapshot on both swipe directions. Xcode flagged a possible priority inversion during camera changes. Profile a cold swipe on hardware alongside the continuous ruler check.

### Local checks on December 12, 2026

The latest run passed 103 tests across eight suites on a disposable iPhone 17 simulator with iOS 27.0. It repeated the camera and recovery checks below. Generated frames and a tone produced a square H.264 movie with AAC audio. The picture and sound tracks started and ended within 100 ms of each other. Tests also covered a failed encode, delayed samples from another clip, a temporarily missing original, and a caption surviving a retry and relaunch.

35 focused Swift tests passed on macOS using disposable folders and synthetic photo and video bytes. The checks covered interrupted index writes, late originals, conflicting copies, camera settings recovered without losing edits, deletion during a partial import, and a retry after a failed session release. The harness simulated iOS releasing the folder.

The unsigned iOS Release build passed with the recording and import changes. The app and both extensions reported 1.0 (202612111258). All three Info.plist files and privacy manifests passed `plutil -lint`. Xcode compiled the capture extension with `LOCKSCREEN` and `-application-extension`. A separate compiler check rejected access to `UIApplication.shared` from an extension. Camera Control, microphone timing, protected files and unlock timing still need a real iPhone.

101 targeted tests passed on disposable iPhone 17 simulators running iOS 27.0. The first run covered 74 camera, library and import tests. The second covered 27 edit and drawer tests, including a photo arriving after the grid loaded and changes surviving relaunch. The simulator runs include the recovery cases checked on macOS.

Swift type-checked the changed app files against the iOS SDK. Isolated checks with temporary files and fake hardware covered shutter timing, recovery after failed saves, independent edits, and batch retry bookkeeping. Tidy matched the previous grouping logic on 1,200 synthetic records. All 2,400 crop cases stayed within the original image. The full Xcode suite and on-device checks above remain open for this revision.

### Verification on December 11, 2026

Apple approved version 1.0 (202612111256) for external testing. The update appeared on an iPhone through the [public TestFlight beta](https://testflight.apple.com/join/16udURQ9) after a delay.

The pre-upload run on Duo passed 185 tests, including all 15 UI tests. The optional image export ran on an iPhone 17 simulator on iOS 27.0 and produced 20 JPEGs from the ten looks and two fixtures. The unsigned Release archive contained the app, both extensions, and a privacy manifest and matching dSYM for each.

On a fresh iPhone 17 simulator, the previous repo revision (`a0637e8`) saved two photos and a movie. After an in-place update, the edited print kept its star, square crop and Pocketron look. All three originals had matching SHA-256 hashes after the new build saved a FunSnap photo. The new build also recorded a 3.3-second TapeMate clip.

On Duo with iOS 27.1, 182 tests passed across the full run and a targeted rerun, including twelve UI flows. The run skipped the optional render export. The discovery test initially depended on the simulator’s previous unlock progress. After giving it a specific camera to preview, it passed against the same saved state. Every camera saved a print to the drawer. The FunSnap flow saved three prints across consecutive taps and a manual wheel swipe. The model tests also passed on an iPhone 17 simulator on iOS 27.0. The optional render export ran separately with all ten looks on the HEIC and DNG fixtures. The unsigned iOS Release build included both extensions.

On the iPhone 17 simulator, the Pocketron turned the newest of three photos into a thermal test print. Switching back to the camera, dismissing it, and reopening the drawer left three saved pictures.

The share tests checked the system share sheet for one photo, separate photos, and a booth strip. A separate iPhone 17 simulator run printed five selected photos across two strips and opened the system share sheet for both. Export tests decoded the JPEG, checked an edited picture’s square crop, and verified that a selected movie kept its original bytes.

On Duo, the median time from a fresh process launch request to the FunSnap’s first saved original fell from 4.48 s to 3.28 s. The benchmark used the simulator camera, triggered the shutter as soon as capture was ready, and checked the library index and original file. Each build ran six times with the order reversed on alternate pairs. Timing varied on the shared host.

The drawer scroll test imported 200 prints on Duo, starred one, scrolled away, and returned to the same print with sharing enabled. The cache eviction test covered differently sized images, recent reads, replacement, and an image larger than the budget. During part of the scroll, the simulator app process used 469–633 MiB of resident memory. That figure includes rendering and other app work. A hardware trace is still needed.

The FunSnap finder and counter were visually checked on the Duo cover, a landscape iPhone 17, and an upright iPad. The updated [Duo screenshot](docs/screenshots/disposable.jpg) shows the body at its launch dimensions.

### Camera body design review

The same scene was used to compare finder size, case materials and control placement. A separate countdown capture exposed an LCD layout error. The Bloop timer now stays inside its yellow bezel, and the same bounds apply to the other camera screens. The timer saved one photo and the Vesper date button toggled the date display off and back on in UI tests.

| Cameras | Design decision |
| --- | --- |
| Pixie P80 and Argenta 2.0 | Keep the Pixie’s large LCD and polished control pad. Deepen the blue ink on the Argenta’s four silver keys and call the camera reversal “FLIP” to distinguish it from “TIMER.” |
| FunSnap 27 and Popprint | Keep the yellow-and-green sleeve, thumb wheel and separate exposure window on the FunSnap. The Popprint’s cream film door, red release and square finder are recognizable even at drawer size. |
| Pocketron and Bloop Jr. | Keep the Pocketron’s cartridge, A/B keys and four-shade screen. Give Bloop a small round mouth during the last three seconds of its timer and a grin when its photo saves. |
| TapeMate DV and Rhino WP | Light TapeMate’s REC lamp throughout recording, show DV on the LCD and strengthen the key legends. Keep the Rhino’s black rubber controls and orange release against the yellow shell. |
| Kestrel II and Vesper 35 | Keep the Kestrel’s bright finder corners and chrome top plate. Give the Vesper a six-digit quartz date back, a wider date window and larger markings around the controls. |

## Camera packs

See the [workshop notes](CAMERA-PACKS.md) for Debug launch arguments, reference
projects, licensing notes and camera-by-camera comparison shots.

- [x] Add opt-in prototypes of the five Cinema cameras and one each for Professional Film, Digicam, Analog, Instant and Experimental. Keep pack access separate from free discoveries and stored look IDs.
- [x] Give each Cinema prototype a two-position flash switch and a separate look ruler in the bag and editor. Carry camera tuning and shelf choices into the Lock Screen camera.
- [x] Give the ten prototypes distinct finder layouts, materials, grip shapes and controls. Add drag and VoiceOver adjustment to the Cinema switches.
- [x] Compare the same portrait, field and night lights across all 20 looks. Tune Cinema colour, grain, diffusion, red halation and horizontal flares.
- [x] Cut a distinct shutter for each prototype from the existing CC0 recordings.
- [x] Balance backlit scenes before grading new non-flash photos. Preserve old prints and originals.
- [x] Give all ten pack prototypes their own paper and fourth ruler. Keep each ruler's value separate while comparing cameras.
- [x] Draw bag samples on demand and limit the recent sample cache to 12 MiB.
- [x] Limit swipe snapshots and cached scenes. Drop the full-size bag picture once the thumbnail is ready.
- [x] Add a dedicated all-camera TestFlight scheme for the app and Lock Screen. Keep the beta selection separate from ordinary discoveries.
- [x] Use the camera in hand and its tuning for the entire Photos import, even when launching straight into the drawer.
- [ ] Run the beta transition, import and capture tests. Check both [archive configurations](CAMERA-PACKS.md#choose-the-build) on disposable data. Open the Lock Screen before the first normal launch after switching back.
- [ ] Swipe through all 20 bodies twice, reverse direction quickly and open the bag. Check peak memory, a memory warning and the first swipe back. Verify every thumbnail has its glass and lettering.
- [ ] Leave just a pack camera in the bag. Open the Lock Screen without that pack and check that one free camera is available. Reopen the app with the pack and check that the shelf is unchanged.
- [ ] Switch cameras right after launch, then lock immediately. Check that the latest body and tuning appear. Replay an interrupted import after editing a recovered print and check its look, crop and original after relaunch.
- [ ] Start a recording from Camera Control as soon as the Lock Screen opens. Check that the startup picture clears and the live finder and recording indicator are visible.
- [ ] On a restored print with a missing pack, tap Reset and reselect its previous look. Verify the ruler starts at zero and the look stays off unrelated prints.
- [ ] Compare Sitter's Shadows ruler on a backlit face with the normal exposure. Check Ember on skin beside foliage and Spark on a single bright lamp. Try the four controls on a small phone with VoiceOver.
- [ ] Check the first tap into a cold bag, returning to a camera, holding a comparison and dismissing during development. Check Spark, Peel and Ember prints with Reduce Motion enabled.
- [ ] Run the new editor and camera bag regression tests. Compare Marquee with streaks off to Nocturne, return to Marquee, then try a different print. Check Popprint's first pan and its upright iPad framing.
- [ ] Measure editor sample loading with 20 cameras and a large RAW original. Check memory after leaving the bag and verify the retry button with an unreadable disposable sample.
- [ ] On device, compare the finder, print and saved copy on a backlit portrait. Pan from indoors to a bright window and watch for exposure jumps, flare flicker or dropped frames.
- [ ] Review pack bodies on a phone at rest and under tilt. Check switch travel, shutter feel, engraving contrast and each camera’s sound.
- [ ] Run the [switch and handoff checks](CAMERA-PACKS.md#try-the-cinema-switches) on an iPhone. Verify framing, flash on and off, fast swipes and old prints after changing the camera setting.

- [ ] Try a one-time US $0.99 Cinema Pack. Keep all ten launch cameras and their existing discovery path free. Keep the app ad-free and subscription-free.
- [ ] Review **Marquee X** on real headlights, a bright window and a daylight face. Compare **Storybook 35** on the same scenes for warm pastels, softly lifted blacks and fine grain in its 4:3 finder.
- [ ] Compare three additional looks against those prototypes and the free cameras. **Nocturne 500T** explores tungsten-balanced night film and red halation. **Reverie S** explores portrait diffusion and highlight bloom. **Ripcord 16R** explores coarse 16 mm grain and contrast, with gate weave for moving footage. Keep each body only if its pictures offer something distinct.
- [ ] Tune the prototype grades against real HandMeDown captures, especially mixed light and darker skin tones.
- [ ] Decouple carrying a pack camera from rendering past shots. Open and export a saved pack photo after shelving its camera, removing the pack, or restoring a backup on another phone. Check its original, crop and chosen look.
- [ ] Preview paid cameras on a print from the user's drawer before purchase. Include a sample for an empty drawer. Verify purchase, cancellation, offline use after purchase, and restore across reinstalls before release.
- [ ] Update the website's “No in-app purchases” wording when the first pack ships. Make clear which cameras are included free.
- [ ] Compare Sitter 400, Spark S3, Attic 36, Peel 88 and Ember with the free cameras before expanding each collection.
