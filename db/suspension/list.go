package suspension

import (
	"strings"

	"pocketbase/moderation"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// Entry is an account as the Suspended view lists it. Handle is "@name" for an
// account of this server and "@name@host" for one of another server. Here is
// true while this server's moderators hold a suspension, Origin while the
// account's own server announces one. SuspendedAt is the time of this
// server's suspension, empty without one.
type Entry struct {
	Actor       string `json:"actor"`
	Handle      string `json:"handle"`
	Host        string `json:"host"`
	IsLocal     bool   `json:"is_local"`
	Here        bool   `json:"here"`
	Origin      bool   `json:"origin"`
	SuspendedAt string `json:"suspended_at"`
}

// EntryOf describes an activitypub_actors record.
func EntryOf(actor *core.Record) Entry {
	person := moderation.PersonOfActor(actor)
	entry := Entry{
		Actor:   actor.Id,
		Handle:  person.Handle,
		Host:    person.Host,
		IsLocal: person.IsLocal,
		Here:    !actor.GetDateTime("suspended_at").IsZero(),
		Origin:  actor.GetBool("origin_suspended"),
	}
	if entry.Here {
		entry.SuspendedAt = strings.Replace(actor.GetString("suspended_at"), " ", "T", 1)
	}
	return entry
}

// ListHidden returns one page of the accounts that are hidden here, whoever
// suspended them, and the number of all of them. The account that stands for
// the server is never listed. Accounts are sorted by name, then host (the
// accounts of this server come first), then id, so an equal name never moves
// an account from one page to the next.
func ListHidden(app core.App, offset, limit int) (items []Entry, total int, err error) {
	if offset < 0 {
		offset = 0
	}
	where := "id IN (" + util.HiddenActorsSQL + ") AND COALESCE(actor_type, '') != 'instance'"
	if err := app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_actors WHERE " + where).Row(&total); err != nil {
		return nil, 0, err
	}
	items = []Entry{}
	if limit <= 0 || offset >= total {
		return items, total, nil
	}
	var ids []string
	err = app.DB().NewQuery("SELECT id FROM activitypub_actors WHERE " + where +
		" ORDER BY LOWER(COALESCE(NULLIF(preferred_username, ''), username)), LOWER(COALESCE(domain, '')), id LIMIT {:limit} OFFSET {:offset}").
		Bind(dbx.Params{"limit": limit, "offset": offset}).Column(&ids)
	if err != nil {
		return nil, 0, err
	}
	actors, err := app.FindRecordsByIds("activitypub_actors", ids)
	if err != nil {
		return nil, 0, err
	}
	byID := make(map[string]*core.Record, len(actors))
	for _, actor := range actors {
		byID[actor.Id] = actor
	}
	for _, id := range ids {
		if actor, ok := byID[id]; ok {
			items = append(items, EntryOf(actor))
		}
	}
	return items, total, nil
}
