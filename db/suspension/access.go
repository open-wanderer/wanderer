// Package suspension closes every way a suspended user can sign in or act.
package suspension

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
)

// middlewarePriority puts the check right after PocketBase has loaded the
// token of the request (priority -1020) and before rate limiting and routes.
const middlewarePriority = -1010

// Middleware refuses every request that is signed in as a suspended user, so
// old sessions and API-token sessions stop working while the suspension lasts
// and work again, unchanged, afterwards. Anonymous requests, superusers and
// other users pass. A state that cannot be read refuses the request.
func Middleware() *hook.Handler[*core.RequestEvent] {
	return &hook.Handler[*core.RequestEvent]{
		Id:       "wandererSuspendedAccount",
		Priority: middlewarePriority,
		Func: func(e *core.RequestEvent) error {
			if e.Auth == nil || e.Auth.Collection().Name != "users" {
				return e.Next()
			}
			suspended, err := util.UserSuspended(e.App, e.Auth.Id)
			if err != nil {
				return e.InternalServerError("Failed to check the account state", err)
			}
			if suspended {
				return util.SuspendedRefusal()
			}
			return e.Next()
		},
	}
}

// RefuseSignIn answers a suspended user who signed in with correct
// credentials. PocketBase checks the credentials before this hook, so wrong
// credentials never reach it and answer as they do for any account. It runs
// before the token is handed out.
func RefuseSignIn() func(e *core.RecordAuthRequestEvent) error {
	return func(e *core.RecordAuthRequestEvent) error {
		suspended, err := util.UserSuspended(e.App, e.Record.Id)
		if err != nil {
			return e.InternalServerError("Failed to check the account state", err)
		}
		if suspended {
			return util.SuspendedRefusal()
		}
		return e.Next()
	}
}
