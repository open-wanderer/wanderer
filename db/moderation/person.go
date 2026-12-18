package moderation

import (
	"database/sql"
	"errors"
	"slices"
	"strings"

	"pocketbase/hooks"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// Person is an account as the review page names it. Handle is "@name" for an
// account of this server and "@name@host" for one of another server.
type Person struct {
	ID      string `json:"id"`
	Handle  string `json:"handle"`
	Host    string `json:"host"`
	IsLocal bool   `json:"is_local"`
	// IsServer is set for the instance actor of a server, which reports for the
	// whole server instead of one of its people.
	IsServer bool `json:"is_server"`
}

// PersonOfActor names an activitypub_actors record the way the review page does.
func PersonOfActor(actor *core.Record) *Person {
	return personFromActor(actor)
}

func personFromActor(actor *core.Record) *Person {
	handle := hooks.ActorHandle(actor)
	at := strings.LastIndex(handle, "@")
	person := &Person{ID: actor.Id, Handle: handle, Host: handle[at+1:], IsLocal: actor.GetBool("is_local"), IsServer: util.IsInstanceActor(actor)}
	if person.IsLocal {
		person.Handle = handle[:at]
	}
	return person
}

// people looks accounts up once per id. An account that is gone, or a report
// without one, gives nil.
type people struct {
	app   core.App
	found map[string]*Person
}

func newPeople(app core.App) *people {
	return &people{app: app, found: map[string]*Person{}}
}

func (p *people) get(id string) (*Person, error) {
	if id == "" {
		return nil, nil
	}
	if person, ok := p.found[id]; ok {
		return person, nil
	}
	var person *Person
	actor, err := p.app.FindRecordById("activitypub_actors", id)
	switch {
	case err == nil:
		person = personFromActor(actor)
	case !errors.Is(err, sql.ErrNoRows):
		return nil, err
	}
	p.found[id] = person
	return person, nil
}

// load looks up several accounts with one query.
func (p *people) load(ids []string) error {
	var missing []string
	for _, id := range ids {
		if _, ok := p.found[id]; !ok && id != "" && !slices.Contains(missing, id) {
			missing = append(missing, id)
		}
	}
	if len(missing) == 0 {
		return nil
	}
	actors, err := p.app.FindRecordsByIds("activitypub_actors", missing)
	if err != nil {
		return err
	}
	for _, id := range missing {
		p.found[id] = nil
	}
	for _, actor := range actors {
		p.found[actor.Id] = personFromActor(actor)
	}
	return nil
}
