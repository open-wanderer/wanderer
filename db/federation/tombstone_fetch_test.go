package federation

import (
	"errors"
	"testing"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
)

// addTombstonesCollection adds the table the ingest paths consult before they
// store a remote object, for fixtures that build their own schema.
func addTombstonesCollection(t *testing.T, app core.App) *core.Collection {
	t.Helper()
	tombstones := core.NewBaseCollection("tombstones")
	tombstones.Fields.Add(&core.TextField{Name: "iri"}, &core.TextField{Name: "kind"}, &core.TextField{Name: "author_iri"})
	if err := app.Save(tombstones); err != nil {
		t.Fatal(err)
	}
	return tombstones
}

// A reply to a trail whose address is locked must not make this server ask
// the trail's host for it.
func TestFetchTrailAsksNothingForLockedAddress(t *testing.T) {
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	drainTestAppStartupLogs(t, app)

	tombstones := addTombstonesCollection(t, app)
	locked := "https://remote.example/api/v1/trail/locked"
	row := core.NewRecord(tombstones)
	row.Set("iri", locked)
	if err := app.Save(row); err != nil {
		t.Fatal(err)
	}

	requests := 0
	previous := fetchTrailObject
	fetchTrailObject = func(iri string) (*pub.Object, error) {
		requests++
		return nil, errors.New("origin unreachable")
	}
	t.Cleanup(func() { fetchTrailObject = previous })

	sender := core.NewRecord(core.NewBaseCollection("sender"))
	if _, err := fetchTrail(app, sender, locked); !errors.Is(err, util.ErrTombstoned) {
		t.Fatalf("err = %v, want ErrTombstoned", err)
	}
	if requests != 0 {
		t.Fatalf("the trail host was asked %d times for a locked address", requests)
	}

	if _, err := fetchTrail(app, sender, "https://remote.example/api/v1/trail/free"); err == nil || errors.Is(err, util.ErrTombstoned) || requests != 1 {
		t.Fatalf("a free address: err=%v requests=%d, want the origin asked once", err, requests)
	}
}
