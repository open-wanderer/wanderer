# Photo assets: technical reference

The `assets` collection stores photos separately from their links to trails, waypoints and summit logs. The schema defines external identities, copy lineage and media provenance.

## Data model

Migration `db/migrations/1791800003_created_assets.go` defines the collections and indexes.

| Field | Meaning |
| --- | --- |
| `type` | Currently only `photo`. |
| `file` | Local PocketBase file. |
| `storage_mode` | `copy` or `link_private`. |
| `author` | The photo author's ActivityPub actor. |
| `external_provider`, `external_id` | Stable external identity within an author's library. |
| `taken_at`, `lat`, `lon` | Photo capture time and coordinates. |
| `metadata` | Public photo metadata, including the content hash and generated route preview marker. |
| `source_metadata` | Hidden provenance for internal persistence and author exports. |
| `remote_status` | `available`, `missing`, or `inaccessible`. |
| `remote_checked_at`, `remote_missing_since`, `remote_error` | Remote media status details. |

The partial unique index on `(author, external_provider, external_id, type)` prevents duplicate provider photos for one author. Author, library ordering and copy lineage queries have dedicated indexes.

The only schema addition for exact-upload reuse is a nonunique lookup index on `(author, type, content hash)`, using `CASE WHEN json_valid(metadata) THEN json_extract(metadata, '$.content_hash') END` for the hash. It neither enforces uniqueness nor rewrites or backfills assets or media. PocketBase 0.38 rebuilds the collection-managed `assets` indexes when saving the new definition; the existing index definitions are preserved.

The index and reuse feature ship as one matching Web, DB and App release with joint acceptance. Schema readiness may precede serving traffic within that rollout, not as a separate deployment. Mixed versions, staggered rollout, backwards negotiation and downgrade are not supported.

When an asset changes hands on account deletion, its new owner does not inherit the contributor's private source details or copy lineage. The server keeps valid legacy URL mappings and any conflicting external identity internally, not in record responses or exports. Existing access checks still apply to the original targets.

| Link collection | Target field | Unique index |
| --- | --- | --- |
| `trail_assets` | `trail` | `(asset, trail)` |
| `waypoint_assets` | `waypoint` | `(asset, waypoint)` |
| `summit_log_assets` | `summit_log` | `(asset, summit_log)` |

An asset may have multiple targets. Each relation permits one link between the same asset and target. Trail links also mark the selected thumbnail.

Only successful photo file responses and their redirects use `Cache-Control: private, max-age=3600`; error responses use `no-store` and are not cached. A viewer who already loaded a photo may keep seeing their cached copy for up to one hour after access is revoked. Every new request checks current access immediately. Shared caches never store these responses. Successful photo responses retain their validators and `Vary` headers.

## Persistence and deletion

Uploaded photos receive a SHA-256 hash when written. A transient file identity avoids hashing the same upload twice, and replacing a file invalidates its previous hash.

Lifecycle hooks collect photo links before deleting a trail, waypoint or summit log, then delete photos without remaining links. This also covers cascades and deletes that committed before an after-delete hook reported an error. Photos linked elsewhere survive.

## Existing photos and target permissions

The upgrade keeps existing trail, waypoint and summit-log photos as assets, with legacy URLs resolved under the current access rules. Migrated waypoint photos belong to the waypoint's trail author when that owner resolves; otherwise they keep the waypoint author's ownership. Distinct legacy files with identical bytes migrate separately. Exact-upload reuse does not merge, rewrite or delete those assets, links, stored files or aliases; orphan cleanup remains separate in #948 PR19 at its existing position.

Trail and waypoint photo links can be edited by the trail's author or a user with a current edit share. Creating a waypoint does not grant separate photo rights after the share ends. Summit-log photo links can be edited only by the entry's author or the trail's author. Asset authors can still withdraw their own photos by unlinking or deleting them.

Server-generated route-placeholder SVGs are generated assets linked to a trail or summit-log entry. A usable GPX produces one when the record has no real photos. GPX changes redraw it; unrelated metadata edits keep the existing image. Attaching a real photo removes the generated link, and removing the last real photo restores it from the route. Shared generated assets remain available to their other targets, and selected real thumbnails stay selected. Real photos take precedence in thumbnails and previews, and a trail with only its placeholder still shows it. Placeholders are not attached to outgoing federation activities.

## Contributed photos

A photo belongs to its contributor, who may withdraw it by unlinking or deleting it. Before that contributor's account is deleted, photos still linked to another actor's target move to the owner of the oldest surviving link to another owner's target. A trail or waypoint uses the trail's author as owner; a summit-log entry uses its own author. Other links remain intact. If the recipient already owns the same external identity and both photos have the same nonempty content hash, links are moved to that existing asset, duplicate links are combined and thumbnail marks are retained. Otherwise the contributed photo itself changes owner and keeps its bytes and links. A conflicting external identity is retained only in hidden provenance. Photos linked only to the deleted actor's own targets cascade normally.

The record update API does not let non-superusers replace asset files, including through file modifiers. Metadata edits remain available to the author, and internal writes can still replace stored media.

## Photo attachment and file API

`PUT /api/v1/assets` uploads files as local photo assets, links the caller's existing photos, and makes independent local copies of readable photos owned by another author. Targets are trails, waypoints, or summit logs; a child target must belong to the supplied trail. Trails and waypoints require the trail's author or a current edit share. Summit-log photos require the entry's author or the trail's author. Copy lookup checks current source access and resolves reusable copies through private provenance. Concurrent requests share a copy operation.

### Retrying raw uploads

`PUT /api/v1/assets` accepts optional `uploadKeys` multipart text fields. Send one field per file occurrence, in the same order as the `files` parts, with exactly 32 lowercase hexadecimal characters (128 random bits) per key. Keys within a request must be distinct. Invalid or ambiguous pairings are rejected before any attachment is made. Omit the field for unkeyed behavior; those uploads are not deduplicated on retry. `assetIds` keeps its existing behavior.

Keep the key, file bytes and incoming name, effective metadata, and target when retrying an occurrence. File type is detected from the bytes. Keyed raw uploads ignore reserved provenance, hash, remote and generated-preview metadata. After checking the current caller and target, the server checks the actor's receipt before considering a new write. A retry with current permission returns the same owned asset without making additional links or storing another file.

If a keyed upload uses a reserved route-preview filename, it is saved as an ordinary photo with an adjusted stored name. A waypoint or summit-log upload is bound to that child, not its parent trail: if the child moves, retry with its current trail context or omit it. Current visibility and edit permissions still apply.

Reusing a key for another payload or target, or retrying after removal or handover of the asset or loss of a recorded link, returns HTTP `409` with `{"code":"upload_key_conflict","message":"Upload key conflicts with an existing upload"}`. Recreating a link does not revive the receipt. Do not retry this conflict. If earlier attachments succeeded, the response also contains `detail.attachedAssets`, `detail.uploadedAssets` and `detail.completedFileCount`, in request order as before. Successes, including replays, count per file occurrence even when asset IDs repeat. Gallery photo lists may show one entry per asset, but they do not determine retry progress. Loss of permission returns the normal authorization/not-found error.

Configured PocketBase asset and link create rules apply to every new keyed occurrence, including reuse, not to read-only replays. A create rule using the `Content-Length` or `Transfer-Encoding` request header is not supported for keyed uploads: the server rejects the write rather than evaluating the rule against the wrong multipart or link request framing.

Receipts are private to the authenticated actor. They retain digests instead of raw upload keys, target bindings and filenames. They survive photo deletion or unlinking, with no expiry, and are deleted when that actor is deleted.

### Reusing an exact upload

`reuseExactPhoto` controls allocation for a **new key**; it does not replace `uploadKeys`. It is optional and must be a single multipart text part with the literal `true` or `false`. With `true`, there must be at least one `files` part, every file must be nonempty, and the request must have valid paired `uploadKeys`. An invalid flag or opt-in request is rejected before any attachment write, including in requests with `assetIds`. Web and App opt in on normal keyed picker uploads. The BFF forwards only `true`, once per keyed file occurrence. The flag is not record metadata, create-rule input, or part of either receipt fingerprint, so changing the flag does not affect a valid replay. Omit it or send `false` and use a new key to intentionally store an independent copy. Unkeyed uploads and `assetIds` retain their ordinary behavior; there is no unkeyed retry fallback.

The server matches its computed SHA-256 against the authoritative stored hash for the same local actor's `photo` assets with `storage_mode=copy`, `remote_status=available` and a usable stored filename. Canonical sanitized user JSON must also match. Real external media or identity, generated previews, actual private cross-owner/copy/handover lineage and malformed candidates are ineligible. Derived `content_hash` is not part of user JSON equality. Legacy bookkeeping (`source_collection`, `source_record`, `source_file` and aliases) and migration-only hints such as `source_external_provider` alone do not enter the metadata comparison or affect eligibility or order. Migrated originals qualify on the same terms as later uploads. The server checks at most the first 32 matching actor/type/hash candidates in asset ID order; if none of those qualifies, it allocates normally even if an eligible candidate exists later.

Reuse does not bypass the uploader's access check or ordinary target/link authorization. It uses current anonymous readability under the live view rules, with no auth, request headers or share parameters, for the asset and every requested target:

- An already public asset can be reused on a separately publishable public trail or a known private target. There is no test of future ACL changes.
- If any new link would first make a nonpublic original public, reuse requires that link to expose no additional substantive metadata compared with the fresh upload. The fresh draft has zero modeled GPS coordinates and empty capture time and remote diagnostics. Either nonzero modeled coordinate, a nonempty `taken_at`, different public diagnostics or an unproven equivalent visible filename makes the candidate ineligible. For supported normalized names, compare the cleaned stem and extension of the staged and stored names, removing only PocketBase's generated terminal `_` plus ten lowercase alphanumeric characters before the extension, not earlier suffix-like text. Ignore system `created` and `updated` and file mtime (`Last-Modified`); older operational timestamps alone do not prevent reuse. User JSON values still have to match, including any coordinate, time or similarly named timestamp keys. They do not populate the modeled fields, and no EXIF parsing is added.
- If neither the asset nor the requested links are public, at least one existing link is required, and all existing and requested links must be proven to share one local trail boundary. A summit log must have the trail's author for this proof. Matching owner or share lists for two private trails are not proof. Unknown exposure or an unproven comparison falls back to ordinary allocation for the whole occurrence when no candidate qualifies.

A candidate already linked to **any** requested target is skipped, even if the request would add another link. A fresh key never borrows an existing link, so cancelling that occurrence cannot unlink a previously wanted photo on the same target. With no eligible candidate, the server commits the ordinary new asset, links and receipt. On reuse it commits new links and a separate receipt using the actual new link IDs and the digest of the stored filename. The original asset, file, metadata (including modeled values and timestamps), existing links and aliases stay unchanged. The client still uploads the bytes; the server stages them normally, uses the stored hash without rereading the original, and cleans up the unused stage. Private targets, private links and their legacy URLs remain protected by their own rules even when the canonical asset becomes public.

### Removing and serving photos

`DELETE /api/v1/assets/{id}` with a target removes only its matching link. Removing a photo is idempotent: an unknown asset or an asset not linked to the requested target returns `assetDeleted: false`. After a matching link is removed, an orphaned asset is deleted only when the caller owns it. Other links and their shared file survive a targeted unlink. Authors can withdraw their own linked photos even after their edit access ends. Without a target the caller must own the asset and its links are removed with it. `PATCH /api/v1/trail/{id}/thumbnail` marks a linked photo or clears all marks.

`GET /api/v1/assets/{id}/file` rechecks asset access on every request, including conditional requests, and redirects internally to PocketBase's local file handler. The BFF forwards share tokens, authorization and validators, preserving bodyless 304 responses and cancellation. Downloads keep PocketBase's file-token, thumbnail and range handling.

The supplied image and Compose configuration default to `BODY_SIZE_LIMIT=1G`. Asset batches have a fixed 1 GiB aggregate request limit, including multipart framing; increasing `BODY_SIZE_LIMIT` does not raise it. Error details retain completed attachments and file counts after partial writes. When building a saved record's response fails, the error identifies the committed record without publishing incomplete photo relations. Trail card queries request at most 100 IDs and return at most three photo links per trail, with the marked real photo ahead of generated route previews. Stored-file card URLs keep the file name and extension and carry any share token. Card asset expands retain all public scalar values; their metadata contains only `generated`, keeping unrelated metadata and private provenance out of card payloads.

Failed attachment cleanup checks current links in a transaction and removes only an owned orphan. A copy that another request has already reused stays linked to its successfully saved targets.

## Photo responses and exports

Read responses derive `photos` from the assets linked to a trail, waypoint or summit log. URLs served by this instance are relative to its base URL. The marked trail photo determines the thumbnail index; a generated route preview is used only when there is no other photo. Clients manage links through the asset endpoints and treat response photo arrays as read-only.

Requested reverse relations are completed when PocketBase reaches its expand limit. An independent authorized query confirms an omitted empty relation before the response includes an empty photo set. Failed relation reads leave the relation absent. Canonical link expands remain on the wire, while derived copies of the same asset records are omitted. List cards request bounded previews instead of complete photo links.

Single-trail and account exports include requested photos in their archives. A failed media download preserves the GPX or JSON and the other photos, adds a complete missing-photo report and shows a bounded warning with identifiable filenames. Repeated filenames receive distinct archive names.
