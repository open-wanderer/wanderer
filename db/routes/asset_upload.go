package routes

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"maps"
	"net/http"
	"regexp"
	"strings"

	"pocketbase/util"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/hook"
	"github.com/pocketbase/pocketbase/tools/router"
	"github.com/pocketbase/pocketbase/tools/security"
)

const (
	assetUploadBatchLimit   = 1 << 30
	assetUploadBodyHeadroom = 2 << 20 // default assets.metadata (2,000,000 bytes) plus multipart framing
)

var (
	assetUploadKeyPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)
	errUploadKeyConflict  = errors.New("upload key conflicts with an existing upload")
)

func RegisterAssetUpload(r *router.Router[*core.RequestEvent]) {
	r.POST("/assets/upload", assetUpload).Bind(apis.RequireAuth("users"), &hook.Handler[*core.RequestEvent]{
		// Replace, rather than nest inside, PocketBase's 32 MiB default.
		Id:       apis.DefaultBodyLimitMiddlewareId,
		Priority: apis.DefaultBodyLimitMiddlewarePriority,
		Func: func(e *core.RequestEvent) error {
			collection, err := e.App.FindCachedCollectionByNameOrId("assets")
			if err != nil {
				return e.InternalServerError("Failed to load assets", err)
			}
			field, ok := collection.Fields.GetByName("file").(*core.FileField)
			if !ok {
				return e.InternalServerError("Missing asset file field", nil)
			}
			maxFile := field.MaxSize
			if maxFile <= 0 {
				maxFile = core.DefaultFileFieldMaxSize
			}
			// This endpoint only accepts one file even if the field's select
			// count was raised. Clamp before adding to avoid overflow.
			limit := min(maxFile, assetUploadBatchLimit-assetUploadBodyHeadroom) + assetUploadBodyHeadroom
			return apis.BodyLimit(limit).Func(e)
		},
	})
}

type assetUploadTarget struct {
	Trail     string `json:"trail"`
	Waypoint  string `json:"waypoint"`
	SummitLog string `json:"summit_log"`
}

type assetUploadLink struct {
	collection string
	field      string
	targetID   string
}

func (t assetUploadTarget) links() []assetUploadLink {
	if t.Waypoint == "" && t.SummitLog == "" {
		return []assetUploadLink{{"trail_assets", "trail", t.Trail}}
	}
	var links []assetUploadLink
	if t.Waypoint != "" {
		links = append(links, assetUploadLink{"waypoint_assets", "waypoint", t.Waypoint})
	}
	if t.SummitLog != "" {
		links = append(links, assetUploadLink{"summit_log_assets", "summit_log", t.SummitLog})
	}
	return links
}

type assetUploadReceipt struct {
	TargetHash  string `db:"target_hash"`
	PayloadHash string `db:"payload_hash"`
	AssetID     string `db:"asset_id"`
	FileHash    string `db:"file_hash"`
	LinkIDs     string `db:"link_ids"`
}

func assetUpload(e *core.RequestEvent) error {
	e.Response.Header().Set("Cache-Control", "private, no-store")
	asset, err := handleAssetUpload(e)
	if errors.Is(err, errUploadKeyConflict) {
		return e.JSON(http.StatusConflict, map[string]string{
			"code": "upload_key_conflict", "message": "Upload key conflicts with an existing upload",
		})
	}
	if err != nil {
		var apiError *router.ApiError
		var fieldErrors validation.Errors
		switch {
		case errors.As(err, &apiError):
			return err
		case errors.As(err, &fieldErrors):
			return e.BadRequestError("Failed to create record", fieldErrors)
		default:
			return e.InternalServerError("Failed to save uploaded photo", err)
		}
	}
	asset.Set("metadata", util.AssetPublicMetadata(asset))
	return e.JSON(http.StatusOK, asset)
}

func handleAssetUpload(e *core.RequestEvent) (*core.Record, error) {
	if e.App.IsTransactional() {
		return nil, errors.New("asset upload must start outside the writer")
	}
	if err := e.Request.ParseMultipartForm(1 << 20); err != nil {
		if errors.Is(err, apis.ErrRequestEntityTooLarge) {
			return nil, apis.ErrRequestEntityTooLarge
		}
		return nil, e.BadRequestError("Invalid asset upload form", nil)
	}
	defer e.Request.MultipartForm.RemoveAll()

	target, keyHash, file, metadata, reuseExactPhoto, err := parseAssetUpload(e)
	if err != nil {
		return nil, err
	}
	writeInfo, err := e.RequestInfo()
	if err != nil {
		return nil, e.BadRequestError("Invalid asset upload form", nil)
	}
	// The receipt key, target selector, and multipart envelope are not
	// fields of a PocketBase record create. Supply separate bodies below.
	submittedMetadata := e.Request.MultipartForm.Value["metadata"]
	writeInfo.Body = nil
	metadataStripped := false
	for key := range metadata {
		if util.IsAssetProvenanceKey(key) || key == "content_hash" || key == "remote" || key == "generated" {
			delete(metadata, key)
			metadataStripped = true
		}
	}

	collection, err := e.App.FindCollectionByNameOrId("assets")
	if err != nil {
		return nil, err
	}
	// Generated previews also have a reserved legacy filename pattern.
	// A user's upload with such a name must still be an ordinary photo.
	originalName := file.Name
	if util.IsReservedRoutePreviewFilename(file.Name) {
		file.Name = "upload_" + file.Name
	}
	// The rule and save receive only these server-selected record fields.
	assetBody := map[string]any{"type": "photo", "storage_mode": "copy", "remote_status": "available", "file": file}
	if len(submittedMetadata) != 0 {
		if metadataStripped {
			assetBody["metadata"] = metadata
		} else {
			assetBody["metadata"] = submittedMetadata[0]
		}
	}
	draft, err := newStagedAssetDraft(collection, assetBody)
	if err != nil {
		return nil, err
	}
	// Hash the multipart bytes outside the writer. The normal create hook
	// reuses this digest for this exact typed file.
	contentHash, err := util.UnsavedPhotoContentHash(draft)
	if err != nil {
		return nil, err
	}
	if contentHash == "" {
		return nil, errors.New("missing uploaded photo bytes")
	}
	// PocketBase detects MIME from the bytes, not the part's claimed type.
	// JSON encoding sorts object keys, including those in accepted metadata.
	payload, err := json.Marshal(struct {
		ContentHash string
		FileName    string
		Metadata    map[string]any
	}{contentHash, file.OriginalName, metadata})
	if err != nil {
		return nil, err
	}
	payloadHash := assetUploadDigest(payload)

	ctx := e.Request.Context()
	readInfo := &core.RequestInfo{Auth: e.Auth, Method: http.MethodPost, Context: core.RequestInfoContextDefault}
	precheck, err := findAssetUploadScope(ctx, e.App, readInfo, target, keyHash)
	if err != nil {
		return nil, err
	}
	assetBody["author"] = precheck.actorID
	var submitted map[string]any
	if metadataStripped || originalName != file.Name {
		// Native PocketBase checks the submission before request hooks.
		// Sanitizing/renaming it must not turn a denial into admission.
		submitted = maps.Clone(assetBody)
		if metadataStripped {
			submitted["metadata"] = submittedMetadata[0]
		}
		originalFile := *file // same reader, no additional file copy
		originalFile.Name = originalName
		submitted["file"] = &originalFile
	}

	var stage *stagedAssetFile
	if precheck.receipt == nil {
		if err := checkRawAssetUploadCreate(ctx, e.App, collection, writeInfo, assetBody, submitted); err != nil {
			return nil, err
		}
		if err := precheckAssetUploadLinks(e.App, precheck.target.links()); err != nil {
			return nil, err
		}
		draft.Set("author", precheck.actorID)
		draft.Id = security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)
		stage = &stagedAssetFile{record: draft, file: file, filename: file.Name, key: draft.BaseFilesPath() + "/" + file.Name}
		if err := util.HashUnsavedPhotoFile(draft); err != nil {
			return nil, err
		}
		if err := e.App.ValidateWithContext(ctx, draft); err != nil {
			return nil, err
		}
		if _, err := e.App.FindRecordById(collection, draft.Id); !errors.Is(err, sql.ErrNoRows) {
			if err == nil {
				err = errors.New("asset id already exists")
			}
			return nil, err
		}
		defer stage.finish(e.App)
		if err := stage.upload(ctx, e.App); err != nil {
			return nil, err
		}
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}

	var asset *core.Record
	err = e.App.RunInTransaction(func(tx core.App) error {
		if stage != nil {
			stage.trackWriter(tx.TxInfo())
		}
		// Storage may have been slow. Refresh the authenticated user and
		// independently authorize the current target before reading a receipt.
		auth, err := currentAssetUploadAuth(e, tx)
		if err != nil {
			return err
		}
		readInfo.Auth = auth
		writeInfo.Auth = auth
		scope, err := findAssetUploadScope(ctx, tx, readInfo, target, keyHash)
		if err != nil {
			return err
		}
		if scope.actorID != precheck.actorID {
			return e.UnauthorizedError("Actor changed during upload", nil)
		}
		links := scope.target.links()
		if scope.receipt != nil {
			if stage != nil && scope.receipt.AssetID == draft.Id && scope.receipt.FileHash == assetUploadDigest([]byte(stage.filename)) {
				stage.keep = true // even an unexpected path collision cannot delete the winner
			}
			if scope.receipt.TargetHash != scope.targetHash || scope.receipt.PayloadHash != payloadHash {
				return errUploadKeyConflict
			}
			asset, err = scope.receipt.replay(tx, readInfo, scope.actorID, links)
			return err
		}
		if stage == nil {
			return errors.New("asset upload receipt disappeared")
		}
		liveAssets, err := tx.FindCollectionByNameOrId("assets")
		if err != nil {
			return err
		}
		if err := checkRawAssetUploadCreate(ctx, tx, liveAssets, writeInfo, assetBody, submitted); err != nil {
			return err
		}
		if liveAssets.Id != collection.Id || liveAssets.Fields.String() != collection.Fields.String() {
			return apis.NewApiError(http.StatusServiceUnavailable, "Asset field configuration changed during upload", nil)
		}
		if existing, err := tx.FindRecordById(liveAssets, draft.Id); !errors.Is(err, sql.ErrNoRows) {
			if err != nil {
				return err
			}
			stage.keep = existing.GetString("file") == stage.filename
			return errors.New("asset id already exists")
		}
		selected := draft
		if reuseExactPhoto {
			candidate, err := findExactAssetUploadReuse(ctx, tx, scope.actorID, contentHash, metadata, readInfo, links, draft, stage.filename)
			if err != nil {
				return err
			}
			if candidate != nil {
				selected = candidate
			}
		}
		if selected == draft {
			if err := tx.SaveWithContext(context.WithValue(ctx, stagedAssetFileContextKey{}, stage), draft); err != nil {
				return err
			}
		}
		linkIDs := make([]string, 0, len(links))
		linkInfo := *writeInfo
		linkInfo.Headers = maps.Clone(writeInfo.Headers)
		linkInfo.Headers["content_type"] = "application/json" // link creates have the usual JSON scope
		for _, target := range links {
			linkCollection, err := tx.FindCollectionByNameOrId(target.collection)
			if err != nil {
				return err
			}
			linkBody := map[string]any{"asset": selected.Id, target.field: target.targetID}
			if err := checkAssetUploadCreateRule(ctx, tx, linkCollection, &linkInfo, linkBody); err != nil {
				return err
			}
			link := core.NewRecord(linkCollection)
			link.Load(linkBody)
			if err := tx.SaveWithContext(ctx, link); err != nil {
				return err
			}
			linkIDs = append(linkIDs, link.Id)
		}
		recordedLinks, err := json.Marshal(linkIDs)
		if err != nil {
			return err
		}
		if selected == draft && (draft.GetString("file") != stage.filename || draft.BaseFilesPath()+"/"+stage.filename != stage.key) {
			return errors.New("asset file changed during insert")
		}
		_, err = tx.DB().Insert("_asset_upload_receipts", dbx.Params{
			"actor_id": scope.actorID, "key_hash": keyHash, "target_hash": scope.targetHash,
			"payload_hash": payloadHash, "asset_id": selected.Id, "file_hash": assetUploadDigest([]byte(selected.GetString("file"))),
			"link_ids": string(recordedLinks),
		}).WithContext(ctx).Execute()
		if selected == draft {
			stage.readyToCommit = err == nil
		}
		asset = selected
		return err
	})
	return asset, err
}

type assetUploadScope struct {
	actorID    string
	target     assetUploadTarget
	targetHash string
	receipt    *assetUploadReceipt
}

func findAssetUploadScope(ctx context.Context, app core.App, info *core.RequestInfo, requested assetUploadTarget, keyHash string) (assetUploadScope, error) {
	var scope assetUploadScope
	if err := ctx.Err(); err != nil {
		return scope, err
	}
	actor, err := app.FindFirstRecordByFilter("activitypub_actors", "user={:user} && is_local=true", dbx.Params{"user": info.Auth.Id})
	if errors.Is(err, sql.ErrNoRows) {
		return scope, apis.NewUnauthorizedError("Actor not found", nil)
	}
	if err != nil {
		return scope, err
	}
	scope.actorID = actor.Id
	scope.target, err = resolveAssetUploadTarget(app, info, requested)
	if err != nil {
		return scope, err
	}
	binding, err := json.Marshal(scope.target)
	if err != nil {
		return scope, err
	}
	scope.targetHash = assetUploadDigest(binding)
	var receipt assetUploadReceipt
	err = app.ConcurrentDB().Select("target_hash", "payload_hash", "asset_id", "file_hash", "link_ids").
		From("_asset_upload_receipts").Where(dbx.HashExp{"actor_id": actor.Id, "key_hash": keyHash}).
		WithContext(ctx).One(&receipt)
	if errors.Is(err, sql.ErrNoRows) {
		return scope, nil
	}
	if err == nil {
		scope.receipt = &receipt
	}
	return scope, err // never treat a receipt read failure as a new upload
}

func currentAssetUploadAuth(e *core.RequestEvent, app core.App) (*core.Record, error) {
	token := e.Request.Header.Get("Authorization")
	if len(token) > 7 && strings.EqualFold(token[:7], "Bearer ") {
		token = token[7:]
	}
	auth, err := app.FindAuthRecordByToken(token, core.TokenTypeAuth)
	if err != nil || auth == nil || auth.Id != e.Auth.Id || auth.Collection().Id != e.Auth.Collection().Id {
		return nil, e.UnauthorizedError("The request requires valid record authorization token", nil)
	}
	return auth, nil
}

func checkRawAssetUploadCreate(ctx context.Context, app core.App, collection *core.Collection, info *core.RequestInfo, body, submitted map[string]any) error {
	if submitted != nil {
		if err := checkAssetUploadCreateRule(ctx, app, collection, info, submitted); err != nil {
			return err
		}
	}
	return checkAssetUploadCreateRule(ctx, app, collection, info, body)
}

func parseAssetUpload(e *core.RequestEvent) (assetUploadTarget, string, *filesystem.File, map[string]any, bool, error) {
	var target assetUploadTarget
	form := e.Request.MultipartForm
	var keyHash string
	var reuseExactPhoto bool
	metadata := map[string]any{}
	badForm := e.BadRequestError("Invalid asset upload form", nil)
	if e.Request.URL.RawQuery != "" || len(form.File) != 1 || len(form.File["file"]) != 1 || form.File["file"][0].Size == 0 {
		return target, "", nil, nil, false, badForm
	}
	for field, values := range form.Value {
		if len(values) != 1 {
			return target, "", nil, nil, false, badForm
		}
		value := values[0]
		switch field {
		case "uploadKey":
			if !assetUploadKeyPattern.MatchString(value) {
				return target, "", nil, nil, false, e.BadRequestError("Invalid upload key", nil)
			}
			keyHash = assetUploadDigest([]byte(value))
		case "reuseExactPhoto":
			if value != "true" && value != "false" {
				return target, "", nil, nil, false, badForm
			}
			reuseExactPhoto = value == "true"
		case "metadata":
			if err := json.Unmarshal([]byte(value), &metadata); err != nil || metadata == nil {
				return target, "", nil, nil, false, e.BadRequestError("Invalid asset metadata", nil)
			}
		case "trail", "waypoint", "summit_log":
			if value != "" && !trailRecordID.MatchString(value) {
				return target, "", nil, nil, false, e.BadRequestError("Invalid asset target", nil)
			}
			switch field {
			case "trail":
				target.Trail = value
			case "waypoint":
				target.Waypoint = value
			case "summit_log":
				target.SummitLog = value
			}
		default:
			return target, "", nil, nil, false, badForm
		}
	}
	if keyHash == "" {
		return target, "", nil, nil, false, e.BadRequestError("Upload key is required", nil)
	}
	if target == (assetUploadTarget{}) {
		return target, "", nil, nil, false, e.BadRequestError("Asset target is required", nil)
	}
	file, err := filesystem.NewFileFromMultipart(form.File["file"][0])
	return target, keyHash, file, metadata, reuseExactPhoto, err
}

func resolveAssetUploadTarget(app core.App, info *core.RequestInfo, target assetUploadTarget) (assetUploadTarget, error) {
	userID := info.Auth.Id
	for _, child := range []struct{ collection, id, label string }{
		{"waypoints", target.Waypoint, "Waypoint"},
		{"summit_logs", target.SummitLog, "Summit log"},
	} {
		if child.id == "" {
			continue
		}
		record, err := visibleAssetUploadTarget(app, info, child.collection, child.id)
		if err != nil {
			return target, err
		}
		parent := record.GetString("trail")
		if target.Trail == "" {
			target.Trail = parent
		} else if target.Trail != parent {
			return target, apis.NewBadRequestError(child.label+" does not belong to trail", nil)
		}
	}
	if target.Waypoint != "" || target.SummitLog == "" {
		if target.Trail == "" {
			return target, apis.NewForbiddenError("Insufficient permissions for trail", nil)
		}
		if _, err := visibleAssetUploadTarget(app, info, "trails", target.Trail); err != nil {
			return target, err
		}
		if target.Waypoint != "" {
			if err := ensureCanEditWaypointTarget(app, userID, target.Waypoint, target.Trail); err != nil {
				return target, err
			}
		} else if err := ensureCanEditTrailTarget(app, userID, target.Trail); err != nil {
			return target, err
		}
	}
	if target.SummitLog != "" {
		// An entry's own author doesn't need access to the parent trail.
		if err := ensureCanEditSummitLogTarget(app, userID, target.SummitLog, target.Trail); err != nil {
			return target, err
		}
	}
	// A child's parent was needed for fresh authorization and optional
	// context validation, but isn't itself a linked target.
	if target.Waypoint != "" || target.SummitLog != "" {
		target.Trail = ""
	}
	return target, nil
}

func visibleAssetUploadTarget(app core.App, info *core.RequestInfo, collection, id string) (*core.Record, error) {
	record, err := app.FindRecordById(collection, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, apis.NewNotFoundError("Asset target not found", nil)
	}
	if err != nil {
		return nil, err
	}
	if allowed, err := app.CanAccessRecord(record, info, record.Collection().ViewRule); err != nil {
		return nil, err
	} else if !allowed {
		return nil, apis.NewNotFoundError("Asset target not found", nil)
	}
	return record, nil
}

func (receipt assetUploadReceipt) replay(app core.App, info *core.RequestInfo, actorID string, links []assetUploadLink) (*core.Record, error) {
	asset, err := app.FindRecordById("assets", receipt.AssetID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errUploadKeyConflict
	}
	if err != nil {
		return nil, err
	}
	file := asset.GetString("file")
	if asset.GetString("author") != actorID || asset.GetString("type") != "photo" ||
		asset.GetString("storage_mode") != "copy" || file == "" || assetUploadDigest([]byte(file)) != receipt.FileHash {
		return nil, errUploadKeyConflict
	}
	var linkIDs []string
	if err := json.Unmarshal([]byte(receipt.LinkIDs), &linkIDs); err != nil || len(linkIDs) != len(links) {
		return nil, errors.New("invalid asset upload receipt link IDs")
	}
	for i, target := range links {
		link, err := app.FindRecordById(target.collection, linkIDs[i])
		if errors.Is(err, sql.ErrNoRows) {
			return nil, errUploadKeyConflict
		}
		if err != nil {
			return nil, err
		}
		if link.GetString("asset") != asset.Id || link.GetString(target.field) != target.targetID {
			return nil, errUploadKeyConflict
		}
	}
	if allowed, err := app.CanAccessRecord(asset, info, asset.Collection().ViewRule); err != nil {
		return nil, err
	} else if !allowed {
		return nil, apis.NewNotFoundError("Asset not found", nil)
	}
	return asset, nil
}

func assetUploadDigest(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}
