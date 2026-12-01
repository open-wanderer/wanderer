package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"pocketbase/routes"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

func TestTrailMergePhotoTransferPublicError(t *testing.T) {
	const safeMessage = "Trail_merge_photo_transfer_failed."
	const file = "private-original.webp"
	const storageDetail = "photo backend https://storage.invalid/private-bucket/ at /private/storage"
	for _, tc := range []struct {
		name    string
		delete  bool
		linkErr error
		message string
	}{
		{"missing_foreign_original", true, nil, safeMessage},
		{"wrapped_validation", true, validation.Errors{"file": validation.NewError("private_storage_error", storageDetail)}, safeMessage},
		{"legacy_error", false, errors.New("legacy merge failure"), "Legacy merge failure."},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			author := actor
			if tc.linkErr == nil {
				author = f.localActor("contributor")
			}
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			asset := f.save("assets", map[string]any{
				"author": author.Id, "type": "photo", "storage_mode": "copy", "file": file,
			})
			link := f.save("trail_assets", map[string]any{"trail": source.Id, "asset": asset.Id})
			f.bindHooks()
			if tc.linkErr != nil {
				f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
					if e.Record.GetString("asset") == asset.Id {
						return tc.linkErr
					}
					return e.Next()
				})
			}

			api, err := apis.NewRouter(f.app)
			if err != nil {
				t.Fatal(err)
			}
			api.POST("/trail-merge", routes.TrailMerge(mergeTestSearch(t), nil))
			mux, err := api.BuildMux()
			if err != nil {
				t.Fatal(err)
			}
			token := handoverToken(t, handoverUser(t, f.app, actor))
			payload := fmt.Sprintf(`{"sourceTrailId":%q,"targetTrailId":%q,"settings":{"photos":true,"delete":%t}}`, source.Id, target.Id, tc.delete)
			response := handoverRequest(t, mux, token, http.MethodPost, "/trail-merge", payload, http.StatusBadRequest)

			var body struct {
				Status  int                        `json:"status"`
				Message string                     `json:"message"`
				Data    map[string]json.RawMessage `json:"data"`
			}
			if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
				t.Fatal(err)
			}
			if body.Status != http.StatusBadRequest || body.Message != tc.message || body.Data == nil || len(body.Data) != 0 {
				t.Errorf("unexpected public error response: %s", response.Body.String())
			}
			for _, private := range []string{source.Id, target.Id, asset.Id, file, "/private/storage", "storage.invalid", "private-bucket"} {
				if strings.Contains(response.Body.String(), private) {
					t.Errorf("response includes private detail %q", private)
				}
			}
			assertMergeRolledBack(t, f, source, target, asset, link)
		})
	}
}
