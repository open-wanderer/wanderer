package hooks

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
)

// RefuseTombstonedHandler handles OnRecordCreate of the collections that hold
// remote objects. It refuses a record whose address is locked, whatever path
// creates it. It fails closed: when the lock table can't be read, a record
// with a remote address is refused. Records of this server are not checked.
func RefuseTombstonedHandler() *hook.Handler[*core.RecordEvent] {
	return &hook.Handler[*core.RecordEvent]{
		Id:       "refuseTombstoned",
		Priority: -1000,
		Func: func(e *core.RecordEvent) error {
			iri := e.Record.GetString("iri")
			if iri != "" && !util.IsLocalIRI(iri) {
				if err := util.RefuseIfTombstoned(e.App, iri); err != nil {
					return err
				}
			}
			return e.Next()
		},
	}
}
