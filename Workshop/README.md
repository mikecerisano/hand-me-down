# HandMeDown Camera Workshop

The iOS preview embeds the editor from `Workshop-Simulator/Bridge`. The standalone lab and desktop editor below are separate development tools.

## Grain in the app and website Workshop

Under **Film → Grain**, tap a sample to select a texture. Tap the print to move the enlarged detail. Amount controls intensity, Size changes the scale of the clumps, and Roughness changes how strongly individual flecks stand out. Size and Roughness are relative to each style. Choosing another style resets both to zero. Selecting a new texture with Amount at zero starts at 35 so the effect is visible. Set Amount back to zero for a clean print.

Classic preserves the Workshop 3–5 rendering. Medium format, 35mm, 16mm and Super 8 progress from fine to coarse. Pushed emphasizes shadows. Silver adds crisp flecks and leaves the palette alone. Digital adds colour noise only on Colour film. These are visual interpretations of film and sensor characteristics.

New textures use `handmedown-workshop-6`. They keep the version 5 fields, including the original `grain` amount, and require `grainStyle`, `grainSize` and `roughness`. Both numeric adjustments must be integers from −100 through 100. Use `Recipe.withGrain` and `Recipe.check` in `Workshop-Simulator/Bridge/Web/recipe.js`. Classic needs no new fields. Older apps cannot open version 6 links or files. The standalone historical editors below retain their original formats.

The website, server previews and app editor use the rendering code in `Workshop-Simulator/Bridge/Web/look.js`. The native equivalent lives in `SnapshotDrawer/Workshop/WorkshopPrint.swift`. From `Workshop-Simulator`, run `node check-grain.cjs` for grey-card, cache and validation checks and `node check-colour.cjs --app` for native parity.

## Send a camera for consideration

In the [web Workshop](https://handmedown.camera/workshop/) choose **Transfer → Submit for review**. In the new app build, use **Try → Submit** or **Saved → My cameras → Submit for review**. If your build still offers a GitHub draft, save a file and use **Transfer → Receive** on the website.

Review the name and optional credit before submitting. Only the recipe goes to the private queue. Keep a copy of your design and check **Saved → Reviews** on the same device and browser or in the same app. Clearing storage can erase these receipts. To respond to feedback, edit the design and submit the revision. For private sharing, use Transfer.

## Review a submission

Use the [review desk](https://handmedown.camera/admin/) to inspect the body, controls, credit, rights and sample output. Approve to publish the exact design to the [gallery](https://handmedown.camera/community/) and compatible apps. Return a design with feedback to request changes. The Flagged tab lets a reviewer clear a report or remove a camera with a reason. Removing a gallery entry leaves local copies in people's bags. See the [site notes](../Website/README.md) for operations.

## Older GitHub submissions and bundled starters

1. In the [issue queue](https://github.com/mikecerisano/hand-me-down/issues?q=is%3Aissue+is%3Aopen+%22%5BWorkshop%5D%22+in%3Atitle), copy only the JSON code block into a local UTF-8 file. Treat it as untrusted input. Do not run scripts or open attachments from a submission.
2. Load that file in the offline reviewer described below. Inspect the name, credit, rights, body, controls and sample prints. Ask for changes on the issue if needed. Only the maintainer approves inclusion.
3. Follow the [approval steps](Workshop-Desk-Pocket/README.md#sharing-and-review) with the exact reviewed file. Run `node review.cjs` from `Workshop-Desk-Pocket/Source`. From the Workshop directory, copy the resulting `Workshop-Desk-Pocket/Source/Web/catalog.js` to `Workshop-Simulator/Bridge/Web/catalog.js`.
4. From `Workshop-Simulator`, run `node check-review.cjs` to verify the app catalogue against the approved hashes. Rebuild the app and test the camera from **Saved → Gallery**. The starter collection ships in app updates. Posting or closing an issue cannot publish a camera.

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
