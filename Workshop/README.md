# HandMeDown Camera Workshop

The iOS preview embeds the editor from `Workshop-Simulator/Bridge`. The standalone lab and desktop editor below are separate development tools.

## Darkroom

In **Film → Darkroom**, choose a stock and printing paper, then try the same scene on the Proof Roll. Try Portrait with Matte for softer highlights, Tungsten with warm lights and cool shadows, or Chrome with Gloss for stronger contrast. With Silver or Sepia, choose a monochrome filter. A red filter brightens reds and darkens blue sky. These are original visual interpretations, with no manufacturer profiles or matching claims.

The three colour brightness sliders target pixels where that channel dominates. They can affect clothing and skin as well as the background. Split toning is active on Colour only. Toe changes the low end of the tone curve. Roll-off softens the brightest values. Pull / push changes contrast. Grain bias shifts texture toward shadows or highlights and requires a nonzero grain amount. Previously clipped detail cannot be restored by the curves.

Opening the disclosure leaves the camera unchanged. Making a Darkroom adjustment creates a `handmedown-workshop-7` recipe. `Recipe.withDarkroom` adds all settings and `Recipe.check` validates them. Use `Recipe.darkSchema` for the structural contract. Format 7 supports either Classic grain or the complete version 6 grain triplet. Reset Darkroom returns to version 5 or 6 without losing the hardware or grain. Older apps cannot read version 7. Keep the app and website versions of the editor in sync. The standalone historical prototype does not include Darkroom.

### Capture and output

After saving a camera, **Camera Bag → Handmade → Prefer RAW** enables Bayer RAW for both Try and carried handmade cameras on this device. The default is off. Recipes cannot set it. A supported unzoomed rear camera in good light with flash off can capture one larger DNG. Other cases use HEIC. There is no second simultaneous processed file. This does not change video, built-in cameras or Lock Screen capture.

The app develops a DNG using Core Image and a recent finder reading when available. Recipe processing still takes display-referred sRGB pixels. Finished handmade exports process original detail at a 3,000-pixel long edge. Flare detection, diffusion and texture stay at the 1,000-pixel reference scale and are interpolated onto that detail. Small previews and proofs remain bounded. Re-exporting an old print can show more detail. The saved recipe and original file are unchanged.

Run `node check-darkroom.cjs` and `node check-colour.cjs --app` in `Workshop-Simulator` for synthetic proofs. Run the root Workshop tests for DNG storage, relaunch and export. See [image research and reuse decisions](IMAGE-RESEARCH.md) for project sources, licensing and physical camera checks.

## Grain in the app and website Workshop

Under **Film → Grain**, tap a sample to select a texture. Tap the print to move the enlarged detail. Amount controls intensity, Size changes the scale of the clumps, and Roughness changes how strongly individual flecks stand out. Size and Roughness are relative to each style. Choosing another style resets both to zero. Selecting a new texture with Amount at zero starts at 35 so the effect is visible. Set Amount back to zero for a clean print.

Classic preserves the Workshop 3–5 rendering. Medium format, 35mm, 16mm and Super 8 progress from fine to coarse. Pushed emphasizes shadows. Silver adds crisp flecks and leaves the palette alone. Digital adds colour noise only on Colour film. These are visual interpretations of film and sensor characteristics.

New textures use `handmedown-workshop-6`. They keep the version 5 fields, including the original `grain` amount, and require `grainStyle`, `grainSize` and `roughness`. Both numeric adjustments must be integers from −100 through 100. Use `Recipe.withGrain` and `Recipe.check` in `Workshop-Simulator/Bridge/Web/recipe.js`. Classic needs no new fields. Older apps cannot open version 6 links or files. The standalone historical editors below retain their original formats.

The website, server previews and app editor use the rendering code in `Workshop-Simulator/Bridge/Web/look.js`. The native equivalent lives in `SnapshotDrawer/Workshop/WorkshopPrint.swift`. From `Workshop-Simulator`, run `node check-grain.cjs` for grey-card, cache and validation checks and `node check-colour.cjs --app` for native parity.

## Find community cameras

In **Parts**, drag anywhere on a part to move it. Yellow guides show when its center lines up with another part or the camera body. Turn off **Snap to centers** to place parts freely. Use **Part size** to resize and **Fine position** to nudge. Pinch and pan still work on the print.

Open **Camera Bag → Community** in the app. Try a camera live, add it to your bag, or tap the camera to edit a copy. Closing the gallery takes you back to the bag. While editing, **My Cameras → Gallery** opens the same collection. You can also [browse on the web](https://handmedown.camera/community/).

**Add to bag** puts the saved camera in your hand. It is also in **Try**, where pressing REC offers to add the camera and pick it up, because only a carried camera films. If the bag already has a camera with the same name, choose **Replace** or **Keep both**. A replacement keeps the old one's place in the row and goes straight in your hand, even if the old one was on the shelf. Prints never change. Close the Duo or return to the camera and swipe between your designs and the included cameras. Previously saved designs join automatically, with the newest one a swipe right from Pixie when both are carried. Under **Handmade**, tap **Use** to pick one directly, **Shelve** to hide it from swipes, or **Carry** to bring it back. Tapping the artwork opens the Workshop. Drafts and temporary **Try** sessions stay out of the rotation. The separate Lock Screen extension uses a built-in camera.

**Report** sends a camera for another check and hides it on that device. **Show hidden cameras** at the end of the gallery brings it back.

## Send a camera to a friend

In the app, choose **Recipe → Share recipe**, or **Files → Transfer → Share camera**. It sends a picture and a link. The design sits after the `#` of the link, so the website never receives it. The page shows the camera, and on an iPhone or iPad offers **Open in HandMeDown**, which uses `handmedown://workshop#camera=…`. Older betas open without the camera. **Save recipe** still makes a file.

## Send a camera for consideration

In the app editor, tap **Submit** (or **Submit to gallery** on wider screens). Check the name and optional credit before you confirm with **Submit camera**. **Add to bag** keeps a local copy. Sharing a recipe file privately also skips submission.

In earlier app builds, use **Try → Submit** or **Saved → My cameras → Submit for review**. In the [web Workshop](https://handmedown.camera/workshop/) choose **Transfer → Submit for review**.

Only the recipe goes to the private queue. Keep a copy of your design and check **My Cameras → Reviews** in the app or **Saved → Reviews** in the same browser on the web. Clearing storage can erase these receipts. To respond to feedback, edit the design and submit the revision.

## Review a submission

Use the [review desk](https://handmedown.camera/admin/) to inspect the body, controls, credit, rights and sample output. Approve to publish the exact design to the [gallery](https://handmedown.camera/community/) and compatible apps. Return a design with feedback to request changes. The Flagged tab lets a reviewer clear a report or remove a camera with a reason. Removing a gallery entry leaves local copies in people's bags. See the [site notes](../Website/README.md) for operations.

## Older GitHub submissions and bundled starters

1. In the [issue queue](https://github.com/mikecerisano/hand-me-down/issues?q=is%3Aissue+is%3Aopen+%22%5BWorkshop%5D%22+in%3Atitle), copy only the JSON code block into a local UTF-8 file. Treat it as untrusted input. Do not run scripts or open attachments from a submission.
2. Load that file in the offline reviewer described below. Inspect the name, credit, rights, body, controls and sample prints. Ask for changes on the issue if needed. Only the maintainer approves inclusion.
3. Follow the [approval steps](Workshop-Desk-Pocket/README.md#sharing-and-review) with the exact reviewed file. Run `node review.cjs` from `Workshop-Desk-Pocket/Source`. From the Workshop directory, copy the resulting `Workshop-Desk-Pocket/Source/Web/catalog.js` to `Workshop-Simulator/Bridge/Web/catalog.js`.
4. From `Workshop-Simulator`, run `node check-review.cjs` to verify the app catalogue against the approved hashes. Test the example through its existing recipe link. Bundled examples remain available to people with saved copies or links. The community gallery shows only approved submissions from the review desk.

## Check the app editor

From `Workshop-Simulator`, run `python3 Bridge/assemble.py --app` and `python3 ../Workshop-Desk-Pocket/Source/Web/bundle.py`, then `node check-editor.cjs`. It opens the assembled pages in headless Chrome with a stand-in for the app. It uses no network and no simulator. `verify-local.sh` does all of this too when Chrome is installed.

## Development tools

- [Web and Mac editor](Workshop-Desk-Pocket) includes the body designer, recipe format, film controls, example cameras, offline reviewer and a static site preview.
- [iOS lab](Workshop-Simulator) contains a separate app snapshot with a dedicated bundle identifier, the native camera bridge, and tests. Read the [readiness notes](Workshop-Simulator/Checks/Readiness.md) before testing.
- [Swift reference](Swift-reference) contains the earlier version 3 renderer, command-line tool and comparison fixtures. Use the current validators in the editor for newer designs.

## Preview the web editor

From this directory, with Python 3 installed, run

    cd Workshop-Desk-Pocket
    mkdir -p Checks
    python3 Source/Web/bundle.py
    python3 Source/Web/site.py
    cp Source/Web/Workshop.html .
    cp Source/Web/Review.html .

Open Preview.html for phone, Duo and tablet layouts, Workshop.html for the full editor or Review.html for offline review. The site under Site/hand-me-down is a development preview. The public site builds from Website. The docs homepage forwards old links.

The [reference credits](Swift-reference/README.md) cover the three public sample photos. The pier scene is generated. Font licences are included alongside the font files. See the repository [licence](../LICENSE) for source terms.
