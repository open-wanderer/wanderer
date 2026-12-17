package trackfile_test

import (
	"context"
	"errors"
	"io"
	"testing"

	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	"pocketbase/services/trackfile"
)

// unreadable is a pending upload whose bytes cannot be opened.
type unreadable struct{}

func (unreadable) Open() (io.ReadSeekCloser, error) {
	return nil, errors.New("storage unavailable")
}

func TestApplyKeepsTerrainStateOnPlainSave(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	saved := saveBacklogRecord(t, app, "trails", map[string]any{
		"name": "corrected", "author": actor.Id, "public": true,
		"elevation_dem": true, "file_has_elevation": true, "elevation_gain": 812, "elevation_loss": 790,
	}, minimalGpx(true))
	if outcome, err := trackfile.Write(context.Background(), app, saved); err != nil || outcome != trackfile.Written {
		t.Fatalf("Write = %v, %v, want Written", outcome, err)
	}

	record := mustFind(t, app, "trails", saved.Id)
	trackName, trackVersion := record.GetString("track"), record.GetInt("track_version")
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	if err := fsys.Delete(record.BaseFilesPath() + "/" + record.GetString("gpx")); err != nil {
		t.Fatal(err)
	}

	record.Set("name", "renamed")
	if outcome := trackfile.Apply(app, record); outcome != trackfile.Unchanged {
		t.Fatalf("Apply = %v, want Unchanged", outcome)
	}
	if !record.GetBool("elevation_dem") {
		t.Error("elevation_dem = false, want true")
	}
	if record.GetFloat("elevation_gain") != 812 || record.GetFloat("elevation_loss") != 790 {
		t.Errorf("gain/loss = %v/%v, want 812/790", record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"))
	}
	if record.GetString("track") != trackName || record.GetInt("track_version") != trackVersion {
		t.Errorf("track %q version %d, want %q version %d", record.GetString("track"), record.GetInt("track_version"), trackName, trackVersion)
	}
}

func TestApplyClearsStateWhenReplacedGpxIsUnreadable(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	saved := saveBacklogRecord(t, app, "trails", map[string]any{
		"name": "corrected", "author": actor.Id, "public": true,
		"elevation_dem": true, "file_has_elevation": true,
		"elevation_gain": 812, "elevation_loss": 790,
	}, minimalGpx(true))

	record := mustFind(t, app, "trails", saved.Id)
	record.Set("gpx", &filesystem.File{Reader: unreadable{}, Name: "broken.gpx", OriginalName: "broken.gpx", Size: 1})

	if outcome := trackfile.Apply(app, record); outcome != trackfile.Failed {
		t.Fatalf("Apply = %v, want Failed", outcome)
	}
	if record.GetString("track") != "" || record.GetInt("track_version") != 0 {
		t.Errorf("track %q version %d, want empty and 0", record.GetString("track"), record.GetInt("track_version"))
	}
	if record.GetBool("elevation_dem") || record.GetBool("file_has_elevation") {
		t.Errorf("elevation_dem %v, file_has_elevation %v, want both false", record.GetBool("elevation_dem"), record.GetBool("file_has_elevation"))
	}
	if record.GetFloat("elevation_gain") != 812 || record.GetFloat("elevation_loss") != 790 {
		t.Errorf("gain/loss = %v/%v, want 812/790", record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"))
	}
}

func TestApplyBehindVersionKeepsTerrainState(t *testing.T) {
	for _, tc := range []struct {
		name        string
		withEle     bool
		deleteGpx   bool
		wantOutcome trackfile.Outcome
		wantPending int
	}{
		{"without heights", false, true, trackfile.Unchanged, 0},
		{"with heights", true, false, trackfile.Written, 1},
		{"unreadable gpx", true, true, trackfile.Failed, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := newBackfillApp(t)
			actor := newActor(t, app)
			saved := saveBacklogRecord(t, app, "trails", map[string]any{
				"name": "corrected", "author": actor.Id, "public": true,
				"elevation_dem": true, "file_has_elevation": tc.withEle,
				"elevation_gain": 812, "elevation_loss": 790,
			}, minimalGpx(tc.withEle))
			record := mustFind(t, app, "trails", saved.Id)
			if tc.deleteGpx {
				// A missing object shows whether Apply reads the gpx.
				fsys, err := app.NewFilesystem()
				if err != nil {
					t.Fatal(err)
				}
				defer fsys.Close()
				if err := fsys.Delete(record.BaseFilesPath() + "/" + record.GetString("gpx")); err != nil {
					t.Fatal(err)
				}
			}

			record.Set("name", "renamed")
			if outcome := trackfile.Apply(app, record); outcome != tc.wantOutcome {
				t.Fatalf("Apply = %v, want %v", outcome, tc.wantOutcome)
			}
			if got := len(record.GetUnsavedFiles("track")); got != tc.wantPending {
				t.Errorf("pending track files = %d, want %d", got, tc.wantPending)
			}
			if !record.GetBool("elevation_dem") {
				t.Error("elevation_dem = false, want true")
			}
			if got := record.GetBool("file_has_elevation"); got != tc.withEle {
				t.Errorf("file_has_elevation = %v, want %v", got, tc.withEle)
			}
			if tc.wantOutcome == trackfile.Unchanged && record.GetInt("track_version") != 0 {
				t.Errorf("track_version = %d, want 0 for the backfill", record.GetInt("track_version"))
			}
			if tc.wantOutcome == trackfile.Written && record.GetInt("track_version") != gpx.GeoJSONVersion {
				t.Errorf("track_version = %d, want %d", record.GetInt("track_version"), gpx.GeoJSONVersion)
			}
		})
	}
}
