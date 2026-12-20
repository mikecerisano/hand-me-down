# Camera pack workshop

The ten included cameras keep their original IDs, order and discovery rules.
The extra cameras are available for testing. Prices, product names and the
final lineup are still open. The app has no checkout or account requirement.

## Rehearse the store locally

The test target contains a local StoreKit catalog with two proposed US $0.99
non-consumables. Cinema groups the five cinema bodies. Mixtape groups Sitter
400, Spark S3, Attic 36, Peel 88 and Ember. The six existing camera families
and all saved camera IDs stay intact. The product IDs are placeholders.

After generating the project, use a disposable simulator with StoreKit
services available. This test resets its local StoreKit transaction history.

```sh
TEST_RUNNER_HMD_LOCAL_STORE=1 xcodebuild test -project SnapshotDrawer.xcodeproj \
  -scheme SnapshotDrawer -destination "platform=iOS Simulator,id=$UDID" \
  -only-testing:SnapshotDrawerTests/PackStoreTests -parallel-testing-enabled NO
```

The rehearsal uses Xcode transactions, rebuilds the bag from verified local
entitlements and refunds each purchase separately. It never contacts a real
checkout. Production purchase and restore controls, sandbox validation,
cross-device restore and App Store Connect setup are still outstanding.

## Choose the build

Run `xcodegen generate` after changing schemes or adding sources.

| Scheme | Archive configuration | Cameras available |
| --- | --- | --- |
| `SnapshotDrawer` | Release | Ten free cameras. Three start in the bag and seven turn up in the drawer. |
| `HandMeDown-AllCameras` | TestFlight | All ten default cameras and all ten pack cameras, including on the Lock Screen. Existing shelf choices still apply. |

**Keep the all-camera archive on TestFlight.** The lineup is compiled into
the app and capture extension. It does not change with the distribution
channel. For the App Store, archive the regular scheme with a new build
number and test that candidate separately.

TestFlight uses Release settings with `HANDMEDOWN_CAMERA_BETA` inherited by
both camera targets. Its last-used camera is remembered separately. A beta
swipe never writes a discovery to the regular bag. The shelf and adjustments
are shared. Pictures remain editable and exportable with their original
and applied looks, even when those cameras are unavailable for new shots.

To check the transition, use a disposable drawer. Set up a default camera,
then switch builds, shoot with a pack camera and reprint with another.
Return to the regular build. Check the last default camera, discoveries,
original bytes, saved look, individual export and strip. Try an import from
Photos with the drawer open before the camera screen has appeared.

## Try a pack

Regenerate the project with `xcodegen generate` and run SnapshotDrawer in Debug.
In the scheme's Run arguments, add `-cameraPacks` and its value as two arguments.
Use `cinema`, a comma-separated list such as `cinema,experimental`, or `all`.
To start on a particular body, also pass `-camera` and the storage ID below.
The existing `-camera` screenshot mode shows all ten included cameras too.

Open Camera Bag to check the black DEFAULT and blue EXTRA PACK labels.
Both follow the camera onto the shelf. When any pack is available, the bag
explains that all ten default cameras stay free and the beta previews paid packs.
The labels describe the cameras and never grant access.

To include every prototype in both a personal Debug build and its Lock Screen
extension, append `HANDMEDOWN_ALL_PACKS` to the inherited Swift compilation
conditions for both targets. Keep `DEBUG` and the extension's `LOCKSCREEN`
condition. App launch arguments alone do not travel to a separately running
extension. Neither option enables pack shooting in a normal Release build.

| Pack | Working name and storage ID | Picture to try |
| --- | --- | --- |
| cinema | Marquee X · `cinema-blockbuster` | Headlights against a dark street. Compare a bright window and a white wall. A tight blue streak should stay horizontal in the 2.39 frame. |
| cinema | Storybook 35 · `cinema-storybook` | Red, green and yellow objects in a sunlit room. Look for warm paper whites and muted greens in a 4:3 frame. |
| cinema | Nocturne 500T · `cinema-midnight` | A bare bulb beside a face. Look for a red rim near the bulb and cool shadows without a red wash over skin. |
| cinema | Reverie S · `cinema-dreamscape` | Backlit hair and a catchlight. The highlights should spread while the eyes stay readable. |
| cinema | Ripcord 16R · `cinema-grindhouse` | Hold the shutter on a stationary subject. Check the slight gate movement in the movie, then take a steady still. |
| professional | Sitter 400 · `professional-sitter` | Compare daylight portraits with Vesper 35, especially faces against green foliage. |
| digicam | Spark S3 · `digicam-spark` | Direct flash, reflective jewellery and a dark background. Compare the vertical CCD smear and lavender fringe with Pixie. |
| analog | Attic 36 · `analog-attic` | A neutral wall and a red jacket. Check for fading and a change in colour toward the corners. |
| instant | Peel 88 · `instant-peel` | Compare the square print with Popprint. Check the cool greens, uneven softness and caption space. |
| experimental | Ember · `experimental-ember` | Green trees against blue sky. This is false colour derived from visible RGB. It cannot capture infrared. |

## Try the Cinema switches

Tap FLASH or slide the ribbed tab. Right reveals ON and lights the cap amber.
Left reveals OFF. VoiceOver users can swipe up or down to set the switch.
The flash setting follows you between cameras, just as it does on the
included bodies. The five other prototypes use a dedicated flash key.
The flash is for still pictures. Check the rear lamp on a supported phone
and the white screen on the front camera.

Adjust a camera’s look in the bag, or use the same ruler on a single print
in the editor. These settings never change when you tap the flash.

| Camera | Ruler | What changes from left to right |
| --- | --- | --- |
| Marquee X | Blue streaks | Headlights go from clear to strong horizontal streaks. |
| Storybook 35 | Colour | Rich colours and deeper contrast soften into muted pastels. |
| Nocturne 500T | Red glow | A warm rim grows around bright lights. |
| Reverie S | Soft focus | Highlights spread and the corners soften. |
| Ripcord 16R | Grain | Fine detail gives way to coarse grain. The film still shifts in movies. |
| Sitter 400 | Fill light | A face in shade gets brighter while the sunlit window behind it stays put. |
| Spark S3 | Star glints | Isolated lights gain four-point stars and a vertical CCD streak. Move fully left to turn both off. |
| Attic 36 | Colour drift | A pink tint creeps in from the edges. The middle holds its colour. |
| Peel 88 | Soft edges | An off-centre patch stays sharp as detail softens around it. |
| Ember | Leaves | Green foliage turns crimson. Compare the same patch of blue sky and a face. |

The middle stop keeps each camera’s original treatment. Older Debug builds
used a general strength setting for the last five cameras. Any nonzero value
on those prototypes now sets the camera’s own ruler. Double-tap it to return
to the middle. The ten included cameras keep their existing adjustments.

Set the ruler in the bag, take a picture, change the setting and reopen the
picture. The earlier print should retain the original setting. Check that
the editor samples show the whole frame and match the saved setting.

## Try the drawer

Open the bag and tap a camera to make a sample from the newest photo.
Hold the picture to compare, let go and try another camera. Reopen the
first one and check that abandoned adjustments stay out of its saved sample.
The bag keeps up to 12 MiB of recent samples while open. The visible draft
and decoded source can take additional memory.

Take one photo each with Spark, Peel and Ember. Spark feeds out a glossy
print, Peel develops on cool instant card and Ember appears under the red
safelight. Change the look at the bench and check that its paper changes
with it. Repeat with several new prints and Reduce Motion enabled.

## How the prototype works

[CameraPack.swift](SnapshotDrawer/Camera/CameraPack.swift) owns stable IDs and
membership. [Finds](SnapshotDrawer/Camera/Finds.swift) controls shooting and the
bag. A saved camera ID is never a purchase record. The renderer can still resolve
all known looks after the user shelves a body or removes the launch argument.
The editor keeps both the original and applied cameras on that print.

[PackBodyDesign](SnapshotDrawer/Camera3D/PackBodyDesign.swift) places the finder,
shutter and controls. [Cinema](SnapshotDrawer/Camera3D/PackCinema.swift) and
[Still cameras](SnapshotDrawer/Camera3D/PackStillCameras.swift) specify each
camera’s hardware. [PackBody](SnapshotDrawer/Camera3D/PackBody.swift) builds
the SceneKit materials and mouldings.

Each prototype has its own shutter. Run
`swift scripts/make-pack-shutters.swift` from the repository root to rebuild
the ten WAVs from the [credited CC0 recordings](docs/CREDITS.md). The script
cuts the latch, motor, winding wheel and paper sounds at different speeds
and offsets. For a quick check, listen for Marquee's heavy stop, Ripcord's
three teeth, Reverie's short click and the paper pull on Peel. No mixing
work happens at capture time.

For an in-app visual review, run `CameraUITests/testPackBodyContactSheet`
with `TEST_RUNNER_SCREENSHOT_DIR` set to a writable folder. Compare the
closed Duo and a regular phone. On hardware, tilt the phone under each
metal finish and check that the markings stay legible. Drag a switch, cancel
the drag, and check that the tab and its shadow return together. Take a shot
on Storybook 35, Ripcord 16R and Sitter 400 and watch the small dial advance.

[PackColour](SnapshotDrawer/Looks/PackColour.swift) builds a small colour table
on first use. For the film cameras it approximates negative and paper response
from the app's developed sRGB input. [PackLook](SnapshotDrawer/Looks/PackLook.swift)
keeps spatial effects outside the table. The original file remains intact.
These are original grades, with no measured stock calibration.

New non-flash stills meter the developed image before cropping, manual
adjustments and camera treatment. When both recoverable shade and bright
background cover enough of the frame, a gentle curve raises shadows and
holds back the upper midtones. This uses a single exposure. Clipped detail
cannot be recovered. Older prints without the setting retain their exposure.

Shadows and Highlights are shared between the print editor and Camera Bag.
They act on the developed source before the camera treatment. The two curves
taper into the midtones and preserve the black and white endpoints. Old
adjustments decode with both controls at zero.

For a repeatable comparison, use the [scikit-image samples](https://scikit-image.org/docs/stable/api/skimage.data.html)
of Eileen Collins (NASA) and the Falcon 9 launch pad (SpaceX), and
[Pastoral landscape](https://commons.wikimedia.org/wiki/File:Pastoral_landscape.jpg)
by Mshuang2. Compare equal crops first, then check each camera's own framing.
The launch pad already has starbursts. Look for a new horizontal blue line
across the lamps, and try a broad bright window to check for stray streaks.
Frame the lower part of the launch pad first so that the 2.39 crop includes
the bulbs.

### Compare finished prints

Run the opt-in `SnapshotDrawerTests/exportRendersForViewing()` test with an
existing writable directory in `TEST_RUNNER_EXPORT_DIR`. The default render
uses the same automatic backlight setting as a new still without flash.

| Test runner variable | Values |
| --- | --- |
| `TEST_RUNNER_EXPORT_EXTRA` | Comma-separated paths to local fixtures with distinct file stems. Omit for the synthetic HEIC and DNG. |
| `TEST_RUNNER_EXPORT_LOOK` | One or more comma-separated storage IDs from the table above. |
| `TEST_RUNNER_EXPORT_LIGHTING` | `capture` (default), `control` (no automatic fill), `flash` (camera flash treatment), or `all`. |
| `TEST_RUNNER_EXPORT_EFFECT` | A value from -1 to 1, or `all` for the left stop, default and right stop. Each pack uses the names from its own ruler. |

Lighting and ruler settings combine. One input and one camera with both
set to `all` produce nine prints with the same grain seed. The flash flag
only changes processing. Pair it with an actual flash exposure when testing
on a phone. The control still has the selected camera's grade.

For a check across all twenty looks, run `SnapshotDrawerTests/proofCameraSurfaces()`
with `TEST_RUNNER_PROOF_INPUT` set to a local JPEG and `TEST_RUNNER_EXPORT_DIR`
set to an existing writable directory. The test writes `surfaces.tsv`. It uses
one exposure without metering, stamping or flash. It compares the finder, drawer,
look sample and editor with the exported JPEG. Error is the average absolute
channel difference across nine patches on a 96-pixel proof, in levels out of 255.
Times include rendering. The second finder pass reuses a source frame. Check
camera frame pacing separately on a phone.

When a wide or square look hides part of a reprint, choose **Shape → Full frame**
to restore the whole original with its current treatment. **Camera** returns to
the look's own frame. Neither control changes the stored original.

For an optical study, select `SnapshotDrawerTests/PartyLightTests` and set
`TEST_RUNNER_PARTY_LIGHT_INPUT` to a single night photo alongside the output
directory. This writes a Spark reference plus simulated shutter drag, four-point
stars and oval highlights. They use the same framing to isolate each effect.
Star glints ship with Spark S3. The reference turns the optical ruler all the
way down. Drag and oval highlights stay in the test target. Drag follows a synthetic 100 ms
rotation trace ending at the flash. Missing samples, long gaps, small tremors
and flash-off exposures leave the print alone. Before using real motion, check
axis direction, front camera mirroring, timing and field of view on a phone.
The star should fade towards its tips and leave broad windows alone.

## Open-source references

The links below document ideas we investigated. This pass adds no downloaded
code, stock profiles, LUTs, grain scans or dependencies.

- [KinoStreak](https://github.com/keijiro/KinoStreak) and its
  [shader](https://github.com/keijiro/KinoStreak/blob/master/Assets/Kino/Streak/Shader/Streak.cginc)
  informed Marquee X's short and long horizontal streaks. Our Core Image mask
  checks eight directions around a highlight on a reduced copy, then isolates
  the brightest row. The blue streak goes over the colour grade before grain.
  [MIT licence](https://github.com/keijiro/KinoStreak/blob/master/LICENSE.txt).
- [Speak](https://github.com/amateurmenace/Speak) describes a negative and print
  response and colour differences in dye density. Those ideas informed the
  shared film curves.
  [MIT licence](https://github.com/amateurmenace/Speak/blob/main/LICENSE).
- [halation.py](https://github.com/farewell-ladmin/halation.py) compares the
  response around light sources in film scans. Nocturne meters the original
  before grading, then adds the warm return over the cool print so the grade
  cannot suppress its red edge. Check the rim against dusk blue as well as black.
- [Spektrafilm](https://github.com/andreavolpato/spektrafilm) separates the
  negative, print and scan. Its [diffusion model](https://github.com/andreavolpato/spektrafilm/blob/main/src/spektrafilm/model/diffusion.py)
  is useful for comparing narrow scatter and wider tails. Reverie S spreads
  highlights at two scales. Nocturne limits its red return to the darker
  side of bright edges. See the [darktable guide](https://darktable-org.github.io/dtdocs/en/module-reference/processing-modules/spektrafilm/).
  The project's GPL code and
  [CC BY-SA profile and LUT terms](https://github.com/andreavolpato/spektrafilm/blob/main/SPEKTRAFILM_LICENSE.txt)
  need separate review before importing anything.
- [Grainifier](https://github.com/grainifier/grainifier) and
  [SilverGrain](https://github.com/kjerk/silvergrain) are references for grain
  scale, tonal dependence and how frame size changes texture. Compare Ripcord 16R
  against a fine-grained portrait on the same output size. Keep the existing
  deterministic grain implementation for now.
- [Marc's Digicam Emulator](https://github.com/marc-gronenberg/marcs-digicam-emulator)
  helped identify useful comparisons for Spark. Inspect clipped-light edges,
  shadow noise and sharpening at native sensor resolution before enlargement.

## Verification still needed

Run [CameraPackTests](SnapshotDrawerTests/CameraPackTests.swift) and the
existing all-looks tests when the build machine is free. Use the synthetic
fixtures first. The existing opt-in export test accepts the IDs above through
`EXPORT_LOOK`. For comparisons, use the same unprocessed input for every camera.

Run `CameraUITests/testCinemaFlashSlidesAndFollowsTheOtherCameras` to check
tap, drag and flash state after swiping to Storybook 35 and back. The test
uses a disposable `-library` drawer. In this mode camera tuning lasts only for
the running app and the app skips Lock Screen handoff. Use a regular Debug
launch for persistence and Lock Screen checks.

Review the physical backs on narrow and wide phones and iPad. Check flash,
timer, swipe, recording with and without a mic, and return from the Lock Screen.
With the prototypes enabled in both targets, shelve a camera and adjust a
colour ruler in the bag. Start the Lock Screen camera and check both settings.
On a second attempt, swipe or hold the shutter immediately. A late reply
from the app should leave that choice alone. Unlock and check the saved print.
Reopen a disposable library without the pack arguments. Check the original,
applied look, badge, crop, individual export and photo strip. Measure live
frame time and memory before adding more bodies or promising release dates.
