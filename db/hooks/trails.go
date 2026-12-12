package hooks

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"pocketbase/federation"
	"pocketbase/services/gpxfile"
	"pocketbase/util"
	"time"

	"github.com/go-ap/activitypub"
	pub "github.com/go-ap/activitypub"
	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase/core"
)

// shouldSavePolyline reports whether the after-success hook has to recompute
// the stored geometry. An API save already derived it in the request hook, from
// the very bytes being saved, so it is skipped there. Saves that never pass a
// request hook (federation ingest, the importer) carry no marker and recompute
// as before.
func shouldSavePolyline(record *core.Record, created bool) bool {
	if gpxfile.IsDerived(record) {
		return false
	}
	return created || record.GetString("gpx") != record.Original().GetString("gpx")
}

func CreateTrailHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record

		userActor, err := e.App.FindRecordById("activitypub_actors", record.GetString(("author")))
		if err != nil {
			return err
		}
		if shouldSavePolyline(record, true) {
			if err := util.SavePolyline(e.App, record); err != nil {
				log.Printf("failed to save polyline for trail %s: %v", record.Id, err)
			}
		}

		// add local iri
		origin := os.Getenv("ORIGIN")
		if origin == "" {
			return fmt.Errorf("ORIGIN not set")
		}
		if e.Record.GetString("iri") == "" {
			e.Record.Set("iri", fmt.Sprintf("%s/api/v1/trail/%s", origin, e.Record.Id))
			if err = e.App.UnsafeWithoutHooks().Save(e.Record); err != nil {
				return err
			}
		}

		if err := util.IndexTrails(e.App, []*core.Record{record}, client); err != nil {
			return err
		}

		err = e.Next()
		if err != nil {
			return err
		}

		if !userActor.GetBool("is_local") {
			// this happens if someone fetches a remote list
			// we create a stub list record for later reference
			// no need to create an activity for that
			return nil
		}

		ctx, err := util.GetSafeActorContext(nil, userActor)

		if err != nil {
			return err
		}

		err = federation.CreateTrailActivity(e.App, ctx, e.Record, activitypub.CreateType)
		if err != nil {
			return err
		}

		_, err = util.InsertIntoFeed(e.App, userActor.Id, userActor.Id, record.Id, util.TrailFeed)
		if err != nil {
			return err
		}

		return nil
	}
}

// SetTrailCompletedAtHandler keeps completed_at consistent for every trail
// write, including imports and other server-side writes that don't pass through
// the public API request hooks.
func SetTrailCompletedAtHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		setTrailCompletedAt(e.Record, time.Now())
		return e.Next()
	}
}

func setTrailCompletedAt(record *core.Record, now time.Time) {
	if !record.GetBool("completed") {
		record.Set("completed_at", "")
		return
	}

	if record.GetDateTime("completed_at").IsZero() {
		record.Set("completed_at", now.UTC())
	}
}

func UpdateTrailHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record
		userActor, err := e.App.FindRecordById("activitypub_actors", record.GetString(("author")))
		if err != nil {
			return err
		}

		if shouldSavePolyline(record, false) {
			if err := util.SavePolyline(e.App, record); err != nil {
				log.Printf("failed to save polyline for trail %s: %v", record.Id, err)
			}
		}

		// Before the search index: the record is stored either way, and a
		// failed index update must not leave a private trail's snapshots
		// listed. A later save would not catch up, Original() agrees by then.
		if userActor.GetBool("is_local") {
			if err := syncActivityVisibility(e); err != nil {
				return err
			}
		}

		err = util.UpdateTrail(e.App, record, userActor, client)
		if err != nil {
			return err
		}
		if !userActor.GetBool("is_local") {
			// this happens if someone fetches a remote trail
			// we create a stub trail record for later reference
			// no need to create an activity for that
			return e.Next()
		}

		err = e.Next()
		if err != nil {
			return err
		}

		ctx, err := util.GetSafeActorContext(nil, userActor)

		if err != nil {
			return err
		}

		err = federation.CreateTrailActivity(e.App, ctx, e.Record, pub.UpdateType)
		if err != nil {
			return err
		}

		return nil
	}
}

const trailDeleteRecipientsKey = "__delete_recipients"

// CollectTrailDeleteRecipientsHandler works out who has to be told before the
// trail is deleted, and keeps the list on the record for DeleteTrailHandler.
// The comments, summit logs, likes and shares that name those actors are
// cascaded away with the trail, so afterwards is too late.
func CollectTrailDeleteRecipientsHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		trail := e.Record
		audience, err := federation.TrailDeleteRecipients(e.App, trail, trail.GetBool("public"))
		if err != nil {
			e.App.Logger().Error(
				"could not collect recipients to announce trail deletion to",
				"trail", trail.Id, "error", err,
			)
			audience = federation.DeleteAudience{}
		}
		trail.Set(trailDeleteRecipientsKey, audience)
		return e.Next()
	}
}

func DeleteTrailHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record
		ctx, cancel := context.WithTimeout(e.Context, 5*time.Second)
		defer cancel()
		task, err := client.Index("trails").DeleteDocumentWithContext(ctx, record.Id, nil)
		if err != nil {
			e.App.Logger().Warn("trail deletion could not be queued in search index",
				"trail", record.Id, "error", err)
		} else {
			completed, err := client.WaitForTaskWithContext(ctx, task.TaskUID, 50*time.Millisecond)
			if err != nil {
				e.App.Logger().Warn("trail deletion not confirmed by search index",
					"trail", record.Id, "task", task.TaskUID, "error", err)
			} else if completed.Status != meilisearch.TaskStatusSucceeded {
				e.App.Logger().Error("search index failed to delete trail",
					"trail", record.Id, "task", task.TaskUID, "status", completed.Status)
			}
		}

		audience, _ := record.GetRaw(trailDeleteRecipientsKey).(federation.DeleteAudience)
		err = errors.Join(
			federation.CreateTrailDeleteActivity(e.App, record, audience),
			federation.StripObjectActivities(e.App, record.GetString("iri")),
		)
		if err != nil {
			return err
		}

		err = util.DeleteFromFeed(e.App, record.Id)
		if err != nil {
			return err
		}

		return e.Next()
	}
}
