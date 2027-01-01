# Wanderer Plugin SDK for Go

TinyGo-compatible helpers for Wanderer WASM plugins.

```go
import "github.com/open-wanderer/wanderer/plugins/sdk"
```

The SDK contains only plugin-side protocol types and host-function helpers. It
does not depend on Wanderer core or PocketBase.

Common protocol types:

- `ListInput`, `ListOutput`, `TrailImport`, `Track`, `Waypoint`, `Photo`
- `RefreshSessionInput`, `RefreshSessionOutput`
- `TrailSendInput`, `TrailSendPlan` (legacy one-request send)
- `TrailSendV2Input`, `TrailSendV2Output`, `TrailSendWaypoint`, `TrailSendResult`
- `HostRequestSpec`, `HostResponse`, `PluginError`

Provider HTTP requests use connector targets. Plugins provide a connector name,
a relative path, and ordered query parameters; the host owns the final base URL,
path scope, redirects, TLS, and private-network policy. Public external media
URLs remain available only through `MediaSource{Type: "url"}`.

Host HTTP request bodies support JSON, `application/x-www-form-urlencoded`, and
multipart. Use `PostJSON` for JSON and `PostForm` for ordered form fields. Any
request body, including a login form POST, is governed by manifest
`permissions.uploads.maxBytes` and `permissions.uploads.contentTypes`; in this
contract "uploads" means plugin-to-provider request bodies, not only media/file
uploads.

Set `HostRequestSpec.FollowRedirects` to `sdk.Bool(false)` when a plugin needs
to inspect a redirect response itself, for example to collect `Location` and
`Set-Cookie` during a provider login flow. `HostResponse.HeaderValues` is the
only response-header representation and preserves all values. Prefer
`FirstHeader` for scalar headers and `HeaderValuesFor` for headers that can
appear more than once.

Plugins can emit host-visible logs with `LogDebug`, `LogInfo`, `LogWarn`, and
`LogError`. Log levels are strict (`debug`, `info`, `warn`, `error`) and
messages must be non-empty. Use logs for short diagnostics and timing markers;
they are best-effort and should not be part of plugin control flow.

Small sync helpers are included for the repeated mechanics that every provider
needs:

- `StringField` / `StringOption`
- `IntState`
- `IntOption`
- `KnownIDs`
- `SyncLimit`
- `NextPageState`

Additional TinyGo-compatible helper packages:

```go
import sdkgpx "github.com/open-wanderer/wanderer/plugins/sdk/gpx"
import "github.com/open-wanderer/wanderer/plugins/sdk/polyline"
```

- `gpx` writes simple GPX 1.1 track documents from provider track points.
- `polyline` decodes Google-style encoded polylines and provides small helpers
  for coordinate scale normalization, coordinate swap detection, and mapping
  shorter elevation arrays onto track points.

## Sending routes and waypoints

Declare `prepare_trail_send.v2` and `supports: {"waypoints": {}}` in its
capability. Manifest version remains `1.0`. Omitting `supports.waypoints`
advertises route sending only. Unknown support keys and waypoint options are
rejected. The first v2 host supports plugins with zero or one auth context.
An older host invokes only an explicitly retained v1 export; a v2-only plugin
has no send function there. Upgrade the host and replace/reload the plugin
bundle together.

The host repeatedly calls the same export in one RuntimeSession. The fixed
`TrailSendV2Input` includes current database waypoints, requested features, and
the previous response or error. Return exactly one of `NextRequest` and
`Result`. The host executes requests through its policy and auth layer.
Direct `http_request` is blocked during planning exports; authentication
preparation remains host-managed. JSON `State` exists only for the running
send. Optional `Progress` records confirmations after a 2xx response. Later
outputs must not contradict confirmed components or replace the known destination.
After an execution error or non-2xx response, the export may be called once
more to return a final, non-`complete` `Result`. The host will not execute
another `NextRequest`. `PreviousError.Execution` is `not_sent` only when
the request was rejected before entering the HTTP client, otherwise `unknown`.

V2 prepares session authentication once and uses the stored OAuth token without
refreshing it. The host pins the complete stored credentials and effective
config, and rechecks connection ownership, enabled state, and trail access
before provider requests. Credential rotation or revocation stops the send.

Each `TrailSendWaypoint.ID` identifies one requested point. Component statuses
are `transferred`, `not_transferred`, or `unknown`; overall statuses are
`complete`, `partial`, `failed`, or `unknown`. The host checks IDs and derives
`WaypointCounts`. Warnings and reasons are normalized code strings, never
provider bodies. Generic symbol mapping may warn while retaining the waypoint.
`complete` requires confirmation of the route and every requested point.

The temporary GPX upload omits root `wpt` elements and receives current points
as structured data. A route-only v2 send has an empty waypoint list. Stored
GPX bytes and v1 uploads remain unchanged. Multipart `trail` and `trail.gpx`
refer to the host copy; plugin-generated file bytes are outside this contract.
The host retains the original GPX encoding: UTF-8 (with or without a single
leading BOM), ASCII, ISO-8859-1 and its XML aliases, or Windows-1252.
Conflicting BOMs or unsupported encodings such as UTF-16 are rejected before
any upload.

The host allows at most 12 HTTP steps, two minutes total, 32 KiB of state,
up to 4 MiB per response (subject to existing host and manifest limits), and
20 MiB of serialized plugin input. V2 GPX is limited to 8 MiB; requested
waypoints count toward the serialized input budget and are not truncated.
Mutating requests do not follow redirects. A failed worker
session or a partial or unknown transfer is not replayed automatically. There
is no durable receipt or resume API, and a lost browser response cannot
reliably be recovered after reload. Starting a separate send may create
another route.
