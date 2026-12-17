package gpxsave_test

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"

	"pocketbase/services/dem/demtest"
	"pocketbase/services/elevation"
)

// editDuringTerrainWait starts a fake Valhalla that, on its first height,
// renames the trail and makes it private at model level, as a concurrent edit
// would. The gpx stays as it is.
func editDuringTerrainWait(t *testing.T, f gpxSaveFixture, id string) {
	t.Helper()
	var once sync.Once
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		once.Do(func() {
			record, err := f.app.FindRecordById("trails", id)
			if err != nil {
				t.Error(err)
				return
			}
			record.Set("name", "Renamed meanwhile")
			record.Set("public", false)
			if err := f.app.Save(record); err != nil {
				t.Error(err)
			}
		})
		h := []float64{100, 160}[i%2]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
}

type storedTrail struct {
	name             string
	public           bool
	gain, loss       float64
	gpx, track       string
	elevationDEM     bool
	fileHasElevation bool
}

// storedFiles lists the files in the trail's storage directory.
func storedFiles(t *testing.T, f gpxSaveFixture, id string) []string {
	t.Helper()
	record, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(filepath.Join(f.app.DataDir(), "storage", record.Collection().Id, id))
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, entry := range entries {
		if !entry.IsDir() {
			names = append(names, entry.Name())
		}
	}
	slices.Sort(names)
	return names
}

func readStoredTrail(t *testing.T, f gpxSaveFixture, id string) storedTrail {
	t.Helper()
	record, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	return storedTrail{
		name:             record.GetString("name"),
		public:           record.GetBool("public"),
		gain:             record.GetFloat("elevation_gain"),
		loss:             record.GetFloat("elevation_loss"),
		gpx:              record.GetString("gpx"),
		track:            record.GetString("track"),
		elevationDEM:     record.GetBool("elevation_dem"),
		fileHasElevation: record.GetBool("file_has_elevation"),
	}
}

// requireConcurrentEditKept checks that the refused save left the row as the
// concurrent edit wrote it and released the record's guard.
func requireConcurrentEditKept(t *testing.T, f gpxSaveFixture, id string, before storedTrail, files []string, rec *httptest.ResponseRecorder) {
	t.Helper()
	requireMessage(t, rec, http.StatusConflict, "record_changed")

	if got := storedFiles(t, f, id); !slices.Equal(got, files) {
		t.Errorf("stored files = %v, want %v: the refused save left files behind", got, files)
	}

	want := before
	want.name = "Renamed meanwhile"
	want.public = false
	if got := readStoredTrail(t, f, id); got != want {
		t.Errorf("stored trail = %+v, want the concurrent edit only, %+v", got, want)
	}

	release, err := elevation.Acquire("trails/" + id)
	if err != nil {
		t.Fatalf("Acquire after the refused save = %v, want a free guard", err)
	}
	release()
}

func TestTerrainWaitKeepsConcurrentEdits(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("a terrain correction of the stored gpx", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		before, files := readStoredTrail(t, f, id), storedFiles(t, f, id)
		editDuringTerrainWait(t, f, id)

		requireConcurrentEditKept(t, f, id, before, files, saveWithSource(t, f, f.user, "trails", id, "dem", nil))
	})

	t.Run("an upload with the terrain direction", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		before, files := readStoredTrail(t, f, id), storedFiles(t, f, id)
		editDuringTerrainWait(t, f, id)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id,
			map[string]string{"elevation_source": "dem"}, "blob", gpxWithHeights(10, 40))
		requireConcurrentEditKept(t, f, id, before, files, rec)
	})

	t.Run("an upload without heights that terrain data fills", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		before, files := readStoredTrail(t, f, id), storedFiles(t, f, id)
		editDuringTerrainWait(t, f, id)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id,
			nil, "blob", minimalGpx("Flat", false))
		requireConcurrentEditKept(t, f, id, before, files, rec)
	})

	t.Run("a terrain correction without a concurrent edit is stored", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		newMinimalFake(t)

		// After-save hooks read through the app they get, which must not be the
		// finished transaction of the write check.
		var afterSaveErr error
		f.app.OnRecordAfterUpdateSuccess("trails").Bind(&hook.Handler[*core.RecordEvent]{
			Id: "read-after-terrain-save",
			Func: func(e *core.RecordEvent) error {
				_, afterSaveErr = e.App.FindRecordById("trails", e.Record.Id)
				return e.Next()
			},
		})
		defer f.app.OnRecordAfterUpdateSuccess("trails").Unbind("read-after-terrain-save")

		if rec := saveWithSource(t, f, f.user, "trails", id, "dem", map[string]string{"name": "Corrected"}); rec.Code != http.StatusOK {
			t.Fatalf("correction: status %d, body %s", rec.Code, rec.Body.String())
		}
		got := readStoredTrail(t, f, id)
		if got.name != "Corrected" || !got.public || !got.elevationDEM {
			t.Errorf("stored trail = %+v, want the correction with its name", got)
		}
		if afterSaveErr != nil {
			t.Errorf("an after-save hook could not read the record: %v", afterSaveErr)
		}
	})

	t.Run("an upload without heights and without a concurrent edit is stored", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		newMinimalFake(t)
		flat := minimalGpx("Flat", false)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id, nil, "blob", flat)
		if rec.Code != http.StatusOK {
			t.Fatalf("upload: status %d, body %s", rec.Code, rec.Body.String())
		}
		if _, stored := storedGpxBytes(t, f, "trails", id); !bytes.Equal(stored, flat) {
			t.Error("the upload was not stored")
		}
		requireFlags(t, f, "trails", id, true, false)
	})
}
