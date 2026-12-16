# HandMeDown licensing proposal (historical draft)

This draft predates the December 14, 2026 adoption of GPL-3.0-only. It grants
no rights and adds no restrictions. See the [licence](LICENSE) and
[credits](README.md#credits-and-licence) for the current terms.

## What we want people to be able to do

- Build the entire app on their own devices, modify it and try every camera
  in the repository, including cameras sold in the official app.
- Use those cameras for personal or paid photography. HandMeDown claims no
  rights to anyone's photos, videos or prints.
- Reuse the camera technology, distribute improvements and build their own
  products under the terms of the open-source code licence.
- Identify a fork as based on HandMeDown without implying endorsement.

## Proposed boundaries

| Material | Proposed treatment |
| --- | --- |
| Original capture, rendering, editing, library and pack code, including the image processing for paid cameras | GPL-3.0-only. Recipients may distribute commercial forks under the GPL, including the corresponding source obligations. |
| Original camera illustrations, body geometry, markings and decorative artwork once separated from the engine | A separate grant for private builds and modifications. Public distribution of this artwork, even in a renamed or free app, would require permission. |
| HandMeDown name, heart icon, logos and original promotional artwork | Reserve official branding. Allow private builds with the included icons and accurate references to the original project. |
| Third-party materials | Preserve their own terms. See [sound and photo credits](docs/CREDITS.md) and the [Bricolage Grotesque](docs/fonts/bricolagegrotesque-OFL.txt) and [Gochi Hand](docs/fonts/gochihand-OFL.txt) font licences. |

## What needs separating

All ten bodies are currently drawn in Swift. [Bodies3DA.swift](SnapshotDrawer/Camera3D/Bodies3DA.swift)
contains five, [Bodies3DB.swift](SnapshotDrawer/Camera3D/Bodies3DB.swift) four and
[PinkCompact3D.swift](SnapshotDrawer/Camera3D/PinkCompact3D.swift) one. These files
mix visual designs with controls and behaviour. A blanket GPL grant over the
Swift files would include that implementation.

Keep reusable rendering, controls and image recipes open. Move distinct visual
assets into an explicit inventory, and make sure an independently branded build
works with replacement assets. Use a simple freely licensed example body to
verify that path. Apply the same split to Cinema from the first prototype.

## Before changing the README or granting rights

1. Verify ownership and permissions for code, artwork, website assets and
   contributions. Record exact paths and retain third-party notices.
2. Review the separate artwork grant and the rights needed for the official
   App Store build, including future contributions. Do not add a no-store or
   no-ads condition to GPL code.
3. Check a personal build with all included cameras, then a build with
   replacement artwork and icons. Confirm that both can render and export.
4. Publish the complete applicable terms together. Describe the scope accurately
   as an open-source engine with separately licensed artwork.

References for review include [GPLv3 sections 5–7 and 10](https://opensource.org/license/gpl-3.0)
and [GitHub's guide to changing a project licence](https://opensource.guide/legal/#what-if-i-want-to-change-the-license-of-my-project).
