package routes

import (
	"context"
	"database/sql"
	"errors"
	"net/http"
	"reflect"
	"regexp"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"pocketbase/util"
)

// Bound the expensive per-record checks while holding the writer. SQLite
// may still examine more equal-hash IDs to produce this ordered prefix.
const assetUploadReuseCandidateLimit = 32

// Keep exactly the guarded expression in the collection-managed
// idx_assets_author_type_content_hash index. In particular, do not constrain
// provider here: the wider author/type/provider index competes for the query.
const assetUploadReuseLookup = `SELECT id FROM assets
	WHERE author = {:author} AND type = {:type}
	AND (CASE WHEN json_valid(metadata) THEN json_extract(metadata, '$.content_hash') END) = {:hash}
	ORDER BY id LIMIT {:limit}`

func findExactAssetUploadReuse(
	ctx context.Context, tx core.App, actorID, contentHash string, metadata map[string]any,
	info *core.RequestInfo, links []assetUploadLink, draft *core.Record, stagedFilename string,
) (*core.Record, error) {
	var ids []string
	err := tx.DB().NewQuery(assetUploadReuseLookup).Bind(dbx.Params{
		"author": actorID, "type": "photo", "hash": contentHash, "limit": assetUploadReuseCandidateLimit,
	}).WithContext(ctx).Column(&ids)
	if err != nil || len(ids) == 0 {
		return nil, err
	}
	assets, err := tx.FindCollectionByNameOrId("assets")
	if err != nil {
		return nil, err
	}
	// A separate real GET scope, not the owner's upload RequestInfo.
	guest := &core.RequestInfo{Method: http.MethodGet, Context: core.RequestInfoContextDefault}
	var root *core.Record
	anyPublic, oneBoundary := false, true
	for _, link := range links {
		target, err := resolveAssetUploadReuseTarget(tx, assets, guest, link)
		if err != nil || target.root == nil {
			return nil, err
		}
		if root == nil {
			root = target.root
		}
		anyPublic = anyPublic || target.public
		oneBoundary = oneBoundary && root.Id == target.root.Id && target.rootOnly
	}
	if root == nil {
		return nil, nil
	}
	assetViewSupported := assetUploadReuseViewMatches(assets, assetUploadReuseAssetView)
	var checkedFirstPublication, canFirstPublish, checkedLocalRoot bool
	for _, id := range ids {
		candidate, err := tx.FindRecordById(assets, id)
		if err != nil {
			return nil, err
		}
		if !assetUploadReuseCompatible(candidate, contentHash, metadata) {
			continue
		}
		overlap, err := assetUploadReuseOverlaps(ctx, tx, id, links)
		if err != nil {
			return nil, err
		}
		if overlap {
			continue
		}
		if allowed, err := tx.CanAccessRecord(candidate, info, assets.ViewRule); err != nil {
			return nil, err
		} else if !allowed {
			continue
		}
		// A live rule that we can't reason about on a not-yet-written
		// relation is not a proof, even if the actor can read the record.
		if !assetViewSupported {
			return nil, nil
		}
		public, err := tx.CanAccessRecord(candidate, guest, assets.ViewRule)
		if err != nil {
			return nil, err
		}
		if !public {
			if anyPublic {
				if !assetUploadFirstPublicationMatches(candidate, draft, stagedFilename) {
					continue
				}
				if !checkedFirstPublication {
					canFirstPublish, err = assetUploadFirstPublicationSupported(tx, assets, root.Collection())
					if err != nil {
						return nil, err
					}
					checkedFirstPublication = true
				}
				if !canFirstPublish {
					continue
				}
			} else {
				if oneBoundary && !checkedLocalRoot {
					oneBoundary, err = assetUploadReuseLocalRoot(tx, root)
					if err != nil {
						return nil, err
					}
					checkedLocalRoot = true
				}
				if !oneBoundary {
					continue
				}
				same, err := assetUploadReuseExistingBoundary(ctx, tx, assets, guest, id, root.Id)
				if err != nil {
					return nil, err
				}
				if !same {
					continue
				}
			}
		}
		return candidate, nil
	}
	return nil, nil
}

func assetUploadReuseCompatible(candidate *core.Record, contentHash string, metadata map[string]any) bool {
	name := candidate.GetString("file")
	if candidate.GetString("storage_mode") != "copy" || candidate.GetString("remote_status") != "available" ||
		candidate.GetString("external_provider") != "" || candidate.GetString("external_id") != "" ||
		strings.TrimSpace(name) == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\\\x00") ||
		util.IsReservedRoutePreviewFilename(name) {
		return false
	}
	// Read the raw layouts separately: the guest projection strips legacy
	// lineage and the provenance helper intentionally omits preview proof.
	var stored, source map[string]any
	if candidate.UnmarshalJSONField("metadata", &stored) != nil ||
		candidate.UnmarshalJSONField(util.AssetProvenanceField, &source) != nil {
		return false
	}
	if hash, ok := stored["content_hash"].(string); !ok || hash != contentHash {
		return false
	}
	for _, object := range []map[string]any{stored, source} {
		for key, value := range object {
			switch key {
			case "source_collection", "source_record", "source_file", "source_external_provider":
				// Legacy identity/alias bookkeeping is not copy lineage.
			case "remote", "generated", util.AssetRoutePreviewProofKey, "source_handover_internal":
				return false
			default:
				// Other nonempty provenance makes reuse unproven; it is
				// not among the recognized neutral migration keys.
				if util.IsAssetProvenanceKey(key) && value != nil && value != "" {
					return false
				}
			}
		}
	}
	delete(stored, "content_hash")
	for key := range stored {
		if util.IsAssetProvenanceKey(key) {
			delete(stored, key)
		}
	}
	return (len(stored) == 0 && len(metadata) == 0) || reflect.DeepEqual(stored, metadata)
}

// PocketBase 0.38 normalizeName produces a cleaned stem, one technical
// suffix, and a cleaned extension (possibly double). Do not undo padding,
// case-fold the extension, or discard an earlier, user-chosen suffix.
var assetUploadNormalizedFilename = regexp.MustCompile(`^([a-z0-9]+(?:_[a-z0-9]+)*)_[a-z0-9]{10}(\.[a-zA-Z0-9_*+=#-]+(?:\.[a-zA-Z0-9_*+=#-]+)?)$`)

func assetUploadVisibleName(name string) string {
	normalized := assetUploadNormalizedFilename.FindStringSubmatch(name)
	if normalized == nil || len(normalized[1]) < 3 || len(normalized[1]) > 100 || len(normalized[2]) > 21 {
		return ""
	}
	return normalized[1] + normalized[2]
}

func assetUploadFirstPublicationMatches(candidate, draft *core.Record, stagedFilename string) bool {
	name := assetUploadVisibleName(candidate.GetString("file"))
	if name == "" || name != assetUploadVisibleName(stagedFilename) ||
		candidate.GetFloat("lat") != draft.GetFloat("lat") || candidate.GetFloat("lon") != draft.GetFloat("lon") {
		return false
	}
	// created/updated and object mtime are operational, not photo metadata.
	for _, field := range []string{"taken_at", "remote_error", "remote_checked_at", "remote_missing_since"} {
		if candidate.GetString(field) != draft.GetString(field) {
			return false
		}
	}
	// PocketBase also exports custom visible schema fields. Compare them to
	// the typed fresh upload, not to a guessed zero value or request data.
	for _, field := range candidate.Collection().Fields {
		if field.GetHidden() || field.Type() == core.FieldTypeAutodate {
			continue
		}
		name := field.GetName()
		switch name {
		case "id", "created", "updated",
			"author", "type", "metadata", "storage_mode", "remote_status", "external_provider", "external_id",
			"file", "lat", "lon", "taken_at", "remote_error", "remote_checked_at", "remote_missing_since":
			// Technical identity/times or fields already checked by the lookup and compatibility checks.
			continue
		}
		var have, want any
		if field.Type() == core.FieldTypeJSON {
			// SQL NULL and explicit JSON null have the same public value.
			if candidate.UnmarshalJSONField(name, &have) != nil || draft.UnmarshalJSONField(name, &want) != nil {
				return false
			}
		} else {
			have, want = candidate.Get(name), draft.Get(name)
		}
		if !reflect.DeepEqual(have, want) {
			return false
		}
	}
	return true
}

// The following are proofs of the supported live rules, not rules used to
// authorize requests. The registered schema (1789200002/3, 1791713193,
// 1791800004/5) makes the anonymous branch of these records follow the
// actual trail's public flag and separates auth and share-token readers.
// A policy change may disable this optimization but cannot broaden access.
const assetUploadReuseAssetView = `((@request.auth.id != "" && (
	author.user = @request.auth.id ||
	trail_assets_via_asset.trail.author.user ?= @request.auth.id ||
	trail_assets_via_asset.trail.trail_share_via_trail.actor.user ?= @request.auth.id ||
	waypoint_assets_via_asset.waypoint.trail.author.user ?= @request.auth.id ||
	waypoint_assets_via_asset.waypoint.trail.trail_share_via_trail.actor.user ?= @request.auth.id ||
	summit_log_assets_via_asset.summit_log.author.user ?= @request.auth.id ||
	summit_log_assets_via_asset.summit_log.trail.author.user ?= @request.auth.id ||
	summit_log_assets_via_asset.summit_log.trail.trail_share_via_trail.actor.user ?= @request.auth.id
	)) ||
	trail_assets_via_asset.trail.public ?= true ||
	waypoint_assets_via_asset.waypoint.trail.public ?= true ||
	summit_log_assets_via_asset.summit_log.trail.public ?= true ||
	(@request.query.share != "" && (
	trail_assets_via_asset.trail.trail_link_share_via_trail.token ?= @request.query.share ||
	waypoint_assets_via_asset.waypoint.trail.trail_link_share_via_trail.token ?= @request.query.share ||
	summit_log_assets_via_asset.summit_log.trail.trail_link_share_via_trail.token ?= @request.query.share
	))) || (@request.query.share != "" && (trail_assets_via_asset.trail.trail_share_via_trail.federation_token ?= @request.query.share || waypoint_assets_via_asset.waypoint.trail.trail_share_via_trail.federation_token ?= @request.query.share || summit_log_assets_via_asset.summit_log.trail.trail_share_via_trail.federation_token ?= @request.query.share))`

const assetUploadReuseTrailView = `(public = true || (@request.auth.id != "" && (author.user = @request.auth.id || trail_share_via_trail.actor.user ?= @request.auth.id)) || (trail_link_share_via_trail.token != "" && trail_link_share_via_trail.token = @request.query.share)) || (@request.query.share != "" && (trail_share_via_trail.federation_token ?= @request.query.share))`

type assetUploadReusePolicy struct {
	links, field, targets string
	linkView, targetView  string
}

var assetUploadReusePolicies = []assetUploadReusePolicy{
	{"trail_assets", "trail", "trails", `((@request.auth.id != "" && (
		asset.author.user = @request.auth.id || trail.author.user = @request.auth.id ||
		trail.trail_share_via_trail.actor.user ?= @request.auth.id
		)) || trail.public = true ||
		(@request.query.share != "" && trail.trail_link_share_via_trail.token ?= @request.query.share)) || (@request.query.share != "" && (trail.trail_share_via_trail.federation_token ?= @request.query.share))`, assetUploadReuseTrailView},
	{"waypoint_assets", "waypoint", "waypoints", `((@request.auth.id != "" && (
		asset.author.user = @request.auth.id ||
		waypoint.trail.author.user = @request.auth.id ||
		waypoint.trail.trail_share_via_trail.actor.user ?= @request.auth.id
		)) || waypoint.trail.public = true ||
		(@request.query.share != "" && waypoint.trail.trail_link_share_via_trail.token ?= @request.query.share)) || (@request.query.share != "" && (waypoint.trail.trail_share_via_trail.federation_token ?= @request.query.share))`,
		`(trail.public ?= true || (@request.auth.id != "" && (trail.author.user ?= @request.auth.id || trail.trail_share_via_trail.actor.user ?= @request.auth.id)) || (trail.trail_link_share_via_trail.token != "" && trail.trail_link_share_via_trail.token = @request.query.share)) || (@request.query.share != "" && (trail.trail_share_via_trail.federation_token ?= @request.query.share))`},
	{"summit_log_assets", "summit_log", "summit_logs", `((@request.auth.id != "" && (
		asset.author.user = @request.auth.id || summit_log.author.user = @request.auth.id ||
		summit_log.trail.author.user = @request.auth.id ||
		summit_log.trail.trail_share_via_trail.actor.user ?= @request.auth.id
		)) || summit_log.trail.public = true ||
		(@request.query.share != "" && summit_log.trail.trail_link_share_via_trail.token ?= @request.query.share)) || (@request.query.share != "" && (summit_log.trail.trail_share_via_trail.federation_token ?= @request.query.share))`,
		`((@request.auth.id != "" && (author.user = @request.auth.id || trail.author.user = @request.auth.id || trail.trail_share_via_trail.actor.user ?= @request.auth.id)) || trail.public = true || (trail.trail_link_share_via_trail.token != "" && trail.trail_link_share_via_trail.token = @request.query.share)) || (@request.query.share != "" && (trail.trail_share_via_trail.federation_token ?= @request.query.share))`},
}

func assetUploadReuseViewMatches(collection *core.Collection, rule string) bool {
	return collection.IsBase() && assetUploadReuseRuleMatches(collection.ViewRule, rule)
}

func assetUploadReuseRuleMatches(current *string, expected string) bool {
	return current != nil && strings.Join(strings.Fields(*current), " ") == strings.Join(strings.Fields(expected), " ")
}

func assetUploadReuseReadMatches(collection *core.Collection, rule string) bool {
	return assetUploadReuseViewMatches(collection, rule) && assetUploadReuseRuleMatches(collection.ListRule, rule)
}

func assetUploadReuseRelation(from *core.Collection, field string, to *core.Collection) bool {
	relation, ok := from.Fields.GetByName(field).(*core.RelationField)
	return ok && !relation.IsMultiple() && relation.CollectionId == to.Id
}

// First publication can make the candidate a starting point for reverse
// expands. Prove the current read policies of even the unrequested attachment
// paths without walking the candidate's existing links.
func assetUploadFirstPublicationSupported(tx core.App, assets, trails *core.Collection) (bool, error) {
	if !assetUploadReuseReadMatches(trails, assetUploadReuseTrailView) {
		return false, nil
	}
	for _, policy := range assetUploadReusePolicies {
		links, err := tx.FindCollectionByNameOrId(policy.links)
		if errors.Is(err, sql.ErrNoRows) {
			return false, nil
		}
		if err != nil {
			return false, err
		}
		targets := trails
		if policy.field != "trail" {
			targets, err = tx.FindCollectionByNameOrId(policy.targets)
			if errors.Is(err, sql.ErrNoRows) {
				return false, nil
			}
			if err != nil {
				return false, err
			}
			if !assetUploadReuseReadMatches(targets, policy.targetView) || !assetUploadReuseRelation(targets, "trail", trails) {
				return false, nil
			}
		}
		if !assetUploadReuseReadMatches(links, policy.linkView) ||
			!assetUploadReuseRelation(links, "asset", assets) || !assetUploadReuseRelation(links, policy.field, targets) {
			return false, nil
		}
	}
	return true, nil
}

type assetUploadReuseTarget struct {
	root     *core.Record // nil means unproven, not a permission denial
	public   bool
	rootOnly bool // a private summit log must not give its author another grant
}

func resolveAssetUploadReuseTarget(tx core.App, assets *core.Collection, guest *core.RequestInfo, link assetUploadLink) (assetUploadReuseTarget, error) {
	for _, policy := range assetUploadReusePolicies {
		if policy.links == link.collection && policy.field == link.field {
			return policy.resolve(tx, assets, guest, link.targetID)
		}
	}
	return assetUploadReuseTarget{}, nil
}

func (policy assetUploadReusePolicy) resolve(tx core.App, assets *core.Collection, guest *core.RequestInfo, id string) (assetUploadReuseTarget, error) {
	var result assetUploadReuseTarget
	links, err := tx.FindCollectionByNameOrId(policy.links)
	if err != nil {
		return result, err
	}
	targets, err := tx.FindCollectionByNameOrId(policy.targets)
	if err != nil {
		return result, err
	}
	if !assetUploadReuseViewMatches(links, policy.linkView) || !assetUploadReuseViewMatches(targets, policy.targetView) ||
		!assetUploadReuseRelation(links, "asset", assets) || !assetUploadReuseRelation(links, policy.field, targets) {
		return result, nil
	}
	target, err := tx.FindRecordById(targets, id)
	if errors.Is(err, sql.ErrNoRows) {
		return result, nil
	}
	if err != nil {
		return result, err
	}
	root := target
	if policy.field != "trail" {
		trails, err := tx.FindCollectionByNameOrId("trails")
		if err != nil {
			return result, err
		}
		if !assetUploadReuseViewMatches(trails, assetUploadReuseTrailView) || !assetUploadReuseRelation(targets, "trail", trails) {
			return result, nil
		}
		root, err = tx.FindRecordById(trails, target.GetString("trail"))
		if errors.Is(err, sql.ErrNoRows) {
			return result, nil
		}
		if err != nil {
			return result, err
		}
	}
	public, err := tx.CanAccessRecord(root, guest, root.Collection().ViewRule)
	if err != nil || public != root.GetBool("public") {
		return result, err
	}
	if root != target {
		childPublic, err := tx.CanAccessRecord(target, guest, targets.ViewRule)
		if err != nil || childPublic != public {
			return result, err
		}
	}
	return assetUploadReuseTarget{root, public, policy.field != "summit_log" || target.GetString("author") == root.GetString("author")}, nil
}

func assetUploadReuseLocalRoot(tx core.App, root *core.Record) (bool, error) {
	// Same canonical identity test as util.RecordHasLocalIdentity while
	// retaining real DB errors in the writer.
	iri := root.GetString("iri")
	if util.IsLocalIRI(iri) {
		return true, nil
	}
	if !util.IRIHasRecordIdentity(iri, "trails", root.Id) {
		return false, nil
	}
	actor, err := tx.FindRecordById("activitypub_actors", root.GetString("author"))
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return err == nil && actor.GetBool("is_local"), err
}

func assetUploadReuseExistingBoundary(ctx context.Context, tx core.App, assets *core.Collection, guest *core.RequestInfo, assetID, rootID string) (bool, error) {
	found := false
	for _, policy := range assetUploadReusePolicies {
		var ids []string
		if err := tx.DB().Select(policy.field).From(policy.links).Where(dbx.HashExp{"asset": assetID}).WithContext(ctx).Column(&ids); err != nil {
			return false, err
		}
		for _, id := range ids {
			target, err := policy.resolve(tx, assets, guest, id)
			if err != nil || target.root == nil || target.root.Id != rootID || !target.rootOnly || target.public {
				return false, err
			}
			found = true
		}
	}
	return found, nil
}

func assetUploadReuseOverlaps(ctx context.Context, tx core.App, assetID string, links []assetUploadLink) (bool, error) {
	for _, link := range links {
		var exists int
		err := tx.DB().Select("(1)").From(link.collection).Where(dbx.HashExp{"asset": assetID, link.field: link.targetID}).
			Limit(1).WithContext(ctx).Row(&exists)
		if !errors.Is(err, sql.ErrNoRows) {
			return err == nil, err
		}
	}
	return false, nil
}
