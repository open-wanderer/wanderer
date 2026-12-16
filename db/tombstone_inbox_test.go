package main

import (
	"errors"
	"testing"

	"pocketbase/federation"
	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/pocketbase/core"
)

type tombstoneInboxWorld struct {
	f      *trailMentionInboxFixture
	owner  *core.Record
	sender *core.Record
	trail  *core.Record
}

func newTombstoneInboxWorld(t *testing.T) *tombstoneInboxWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	f := newTrailMentionInboxFixture(t)
	owner := f.actor(t, "owner", true)
	sender := f.actor(t, "sender", false)
	(&recordHooksFixture{t: t, app: f.app}).bindHooks()
	trail := saveInboundRecord(t, f.app, "trails", map[string]any{
		"name": "Open trail", "author": owner.Id, "public": true,
		"iri": "https://example.com/api/v1/trail/open",
	})
	return &tombstoneInboxWorld{f: f, owner: owner, sender: sender, trail: trail}
}

func (w *tombstoneInboxWorld) lock(t *testing.T, kind, iri string) {
	t.Helper()
	saveInboundRecord(t, w.f.app, "tombstones", map[string]any{"iri": iri, "kind": kind, "author_iri": w.sender.GetString("iri")})
}

func (w *tombstoneInboxWorld) unlock(t *testing.T, iri string) {
	t.Helper()
	row, err := w.f.app.FindFirstRecordByData("tombstones", "iri", iri)
	if err != nil {
		t.Fatal(err)
	}
	if err := w.f.app.Delete(row); err != nil {
		t.Fatal(err)
	}
}

func (w *tombstoneInboxWorld) count(t *testing.T, collection string) int {
	t.Helper()
	rows, err := w.f.app.FindAllRecords(collection)
	if err != nil {
		t.Fatal(err)
	}
	return len(rows)
}

func (w *tombstoneInboxWorld) stored(collection, iri string) bool {
	_, err := w.f.app.FindFirstRecordByData(collection, "iri", iri)
	return err == nil
}

type tombstoneKind struct {
	name       string
	collection string
	kind       string
	iri        func(id string) string
	object     func(w *tombstoneInboxWorld, iri string) *pub.Object
}

func tombstoneKinds() []tombstoneKind {
	text := func(s string) pub.NaturalLanguageValues {
		return pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, s))
	}
	place := func() *pub.Place { return &pub.Place{Type: pub.PlaceType} }
	return []tombstoneKind{
		{"trail", "trails", "trail",
			func(id string) string { return "https://remote.example/api/v1/trail/" + id },
			func(w *tombstoneInboxWorld, iri string) *pub.Object {
				return &pub.Object{ID: pub.IRI(iri), Type: pub.NoteType, Name: text("Remote trail"), Content: text("Description"),
					AttributedTo: pub.IRI(w.sender.GetString("iri")), Location: place(), To: pub.ItemCollection{pub.PublicNS}}
			}},
		{"list", "lists", "list",
			func(id string) string { return "https://remote.example/api/v1/list/" + id },
			func(w *tombstoneInboxWorld, iri string) *pub.Object {
				return &pub.Object{ID: pub.IRI(iri), Type: pub.NoteType, Name: text("Remote list"), Content: text("Description"),
					AttributedTo: pub.IRI(w.sender.GetString("iri")), Location: place(), Tag: pub.ItemCollection{}, To: pub.ItemCollection{pub.PublicNS}}
			}},
		{"comment", "comments", "comment",
			func(id string) string { return "https://remote.example/api/v1/comment/" + id },
			func(w *tombstoneInboxWorld, iri string) *pub.Object {
				return &pub.Object{ID: pub.IRI(iri), Type: pub.NoteType, Content: text("A reply"), InReplyTo: pub.IRI(w.trail.GetString("iri")),
					AttributedTo: pub.IRI(w.sender.GetString("iri")), To: pub.ItemCollection{pub.PublicNS}}
			}},
		{"summit log", "summit_logs", "summit_log",
			func(id string) string { return "https://remote.example/api/v1/summit-log/" + id },
			func(w *tombstoneInboxWorld, iri string) *pub.Object {
				return &pub.Object{ID: pub.IRI(iri), Type: pub.NoteType, Content: text("A summit"), InReplyTo: pub.IRI(w.trail.GetString("iri")),
					AttributedTo: pub.IRI(w.sender.GetString("iri")), To: pub.ItemCollection{pub.PublicNS}}
			}},
	}
}

func (w *tombstoneInboxWorld) deliver(typ pub.ActivityVocabularyType, object *pub.Object) error {
	activity := pub.Activity{ID: pub.IRI(object.ID.String() + "#activity-" + string(typ)), Type: typ,
		Actor: pub.IRI(w.sender.GetString("iri")), Object: object, To: pub.ItemCollection{pub.PublicNS}}
	if typ == pub.AnnounceType {
		activity.To = pub.ItemCollection{pub.IRI(w.owner.GetString("iri"))}
	}
	return federation.ProcessInboxActivity(w.f.app, w.sender, w.owner, activity)
}

// A locked address is answered like any accepted message and leaves no record,
// no feed row and no notification; an object with a free address of the same
// kind is stored.
func TestTombstoneInbox(t *testing.T) {
	for _, k := range tombstoneKinds() {
		for _, typ := range []pub.ActivityVocabularyType{pub.CreateType, pub.UpdateType} {
			t.Run(k.name+" "+string(typ), func(t *testing.T) {
				w := newTombstoneInboxWorld(t)
				locked, free := k.iri("locked"), k.iri("free")
				w.lock(t, k.kind, locked)
				feed, notifications := w.count(t, "feed"), w.count(t, "notifications")

				if err := w.deliver(typ, k.object(w, locked)); err != nil {
					t.Fatalf("locked %s: %v, want nil", k.name, err)
				}
				if w.stored(k.collection, locked) {
					t.Fatalf("locked %s was stored", k.name)
				}
				if got := w.count(t, "feed"); got != feed {
					t.Fatalf("feed rows %d, want %d", got, feed)
				}
				if got := w.count(t, "notifications"); got != notifications {
					t.Fatalf("notifications %d, want %d", got, notifications)
				}

				if err := w.deliver(typ, k.object(w, free)); err != nil {
					t.Fatalf("free %s: %v", k.name, err)
				}
				if !w.stored(k.collection, free) {
					t.Fatalf("free %s was not stored", k.name)
				}
			})
		}
	}

	for _, k := range tombstoneKinds()[:2] {
		t.Run(k.name+" Announce", func(t *testing.T) {
			w := newTombstoneInboxWorld(t)
			locked, free := k.iri("locked"), k.iri("free")
			w.lock(t, k.kind, locked)
			notifications := w.count(t, "notifications")

			if err := w.deliver(pub.AnnounceType, k.object(w, locked)); err != nil {
				t.Fatalf("locked %s: %v, want nil", k.name, err)
			}
			if w.stored(k.collection, locked) {
				t.Fatalf("locked %s was stored", k.name)
			}
			if got := w.count(t, "notifications"); got != notifications {
				t.Fatalf("notifications %d, want %d", got, notifications)
			}

			if err := w.deliver(pub.AnnounceType, k.object(w, free)); err != nil {
				t.Fatalf("free %s: %v", k.name, err)
			}
			if !w.stored(k.collection, free) {
				t.Fatalf("free %s was not stored", k.name)
			}
		})
	}

	t.Run("update of a copy that is still stored", func(t *testing.T) {
		w := newTombstoneInboxWorld(t)
		iri := "https://remote.example/api/v1/trail/stray"
		saveInboundRecord(t, w.f.app, "trails", map[string]any{"name": "Before", "author": w.sender.Id, "public": false, "needs_full_sync": false, "iri": iri})
		w.lock(t, "trail", iri)

		object := tombstoneKinds()[0].object(w, iri)
		object.Name = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "After"))
		if err := w.deliver(pub.UpdateType, object); err != nil {
			t.Fatal(err)
		}
		stray, err := w.f.app.FindFirstRecordByData("trails", "iri", iri)
		if err != nil {
			t.Fatal(err)
		}
		if stray.GetBool("public") || stray.GetBool("needs_full_sync") {
			t.Fatalf("the Update changed a locked trail: public=%v needs_full_sync=%v", stray.GetBool("public"), stray.GetBool("needs_full_sync"))
		}
	})

	t.Run("reply to a locked trail", func(t *testing.T) {
		for _, k := range tombstoneKinds()[2:] {
			w := newTombstoneInboxWorld(t)
			trailIRI := "https://remote.example/api/v1/trail/gone"
			w.lock(t, "trail", trailIRI)
			object := k.object(w, k.iri("reply"))
			object.InReplyTo = pub.IRI(trailIRI)
			trails := w.count(t, "trails")

			// An unreachable origin would turn a fetch into an error.
			if err := w.deliver(pub.CreateType, object); err != nil {
				t.Fatalf("%s: %v, want nil", k.name, err)
			}
			if w.stored(k.collection, k.iri("reply")) || w.stored("trails", trailIRI) || w.count(t, "trails") != trails {
				t.Fatalf("%s: a reply to a locked trail stored something", k.name)
			}
		}
	})

	t.Run("the author's Delete leaves the lock", func(t *testing.T) {
		for _, k := range tombstoneKinds() {
			w := newTombstoneInboxWorld(t)
			iri := k.iri("locked")
			w.lock(t, k.kind, iri)
			activity := pub.Activity{ID: pub.IRI(iri + "#delete"), Type: pub.DeleteType,
				Actor: pub.IRI(w.sender.GetString("iri")), Object: pub.IRI(iri), To: pub.ItemCollection{pub.PublicNS}}
			if err := federation.ProcessInboxActivity(w.f.app, w.sender, w.owner, activity); err != nil {
				t.Fatalf("%s: Delete of a locked object: %v, want nil", k.name, err)
			}
			if _, err := w.f.app.FindFirstRecordByData("tombstones", "iri", iri); err != nil {
				t.Fatalf("%s: the lock is gone after the Delete: %v", k.name, err)
			}
			// Handed over directly: a Create that follows a Delete closely is also
			// dropped by the ordering of the inbox, which is not what is tested.
			create := pub.Activity{ID: pub.IRI(iri + "#create"), Type: pub.CreateType,
				Actor: pub.IRI(w.sender.GetString("iri")), Object: k.object(w, iri), To: pub.ItemCollection{pub.PublicNS}}
			if err := federation.ProcessCreateOrUpdateActivity(w.f.app, w.sender, w.owner, create); err != nil && !errors.Is(err, util.ErrTombstoned) {
				t.Fatalf("%s: Create after the Delete: %v", k.name, err)
			}
			if w.stored(k.collection, iri) {
				t.Fatalf("%s: the object came back after the Delete", k.name)
			}
		}
	})

	t.Run("an object returns after the lock is removed", func(t *testing.T) {
		for _, k := range tombstoneKinds() {
			w := newTombstoneInboxWorld(t)
			iri := k.iri("again")
			w.lock(t, k.kind, iri)
			if err := w.deliver(pub.CreateType, k.object(w, iri)); err != nil || w.stored(k.collection, iri) {
				t.Fatalf("%s: locked: err=%v stored=%v", k.name, err, w.stored(k.collection, iri))
			}
			w.unlock(t, iri)
			if err := w.deliver(pub.CreateType, k.object(w, iri)); err != nil {
				t.Fatalf("%s: after the lock was removed: %v", k.name, err)
			}
			if !w.stored(k.collection, iri) {
				t.Fatalf("%s: not stored after the lock was removed", k.name)
			}
		}
	})
}

// Whatever path creates a record, a locked address is refused, with an error
// that callers skipping invalid children recognise.
func TestTombstoneBackstop(t *testing.T) {
	values := func(collection, iri string, w *tombstoneInboxWorld) map[string]any {
		v := map[string]any{"author": w.sender.Id, "iri": iri}
		switch collection {
		case "trails", "lists":
			v["name"] = "Name"
		default:
			v["text"] = "Text"
			v["trail"] = w.trail.Id
		}
		return v
	}
	create := func(w *tombstoneInboxWorld, collection string, v map[string]any, validate bool) error {
		col, err := w.f.app.FindCollectionByNameOrId(collection)
		if err != nil {
			t.Fatal(err)
		}
		record := core.NewRecord(col)
		record.Load(v)
		if validate {
			return w.f.app.Save(record)
		}
		return w.f.app.SaveNoValidate(record)
	}

	for _, k := range tombstoneKinds() {
		t.Run(k.name, func(t *testing.T) {
			w := newTombstoneInboxWorld(t)
			locked := k.iri("locked")
			w.lock(t, k.kind, locked)

			for _, validate := range []bool{true, false} {
				err := create(w, k.collection, values(k.collection, locked, w), validate)
				if !errors.Is(err, util.ErrTombstoned) {
					t.Fatalf("validate=%v: err=%v, want ErrTombstoned", validate, err)
				}
				var invalid validation.Errors
				if !errors.As(err, &invalid) {
					t.Fatalf("validate=%v: the error carries no validation errors", validate)
				}
			}
			if w.stored(k.collection, locked) {
				t.Fatal("a locked record was stored")
			}

			if err := create(w, k.collection, values(k.collection, k.iri("free"), w), false); err != nil {
				t.Fatalf("another address: %v", err)
			}
			empty := values(k.collection, "", w)
			if err := create(w, k.collection, empty, false); err != nil {
				t.Fatalf("empty address: %v", err)
			}
			local := "https://example.com/api/v1/" + k.kind + "/mine"
			if err := create(w, k.collection, values(k.collection, local, w), false); err != nil {
				t.Fatalf("address of this server: %v", err)
			}
		})
	}

	t.Run("unreadable lock table", func(t *testing.T) {
		w := newTombstoneInboxWorld(t)
		if _, err := w.f.app.DB().NewQuery("ALTER TABLE tombstones RENAME TO tombstones_moved").Execute(); err != nil {
			t.Fatal(err)
		}
		err := create(w, "comments", values("comments", "https://remote.example/api/v1/comment/x", w), false)
		if err == nil || errors.Is(err, util.ErrTombstoned) {
			t.Fatalf("a record with a remote address: err=%v, want a refusal by the failed lookup", err)
		}
		if err := create(w, "comments", values("comments", "", w), false); err != nil {
			t.Fatalf("a record without an address: %v", err)
		}
		if err := create(w, "comments", values("comments", "https://example.com/api/v1/comment/mine", w), false); err != nil {
			t.Fatalf("a record of this server: %v", err)
		}
	})
}
