package suspension

import (
	"errors"
	"strings"
	"unicode"

	"pocketbase/federation"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrBadHandle is returned for text that can not name an account: nothing, a
// lone "@", more than one "@" after the name, or any white space inside.
var ErrBadHandle = errors.New("not a handle")

const maxHandleLength = 512

// FindKnownActor finds an account this server already stores by its handle:
// "name" or "@name" for an account of this server, "name@host" or
// "@name@host" for one of another server. The server's own host after the
// name also means an account of this server. Local names and hosts are
// compared without regard to case. Nothing is fetched from any server: an
// account this server has never seen is sql.ErrNoRows. The account that stands
// for the server itself is ErrInstanceActor, however it is named.
func FindKnownActor(app core.App, handle string) (*core.Record, error) {
	handle = strings.TrimSpace(handle)
	if len(handle) > maxHandleLength || strings.IndexFunc(handle, unicode.IsSpace) >= 0 || strings.IndexFunc(handle, unicode.IsControl) >= 0 {
		return nil, ErrBadHandle
	}
	rest := strings.TrimPrefix(handle, "@")
	if rest == "" || strings.Count(rest, "@") > 1 || strings.HasPrefix(rest, "@") || strings.HasSuffix(rest, "@") {
		return nil, ErrBadHandle
	}
	name, host := util.SplitHandle(handle)

	var actor *core.Record
	var err error
	if host == "" || !federation.IsRemoteHandle(handle) {
		actor, err = app.FindFirstRecordByFilter("activitypub_actors",
			"is_local = true && preferred_username:lower = {:name}", dbx.Params{"name": strings.ToLower(name)})
	} else {
		actor, err = app.FindFirstRecordByFilter("activitypub_actors",
			"is_local = false && preferred_username = {:name} && domain:lower = {:host}",
			dbx.Params{"name": name, "host": strings.ToLower(host)})
	}
	if err != nil {
		return nil, err
	}
	if util.IsInstanceActor(actor) {
		return nil, ErrInstanceActor
	}
	return actor, nil
}
