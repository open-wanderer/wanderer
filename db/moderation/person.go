package moderation

import (
	"database/sql"
	"errors"
	"strings"

	"pocketbase/hooks"

	"github.com/pocketbase/pocketbase/core"
)

// Person is an account as the review page names it. Handle is "@name" for an
// account of this server and "@name@host" for one of another server.
type Person struct {
	ID      string `json:"id"`
	Handle  string `json:"handle"`
	Host    string `json:"host"`
	IsLocal bool   `json:"is_local"`
}

func personFromActor(actor *core.Record) *Person {
	handle := hooks.ActorHandle(actor)
	at := strings.LastIndex(handle, "@")
	person := &Person{ID: actor.Id, Handle: handle, Host: handle[at+1:], IsLocal: actor.GetBool("is_local")}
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
