package suspension

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// hiddenTargetFields names the relation of each collection that points at the
// content or the account a new record attaches itself to.
var hiddenTargetFields = map[string]string{
	"comments":    "trail",
	"summit_logs": "trail",
	"trail_like":  "trail",
	"follows":     "followee",
}

// RefuseHiddenTarget keeps people from adding to what a suspension hides: a
// comment, summit log or like on a trail of a suspended author, and a follow of
// a suspended account. Addresses of hidden trails are known from before, so
// the request is not refused with a reason of its own. It is answered as a
// request for something that does not exist: the create rule of a trail's
// comments, summit logs and likes fails for a trail that is not there, and a
// follow of an account that is not there fails the relation check. Superusers
// are not refused. Bind it on OnRecordCreateRequest of the collections above,
// before the handlers that act on the record.
func RefuseHiddenTarget() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		field, ok := hiddenTargetFields[e.Collection.Name]
		if !ok || e.HasSuperuserAuth() {
			return e.Next()
		}
		hidden, err := targetHidden(e.App, e.Collection.Name, e.Record.GetString(field))
		if err != nil {
			return e.InternalServerError("Failed to check the target", err)
		}
		if !hidden {
			return e.Next()
		}
		if e.Collection.Name == "follows" {
			e.Record.Set(field, core.GenerateDefaultRandomId())
			return e.Next()
		}
		return e.BadRequestError("Failed to create record", nil)
	}
}

func targetHidden(app core.App, collection, target string) (bool, error) {
	if target == "" {
		return false, nil
	}
	if collection == "follows" {
		return util.ActorHiddenByID(app, target)
	}
	return util.RecordAuthorHidden(app, "trails", target)
}
