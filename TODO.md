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
- [ ] Run the release candidate through TestFlight and submit the existing ten-camera app.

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

## Camera packs after launch

- [ ] Try a one-time US $0.99 Cinema Pack. Keep all ten launch cameras and their existing discovery path free. Keep the app ad-free and subscription-free.
- [ ] Prototype two fictional bodies first. **Blockbuster** gets a wide finder, blue shadows, teal highlights, and restrained horizontal streaks from concentrated lights. Test a headlight, a bright window, and a daylight face. **Storybook** gets a 4:3 finder, warm pastels, softly lifted blacks, and fine grain.
- [ ] Compare three additional looks against those prototypes and the free cameras. **Midnight** explores tungsten-balanced night film and red halation. **Dreamscape** explores portrait diffusion and highlight bloom. **Grindhouse** explores coarse 16 mm grain and contrast, with gate weave for moving footage. Keep each body only if its pictures offer something distinct.
- [ ] Use the existing bloom and halation stages for the prototypes. Tune original grades against HandMeDown captures. Give each camera its own body, finder, controls, and sound.
- [ ] Decouple carrying a pack camera from rendering past shots. Open and export a saved pack photo after shelving its camera, removing the pack, or restoring a backup on another phone. Check its original, crop and chosen look.
- [ ] Preview paid cameras on a print from the user's drawer before purchase. Include a sample for an empty drawer. Verify purchase, cancellation, offline use after purchase, and restore across reinstalls before release.
- [ ] Update the website's “No in-app purchases” wording when the first pack ships. Make clear which cameras are included free.
- [ ] Revisit a professional film collection next. Keep digital, analog, instant, and experimental themes as candidates. Compare their example photos with the free lineup before committing to another pack.
