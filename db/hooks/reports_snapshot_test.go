package hooks

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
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
