package main

import (
	"bytes"
	"context"
	"encoding/xml"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"path"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

type stagedS3Object struct {
	body                  []byte
	contentType, original string
}

// Only the local test server receives these requests. PocketBase uses its
// real S3 filesystem, request signing and UploadFile/Attributes/Delete path.
type stagedS3Fixture struct {
	mu                         sync.Mutex
	objects                    map[string]stagedS3Object
	puts, deletes, heads, gets []string
	denyListBucket             bool
	onPut                      func(*http.Request, string) int
	onDelete                   func(*http.Request, string)
}

func newAssetUploadS3Fixture(t *testing.T) (*assetUploadFixture, *stagedS3Fixture) {
	t.Helper()
	return configureAssetUploadS3(t, newAssetUploadFixture(t))
}

func configureAssetUploadS3(t *testing.T, f *assetUploadFixture) (*assetUploadFixture, *stagedS3Fixture) {
	t.Helper()
	s3 := &stagedS3Fixture{objects: map[string]stagedS3Object{}}
	server := httptest.NewServer(http.HandlerFunc(s3.serve))
	t.Cleanup(server.Close)
	f.app.Settings().S3 = core.S3Config{
		Enabled: true, Endpoint: server.URL, Bucket: "test-media",
		Region: "test-region", AccessKey: "fixture", Secret: "fixture", ForcePathStyle: true,
	}
	return f, s3
}

func (s *stagedS3Fixture) serve(w http.ResponseWriter, r *http.Request) {
	key, ok := strings.CutPrefix(r.URL.Path, "/test-media/")
	if !ok {
		http.NotFound(w, r)
		return
	}
	const etag = `"0123456789abcdef0123456789abcdef"`
	switch r.Method {
	case http.MethodPut:
		data, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, "bad upload", 400)
			return
		}
		s.mu.Lock()
		s.objects[key] = stagedS3Object{data, r.Header.Get("Content-Type"), r.Header.Get("X-Amz-Meta-Original-Filename")}
		s.puts = append(s.puts, key)
		onPut := s.onPut
		s.mu.Unlock()
		if onPut != nil {
			if status := onPut(r, key); status != 200 {
				http.Error(w, "forced storage failure", status)
				return
			}
		}
		w.Header().Set("ETag", etag)
		w.WriteHeader(200)
	case http.MethodDelete:
		s.mu.Lock()
		delete(s.objects, key)
		s.deletes = append(s.deletes, key)
		onDelete := s.onDelete
		s.mu.Unlock()
		if onDelete != nil {
			onDelete(r, key)
		}
		w.WriteHeader(204)
	case http.MethodHead, http.MethodGet:
		s.mu.Lock()
		defer s.mu.Unlock()
		if r.Method == http.MethodHead {
			s.heads = append(s.heads, key)
		}
		if r.URL.Query().Get("list-type") == "2" {
			if s.denyListBucket {
				w.WriteHeader(http.StatusForbidden)
				return
			}
			type entry struct {
				Key  string
				Size int
			}
			result := struct {
				XMLName  xml.Name `xml:"ListBucketResult"`
				Contents []entry
			}{}
			for key, object := range s.objects {
				if strings.HasPrefix(key, r.URL.Query().Get("prefix")) {
					result.Contents = append(result.Contents, entry{key, len(object.body)})
				}
			}
			_ = xml.NewEncoder(w).Encode(result)
			return
		}
		if r.Method == http.MethodGet {
			s.gets = append(s.gets, key)
		}
		object, exists := s.objects[key]
		if !exists {
			if s.denyListBucket && r.Method == http.MethodHead {
				w.WriteHeader(http.StatusForbidden)
				return
			}
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", object.contentType)
		w.Header().Set("Content-Length", strconv.Itoa(len(object.body)))
		w.Header().Set("X-Amz-Meta-Original-Filename", object.original)
		w.Header().Set("ETag", etag)
		w.WriteHeader(200)
		if r.Method == http.MethodGet {
			_, _ = w.Write(object.body)
		}
	default:
		http.Error(w, "unexpected fake S3 request", 405)
	}
}

func (s *stagedS3Fixture) check(t *testing.T, puts, deletes, live int) {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.puts) != puts || len(s.deletes) != deletes || len(s.objects) != live {
		t.Fatalf("unexpected S3 state: puts=%v deletes=%v live=%d; expected %d/%d/%d", s.puts, s.deletes, len(s.objects), puts, deletes, live)
	}
}

func (s *stagedS3Fixture) assertOnlyDeletes(t *testing.T, keys ...string) {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	if !slices.Equal(s.deletes, keys) {
		t.Fatalf("deleted keys %v instead of %v", s.deletes, keys)
	}
}

func (s *stagedS3Fixture) assertOnlyHeads(t *testing.T, keys ...string) {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	if !slices.Equal(s.heads, keys) {
		t.Fatalf("unexpected S3 HEAD requests: got %v, want %v", s.heads, keys)
	}
}

func (s *stagedS3Fixture) assertOnlyGets(t *testing.T, keys ...string) {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	if !slices.Equal(s.gets, keys) {
		t.Fatalf("unexpected S3 object GET requests: got %v, want %v", s.gets, keys)
	}
}

func (s *stagedS3Fixture) attemptedKeys() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.puts)
}

func makeUploadGate(t *testing.T) (<-chan struct{}, func()) {
	t.Helper()
	c := make(chan struct{})
	release := sync.OnceFunc(func() { close(c) })
	t.Cleanup(release)
	return c, release
}

func awaitAssetUpload[T any](t *testing.T, result <-chan T) T {
	t.Helper()
	select {
	case value := <-result:
		return value
	case <-time.After(8 * time.Second):
		t.Fatal("timed out waiting for the isolated upload fixture")
		var value T
		return value
	}
}

func peerUploadWriter(f *assetUploadFixture, name string) <-chan error {
	done := make(chan error, 1)
	go func() {
		done <- f.app.RunInTransaction(func(tx core.App) error {
			collection, err := tx.FindCollectionByNameOrId("tags")
			if err != nil {
				return err
			}
			tag := core.NewRecord(collection)
			tag.Set("name", name)
			return tx.SaveNoValidate(tag)
		})
	}()
	return done
}

func assertUploadWriterIsFree(t *testing.T, f *assetUploadFixture) {
	t.Helper()
	name := "unrelated upload fixture write " + core.GenerateDefaultRandomId()
	done := peerUploadWriter(f, name)
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
		if _, err := f.app.FindFirstRecordByData("tags", "name", name); err != nil {
			t.Fatalf("unrelated write not visible after writer success: %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Error("unrelated DB write could not commit while S3 was gated")
	}
}

func TestAssetUploadS3StagesWithoutHeadOnNewKey(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	s3.mu.Lock()
	s3.denyListBucket = true // missing-key HEAD gets 403 without ListBucket
	s3.mu.Unlock()
	owner := f.localActor("s3-restricted")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Restricted S3"})
	token := f.token(owner)

	const missing = "assetcollect001/unassigned/missing.png"
	control, err := http.Head(f.app.Settings().S3.Endpoint + "/test-media/" + missing)
	if err != nil {
		t.Fatal(err)
	}
	control.Body.Close()
	if control.StatusCode != http.StatusForbidden {
		t.Fatalf("missing-key HEAD status=%d, want 403", control.StatusCode)
	}
	native := uploadedAsset(t, f.serve(f.plainAssetCreate(token, owner.Id, "")))
	f.assertStoredPNG(native)
	s3.check(t, 1, 0, 1)
	s3.assertOnlyHeads(t, missing)
	t.Log("missing-key HEAD returned 403; native PocketBase PUT and GET succeeded")

	send := func() *httptest.ResponseRecorder {
		return f.serve(f.request(token, "restricted.png", f.png, map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}, nil))
	}
	created := send()
	t.Logf("keyed create returned %d", created.Code)
	s3.assertOnlyHeads(t, missing)
	asset := uploadedAsset(t, created)
	s3.check(t, 2, 0, 2)

	replay := uploadedAsset(t, send())
	if replay["id"] != asset["id"] || replay["file"] != asset["file"] {
		t.Fatal("S3 replay did not return the committed asset and file")
	}
	s3.assertOnlyHeads(t, missing)
	s3.check(t, 2, 0, 2)
	f.countRows(2, 1, 0, 0, 1)
	f.assertStoredPNG(asset)
}

func TestAssetUploadS3DoesNotHoldWriter(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	owner, stranger := f.localActor("s3-owner"), f.localActor("s3-stranger")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Private S3 trail"})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	requireUploadStatus(t, f.serve(f.request(f.token(stranger), "camera-original.png", f.png, fields, nil)), 404)
	s3.check(t, 0, 0, 0)

	gate, release := makeUploadGate(t)
	put := make(chan string, 2)
	s3.onPut = func(r *http.Request, key string) int {
		put <- key
		select {
		case <-gate:
			return 200
		case <-r.Context().Done():
			return 499
		}
	}
	reply := make(chan *httptest.ResponseRecorder, 1)
	req := f.request(token, "camera-original.png", f.png, fields, nil)
	go func() { reply <- f.serve(req) }()
	key := awaitAssetUpload(t, put)
	f.counts(0, 0, 0, 0, 0, 1) // staged object exists, but no published row/link/receipt
	fileReq := httptest.NewRequest(http.MethodGet, "/api/files/"+key, nil)
	fileReq.Header.Set("Authorization", token)
	requireUploadStatus(t, f.serve(fileReq), 404)
	assertUploadWriterIsFree(t, f)
	release()
	asset := uploadedAsset(t, awaitAssetUpload(t, reply))
	if key != asset["collectionId"].(string)+"/"+asset["id"].(string)+"/"+asset["file"].(string) || strings.Contains(key, uploadTestKey) {
		t.Fatalf("storage key %q was not the asset's own generated collection/id/file path", key)
	}
	f.assertStoredPNG(asset)
	s3.mu.Lock()
	stored := s3.objects[key]
	s3.mu.Unlock()
	if stored.contentType != "image/png" || stored.original != "camera-original.png" || !bytes.Equal(stored.body, f.png) {
		t.Fatalf("lost PocketBase upload metadata: %+v", stored)
	}
	f.counts(1, 1, 0, 0, 1, 1)
	replay := uploadedAsset(t, f.serve(f.request(token, "camera-original.png", f.png, fields, nil)))
	if replay["id"] != asset["id"] || replay["file"] != asset["file"] || replay["metadata"].(map[string]any)["content_hash"] == nil {
		t.Fatal("S3 replay changed the committed asset or lost its content hash")
	}
	s3.check(t, 1, 0, 1)
}

func TestAssetUploadS3ConcurrentStagesDeleteOnlyLoser(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	owner := f.localActor("s3-concurrent")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Race"})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	gate, release := makeUploadGate(t)
	put := make(chan string, 2)
	s3.onPut = func(r *http.Request, key string) int {
		put <- key
		select {
		case <-gate:
			return 200
		case <-r.Context().Done():
			return 499
		}
	}
	replies := make(chan *httptest.ResponseRecorder, 2)
	for range 2 {
		req := f.request(token, "same.png", f.png, fields, nil)
		go func() { replies <- f.serve(req) }()
	}
	first, second := awaitAssetUpload(t, put), awaitAssetUpload(t, put)
	if first == second {
		t.Fatal("contenders staged at the same storage path")
	}
	f.counts(0, 0, 0, 0, 0, 2)
	release()
	one := uploadedAsset(t, awaitAssetUpload(t, replies))
	two := uploadedAsset(t, awaitAssetUpload(t, replies))
	if one["id"] != two["id"] || one["file"] != two["file"] {
		t.Fatal("two successful staged requests did not agree on the winner")
	}
	winner := one["collectionId"].(string) + "/" + one["id"].(string) + "/" + one["file"].(string)
	if winner != first && winner != second {
		t.Fatalf("unexpected winning key %q", winner)
	}
	loser := first
	if winner == first {
		loser = second
	}
	s3.assertOnlyDeletes(t, loser)
	s3.check(t, 2, 1, 1)
	f.counts(1, 1, 0, 0, 1, 1)
	f.assertStoredPNG(one)
}

func TestAssetUploadS3RollbackAndAfterCommitError(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	owner := f.localActor("s3-rollback")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Rollback"})
	token := f.token(owner)
	send := func(key string) *http.Request {
		return f.request(token, "rollback.png", f.png, map[string]string{"uploadKey": key, "trail": trail.Id}, nil)
	}
	live := uploadedAsset(t, f.serve(send(uploadTestKey)))
	if _, err := f.app.DB().NewQuery(`CREATE TRIGGER reject_staged_link BEFORE INSERT ON trail_assets
		BEGIN SELECT RAISE(ABORT, 'forced staged link failure'); END`).Execute(); err != nil {
		t.Fatal(err)
	}
	deleting := make(chan string, 2)
	gate, release := makeUploadGate(t)
	s3.onDelete = func(r *http.Request, key string) {
		deleting <- key
		select {
		case <-gate:
		case <-r.Context().Done():
		}
	}
	reply := make(chan *httptest.ResponseRecorder, 1)
	req := send(uploadTestOtherKey)
	go func() { reply <- f.serve(req) }()
	rollbackKey := awaitAssetUpload(t, deleting)
	assertUploadWriterIsFree(t, f) // compensation is not holding the writer either
	release()
	requireUploadStatus(t, awaitAssetUpload(t, reply), 500)
	if path.Base(rollbackKey) == live["file"] {
		t.Fatal("rollback deleted a live file")
	}
	s3.mu.Lock()
	secondPut := s3.puts[1]
	s3.mu.Unlock()
	s3.assertOnlyDeletes(t, secondPut)
	s3.check(t, 2, 1, 1)
	f.counts(1, 1, 0, 0, 1, 1)
	f.assertStoredPNG(live)
	if _, err := f.app.DB().NewQuery("DROP TRIGGER reject_staged_link").Execute(); err != nil {
		t.Fatal(err)
	}
	if _, err := f.app.DB().NewQuery(`CREATE TRIGGER reject_staged_receipt BEFORE INSERT ON _asset_upload_receipts
		BEGIN SELECT RAISE(ABORT, 'forced staged receipt failure'); END`).Execute(); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, f.serve(send(uploadTestOtherKey)), 500)
	s3.check(t, 3, 2, 1)
	s3.mu.Lock()
	thirdPut := s3.puts[2]
	s3.mu.Unlock()
	s3.assertOnlyDeletes(t, secondPut, thirdPut)
	f.counts(1, 1, 0, 0, 1, 1)
	if _, err := f.app.DB().NewQuery("DROP TRIGGER reject_staged_receipt").Execute(); err != nil {
		t.Fatal(err)
	}

	f.app.OnRecordAfterCreateSuccess("assets").BindFunc(func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		return errors.New("forced post-commit hook error")
	})
	requireUploadStatus(t, f.serve(send(uploadTestOtherKey)), 500)
	f.counts(2, 2, 0, 0, 2, 2)
	s3.check(t, 4, 2, 2)
	replayed := uploadedAsset(t, f.serve(send(uploadTestOtherKey)))
	f.assertStoredPNG(replayed)
	s3.assertOnlyDeletes(t, secondPut, thirdPut)
	s3.check(t, 4, 2, 2)
}

func TestAssetUploadS3CleansUpOnCanceledOrFailedUpload(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	owner := f.localActor("s3-cancel")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Cancelled upload"})
	token := f.token(owner)
	put := make(chan string, 2)
	s3.onPut = func(r *http.Request, key string) int {
		put <- key
		if strings.HasPrefix(path.Base(key), "cancel_") {
			<-r.Context().Done()
			return 499
		}
		return 500 // the object was stored, but the provider failed its response
	}
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	req := f.request(token, "cancel.png", f.png, fields, nil)
	ctx, cancel := context.WithCancel(req.Context())
	defer cancel()
	reply := make(chan *httptest.ResponseRecorder, 1)
	go func() { reply <- f.serve(req.WithContext(ctx)) }()
	canceledKey := awaitAssetUpload(t, put)
	cancel()
	requireUploadStatus(t, awaitAssetUpload(t, reply), 500)
	s3.assertOnlyDeletes(t, canceledKey)
	requireUploadStatus(t, f.serve(f.request(token, "failed.png", f.png, fields, nil)), 500)
	failedKey := awaitAssetUpload(t, put)
	s3.assertOnlyDeletes(t, canceledKey, failedKey)
	s3.check(t, 2, 2, 0)
	f.counts(0, 0, 0, 0, 0, 0)
}

func TestAssetUploadS3RechecksAccessAndRuleAfterStaging(t *testing.T) {
	f, s3 := newAssetUploadS3Fixture(t)
	owner, editor := f.localActor("s3-reauth-owner"), f.localActor("s3-reauth-editor")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Recheck"})
	share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	token := f.token(editor)
	var cleaned []string
	for _, block := range []struct {
		status int
		change func()
	}{
		{404, func() {
			if err := f.app.Delete(share); err != nil {
				t.Fatal(err)
			}
		}},
		{400, func() { f.tightenUploadCreateRule("assets", `id = "new-rule-denies"`) }},
	} {
		if len(cleaned) != 0 {
			token = f.token(owner)
		}
		gate, release := makeUploadGate(t)
		put := make(chan string, 1)
		s3.onPut = func(r *http.Request, key string) int {
			put <- key
			select {
			case <-gate:
				return 200
			case <-r.Context().Done():
				return 499
			}
		}
		req := f.request(token, "reauth.png", f.png, fields, nil)
		reply := make(chan *httptest.ResponseRecorder, 1)
		go func() { reply <- f.serve(req) }()
		cleaned = append(cleaned, awaitAssetUpload(t, put))
		block.change()
		release()
		requireUploadStatus(t, awaitAssetUpload(t, reply), block.status)
		f.counts(0, 0, 0, 0, 0, 0)
	}
	s3.assertOnlyDeletes(t, cleaned...)
	s3.check(t, 2, 2, 0)
}

func TestAssetUploadExactReuseS3ConcurrentDifferentKeys(t *testing.T) {
	f, s3 := configureAssetUploadS3(t, newExactReuseFixture(t))
	owner := f.localActor("reuse-s3-concurrent")
	root := f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
	token := f.token(owner)
	var uploads sync.WaitGroup
	t.Cleanup(uploads.Wait)
	putGate, releasePut := makeUploadGate(t)
	deleteGate, releaseDelete := makeUploadGate(t)
	put, deleting := make(chan string, 2), make(chan string, 2)
	s3.mu.Lock()
	s3.onPut = func(r *http.Request, key string) int {
		put <- key
		select {
		case <-putGate:
			return http.StatusOK
		case <-r.Context().Done():
			return 499
		}
	}
	s3.onDelete = func(r *http.Request, key string) {
		deleting <- key
		select {
		case <-deleteGate:
		case <-r.Context().Done():
		}
	}
	s3.mu.Unlock()
	replies := make(chan *httptest.ResponseRecorder, 2)
	for _, req := range []*http.Request{
		f.request(token, reuseTestName, f.png, map[string]string{
			"trail": root.Id, "uploadKey": uploadTestKey, "reuseExactPhoto": "true",
		}, nil),
		f.request(token, "different_name.png", f.png, map[string]string{
			"waypoint": point.Id, "uploadKey": uploadTestOtherKey, "reuseExactPhoto": "true",
		}, nil),
	} {
		uploads.Go(func() { replies <- f.serve(req) })
	}
	first, second := awaitGatedS3Put(t, put, replies), awaitGatedS3Put(t, put, replies)
	if first == second || path.Dir(first) == path.Dir(second) {
		t.Fatalf("two different keys did not stage separate objects: %q and %q", first, second)
	}
	s3.check(t, 2, 0, 2)
	f.countRows(0, 0, 0, 0, 0)
	assertUploadWriterIsFree(t, f)
	releasePut()

	deleted := awaitAssetUpload(t, deleting)
	f.countRows(1, 1, 1, 0, 2)
	assertUploadWriterIsFree(t, f)
	releaseDelete()
	one := uploadedAsset(t, awaitAssetUpload(t, replies))
	two := uploadedAsset(t, awaitAssetUpload(t, replies))
	if !reflect.DeepEqual(one, two) {
		t.Fatalf("the staged uploads did not retain the same asset and filename: %v / %v", one, two)
	}
	winner := strings.TrimPrefix(reuseFilePath(one), "/api/files/")
	var loser string
	switch winner {
	case first:
		loser = second
	case second:
		loser = first
	default:
		t.Fatalf("returned original %q was not one of the attempted keys %q or %q", winner, first, second)
	}
	if deleted != loser {
		t.Fatalf("cleanup tried to delete %q, want the unused attempted key %q", deleted, loser)
	}
	s3.assertOnlyDeletes(t, loser)
	s3.check(t, 2, 1, 1)
	s3.assertOnlyHeads(t)
	s3.assertOnlyGets(t)
	id := one["id"].(string)
	a := f.reuseLink("trail_assets", "trail", root.Id, id)
	b := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
	f.assertReuseReceipt(owner.Id, uploadTestKey, one, a.Id)
	f.assertReuseReceipt(owner.Id, uploadTestOtherKey, one, b.Id)
	f.assertStoredPNG(one)
	s3.assertOnlyGets(t, winner)
}

func awaitGatedS3Put(t *testing.T, puts <-chan string, replies <-chan *httptest.ResponseRecorder) string {
	t.Helper()
	select {
	case key := <-puts:
		return key
	case reply := <-replies:
		t.Fatalf("opted-in request replied before reaching the gated PUT: status=%d body=%s", reply.Code, reply.Body.String())
	case <-time.After(8 * time.Second):
		t.Fatal("timed out waiting for the opted-in request to stage its S3 object")
	}
	return ""
}

func TestAssetUploadExactReuseS3NewlyPublicNoCandidateReads(t *testing.T) {
	f, s3 := configureAssetUploadS3(t, newExactReuseFixture(t))
	owner := f.localActor("reuse-s3-first-publication")
	a, b := f.reuseTrail(owner, false), f.reuseTrail(owner, true)
	token := f.token(owner)
	original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestKey, "trail": a.Id, "metadata": `{"caption":"Ridge"}`,
	}))
	id := original["id"].(string)
	aLink := f.reuseLink("trail_assets", "trail", a.Id, id)
	aLinkPath := reuseRecordPath("trail_assets", aLink.Id)
	f.reuseGET(aLinkPath, "", http.StatusNotFound)
	f.reuseGET(reuseRecordPath("assets", id), "", http.StatusNotFound)
	f.reuseGET(reuseRecordPath("trails", b.Id), "", http.StatusOK)
	got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestOtherKey, "trail": b.Id, "metadata": `{"caption":"Ridge"}`, "reuseExactPhoto": "true",
	}))
	if !reflect.DeepEqual(got, original) {
		t.Fatalf("S3 first publication did not retain the private original: got %v want %v", got, original)
	}
	s3.check(t, 2, 1, 1)
	keys := s3.attemptedKeys()
	liveKey := strings.TrimPrefix(reuseFilePath(original), "/api/files/")
	if keys[0] != liveKey || path.Dir(keys[1]) == path.Dir(liveKey) {
		t.Fatalf("wrong original key or non-independent staging key: %q, live %q", keys, liveKey)
	}
	s3.assertOnlyDeletes(t, keys[1])
	s3.assertOnlyHeads(t)
	s3.assertOnlyGets(t)
	f.countRows(1, 2, 0, 0, 2)
	bLink := f.reuseLink("trail_assets", "trail", b.Id, id)
	f.reuseGET(reuseRecordPath("trail_assets", bLink.Id), "", http.StatusOK)
	f.reuseGET(aLinkPath, "", http.StatusNotFound)
	f.assertReuseReceipt(owner.Id, uploadTestKey, original, aLink.Id)
	f.assertReuseReceipt(owner.Id, uploadTestOtherKey, original, bLink.Id)
	f.assertStoredPNG(original)
	s3.assertOnlyGets(t, liveKey)
}

func TestAssetUploadExactReuseS3FailedStageAndReceipt(t *testing.T) {
	f, s3 := configureAssetUploadS3(t, newExactReuseFixture(t))
	owner := f.localActor("reuse-s3-failure")
	root := f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
	token := f.token(owner)
	const retryName = "staged.png"
	var uploads sync.WaitGroup
	t.Cleanup(uploads.Wait)
	putGate, releasePut := makeUploadGate(t)
	put := make(chan string, 1)
	var failedOnce atomic.Bool
	s3.mu.Lock()
	s3.onPut = func(r *http.Request, key string) int {
		if r.Header.Get("X-Amz-Meta-Original-Filename") != retryName || failedOnce.Swap(true) {
			return http.StatusOK
		}
		put <- key
		select {
		case <-putGate:
			return http.StatusInternalServerError // object already stored
		case <-r.Context().Done():
			return 499
		}
	}
	s3.mu.Unlock()
	original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestKey, "trail": root.Id,
	}))
	id := original["id"].(string)
	a := f.reuseLink("trail_assets", "trail", root.Id, id)
	fields := map[string]string{"uploadKey": uploadTestOtherKey, "waypoint": point.Id, "reuseExactPhoto": "true"}
	req := f.request(token, retryName, f.png, fields, nil)
	replies := make(chan *httptest.ResponseRecorder, 1)
	uploads.Go(func() { replies <- f.serve(req) })
	failedPut := awaitGatedS3Put(t, put, replies)
	s3.check(t, 2, 0, 2) // the failed PUT really created an object before returning the error
	f.countRows(1, 1, 0, 0, 1)
	releasePut()
	requireUploadStatus(t, awaitAssetUpload(t, replies), http.StatusInternalServerError)
	liveKey := strings.TrimPrefix(reuseFilePath(original), "/api/files/")
	if path.Dir(failedPut) == path.Dir(liveKey) {
		t.Fatalf("failed PUT touched the existing asset's directory: %q", failedPut)
	}
	s3.assertOnlyDeletes(t, failedPut)
	s3.check(t, 2, 1, 1)
	f.countRows(1, 1, 0, 0, 1)

	// Reject only a receipt that really selected the original and has already
	// inserted its actual new waypoint link; a fall back to allocation would
	// succeed and fail this assertion instead of faking the rollback.
	if _, err := f.app.DB().NewQuery(`CREATE TRIGGER fail_s3_reuse_receipt
		BEFORE INSERT ON _asset_upload_receipts
		WHEN EXISTS (
			SELECT 1 FROM waypoint_assets AS w JOIN trail_assets AS a ON a.asset = w.asset
			WHERE w.asset = NEW.asset_id AND w.id = json_extract(NEW.link_ids, '$[0]')
		)
		BEGIN SELECT RAISE(ABORT, 'forced late S3 reuse receipt failure'); END`).Execute(); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, f.reusePost(token, retryName, fields), http.StatusInternalServerError)
	s3.check(t, 3, 2, 1)
	keys := s3.attemptedKeys()
	if keys[0] != liveKey || keys[1] != failedPut || path.Dir(keys[2]) == path.Dir(liveKey) || path.Dir(keys[2]) == path.Dir(failedPut) {
		t.Fatalf("S3 attempts were not on distinct original/failed-PUT/rollback paths: %q", keys)
	}
	s3.assertOnlyDeletes(t, failedPut, keys[2])
	s3.assertOnlyHeads(t)
	s3.assertOnlyGets(t)
	f.countRows(1, 1, 0, 0, 1)
	f.assertReuseReceipt(owner.Id, uploadTestKey, original, a.Id)
	if after := f.reuseRead(reuseRecordPath("assets", id), token); !reflect.DeepEqual(after, original) {
		t.Fatalf("failed PUT or receipt changed the original asset: %v", after)
	}
	f.assertStoredPNG(original)
	s3.assertOnlyGets(t, liveKey)

	if _, err := f.app.DB().NewQuery("DROP TRIGGER fail_s3_reuse_receipt").Execute(); err != nil {
		t.Fatal(err)
	}
	if retry := uploadedAsset(t, f.reusePost(token, retryName, fields)); !reflect.DeepEqual(retry, original) {
		t.Fatalf("retry did not reuse the untouched original: %v", retry)
	}
	s3.check(t, 4, 3, 1)
	retriedPut := s3.attemptedKeys()[3]
	if slices.Contains(keys, retriedPut) {
		t.Fatalf("retry did not stage a new object: %q", retriedPut)
	}
	s3.assertOnlyDeletes(t, failedPut, keys[2], retriedPut)
	s3.assertOnlyHeads(t)
	s3.assertOnlyGets(t, liveKey)
	b := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
	f.assertReuseReceipt(owner.Id, uploadTestOtherKey, original, b.Id)
	f.countRows(1, 1, 1, 0, 2)
}

func TestAssetUploadExactReuseS3ReauthorizesAfterStaging(t *testing.T) {
	for _, tc := range []struct {
		name       string
		wantStatus int
	}{
		{"revoked-edit-grant", http.StatusNotFound},
		{"denied-asset-create", http.StatusBadRequest},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f, s3 := configureAssetUploadS3(t, newExactReuseFixture(t))
			owner, editor := f.localActor("reuse-reauth-owner"), f.localActor("reuse-reauth-editor")
			root := f.reuseTrail(owner, false)
			point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
			grant := map[string]any{"trail": root.Id, "actor": editor.Id, "permission": "edit"}
			share := f.save("trail_share", grant)
			token := f.token(editor)
			original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "trail": root.Id,
			}))
			var uploads sync.WaitGroup
			t.Cleanup(uploads.Wait)
			gate, release := makeUploadGate(t)
			put := make(chan string, 1)
			s3.mu.Lock()
			s3.onPut = func(r *http.Request, key string) int {
				put <- key
				select {
				case <-gate:
					return http.StatusOK
				case <-r.Context().Done():
					return 499
				}
			}
			s3.mu.Unlock()
			fields := map[string]string{"uploadKey": uploadTestOtherKey, "waypoint": point.Id, "reuseExactPhoto": "true"}
			req := f.request(token, reuseTestName, f.png, fields, nil)
			replies := make(chan *httptest.ResponseRecorder, 1)
			uploads.Go(func() { replies <- f.serve(req) })
			staged := awaitGatedS3Put(t, put, replies)
			var rule string
			switch tc.name {
			case "revoked-edit-grant":
				if err := f.app.Delete(share); err != nil {
					t.Fatal(err)
				}
			case "denied-asset-create":
				f.reuseChangeRule("assets", func(c *core.Collection) {
					rule = *c.CreateRule
					deny := "(" + rule + `) && @request.auth.id = ""`
					c.CreateRule = &deny
				})
			}
			release()
			requireUploadStatus(t, awaitAssetUpload(t, replies), tc.wantStatus)
			s3.check(t, 2, 1, 1)
			s3.assertOnlyDeletes(t, staged)
			f.countRows(1, 1, 0, 0, 1)
			if rule == "" {
				f.save("trail_share", grant)
			} else {
				f.reuseChangeRule("assets", func(c *core.Collection) { c.CreateRule = &rule })
			}
			retried := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
			if !reflect.DeepEqual(retried, original) {
				t.Fatalf("test did not establish an eligible original once access was restored: %v", retried)
			}
			b := f.reuseLink("waypoint_assets", "waypoint", point.Id, original["id"].(string))
			f.assertReuseReceipt(editor.Id, uploadTestOtherKey, original, b.Id)
			s3.check(t, 3, 2, 1)
			s3.assertOnlyDeletes(t, staged, awaitAssetUpload(t, put))
			s3.assertOnlyHeads(t)
			s3.assertOnlyGets(t)
			f.countRows(1, 1, 1, 0, 2)
			f.assertStoredPNG(original)
		})
	}
}
