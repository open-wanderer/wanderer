# wanderer Hammerhead WASM plugin

WASM/Extism version of the Hammerhead provider for wanderer.

This plugin exports the wanderer plugin-system ABI:

- `list_routes_v1`
- `list_activities_v1`
- `refresh_session_v1`
- `prepare_trail_send_v1`
- `prepare_trail_send_v2`

## Sending waypoints (0.2.0 test build)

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

The matching web client defaults to **Route only** using v2, which removes
source GPX waypoints from the temporary upload. **Route with waypoints** adds
the current wanderer records, not the original `<wpt>` entries. V1-only
plugins keep the original request, and Hammerhead's v1 export is unchanged.

If no waypoints are requested or the selected scope has none, synchronous
upload success completes the send without another request. A usable route ID
is shown when available, never guessed from a header or URL. With waypoints,
successful upload without a usable ID is partial: the route was sent but no POI
update was attempted. An upload returning `202 Accepted` is unconfirmed and
does not trigger a follow-up. After an accepted PUT, exact POI matches are
confirmed; missing or nonmatching data in one read is not proof of loss.

V2 requires well-formed GPX in UTF-8 (optional BOM), ASCII, ISO-8859-1 (Latin-1)
or Windows-1252, up to 8 MiB. An oversized or unreadable/invalid file is rejected
before contacting the provider. The adapter never retries, resumes, or falls
back to v1. Check the destination before sending again if the result is partial
or uncertain. See [the isolated build and test guide](WAYPOINT-TEST.md).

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
were exercised against synthetic responses only. Endpoint compatibility,
retention of UUIDv5 IDs and POI fields, and Karoo behavior still need a manual
check. The official OAuth API has no declared waypoint support.

## Build

Install TinyGo, then run:

```sh
make build
```

The plugin bundle is written to `dist/hammerhead/`. Copy it below
`data/plugins` or run `make plugins-install-local` from the repository root to
install all bundled plugins locally. For the waypoint test build, follow the
isolated test guide above instead of replacing an existing installation.

## Updating to 0.1.2

Version 0.1.2 fixes the elevation scale in new Dashboard activity imports and
uses the existing manifest 1.0 contract.
0.1.2 is tested with wanderer v0.21.0.
Download and extract the Hammerhead archive from the release assets, then
replace the installed `data/plugins/hammerhead` bundle, including both
`plugin.json` and `plugin.wasm`. Restart the backend and open Hammerhead's
information dialog in Plugins settings to check for version 0.1.2. Updating the
Docker image alone does not replace an installed plugin bundle. Previously
imported GPX files are preserved.

## Development

```sh
GOCACHE=/tmp/wanderer-go-cache go test ./...
make manifest
```
