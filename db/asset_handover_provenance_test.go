package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"maps"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"pocketbase/util"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

func TestAssetHandoverDoesNotExposePrivateOrigin(t *testing.T) {
	f := newRecordHooksFixture(t)
	collection, err := f.app.FindCollectionByNameOrId("assets")
	if err != nil {
		t.Fatal(err)
	}
	if collection.ViewRule == nil {
		// The foundation's records API is not open yet. Model the relevant
		// reads and author edit here; later runs keep the migrated rules.
		f.allowAssetReads()
		read := `(@request.auth.id != "" && (
			author.user = @request.auth.id || trail_assets_via_asset.trail.trail_share_via_trail.actor.user ?= @request.auth.id
		)) || trail_assets_via_asset.trail.public ?= true`
		update := `@request.auth.id != "" && author.user = @request.auth.id`
		collection.ListRule, collection.ViewRule, collection.UpdateRule = &read, &read, &update
		if err := f.app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}

	contributor, recipient, sourceOwner := f.localActor("contributor"), f.localActor("recipient"), f.localActor("sourceowner")
	admin := f.save("_superusers", map[string]any{"email": "admin@a.example", "password": "long-test-password"})
	origin := f.save("trails", map[string]any{"name": "Private origin", "author": sourceOwner.Id})
	target := f.save("trails", map[string]any{"name": "Public destination", "author": recipient.Id, "public": true})
	f.save("trail_share", map[string]any{"trail": origin.Id, "actor": contributor.Id, "permission": "view"})
	f.save("trail_share", map[string]any{"trail": target.Id, "actor": contributor.Id, "permission": "edit"})
	originalPhoto := f.photo(sourceOwner)
	f.save("trail_assets", map[string]any{"trail": origin.Id, "asset": originalPhoto.Id})
	f.bindHooks()

	const legacyFile = "private-alias.png"
	const identity = "https://example.com/api/v1/assets/canonical"
	const marker = "source_handover_internal"
	provenance := map[string]string{
		"source_collection": "trails", "source_record": origin.Id, "source_file": legacyFile,
		"copied_from": originalPhoto.Id, "original_filename": "private-original.png", "source_external_provider": "private-provider",
	}
	metadata := map[string]any{"label": "Contribution", "merged_assets": []any{map[string]any{"source_record": origin.Id}}}
	for key, value := range provenance {
		metadata[key] = value
	}
	photoBytes := handoverPhotoBytes(t)
	file, err := filesystem.NewFileFromBytes(photoBytes, "contribution.png")
	if err != nil {
		t.Fatal(err)
	}
	asset := f.save("assets", map[string]any{"author": contributor.Id, "type": "photo", "storage_mode": "copy", "file": file,
		"metadata": metadata, "external_provider": "federation", "external_id": identity})
	link := saveDatedHandoverLink(t, f.app, "trail_assets", map[string]any{"trail": target.Id, "asset": asset.Id}, "2025-01-01 00:00:00.000Z")
	var public struct {
		ContentHash string `json:"content_hash"`
	}
	if err := asset.UnmarshalJSONField("metadata", &public); err != nil || public.ContentHash == "" {
		t.Fatalf("fixture did not write a content hash: %v", err)
	}

	api, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := api.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	contributorUser := handoverUser(t, f.app, contributor)
	contributorToken, recipientToken := handoverToken(t, contributorUser), handoverToken(t, handoverUser(t, f.app, recipient))
	assetPath := "/api/collections/assets/records/" + asset.Id
	sourceAssetPath := "/api/collections/assets/records/" + originalPhoto.Id
	targetPath := "/api/collections/trails/records/" + target.Id + "?expand=trail_assets_via_trail.asset"
	originPath := "/api/collections/trails/records/" + origin.Id
	check := func(response *httptest.ResponseRecorder, label string, showOrigin bool) {
		t.Helper()
		body := response.Body.String()
		for _, item := range []string{`"label":"` + label + `"`, `"content_hash":"` + public.ContentHash + `"`, `"external_id":"` + identity + `"`} {
			if !strings.Contains(body, item) {
				t.Fatalf("photo, public metadata or canonical identity missing: %s", body)
			}
		}
		for key, value := range provenance {
			if strings.Contains(body, `"`+key+`":"`+value+`"`) != showOrigin || !showOrigin && strings.Contains(body, `"`+key+`"`) {
				t.Fatalf("unexpected visibility of %s: %s", key, body)
			}
		}
		if strings.Contains(body, `"merged_assets"`) != showOrigin || strings.Contains(body, `"source_metadata"`) || strings.Contains(body, `"`+marker+`"`) {
			t.Fatalf("unexpected private fields: %s", body)
		}
	}

	handoverRequest(t, mux, contributorToken, http.MethodGet, originPath, "", http.StatusOK)
	handoverRequest(t, mux, contributorToken, http.MethodGet, sourceAssetPath, "", http.StatusOK)
	handoverRequest(t, mux, recipientToken, http.MethodGet, originPath, "", http.StatusNotFound)
	handoverRequest(t, mux, recipientToken, http.MethodGet, sourceAssetPath, "", http.StatusNotFound)
	check(handoverRequest(t, mux, contributorToken, http.MethodGet, assetPath, "", http.StatusOK), "Contribution", true)
	// Keep the unchanged hash in these metadata edits at the foundation,
	// before the later request hook starts restoring it automatically.
	hashEntry := `"content_hash":"` + public.ContentHash + `",`
	check(handoverRequest(t, mux, contributorToken, http.MethodPatch, assetPath,
		`{"metadata":{`+hashEntry+`"label":"Contribution","`+marker+`":true},"source_metadata":{"`+marker+`":true}}`, http.StatusOK), "Contribution", true)
	check(handoverRequest(t, mux, recipientToken, http.MethodGet, targetPath, "", http.StatusOK), "Contribution", false)

	deleteStopped := errors.New("actor deletion stopped")
	stop := true
	f.app.OnRecordDeleteExecute("activitypub_actors").BindFunc(func(e *core.RecordEvent) error {
		if stop && e.Record.Id == contributor.Id {
			return deleteStopped
		}
		return e.Next()
	})
	if err := f.app.Delete(contributorUser); !errors.Is(err, deleteStopped) {
		t.Fatalf("could not exercise the account-deletion rollback: %v", err)
	}
	check(handoverRequest(t, mux, contributorToken, http.MethodGet, assetPath, "", http.StatusOK), "Contribution", true)
	stop = false
	if err := f.app.Delete(contributorUser); err != nil {
		t.Fatal(err)
	}
	if f.exists(contributorUser) || f.exists(contributor) || !f.exists(origin) {
		t.Fatal("the account deletion did not leave the independent private origin intact")
	}
	handoverRequest(t, mux, recipientToken, http.MethodGet, originPath, "", http.StatusNotFound)
	handoverRequest(t, mux, recipientToken, http.MethodGet, sourceAssetPath, "", http.StatusNotFound)
	for _, token := range []string{recipientToken, "", handoverToken(t, admin)} {
		check(handoverRequest(t, mux, token, http.MethodGet, assetPath, "", http.StatusOK), "Contribution", false)
		check(handoverRequest(t, mux, token, http.MethodGet, targetPath, "", http.StatusOK), "Contribution", false)
	}
	check(handoverRequest(t, mux, recipientToken, http.MethodPatch, assetPath,
		`{"metadata":{`+hashEntry+`"label":"Recipient edit","`+marker+`":false,"source_file":"untrusted.png"},"source_metadata":null}`, http.StatusOK), "Recipient edit", false)
	check(handoverRequest(t, mux, recipientToken, http.MethodGet, assetPath, "", http.StatusOK), "Recipient edit", false)

	for table, prefix := range map[string]string{"assets": "", "trail_assets": "asset."} {
		filterPath := "/api/collections/" + table + "/records?filter="
		for _, field := range []string{"source_record", "copied_from"} {
			filter := prefix + "metadata." + field + " = '" + provenance[field] + "'"
			response := handoverRequest(t, mux, recipientToken, http.MethodGet, filterPath+url.QueryEscape(filter), "", http.StatusOK)
			var page struct{ TotalItems int }
			if err := json.Unmarshal(response.Body.Bytes(), &page); err != nil || page.TotalItems != 0 {
				t.Fatalf("prior provenance remained in public metadata for filtering: %s", response.Body.String())
			}
		}
		filter := prefix + "source_metadata.source_record = '" + origin.Id + "'"
		handoverRequest(t, mux, recipientToken, http.MethodGet, filterPath+url.QueryEscape(filter), "", http.StatusBadRequest)
	}

	stored, err := f.app.FindRecordById("assets", asset.Id)
	if err != nil || stored.GetString("author") != recipient.Id || stored.GetString("file") != asset.GetString("file") {
		t.Fatalf("asset identity or ownership changed unexpectedly: %v", err)
	}
	retained := map[string]any{marker: true, "source_collection": "trails", "source_record": origin.Id, "source_file": legacyFile}
	if got := util.AssetProvenanceMetadata(stored); !maps.Equal(got, retained) {
		t.Fatalf("retained more than the trusted legacy alias, or altered it: %v", got)
	}
	actualLink, err := f.app.FindRecordById("trail_assets", link.Id)
	if err != nil || actualLink.GetString("asset") != asset.Id || actualLink.GetString("trail") != target.Id || actualLink.GetString("created") != link.GetString("created") {
		t.Fatalf("handover changed the contributed link or its order: %v", err)
	}
	filePath := "/api/files/" + stored.Collection().Id + "/" + stored.Id + "/" + stored.GetString("file")
	download := handoverRequest(t, mux, recipientToken, http.MethodGet, filePath, "", http.StatusOK)
	if !bytes.Equal(download.Body.Bytes(), photoBytes) {
		t.Fatal("handover changed the photo bytes")
	}
}

func TestAssetHandoverKeepsCollisionAndDuplicateProvenanceSeparate(t *testing.T) {
	for _, scenario := range []string{"equal bytes", "different bytes"} {
		t.Run(scenario, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			contributor, recipient := f.localActor("contributor"), f.localActor("recipient")
			trail := f.save("trails", map[string]any{"name": "Recipient trail", "author": recipient.Id})
			f.bindHooks()
			photo := func(author *core.Record, privateOrigin string, body []byte) *core.Record {
				t.Helper()
				file, err := filesystem.NewFileFromBytes(body, "photo.png")
				if err != nil {
					t.Fatal(err)
				}
				return f.save("assets", map[string]any{"author": author.Id, "type": "photo", "storage_mode": "copy", "file": file,
					"external_provider": "provider", "external_id": "same-photo", "metadata": map[string]any{"original_filename": privateOrigin}})
			}
			body := handoverPhotoBytes(t)
			source := photo(contributor, "contributor-original.png", body)
			if scenario == "different bytes" {
				body = append(body, []byte("different photo")...)
			}
			kept := photo(recipient, "recipient-original.png", body)
			f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": source.Id})
			f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": kept.Id})
			if err := f.app.Delete(handoverUser(t, f.app, contributor)); err != nil {
				t.Fatal(err)
			}
			stored, err := f.app.FindRecordById("assets", kept.Id)
			if err != nil {
				t.Fatal(err)
			}
			want := map[string]any{"original_filename": "recipient-original.png"}
			if got := util.AssetProvenanceMetadata(stored); !maps.Equal(got, want) || util.AssetMetadataWithProvenance(stored)["original_filename"] != want["original_filename"] {
				t.Fatalf("recipient's own provenance changed: %v", got)
			}
			if scenario == "equal bytes" {
				if f.exists(source) {
					t.Fatal("equal-byte identity did not merge into the recipient's photo")
				}
				return
			}
			inherited, err := f.app.FindRecordById("assets", source.Id)
			if err != nil || inherited.GetString("author") != recipient.Id || inherited.GetString("external_id") != "" || inherited.GetString("external_provider") != "" {
				t.Fatalf("different bytes did not survive without a conflicting identity: %v", err)
			}
			hidden := util.AssetProvenanceMetadata(inherited)
			if hidden["source_external_id"] != "same-photo" || hidden["source_external_provider"] != "provider" || hidden["original_filename"] != nil {
				t.Fatalf("incorrect internal collision history: %v", hidden)
			}
			metadata := util.AssetMetadataWithProvenance(inherited)
			if metadata["source_external_id"] != nil || metadata["source_external_provider"] != nil || metadata["original_filename"] != nil {
				t.Fatalf("internal collision history leaked to the new owner: %v", metadata)
			}
		})
	}
}

func handoverUser(t *testing.T, app core.App, actor *core.Record) *core.Record {
	t.Helper()
	user, err := app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	return user
}

func handoverToken(t *testing.T, user *core.Record) string {
	t.Helper()
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	return token
}

func handoverRequest(t *testing.T, handler http.Handler, token, method, path, payload string, status int) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(payload))
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	if payload != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, req)
	if response.Code != status {
		t.Fatalf("%s %s: got %d want %d: %s", method, path, response.Code, status, response.Body.String())
	}
	return response
}
