# App Store submission, version 1.0

Everything here describes the ten-camera store build: the `SnapshotDrawer` scheme, archived with Release settings. The twenty-camera beta must not be submitted.

The app facts were read from the source on December 22, 2026. They were not tried on a phone. Run `node Website/check-submission.cjs` before pasting anything. It fails if a label, a camera or a number here no longer matches the app, or if a field is too long. It cannot tell whether a sentence is true.

This folder is public. Phone numbers and passwords belong in App Store Connect only.

## Notes for App Review

Paste this into the notes field.

<!-- notes -->
```text
HandMeDown is a camera app. You shoot with old cameras drawn in 3D and your prints land in a drawer. There is no account or sign-in and nothing to buy.

TAKE A PICTURE
Allow Camera, then press the shutter on the camera's body. Swipe sideways for another camera. Hold the shutter to film. Tap the lens to turn the camera around. Microphone and Location are asked for later, over the live camera. Both are optional.

OPEN THE DRAWER
- iPhone: the camera is always sideways, on purpose, like a real one. Tap “DRAWER ›” on the right. Tap “‹ CAMERA” to go back.
- iPad: tap the DRAWER label under the camera.
- iPhone Duo: closed is the camera. Unfold it and the drawer appears. There is no button.

CAMERAS THAT TURN UP LATER
Three cameras are ready at the start: Pixie P80, FunSnap 27 and Popprint. Seven more turn up in the drawer, one for every 3 pictures. This is free and there is no other way to get them. When one is waiting it lies at the bottom of the drawer marked “WHAT'S THIS?”. Tap it, then “GOT IT”. To see all seven quickly, tap “+ FROM PHOTOS” in the drawer and choose 21 photos, then pick the cameras up one after another. “CAMERA BAG” (“BAG” on a narrow screen) says how many are still to come.

LOCK SCREEN
Open the app and allow Camera first. Then add the control named “HandMeDown” to the Lock Screen, Control Center or the Action button. It opens the camera while the phone is locked. Those pictures join the drawer after you unlock the phone and open the app. The drawer itself cannot be seen while locked.

WORKSHOP AND COMMUNITY CAMERAS
In the drawer, open “CAMERA BAG”. “+ WORKSHOP” lets you design a camera. “COMMUNITY” shows cameras other people designed. A design is a recipe: a name, an optional credit, the body, the look and settings. It never contains a photo or location.
- Nothing appears until a person has read and approved it. Designs are sent with “Submit for review”, with no account.
- Every community camera has a “Report” button, which flags it for another review and hides it on that device. We can remove a camera from the gallery at any time.
- There are no profiles, comments, messages or followers. People cannot contact each other.
- Contact details are on our support page: open “MORE” in the drawer, then “About”, then “GET HELP”.
The gallery may hold only a few cameras. It needs an internet connection. The rest of the app does not, apart from place names and iCloud.

PHOTOS, BACKUP AND DELETING
- Prints stay on the device unless someone saves, shares or backs them up.
- Backup is off until it is turned on. The drawer may offer it once. “MORE”, then “Backups & Photos”, has “Back up to iCloud”, which uses the person's own iCloud. It includes prints, videos and cameras they built. We cannot see it.
- Deleted prints stay in “Recently Deleted” for 30 days.
- If Location is allowed, Apple's service looks up the place name for the back of a print. Turning a print over can also suggest a short title. That is made on the device with Apple's own tools.
```

## Listing

<!-- name -->
```text
HandMeDown Cameras
```

Subtitle, up to 30 characters:

<!-- subtitle -->
```text
A junk drawer full of cameras
```

Promotional text, up to 170 characters. It can change without a new build:

<!-- promo -->
```text
Pick up a pink digicam, a disposable or an instant camera. Take a shot, then open the drawer and find your print.
```

Keywords, up to 100 characters:

<!-- keywords -->
```text
retro,digicam,film,disposable,camcorder,vintage,90s,y2k,instant,toy,grain,date stamp,photo
```

Description:

<!-- description -->
```text
A junk drawer full of old cameras, ready to shoot.

Pick one up, press the shutter and your print lands in the drawer. Each camera has its own body, controls and way of making a picture, with sounds from real cameras.

THREE TO START WITH
- Pixie P80: a pink digicam with bright colour and a hard little flash
- FunSnap 27: a disposable with warm film, grain and dark corners
- Popprint: square instant prints, creamy and a little faded

SEVEN MORE TURN UP
Keep taking pictures and more cameras appear in the drawer: Pocketron, Kestrel II, Bloop Jr., Argenta 2.0, TapeMate DV, Rhino WP and Vesper 35. All ten are free.

SHOOT
- The camera is ready when you open the app. No film to buy and no limit on shots.
- Hold the shutter to film.
- Add HandMeDown to your Lock Screen and shoot without unlocking.
- On iPhone Duo, close the phone and it's a camera. Open it and your prints are inside.

KEEP
- Every original is kept, so you can reprint a photo with another camera later.
- Write on a print, turn it over, star it or make a photo strip.
- Save to Photos when you like, or turn on backup to your own iCloud.

MAKE YOUR OWN
Move the shutter, change the finish and tune the film in the Workshop. Shoot with your camera, share it, or try one from the community. Every community camera is checked by a person before it appears.

No account, no ads and nothing to buy.

Needs iOS 27 or iPadOS 27.
```

| Field | Answer |
| --- | --- |
| Category | Photo & Video |
| Price | Free, with no in-app purchases in 1.0 |
| Support | https://handmedown.camera/support/ |
| Website | https://handmedown.camera/ |
| Privacy policy | https://handmedown.camera/privacy/ |

App Review opens the support page before release day, so deploy the current one before submitting. The home page and shared camera pages still offer the TestFlight beta, which is the only way to get the app until it is live. Swap those for the App Store link on release day.

## Age rating

Answer from Apple's [definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) and let App Store Connect work out the rating.

| Question | Answer | Why |
| --- | --- | --- |
| User-generated content | Yes | People see camera designs made by others, each approved first. |
| Social media | No, please confirm | There is no feed, like, comment or profile. The gallery does show how often a camera was added and can sort by it. |
| Messaging and chat | No | People cannot contact each other. |
| Unrestricted web access | No | The Workshop is a page inside the app that cannot browse. Help and privacy open in the browser. |
| Shared location | No | A place stays with the print. It leaves only in an original someone shares, saves or backs up. |
| Advertising | No | None. |
| Parental controls, age assurance | No | None. |
| Violence, sex, drugs, gambling, medical and the rest | None | Nothing of the kind is in the app. Submitted names and credits are read before they appear. |

## Screenshots to take

Use the Release build of the `SnapshotDrawer` scheme and never the beta. A Debug build can show all ten cameras at once and a pretend scene in the finder. The pictures in `docs/screenshots` are 1100 × 756 and too small.

Sizes from Apple's [list](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), read on December 22, 2026. Up to ten each, as JPEG or PNG with no transparency.

| Device | Pixels, sideways | Needed |
| --- | --- | --- |
| iPhone, 6.3 inch | 2622 × 1206 | Yes |
| iPhone, 6.9 inch | 2868 × 1320 | Yes, to be safe |
| iPad, 13 inch | 2752 × 2064 | Yes |
| iPhone Duo, closed | 2034 × 1398 | From April 2027 for apps built with the iOS 27.1 SDK. Worth having now. |
| iPhone Duo, open | 2853 × 2007 | Same |

Apple's page disagrees with itself about the large iPhone. Its summary asks only for the 6.3-inch size, but the 6.5-inch row says that set is required when there is no 6.9-inch one. Taking the 6.9-inch set covers both.

Take them in this order. Most people see only the first three.

1. **Pixie P80** with something bright in the finder. *A drawer full of old cameras.*
2. **The drawer** with a dozen or more prints from different cameras. *Every shot lands in the drawer.*
3. **FunSnap 27**, mid-wind. *Each one feels different.*
4. **One print in hand** with a caption. *Write on it. Turn it over.*
5. **Kestrel II** or **TapeMate DV**, found first by taking pictures. *More turn up as you shoot.*
6. **The Workshop** with a handmade camera. *Build your own.*
7. On iPhone Duo, the closed camera and the open drawer as a pair. *Close to shoot. Open to look.*

Use your own photos, or the public-domain ones in [CREDITS.md](CREDITS.md). Leave out the NASA portrait and anyone who has not agreed. In the Workshop picture, use a sample of your own, because the pier scene was made with AI.
