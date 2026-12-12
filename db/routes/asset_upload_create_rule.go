package routes

import (
	"context"
	"fmt"
	"maps"
	"regexp"
	"slices"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/search"
	"github.com/pocketbase/pocketbase/tools/security"
)

var assetUploadColumn = regexp.MustCompile(`^[a-zA-Z0-9_]+$`)

// SQLite reserves the sqlite_ prefix for persistent names. Keep the CTE
// distinct from every real collection, including the one being created.
const assetUploadCandidateTable = "sqlite_wanderer_upload_candidate"

// Native link rules may refer to the newly created asset, so we can't
// evaluate those rules before the transaction. Reject known disabled or
// incompatible link configurations before staging any media.
func precheckAssetUploadLinks(app core.App, links []assetUploadLink) error {
	for _, target := range links {
		collection, err := app.FindCollectionByNameOrId(target.collection)
		if err != nil {
			return err
		}
		if err := checkAssetUploadCreateShape(collection, map[string]any{"asset": "", target.field: target.targetID}); err != nil {
			return err
		}
	}
	return nil
}

// checkAssetUploadCreateRule is the read-only, base-record portion of
// PocketBase 0.38's apis.recordCreate. A native CreateRule resolves ordinary
// fields against a dummy row, but @collection and back-relations refer to
// existing rows. Checking the rule against an inserted record is not equivalent.
func checkAssetUploadCreateRule(ctx context.Context, app core.App, collection *core.Collection, info *core.RequestInfo, body map[string]any) error {
	if err := checkAssetUploadCreateShape(collection, body); err != nil {
		return err
	}
	if *collection.CreateRule == "" {
		return nil
	}

	candidate := core.NewRecord(collection)
	requestInfo := *info
	requestInfo.Body = candidate.ReplaceModifiers(body)
	candidate.Load(requestInfo.Body)
	// Match the native create's temporary ID, not the future storage ID.
	suffix := "__pb_create__" + security.PseudorandomString(6)
	candidate.Id = "__temp_id__" + suffix
	candidate.SetVerified(false)
	row, err := candidate.DBExport(app)
	if err != nil {
		return apis.NewBadRequestError("Failed to create record", err)
	}
	params := make(dbx.Params, len(row))
	columns := make([]string, 0, len(row))
	for i, column := range slices.Sorted(maps.Keys(row)) {
		if !assetUploadColumn.MatchString(column) {
			return apis.NewBadRequestError("Unsupported asset upload field configuration", nil)
		}
		param := fmt.Sprintf("upload_col_%d", i)
		columns = append(columns, "{:"+param+"} AS [["+column+"]]")
		params[param] = row[column]
	}

	dummy := *collection
	dummy.Id += suffix
	dummy.Name = assetUploadCandidateTable
	query := app.ConcurrentDB().Select("(1)").From(dummy.Name).AndBind(params).
		PreFragment("WITH {{" + assetUploadCandidateTable + "}} AS (SELECT " + strings.Join(columns, ",") + ")")
	resolver := assetUploadCreateResolver{core.NewRecordFieldResolver(app, &dummy, &requestInfo, true)}
	expr, err := search.FilterData(*collection.CreateRule).BuildExpr(resolver)
	if err != nil {
		return apis.NewBadRequestError("Failed to create record", err)
	}
	query.AndWhere(expr)
	if err := resolver.UpdateQuery(query); err != nil {
		return apis.NewBadRequestError("Failed to create record", err)
	}
	var exists int
	if err := query.Limit(1).WithContext(ctx).Row(&exists); err != nil || exists != 1 {
		return apis.NewBadRequestError("Failed to create record", err)
	}
	return nil
}

func checkAssetUploadCreateShape(collection *core.Collection, body map[string]any) error {
	if collection.CreateRule == nil {
		return apis.NewForbiddenError("Only superusers can perform this action", nil)
	}
	if !collection.IsBase() {
		return apis.NewBadRequestError("Unsupported asset upload collection", nil)
	}
	for name := range body {
		if field := collection.Fields.GetByName(name); field == nil || field.GetHidden() {
			return apis.NewBadRequestError("Unsupported asset upload field configuration", nil)
		}
	}
	return nil
}

type assetUploadCreateResolver struct{ *core.RecordFieldResolver }

func (r assetUploadCreateResolver) Resolve(field string) (*search.ResolverResult, error) {
	name, _, _ := strings.Cut(field, ":")
	switch name {
	case "@request.headers.content_length", "@request.headers.transfer_encoding":
		// The multipart wire length/framing doesn't describe either of the
		// equivalent record bodies. Don't grant a write based on it.
		return nil, fmt.Errorf("unsupported asset create-rule request framing field %s", name)
	}
	return r.RecordFieldResolver.Resolve(field)
}
