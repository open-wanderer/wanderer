package main

import (
	"net/http"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

const trackAccessGpx = `<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
	`<trk><trkseg><trkpt lat="47.0" lon="11.0"><ele>100</ele></trkpt>` +
	`<trkpt lat="47.001" lon="11.001"><ele>130</ele></trkpt></trkseg></trk></gpx>`

// A viewer reads a stored track exactly when the trail or summit log it belongs
// to is readable for them.
func TestTrackFollowsTheAccessToItsRecord(t *testing.T) {
	w := newCredWorld(t)
	owner, logger := w.newUser("owner"), w.newUser("logger")
	recipient, stranger := w.newUser("recipient"), w.newUser("stranger")
	remote := w.f.save("activitypub_actors", map[string]any{"preferred_username": "remote",
		"iri": "https://remote.example/users/remote", "is_local": false})

	saveWithGpx := func(collection string, values map[string]any) *core.Record {
		t.Helper()
		file, err := filesystem.NewFileFromBytes([]byte(trackAccessGpx), "track.gpx")
		if err != nil {
			t.Fatal(err)
		}
		values["gpx"] = file
		record, err := w.f.app.FindRecordById(collection, w.f.save(collection, values).Id)
		if err != nil {
			t.Fatal(err)
		}
		if record.GetString("track") == "" {
			t.Fatalf("the save stored no track on %s %v", collection, values)
		}
		return record
	}
	publicTrail := saveWithGpx("trails", map[string]any{"name": "public", "author": owner.actor.Id, "public": true})
	privateTrail := saveWithGpx("trails", map[string]any{"name": "private", "author": owner.actor.Id})
	w.f.save("trail_share", map[string]any{"trail": privateTrail.Id, "actor": recipient.actor.Id, "permission": "view"})
	w.f.save("trail_link_share", map[string]any{"trail": privateTrail.Id, "token": "link-token", "permission": "view"})

	targets := []struct {
		name, route string
		record      *core.Record
	}{
		{"public trail", "/trail/", publicTrail},
		{"private trail", "/trail/", privateTrail},
		{"remote trail", "/trail/", saveWithGpx("trails", map[string]any{"name": "remote", "author": remote.Id, "public": true})},
		{"log on the public trail", "/summit-log/", saveWithGpx("summit_logs", map[string]any{"trail": publicTrail.Id, "author": logger.actor.Id})},
		{"log on the private trail", "/summit-log/", saveWithGpx("summit_logs", map[string]any{"trail": privateTrail.Id, "author": logger.actor.Id})},
	}

	viewers := []struct {
		name, share string
		user        *credUser
	}{
		{name: "anonymous"},
		{name: "link", share: "link-token"},
		{name: "stranger", user: stranger},
		{name: "recipient", user: recipient},
		{name: "owner", user: owner},
		{name: "logger", user: logger},
	}
	everyone := []string{"anonymous", "link", "stranger", "recipient", "owner", "logger"}
	without := func(names []string, removed string) []string {
		return slices.DeleteFunc(slices.Clone(names), func(name string) bool { return name == removed })
	}

	block := func(blocker, blocked *credUser) func() {
		// Stored without the request hook, which would remove the share itself.
		w.api.insertBlock("", blocker.actor, blocked.actor)
		return func() { w.api.unblock(blocker.token, blocker.actor, blocked.actor) }
	}

	for _, state := range []struct {
		name string
		set  func() (undo func())
		// suspended names the viewer whose own account is refused.
		suspended string
		// readers lists, per target, the viewers who can read it.
		readers map[string][]string
	}{
		{
			name: "nobody is suspended or blocked",
			set:  func() func() { return func() {} },
			readers: map[string][]string{
				"public trail":             everyone,
				"private trail":            {"link", "recipient", "owner"},
				"remote trail":             everyone,
				"log on the public trail":  everyone,
				"log on the private trail": {"link", "recipient", "owner", "logger"},
			},
		},
		{
			name:      "the owner of the trails is suspended",
			set:       func() func() { w.suspend(owner); return func() { w.lift(owner) } },
			suspended: "owner",
			readers:   map[string][]string{"remote trail": without(everyone, "owner")},
		},
		{
			name:      "the author of the logs is suspended",
			set:       func() func() { w.suspend(logger); return func() { w.lift(logger) } },
			suspended: "logger",
			readers: map[string][]string{
				"public trail":  without(everyone, "logger"),
				"private trail": {"link", "recipient", "owner"},
				"remote trail":  without(everyone, "logger"),
			},
		},
		{
			name: "the remote author is suspended by their own server",
			set: func() func() {
				setSuspension(t, w.f.app, remote, false, true)
				return func() { setSuspension(t, w.f.app, remote, false, false) }
			},
			readers: map[string][]string{
				"public trail":             everyone,
				"private trail":            {"link", "recipient", "owner"},
				"log on the public trail":  everyone,
				"log on the private trail": {"link", "recipient", "owner", "logger"},
			},
		},
		{
			// A direct request for a blocked author's public content is answered;
			// a share from a blocked author grants nothing.
			name: "the recipient blocks the owner",
			set:  func() func() { return block(recipient, owner) },
			readers: map[string][]string{
				"public trail":             everyone,
				"private trail":            {"link", "owner"},
				"remote trail":             everyone,
				"log on the public trail":  everyone,
				"log on the private trail": {"link", "owner", "logger"},
			},
		},
		{
			name: "the recipient blocks the author of the logs",
			set:  func() func() { return block(recipient, logger) },
			readers: map[string][]string{
				"public trail":             everyone,
				"private trail":            {"link", "recipient", "owner"},
				"remote trail":             everyone,
				"log on the public trail":  everyone,
				"log on the private trail": {"link", "recipient", "owner", "logger"},
			},
		},
	} {
		t.Run(state.name, func(t *testing.T) {
			defer state.set()()
			for _, target := range targets {
				for _, viewer := range viewers {
					token, query := "", ""
					if viewer.user != nil {
						token = viewer.user.token
					}
					if viewer.share != "" {
						query = "?share=" + viewer.share
					}
					id, what := target.record.Id, viewer.name+" on the "+target.name

					track, body := w.api.do(http.MethodGet, target.route+id+"/track"+query, token, nil)
					if viewer.name == state.suspended {
						requireRefusal(t, what, track, body)
						continue
					}
					record := w.api.status(http.MethodGet,
						"/api/collections/"+target.record.Collection().Name+"/records/"+id+query, token, nil)

					if slices.Contains(state.readers[target.name], viewer.name) {
						if track != http.StatusOK || record != http.StatusOK {
							t.Errorf("%s: track %d, record %d, want 200 for both", what, track, record)
						}
						continue
					}
					if track != http.StatusNotFound || record == http.StatusOK {
						t.Errorf("%s: track %d, record %d, want 404 for the track and no 200 for the record", what, track, record)
					}
				}
			}
		})
	}
}
