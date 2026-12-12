package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

const waypointAssetLinks = "waypoint_assets"

func newWaypointAssetLink(t *testing.T, app core.App, waypoint, photo *core.Record) *core.Record {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId(waypointAssetLinks)
	if err != nil {
		t.Fatal(err)
	}
	link := core.NewRecord(collection)
	link.Set("waypoint", waypoint.Id)
	link.Set("asset", photo.Id)
	return link
}

type waypointAssetWriteObservations struct {
	validations, commits int
	outerTx              core.App
}

func observeWaypointAssetWrites(t *testing.T, app core.App) *waypointAssetWriteObservations {
	observed := &waypointAssetWriteObservations{}
	app.OnRecordValidate(waypointAssetLinks).BindFunc(func(e *core.RecordEvent) error {
		observed.validations++
		if !e.App.IsTransactional() || e.App.ConcurrentDB() != e.App.NonconcurrentDB() {
			t.Error("link validation does not share the write transaction")
		}
		if observed.outerTx != nil && observed.outerTx != e.App {
			t.Error("link validation did not reuse the caller's transaction")
		}
		return e.Next()
	})
	afterSave := func(e *core.RecordEvent) error {
		observed.commits++
		if e.App != app {
			t.Error("success hook did not get the original app")
		}
		saved, err := e.App.FindRecordById(waypointAssetLinks, e.Record.Id)
		if err != nil {
			return fmt.Errorf("success hook could not read the committed link: %w", err)
		}
		if saved.GetString("asset") != e.Record.GetString("asset") || saved.GetString("waypoint") != e.Record.GetString("waypoint") {
			t.Error("success hook did not see the committed relations")
		}
		return e.Next()
	}
	app.OnRecordAfterCreateSuccess(waypointAssetLinks).BindFunc(afterSave)
	app.OnRecordAfterUpdateSuccess(waypointAssetLinks).BindFunc(afterSave)
	return observed
}

func TestWaypointAssetLinkModelWriteTransaction(t *testing.T) {
	for _, path := range []string{"standalone", "nested"} {
		t.Run(path, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			owner := f.localActor("owner")
			trail := f.save("trails", map[string]any{"name": "Ridge", "author": owner.Id})
			waypoint := f.save("waypoints", map[string]any{"name": "Hut", "trail": trail.Id, "author": owner.Id})
			link := newWaypointAssetLink(t, f.app, waypoint, f.photo(owner))
			replacement := f.photo(owner)
			f.bindHooks()
			observed := observeWaypointAssetWrites(t, f.app)

			ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
			defer cancel()
			save := func() error {
				if path == "standalone" {
					return f.app.SaveWithContext(ctx, link)
				}
				return f.app.RunInTransaction(func(tx core.App) error {
					observed.outerTx = tx
					defer func() { observed.outerTx = nil }()
					commits := observed.commits
					if err := tx.SaveWithContext(ctx, link); err != nil {
						return err
					}
					if observed.commits != commits {
						return errors.New("link success hook ran before the outer transaction committed")
					}
					return nil
				})
			}
			if err := save(); err != nil {
				t.Fatal(err)
			}
			link.Set("asset", replacement.Id)
			if err := save(); err != nil {
				t.Fatal(err)
			}
			if observed.validations != 2 || observed.commits != 2 {
				t.Fatalf("observed %d validations and %d commits, want two of each", observed.validations, observed.commits)
			}
		})
	}
}

func TestWaypointAssetLinkRESTWriteTransaction(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner := f.localActor("owner")
	editor := f.localActor("editor")
	viewer := f.localActor("viewer")
	trail := f.save("trails", map[string]any{"name": "Ridge", "author": owner.Id})
	waypoint := f.save("waypoints", map[string]any{"name": "Hut", "trail": trail.Id, "author": owner.Id})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": viewer.Id, "permission": "view"})
	editorLink := newWaypointAssetLink(t, f.app, waypoint, f.photo(editor))
	viewerPhoto := f.photo(viewer)
	f.bindHooks()
	observed := observeWaypointAssetWrites(t, f.app)

	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	request := func(actor *core.Record, method, path, body string, status int) []byte {
		t.Helper()
		user, err := f.app.FindRecordById("users", actor.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		token, err := user.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequestWithContext(t.Context(), method, path, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", token)
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		if res.Code != status {
			t.Fatalf("%s %s: got %d, want %d: %s", method, path, res.Code, status, res.Body.String())
		}
		return res.Body.Bytes()
	}

	const path = "/api/collections/" + waypointAssetLinks + "/records"
	body := fmt.Sprintf(`{"waypoint":%q,"asset":%q}`, waypoint.Id, editorLink.GetString("asset"))
	// Before the photo-sharing migration, ordinary REST writes are locked.
	if editorLink.Collection().CreateRule == nil && editorLink.Collection().UpdateRule == nil {
		request(editor, http.MethodPost, path, body, http.StatusForbidden)
		request(editor, http.MethodPatch, path+"/pendingassetlnk", `{}`, http.StatusForbidden)
		if observed.validations != 0 || observed.commits != 0 {
			t.Fatal("locked requests reached the model hooks")
		}
		t.Log("ordinary REST writes are locked in this schema")
		return
	}
	request(viewer, http.MethodPost, path,
		fmt.Sprintf(`{"waypoint":%q,"asset":%q}`, waypoint.Id, viewerPhoto.Id), http.StatusBadRequest)
	response := request(editor, http.MethodPost, path, body, http.StatusOK)
	var link struct{ ID string }
	if err := json.Unmarshal(response, &link); err != nil {
		t.Fatal(err)
	}
	request(viewer, http.MethodPatch, path+"/"+link.ID, `{}`, http.StatusNotFound)
	request(editor, http.MethodPatch, path+"/"+link.ID, `{}`, http.StatusOK)
	if observed.validations != 2 || observed.commits != 2 {
		t.Fatalf("observed %d validations and %d commits, want two of each", observed.validations, observed.commits)
	}
}

func TestWaypointAssetLinkWriteDoesNotOutrunCascade(t *testing.T) {
	for _, action := range []string{"create", "update"} {
		for _, kind := range []string{"waypoint", "trail", "asset"} {
			t.Run(action+"/"+kind, func(t *testing.T) {
				f := newRecordHooksFixture(t)
				owner := f.localActor("owner")
				trail := f.save("trails", map[string]any{"name": "Ridge", "author": owner.Id})
				waypoint := f.save("waypoints", map[string]any{"name": "Hut", "trail": trail.Id, "author": owner.Id})
				photo := f.photo(owner)
				link := newWaypointAssetLink(t, f.app, waypoint, photo)
				link.Id = "pendingassetlnk"
				target, field := waypoint, "waypoint"
				var cascadedLink *core.Record
				switch kind {
				case "trail":
					target = trail
				case "asset":
					target, field = photo, "asset"
					other := f.save("waypoints", map[string]any{"name": "Camp", "trail": trail.Id, "author": owner.Id})
					cascadedLink = f.save(waypointAssetLinks, map[string]any{"waypoint": other.Id, "asset": photo.Id})
				}
				var originalID string
				if action == "update" {
					if field == "asset" {
						originalID = f.photo(owner).Id
					} else {
						other := f.save("trails", map[string]any{"name": "Valley", "author": owner.Id})
						originalID = f.save("waypoints", map[string]any{"name": "Bridge", "trail": other.Id, "author": owner.Id}).Id
					}
					requestedID := link.GetString(field)
					link.Set(field, originalID)
					if err := f.app.Save(link); err != nil {
						t.Fatal(err)
					}
					link.Set(field, requestedID)
				}
				f.bindHooks()

				ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
				defer cancel()
				writer := f.app.NonconcurrentDB().(*dbx.DB).DB()
				writeDone := make(chan error, 1)
				if err := f.app.RunInTransaction(func(tx core.App) error {
					if err := tx.DeleteWithContext(ctx, target); err != nil {
						return err
					}
					// Hold the completed cascade open until the competing save
					// queues for the writer. Without the fix it has already
					// validated against the still-visible pre-delete relations.
					waits := writer.Stats().WaitCount
					go func() { writeDone <- f.app.SaveWithContext(ctx, link) }()
					tick := time.NewTicker(time.Millisecond)
					defer tick.Stop()
					for writer.Stats().WaitCount == waits {
						select {
						case <-ctx.Done():
							return fmt.Errorf("link write did not queue: %w", ctx.Err())
						case err := <-writeDone:
							return fmt.Errorf("link write did not wait for the writer: %v", err)
						case <-tick.C:
						}
					}
					return nil
				}); err != nil {
					t.Fatal(err)
				}
				var firstErr error
				select {
				case firstErr = <-writeDone:
				case <-ctx.Done():
					t.Fatalf("link write did not finish: %v", ctx.Err())
				}
				for i, err := range []error{firstErr, f.app.SaveWithContext(ctx, link)} {
					var fields validation.Errors
					var invalid validation.Error
					if !errors.As(err, &fields) || !errors.As(fields[field], &invalid) || invalid.Code() != "validation_missing_rel_records" {
						t.Errorf("attempt %d: expected missing %s validation error, got %v", i+1, field, err)
					}
				}
				saved, err := f.app.FindRecordById(waypointAssetLinks, link.Id)
				if action == "create" && !errors.Is(err, sql.ErrNoRows) {
					t.Fatalf("create left a dangling link after the cascade: %v", err)
				}
				if action == "update" && (err != nil || saved.GetString(field) != originalID) {
					t.Fatalf("failed update did not preserve the original %s: %v", field, err)
				}
				if cascadedLink != nil {
					if _, err := f.app.FindRecordById(waypointAssetLinks, cascadedLink.Id); !errors.Is(err, sql.ErrNoRows) {
						t.Fatalf("asset deletion did not cascade to its existing link: %v", err)
					}
				}
			})
		}
	}
}
