package main

import (
	"fmt"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// The recorded activities of a trail or list, and of the replies to it, change
// their visibility in the transaction that stores the record's own. Neither is
// left behind without the other, and nothing that follows a stored update runs
// for one that was rolled back.
func TestVisibilityChangeAndSnapshotsAreAtomic(t *testing.T) {
	for _, collection := range []string{"trails", "lists"} {
		for _, public := range []bool{false, true} {
			for _, failure := range []string{"snapshots", "record", "surrounding transaction", ""} {
				t.Run(fmt.Sprintf("%s/public=%v/failing %q", collection, public, failure), func(t *testing.T) {
					t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
					f := newRecordHooksFixture(t)
					f.bindHooks()
					user := f.save("users", map[string]any{"email": "alice@example.com", "username": "alice"})
					author, err := f.app.FindFirstRecordByData("activitypub_actors", "user", user.Id)
					if err != nil {
						t.Fatal(err)
					}

					iri := "https://example.com/api/v1/object/subject"
					record := f.save(collection, map[string]any{"name": "Subject", "author": author.Id, "public": !public, "iri": iri})
					snapshot := func(object map[string]any) *core.Record {
						return f.save("activitypub_activities", map[string]any{"type": "Create", "actor": author.GetString("iri"), "object": object, "hidden": public})
					}
					snapshots := []*core.Record{
						snapshot(map[string]any{"id": iri}),
						snapshot(map[string]any{"id": "https://example.com/api/v1/comment/reply", "inReplyTo": iri}),
					}
					activities := f.count("activitypub_activities")

					switch failure {
					case "snapshots":
						f.failUpdates("activitypub_activities")
					case "record":
						f.failUpdates(collection)
					}
					// PocketBase uploads files between this hook and the write.
					f.app.OnRecordUpdateExecute(collection).BindFunc(func(e *core.RecordEvent) error {
						if e.App.IsTransactional() != (failure == "surrounding transaction") {
							t.Error("the transaction was opened before the files were uploaded")
						}
						return e.Next()
					})
					succeeded := 0
					f.app.OnRecordAfterUpdateSuccess(collection).BindFunc(func(e *core.RecordEvent) error {
						if e.App.IsTransactional() {
							t.Error("the update's side effects ran inside the transaction")
						}
						succeeded++
						return e.Next()
					})

					fresh, err := f.app.FindRecordById(collection, record.Id)
					if err != nil {
						t.Fatal(err)
					}
					fresh.Set("public", public)
					if failure == "surrounding transaction" {
						err = f.app.RunInTransaction(func(txApp core.App) error {
							if err := txApp.SaveNoValidate(fresh); err != nil {
								t.Errorf("save in the surrounding transaction: %v", err)
							}
							return fmt.Errorf("rolled back")
						})
					} else {
						err = f.app.SaveNoValidate(fresh)
					}

					wantPublic, wantSucceeded := public, 1
					if failure != "" {
						wantPublic, wantSucceeded = !public, 0
					}
					if (err != nil) != (failure != "") {
						t.Errorf("save error = %v", err)
					}
					stored, err := f.app.FindRecordById(collection, record.Id)
					if err != nil {
						t.Fatal(err)
					}
					if got := stored.GetBool("public"); got != wantPublic {
						t.Errorf("public = %v, want %v", got, wantPublic)
					}
					for _, s := range snapshots {
						row, err := f.app.FindRecordById("activitypub_activities", s.Id)
						if err != nil {
							t.Fatal(err)
						}
						if got := row.GetBool("hidden"); got != !wantPublic {
							t.Errorf("snapshot %s: hidden = %v, want %v", row.GetString("object"), got, !wantPublic)
						}
					}
					if succeeded != wantSucceeded {
						t.Errorf("side effects ran %d times, want %d", succeeded, wantSucceeded)
					}
					// Going public announces an Update once it is stored.
					wantActivities := activities
					if public && failure == "" {
						wantActivities++
					}
					if got := f.count("activitypub_activities"); got != wantActivities {
						t.Errorf("%d activities recorded, want %d", got, wantActivities)
					}
				})
			}
		}
	}
}

func (f *recordHooksFixture) count(collection string) int64 {
	f.t.Helper()
	total, err := f.app.CountRecords(collection)
	if err != nil {
		f.t.Fatal(err)
	}
	return total
}

// failUpdates makes the database refuse every update of the collection's rows.
func (f *recordHooksFixture) failUpdates(collection string) {
	f.t.Helper()
	_, err := f.app.NonconcurrentDB().NewQuery(fmt.Sprintf(
		`CREATE TRIGGER refuse_%[1]s BEFORE UPDATE ON %[1]s BEGIN SELECT RAISE(ABORT, 'refused'); END`, collection,
	)).Execute()
	if err != nil {
		f.t.Fatal(err)
	}
}
