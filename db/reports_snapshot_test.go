package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"reflect"
	"slices"
	"sort"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

// reportSnapshot reports an object as a and returns the stored snapshot, both
// decoded and as the raw JSON text.
func (w *reportWorld) reportSnapshot(kind string, item *core.Record, category string) (map[string]any, string) {
	w.t.Helper()
	status, body := w.send(w.api.token(w.a), "", kind, item.Id, category)
	if status != http.StatusOK {
		w.t.Fatalf("report of %s = %d: %s", kind, status, body)
	}
	row := reportLastRow(w.t, w)
	raw := row.GetString("snapshot")
	var snapshot map[string]any
	if err := json.Unmarshal([]byte(raw), &snapshot); err != nil {
		w.t.Fatal(err)
	}
	return snapshot, raw
}

func reportNotIn(t *testing.T, raw string, values ...string) {
	t.Helper()
	for _, value := range values {
		if value == "" {
			t.Fatal("empty value to look for")
		}
		if strings.Contains(raw, value) {
			t.Errorf("the snapshot contains %q: %s", value, raw)
		}
	}
}

func reportStrings(t *testing.T, value any) []string {
	t.Helper()
	items, ok := value.([]any)
	if !ok {
		t.Fatalf("%v is not an array", value)
	}
	out := make([]string, len(items))
	for i, item := range items {
		out[i], _ = item.(string)
	}
	return out
}

func TestReportSnapshotTrail(t *testing.T) {
	w := newReportWorld(t)
	category := w.f.save("categories", map[string]any{"name": "Hiking"})
	tags := []*core.Record{
		w.f.save("tags", map[string]any{"name": "zebra"}),
		w.f.save("tags", map[string]any{"name": "alpine"}),
		w.f.save("tags", map[string]any{"name": "mid"}),
	}
	description := "<p>Grüße \"vom\" Gipfel 🌲\nzweite Zeile & <b>mehr</b></p>"
	trail := w.f.save("trails", map[string]any{
		"name": "Ridge walk", "description": description, "location": "Zugspitze, Bavaria", "public": true,
		"author": w.b.Id, "lat": 47.42, "lon": 10.98, "distance": 12345.5, "elevation_gain": 800.0, "elevation_loss": 790.0,
		"duration": 7200.0, "date": "2026-05-01 00:00:00.000Z", "difficulty": "moderate", "category": category.Id,
		"tags": []string{tags[0].Id, tags[1].Id, tags[2].Id}, "photos": []string{"first_abc.jpg", "second_def.jpg"},
		"polyline": "POLYLINEMARKER-1234567890",
	})
	for i, distance := range []float64{3000, 2000, 1000} {
		w.f.save("waypoints", map[string]any{"trail": trail.Id, "author": w.b.Id, "name": "wp" + string(rune('A'+i)),
			"description": "about " + string(rune('A'+i)), "lat": 47.0 + float64(i), "lon": 10.0 + float64(i), "distance_from_start": distance})
	}
	for range 2 {
		w.f.save("waypoints", map[string]any{"trail": trail.Id, "author": w.b.Id, "name": "tie", "distance_from_start": 4000})
	}

	snapshot, raw := w.reportSnapshot("trail", trail, "spam")

	want := map[string]any{
		"version": float64(1), "kind": "trail", "id": trail.Id, "iri": trail.GetString("iri"), "public": true,
		"name": "Ridge walk", "description": description, "location": "Zugspitze, Bavaria",
		"lat": 47.42, "lon": 10.98, "distance": 12345.5, "elevation_gain": 800.0, "elevation_loss": 790.0, "duration": 7200.0,
		"difficulty": "moderate", "category": "Hiking", "waypoint_count": float64(5), "truncated": []any{},
	}
	for key, value := range want {
		if !reflect.DeepEqual(snapshot[key], value) {
			t.Errorf("%s = %#v, want %#v", key, snapshot[key], value)
		}
	}
	if date, _ := snapshot["date"].(string); !strings.HasPrefix(date, "2026-05-01") {
		t.Errorf("date = %v", snapshot["date"])
	}
	if got := reportStrings(t, snapshot["tags"]); !reflect.DeepEqual(got, []string{"zebra", "alpine", "mid"}) {
		t.Errorf("tags = %v, want the stored order", got)
	}
	files, _ := snapshot["files"].(map[string]any)
	if got := reportStrings(t, files["photos"]); !reflect.DeepEqual(got, []string{"first_abc.jpg", "second_def.jpg"}) {
		t.Errorf("photos = %v", got)
	}
	if gpx, present := files["gpx"]; !present || gpx != nil {
		t.Errorf("gpx = %#v, want null", gpx)
	}
	var names []string
	for _, entry := range snapshot["waypoints"].([]any) {
		waypoint := entry.(map[string]any)
		names = append(names, waypoint["name"].(string))
		if len(waypoint) != 4 {
			t.Errorf("waypoint keys = %v, want name, description, lat, lon", waypoint)
		}
	}
	if len(names) != 5 || strings.Join(names[:3], ",") != "wpC,wpB,wpA" || names[3] != "tie" || names[4] != "tie" {
		t.Errorf("waypoints = %v, want ordered by distance from the start", names)
	}
	reportNotIn(t, raw, "POLYLINEMARKER", "polyline", w.b.GetString("user"), "private_key")

	t.Run("equal for unchanged content", func(t *testing.T) {
		second, _ := w.reportSnapshot("trail", trail, "other")
		for _, m := range []map[string]any{snapshot, second} {
			delete(m, "taken_at")
		}
		if !reflect.DeepEqual(snapshot, second) {
			t.Errorf("snapshots differ:\n%v\n%v", snapshot, second)
		}
	})

	t.Run("without category or tags", func(t *testing.T) {
		remote := w.f.save("trails", map[string]any{"name": "Far", "author": w.b.Id, "public": true,
			"federated_category_name": "Remote category"})
		got, _ := w.reportSnapshot("trail", remote, "spam")
		if got["category"] != "Remote category" {
			t.Errorf("category = %v", got["category"])
		}
	})

	t.Run("waypoints with a tie keep the id order", func(t *testing.T) {
		tie := w.f.save("trails", map[string]any{"name": "Tie", "author": w.b.Id, "public": true})
		byID := map[string]float64{}
		ids := []string{}
		for i := range 4 {
			id := w.f.save("waypoints", map[string]any{"trail": tie.Id, "author": w.b.Id, "name": "same", "lat": float64(i),
				"distance_from_start": 10}).Id
			byID[id] = float64(i)
			ids = append(ids, id)
		}
		sort.Strings(ids)
		got, _ := w.reportSnapshot("trail", tie, "spam")
		for i, entry := range got["waypoints"].([]any) {
			if lat := entry.(map[string]any)["lat"]; lat != byID[ids[i]] {
				t.Errorf("waypoint %d has lat %v, want %v", i, lat, byID[ids[i]])
			}
		}
	})
}

func TestReportSnapshotList(t *testing.T) {
	w := newReportWorld(t)
	first := w.f.save("trails", map[string]any{"name": "First visible", "author": w.b.Id, "public": true})
	hidden := w.f.save("trails", map[string]any{"name": "SECRETNAME of a private trail", "author": w.c.Id})
	second := w.f.save("trails", map[string]any{"name": "Second visible", "author": w.c.Id, "public": true})
	list := w.f.save("lists", map[string]any{"name": "Favourites", "description": "<p>My picks</p>", "author": w.b.Id, "public": true,
		"avatar": "avatar_xyz.png", "trails": []string{first.Id, hidden.Id, second.Id}})

	snapshot, raw := w.reportSnapshot("list", list, "spam")
	if snapshot["name"] != "Favourites" || snapshot["description"] != "<p>My picks</p>" || snapshot["public"] != true ||
		snapshot["kind"] != "list" || snapshot["trail_count"] != float64(3) {
		t.Errorf("snapshot = %v", snapshot)
	}
	files, _ := snapshot["files"].(map[string]any)
	if files["avatar"] != "avatar_xyz.png" {
		t.Errorf("files = %v", files)
	}
	trails, _ := snapshot["trails"].([]any)
	if len(trails) != 2 {
		t.Fatalf("trails = %v, want the two the reporter can view", trails)
	}
	for i, trail := range []*core.Record{first, second} {
		entry := trails[i].(map[string]any)
		if len(entry) != 2 || entry["name"] != trail.GetString("name") || entry["iri"] != trail.GetString("iri") {
			t.Errorf("trails[%d] = %v", i, entry)
		}
	}
	reportNotIn(t, raw, "SECRETNAME", hidden.Id)

	t.Run("only the required fields", func(t *testing.T) {
		bare := w.f.save("lists", map[string]any{"name": "Bare", "author": w.b.Id, "public": true})
		got, _ := w.reportSnapshot("list", bare, "spam")
		if got["description"] != "" || got["trail_count"] != float64(0) || !reflect.DeepEqual(got["trails"], []any{}) ||
			!reflect.DeepEqual(got["files"], map[string]any{"avatar": ""}) {
			t.Errorf("snapshot = %v", got)
		}
	})
}

func TestReportSnapshotSummitLog(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Parent trail", "author": w.c.Id, "public": true})
	w.f.save("comments", map[string]any{"trail": trail.Id, "author": w.c.Id, "text": "UNRELATED COMMENT"})
	log := w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": w.b.Id, "text": "<p>Great day</p>",
		"date": "2026-06-02 00:00:00.000Z", "distance": 5000.0, "elevation_gain": 300.0, "elevation_loss": 280.0, "duration": 5400.0,
		"photos": []string{"log_one.jpg"}})

	snapshot, raw := w.reportSnapshot("summit_log", log, "spam")
	for key, value := range map[string]any{"kind": "summit_log", "id": log.Id, "text": "<p>Great day</p>", "public": true,
		"distance": 5000.0, "elevation_gain": 300.0, "elevation_loss": 280.0, "duration": 5400.0} {
		if !reflect.DeepEqual(snapshot[key], value) {
			t.Errorf("%s = %#v, want %#v", key, snapshot[key], value)
		}
	}
	if date, _ := snapshot["date"].(string); !strings.HasPrefix(date, "2026-06-02") {
		t.Errorf("date = %v", snapshot["date"])
	}
	wantParent := map[string]any{"kind": "trail", "id": trail.Id, "iri": trail.GetString("iri"), "name": "Parent trail"}
	if !reflect.DeepEqual(snapshot["parent"], wantParent) {
		t.Errorf("parent = %v, want %v", snapshot["parent"], wantParent)
	}
	files, _ := snapshot["files"].(map[string]any)
	if got := reportStrings(t, files["photos"]); !reflect.DeepEqual(got, []string{"log_one.jpg"}) || files["gpx"] != nil {
		t.Errorf("files = %v", files)
	}
	reportNotIn(t, raw, "UNRELATED COMMENT")
}

func TestReportSnapshotComment(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Parent trail", "author": w.c.Id, "public": true})
	w.f.save("comments", map[string]any{"trail": trail.Id, "author": w.c.Id, "text": "NEIGHBOUR COMMENT"})
	comment := w.f.save("comments", map[string]any{"trail": trail.Id, "author": w.b.Id, "text": "<p>Nice & quiet</p>"})
	w.f.save("comments", map[string]any{"trail": trail.Id, "author": w.a.Id, "text": "ANOTHER NEIGHBOUR"})

	snapshot, raw := w.reportSnapshot("comment", comment, "spam")
	if snapshot["kind"] != "comment" || snapshot["id"] != comment.Id || snapshot["text"] != "<p>Nice & quiet</p>" || snapshot["public"] != true {
		t.Errorf("snapshot = %v", snapshot)
	}
	for _, key := range []string{"created", "updated"} {
		if got, _ := snapshot[key].(string); got == "" {
			t.Errorf("%s is empty", key)
		}
	}
	wantParent := map[string]any{"kind": "trail", "id": trail.Id, "iri": trail.GetString("iri"), "name": "Parent trail"}
	if !reflect.DeepEqual(snapshot["parent"], wantParent) {
		t.Errorf("parent = %v, want %v", snapshot["parent"], wantParent)
	}
	reportNotIn(t, raw, "NEIGHBOUR")
}

func TestReportSnapshotActor(t *testing.T) {
	w := newReportWorld(t)

	user, err := w.f.app.FindRecordById("users", w.b.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	user.Set("avatar", "face_abc.png")
	user.Set("email", "marker.person@mail.test")
	if err := w.f.app.SaveNoValidate(user); err != nil {
		t.Fatal(err)
	}
	settings, err := w.f.app.FindFirstRecordByData("settings", "user", user.Id)
	if err != nil {
		t.Fatal(err)
	}
	settings.Set("bio", "I walk <b>a lot</b>")
	if err := w.f.app.SaveNoValidate(settings); err != nil {
		t.Fatal(err)
	}

	snapshot, raw := w.reportSnapshot("actor", w.b, "spam")
	if snapshot["kind"] != "actor" || snapshot["id"] != w.b.Id || snapshot["public"] != true ||
		snapshot["summary"] != "I walk <b>a lot</b>" || snapshot["preferred_username"] != "b" || snapshot["actor_type"] != w.b.GetString("actor_type") {
		t.Errorf("snapshot = %v", snapshot)
	}
	if files, _ := snapshot["files"].(map[string]any); files["avatar"] != "face_abc.png" {
		t.Errorf("files = %v", files)
	}
	author, _ := snapshot["author"].(map[string]any)
	if author["id"] != w.b.Id || author["handle"] != "@b@example.com" || author["is_local"] != true {
		t.Errorf("author = %v", author)
	}
	reportNotIn(t, raw, user.GetString("email"), user.Id, w.b.GetString("public_key"), w.b.GetString("private_key"),
		w.b.GetString("inbox"), w.b.GetString("outbox"))

	t.Run("remote", func(t *testing.T) {
		remote := w.remoteActor("rem")
		got, raw := w.reportSnapshot("actor", remote, "other")
		if got["summary"] != "remote bio" || got["domain"] != "remote.example" || got["preferred_username"] != "rem" {
			t.Errorf("snapshot = %v", got)
		}
		if files, _ := got["files"].(map[string]any); files["avatar"] != "https://remote.example/avatar.png" {
			t.Errorf("files = %v", files)
		}
		if author, _ := got["author"].(map[string]any); author["handle"] != "@rem@remote.example" || author["is_local"] != false {
			t.Errorf("author = %v", author)
		}
		reportNotIn(t, raw, remote.GetString("inbox"), remote.GetString("public_key"))
	})
}

func TestReportSnapshotOnlyRequiredFields(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Bare", "author": w.b.Id, "public": true})
	snapshot, _ := w.reportSnapshot("trail", trail, "spam")
	for key, want := range map[string]any{"description": "", "location": "", "category": "", "difficulty": "",
		"tags": []any{}, "waypoints": []any{}, "waypoint_count": float64(0), "truncated": []any{},
		"files": map[string]any{"photos": []any{}, "gpx": nil}} {
		if !reflect.DeepEqual(snapshot[key], want) {
			t.Errorf("%s = %#v, want %#v", key, snapshot[key], want)
		}
	}
}

func reportGPXFile(t *testing.T, name string, data []byte) *filesystem.File {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(data, name)
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func reportSum(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func reportGPXOf(t *testing.T, snapshot map[string]any) any {
	t.Helper()
	files, _ := snapshot["files"].(map[string]any)
	return files["gpx"]
}

func TestReportSnapshotGPX(t *testing.T) {
	w := newReportWorld(t)
	data := []byte("<gpx><trk><name>hash me</name></trk></gpx>")
	trail := w.f.save("trails", map[string]any{"name": "With a file", "author": w.b.Id, "public": true,
		"gpx": reportGPXFile(t, "track.gpx", data)})
	log := w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": w.b.Id, "text": "with a file",
		"gpx": reportGPXFile(t, "walked.gpx", data)})
	if trail.GetString("gpx") == "" || log.GetString("gpx") == "" {
		t.Fatal("the file was not stored")
	}

	for kind, item := range map[string]*core.Record{"trail": trail, "summit_log": log} {
		snapshot, _ := w.reportSnapshot(kind, item, "spam")
		want := map[string]any{"name": item.GetString("gpx"), "size": float64(len(data)), "sha256": reportSum(data)}
		if got := reportGPXOf(t, snapshot); !reflect.DeepEqual(got, want) {
			t.Errorf("%s: gpx = %v, want %v", kind, got, want)
		}
	}

	t.Run("a file that is gone", func(t *testing.T) {
		gone := w.f.save("trails", map[string]any{"name": "Lost", "author": w.b.Id, "public": true,
			"gpx": reportGPXFile(t, "lost.gpx", data)})
		fsys, err := w.f.app.NewFilesystem()
		if err != nil {
			t.Fatal(err)
		}
		defer fsys.Close()
		if err := fsys.Delete(gone.BaseFilesPath() + "/" + gone.GetString("gpx")); err != nil {
			t.Fatal(err)
		}
		snapshot, _ := w.reportSnapshot("trail", gone, "spam")
		want := map[string]any{"name": gone.GetString("gpx"), "missing": true}
		if got := reportGPXOf(t, snapshot); !reflect.DeepEqual(got, want) {
			t.Errorf("gpx = %v, want %v", got, want)
		}
		if snapshot["name"] != "Lost" {
			t.Errorf("snapshot = %v", snapshot)
		}
	})
}

func TestReportSnapshotSurvives(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	first := []byte("<gpx>first version</gpx>")
	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "description": "<p>Original text</p>", "author": w.b.Id,
		"public": true, "gpx": reportGPXFile(t, "one.gpx", first)})
	w.f.save("waypoints", map[string]any{"trail": trail.Id, "author": w.b.Id, "name": "Spring", "distance_from_start": 500})
	comment := w.f.save("comments", map[string]any{"trail": trail.Id, "author": w.b.Id, "text": "Original comment"})
	log := w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": w.b.Id, "text": "Original log"})
	originalGPX := trail.GetString("gpx")

	for kind, item := range map[string]*core.Record{"trail": trail, "comment": comment, "summit_log": log} {
		if status, body := w.send(token, "", kind, item.Id, "spam"); status != http.StatusOK {
			t.Fatalf("%s = %d: %s", kind, status, body)
		}
	}
	type stored struct{ ID, IRI, Snapshot string }
	read := func() map[string]stored {
		t.Helper()
		out := map[string]stored{}
		for _, row := range w.reportRows() {
			out[row.GetString("target_kind")] = stored{row.GetString("target_id"), row.GetString("target_iri"), row.GetString("snapshot")}
		}
		if len(out) != 3 {
			t.Fatalf("%d reports, want 3", len(out))
		}
		return out
	}
	before := read()
	if !strings.Contains(before["trail"].Snapshot, "Original text") || !strings.Contains(before["trail"].Snapshot, reportSum(first)) ||
		!strings.Contains(before["comment"].Snapshot, "Original comment") || !strings.Contains(before["summit_log"].Snapshot, "Original log") {
		t.Fatalf("the snapshots lack the original content: %v", before)
	}
	if !strings.Contains(before["trail"].Snapshot, originalGPX) {
		t.Fatalf("the snapshot lacks the file name %s", originalGPX)
	}

	steps := []struct {
		name string
		do   func() error
	}{
		{"description changed", func() error {
			trail.Set("description", "<p>Edited text</p>")
			return w.f.app.Save(trail)
		}},
		{"gpx replaced", func() error {
			trail.Set("gpx", reportGPXFile(t, "two.gpx", []byte("<gpx>second version</gpx>")))
			return w.f.app.Save(trail)
		}},
		{"comment edited", func() error {
			comment.Set("text", "Edited comment")
			return w.f.app.Save(comment)
		}},
		{"summit log deleted", func() error { return w.f.app.Delete(log) }},
		{"trail deleted", func() error { return w.f.app.Delete(trail) }},
	}
	for _, step := range steps {
		if err := step.do(); err != nil {
			t.Fatalf("%s: %v", step.name, err)
		}
		if got := read(); !reflect.DeepEqual(got, before) {
			t.Errorf("after %q the reports changed:\n%v\n%v", step.name, before, got)
		}
	}
	if _, err := w.f.app.FindRecordById("trails", trail.Id); err == nil {
		t.Error("the trail still exists")
	}

	t.Run("parallel edit", func(t *testing.T) {
		const trails = 10
		type version struct{ name, description, gpx, sum string }
		versionOne := func(i int) []byte { return []byte(fmt.Sprintf("<gpx>trail %d version one</gpx>", i)) }
		versionTwo := func(i int) []byte { return []byte(fmt.Sprintf("<gpx>trail %d version two, a little longer</gpx>", i)) }

		ids := make([]string, trails)
		one := make([]version, trails)
		two := make([]version, trails)
		for i := range trails {
			record := w.f.save("trails", map[string]any{"name": fmt.Sprintf("trail %d v1", i), "description": fmt.Sprintf("<p>%d v1</p>", i),
				"author": w.b.Id, "public": true, "gpx": reportGPXFile(t, "v1.gpx", versionOne(i))})
			ids[i] = record.Id
			one[i] = version{record.GetString("name"), record.GetString("description"), record.GetString("gpx"), reportSum(versionOne(i))}
		}

		type result struct {
			status int
			body   []byte
			err    error
		}
		for i := range trails {
			replacement := reportGPXFile(t, "v2.gpx", versionTwo(i))
			start := make(chan struct{})
			reported, saved := make(chan result, 1), make(chan result, 1)
			go func() {
				<-start
				status, body := w.send(token, "", "trail", ids[i], "other")
				reported <- result{status: status, body: body}
			}()
			go func() {
				<-start
				record, err := w.f.app.FindRecordById("trails", ids[i])
				if err == nil {
					record.Set("name", fmt.Sprintf("trail %d v2", i))
					record.Set("description", fmt.Sprintf("<p>%d v2</p>", i))
					record.Set("gpx", replacement)
					err = w.f.app.Save(record)
				}
				saved <- result{err: err}
			}()
			close(start)
			if r := <-reported; r.status != http.StatusOK {
				t.Fatalf("trail %d: report = %d: %s", i, r.status, r.body)
			}
			if r := <-saved; r.err != nil {
				t.Fatalf("trail %d: save: %v", i, r.err)
			}
			updated, err := w.f.app.FindRecordById("trails", ids[i])
			if err != nil {
				t.Fatal(err)
			}
			two[i] = version{updated.GetString("name"), updated.GetString("description"), updated.GetString("gpx"), reportSum(versionTwo(i))}
		}

		versions := map[string]int{}
		for i := range trails {
			rows, err := w.f.app.FindRecordsByFilter("reports", "target_id = {:id}", "", 5, 0, dbx.Params{"id": ids[i]})
			if err != nil || len(rows) != 1 {
				t.Fatalf("trail %d: %d reports, %v", i, len(rows), err)
			}
			raw := rows[0].GetString("snapshot")
			snapshot := reportSnapshotOf(t, rows[0])
			gpx, _ := reportGPXOf(t, snapshot).(map[string]any)
			var current, other version
			switch snapshot["name"] {
			case one[i].name:
				current, other = one[i], two[i]
				versions["one"]++
			case two[i].name:
				current, other = two[i], one[i]
				versions["two"]++
			default:
				t.Fatalf("trail %d: name %v", i, snapshot["name"])
			}
			if snapshot["description"] != current.description {
				t.Errorf("trail %d: name and description are of different versions: %v", i, snapshot)
			}
			switch {
			case gpx == nil || gpx["name"] != current.gpx:
				t.Errorf("trail %d: gpx = %v, want the file %s", i, gpx, current.gpx)
			case gpx["missing"] == true && current.gpx == two[i].gpx:
				t.Errorf("trail %d: the new file is marked missing", i)
			case gpx["missing"] != true && gpx["sha256"] != current.sum:
				t.Errorf("trail %d: hash %v does not belong to the version of the text", i, gpx["sha256"])
			}
			reportNotIn(t, raw, other.name, other.sum)

			record, err := w.f.app.FindRecordById("trails", ids[i])
			if err != nil {
				t.Fatal(err)
			}
			record.Set("name", fmt.Sprintf("trail %d v3", i))
			record.Set("description", "<p>v3</p>")
			record.Set("gpx", reportGPXFile(t, "v3.gpx", []byte("<gpx>third</gpx>")))
			if err := w.f.app.Save(record); err != nil {
				t.Fatal(err)
			}
			after, err := w.f.app.FindRecordById("reports", rows[0].Id)
			if err != nil {
				t.Fatal(err)
			}
			if after.GetString("snapshot") != raw {
				t.Errorf("trail %d: the snapshot changed after a third version", i)
			}
		}
		t.Logf("snapshots of version one: %d, of version two: %d", versions["one"], versions["two"])
	})
}

func TestReportSnapshotWorstCase(t *testing.T) {
	w := newReportWorld(t)

	// A less-than sign takes six bytes of JSON.
	heavy := func(n int) string { return strings.Repeat("<", n) }
	tags := make([]string, 60)
	for i := range tags {
		tags[i] = w.f.save("tags", map[string]any{"name": heavy(1000) + fmt.Sprint(i)}).Id
	}
	photos := make([]string, 99)
	for i := range photos {
		photos[i] = fmt.Sprintf("photo_%03d_abcdefghij1234567890.jpg", i)
	}
	trail := w.f.save("trails", map[string]any{"name": heavy(5000), "description": heavy(10000), "location": heavy(5000),
		"author": w.b.Id, "public": true, "tags": tags, "photos": photos, "federated_category_name": heavy(5000)})
	for i := range 150 {
		w.f.save("waypoints", map[string]any{"trail": trail.Id, "author": w.b.Id, "name": heavy(1000),
			"description": heavy(1000), "lat": 47.0, "lon": 10.0, "distance_from_start": i})
	}

	snapshot, raw := w.reportSnapshot("trail", trail, "spam")
	if len(raw) >= 1<<20 {
		t.Errorf("stored snapshot has %d bytes, limit %d", len(raw), 1<<20)
	}
	if snapshot["waypoint_count"] != float64(150) || len(snapshot["waypoints"].([]any)) != 100 || len(snapshot["tags"].([]any)) != 50 {
		t.Errorf("waypoint_count %v, waypoints %d, tags %d", snapshot["waypoint_count"], len(snapshot["waypoints"].([]any)), len(snapshot["tags"].([]any)))
	}
	truncated := reportStrings(t, snapshot["truncated"])
	for _, path := range []string{"waypoints", "tags", "waypoints.0.name", "category"} {
		if !slices.Contains(truncated, path) {
			t.Errorf("truncated lacks %q: %v", path, truncated)
		}
	}
	t.Logf("trail snapshot: %d bytes", len(raw))

	t.Run("a list with 400 trails", func(t *testing.T) {
		ids := make([]string, 400)
		for i := range ids {
			iri := ""
			if i == 0 {
				iri = "https://remote.example/" + strings.Repeat("p", 600)
			}
			ids[i] = w.f.save("trails", map[string]any{"name": heavy(5000), "author": w.b.Id, "public": true, "iri": iri}).Id
		}
		list := w.f.save("lists", map[string]any{"name": heavy(5000), "description": heavy(10000), "author": w.b.Id, "public": true, "trails": ids})
		got, raw := w.reportSnapshot("list", list, "spam")
		if len(raw) >= 1<<20 {
			t.Errorf("stored snapshot has %d bytes", len(raw))
		}
		entries := got["trails"].([]any)
		if got["trail_count"] != float64(400) || len(entries) != 100 || !slices.Contains(reportStrings(t, got["truncated"]), "trails") {
			t.Errorf("trail_count %v, trails %d, truncated %v", got["trail_count"], len(entries), got["truncated"])
		}
		if first := entries[0].(map[string]any); first["iri"] != "" {
			t.Errorf("a long address is left empty, got %v", first["iri"])
		}
		t.Logf("list snapshot: %d bytes", len(raw))
	})

	t.Run("a profile with a long bio", func(t *testing.T) {
		settings, err := w.f.app.FindFirstRecordByData("settings", "user", w.c.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		settings.Set("bio", heavy(10000))
		if err := w.f.app.SaveNoValidate(settings); err != nil {
			t.Fatal(err)
		}
		got, raw := w.reportSnapshot("actor", w.c, "spam")
		if len(raw) >= 1<<20 || utf8.RuneCountInString(got["summary"].(string)) != 10000 {
			t.Errorf("stored snapshot has %d bytes, summary %d characters", len(raw), utf8.RuneCountInString(got["summary"].(string)))
		}
	})

	t.Run("the limit of the column holds", func(t *testing.T) {
		collection, err := w.f.app.FindCollectionByNameOrId("reports")
		if err != nil {
			t.Fatal(err)
		}
		report := core.NewRecord(collection)
		report.Load(map[string]any{"target_kind": "trail", "target_id": trail.Id, "target_iri": "https://example.com/x", "category": "other",
			"comment": "x", "status": "open", "snapshot": map[string]any{"text": strings.Repeat("a", 1<<20+10)}})
		if err := w.f.app.Save(report); err == nil {
			t.Error("a snapshot above the limit was saved")
		}
	})

	t.Run("a cut ends on a whole code point", func(t *testing.T) {
		cut := w.f.save("trails", map[string]any{"name": "cut", "author": w.b.Id, "public": true})
		w.f.save("waypoints", map[string]any{"trail": cut.Id, "author": w.b.Id, "name": strings.Repeat("a", 199) + "\U0001F600\U0001F600"})
		got, _ := w.reportSnapshot("trail", cut, "spam")
		name := got["waypoints"].([]any)[0].(map[string]any)["name"].(string)
		if !utf8.ValidString(name) || utf8.RuneCountInString(name) != 200 || strings.Count(name, "\U0001F600") != 1 || !strings.HasSuffix(name, "\U0001F600") {
			t.Errorf("name = %q", name)
		}
		if !slices.Contains(reportStrings(t, got["truncated"]), "waypoints.0.name") {
			t.Errorf("truncated = %v", got["truncated"])
		}
	})
}
