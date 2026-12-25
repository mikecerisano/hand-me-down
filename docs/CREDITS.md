# Sound credits

Every sound in the app is cut from a real recording of the real thing, trimmed and made quieter. Nothing was synthesised.
All are CC0 (public domain dedication), so none requires a credit; they are listed so their origin is on record.

The Freesound recordings were taken on 3 December 2026 from each sound's public high-quality preview (MP3), with the
licence checked on the sound's own page. The originals, at full quality, need a Freesound login.

| File in the app | Recording | Author | Source | Licence |
|---|---|---|---|---|
| `shutter-digital.wav` | "Canon Powershot A480 AiAF - Shutter sound" | JIM46_PLAYER.TXT | freesound.org/s/738231 | CC0 |
| `button-click.wav` | "Canon Powershot A480 AiAF - Button click" | JIM46_PLAYER.TXT | freesound.org/s/738232 | CC0 |
| `lens-open.wav` | "Canon Powershot A480 AiAF - Lens opening" | JIM46_PLAYER.TXT | freesound.org/s/738233 | CC0 |
| `zoom-motor.wav` (and `-low`, `-high`, `-tape`: the same recording at other speeds) | "Canon Powershot A480 AiAF - Zoom in" | JIM46_PLAYER.TXT | freesound.org/s/738236 | CC0 |
| `shutter-plastic.wav` | "Disposable_camera_shutter.aif" | tmkappelt | freesound.org/s/85675 | CC0 |
| `wind-click.wav` | "Disposable_camera_wind.aif" (one stroke) | tmkappelt | freesound.org/s/85676 | CC0 |
| `instant-eject.wav` | "polaroid_600.wav" | tomschuetz | freesound.org/s/331709 | CC0 |
| `shutter-motor.wav` | "35mm Film Camera Shutter With Motorised Winder (3)" (preview taken 4 December 2026) | Fission9 | freesound.org/s/693869 | CC0 |
| `timer-beep.wav` | "DSLR Beep" | qubodup | freesound.org/s/740670 | CC0 |
| `drawer-open.wav` | "Drawer Opening & Closing" (the opening) | quantumriver | freesound.org/s/552153 | CC0 |
| `print-pick.wav` | "55_Coger_Foto.wav (Sliding Paper)" | Atrius1 | freesound.org/s/470189 | CC0 |
| `thermal-print.wav` | "Thermal Receipt Print & Cut" | twisterad3 | freesound.org/s/413838 | CC0 |
| `sticker-press.wav` | "STICKIT.wav" | JeroenWals | freesound.org/s/582469 | CC0 |
| `print-deal.wav` | "Playing Card Deal Variation 1" | el_boss | freesound.org/s/571577 | CC0 |
| `tray-slosh.wav` | "Slosh A.wav" | samuelcable | freesound.org/s/393494 | CC0 |
| `pen-write.wav` | "Scribble_short.wav" | waldram | freesound.org/s/257518 | CC0 |
| `shutter-phone.wav`, `shutter-camcorder.wav` | "Camera focus.oga" mixed with "261007 polecatz camera-canon-5d-iii.wav", re-pitched and filtered | Lycopene579, Polecatz | Wikimedia Commons | CC0 |

Starting and stopping a video uses the phone's own system sounds.

## Sample photos

The pictures in the website's screenshots and examples are public-domain (CC0) photographs from Wikimedia Commons,
run through the app's cameras:

- "Tabby cat in Christmas tree" by Mikael Häggström, M.D., CC0
- "Golden Retrievers in back of a truck" by Kurt Kaiser, CC0
- "Birthday cake with seven candles" by Jeevan Singla, CC0
- "Dusty pink car at night in Yucca Valley, California - 51419816495" by ~filth~filler~, CC0
- "Ice cream waffle cone" by MarkBuckawicki, CC0
- "Summer Is Coming (157859503)" by Mike Rodriguez, CC0
- "Neon signs in Dotonbori at night,16th August 2014 (3)" by Tokumeigakarinoaoshima, CC0
- "Happy birthday candles (Unsplash)" by Stephanie McCabe stephaniemccabe, CC0

## Film engine

The order of the stages in `Looks/Film.swift` (light coming back off the film base, layers holding each other
back, grain in the negative, a print on paper) was learned from two open source projects. None of their code or
film profiles is used here; the film's numbers are our own.

- Fotufilm by MUAStudio Inc., https://fotufilm.com, Apache-2.0
- spektrafilm by Andrea Volpato, https://github.com/andreavolpato/spektrafilm, GPL-3.0

Evening out sensor noise by a photo's own noise profile (`Looks/SensorNoise.swift`) follows the idea behind darktable's
"denoise (profiled)". None of its code is used here.

- darktable, https://www.darktable.org, GPL-3.0
