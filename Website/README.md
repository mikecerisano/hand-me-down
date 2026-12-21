# handmedown.camera

The Vercel site lives in Cerisano Creative LLC’s `handmedown` project. The site is built separately from the app and the GitHub Pages site. Deploy only the generated folder. Never upload the checkout, development environment files, Xcode artifacts or the offline reviewer.

## Local build

Use Node 22 or newer, Chrome and `puppeteer-core`. The scripts also accept a Chrome executable path in `CHROME`. If using the copy installed with Lighthouse on the development Mac, run the following from the repository root.

```sh
export NODE_PATH="$(npm root -g)/lighthouse/node_modules"
work="$(mktemp -d)"
stage="$work/web"
mkdir "$stage"
cp Website/package*.json "$work/"
npm ci --ignore-scripts --prefix "$work"
node Website/build.cjs "$stage"
node Website/local.cjs "$stage" &
server=$!
node Website/render.cjs http://127.0.0.1:18746 "$stage/public"
node Website/check.cjs http://127.0.0.1:18746
node Website/check-passkeys.cjs
node Website/check-stats.cjs
node Website/check-community.cjs
kill "$server"
```

Use the shared CPU slot for the browser jobs on a shared machine. If the local server is slow under parallel requests, use a larger connection backlog. The local server binds to loopback and substitutes a disposable in-memory store. Restart it before repeating the community test. The checks cover phone, tablet and desktop layouts and the submit, return, approve, report and remove cycle. They never require production credentials. Generate a clean stage before deploying so local dependencies stay behind.

The build reuses the original camera gallery, styles, fonts and screenshots from `docs`, the Workshop workbench assets, the standalone browser editor and the app’s part geometry. The public gallery and both Workshop pickers show only approved community submissions. The build keeps the eight original example pages, preview images and recipe files available for old links. It validates their manifest and hashes with the repository’s reviewer. The render step uses the editor’s own sample scene and renderer for each camera and print. Rebuild and render together for every release.

## Publishing

When authorized to release, link the clean staging directory to `handmedown` under `cerisano-creative-llc` with the Vercel CLI. Keep any downloaded environment files outside the served directory. Use a staged production deployment with `vercel deploy --prod --skip-domain` and check the protected deployment with `vercel curl`. Promote that same deployment only after verification. Run `node Website/check.cjs https://handmedown.camera` to verify the public site. The project alias is https://handmedown-pink.vercel.app/.

## Recipe compatibility

The app and web Workshop request `/api/community/?format=7` for Darkroom recipes. The version 6 feed still includes custom grain and excludes Darkroom. The unversioned feed serves through version 5, since older builds cannot decode a mixed catalogue. Keep the query string in the CDN cache key. The moderation queue includes every supported format. Publish server support before distributing a client that submits version 7 designs. Exercise all three feeds with `check-community.cjs` on the local in-memory server.

## Community operations

The private Blob store requires BLOB_READ_WRITE_TOKEN. Set WORKSHOP_ADMIN_HASH in production to the lowercase SHA-256 hex digest of a random 256-bit password, with no trailing newline in the input. Store the password outside the checkout. Protect the hash as a server secret too. Rotating it and redeploying starts a fresh passkey store and invalidates existing grants on the new deployment.

At https://handmedown.camera/admin/ the desk asks for a passkey once when opened in a supported browser. If you dismiss the prompt or your browser requires a tap, choose **Sign in with a passkey**. Signing out leaves the prompt closed.

For setup or recovery, choose **Use password instead**, sign in as `admin` and choose **Set up a passkey**. Keep the password for recovery. Only a password session can add or remove passkeys. Removing a key also signs out every other session. It does not delete a saved entry from a device’s password manager.

The desk uses a one-hour token in page memory. The private desk object holds public credentials, session digests and short-lived challenge data, separate from the public gallery. No admin cookies are set. Sign out when finished. Production passkeys are scoped to handmedown.camera. Preview deployment URLs can only use the password. The local passkey check uses a virtual authenticator on localhost and the disposable store. Do not use a personal passkey for tests.

The gallery API publishes only approved IDs, recipes, bag additions and download requests. It writes the private workshop/catalogue-v1.json and the activity counters independently with conditional writes. Each approved camera gets a public page and a 1200 × 630 preview drawn with the Workshop renderer and the stock pier scene. The card function checks approval before returning either. Verify the staged image route with /cards/rink-rat-98.png, which renders a bundled starter without touching the review queue. The browser and app keep a local recipe snapshot with a random 256-bit receipt. A private status request can restore older snapshots. A connection failure keeps the same receipt for an idempotent retry. At 200 local receipts a maker must explicitly remove one before submitting a new design. Feedback and receipt hashes stay out of gallery responses. Never copy private records into the source tree. The public feed can take about 20 seconds to refresh.

Popularity is bag adds plus download requests. Only a successful native bag addition of an unchanged community recipe or the download control on its public page is counted. Temporary web bags, opening a link, locally edited variations and private file imports are excluded. Counts are approximate. Each event is deduplicated per camera, network address and action for the UTC day, so people sharing Wi-Fi can be undercounted. An event’s daily hash chooses one of eight counters, the original workshop/activity-v1.json and workshop/activity-v2-1.json through workshop/activity-v2-7.json. The original totals are included, and same-day repeats across the migration are ignored. Each object is bounded at 3 MB. A count failure leaves the camera usable.

The beta allows 150 pending designs, 500 retained designs and a 3 MB queue. A successful submission prunes returned and removed entries older than 90 days. If these limits approach, plan a storage migration before accepting more entries. Never clear the catalogue to recover space.

## Private stats

Sign in at /admin/ and select Stats. Website visits, views and TestFlight link clicks are grouped by page category and UTC day for today, seven days or 30 days. The last-view timestamp in session storage estimates visits per tab, with a new visit after a 30-minute gap between loads. No visitor key is generated. Disabled storage means views only. The website counter skips automation, hidden pages until shown, the admin, Do Not Track and Global Privacy Control. Counts can be missed, repeated or spoofed. They cannot establish unique visitors, completed installs or a conversion rate.

The website series starts when counting goes live. It uses four private website/daily-v1-*.json buckets, separate from the catalogue and community activity. Each bucket discards days outside the 30-day window on its next write. The authenticated stats projection omits any older rows. Website writes contain no user input beyond allowlisted page and event categories. The Gallery section shows the existing approximate all-time totals for currently approved community cameras only. A failed read makes that section unavailable rather than silently reporting a partial total.

On a fresh loopback store, run node Website/check-stats.cjs before check-community.cjs. It tests opt-outs, tab counting, the two invitation links, blocked storage, private access, concurrent writes and closing a session with a pending response. Browser checks use local fixtures and intercept Apple navigation. Never point the write tests at a deployment.

## Camera guide

The camera guide at /collection/ uses the ten original body and print pairs from docs plus ten pairs under Website/collection. The extra bodies are simulator screenshots with the app’s test scene in the finder. Each separate sample print was developed with the matching native LookRenderer using seed 42 and the public Workshop references (neon, pub or dogs). The corresponding photographer and licence appear beside each sample. Keep originals and private test shots out of the staging directory.

The homepage includes the public Google and Bing ownership tags. Keep them when revising the homepage. The build generates sitemap.xml from public page routes. The Workshop opens TestFlight in a separate tab to protect unsaved edits.
