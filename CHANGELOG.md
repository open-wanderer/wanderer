# 0.22.0

## Breaking Changes

- The sample `docker-compose.yml` now reads all settings and secrets from a `.env` file next to it, and Compose stops with an error if `ORIGIN` or one of the three secrets is missing. Your existing values are not carried over. Before you replace your `docker-compose.yml` (thanks @huggenknubbel):
  1. Keep a copy of the old file and make a [backup](https://wanderer.to/run/backend-configuration/backup-server).
  2. Copy [`.env.example`](https://github.com/open-wanderer/wanderer/blob/main/.env.example) to `.env`. If you already have a `.env`, for example for `POCKETBASE_PROXY_SECRET`, add the missing lines to it instead of overwriting it.
  3. Copy `POCKETBASE_ENCRYPTION_KEY` from the old file **unchanged**, even if it is still the sample value. Do not generate a new one: with a different key, wanderer can no longer read the stored plugin credentials and federation keys.
  4. Copy `ORIGIN`, `MEILI_MASTER_KEY`, `POCKETBASE_PROXY_SECRET` and every other value you set under `environment`, such as signup, email or login provider settings. `KEY: value` becomes `KEY=value`. Put values that contain `$`, `#` or spaces in single quotes, and write `$$` as `$`.
  5. Transfer your own changes to ports, volumes and image tags to the new `docker-compose.yml`, then run `docker compose up -d`.

  Do not use the setup script for this, it is only for new installations. You can also keep your old `docker-compose.yml`, but then make the changes for Nominatim and Valhalla below by hand. See the [Docker installation](https://wanderer.to/run/installation/docker).
- Search and reverse geocoding now run on `db`. Before upgrading, move any private `NOMINATIM_URL` (or legacy `PUBLIC_NOMINATIM_URL`) set only on `web` to `NOMINATIM_URL` on `db`. With the old web-only setting, requests that would go to public Nominatim return HTTP 502 instead of exposing search terms or coordinates. See the [environment configuration](https://wanderer.to/run/environment-configuration#geocoding--routing).
- Routing and the heights of drawn routes now run on `db`. Before upgrading, move `VALHALLA_URL` set only on `web` to `db`; otherwise auto-routing, route heights, navigation and "Follow roads" stop working until it is moved. The sample Compose file passes `VALHALLA_URL` to `db` only, defaulting to `https://valhalla1.openstreetmap.de`, and an empty value turns routing and the elevation correction off together. `/api/v1/valhalla/route` now requires a logged-in user. `/api/v1/valhalla/route` and `/api/v1/valhalla/height` accept only the fields wanderer's clients send (`locations`, `costing`, `costing_options`, `directions_type`; `encoded_polyline` or `shape`) and answer other Valhalla options with HTTP 400. Each Valhalla request is limited to 15 seconds. `PUBLIC_VALHALLA_URL` is no longer read by `db` or `web`; rename it to `VALHALLA_URL`. Until then the sample Compose file passes a `PUBLIC_VALHALLA_URL` from `.env` to `db` as `VALHALLA_URL`, and `db` logs a warning when `PUBLIC_VALHALLA_URL` names a different instance than `VALHALLA_URL`. Setups without the sample Compose file have routing and the elevation correction off until `VALHALLA_URL` is set. See the [environment configuration](https://wanderer.to/run/environment-configuration#geocoding--routing).
- App versions up to beta 25 work only partly with this release. Signing in through a third-party provider fails, while signing in with a password still works. Trail search can fail as soon as the results include a trail without a difficulty. Both need a newer app version.
- For API clients: the server now measures every GPX file it stores. Distance always comes from the file, and duration and elevation do when the file contains them; values sent along are ignored in that case. Unreadable files are refused with HTTP 400 and a `validation_gpx_*` code. `/api/v1/trail/upload` creates trails without a difficulty unless you send one, refuses files without a track or route, and answers files over the size limit with HTTP 413. In the search index, `difficulty` is `null` for trails without one.

## Security

- Photos and GPX files of trails, waypoints and summit logs, and cover images of lists, are only served to people who can view them. Direct links to files of private trails no longer work without a login or the share link. (GHSA-wxjr-qq48-f74p, thanks @akash111-hue)
- Updated handling of requests to other instances. (GHSA-j83x-gj9h-wm94, thanks @manus-use)
- Updated the redirect after login. (GHSA-gcm7-9r4v-9c4w, thanks @p-w and @the-arma-of-owl)
- Updated the visibility of ActivityPub activity records. (GHSA-9pmf-2473-h224, thanks @furkan-arslan-sec)
- Updated access rules for notifications, plugin settings, and comments, summit logs and likes from other instances. (GHSA-r24g-pc38-fhc8, thanks @akash111-hue)
- Plugin connectors only use network settings made by an administrator. (GHSA-54m4-8w7x-mhp7, thanks @akash111-hue)

## Upgrade Notes

- The first start takes longer than usual, especially on instances with many trails or cached remote accounts. Migrations run first, and the search indexes for trails and accounts are rebuilt. Trail lines are then redrawn in the background, so some can be missing from the map until the `db` log shows `backfill polyline completed`.
- The default size limit for GPX files rises from 5 MiB to 25 MiB. A limit you set yourself stays as it is. See [file size limits](https://wanderer.to/run/backend-configuration/adjust-filesize-limits).
- Updating the Docker images does not update installed plugins. Hammerhead 0.2.0, Komoot 0.1.3 and Strava 0.1.2 are attached to this release; see [how to update them](https://wanderer.to/run/installation/plugins).

## Mobile App

- The regular images now support the [mobile app](https://wanderer.to/app). The separate `-app` images are no longer needed: if you use them, change both `db` and `web` from `v0.21.2-app` to `v0.22.0`. Your data and built map regions are kept.
- **To see a map in the app, set `PROTOMAPS_API_KEY` or `TILE_SERVER_URL` on `web`.** Without one of them, the app has no online base map; only downloaded regions show one. The web version is not affected. If you already set one for the `-app` images, keep it. See [custom map tiles](https://wanderer.to/run/backend-configuration/map-tiles).
- Administrators can offer map regions for offline use in the app. Choose them on the new `/region-catalog/` page of the PocketBase dashboard; the server then builds the map and elevation files and keeps them up to date. No region is enabled by default, and large regions can take several gigabytes. See the [region catalogue](https://wanderer.to/run/backend-configuration/region-catalogue).
- Trails recorded with the app show their moving time instead of the total time.
- New versions of the app itself are released separately.

## Features

### Home, Profile and Landing Page

- New home page for signed-in users. A timeline shows trails, lists and summit logs from you and the people you follow, from your instance, or from connected instances. On wide screens, a sidebar shows your latest trails and lists, trails near you, and people to follow.
- "Trails near you" is off by default. Turn it on under **Settings → Privacy**, with your device location or a place you choose.
- The profile page uses the same timeline, now including summit logs, with tabs for timeline, trails and statistics.
- New landing page for visitors who are not logged in. Animated contour lines replace the 3D scene, which kept the graphics card busy. On a private instance the page offers login instead of trails and search.
- Administrators can set an instance name, welcome texts, the about text, an announcement banner and footer links to an imprint, privacy policy, terms and contact, and can hide parts of the landing page. See [landing page and footer](https://wanderer.to/run/frontend-configuration/instance-settings).

### Search and Map

- Trails, map and lists now share one live search bar. Results update as you type, active filters appear as removable chips, and places, lists, `@name` and `#tag` are suggested or recognized while you type. (thanks @slothful-vassal)
- Choose under **Settings → Search** which filters are always visible and which are under "More filters". (thanks @slothful-vassal)
- The map page has a resizable result list, category icons for trailheads and a button that enlarges the map. "Show on map" opens the results of a trail search on the map. (thanks @slothful-vassal)
- A **Create** menu in the navigation bar replaces "New Trail". It creates trails and lists and imports from a file or URL. (thanks @slothful-vassal)
- Custom map styles and terrain can use PMTiles files, so you can host a map without a tile server. See [customize the map](https://wanderer.to/use/customize-map). (thanks @cDurham)

### Trails, GPX and Elevation

- The server now measures all GPX files the same way, whether they are uploaded, imported, synced by a plugin or received from another instance. Values taken from the file are read-only in the editor. Existing trails keep their numbers until their route changes.
- Trail pages and maps load a compact track instead of the whole GPX file. Tracks for existing trails are created in the background.
- "Update elevation with terrain data" replaces wrong or missing heights of a trail, a summit log or several selected trails. "Reset elevation data" goes back to the heights in the file, and the GPX file itself is never changed. See [how it works](https://wanderer.to/use/create-a-trail#correct-the-elevation-with-terrain-data).
- Elevation for files without heights now also works for plugin imports, summit logs and the API. For this, `db` sends the coordinates of the track, including those of private trails, to the server in `VALHALLA_URL`. See the [environment configuration](https://wanderer.to/run/environment-configuration#elevation-of-files-without-elevation).
- Trails can have no difficulty. Imported tracks start as "Not specified" instead of "Easy", and you can filter for them. (thanks @slothful-vassal)
- Uploads through the API and the upload folder take the category from the activity type in the GPX file. (thanks @animatorluffy)
- The trail page shows the time a recording started next to its date. (thanks @animatorluffy)
- Trails and summit logs without photos get a preview image of their route, now also for uploads and imports.
- "From Photos" also reads the position of PNG and WebP photos. (thanks @slothful-vassal)

### PDF Export

- Trail PDFs are printed at 300 ppi, or 150 ppi for smaller files. This applies to the map and the elevation profile, which is also easier to read on paper. (thanks @slothful-vassal)
- Changing the paper size or orientation fits the trail to the page again. (thanks @slothful-vassal)
- Trails without a GPX file, or with a hidden elevation profile, can be exported. Imperial units, text in dark mode and the space below the profile are corrected. (thanks @slothful-vassal)

### Plugins

- "Sync now" starts a plugin sync right away, and enabling a trail plugin starts its first sync. Administrators can limit or turn off manual syncs with `POCKETBASE_PLUGIN_SYNC_COOLDOWN`, `POCKETBASE_PLUGIN_SYNC_MAX_RUNNING` and `POCKETBASE_PLUGIN_SYNC_TIMEOUT`. (thanks @simonvanlierde)
- Imported photos with a position become waypoints. Currently only Komoot provides positions. (thanks @simonvanlierde)
- Hammerhead can receive the current waypoints of a trail. "Include waypoints" is on for new connections and stays off for existing ones unless you turn it on. This needs Hammerhead 0.2.0. (thanks @slothful-vassal)
- Syncs are more reliable: long syncs no longer skip trails, changes you make during a sync are kept, and incomplete syncs are reported. (thanks @simonvanlierde, @slothful-vassal)
- Each plugin worker may use up to 256 MiB of WASM memory by default. Change this with `WANDERER_PLUGIN_WORKER_WASM_MEMORY_MIB`. (thanks @slothful-vassal)
- For plugin developers: plugins that send trails now receive the trail ID, and can receive waypoints through version 2 of the send function. (thanks @dafal, @slothful-vassal)

## Federation

- Administrators can connect two instances on the new `/federation/` page of the PocketBase dashboard. Once the other side approves, new and changed public trails, lists, comments and summit logs are sent in both directions. Both instances need v0.22.0 or newer. See [instance federation](https://wanderer.to/develop/federation#instance-federation).
- Instances publish a NodeInfo document with their version, user and public trail counts, and whether registration is open. The app and the public server list use it.
- Summit logs now appear in the feeds of your followers. Logs created before the upgrade are not added.
- You are now notified about comments, summit logs and mentions from accounts on your own instance.
- Follower lists and lookups of remote accounts now require a login. The upgrade removes cached remote accounts that nothing refers to; they are fetched again when needed.
- Waypoints and summit logs deleted on the original instance are also removed from copies on other instances, and copies are no longer stored without their waypoints or summit logs. (thanks @slothful-vassal)
- Followers on unreachable instances stay in follower lists.
- Pixelfed no longer shows public wanderer profiles as private. (thanks @ryanchou1994)
- Older wanderer instances may show trails without a difficulty as "Difficult".

## Performance

- Pages load faster for signed-in users on instances with many users and remote accounts.
- The export of all trails loads them in smaller steps. (thanks @slothful-vassal)

## Bug Fixes

- Restarting the backend no longer signs users out.
- Deleting an account that has liked trails no longer reports an error, and a failed deletion now shows a message. (thanks @Pat-rice)
- "Export all trails" contains only your own trails, including those in hidden categories, and no longer stops at a trail without a GPX file. (thanks @slothful-vassal)
- Trails without a difficulty, for example from Strava or Hammerhead, can be saved in the editor. (thanks @mmarkert)
- Trail editor: replacing the route of an existing trail with a file is saved, changing the start of a route moves the trail's position, and deleted photos stay deleted. (thanks @slothful-vassal)
- Loop trails are no longer drawn with a straight line across the route. Existing trails are redrawn. (thanks @jay23606)
- Opening another trail from a trail page shows that trail instead of the previous one. (thanks @mvanhorn)
- Points of interest load again from the default Overpass server, and their popups open. (thanks @jmichelsen)
- Maps: old start and end markers no longer remain, and the map stays inside the trail page when you zoom out in the browser. (thanks @slothful-vassal, @animatorluffy)
- Search: turning off "Public" no longer returns your private trails or an error, and names with special characters are found. (thanks @slothful-vassal)
- The trails on a profile page update when you sign out in another tab.
- Waypoints in plugin imports show the correct distance after a gap in the track. This applies to new imports. (thanks @slothful-vassal)
- Requests to the API now declare their JSON content, so web application firewalls no longer block them.
- Accessibility: screen readers announce messages and open dialogs, Escape closes menus, and multi-select fields work with the keyboard. (thanks @simonvanlierde, @slothful-vassal)
- The upload window and the messages for merging trails are translated. (thanks @slothful-vassal)

## Deprecations

- Overriding `about.md` is deprecated. Move your text to the `about` field of the `instance_settings` collection; the file is only used while that field is empty. See [how to move it](https://wanderer.to/run/frontend-configuration/about).

# 0.21.2

## Breaking Changes

- The sample Compose configuration now binds PocketBase to `127.0.0.1:8090` and requires an explicit `POCKETBASE_PROXY_SECRET` shared by `db` and `web`. Update existing deployments to use the same local port binding. Replace a copied `dev-proxy-secret-change-me` value with your own random secret, for example with `openssl rand -hex 32`; the dashboard remains available through an SSH tunnel. The web interface and mobile app do not need port 8090.
- The sample web configuration now defaults to `BODY_SIZE_LIMIT=2G`, allowing a trail, summit log or waypoint to upload up to 99 default-sized photos in one request. This variable also controls the multipart upload limit; increase it when raising collection file limits. Existing `Infinity` settings allow uploads of any size after sign-in. The provided image starts through `server.js`, which uses `2G` when the variable is unset; invalid values produce a warning and also use `2G` at startup. Upload routes check authentication before reading or parsing the body. Other route limits remain 64 KiB for login, 2 MiB for ActivityPub inboxes and 1 MiB for ordinary requests. Configure reverse-proxy limits accordingly.

## Security

- ActivityPub and remote data processing apply additional validation and resource limits.
- Updated ActivityPub content handling. (GHSA-fprh-3pp9-68m9, thanks @zer0d4y5)
- Updated remote attachment handling. (GHSA-j9m4-8qwf-jvx6, thanks @zaara2004)
- Updated remote file retrieval. (GHSA-3xp7-7492-j2q6, thanks @zaara2004)
- Remote ActivityPub deliveries use public inbox addresses. (GHSA-vprp-gr6m-j375)

## Federation

- Incoming ActivityPub deliveries are only accepted with a signed body digest and a current signature date, as Mastodon requires. Deliveries from servers whose clock is off by more than an hour are rejected.
- Accounts registered before an `ORIGIN` hostname or port change cannot publish new federated content to updated peers. Changing only `http` to `https` remains supported.
- Trails and lists continue to synchronize with peers older than v0.20.0. Comments and summit logs from v0.19 peers are imported through their individual endpoints.
- Replies from other ActivityPub software are imported only when publicly addressed and available without a signed request. Reply object retrieval is capped at 30 per refresh, 256 KiB per object and 2 MiB over 10 seconds, with 2 seconds per request.
- Remote account deletions are applied once the account's origin confirms deletion with HTTP 410, or with HTTP 404 for wanderer accounts whose deletion is signed with their pre-upgrade key. Temporary origin errors leave the cached account in place.
- If a delivery is rejected shortly after upgrading, repeat the action on the sending instance. Existing wanderer senders do not retry rejected activities automatically.
- Trails in a remote list that are hosted on a third instance are loaded from that instance, up to 30 at a time; longer lists fill in with later refreshes. Trails that instance does not serve publicly are omitted, and trails it cannot serve at the moment appear once it responds again.
- Summit log entries, comments and trails in remote lists from accounts on other instances appear with a later refresh when a refresh cannot confirm them within its fetch limits.
- Activities between accounts on the same instance are delivered internally.
- Remote deliveries go only to public inbox addresses, do not follow redirects, and do not use `HTTP_PROXY` or `HTTPS_PROXY`.
- Incoming attachments are fetched only from public addresses, with a 30-second deadline per file. GPX and avatars default to 5 MiB and photos to 20 MiB; downloads follow the configured collection file limits.
- **Loading remote content:** New trails and lists from other instances load with limited parallelism. Many slow instances can delay the first view or cause it to fail temporarily; previously completed copies remain readable. Remote lists load up to about 1,000 trails. Documents are limited to 32 MiB and 1,000,000 JSON tokens. Larger content shows a message and a link to view it on its original instance.
- File downloads share a 30-second, 64 MiB budget per sync; metadata and completed files are retained, and later refreshes fill missing files. Concurrent refreshes are limited and child records are written in short batches. Previously completed copies remain readable when a refresh fails.
- Replies to this instance's own trails that were delivered directly to it before this update remain visible until removed, including replies that are not public at their origin.

# 0.21.1

## Upgrade Notes
- The Hammerhead plugin is now at version 0.1.2 and fixes the elevation profiles of imported Dashboard activities. To update, replace the plugin bundle, restart the backend, and check the version in the plugin settings, as described in the [plugin documentation](https://wanderer.to/run/installation/plugins). Activities that were imported before keep their wrong profile. (PR #1316, thanks @slothful-vassal)
- The web service now forwards the visitor's IP address to PocketBase. To use it for PocketBase's IP rate limits and logs, set **User IP proxy headers** to `X-Forwarded-For` in the PocketBase settings, and make sure the `db` service is no longer reachable from outside, as described in the [backend configuration](https://wanderer.to/run/backend-configuration). If you set `ADDRESS_HEADER`, requests that reach the web service without that header now fail. (PR #1421, thanks @mvanhorn)
- On the first start, migrations clean stored rich text and tag names. Rich text that is longer than its field allows after cleaning is shortened, and a downgrade does not restore it. (PR #1320, #1323, thanks @slothful-vassal)

## Features
- The photo lightbox now closes with the browser's back button or the back gesture on mobile. (PR #1264, thanks @hellofrancois)

## Security
- Rich text from imports, federation, and profile summaries is now sanitized before it is stored, and a migration cleans existing records. (PR #1320, thanks @slothful-vassal)
- Users who may edit a record can no longer change its owner or move it to another trail. This also prevents taking over trails and lists that were shared for editing. (PR #1319, thanks @slothful-vassal)
- Fixed a stored XSS in combobox suggestions. (PR #1318, thanks @slothful-vassal)
- Comments on private trails are no longer federated, and a migration removes the activities already stored for them. (PR #1348)

## Performance
- The backend no longer rebuilds every search index on start, only indexes that changed. A new nightly `search-repair` job writes missing or outdated search documents and removes stale ones. Set its schedule with `POCKETBASE_CRON_SEARCH_REPAIR_SCHEDULE` (default `0 4 * * *`). (PR #1335)
- Opening long tracks no longer freezes the browser. (PR #1289, #1291, #1269, thanks @hellofrancois)
- Follower lists of remote accounts now load each page with a single request. (PR #1292)

## Bug Fixes
- Posts from wanderer now reach GoToSocial. (PR #1285, thanks @huggenknubbel)
- Incoming federation no longer fails behind reverse proxies that send `Connection: upgrade`. (PR #1286, thanks @huggenknubbel)
- Attachments are now always sent as an array, and single attachment objects from other servers are accepted. (PR #1382, thanks @slothful-vassal)
- Failures while processing incoming activities or sending notification emails are now logged. (PR #1380, thanks @slothful-vassal)
- Notifications no longer disappear from October through February. (PR #1384, thanks @SomSamantray)
- Hammerhead imports now keep Dashboard elevations in metres instead of dividing them by 1,000. (PR #1316, thanks @slothful-vassal)
- Strava syncing no longer stops when the access token expires. Revoking a plugin connection now removes its tokens, and a completed OAuth login can no longer be reused. (PR #1317, thanks @slothful-vassal)
- Plugin syncs reject oversized batches with a clear error message. (PR #1381, thanks @slothful-vassal)
- Deleting a trail with a summit log from a Komoot or Strava import no longer fails. (PR #1350, thanks @developerjillur)
- Invalid or revoked API tokens now return `401` instead of `500`. (PR #1314, thanks @snowyukitty)
- New accounts from OIDC providers that send neither `email_verified` nor `preferred_username`, such as Cloudflare Access, now keep their email address (unverified) and display name. (PR #1346)
- OIDC login in Safari no longer shows an `invalid_grant` error. (PR #1332)
- A profile's trails page no longer fails for signed-out visitors, which also broke viewing remote users' trails. (PR #1333)
- GPX files that contain only routes now import with distance, elevation, and duration. (PR #1363, thanks @ryanchou1994)
- Drawn routes are now stored and exported as one continuous track segment, so devices such as Garmin Explore show the whole route. (PR #1370, thanks @mvanhorn, #1377)
- Waypoint distances are now stored in metres for users with imperial units. (PR #1344)
- Photo waypoints on out-and-back tracks are now placed on the right pass. (PR #1345)
- Reverse geocoding with the public Nominatim service now respects its rate limit during bulk imports and retries when it is rate limited. (PR #1367, thanks @jay23606)
- Tag names no longer keep control characters, and entering an existing tag name reuses that tag. (PR #1323, thanks @slothful-vassal)
- The list editor's trail search no longer comes up empty when the top matches are already in the list. (PR #1417, thanks @simonvanlierde)
- Multi-select fields no longer suggest items that are already selected. (PR #1372, thanks @developerjillur)
- Menus on trail cards, such as delete and duplicate, now act on their own card instead of the first one in the list, and scrolling works again after closing a dialog. (PR #1303, thanks @mrhard9090, #1307, thanks @slothful-vassal)
- A failed profile image upload now shows an error. (PR #1304, thanks @mrhard9090)
- The browser language chosen at signup is now saved. (PR #1379, thanks @slothful-vassal)
- Deleted lists no longer reappear in the overview, and a failing search index no longer stops the backend when a trail or account is deleted. (PR #1326, #1327, thanks @slothful-vassal)

## Documentation
- The Docker installation guide now explains the three required secrets more clearly. (PR #1287, thanks @erikvanoosten)
- Added instructions for OAuth with self-signed certificates. (PR #1368, thanks @indevd)
- The mobile app pages now explain that the app's map needs `PROTOMAPS_API_KEY` or `TILE_SERVER_URL`, and that login fails on instances without the `-app` images. (PR #1330, #1331)
- Added instructions for updating a plugin. (PR #1316, thanks @slothful-vassal)

## Maintenance
- Translation updates via Crowdin. (PR #1295)
- Updated web, docs, and Docker dependencies.
- Build and CI fixes. (PR #1362, #1324, #1322, #1281, thanks @slothful-vassal)

# 0.21.0

## Mobile app beta
The wanderer mobile app for Android and iOS is now officially in public beta. Record and navigate trails, work offline with downloaded regions, and sync with your wanderer instance. Join via [TestFlight](https://testflight.apple.com/join/6VCR4QpV), the [Google Play open test](https://play.google.com/apps/testing/com.openwanderer.wanderer), or download the APK from the `app-v*` pre-releases on GitHub. Install instructions and a feature matrix are at [wanderer.to/app](https://wanderer.to/app). Comments, summit logs, and lists are read-only in the app for now. (PR #1256, #1265)

## Breaking Changes
> [!CAUTION]
> **New required environment variable `POCKETBASE_PROXY_SECRET`.** Inbound ActivityPub deliveries are now authenticated between the `web` and `db` services (GHSA-mr29-2qg5-m4fw, PR #1205). Set `POCKETBASE_PROXY_SECRET` to the **same** random value on both the `db` and the `web` service before you upgrade. If it is missing or the values differ, your instance rejects all incoming federation. Generate a value with, for example, `openssl rand -hex 32`. See the [environment configuration](https://wanderer.to/run/environment-configuration) docs and the sample `docker-compose.yml`.

## Features
- Statistics page: trails marked as completed now count as activities even without a summit log. Adds period presets, a custom date range, an independently browsable calendar, and an activity chart that adapts its granularity. (PR #1162, thanks @slothful-vassal)
- Selecting a trail for a summit log now also fills in its date. (PR #1099, thanks @hhornburg)
- Plugin imports now keep the provider's difficulty rating (Komoot supported) instead of always storing `easy`. (PR #1266, thanks @slothful-vassal)
- Plugin settings have a new info modal showing a plugin's purpose, availability, version, homepage, and an optional donation link. (PR #1166, thanks @slothful-vassal)
- New `OIDC_SCOPES` environment variable to override the scopes requested by the OIDC providers. (PR #1027, thanks @mfuhrmann)
- OAuth2 signups now keep the provider username, transliterated to a valid wanderer username, instead of a generated `usersNNNNNN`. (PR #1159, thanks @mfuhrmann)
- Added a privacy policy at `/privacy`, linked from the footer. (PR #1203)

## Security
- Remote actors can no longer delete local trails or lists they do not own via ActivityPub `Delete`. (GHSA-xcwc-jhv2-w4h6, PR #1205)
- The inbox route no longer trusts a client-supplied `X-Forwarded-Path`. (GHSA-mr29-2qg5-m4fw, PR #1205)
- `waypoints` creation now checks trail ownership. (GHSA-vj82-xj83-jp85, PR #1205)
- `comments`, `summit_logs`, and `trail_like` now bind the author to the authenticated user, so content can no longer be created in another user's name. (GHSA-332v-mq7g-5hqf, PR #1205)
- The SSRF filter now blocks IPv6 transition addresses that embed internal IPv4 addresses. (GHSA-8j93-xvwx-jjg3, PR #1205)
- Anonymous requests and remote accounts can no longer read or change private trails, lists, comments, and shares. (PR #1232, #1238, thanks @slothful-vassal)
- API responses no longer expand related records the caller is not allowed to view. (PR #1223, thanks @slothful-vassal)
- Share updates can no longer grant access to another user's trail or list, and private cross-instance shares are rejected by the API. (PR #1222, #1234, thanks @slothful-vassal)

## Performance
- Cards, galleries, map popups, and avatars now load PocketBase thumbnails instead of full-resolution photos. (PR #1268, thanks @fparadise)
- Faster elevation profile smoothing. (PR #1267, thanks @fparadise)
- Plugin mime type and error handling optimized. (PR #1115, thanks @slothful-vassal)

## Bug Fixes
- Replacing a trail's track through the API now recalculates distance, duration, and elevation. (PR #1228)
- `POST /api/v1/{trail,list,summit-log}/form/{id}` now updates the record named in the path. A body `id` that does not match the path returns `400 id_mismatch`. (PR #1225)
- `POST /api/v1/{waypoint,user}/{id}/file` returns `400 missing_file` when no part matches a file field (`photos`, `avatar`) instead of silently doing nothing. The `/file` endpoints of trail, list, and summit-log are deprecated in favor of `form/{id}` and will be removed in a future release. (PR #1226)
- Unknown paths under `/api` return a JSON `404` instead of an HTML page, and wrong methods return a JSON `405`. (PR #1227)
- Fixed blank vector base maps after the MapLibre 6 upgrade. (PR #1243)
- GPX 1.0 files no longer get a duplicate `xmlns` attribute after editing or exporting. (PR #1271, thanks @mrhard9090)
- Trails whose author is missing no longer crash search initialization. (PR #1273, thanks @mvanhorn)
- Trail date filters now include the whole selected days in your local time zone. (PR #1260, thanks @slothful-vassal)
- Upload duplicate detection no longer misses matches outside the first 20 search results. (PR #1263, thanks @slothful-vassal)
- Renaming a tag now updates trail search results. (PR #1262, thanks @slothful-vassal)
- Radius filters now accept coordinates of 0 and no longer apply the same constraint twice. (PR #1259, thanks @slothful-vassal)
- The map's elevation loss filter now uses the correct limit. (PR #1258, thanks @slothful-vassal)
- Removing one share no longer hides a trail or list from its other recipients in search. (PR #1257, thanks @slothful-vassal)
- Trail list pagination now stays correct when the page size or display mode changes. (PR #1250, thanks @slothful-vassal)
- HTML-to-text previews and GPX parsing now use real parsers instead of regular expressions. (PR #1247, thanks @slothful-vassal)
- Background sync no longer overwrites the local sync status or changes records while a request is being answered. (PR #1224, thanks @slothful-vassal)
- Remote trails and lists fall back to cached data when the remote instance is unreachable. (PR #1103)
- Videos in galleries and the lightbox no longer autoplay. (PR #1209, thanks @fparadise)
- Fixed the actor endpoint failing on bios containing subdivision flag emoji. (PR #1186)
- The fullscreen map now keeps the share token of a shared trail link. (PR #1172, thanks @pttydou)
- Fixed a 500 error on public lists owned by a private profile. (PR #1156)
- Fixed duplicated rendering of shared lists. (PR #1134, thanks @snowyukitty)

## Documentation
- Documentation for the mobile app beta: install page, what works where, creating and editing trails, and troubleshooting. (PR #1256)
- Re-added Further Heights to the server list. (PR #1171, thanks @mozillamonks)

## Maintenance
- Built with Go 1.26 and TinyGo 0.41.1. Go 1.25 is no longer supported upstream. (PR #1195, thanks @slothful-vassal)
- Upgraded MapLibre GL to v6. (PR #1211)
- Removed the unused PDFKit dependency. (PR #1236, thanks @slothful-vassal)
- Translation updates via Crowdin, including Czech and Italian. (PR #1135, thanks @mfortini)
- Updated web, docs, and Docker dependencies.
- The release workflow now cuts release branches from dev. (PR #1278)

# v0.20.0

## Breaking Changes
> [!CAUTION] 
With this update we introduce a new plugin system: integrations (Strava, Komoot, Hammerhead) now run as sandboxed WASM plugins, providing the foundation for third-party plugins (PR #1034).
If you host your own instance, you must now manually install the plugins you want your users to access:
1. Update `docker-compose.yml`: Map the new `/data/plugins` folder in your `db` service's volumes section to ensure plugins can be installed. Refer to the sample `yml` in the repository if necessary.

2. Install Plugins: Follow the [documentation](https://wanderer.to/run/installation/plugins) to download and activate your preferred plugins after updating.


Trail categories have been reworked into a refined category model with subcategories, a new category settings page, and the option to disable individual categories. Custom category that were added before v0.20.0 may need to be reviewed after the upgrade. (PR #1059)

## Features
- New plugin system: integrations (Strava, Komoot, Hammerhead) now run as sandboxed WASM plugins, providing the foundation for third-party plugins. (PR #1034)
- Server-side map clustering via Meilisearch and Supercluster significantly improves map performance for large trail datasets. (PR #991, thanks @palhaland)
- Improved trail planning: route anchors can now be re-ordered via a new anchor list, and routes can be extended directly from search results or POI popups. (PR #1007)
- Waypoints can now be edited while drawing a route. (PR #1060)
- Actors (users) are now indexed in Meilisearch, improving user search. (PR #1048)
- Local resources now carry an IRI, improving federation consistency. (PR #1046)
- PWA favicon support added. (PR #1008, thanks @briannelson95)

## Security
- Hardened ActivityPub federation and fixed an N+1 query in the follower fanout. (PR #1056)
- Fixed an unauthenticated SSRF in `POST /api/v1/trail/download`, which allowed the server to be tricked into fetching internal-network or cloud metadata endpoints via a user-supplied URL. (GHSA-7vqq-mjjr-h9j5, reported by [@guwu1017](https://github.com/guwu1017), PR #1104)

## Bug Fixes
- Public trails from users with private profiles no longer return a 404. (PR #1002, thanks @Guacam-Ole)
- Duplicated trails now keep their GPX data, completed state, thumbnail, waypoint distances, and summit logs; photos are only copied when duplicating your own trails. (PR #1080)
- On the trail edit page, the initial map zoom no longer hides the route behind the elevation profile, and a manually hidden elevation profile stays hidden while drawing. (PR #1081)
- Fixed self-federation issues. (PR #1044)
- Fixed the polyline database field size for long trails. (PR #1047)
- Fixed the waypoint actor in integrations. (PR #1049)
- Fixed the missing tmp directory in the Docker image. (PR #1069)
- Fixed duplicate feed entries created by repeated remote trail/list `Update` activities. (PR #1052, thanks @Guacam-Ole)
- Increased the plugin request size limit, fixing failures on large activity responses for long trails. (PR #1083)

## Documentation
- Overhauled the documentation homepage and added a servers page. (PR #1084)

## Maintenance
- Migrated the rich text editor (tiptap) to v3. (PR #1075)
- Updated web, docs, Go, and Docker dependencies as well as CI actions.
- Removed legacy self-hosted search Docker image sources, dropped since v0.14.0. (PR #1054)

# 0.19.3

## Security
- Fixed unauthenticated IDOR on `GET /activitypub/trail/{id}` and `GET /activitypub/comment/{id}` — private records are now access-checked before being returned. (GHSA-9qg7-jr2x-prvh, reported by [@de3erve-hunter](https://github.com/de3erve-hunter))
- Fixed stored XSS via `waypoint.icon` in map markers — the icon value is now validated against an allowlist before being passed to `insertAdjacentHTML`. (GHSA-hx3v-rv4v-w875, reported by [@de3erve-hunter](https://github.com/de3erve-hunter))
- Fixed stored XSS via `waypoint.name` and `waypoint.icon` in the elevation profile — replaced unsafe `innerHTML` assignment with safe DOM construction. (GHSA-m7v2-6gj3-3g2p, reported by [@de3erve-hunter](https://github.com/de3erve-hunter))

# v0.19.2
## Documentation
-  Add CONTRIBUTING guidelines
  
## Bug Fixes
- All photos from strava activities are now synced, instead of just the first one
- Shared trails are now displayed correctly in search results
- Fixes bug that caused trails to be indexed multiple times causing high server load
- Remaining likes are no correctly calculated when unliking a trail
- Fix waypoint creation from photos

# v0.19.1

## Features
- Speed improvements for various database queries

## Security
- Remote lists, remote trails, and remote trail comments now respect the visibility settings and shares of the respective list or trail. (PR #980)

## Bug Fixes
- Federated remote trails now sync tags and create missing local tags when needed. (PR #987)
- Private profiles no longer prevent access to a user's own trails; inaccessible private profiles now return a proper `404`. (PR #986)
- Comment access rules now correctly check the linked comment author via `author.user`. (PR #984)

# v0.19.0

## Breaking Changes
- Bulk uploads no longer use `UPLOAD_USER` / `UPLOAD_PASSWORD` authentication. Uploads now require an API token; files must be placed in a subfolder of the upload directory named after the respective API token. For more information checkout the [documentation](https://wanderer.to/use/import-export/) (PR #886).
- Bulk uploads now run via a file watcher rather than on a cron schedule. Files placed in the upload folder while the container is not running will not be processed automatically. (PR #886)
- External service URLs have been moved from public frontend variables to server-side variables: `VALHALLA_URL`, `NOMINATIM_URL`, `OVERPASS_API_URL`. The old `PUBLIC_*` variables remain as a fallback but should be migrated. (PR #697)
- The waypoint data model has been extended for federation: waypoints now have an `iri` and reference their author via an ActivityPub actor. This only affects clients that access PocketBase collections directly, not the standard UI. (PR #930)
- ActivityPub actor counters have been renamed to `follower_count` and `following_count`. This only affects clients that access PocketBase collections directly. (PR #930)
- OpenAPI documentation is now generated from annotations and served as JSON (the YAML endpoint has been removed). (PR #927)

## Security
- HTML content in descriptions, comments, summit logs, waypoints, and profile bios is now sanitised on the server to reduce the risk of cross-site scripting (XSS). Some custom HTML may be stripped on save. (PR #930)
- Anonymous user API endpoints have been removed. This only affects third-party applications that accessed user data without authentication. Regular users and the standard UI are unaffected. (PR #927)
- Additional CSRF/SSRF protections and rate limiting have been implemented for ActivityPub and outbound network calls. (PR #930)

## Features
- Hammerhead integration added, including synchronisation of planned and completed tours, and manual trail sending. (PR #628)
- The federation has been significantly expanded and refactored to provide more robust remote content synchronisation and local caching for remote trails and lists. (PR #930)
- Trails can now be explicitly marked as completed. (PR #920)
- Geotagged waypoint photos are now automatically merged into existing or nearby waypoints within the configured merge radius of the category. (PR #457)
- The trail overview now has narrow and wide view modes, as well as improved multi-select. (PR #666, #921)
- Trails can be copied directly and their visibility can be changed more easily. (PR #571)
- External geocoding, routing, and Overpass calls now run on the server. (PR #697)
- New setting: optionally start drawing a new trail from the current location. (PR #592)
- GPX exports now include additional metadata for waypoints. (PR #919)
- FIT import now uses a more compatible parser. (PR #884)
- Frontpage performance has been improved. (PR #929)
- 3D terrain rendering has been improved. (PR #881)
- Improved saving of public lists. (PR #554)
- Multiple trails can now be merged into one trail with multiple summit logs. This feature is also available as an automatic option when importing trails via an integration (PR #627)
- API tokens have been added so that external tools and automations can interact with Wanderer. (PR #848)

## Bug Fixes
- Fixed broken WebFinger requests. (PR #966)
- Theme detection fixed via corrected `color-scheme` query selector. (PR #957, thanks @mfortini)
- Hillshading visibility on the map has been fixed. (PR #942)
- Komoot sync now runs to completion. (PR #917, thanks @StefanSchloegl)
- Komoot integration now handles invalid photos more robustly. (PR #941)
- Mentions now work correctly when `username` and `preferred_username` differ. (PR #885)
- Fixed avatar updates. (PR #870)
- List descriptions in the selection modal are now fixed. (PR #869)
- Fixed double GPX upload when creating a trail. (PR #969)
- Fixed authentication issues after email change (PR #973)
- Fixed help links. (PR #938)
- Fixed a MapLibre layer manager issue that could prevent existing map layers from being tracked correctly after data updates. (PR #960, thanks @palhaland)
- Fixed search endpoints returning invalid errors in some failure cases. (PR #961, thanks @palhaland)

## Translation
- The Norwegian translations have been updated. (PR #931, thanks @palhaland)

## Maintenance
- Meilisearch, PocketBase, Go, web/docs dependencies, CI actions, and Docker build setup updated.

# v0.18.5
## Security
- Fixes CVE-2022-39299 via xmldom upgrade (PR #820)
## Features
- Persist trail list filter settings in local storage: filters are preserved on reload and when navigating back from a trail, and reset when - leaving the trail list (PR #814)
## Bug Fixes
- Skip elevation correction when Valhalla returns invalid (null) elevation data; original GPX values are preserved (PR #821)
- Improved threshold handling for high-frequency GPX tracks to ensure correct ascent/descent calculation (PR #813)
- Fixes trail upload for new users without default privacy settings (PR #785)
- Fixes focus loss and duplicate “Cancel” button in trail filter search (Chrome) (PR #738)
- Fixes async state issue in list search modal (bulk assignment works again) (PR #816)
- Fixes locale errors and improved dynamic locale detection (PR #656)
- Fixes PDF/print layout so descriptions render correctly and no longer overlap waypoints(Thanks to @RobertClarke64) (PR #797)
- Corrected POCKETBASE_SMTP_SENDER_ADDRESS spelling (previously POCKETBASE_SMTP_SENDER_ADRESS, now deprecated but backwards compatible) (PR #769)
- Fixes amenity naming in stored map state, including migration (PR #768)
- Fixes race condition in map plugin that caused errors when printing a trail (PR #827)

## Translation
- Added Czech language support (thanks @Sheepa) (PR #774)

## Dependencies
- Updated most dependencies, including security and maintenance updates

# v0.18.4
## Bug fixes
- Tags can now properly be removed from trails
- Creating more than 29 lists does no longer prevent lists from loading
- Fixes a bug that caused the GPS data to be removed from summit logs after editing
- Fixes an issue that caused an infinite loop when creating a list with federation being active
- Fixes an issue where bicycle routing options were incorrectly applied to car routing, and vice versa
- Fixes an issue where filtering by multiple categories did not work as expected
- Fixes imported tracks being marked private despite public-by-default settings

## Features
- Trails can now be added to multiple lists at once
- ActivityPub: External user access now requires authentication (401)
  
## Translation
-  Adds Norwegian translation (thanks @palhaland)

# v0.18.3
## Bug fixes
- Fixes bug that prevented waypoints from being update or deleted in v0.18.2
- Return properly formatted error message when accessing a protected API route
- Fixes logo for OIDC 2 & 3 providers (thanks @wolffshots)
- Fixes bug that caused dropdown actions from a feed item on the homepage to cause a 404 error

## Maintenance
- Updates pocketbase to v0.30.0

# v0.18.2
## Features
- Adds `dedup` command to pocketbase. This command allows an admin to quickly identify duplicate trails and delete them. Use the `--dry-run` flag to only log duplicate trails without deleting them. To execute the command run `docker exec -it wanderer-db ./pocketbase dedup --dry-run`.
- Adds option to only sync strava activities after a certain date
- Singificant performance improvements for instances with larger userbases
- Greatly improved initial indexing speed when starting wanderer
## Bug fixes
- Fixes permission issues for public trails
- Fixes bug that caused trails to be duplicated multiple times (to clean up see the `dedup` command above)
- Fixes link to "New Trail" from empty profiles
- Fixes link when opening a trail from the map searchbar
- Sorting by difficulty no longer sorts by difficulty alphabetically
- Fixes strava integration stopping after only one page

# v0.18.1
## Bug fixes
- Fixes permission issues that prevented federation from working properly
- Trail categories are properly displayed in lists
- Fixes issue that prevented lists from saving

## Documentation
- Improves docs for updating on bare-metal installations

## Translation
- Adds Basque and Russian translations (thanks @aisaivia & @jeffscrum)

# v0.18.0

## Features
- Adds feed on homepage for logged in users
- Adds customizable "About" section to the homepage (read [here](https://wanderer.to/run/frontend-configuration/about) to learn more)
- New Maps: OpenHikingMap, CyclOSM
- New map overlays: hiking, biking, mountain biking & skiing routes
- New POI overlays: e.g. grocery stores, campsites, water sources etc.
- Complete overhaul of the route drawing/editing feature
- Adds option to crop routes when editing
- Adds undo/redo to route editing
- Adds option to manually recalculate elevation data when editing a route
- Adds automated elevation correction when uploading trails/summit logs directly
- Directions to a trail head are now provided by OpenStreetMap
- Non-pulbic trails can now be shared with guests via a public share link
- Adds route previews on lower zoom levels in the world map
> [!NOTE]
To display the previews for each track on the world map, wanderer computes encoded polylines for each track on startup. Depending on the amount of trails in your instance, it can take several minutes until all trails are fully indexed and searchable.
- 3D terrain is now also available in the world map
- Trail category is now displayed in search results

## Bug fixes
- Custom categories with spaces are now handled correctly
- Avoid reuploading all trails when updating a list
- Fixes build dependencies for building from source (thanks @slothful-vassal)
- Add headers to nominatim requests to comply with usage policy
- Reset pagination when updating filters

## Thanks

A big thanks goes to @cugu for doing a lot of GitHub house keeping and submitting various, helpful PRs while I was gone!
Another big shoutout has to go to @vcoppe and [gpx.studio](https://github.com/gpxstudio/gpx.studio). Their code was a huge help implementing the various map overlays and GPX editing functionality that was added in this patch.


# v0.17.2
## Features
- Trails in the map view can now be sorted
- Adds ogp metadata tags for SEO
- Public profiles are now accessible by anonymous users
- A trail's direction can now be reversed in the editor
- Adds localization for the calendar component (thanks @james-geiger)

## Bug fixes
- Waypoint descriptions are now properly formatted
- The summit log table on the statistics page shows data again
- Fixes bug that caused lists to disappear when having more than 5 lists
- Removing the hillshading URL is now possible
- Clicking on a category on the homepage links to the correct trails page again
- Fixes bug that caused trail to disappear when switching map style to OpenTopoMap
- Trails are now correctly marked as "(Not) Completed" when adding (deleting) a summit log
- Allow links to other sites when hosting a private instance

# v0.17.1

## Features

- Adds batch actions for trails. You can now select multiple trails from the list and add them to a list, for example. Big thanks to @slothful-vassal for the PR
- If a trail has more than two tags they are now toggleable on trail cards for less visual clutter. Thank to @briannelson95 for the PR
- The wanderer.to homepage now contains a dedicated "Servers" section where public instances are listed

## Bug fixes
- Searching for a trail on the homepage does no longer result in 404
- An actor's username and preferred username are no longer switched
- Accesing your own private profile no longer throws an error
- Reverse geocoding location lookup now also properly works when uploading a trail through the API
- Both trail's and summit log's duration is now stored in seconds for consistency
- All federated requests are now properly signed
- Fixes GPX parser to deal with empty tags
- Fixes bug that caused only 30 entries to be displayed in the statistics
- The "Add to list" button is available again when creating a trail
- Fixes bug that prevented saving lists with a large number of trails
- Fixes "Copy link" button when sharing lists
- Adds missing namespace to activitypub actor endpoint

# v0.17.0
> [!CAUTION]
This release contains breaking changes. They are marked with a ⚠️.  
**Please update to version v0.16.5 first before updating to v0.17.0.**

## Configuration
Check the reopsitory's [`docker-compose.yml`](https://github.com/open-wanderer/wanderer/blob/main/docker-compose.yml) for a valid configuration.

- ⚠️ The PocketBase environment variable `POCKETBASE_ENCRYPTION_KEY` is now required. It requires a valid 32 character AES key as its value. To generate a key, run `openssl rand -hex 16`.
- ⚠️ The PocketBase environment variable `ORIGIN`is now required. It must be set to the public IP or hostname (including the port) of your wanderer frontend and must equal the value set for the frontend's `ORIGIN` environment variable.

## Features
- Adds federation
- Adds rich text editor for descriptions and comments
  
## Docs
- Adds documentation for federation
- Restructures the documentation in three distinct parts (for users, admins & developers) for better separation of concerns

## Translation
- New language: Russian (thanks @jeffscrum)

# v0.16.5

## Features
- Further performance improvements when showing large amount of trails on the map
- Elevations are now recalculated when importing trails leading to improved elevation gain/loss calculation

## Bug fixes
- Tags are now properly displayed for trails on the front page
- Direct links to a list now properly load the trails in the list
- Fixes bug that caused trails with waypoints being rejected by the upload API
- Fixes duration for summit logs imported from komoot
- Fixes performance issues when loading trails with summit logs or waypoints
  
# v0.16.4
## Security
> [!CAUTION]
Fixes a critical vulnerability where, in rare cases, registered users could temporarily inherit another user's session. This was caused by an incorrectly scoped PocketBase instance being shared across concurrent requests on the server.

Impact:
  - Affects all versions prior to v0.16.4
  - Risk of temporary user session mix-up during concurrent requests

Fix:
  - Authentication is now correctly isolated per request
  - Session handling is fully secured on both client and server

Action Required:
  - Please update to v0.16.4 immediately and restart your wanderer instance to apply the fix

# v0.16.3
## Features
- Adds option to add waypoints directly by uploading photos with EXIF data
- Performance improvemtents when loading acitivities
- Major performance improvements when displaying multiple tracks on the map
- Adds ENV variables to configure pocketbase SMTP settings

## Bug fixes
- Fixes untranslated trail difficulty in table view
- Fixes wrong file extension when exporting trails on mobile
- Completed tours synced from komoot are now also marked as completed in wanderer
  
## Docs
- Updates ENV variables section to reflect changes mentioned above

# v0.16.2
## Features
- Adds various settings for route calculations
- Trails with no photos will now have an autogenerated route preview as the thumbnail
- Pressing "M" in the map view will hide the trail
- Reduces data when loading lists (thanks @slothful-vassal) 
- Trails are no longer automatically marked as completed upon creation. You will need to create a summit log manually to do so
- If SMTP settings are present, new users will be asked to confirm their email address
  
## Bug fixes
- Fixes bug that prevented totals from getting updated when creating a new route
- Comments in GPX files are now ignored when importing from the client side
- Fixes issue that prevented oAuth registered users from saving their settings
- Fixes bug that prevented new users from commenting
- The stats page now correctly shows more than 30 activities

## Docs
- Fixes allowed values for trail difficulty in API reference
- Fixes env var descriptions
- Updates oAuth docs to reflect changes in PocketBase


# v0.16.1
## Features
- Trail filter settings are now saved when you visit a trail and come back
- Trail descriptions can now be up to 10000 characters long
  
## Bug fixes
- Fixes error in the KML file parser
- Fixes error that caused trails to disappear from the map when switching styles
- Fixes route point numbering when deleting in-between route points
- Fixes bug that caused integration secrets to be encrypted multiple times (thanks @Kami)
- Improves error handling when encountering unexpected data while syncing integrations
- Fixes a bug that allowed unregistered users to access the list creation page
- strava activities with no or empty GPS data are now ignored (thanks @dyuri)

## Docs
- Multiple updates by the community to increase clarity and update outdated info (thanks @huggenknubbel, @Kami)

# v0.16.0
> [!CAUTION]
This release contains breaking changes. The necessary migrations will happen automatically.
**Please update to version v0.15.2 first before updating to v0.16.0.**

## Maintenance
- Updates to PocketBase v0.26.1
- Bumps required go version to >= 1.23.0

## Features
- Introduces tags for trails
- Adds support for KMZ files
- Waypoints can now be created by clicking on the map when creating a new trail
- Adds support for videos

## Bug fixes
- Fixes map trail bounding box to include public and shared trails
- Fixes bug that caused orphan waypoints and summit logs
- The default language is now set correctly after registering
- Non-highlight photos from komoot are now synced correctly
- Fixes bug that prevented newly created trails from being saved again
- Fixes calculation of the total trail distance
- Waypoint map markers are now removed correctly when editing a trail
- Trails with no category can now be added to lists
- Trail shares are now persisted correctly in meilisearch
- Fixes pagination when a URL parameter is present

# v0.15.2
## Features
- Password fields now have a hint if you surpass the maximum password length (72)

## Bug fixes
- Fixes bug that prevented strava activities with heartrate data being imported
- Fixes bug that prevented users from creating new summit logs
- Fixes unclear error messages when saving integrations
- Fixes login issues for wanderer instances hosted via http


# v0.15.1
## Features
- You can now choose to sync only completed or planned tours from komoot
- Toast messages now stack

## Bug fixes
- Fixes bug that prevented the komoot integration from toggling on
- Fixes bug that caused orphaned summit logs
- Fixes bug that prevented users from saving an updated trail


# v0.15.0
## Features
- Integrations: you can now sync your strava and komoot trails directly with wanderer. [Learn more](https://wanderer.to/guides/integrations/).
- Updates the trail details view to give a clearer idea of the trail's course
- Improved trail import dialog
- Duplicate detection when importing trails
- Adds option to import a trail directly from a URL
- Significant preformance improvements when displaying trails in the map view (allows for up to 500 trails to be displayed at once)
- Improves calculation of total elevation gain and loss by apllying a smoothing function (thanks @gri38)

## Bug fixes
- Fixes a bug that caused batch import jobs to fail if a filename contained a comma
- Fixes trail card height issues
- Fixes bug that caused some trails to be hidden from the list view
- Fixes response headers to be <4kB to prevent crashing default reverse proxy configs
  
# v0.14.0
> [!IMPORTANT]
> This release introduces significant updates, including the migration of the frontend to [Svelte 5](https://svelte.dev/blog/svelte-5-is-alive). While the migration has been rigorously tested, there is a possibility that some features may not function as expected. We encourage you to report any issues you encounter. Additionally, the location search functionality has been transitioned from a locally hosted meilisearch index to nominatim. This upgrade offers substantially improved location search capabilities within wanderer. As a result, the custom meilisearch docker image (`flomp/wanderer-search`) is now deprecated. You can safely replace it with the official meilisearch image (`getmeili/meilisearch:v1.11.3`) in your `docker-compose.yml`.

## Maintenance
- Migrates to Svelte 5
- Removes the cities500 index from meilisearch

## Features
- Switches location search to nominatim
- Lists are now fuzzy searchable from the searchbar on the frontpage, in the map view and in the list view

## Bug fixes
- Fixes a bug that caused new users to not be able to save their settings
- The default language is now set to the browser language after registering a new user
- Moves the user biography out of the auth cookie to decrease cookie size

# v0.13.2

## Security
- Fixes potential XSS attack vector in waypoint and summit log map popups

## Features
-  Adds page loading bar
-  Improves route editor interface
-  Adds location search to trail create and edit form
-  You can now focus the map on your geolocation
-  Updates max. photo size for waypoints, summit logs and trails to 20MB

## Bug fixes
- Fixes bug that caused new users to not be redirected after registering
- Fixes bug that caused map coordinates to not wrap properly
- Fixes bug that caused new users to not be able to create lists
- Clicking on an icon in the waypoint icon picker now picks the correct icon
- Fixes bulk auto-upload
- Deleting an account now properly cascade deltes all associated objects from the database

## Translations
- New translation: Spanish (thanks to @xccose)
- Updated translations (thanks to all contributors)

# v0.13.1

## Features
- Improves loading speed of the home page
- Improves server side rendering of certain components

## Translations
- Various additions across multiple languages (thanks to all contributors)

## Bug fixes
- Fixes a bug that hid the map on some sites on mobile devices
- Fixes responsive layouts on mobile devices

# v0.13.0
## Features
- Adds a profile page with timeline, trails and stats of the respective user
- Adds notifications (on the website and via email) for various events (e.g. a new comment on your trail). Notifications can be toggled in the settings.
- You can now follow other users
- Settings page overhaul:
  - Clearer setting sections
  - Option to add a personal biography
  - New privacy settings page
  - New notification settings page
- Lists can now be public
- Lists can now be filtered and sorted
- Trails can now be displayed as a table (thanks @tofublock)
- Minor quality of life improvements:
  - more descriptive error messages
  - uniform empty states

## Bug fixes
- Fixes bug that caused trails to not be displayed for new users
- Fixes various bugs related to improper API data validation

## Docs
- Improves and updates API reference
- Improves clarity of "From source installation" guide

# v0.12.0
> [!CAUTION]
This release contains breaking changes. Most migrations will happen automatically, but you will need to take action in two places that will be clearly marked ⚠️ further down.

## Maintenance
- Updates to meilisearch version 0.11.3. 
- ⚠️ meilisearch indices are not compatible across minor versions. This means you will need to rename or delete your [`data.ms`](https://github.com/open-wanderer/wanderer/blob/8635de78b9f1510e2316b08e605b175a2615f4db/docker-compose.yml#L19) folder on your host system to force meilisearch to rebuild the index on the next start (note that this can take a little while). 

## Features
- Adds password reset email function for users (see [docs](https://wanderer.to/guides/authentication/#forgot-your-password) for more info)
- You can now add photos to your summit logs
- Complete rewrite of the map logic switching from raster to vector tiles

⚠️ Custom raster tilesets added via `Settings -> Display -> Tilesets` will no longer work. You will have to delete them for the map to show correctly. Tileset URLs must now point to a valid `style.json` describing a vector tileset (see [docs](https://wanderer.to/guides/customize-map/#custom-map-styles) for more info).
- 3D Terrain and Hillshading are now available (see [docs](https://wanderer.to/guides/customize-map/#terrain--hillshading) fore more info)
- Adds two more default map styles: CARTO Light & Dark
- Adds loading animations for trail lists

## Bug fixes

- Fixes bug that caused a new trail to be created instead of updated when uploading a new GPS data source to an existing trail
- Fixes bug that caused trails to throw a 404 error when they had summit logs created before v0.11.0
- Waypoint markers can now also be dragged after a trail was saved
- Fixes issue with GPX export when using Google Chrome (thanks [@tofublock](https://github.com/tofublock))

## Miscellaneous
As the number of contributors to this project continues to grow (which I’m very happy about), I’ve set up a [Discord channel](https://discord.gg/MdpybUHc) for more direct communication. If you’re interested in helping with wanderer, feel free to join!

# v0.11.0
## Features
- Other user's profiles can now be viewed
- The summit log author is now listed in the summit log table
- The trail author is now listed for every trail
- Trails can now be filtered by author
- Users will now receive an error message when they try to upload a photo that is too large
- Updated 3D Model on front page
  
## Bug fixes
- Waypoints and summit logs of shared trails are now properly displayed
- Fixes missing translation for trail categories
- Fixes events in profile calendar

# v0.10.1
## Features
- Adds elevation loss to trails. Please note that trails created before this version will have a default elevation loss of 0. Edit & save to update.
  
## Bug fixes
- Fixes bug that caused auto-added summit logs to not have distance, durtaion etc.
- Fixes error in the auto-upload feature
- Fixes access permissions for profile page
- A summit log is now also created automatically when you upload a trail directly
- Fixes link to the API documentation in footer
  
# v0.10.0
## Features
- A new summit log entry is now added automatically when uploading a new GPX file for a new or existing trail
- GPX files can now be attached to summit logs
- Adds a new profile page with filterable statistics derived from summit log GPX data
- When importing a GPX file the filename will be used as a fallback
  
# v0.9.0
## Features
- Complete visual overhaul of the list page
- Lists can now be shared with other users
- Updates visual style for waypoints

## Bug fixes
- Fixes a bug that caused categories not to load properly on page reload
- Fixes icon picker suggestions for waypoints
- Fixes a bug that would prevent public and shared trails from showing up in the overview


# v0.8.2
## Features
- The pagination is now available at top and bottom
- HEIC image format is now supported
- Exporting only a trail without summit logs or photos will create a single file instead of a ZIP folder
- The current page is now remembered when navigating back to the trail overview

## Bug fixes
- Fixes map height when viewing a trail in detail view

# v0.8.1
## Features
- Public and shared trails can now be exported and printed

## Bug fixes
- Correctly adds the xmlns header to exported GPX files
- Fixes detail view for shared and public trails
- Fixes bug that caused the default category to be re-applied when editing a trail


# v0.8.0
## Features
- The settings page layout got a complete visual overhaul
- You can now change your email and password from the web UI
- You can import GPX, KML, TCX, and FIT files directly through the UI or using the API
- Exporting all trails at once is now possible on the settings page
- Additional custom map tile sets can now be added via the settings page

## Bug fixes
- Added multiple missing translations
- The hotline metric selector icons are now radio buttons instead of checkboxes


# v0.7.3
## Features
- Adds support for FIT files
  
## Bug fixes
- Fixes display issue for the filter panel in the map view

## Translations
- adds Italian translation (thanks to [lukasitaly](https://github.com/lukasitaly))
  
## Bug fixes
- Icons in dropdown menus are now displaying properly again
- The trail id is now returned when using the upload API endpoint

# v0.7.2
## Bug fixes
- Icons in dropdown menus are now displaying properly again
- The trail id is now returned when using the upload API endpoint

# v0.7.1
## Features
- A warning is now displayed if the ORIGIN environment variable is misconfigured
  
## Bug fixes
- Fixes login for http connections
- Trails are now properly sorted across all pages

# v0.7.0
## Features
- Trail sort and sort direction are now remembered through a page reload
- You can now pick between OpenStreetMaps and OpenTopoMaps tiles
- The gradient track line can now display altitude, slope, and speed
- A waypoint's coordinates can now be inferred from a photo's EXIF data

## Docs

- Added a guide for custom categories


# v0.6.1
## Bug fixes
- Fixes a bug that would show wrong comments under a trail
- Fixes an overflow issue in list views
- Settings are now created properly when signing up with OAuth
- Fixes a bug that caused properly named trails to get a generic name

# v0.6.0
## Features
- You can now share trails with other users by selecting "Share" from the trail contextmenu. You can set the permission level as "View" or "Edit".
- Adds missing translations

## Bug fixes
- Fixes a bug that prevented comments from showing up
- GPX files without a name in the metadata section will now receive a generic name when uploaded through the API

# v0.5.1
## Features
- You can now export trails as GPX or GEOJson files. Optionally you can include photos and summit book entries of the trail. This replaces the "Download GPX" function in previous versions.

## Bug fixes
- Fixes a bug that would prevent users from creating multiple summit log entries without reloading the page
- wanderer now takes the `<rte>` tag into account when displaying a trail on the map
- A trail's date attribute is now the current date by default

# v0.5.0

## ⚠️ Breaking changes ⚠️
- This version updates the index pattern of the meilisearch index. Please delete your `data.ms` folder before launching wanderer. The indices will be rebuilt on launch. Otherwise trail filtering will no longer work.

## Features
- Trails can now be filtered by date
- Elevation, slope and speed graphs are now also visible when creating a new trail
- When creating a new trail you now have the option to create a new route from scratch without uploading a GPX file. Press the "Draw a route" button and plan your new route directly in wanderer. We use [valhalla](https://github.com/valhalla/valhalla) and their associated free [hosted service](https://gis-ops.com/global-open-valhalla-server-online/) to calculate the routes. To activate the feature make sure to set the PUBLIC_VALHALLA_URL environment variable on you wanderer-web service. See the current [docker-compose.yml](https://github.com/open-wanderer/wanderer/blob/main/docker-compose.yml) for a working configuration.

## Bug fixes
- Uploaded trails will now have a date if it can be parsed from the file

# v0.4.0
## Features

- Trails can now be printed to PDF. Select "Print" from the menu when viewing a trail.
- Trails can now have a date.
- You can now comment on trails
- Adds a setting to focus the map on all trails instead of a specific location

## Bug fixes
- Fixes a bug that would show a wrong date for summit logs for certain time zones (now really)
- Fixes a bug that prevented waypoints from showing up in public trails

# v0.3.2
## Bug fixes

- Fixes a bug that caused a 500 Internal Error to appear when viewing trails without an account

## Translations

- improves Dutch translation (thanks to [Vistaus](https://github.com/Vistaus))


# v0.3.1
## Features

- Max values for elevation gain and distance filters are now dynamically calculated based on your longest trail
- Disabling username/email & password auth in PocketBase is now reflected in wanderer's login UI

## Bug fixes

- Fixes a bug that prevented import trails from appearing in map view

## Translations

- adds Simplified Chinese translation (thanks to [icyleaf](https://github.com/icyleaf))

## Dependencies

- updates PocketBase to v0.22.7

# v0.3.0
## Features

- Trails can now be added to a list while editing or creating a trail. The trail must be saved at least once to add it to a list.
- wanderer now has an auto-upload folder. GPX files in this folder will be autmatically uploaded and converted to a trail. Read the [docs](https://github.com/open-wanderer/wanderer/wiki/API#auto-upload-folder) for more information.
- addded support for TCX and KML files. Note that this feature is still experimental. Please report any issues you encounter.
- added OAuth support. Read [here](https://github.com/open-wanderer/wanderer/wiki/OAuth) how to enable providers.
  
## Bug fixes

- Fixes a bug that would show a wrong date for summit logs for certain time zones
- added client side validation for usernames

## Translations
- adds French translation (thanks to [seb2020](https://github.com/seb2020))
- adds Hungarian translation (thanks to [sszemtelen](https://github.com/sszemtelen))


# v0.2.1
## Bug fixes

- summit book dates now show in the correct format for the current locale
- Fixes a bug that would overwrite trail names and descriptions when editing a trail

## Translations

- adds Dutch translation (thanks to [yves-bonami](https://github.com/yves-bonami))
- adds Polish translation (thanks to [ludrol](https://github.com/ludrol))
- adds Portuguese translation (thanks to [poVoq](https://github.com/poVoq))

# v0.2.0
## Features

- when creating/editing a trail you can now drag & drop photos into the photo section to upload them
- you can now attach photos to waypoints
- you can now edit the "Distance", "Elevation Gain" and "Est. Duration" fields
- waypoint markers can now be moved with drag & drop
- lists can now be displayed as a map showing all trails contained in the list
- you can now prevent users from signing up by setting the `DISABLE_SIGNUP` environment variable to `true`
- you can now upload GPX files via the API to create trails. Check the [documentation](https://github.com/open-wanderer/wanderer/wiki/API#upload-trails) for more info.
- the city index now includes states

> Note: for city states to show up in your search you have to delete your data.ms folder if you already have a previous installation of wanderer. The indices will then be rebuilt on startup.

## Docs

-  added complete API documentation

# v0.1.1
## Bug fixes

- Fixes a bug that would prevent trails longer than 20km from being displayed
- added BODY_SIZE_LIMIT env variable to docker compose to allow for bigger file uploads
- Fixes a bug that caused only 5 trails to be shown at a time
- Fixes a bug that would cause waypoints not to be deleted from the backend
- updated the default docker-compose.yml to include a secure MEILI_MASTER_KEY
- the default location field now sets the value correctly after clicking on a search result
  
## Docs

- updated the docs to include BODY_SIZE_LIMIT

# v0.1.0 
- Initial release
