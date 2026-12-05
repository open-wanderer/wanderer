package main

import (
	"bytes"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

func (f *assetUploadFixture) tightenUploadCreateRule(collection, condition string) {
	f.t.Helper()
	c, err := f.app.FindCollectionByNameOrId(collection)
	if err != nil {
		f.t.Fatal(err)
	}
	c.CreateRule = types.Pointer("(" + *c.CreateRule + ") && (" + condition + ")")
	if err := f.app.Save(c); err != nil {
		f.t.Fatal(err)
	}
}

func (f *assetUploadFixture) plainAssetCreate(token, actorID, metadata string) *http.Request {
	f.t.Helper()
	body := map[string]string{"type": "photo", "storage_mode": "copy", "remote_status": "available", "author": actorID}
	if metadata != "" {
		body["metadata"] = metadata
	}
	req := f.request(token, "photo.png", f.png, body, nil)
	req.URL.Path = "/api/collections/assets/records"
	return req
}

func TestAssetUploadHonorsLiveAssetCreateRule(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("asset-rule-owner")
	trail := f.save("trails", map[string]any{"name": "Asset rule", "author": owner.Id})
	token := f.token(owner)
	f.tightenUploadCreateRule("assets", `@request.method = "POST" && @request.context = "default" &&
		@request.headers.x_fixture_policy = "admit" && @request.body.file.originalName = "photo.png" &&
		@request.body.metadata.caption = "accepted" && @request.body.metadata.generated:isset = false &&
		@request.body.uploadKey:isset = false && @request.body.trail:isset = false`)
	const metadata = `{"caption":"accepted"}`
	const reserved = `{"caption":"accepted","generated":{"kind":"route-preview"}}`
	keyed := func(key, header, meta string) *httptest.ResponseRecorder {
		req := f.request(token, "photo.png", f.png, map[string]string{"uploadKey": key, "trail": trail.Id, "metadata": meta}, nil)
		req.Header.Set("X-Fixture-Policy", header)
		return f.serve(req)
	}
	plain := func(header, meta string) *httptest.ResponseRecorder {
		req := f.plainAssetCreate(token, owner.Id, meta)
		req.Header.Set("X-Fixture-Policy", header)
		return f.serve(req)
	}
	assetCreateCalls := 0
	f.app.OnRecordCreate("assets").BindFunc(func(e *core.RecordEvent) error {
		assetCreateCalls++
		return e.Next()
	})
	for _, denied := range []struct{ header, meta string }{
		{"deny", metadata}, {"admit", `{"caption":"rejected"}`}, {"admit", reserved},
	} {
		requireUploadStatus(t, plain(denied.header, denied.meta), 400)
		requireUploadStatus(t, keyed(uploadTestKey, denied.header, denied.meta), 400)
	}
	if assetCreateCalls != 0 {
		t.Fatal("rejected upload reached asset creation")
	}
	f.counts(0, 0, 0, 0, 0, 0)
	requireUploadStatus(t, plain("admit", metadata), 200)
	saved := uploadedAsset(t, keyed(uploadTestKey, "admit", metadata))
	f.counts(2, 1, 0, 0, 1, 2)

	// Reads/replays don't create even after the collection rule is tightened.
	f.tightenUploadCreateRule("assets", `id = "never-admit"`)
	requireUploadStatus(t, keyed(uploadTestOtherKey, "admit", metadata), 400)
	if replayed := uploadedAsset(t, keyed(uploadTestKey, "deny", metadata)); replayed["id"] != saved["id"] {
		t.Fatal("a create-only policy rejected a read-only replay")
	}
	f.counts(2, 1, 0, 0, 1, 2)
}

func TestAssetUploadHonorsLiveLinkCreateRule(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("link-rule-owner")
	trail := f.save("trails", map[string]any{"name": "Link rule", "author": owner.Id})
	point := f.save("waypoints", map[string]any{"author": owner.Id, "trail": trail.Id})
	entry := f.save("summit_logs", map[string]any{"author": owner.Id, "trail": trail.Id})
	deniedEntry := f.save("summit_logs", map[string]any{"author": owner.Id, "trail": trail.Id})
	token := f.token(owner)
	f.tightenUploadCreateRule("summit_log_assets", `@request.headers.content_type = "application/json" &&
		@request.body.asset.author.user = @request.auth.id && @request.body.waypoint:isset = false &&
		@request.body.summit_log = "`+entry.Id+`"`)
	pointCreates, entryCreates := 0, 0
	f.app.OnRecordCreate("waypoint_assets").BindFunc(func(e *core.RecordEvent) error {
		pointCreates++
		return e.Next()
	})
	f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
		entryCreates++
		return e.Next()
	})
	keyed := func(entryID string) *httptest.ResponseRecorder {
		return f.serve(f.request(token, "photo.png", f.png, map[string]string{
			"uploadKey": uploadTestKey, "waypoint": point.Id, "summit_log": entryID,
		}, nil))
	}
	requireUploadStatus(t, keyed(deniedEntry.Id), 400)
	if pointCreates != 1 || entryCreates != 0 {
		t.Fatalf("link policy did not run before the denied link insert: waypoint creates=%d, summit-log creates=%d", pointCreates, entryCreates)
	}
	f.counts(0, 0, 0, 0, 0, 0)

	asset := f.photo(owner)
	plain := func(entryID string) *httptest.ResponseRecorder {
		body, err := json.Marshal(map[string]string{"asset": asset.Id, "summit_log": entryID})
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(http.MethodPost, "/api/collections/summit_log_assets/records", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", token)
		return f.serve(req)
	}
	requireUploadStatus(t, plain(deniedEntry.Id), 400)
	requireUploadStatus(t, plain(entry.Id), 200)
	saved := uploadedAsset(t, keyed(entry.Id))
	f.counts(2, 0, 1, 2, 1, 1)
	f.tightenUploadCreateRule("summit_log_assets", `id = "never-admit"`)
	if replayed := uploadedAsset(t, keyed(entry.Id)); replayed["id"] != saved["id"] {
		t.Fatal("link create rule was reapplied to a read-only replay")
	}
	f.counts(2, 0, 1, 2, 1, 1)
}

func TestAssetUploadCreateRuleOnlySeesExistingCollectionRows(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("self-rule-owner")
	trail := f.save("trails", map[string]any{"name": "Self rule", "author": owner.Id})
	token := f.token(owner)
	// The candidate must not count as an existing asset with this author.
	f.tightenUploadCreateRule("assets", `@collection.assets:existing.author ?= @request.body.author`)
	plain := func() *httptest.ResponseRecorder { return f.serve(f.plainAssetCreate(token, owner.Id, "")) }
	keyed := func() *httptest.ResponseRecorder {
		return f.serve(f.request(token, "photo.png", f.png, map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}, nil))
	}
	requireUploadStatus(t, plain(), 400)
	requireUploadStatus(t, keyed(), 400)
	f.counts(0, 0, 0, 0, 0, 0)
	f.photo(owner)
	requireUploadStatus(t, plain(), 200)
	requireUploadStatus(t, keyed(), 200)
	f.counts(3, 1, 0, 0, 1, 2)
}

func TestAssetUploadCreateRuleFailsClosedOnWireLength(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("framing-rule-owner")
	trail := f.save("trails", map[string]any{"name": "Framing rule", "author": owner.Id})
	token := f.token(owner)
	f.tightenUploadCreateRule("assets", `@request.headers.content_length:isset = true`)
	plain := f.plainAssetCreate(token, owner.Id, "")
	plain.Header.Set("Content-Length", strconv.FormatInt(plain.ContentLength, 10))
	requireUploadStatus(t, f.serve(plain), 200)
	keyed := f.request(token, "photo.png", f.png, map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}, nil)
	keyed.Header.Set("Content-Length", strconv.FormatInt(keyed.ContentLength, 10))
	requireUploadStatus(t, f.serve(keyed), 400)
	f.counts(1, 0, 0, 0, 0, 1)
}

type uploadZeros struct{}

func (uploadZeros) Read(buf []byte) (int, error) {
	clear(buf)
	return len(buf), nil
}

func (f *assetUploadFixture) largePhotoRequest(token, trailID, key string, size int64) *http.Request {
	f.t.Helper()
	var parts bytes.Buffer
	form := multipart.NewWriter(&parts)
	if err := form.WriteField("trail", trailID); err != nil {
		f.t.Fatal(err)
	}
	if err := form.WriteField("uploadKey", key); err != nil {
		f.t.Fatal(err)
	}
	if _, err := form.CreateFormFile("file", "large.png"); err != nil {
		f.t.Fatal(err)
	}
	headerLen := parts.Len()
	if err := form.Close(); err != nil {
		f.t.Fatal(err)
	}
	// PocketBase validates the PNG signature from the actual bytes. Supply
	// a streamed payload without allocating tens of MiB in the test client.
	body := io.MultiReader(bytes.NewReader(parts.Bytes()[:headerLen]), bytes.NewReader(f.png),
		io.LimitReader(uploadZeros{}, size-int64(len(f.png))), bytes.NewReader(parts.Bytes()[headerLen:]))
	req := httptest.NewRequest(http.MethodPost, "/assets/upload", body)
	req.Header.Set("Content-Type", form.FormDataContentType())
	req.Header.Set("Authorization", token)
	return req
}

func TestAssetUploadRegisteredBodyLimitFollowsFileConfiguration(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("large-upload-owner")
	trail := f.save("trails", map[string]any{"name": "Large uploads", "author": owner.Id})
	token := f.token(owner)
	send := func(key string, size int64) *httptest.ResponseRecorder {
		return f.serve(f.largePhotoRequest(token, trail.Id, key, size))
	}
	assertFileSize := func(asset map[string]any, want int64) {
		t.Helper()
		fsys, err := f.app.NewFilesystem()
		if err != nil {
			t.Fatal(err)
		}
		defer fsys.Close()
		attributes, err := fsys.Attributes(asset["collectionId"].(string) + "/" + asset["id"].(string) + "/" + asset["file"].(string))
		if err != nil || attributes.Size != want {
			t.Fatalf("upload did not persist %d bytes: attrs=%v err=%v", want, attributes, err)
		}
	}
	const large = 54 << 20
	assertFileSize(uploadedAsset(t, send(uploadTestKey, 40<<20)), 40<<20) // past PocketBase's global 32 MiB
	defaultFileLimit := send(uploadTestOtherKey, 51<<20)                  // fits framing limit but not FileField
	requireUploadStatus(t, defaultFileLimit, 400)
	if !strings.Contains(defaultFileLimit.Body.String(), "validation_file_size_limit") {
		t.Fatal("configured FileField limit was bypassed")
	}
	requireUploadStatus(t, send(uploadTestOtherKey, large), 413) // actual body, not Content-Length
	f.counts(1, 1, 0, 0, 1, 1)

	setLimit := func(limit int64) {
		t.Helper()
		collection, err := f.app.FindCollectionByNameOrId("assets")
		if err != nil {
			t.Fatal(err)
		}
		collection.Fields.GetByName("file").(*core.FileField).MaxSize = limit
		if err := f.app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}
	setLimit(64 << 20)
	assertFileSize(uploadedAsset(t, send(uploadTestOtherKey, large)), large)
	setLimit(2 << 30)
	overCeiling := f.largePhotoRequest(token, trail.Id, uploadTestOtherKey, large)
	overCeiling.ContentLength = (1 << 30) + 1
	requireUploadStatus(t, f.serve(overCeiling), 413)
	f.counts(2, 2, 0, 0, 2, 2)
}
