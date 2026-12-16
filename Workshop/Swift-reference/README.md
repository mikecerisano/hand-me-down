# Workshop 3 · Swift reference

An offline prototype for reviewing a submitted HandMeDown recipe before merging it. No site, app integration, install flow, directory service or network access is needed. Only a validated recipe selects the treatment. The Swift tool does not run contributor code.

## Review a camera

Use the 3 sample prints under Samples or render another recipe in Terminal. The build command prints the path of a new disposable executable. Run from the unpacked folder on macOS with Xcode.

```sh
tool=$(/bin/bash build-cli.sh)
"$tool" examples/night-shift.json images/neon.jpg trial.png
```

The tool accepts a Workshop 3 JSON recipe, a local photograph readable by ImageIO and a fresh PNG path. The output is 1000 pixels wide and 750, 1000 or 418 pixels tall. Each picture is oriented, centre cropped and flattened over white before processing. Existing output files are preserved. Older Workshop 2 recipes need conversion in the Workshop. Body paint, name and decorative choices are validated but only the framing and film controls affect the print.

Read the JSON and check the recipe name, attribution and provenance before accepting it. Try multiple lighting conditions. For an initial comparison, keep the same photographs for each submission. No real photo library is needed. Only the local source files in this kit have been tested.

## Reproduce the checks

The included scripts leave results in new folders. The colour tests also require Node 20 and Python 3. No npm dependencies.

```sh
/bin/bash run.sh
tool=$(/bin/bash build-cli.sh)
/bin/bash Tests/cli.sh "$tool"
```

Open Recipe-proofs.html after running the checks. The page uses a frozen copy of the Workshop 3 JavaScript renderer on the same input as Swift. It compares every byte with the stored Swift output for the three sample recipes before drawing the selected view. The comparison is independent of the command-line tool's separate image decoder. Original shows the cropped, unfiltered input.

## What was verified on 15 December 2026

- Swift 6 compiled with warnings treated as errors on macOS. The recipe and print types also typechecked against the iOS 27 SDK for arm64.
- All 112 reference comparisons matched exactly across 6,856,508 pixels. This includes the Workshop’s 140 existing colour references, narrow and single-pixel edge cases, random settings, slider extremes, monochrome, sepia and all three photo sizes. Chrome matched the three Swift example outputs using the same prepared RGBA bytes.
- 118 unsupported or invalid inputs and five malformed frames were rejected. The native reader caps JSON at 8192 bytes and input frames at 1000 × 1000. V3 recipes require every field. It rejects unknown keys, out-of-range controls and Boolean values in numeric fields. JSON parsing uses Foundation. The name, size and version checks are for this native review tool. This is not a full audit of arbitrary community submissions.
- The CLI rendered three PNGs, confirmed deterministic output on repeat, preserved a pre-existing destination, rejected a malformed recipe and rejected a non-image. These PNGs held sRGB and generated dimension tags. The metadata check is deliberately specific to the local ImageIO encoder.
- The tests compare rendering after input preparation. Differences in JPEG decoding, colour profiles, browser canvas scaling and source cropping can still affect an independently loaded photo. This CPU reference has not been benchmarked for live capture, full-resolution printing or video. No physical device test or app build was run.

## Implementation

WorkshopRecipe.swift validates the versioned data. WorkshopPrint.swift prepares masks once per framed image, reusing them across changes. It matches the browser's sRGB transfer tables, linear exposure, highlight shoulder, shadow and highlight shaping, colour gamut compression, two light scatter scales, deterministic correlated grain, vignette and final byte rounding. Treat this version as a reference when implementing a faster renderer. Keep its behaviour stable for saved recipes. A new treatment should get a new format version and its own examples.

The Web files are copies of the existing Workshop 3 renderer and recipe definition. Tests/rgb-patches.json is its existing reference set. For future edits, synchronise these from Workshop 3 and keep the original test outputs for comparison.

## Photos

These public reference images were cropped and processed for the sample proofs. No endorsement is implied.

- [Leland D. Melvin with Jake and Scout](https://commons.wikimedia.org/wiki/File:NASA_astronaut_Leland_D._Melvin_with_his_dogs_Jake_and_Scout.jpg) by NASA, public domain
- [Interior of an English pub](https://commons.wikimedia.org/wiki/File:Interior_of_an_English_pub.jpg) by 55belgianbeerfan, CC0
- [Neon signs in Dotonbori at night](https://commons.wikimedia.org/wiki/File:Neon_signs_in_Dotonbori_at_night%2C16th_August_2014_%283%29.JPG) by Tokumeigakarinoaoshima, CC0
