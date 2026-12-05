package main

import (
	"bytes"
	"net/http"
	"strings"
	"testing"

	"pocketbase/routes"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

func TestLegacyPhotoURLSurvivesSuccessiveAccountHandovers(t *testing.T) {
	f := newRecordHooksFixture(t)
	original, first, second, viewer := f.localActor("original"), f.localActor("first"), f.localActor("second"), f.localActor("viewer")
	trail := f.save("trails", map[string]any{"author": original.Id, "name": "Private legacy trail"})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": viewer.Id, "permission": "view"})
	f.bindHooks()

	photoBytes := handoverPhotoBytes(t)
	file, err := filesystem.NewFileFromBytes(photoBytes, "stored.png")
	if err != nil {
		t.Fatal(err)
	}
	const legacyName = "old-photo.png"
	asset := f.save("assets", map[string]any{"author": original.Id, "type": "photo", "storage_mode": "copy", "file": file,
		"metadata": map[string]any{"source_collection": "trails", "source_record": trail.Id, "source_file": legacyName, "label": "Retained photo"}})
	link := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": asset.Id})

	api, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	api.BindFunc(routes.LegacyPhotoFileRedirect)
	mux, err := api.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	viewerToken := handoverToken(t, handoverUser(t, f.app, viewer))
	legacyPath := "/api/files/trails/" + trail.Id + "/" + legacyName
	filePath := "/api/files/" + asset.Collection().Id + "/" + asset.Id + "/" + asset.GetString("file")
	assertLegacyURL := func() {
		t.Helper()
		response := handoverRequest(t, mux, viewerToken, http.MethodGet, legacyPath, "", http.StatusTemporaryRedirect)
		if response.Header().Get("Location") != filePath {
			t.Fatalf("legacy URL no longer points to the same stored photo: %s", response.Header().Get("Location"))
		}
		download := handoverRequest(t, mux, viewerToken, http.MethodGet, filePath, "", http.StatusOK)
		if !bytes.Equal(download.Body.Bytes(), photoBytes) {
			t.Fatal("legacy redirect no longer serves the retained bytes")
		}
		denied := handoverRequest(t, mux, "", http.MethodGet, legacyPath, "", http.StatusNotFound)
		if denied.Header().Get("Location") != "" || denied.Header().Get("Cache-Control") != "no-store" {
			t.Fatal("private legacy URL gave an unauthorized viewer a redirect")
		}
	}
	assertLegacyURL()

	assetPath := "/api/collections/assets/records/" + asset.Id
	previous := original
	for _, next := range []*core.Record{first, second} {
		// Model an already-transferred target that will survive account
		// deletion. Legacy redirects also require the target's author.
		trail.Set("author", next.Id)
		if err := f.app.Save(trail); err != nil {
			t.Fatal(err)
		}
		if err := f.app.Delete(handoverUser(t, f.app, previous)); err != nil {
			t.Fatal(err)
		}
		assertLegacyURL()
		token := handoverToken(t, handoverUser(t, f.app, next))
		response := handoverRequest(t, mux, token, http.MethodPatch, assetPath, `{"metadata":{"label":"Retained photo","source_file":"other.png"}}`, http.StatusOK)
		if body := response.Body.String(); strings.Contains(body, `"source_file"`) || strings.Contains(body, legacyName) || !strings.Contains(body, `"label":"Retained photo"`) {
			t.Fatalf("handed-over photo export did not keep only its public metadata: %s", body)
		}
		assertLegacyURL()

		stored, err := f.app.FindRecordById("assets", asset.Id)
		if err != nil || stored.GetString("author") != next.Id {
			t.Fatalf("photo handover did not preserve the record: %v", err)
		}
		aliases := util.AssetLegacyPhotoAliases(stored)
		if len(aliases) != 1 || aliases[0] != (util.LegacyPhotoAlias{Collection: "trails", Record: trail.Id, File: legacyName}) {
			t.Fatalf("trusted redirect data changed on handover or metadata edit: %v", aliases)
		}
		storedLink, err := f.app.FindRecordById("trail_assets", link.Id)
		if err != nil || storedLink.GetString("asset") != asset.Id || storedLink.GetString("created") != link.GetString("created") {
			t.Fatalf("original link changed across handovers: %v", err)
		}
		previous = next
	}
}
