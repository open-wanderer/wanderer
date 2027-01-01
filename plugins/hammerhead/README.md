# wanderer Hammerhead WASM plugin

WASM/Extism version of the Hammerhead provider for wanderer.

This plugin exports the wanderer plugin-system ABI:

- `list_routes_v1`
- `list_activities_v1`
- `refresh_session_v1`
- `prepare_trail_send_v1`
- `prepare_trail_send_v2`

## Sending waypoints (0.2.0)

The additive v2 capability sends the current structured waypoints as native,
route-scoped Hammerhead POIs. The host prepares session authentication; the
planner performs no HTTP calls. When there are waypoints and the upload returns
a usable route ID, it plans a read, POI update and single verification read.
The PUT uses an editable-field allowlist and preserves opaque values within
those fields. Unknown icons use the generic POI type with a warning. Points
more than approximately 120 metres off the route are sent without a cue hint.
Waypoint elevation has no native field and produces a warning.
Drinking/refill symbols such as the faucet, glass and bottle use native
`water`; Wanderer's waves icon (`water`, also used for natural bodies of
water) uses a generic POI with a warning rather than implying drinking water.

Under **Settings → Plugins → Hammerhead → Route sending**, **Include
waypoints** starts on for new connections set up in the web app. You can turn
it off before saving, even before activating the plugin. Existing connections
keep their saved preference and stay off if no preference was saved. With it
on, v2 sends the current wanderer waypoint records, not the original `<wpt>`
entries. With it off, v2 removes source GPX waypoints from the temporary upload.
Click the Hammerhead logo in
**Send to …** to send directly. V1-only plugins keep the original request, and
Hammerhead's v1 export is unchanged.

If no waypoints are requested or the selected scope has none, synchronous
upload success completes the send without another request. In the web picker,
clean success closes with a short toast, not a link or counts. Exceptions stay
inline and may offer a safe destination link; check the destination before
sending again after a partial or uncertain result. The host never guesses a
route ID from a header or URL. With waypoints,
successful upload without a usable ID is partial: the route was sent but no POI
update was attempted. An upload returning `202 Accepted` is unconfirmed and
does not trigger a follow-up. If even the minimum waypoint confirmation
cannot fit within the host’s 4 MiB per-response limit, Hammerhead stops before
uploading. This is distinct from the 20 MiB plugin input limit. A later limit
or read-back problem can still leave a partial or unknown result; there is no
automatic resend. After an accepted PUT, verification requires the
same destination route ID and unchanged route geometry. The read can confirm
POIs in two forms:

- A full POI must match the sent ID, type, name, description, coordinates,
  source route ID, and both `notify` and `global` flags exactly.
- A compact POI contains only `type`, `name`, `description`, `location`
  (`lat` and `lng`), and `sourceId`. The ID and both flag keys must be absent,
  not null or present with any value. All returned fields must match exactly
  (an empty description is valid), and `sourceId` must be the destination ID.
  The content must identify exactly one point in both the current send and
  the read, regardless of order. A conflicting ID, duplicate content (even
  from a full record), or unaccounted-for existing POI prevents compact
  confirmation. Unrelated exact ID matches can still be confirmed.

Compact confirmation acknowledges the point only; it does not verify ID or
flag retention. Neither form verifies device delivery. Missing or nonmatching
data in a single read leaves the affected point unconfirmed, not proven lost.

V2 requires well-formed GPX in UTF-8 (optional BOM), ASCII, ISO-8859-1 (Latin-1)
or Windows-1252, up to 8 MiB. An oversized or unreadable/invalid file is rejected
before contacting the provider. The adapter never retries, resumes, or falls
back to v1. Check the destination before sending again if the result is partial
or uncertain.

Public Dashboard browser code checked on 2026-11-29:

- [RouteCard-CRxIJOCr.js](https://dashboard.hammerhead.io/assets/RouteCard-CRxIJOCr.js)
  uploads a multipart `file` using `POST /v1/users/{userId}/routes/import/file`
  without inspecting the response body.
- [routeReducerActions-CrXz110R.js](https://dashboard.hammerhead.io/assets/routeReducerActions-CrXz110R.js)
  reads `GET /v1/users/{userId}/routes/{id}` and saves the route object with
  `PUT` to that path, including `pointsOfInterest`, `routePolyline`, `name`,
  `source`, `routingType`, `routingConfig`, `waypoints`, `surfaceSummary`,
  `stemSheet` and `collections`.
- [routes_._id-BSlZ0G2p.js](https://dashboard.hammerhead.io/assets/routes_._id-BSlZ0G2p.js)
  constructs POIs with `id`, `type`, `name`, `description`, `location`,
  `sourceId`, `notify` and `global`; the Dashboard generates UUIDv4 IDs for local
  POIs. The adapter uses UUIDv5 IDs scoped to the destination route and local
  waypoint; acceptance of that UUID version by the server remains unverified.
  The route view calls the polyline decoder in
  [map-C87XOryj.js](https://dashboard.hammerhead.io/assets/map-C87XOryj.js) with
  standard precision `1e5`.
- [ZoomBrush-DbG6djKQ.js](https://dashboard.hammerhead.io/assets/ZoomBrush-DbG6djKQ.js)
  uses a cue proximity threshold of less than 120 metres. The adapter
  approximates that distance using a local projection.

The Dashboard does not inspect the upload response shape, so it does not prove
its route-ID format. The parser accepts an unambiguous object with `id` or a
singleton array of such an object, and checks that the subsequent read refers
to that ID before updating it. These public assets are not proof of the
upload response shape or live provider behavior. The write and verification
are covered by synthetic tests for both full and compact replies. Automated
verification does not establish Karoo behavior. The official OAuth API has
no declared waypoint support.

## Build

Install TinyGo, then run:

```sh
make build
```

The plugin bundle is written to `dist/hammerhead/`. Copy it below
`data/plugins` or run `make plugins-install-local` from the repository root to
install all bundled plugins locally. For testing, use an isolated installation
rather than replacing an existing plugin bundle.

## Updating the plugin bundle

Historical note: Version 0.1.2 fixed the elevation scale in new Dashboard activity
imports and used the existing manifest 1.0 contract. That version was tested with
wanderer v0.21.0.

Download and extract the Hammerhead archive from the release assets, then
replace the installed `data/plugins/hammerhead` bundle, including both
`plugin.json` and `plugin.wasm`. Restart the backend and open Hammerhead's
information dialog in Plugins settings to verify that the displayed version
matches the downloaded bundle. Updating the Docker image alone does not replace
an installed plugin bundle. Previously imported GPX files are preserved.

## Development

```sh
GOCACHE=/tmp/wanderer-go-cache go test ./...
make manifest
```
