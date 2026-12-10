package hooks

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"runtime"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

// A summit log or comment whose trail is gone, or that never had one, is
// described without a parent and is not public.
func TestReportSnapshotParent(t *testing.T) {
	t.Setenv("ORIGIN", "https://local.example")
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(&core.TextField{Name: "name"}, &core.BoolField{Name: "public"})
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	trail := core.NewRecord(trails)
	trail.Set("name", "Ridge walk")
	trail.Set("public", true)
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}

	builder := &reportSnapshotBuilder{app: app}
	logs := core.NewBaseCollection("summit_logs")
	for name, test := range map[string]struct {
		trail  string
		parent bool
		public bool
	}{
		"no trail":        {trail: ""},
		"a deleted one":   {trail: "aaaaaaaaaaaaaaa"},
		"an existing one": {trail: trail.Id, parent: true, public: true},
	} {
		t.Run(name, func(t *testing.T) {
			log := core.NewRecord(logs)
			log.Set("trail", test.trail)
			parent, public, err := builder.parent(log)
			if err != nil {
				t.Fatal(err)
			}
			if (parent != nil) != test.parent || public != test.public {
				t.Errorf("parent %v, public %v", parent, public)
			}
			if test.parent && (parent["id"] != trail.Id || parent["name"] != "Ridge walk" || parent["iri"] != "https://local.example/api/v1/trail/"+trail.Id) {
				t.Errorf("parent = %v", parent)
			}
		})
	}
}

// The hash of a large GPX file is taken from a stream, so the server never
// holds the file.
func TestHashReportFileStreams(t *testing.T) {
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()

	data := make([]byte, 20<<20)
	for i := range data {
		data[i] = byte(i * 31)
	}
	if err := fsys.Upload(data, "reports_test/big.gpx"); err != nil {
		t.Fatal(err)
	}
	want := sha256.Sum256(data)

	runtime.GC()
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	size, sum, err := hashReportFile(fsys, "reports_test/big.gpx")
	runtime.ReadMemStats(&after)
	if err != nil {
		t.Fatal(err)
	}
	if size != int64(len(data)) || sum != hex.EncodeToString(want[:]) {
		t.Errorf("size %d, sum %s", size, sum)
	}
	if grown := after.TotalAlloc - before.TotalAlloc; grown > 4<<20 {
		t.Errorf("hashing a %d byte file allocated %d bytes", len(data), grown)
	}

	if _, _, err := hashReportFile(fsys, "reports_test/missing.gpx"); !errors.Is(err, filesystem.ErrNotFound) {
		t.Errorf("a missing file gave %v, want ErrNotFound", err)
	}
}
