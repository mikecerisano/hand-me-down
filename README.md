<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/icon/handmedown-dark.png">
  <img src="docs/icon/handmedown.png" width="88" alt="HandMeDown app icon">
</picture>

# HandMeDown Cameras

I forgot to pack my little digicam for a trip. I had a perfectly good camera on my phone, but I missed the one I’d left at home. So I made a whole junk drawer full of them.

**[Join the free TestFlight beta](https://testflight.apple.com/join/16udURQ9)** · [Website](https://handmedown.camera/) · [Build a camera](https://handmedown.camera/workshop/) · [Community gallery](https://handmedown.camera/community/)

The beta includes **20 cameras** for iPhone and iPad. Requires iOS 27 or iPadOS 27 or later.

| Pick a camera | Open the drawer |
|---|---|
| ![Pixie P80 with a cat in the viewfinder](docs/screenshots/pink-compact.jpg) | ![A drawer full of prints](docs/screenshots/drawer.jpg) |

On **iPhone Duo**, hand someone the closed phone. Let them swipe through the cameras, pick one and take a picture. Then tell them to open it. Their print slides out.

Each camera has its own 3D body, controls, sounds and way of making a picture. Wind the disposable, zoom in with the camcorder or point Marquee X at a streetlight and watch a blue streak run across the viewfinder.

## Make your own camera

[![Gumdrop, a pink toy camera with a purple shutter on the left](Workshop/Workshop-Desk-Pocket/Site/hand-me-down/workbench/gumdrop.webp)](https://handmedown.camera/workshop/#try=gumdrop)

[Open Gumdrop in the Workshop](https://handmedown.camera/workshop/#try=gumdrop) and move the shutter to the other side. Change the finish, try Super 8 grain or give the highlights a red glow. You can build in the app or in a browser.

- **Shoot with it.** In the app, tap **Try** for a live viewfinder. Save the camera to your bag to keep it handy.
- **Take it with you.** Save a recipe file from the web editor to keep your camera for good. Open it on your phone or send a friend a camera link.
- **Share it with everyone.** Submit your design for review. Approved cameras appear in the [community gallery](https://handmedown.camera/community/), where anyone can try them or make a variation. No GitHub account needed.

[Workshop guide and recipe formats](Workshop/README.md)

## One photo, four cameras

| Pixie P80 | FunSnap 27 | Pocketron | Kestrel II |
|---|---|---|---|
| ![Bright digital colour](docs/examples/pink-compact.jpg) | ![Warm disposable film](docs/examples/disposable.jpg) | ![Four shades of green](docs/examples/flip-phone.jpg) | ![Black-and-white film](docs/examples/bw-rangefinder.jpg) |

HandMeDown keeps the original. Pick up a print to add a caption, adjust it or reprint it with another camera. Select a few favourites to share as a photo strip, or use **Save Unfiltered** to send JPEG copies to Photos. The original files stay in HandMeDown.

<details>
<summary>See a print up close and try another look</summary>

| A print in hand | Reprinting with another camera |
|---|---|
| ![Viewing a print](docs/screenshots/view.jpg) | ![Changing the look of a print](docs/screenshots/edit.jpg) |

</details>

## In the camera bag

These are all fictional cameras. The years are the eras they’re meant to feel like.

| Original ten | Year | What to expect |
|---|---|---|
| Pixie P80 | 2008 | Pink compact digicam with a hard little flash |
| Argenta 2.0 | 2002 | Two-megapixel silver brick with cool, soft colour |
| FunSnap 27 | 1996 | Drugstore disposable with warm grain and dark corners |
| Popprint | 1999 | Square instant prints faded by the sun |
| Pocketron | 2001 | Big dots in four shades of green |
| TapeMate DV | 2001 | Tape camcorder with soft scan lines |
| Bloop Jr. | 2006 | Kids’ toy camera with loud colours and chunky pixels |
| Kestrel II | 1957 | Black-and-white rangefinder |
| Rhino WP | 2009 | Rugged compact with punchy holiday colour |
| Vesper 35 | 1994 | Pocket 35 mm camera with golden tones |

| Extra cameras in the beta | Year | What to expect |
|---|---|---|
| Marquee X | 2007 | Wide 2.39:1 frame and blue anamorphic flares |
| Storybook 35 | 1965 | Warm pastels, pale blacks and fine grain |
| Nocturne 500T | 1998 | Cool night film with red halos around lamps |
| Reverie S | 1978 | Soft light spilling over bright edges |
| Ripcord 16R | 1972 | Coarse 16 mm grain and restless movie frames |
| Sitter 400 | 1998 | Portrait film with gentle highlights and muted greens |
| Spark S3 | 2003 | Icy flash and tiny four-point stars |
| Attic 36 | 1983 | Expired film with colour drifting at the edges |
| Peel 88 | 1971 | Cool square prints with soft, uneven corners |
| Ember | 1991 | Crimson leaves and deep blue skies |

<details>
<summary>See the original ten camera bodies</summary>

| | |
|---|---|
| ![Pixie P80](docs/screenshots/pink-compact.jpg) | ![Bloop Jr.](docs/screenshots/toy.jpg) |
| ![TapeMate DV](docs/screenshots/camcorder.jpg) | ![Vesper 35](docs/screenshots/superzoom.jpg) |
| ![FunSnap 27](docs/screenshots/disposable.jpg) | ![Popprint](docs/screenshots/instant.jpg) |
| ![Pocketron](docs/screenshots/flip-phone.jpg) | ![Kestrel II](docs/screenshots/bw-rangefinder.jpg) |
| ![Argenta 2.0](docs/screenshots/silver-brick.jpg) | ![Rhino WP](docs/screenshots/tough.jpg) |

</details>

## Build it yourself

You’ll need Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Python 3. XcodeGen assembles the embedded Workshop before it generates the project.

```sh
xcodegen generate
open SnapshotDrawer.xcodeproj
```

Choose **HandMeDown-AllCameras** to run the full beta lineup, or **SnapshotDrawer** for the standard build and tests. To run on a device, set your development team and unique bundle identifiers for the app and its extensions. [The test script](scripts/test.sh) expects a simulator named `Duo`.

Explore the [3D bodies](SnapshotDrawer/Camera3D), [photo processing](SnapshotDrawer/Looks), [native Workshop](SnapshotDrawer/Workshop), [browser editor](Workshop/Workshop-Simulator/Bridge/Web) and [website](Website/README.md).

## Privacy

HandMeDown works without an account. Your drawer lives on your device. If you enable location, the app can send coordinates to Apple to look up a place name for the back of a print.

Submitting a camera sends its recipe and optional credit for review. Your photos stay out of the recipe. The gallery counts camera adds and downloads, and the website counts visits, page views and TestFlight clicks. [Read the privacy details](https://handmedown.camera/privacy/).

## Credits and licence

Copyright © 2026 Michael Cerisano. The source code is open source under the [GNU General Public License v3.0 only](LICENSE) (`GPL-3.0-only`).

The sound recordings and sample photos listed in [the credits](docs/CREDITS.md) are CC0.
