# Hand-Me-Down Cameras

A camera app that turns your iPhone into the cameras from the junk drawer: a pink 2008 point-and-shoot, a
disposable, an instant camera, a kids' toy camera, a tape camcorder and more. Each one is a 3D body you
hold and press, with its own lens, sensor or film, flash, sounds and quirks. Pictures land in a drawer of
prints you can pick up, caption, re-print as another camera, and save.

Free. Made for iPhone Duo (closed, it is the camera; open, it is the drawer) and works on any iPhone.

**[Get the beta on TestFlight](https://testflight.apple.com/join/16udURQ9)** · [Website](https://handmedown.camera/)

| | |
|---|---|
| ![Pixie P80](docs/screenshots/pink-compact.jpg) | ![Bloop Jr.](docs/screenshots/toy.jpg) |
| ![TapeMate DV](docs/screenshots/camcorder.jpg) | ![Vesper 35](docs/screenshots/superzoom.jpg) |
| ![FunSnap 27](docs/screenshots/disposable.jpg) | ![Popprint](docs/screenshots/instant.jpg) |
| ![Pocketron](docs/screenshots/flip-phone.jpg) | ![Kestrel II](docs/screenshots/bw-rangefinder.jpg) |
| ![Argenta 2.0](docs/screenshots/silver-brick.jpg) | ![Rhino WP](docs/screenshots/tough.jpg) |

One photo, as four of the cameras take it (Pixie P80, FunSnap 27, Pocketron, Kestrel II):

| | | | |
|---|---|---|---|
| ![Pixie P80](docs/examples/pink-compact.jpg) | ![FunSnap 27](docs/examples/disposable.jpg) | ![Pocketron](docs/examples/flip-phone.jpg) | ![Kestrel II](docs/examples/bw-rangefinder.jpg) |

The drawer, a print in hand, and re-printing it as another camera:

![The drawer](docs/screenshots/drawer.jpg)

| | |
|---|---|
| ![A print in hand](docs/screenshots/view.jpg) | ![Re-printing as another camera](docs/screenshots/edit.jpg) |

## The cameras

| Camera | Year | What it is |
|---|---|---|
| Pixie P80 | 2008 | Pink compact digital with a hard little flash |
| Argenta 2.0 | 2002 | Two-megapixel silver brick |
| FunSnap 27 | 1996 | Drugstore disposable |
| Popprint | 1999 | Instant film |
| Pocketron | 2001 | Four-shade handheld camera |
| TapeMate DV | 2001 | Tape camcorder |
| Bloop Jr. | 2006 | Kids' toy camera |
| Kestrel II | 1957 | Black-and-white rangefinder |
| Rhino WP | 2009 | Rugged waterproof compact |
| Vesper 35 | 1994 | Pocket 35mm film camera |

You start with a few; the rest turn up as you shoot. All of them are invented: none is a real product.

## How the looks are made

Every look is built from how that kind of camera actually made a picture (lens, sensor or film, in-camera
processing), not a filter laid on top. Your original is always kept, so any picture can be re-printed as
another camera or put back as shot. The code is in `SnapshotDrawer/Looks`.

## Building

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
open SnapshotDrawer.xcodeproj
```

Set your own development team and bundle identifier to run on a device. `scripts/test.sh` runs the tests.

## Privacy

No account required. Pictures stay on your device unless you choose to save or share them. If you allow location, HandMeDown can ask Apple to look up a place name.

The optional [Workshop](Workshop/README.md) sends submitted designs and credits for private review. Browsing the community gallery loads approved recipes. Adding a community camera or requesting a recipe download contributes to approximate public totals for that camera. See [privacy](https://handmedown.camera/privacy/) for details.

## Credits and licence

Every sound is a real recording of the real thing, all CC0: see [docs/CREDITS.md](docs/CREDITS.md).

Copyright © 2026 Michael Cerisano. The source code is licensed under the
[GNU General Public License v3.0 only](LICENSE) (`GPL-3.0-only`). You can use,
modify, and share the code under the terms of that license.

The sounds and sample photos listed in [docs/CREDITS.md](docs/CREDITS.md)
remain CC0.
