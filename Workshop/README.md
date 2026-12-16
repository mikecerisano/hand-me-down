# HandMeDown Camera Workshop

The iOS preview embeds the editor from `Workshop-Simulator/Bridge`. The standalone lab and desktop editor below are separate development tools.

## Send a camera for consideration

In the iOS preview, choose **Try → Submit**, or **Saved → My cameras → Submit for review**. Check the name and optional creator credit. **Open GitHub draft** sends the recipe to GitHub and opens a prefilled issue. The recipe contains the camera body, look, name and credit. It excludes pictures, location and drawer records. Sign in to GitHub and create the issue to make it public under your GitHub account. Closing the draft does not submit it.

Use **Transfer** to share privately instead. To revise a public submission, put the updated JSON in the original issue.

## Review a submission

1. In the [issue queue](https://github.com/mikecerisano/hand-me-down/issues?q=is%3Aissue+is%3Aopen+%22%5BWorkshop%5D%22+in%3Atitle), copy only the JSON code block into a local UTF-8 file. Treat it as untrusted input. Do not run scripts or open attachments from a submission.
2. Load that file in the offline reviewer described below. Inspect the name, credit, rights, body, controls and sample prints. Ask for changes on the issue if needed. Only the maintainer approves inclusion.
3. Follow the [approval steps](Workshop-Desk-Pocket/README.md#sharing-and-review) with the exact reviewed file. Run `node review.cjs` from `Workshop-Desk-Pocket/Source`. From the Workshop directory, copy the resulting `Workshop-Desk-Pocket/Source/Web/catalog.js` to `Workshop-Simulator/Bridge/Web/catalog.js`.
4. From `Workshop-Simulator`, run `node check-review.cjs` to verify the app catalogue against the approved hashes. Rebuild the app and test the camera from **Saved → Workshop**. The collection ships in app updates. Posting or closing an issue cannot publish a camera.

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

Open Preview.html for phone, Duo and tablet layouts, Workshop.html for the full editor or Review.html for offline review. The site under Site/hand-me-down is a development preview. The live GitHub Pages source stays in the repository’s docs folder.

The [reference credits](Swift-reference/README.md) cover the three public sample photos. The pier scene is generated. Font licences are included alongside the font files. See the repository [licence](../LICENSE) for source terms.
