package routes

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/pluginsystem"
	"pocketbase/util"
)

func newSendWaypointTestApp(t *testing.T) *pbtests.TestApp {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	newSendWaypointCollection(t, app)
	return app
}

func newSendWaypointCollection(t *testing.T, app core.App) *core.Collection {
	t.Helper()
	collection := core.NewBaseCollection("waypoints")
	collection.Fields.Add(&core.TextField{Name: "trail"}, &core.TextField{Name: "name"}, &core.TextField{Name: "description"},
		&core.NumberField{Name: "lat"}, &core.NumberField{Name: "lon"}, &core.TextField{Name: "icon"})
	if err := app.Save(collection); err != nil {
		t.Fatal(err)
	}
	return collection
}

func insertSendFixturePoint(t *testing.T, app core.App, trail, id string, lat float64, description string) {
	t.Helper()
	if _, err := app.DB().Insert("waypoints", dbx.Params{"id": id, "trail": trail, "lat": lat, "description": description}).Execute(); err != nil {
		t.Fatal(err)
	}
}

func TestTrailSendWaypointsLargeSnapshotsReachRunnerInFull(t *testing.T) {
	app := newSendWaypointTestApp(t)
	insertSendFixturePoint(t, app, "other", "anothertrail001", math.Inf(1), "must not be seen")
	for _, count := range []int{2001, 7000} {
		t.Run(fmt.Sprint(count), func(t *testing.T) {
			trailID := fmt.Sprintf("trail-%d", count)
			want := make([]pluginsystem.TrailSendWaypoint, count)
			if err := app.RunInTransaction(func(tx core.App) error {
				// Insert backwards so ordering is checked independently of insertion.
				for i := count - 1; i >= 0; i-- {
					point := pluginsystem.TrailSendWaypoint{
						ID: fmt.Sprintf("point%010d", i+count), Name: fmt.Sprintf("Point %d", i),
						Lat: 47 + float64(i)/1000000, Lon: 8, Description: "Rock & water < café", Icon: "water",
					}
					want[i] = point
					if _, err := tx.DB().Insert("waypoints", dbx.Params{
						"id": point.ID, "trail": trailID, "name": point.Name, "description": point.Description,
						"lat": point.Lat, "lon": point.Lon, "icon": point.Icon,
					}).Execute(); err != nil {
						return err
					}
				}
				return nil
			}); err != nil {
				t.Fatal(err)
			}
			for _, include := range []bool{true, false} {
				input := pluginsystem.TrailSendV2Input{Requested: pluginsystem.TrailSendRequested{Waypoints: include}}
				if err := loadTrailSendWaypoints(t.Context(), app, trailID, &input); err != nil {
					t.Fatal(err)
				}
				if !trailSendWaypointsUnchanged(t.Context(), app, trailID, input) {
					t.Fatal("unchanged snapshot was rejected")
				}
				expected := want
				if !include {
					expected = want[:0]
				}
				calls, writes := 0, 0
				runner := pluginsystem.TrailSendRunner{
					Call: func(_ context.Context, payload []byte) ([]byte, error) {
						calls++
						var decoded pluginsystem.TrailSendV2Input
						if err := json.Unmarshal(payload, &decoded); err != nil || decoded.Waypoints == nil ||
							decoded.Requested.Waypoints != include || !slices.Equal(decoded.Waypoints, expected) {
							t.Fatalf("call %d: unexpected waypoint payload: %d points, %v", calls, len(decoded.Waypoints), err)
						}
						if decoded.PreviousResponse == nil {
							return json.Marshal(pluginsystem.TrailSendV2Output{NextRequest: &pluginsystem.HostRequestSpec{Method: "PUT"}})
						}
						result := pluginsystem.TrailSendResult{Status: "complete", Route: pluginsystem.TrailSendComponentResult{Status: "transferred"}}
						for _, point := range decoded.Waypoints {
							result.WaypointResults = append(result.WaypointResults, pluginsystem.TrailSendWaypointResult{ID: point.ID, Status: "transferred"})
						}
						return json.Marshal(pluginsystem.TrailSendV2Output{Result: &result})
					},
					Execute: func(context.Context, pluginsystem.HostRequestSpec) (pluginsystem.HostResponse, error) {
						writes++
						return pluginsystem.HostResponse{Status: 204}, nil
					},
				}
				got := runner.Run(t.Context(), input)
				if calls != 2 || writes != 1 || got.Status != "complete" || got.WaypointCounts.Transferred != len(expected) {
					t.Fatalf("unexpected transfer: %s, calls %d, writes %d, counts %+v", got.Status, calls, writes, got.WaypointCounts)
				}
				for i, point := range got.WaypointResults {
					if point.ID != expected[i].ID || point.Status != "transferred" {
						t.Fatalf("incorrect receipt at index %d: %+v", i, point)
					}
				}
			}
		})
	}
}

func TestTrailSendWaypointsEnforcesSerializedInputBudget(t *testing.T) {
	app := newSendWaypointTestApp(t)
	insertSendFixturePoint(t, app, "selected", "firstfixture001", 47, "<\u2028")
	insertSendFixturePoint(t, app, "selected", "secondfixture01", -48, "& café")
	input := pluginsystem.TrailSendV2Input{
		Trail:     pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString(make([]byte, maxSendGPXBytes))},
		Config:    map[string]any{"fixture": ""},
		Requested: pluginsystem.TrailSendRequested{Waypoints: true},
	}
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err != nil {
		t.Fatal(err)
	}
	encoded, err := json.Marshal(input)
	if err != nil {
		t.Fatal(err)
	}
	pad := pluginsystem.TrailSendMaxInputBytes - len(encoded)
	input.Config["fixture"] = strings.Repeat("x", pad)
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err != nil || len(input.Waypoints) != 2 {
		t.Fatalf("exact byte budget rejected: %v", err)
	}
	input.Config["fixture"] = strings.Repeat("x", pad+1)
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err == nil || len(input.Waypoints) != 0 {
		t.Fatalf("one byte over budget was not rejected atomically: %v", err)
	}
	input.Requested.Waypoints = false
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err != nil || input.Waypoints == nil || len(input.Waypoints) != 0 {
		t.Fatalf("route-only budget should not include saved waypoints: %v", err)
	}
}

func TestTrailSendWaypointsRecheckRejectsChangedOrInvalidSnapshot(t *testing.T) {
	app := newSendWaypointTestApp(t)
	insertSendFixturePoint(t, app, "selected", "firstfixture001", 47, "original")
	input := pluginsystem.TrailSendV2Input{Requested: pluginsystem.TrailSendRequested{Waypoints: true}}
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err != nil {
		t.Fatal(err)
	}
	canceled, cancel := context.WithCancel(t.Context())
	cancel()
	if trailSendWaypointsUnchanged(canceled, app, "selected", input) {
		t.Fatal("canceled query was treated as a valid snapshot")
	}
	for _, update := range []dbx.Params{{"description": "changed"}, {"lat": 91}, {"lat": math.Inf(1)}} {
		if _, err := app.DB().Update("waypoints", update, dbx.HashExp{"id": "firstfixture001"}).Execute(); err != nil {
			t.Fatal(err)
		}
		if trailSendWaypointsUnchanged(t.Context(), app, "selected", input) {
			t.Fatalf("changed snapshot accepted: %v", update)
		}
		if _, setLat := update["lat"]; setLat {
			fresh := input
			if err := loadTrailSendWaypoints(t.Context(), app, "selected", &fresh); err == nil {
				t.Fatalf("accepted invalid coordinate: %v", update)
			}
		}
	}
	// No database query at all when not requested.
	collection, err := app.FindCachedCollectionByNameOrId("waypoints")
	if err != nil {
		t.Fatal(err)
	}
	if err := app.Delete(collection); err != nil {
		t.Fatal(err)
	}
	input.Requested.Waypoints = false
	if err := loadTrailSendWaypoints(t.Context(), app, "selected", &input); err != nil ||
		!trailSendWaypointsUnchanged(t.Context(), app, "selected", input) {
		t.Fatalf("route-only attempted to query waypoints: %v", err)
	}
}

func TestTrailSendByteBudgetsRemainInForce(t *testing.T) {
	t.Run("GPX", func(t *testing.T) {
		app := newSendWaypointTestApp(t)
		trails := core.NewBaseCollection("trails")
		trails.Fields.Add(&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: maxSendGPXBytes + 1})
		if err := app.Save(trails); err != nil {
			t.Fatal(err)
		}
		trail := core.NewRecord(trails)
		for _, size := range []int{maxSendGPXBytes, maxSendGPXBytes + 1} {
			file, err := filesystem.NewFileFromBytes([]byte("<gpx/>"+strings.Repeat(" ", size-len("<gpx/>"))), "budget.gpx")
			if err != nil {
				t.Fatal(err)
			}
			trail.Set("gpx", file)
			if err := app.Save(trail); err != nil {
				t.Fatal(err)
			}
			gpx, err := util.ReadTrailGPXWithLimit(app, trail, maxSendGPXBytes)
			if size == maxSendGPXBytes {
				if err != nil || len(gpx) != size {
					t.Fatalf("exact GPX budget rejected: %d bytes, %v", len(gpx), err)
				}
			} else if err == nil || len(gpx) != 0 {
				t.Fatalf("GPX over budget returned %d bytes, %v", len(gpx), err)
			}
		}
	})
	t.Run("provider-response", func(t *testing.T) {
		for _, size := range []int64{pluginsystem.TrailSendMaxResponseBytes, pluginsystem.TrailSendMaxResponseBytes + 1} {
			calls := 0
			runner := pluginsystem.TrailSendRunner{
				Call: func(_ context.Context, payload []byte) ([]byte, error) {
					calls++
					if calls == 1 {
						return json.Marshal(pluginsystem.TrailSendV2Output{NextRequest: &pluginsystem.HostRequestSpec{
							Method: "PUT", Expect: pluginsystem.ResponseExpect{MaxBytes: pluginsystem.TrailSendMaxResponseBytes + 1},
						}})
					}
					var input pluginsystem.TrailSendV2Input
					if err := json.Unmarshal(payload, &input); err != nil || input.PreviousResponse == nil ||
						len(input.PreviousResponse.BodyBase64) != base64.StdEncoding.EncodedLen(int(size)) {
						t.Fatal("runner did not pass on the full in-budget provider response")
					}
					return json.Marshal(pluginsystem.TrailSendV2Output{Result: &pluginsystem.TrailSendResult{
						Status: "complete", Route: pluginsystem.TrailSendComponentResult{Status: "transferred"},
					}})
				},
				Execute: func(_ context.Context, spec pluginsystem.HostRequestSpec) (pluginsystem.HostResponse, error) {
					if spec.Expect.MaxBytes != pluginsystem.TrailSendMaxResponseBytes {
						t.Fatalf("HTTP response budget was not clamped: %d", spec.Expect.MaxBytes)
					}
					return pluginsystem.HostResponse{Status: 200, Body: make([]byte, size)}, nil
				},
			}
			result := runner.Run(t.Context(), pluginsystem.TrailSendV2Input{})
			if size == pluginsystem.TrailSendMaxResponseBytes {
				if calls != 2 || result.Status != "complete" {
					t.Fatalf("exact response budget rejected: %d calls, %s", calls, result.Status)
				}
			} else if calls != 1 || result.Status != "unknown" || !slices.Contains(result.Warnings, "transfer_limit_exceeded") {
				t.Fatalf("oversized mutating response was not treated as uncertain: %d calls, %s, %v", calls, result.Status, result.Warnings)
			}
		}
	})
}
