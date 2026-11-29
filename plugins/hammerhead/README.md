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
planner performs no HTTP calls. It plans an upload, reads the created route,
updates its POIs, then reads it again to verify the track and each waypoint.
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

Results distinguish complete, partial and uncertain outcomes and retain a
destination route ID when the upload returned one. The adapter neither retries
nor resumes a send. Check the destination before sending again if the result
is partial or uncertain. See [the isolated build and test guide](WAYPOINT-TEST.md).

The implementation is based on public Dashboard bundles observed on 2026-10-17:

- [RouteCard-C7YS_GGi.js](https://dashboard.hammerhead.io/assets/RouteCard-C7YS_GGi.js)
  uploads a multipart `file` using `POST /v1/users/{userId}/routes/import/file`.
- [routeReducerActions-CJwfJpuE.js](https://dashboard.hammerhead.io/assets/routeReducerActions-CJwfJpuE.js)
  reads `GET /v1/users/{userId}/routes/{id}` and saves the route object with
  `PUT` to that path, including `pointsOfInterest`, `routePolyline`, `name`,
  `source`, `routingType`, `routingConfig`, `waypoints`, `surfaceSummary`,
  `stemSheet` and `collections`.
- [routes_._id-uKHtJMn0.js](https://dashboard.hammerhead.io/assets/routes_._id-uKHtJMn0.js)
  constructs POIs with `id`, `type`, `name`, `description`, `location`,
  `sourceId`, `notify` and `global`; the Dashboard generates UUIDv4 IDs for local
  POIs. The adapter uses UUIDv5 IDs scoped to the destination route and local
  waypoint; acceptance of that UUID version by the server remains unverified.
- [ZoomBrush-lC7COxte.js](https://dashboard.hammerhead.io/assets/ZoomBrush-lC7COxte.js)
  supplies native types and the approximately 120-metre cue proximity rule.
  Its `la` helper checks `distance >= 0 && distance < 120`; the imported distance
  helper in [map-DSjjXI6V.js](https://dashboard.hammerhead.io/assets/map-DSjjXI6V.js)
  uses `{units: "meters"}`. The adapter approximates that distance using a local
  projection with the same threshold.

The Dashboard does not inspect the upload response shape, so it does not prove
its route-ID format. The parser accepts an unambiguous object with `id` or a
singleton array of such an object, and checks that the subsequent read refers
to that ID before updating it. The verification read must return the expected
track and POIs with their fields intact. This was exercised against synthetic
responses only. Endpoint and upload-response compatibility, retention of UUIDv5
IDs and POI fields, and Karoo display and hint behaviour still need a
manual check. The official OAuth API has no declared waypoint support.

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
