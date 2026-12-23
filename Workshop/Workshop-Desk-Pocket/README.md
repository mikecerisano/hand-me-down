# Camera Workshop · Pocket edition

Open Preview.html to try the editor in a resizable frame. Switch between iPhone, open Duo and iPad, then rotate. Resizing keeps the current edit. This checks layout and cannot reproduce device performance or safe areas.

For the website, open Site/hand-me-down/index.html and choose Workshop, then Build a camera. That opens Gumdrop with the shutter selected. On disk it loads the bundled editor. Over HTTP the page loads the proof photographs on demand.

Open Camera Workshop.app on Apple silicon, or open Workshop.html in a modern browser. Both are self-contained. The Mac app uses a local bag. Older versions skip unfamiliar recipes. The browser keeps the camera on your bench and brings it back after a reload. The bag in this offline copy lasts for the page session. Use Save recipe for a lasting copy. The phone layout is a responsive web prototype. No iOS installation or public upload is included.

## Try it

1. Choose My bag → Workshop → Pier 88. That example starts with a blue horizontal flare on a cinema camera. Also try Breakwater, Gumdrop, Belmont and Tape Deck. The original three examples are still there.
2. In Lens, switch between Off, Blue, Amber and White. Strength controls the energy and Length controls the reach. The image must have distinct bright points. Test against the pier bulbs, then try your own photograph. Monochrome film produces neutral streaks. Halation is separate. Its close-up only varies halation.
3. On a narrow screen, tap the body or Edit parts. Use 2× detail to reach small hardware, Fit camera to pull back and Done to return to the tabs. Drag a part, pull its bottom-right dot, pinch it or use the size slider. The part menu selects pieces that are too small to tap. Switch from Spare parts to Layouts for a different starting arrangement. On desktop the arrow keys move a selected part and + or - changes size while the camera has focus.
4. Selecting a body style switches the default arrangement when starting from a standard layout. After manual changes it keeps the custom arrangement. Pick a matching layout under Parts to reset it. Select the finder for shape controls. Match print to finder opts into the new crop.
5. Film and Lens show the print directly. Enlarge gives it extra room. Turn sideways to work with the drawer alongside it. Show original compares the unprocessed crop. The Proof roll on the camera tab includes the pier and three real reference photographs. On the Mac it compares the browser and Swift print bytes.
6. Use Files on the phone for Open recipe and Save recipe. In the desktop window they are in the top bar. Only the recipe travels with a camera. The movable shutter demonstrates shooting with a sample photo. The other hardware is visual.

The editor offers eight body styles, 11 arrangements and 34 types of part. One body can have 2–24 pieces, subject to available space, including one finder and shutter. Screws and rivets may repeat. Keep room for fingers. The software checks artwork bounds and overlaps, not iPhone hit targets for future controls.

## Taking a recipe to another device

Use Transfer on the desktop or Files → Transfer on a phone. Save a JSON file or copy the text. Use Transfer → Receive in another copy of Workshop. Inspect the camera, apply it, then use Undo to restore the previous design. A recipe is limited to 8 KB. It includes the camera name, creator credit, body and look. It excludes the underlying photo.

Over HTTP or HTTPS the web edition can also put the recipe in the fragment of a link. The receiving device needs access to the same website. Localhost links only work on the same host. Anyone with a link can read the credit. Native file sharing requires a supporting browser. The standalone HTML and Mac build offer file and text transfer without a public host.

## Sharing and review

Prepare submission in My bag exports a camera. The optional creator credit is visible in the confirmation. Open the JSON in Review.html in a browser with Web Crypto. Review the credit and rights separately. Return for changes exports an unsigned feedback file with a reason. The maker can open that file in Workshop to revise the design. The reason is left out of the next camera export.

Approval creates a proposed hash record only. Only the maintainer should update Source/examples/approved.json with the matching file at Source/examples/<slug>.json and a unique workshop ID. For updates replace the prior record and increment the revision. Run node review.cjs from Source before rebuilding. The eight local examples are illustrative. No remote inbox, automatic messages, public directory or distribution is connected.

## Implementation and checks

Workshop 5 stores the flare style, strength, span, body and geometry. Previous recipes can be opened, with version 2 using Versions to upgrade. Keep the originals for older readers. The schema describes the structure. Recipe.check and Swift also validate dimensions, uniqueness, margins and clearance. New hardware requires both validators and artwork. After changing dimensions run node sync.cjs and regenerate schema.json from Web/recipe.js.

The flare is a Workshop implementation inspired by Marquee X. It isolates small bright connected regions from the ungraded crop, ranks up to 18 emitters, then adds horizontal falloff over the grade. It is a creative simulation. The Swift reference and front end operate on the same 1,000-pixel-wide sRGB crop. Neither is the shipping iOS pipeline.

Run the [preview setup](../README.md) first. Run these commands individually from Source.

    python3 Web/bundle.py
    python3 Web/site.py
    node Tests/tablet.cjs
    node Tests/perf.cjs
    env SLOW=1 node Tests/perf.cjs
    /usr/bin/python3 Tests/site.py
    node Tests/light.cjs
    node Tests/draft.cjs
    node Tests/geometry.cjs
    bash test.sh
    node Tests/touch.cjs
    /usr/bin/python3 Tests/browser.py
    bash store.sh examples/pier-88.json
    bash build.sh

Keep the Site folder beside Source for web checks. Copy Web/Workshop.html next to Preview.html after a rebuild. Tests/newrunner.py regenerates the three extra browser runners from the common touch test and their scenario text files. Site tests serve the preview on an ephemeral loopback port. They simulate clipboard and system share responses.

The test host substitutes temporary storage for save panels. Tests exercise 5,500 layout changes, all finder/layout combinations, flat fields, point lights, older imports, separate bags, review hashes, returning feedback, emulated Chrome touches and all five tabs at 320, 390, 430 and landscape 844 pixels. Additional checks cover 1240 desktop, 390 mobile and Mac WebKit. Test on a physical iPhone before integration, especially rotation, browser toolbars, the keyboard, actual touch targets, memory and responsiveness. The local Mac build is ad hoc signed.

The pier is an AI-generated reference. Real samples include NASA's public domain portrait of Leland Melvin with Jake and Scout, the English pub by 55belgianbeerfan and Dotonbori by Tokumeigakarinoaoshima, both CC0. Font licences are embedded.
