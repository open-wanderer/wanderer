package main

import (
	"encoding/json"
	"net/http"
	"reflect"
	"sort"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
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
