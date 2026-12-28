---
title: Environment configuration
description: How to configure <span class="-tracking-[0.075em]">wanderer</span> with environment variables
---

Global settings for <span class="-tracking-[0.075em]">wanderer</span> can be adjusted via environment variables. If you deployed <span class="-tracking-[0.075em]">wanderer</span> with docker you can set them in the `.env` file next to your `docker-compose.yml` (see [`.env.example`](https://github.com/open-wanderer/wanderer/blob/main/.env.example)). If you deployed <span class="-tracking-[0.075em]">wanderer</span> on bare-metal you can change the environment variables in the launch script.

## Common
These variables are shared between all three services.

| Environment Variable | Description                                                      | Default                                     |
| -------------------- | ---------------------------------------------------------------- | ------------------------------------------- |
| MEILI_URL            | IP or hostname (including the port) of your meilisearch instance | http://search:7700                          |
| MEILI_MASTER_KEY     | **Required.** Master API key for your meilisearch instance. Generate with `openssl rand -hex 32` |                                             |

## Meilisearch
Since we use an unmodified installation of meilisearch you can use all variables listed in meilisearch's documentation. You can find a full list over [here](https://www.meilisearch.com/docs/learn/configuration/instance_options).

| Environment Variable | Description                   | Default |
| -------------------- | ----------------------------- | ------- |
| MEILI_NO_ANALYTICS   | Disable meilisearch telemetry | true    |

## Pocketbase
| Environment Variable           | Description                                                                                                       | Default               |
| ------------------------------ | ----------------------------------------------------------------------------------------------------------------- | --------------------- |
| ORIGIN                         | Public IP or hostname (including the port) of your <span class="-tracking-[0.075em]">wanderer</span> frontend (must be the same as in the frontend config) | <http://localhost:3000> |
| POCKETBASE_ENCRYPTION_KEY      | **Required.** Valid 32 character AES key. Used to encrypt secrets. Generate with `openssl rand -hex 16`. Never change it after the first start, or stored secrets can no longer be decrypted |                       |
| POCKETBASE_PROXY_SECRET        | **Required.** Authenticates `web` → `db` requests for inbound ActivityPub delivery and geocoding. Use the **same** value on both services; missing or mismatched values fail closed. Generate with `openssl rand -hex 32`. |                       |
| POCKETBASE_CRON_SYNC_SCHEDULE  | Valid cron expression. Sets how often installed plugins are synced                                                | 0 2 ** *             |
| POCKETBASE_PLUGIN_SYNC_COOLDOWN | How long a user waits after starting a sync of a plugin with "Sync now" before they can sync that plugin again, as a duration such as `15m` or `1h`. Counts per plugin, so switching on a second plugin still starts its first sync | `15m` |
| POCKETBASE_PLUGIN_SYNC_MAX_RUNNING | How many syncs may run at once, counting the scheduled sync, which waits for a free slot. The limit is server-wide. `0` turns "Sync now" off; the scheduled sync still runs. Capped at one below the number of plugin workers (`WANDERER_PLUGIN_WORKER_MAX`, by default the CPU count, at least 2), so one worker stays free for other plugin requests such as sending a trail | `2` |
| POCKETBASE_PLUGIN_SYNC_TIMEOUT | How long a sync started with "Sync now" may run before it is stopped, as a duration of at least `1s`, such as `30m`. A sync that is stopped continues with the remaining trails on the next run | `30m` |
| POCKETBASE_CRON_SEARCH_REPAIR_SCHEDULE | Valid cron expression. Sets how often the search indexes are compared with the database and repaired. The job can also be run from the Crons page of the PocketBase dashboard | `0 4 * * *` |
| POCKETBASE_SMTP_ENABLED        | Enables or disables SMTP functionality. Accepted values are true or false                                         | false                 |
| POCKETBASE_SMTP_SENDER_ADDRESS | The email address used as the "From" address in outgoing emails                                                   |                       |
| POCKETBASE_SMTP_SENDER_NAME    | The display name shown as the sender in outgoing emails                                                           |                       |
| POCKETBASE_SMTP_HOST           | The hostname or IP address of the SMTP server                                                                     |                       |
| POCKETBASE_SMTP_PORT           | The port number used to connect to the SMTP server                                                                |                       |
| POCKETBASE_SMTP_USERNAME       | The username used to authenticate with the SMTP server                                                            |                       |
| POCKETBASE_SMTP_PASSWORD       | The password used to authenticate with the SMTP server                                                            |                       |
| OIDC_SCOPES                    | Comma-separated OIDC scopes for the `oidc` provider. Only needed for providers that reject the defaults, such as OpenStreetMap (`openid`). See [Auth providers](/run/backend-configuration/auth-providers) | openid,profile,email |
| OIDC2_SCOPES                   | Same as `OIDC_SCOPES`, for the `oidc2` provider                                                                   | openid,profile,email |
| OIDC3_SCOPES                   | Same as `OIDC_SCOPES`, for the `oidc3` provider                                                                   | openid,profile,email |
| OIDC_TRUST_EMAIL               | Set to `true` to trust the email and display name of the `oidc` provider when it sends an email without an `email_verified` claim and no username, as Cloudflare Access does. See [Auth providers](/run/backend-configuration/auth-providers#providers-that-do-not-send-email_verified) | false                |
| OIDC2_TRUST_EMAIL              | Same as `OIDC_TRUST_EMAIL`, for the `oidc2` provider                                                              | false                |
| OIDC3_TRUST_EMAIL              | Same as `OIDC_TRUST_EMAIL`, for the `oidc3` provider                                                              | false                |
| REGION_ARCHIVE_CRON_SCHEDULE   | Valid cron expression (UTC). Sets when offline [region archives](/run/backend-configuration/region-catalogue) are rebuilt | 0 3 * * *             |
| REGION_ARCHIVE_EXTRACT_TIMEOUT | Maximum duration a single archive extraction may take, as a Go duration string (e.g. `45m`)                       | 30m                   |
| REGION_ARCHIVE_REBUILD_DAYS    | Age in days at which a region's vector archive is rebuilt from a newer Protomaps build                            | 7                     |
| REGION_ARCHIVE_WORLD           | `true` or `false`. Set to `false` to skip building the [world map archive](/run/backend-configuration/region-catalogue#world-map-archive), a download of about 45 MB from `build.protomaps.com` at the first start. An existing file is still served | true                  |

Manual sync limits apply within one backend process. Restarting it resets the cooldowns.

Plugin bundles and per-instance settings are not configured through environment
variables. Provider credentials and settings are configured on the plugins page.
See [Plugin installation](/run/installation/plugins) for installing runtime plugin
bundles and configuring self-hosted connector trust settings.

### Plugin workers

Set these variables on the `db` service (or in the backend's launch environment).
With the bundled `docker-compose.yml`, add them to `.env`; the `db` service loads
that file via `env_file`. For custom Docker setups without `env_file`, pass the
variables into the container environment explicitly (for example, with Compose's
`environment` configuration). A `.env` file used only for Compose interpolation
does not automatically populate the container environment.

| Environment Variable | Description | Default |
| -------------------- | ----------- | ------- |
| WANDERER_PLUGIN_WORKER_WASM_MEMORY_MIB | Maximum size of **each WASM linear memory**, in MiB (1 MiB = 1048576 bytes). Accepts integers from `2` to `4096` inclusive; unset, blank, malformed, overflowing, or out-of-range values (including `1`, zero and negatives) fall back to `256`, not unlimited and not clamped to `2`. | `256` |
| WANDERER_PLUGIN_WORKER_MAX | Maximum concurrent worker sessions in one backend process. Accepts positive integers; invalid values use the default. | Larger of `2` and the backend's logical CPU count |

New worker sessions inherit the backend environment. The memory setting is
applied when a worker first opens its plugin; restart the backend after changing
its launch environment. Each 64 KiB WASM page counts toward the limit (16 pages
per MiB). Memory is not eagerly allocated up to the configured limit.

The limit applies separately to the guest and Extism runtime linear memories.
A module whose minimum exceeds it cannot open; a growth request beyond it fails
before wazero allocates a larger backing buffer. A plugin may handle this refusal
or fail the call. Lower limits may reject otherwise valid plugins or larger jobs;
the default is not a guarantee that every provider workload fits.

Export input has an additional conservative safety bound: the configured limit
minus the Extism kernel's observed initial memory size (currently 1 MiB).
The pinned kernel initially accounts for only one 64 KiB allocator page despite
starting with 1 MiB of memory. Reserving its whole initial memory size leaves
metadata and page-rounding headroom after reset, avoiding unchecked input writes
in the pinned Go SDK. A 2 MiB cap therefore allows up to 1 MiB of decoded export
input; the 256 MiB default allows up to 255 MiB, still subject to the existing
smaller RPC frame limit. Empty input remains allowed.

Inputs above this bound are rejected before the SDK input write and end the
worker session with a generic fatal runtime error, not a guessed memory-exhaustion
cause. The bound may conservatively reject inputs that would otherwise fit and
does not reserve capacity for later guest allocations or HTTP responses. The
2 MiB configuration floor avoids a 1 MiB setting with no nonempty input budget
under this rule; explicitly choose at least `2`, since `1` falls back to `256`.

This is **not a hard worker RSS, Go heap, or aggregate backend memory limit**.
Go backing-buffer capacity, temporary allocations, compiled code, host buffers,
and multiple linear memories add overhead; concurrent workers multiply usage.
Choose the memory limit and concurrency together for the deployment's memory
budget. See [Runtime isolation](/develop/plugin-system#runtime-isolation) for
failure behavior.

## Frontend

| Environment Variable    | Description                                                                      | Default                             |
| ----------------------- | -------------------------------------------------------------------------------- | ----------------------------------- |
| ORIGIN                  | Public IP or hostname (including the port) of your <span class="-tracking-[0.075em]">wanderer</span> instance             | http://localhost:3000               |
| BODY_SIZE_LIMIT         | Adapter ceiling and multipart upload limit; K, M and G suffixes use powers of 1024, `Infinity` permits uploads of any size after sign-in | 2G                                  |
| PUBLIC_POCKETBASE_URL   | IP or hostname (including the port) of your pocketbase instance                  | http://db:8090                      |
| POCKETBASE_PROXY_SECRET | **Required.** Use the same shared proxy secret as on `db`. |                       |
| PUBLIC_DISABLE_SIGNUP   | Disables signup option for new users                                             | false                               |
| PUBLIC_PRIVATE_INSTANCE | Setting this to true will block visitors from viewing content without an account | false                               |
| PUBLIC_MAP_MAX_POLYLINES | Maximum number of polylines (route previews) to show simultaneously on the map, based on result density | 100 |
| UPLOAD_FOLDER           | Folder from which <span class="-tracking-[0.075em]">wanderer</span> auto-uploads trails                                   | /app/uploads                        |
| UPLOAD_USER             | Username for the account with which <span class="-tracking-[0.075em]">wanderer</span> auto-uploads trails                 |                                     |
| UPLOAD_PASSWORD         | Password for the account with which <span class="-tracking-[0.075em]">wanderer</span> auto-uploads trails                 |                                     |

### Visitor IP addresses

These settings are provided by [SvelteKit adapter-node](https://svelte.dev/docs/kit/adapter-node#ADDRESS_HEADER-and-XFF_DEPTH).

For a direct deployment, leave `ADDRESS_HEADER` unset. SvelteKit's Node adapter
uses the connection's socket address, which the web service forwards to
PocketBase. Behind a reverse proxy, configure these variables on the `web`
service only when the proxy is controlled and direct access to the web service
is blocked. The proxy must overwrite public forwarding headers with an
authoritative address or a controlled proxy chain.

| Environment Variable | Description | Default |
| -------------------- | ----------- | ------- |
| ADDRESS_HEADER | Trusted header used by adapter-node to resolve the client address, for example `X-Forwarded-For` | Unset (socket address) |
| XFF_DEPTH | When `ADDRESS_HEADER=X-Forwarded-For`, number of trusted proxy hops, counted from the right of the header | 1 |

For one controlled reverse proxy that overwrites `X-Forwarded-For` with the
visitor's address, set `ADDRESS_HEADER=X-Forwarded-For` and `XFF_DEPTH=1`.
For multiple proxies, match `XFF_DEPTH` to the trusted chain; do not trust an
arbitrary leftmost address supplied by the visitor. Misconfiguration lets
visitors forge the address used for rate limiting.

Configure PocketBase's [User IP proxy headers](/run/backend-configuration#visitor-ip-addresses)
and restrict access to the backend as described there. `POCKETBASE_PROXY_SECRET`
does not authenticate these IP headers.

## Map tiles & assets

These variables configure where the mobile app loads map vector tiles, fonts (glyphs), and sprites from. They are set on the `web` service. See [Custom map tiles & assets](/run/backend-configuration/map-tiles) for details.

| Environment Variable | Description                                                                                          | Default                                        |
| -------------------- | ---------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| TILE_SERVER_URL      | Vector tile URL template (`{z}/{x}/{y}`) served to the mobile app                                    | Protomaps API (requires PROTOMAPS_API_KEY)     |
| PROTOMAPS_API_KEY    | API key for the default Protomaps tile service; only used when TILE_SERVER_URL is unset              |                                                |
| MAP_ASSETS_URL       | Base URL for map fonts (glyphs) and sprites                                                          | https://protomaps.github.io/basemaps-assets    |

## Geocoding & Routing

| Environment Variable | Service | Description                                                    | Default                            |
| -------------------- | ------- | -------------------------------------------------------------- | ---------------------------------- |
| VALHALLA_URL         | `db` | Valhalla API URL. `db` uses it for auto-routing, the heights of drawn routes, navigation and "Follow roads" (the web editor and the app reach these through the `/api/v1/valhalla` endpoints of `web`), for the elevation gain and loss of uploaded files without elevation, and for "Update elevation with terrain data" in the trail and summit log menus and the editor; that item is hidden when it is unset. Unset or empty: the routing endpoints answer an error and `db` saves files without the elevation correction | none; the sample Compose file sets `PUBLIC_VALHALLA_URL` from `.env`, else `https://valhalla1.openstreetmap.de`, for `db` |
| NOMINATIM_URL        | `db`    | Nominatim API URL for search and reverse geocoding             | https://nominatim.openstreetmap.org |
| OVERPASS_API_URL     | `web`   | Overpass API URL used for map points of interest                | https://overpass-api.de             |

If a variable is unset, its service accepts the corresponding legacy
`PUBLIC_*_URL` variable, except `VALHALLA_URL`: `PUBLIC_VALHALLA_URL` is not
read. The sample Compose file passes a `PUBLIC_VALHALLA_URL` from `.env` to
`db` as `VALHALLA_URL` when `VALHALLA_URL` is unset, and `db` logs a warning
when the two name different instances.

:::caution[Upgrading a private Nominatim deployment]
Move any private Nominatim URL set only on `web` (`NOMINATIM_URL` or legacy
`PUBLIC_NOMINATIM_URL`) to `NOMINATIM_URL` on `db` before upgrading. If a
private, blank, or invalid Nominatim setting remains on `web` and `db` would
otherwise use public Nominatim, geocoding returns HTTP 502 rather than sending
search terms or coordinates there. To use public Nominatim intentionally,
remove the obsolete Nominatim settings from `web`.
:::

:::caution[Upgrading a deployment that sets VALHALLA_URL only on web]
Move `VALHALLA_URL` to `db` before upgrading. `web` no longer reads it, so with
a web-only setting auto-routing, route heights, navigation and "Follow roads"
answer an error until the variable is set on `db`. A value left on `web` is
ignored. `PUBLIC_VALHALLA_URL` is no longer read anywhere; rename it to
`VALHALLA_URL` and set it on `db`. Until then the sample Compose file passes
`PUBLIC_VALHALLA_URL` to `db` as `VALHALLA_URL`; other setups have routing off
until `VALHALLA_URL` is set.
:::

Use the final URL reachable from `db`; a URL without a scheme uses HTTPS.
An explicitly empty or invalid Nominatim setting on `db` disables geocoding
without falling back to the public service.

### Elevation of files without elevation

When a GPX file has no usable elevation, the backend asks Valhalla for the heights of its points and computes gain and loss from them. This applies to a file that is uploaded, saved through the API, logged as a summit or imported by a plugin. A file that carries its own elevation keeps it, so recorded barometric data is not replaced.

The measurement preview that the web editor, the summit log dialog, the bulk upload and the app use when a file is picked does not ask Valhalla. It shows the gain and loss stored in the file, which is 0 for a file without elevation, until the file is saved. The save then asks Valhalla, so each file costs at most one Valhalla request. The web editor's "Recalculate elevation data" and the menu item "Update elevation with terrain data" ask the backend, which asks Valhalla; the app's "Recalculate heights" while recording asks Valhalla through `web` and `db`.

The backend sends only the coordinates of the track points to Valhalla's `/height` endpoint. This includes private trails and plugin imports, so use a Valhalla instance you trust with that data.

If Valhalla is unreachable, answers with an error or returns unusable heights, or if `VALHALLA_URL` is unset or empty, the file is saved without the correction. Saving, updating and importing never fail because of it.

A save sent through PocketBase's batch API (`/api/batch`, off unless enabled in the PocketBase settings) runs inside one database transaction and is saved without the correction, so the database is never locked while the backend waits for Valhalla.

### Terrain correction of saved trails

The menu item "Update elevation with terrain data" for trails and summit logs, and the editor's "Recalculate elevation data", replace the stored gain and loss with terrain heights. They need `VALHALLA_URL` on `db`; clients read the availability from the backend.

One correction sends the record's points to Valhalla in requests of up to 20 000 points and waits at most 30 seconds. A failure leaves the record unchanged. A selection of several trails runs one request after another, so a long selection against the public Valhalla instance can hit its fair-use limits; the summary shows how many trails failed, and you can run them again later. The stored GPX file is never changed.

An empty `VALHALLA_URL` on `db` turns off routing and the elevation correction together; there is no separate switch for either. In the sample Compose setup, `VALHALLA_URL=` in `.env` does it.

## Custom CA certificates

If your API endpoints use certificates signed by a private CA, add the CA bundle and set `NODE_EXTRA_CA_CERTS` for the `web` service.
If Nominatim uses a certificate signed by a private CA, mount a CA bundle in
`db` that includes that CA and set `SSL_CERT_FILE` to the bundle's path.
`NODE_EXTRA_CA_CERTS` does not affect `db`.

| Environment Variable | Description                                                              | Default |
| -------------------- | ------------------------------------------------------------------------ | ------- |
| NODE_EXTRA_CA_CERTS  | Path to an additional CA bundle used by Node.js TLS connections          |         |

Example (`docker-compose.yml`):

```yaml
services:
  web:
    environment:
      NODE_EXTRA_CA_CERTS: /etc/ssl/private-ca/ca.pem
    volumes:
      - ./certs/ca.pem:/etc/ssl/private-ca/ca.pem:ro
```

For a Valhalla behind a private CA, mount the CA bundle into the `db` service and set `SSL_CERT_FILE` to its path. The Go runtime of the `db` image reads it on Linux. Routing and the elevation correction both connect from `db`.

Provider plugin connector CAs are configured per connector when a plugin
supports custom TLS. They are not read from `NODE_EXTRA_CA_CERTS`.

`BODY_SIZE_LIMIT` controls the adapter ceiling and multipart upload limit together. The sample Compose default is `2G`, enough for 99 default-sized photos and a GPX file in one request. When started through `server.js`, as in the provided image and `npm start`, the web server uses `2G` when the variable is unset; an invalid value logs a warning and also uses `2G`. `Infinity` permits uploads of any size by signed-in users, including in older Compose files. Increase this one variable when raising collection file limits, allowing space for multipart headers. Upload routes authenticate before reading or parsing the body. Other route limits remain fixed: login 64 KiB, ActivityPub inbox 2 MiB and ordinary requests 1 MiB. Configure reverse-proxy request limits accordingly.
