package moderation

import (
	"pocketbase/hooks"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// Impact counts what goes away with a remote copy of a trail. The first four
// numbers belong to people of this server and can not come back; the last one
// is shown for information and compared like the others.
type Impact struct {
	Comments       int `json:"comments"`
	SummitLogs     int `json:"summit_logs"`
	Likes          int `json:"likes"`
	Lists          int `json:"lists"`
	RemoteComments int `json:"remote_comments"`
}

// LoadImpact counts what a deletion of the object would take with it. The
// numbers are zero for kinds without children and for content that is gone.
func LoadImpact(app core.App, kind, iri string) (*Impact, error) {
	record, _, err := hooks.FindReportedContent(app, kind, iri)
	if err != nil {
		return nil, err
	}
	return impactOf(app, kind, record)
}

func impactOf(app core.App, kind string, record *core.Record) (*Impact, error) {
	impact := &Impact{}
	if record == nil || kind != "trail" {
		return impact, nil
	}
	id := dbx.Params{"id": record.Id}
	counts := []struct {
		into  *int
		query string
	}{
		{&impact.Comments, `SELECT COUNT(*) FROM comments c JOIN activitypub_actors a ON a.id = c.author
			WHERE c.trail = {:id} AND a.is_local = 1`},
		{&impact.SummitLogs, `SELECT COUNT(*) FROM summit_logs s JOIN activitypub_actors a ON a.id = s.author
			WHERE s.trail = {:id} AND a.is_local = 1`},
		{&impact.Likes, `SELECT COUNT(*) FROM trail_like l JOIN activitypub_actors a ON a.id = l.actor
			WHERE l.trail = {:id} AND a.is_local = 1`},
		{&impact.Lists, `SELECT COUNT(*) FROM lists l JOIN activitypub_actors a ON a.id = l.author
			WHERE a.is_local = 1 AND EXISTS (SELECT 1 FROM json_each(CASE WHEN json_valid(l.trails) THEN l.trails ELSE '[]' END) t
			WHERE t.value = {:id})`},
		{&impact.RemoteComments, `SELECT COUNT(*) FROM comments c LEFT JOIN activitypub_actors a ON a.id = c.author
			WHERE c.trail = {:id} AND COALESCE(a.is_local, 0) = 0`},
	}
	for _, count := range counts {
		if err := app.DB().NewQuery(count.query).Bind(id).Row(count.into); err != nil {
			return nil, err
		}
	}
	return impact, nil
}
