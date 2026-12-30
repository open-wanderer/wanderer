package hooks

import (
	"context"
	"errors"
	"fmt"
	"os"
	"pocketbase/federation"
	"pocketbase/util"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase/core"
)

func CreateListHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record

		author, err := e.App.FindRecordById("activitypub_actors", record.GetString(("author")))
		if err != nil {
			return err
		}

		// add local iri
		origin := os.Getenv("ORIGIN")
		if origin == "" {
			return fmt.Errorf("ORIGIN not set")
		}
		if e.Record.GetString("iri") == "" {
			e.Record.Set("iri", fmt.Sprintf("%s/api/v1/list/%s", origin, e.Record.Id))
			if err = e.App.UnsafeWithoutHooks().Save(e.Record); err != nil {
				return err
			}
		}

		if err := util.IndexLists(e.App, []*core.Record{record}, client); err != nil {
			return err
		}

		err = e.Next()
		if err != nil {
			return err
		}

		if !author.GetBool("is_local") {
			// this happens if someone fetches a remote list
			// we create a stub list record for later reference
			// no need to create an activity for that
			return nil
		}

		err = federation.CreateListActivity(e.App, e.Record, pub.CreateType)
		if err != nil {
			return err
		}

		_, err = util.InsertIntoFeed(e.App, author.Id, author.Id, record.Id, util.ListFeed)
		if err != nil {
			return err
		}

		return nil
	}
}

func UpdateListHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record
		author, err := e.App.FindRecordById("activitypub_actors", record.GetString(("author")))
		if err != nil {
			return err
		}

		// Before the search index, as in UpdateTrailHandler.
		if author.GetBool("is_local") {
			if err := syncActivityVisibility(e); err != nil {
				return err
			}
		}

		err = util.UpdateList(e.App, record, author, client)
		if err != nil {
			return err
		}

		if !author.GetBool("is_local") {
			// this happens if someone fetches a remote list
			// we create a stub list record for later reference
			// no need to create an activity for that
			return e.Next()
		}

		err = e.Next()
		if err != nil {
			return err
		}

		err = federation.CreateListActivity(e.App, e.Record, pub.UpdateType)
		if err != nil {
			return err
		}

		return nil
	}
}

const listDeleteRecipientsKey = "__delete_recipients"

// CollectListDeleteRecipientsHandler is CollectTrailDeleteRecipientsHandler
// for a list: the shares naming its recipients are cascaded away with it.
func CollectListDeleteRecipientsHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		list := e.Record
		audience, err := federation.ListDeleteRecipients(e.App, list, list.GetBool("public"))
		if err != nil {
			e.App.Logger().Error(
				"could not collect recipients to announce list deletion to",
				"list", list.Id, "error", err,
			)
			audience = federation.DeleteAudience{}
		}
		list.Set(listDeleteRecipientsKey, audience)
		return e.Next()
	}
}

func DeleteListHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		record := e.Record
		ctx, cancel := context.WithTimeout(e.Context, 5*time.Second)
		defer cancel()
		task, err := client.Index("lists").DeleteDocumentWithContext(ctx, record.Id, nil)
		if err != nil {
			e.App.Logger().Warn("list deletion could not be queued in search index",
				"list", record.Id, "error", err)
		} else {
			completed, err := client.WaitForTaskWithContext(ctx, task.TaskUID, 50*time.Millisecond)
			if err != nil {
				e.App.Logger().Warn("list deletion not confirmed by search index",
					"list", record.Id, "task", task.TaskUID, "error", err)
			} else if completed.Status != meilisearch.TaskStatusSucceeded {
				e.App.Logger().Error("search index failed to delete list",
					"list", record.Id, "task", task.TaskUID, "status", completed.Status)
			}
		}

		audience, _ := record.GetRaw(listDeleteRecipientsKey).(federation.DeleteAudience)
		err = errors.Join(
			federation.CreateListDeleteActivity(e.App, record, audience),
			federation.StripObjectActivities(e.App, record.GetString("iri")),
		)
		if err != nil {
			return err
		}

		err = util.DeleteFromFeed(e.App, record.Id, util.ListFeed)
		if err != nil {
			return err
		}

		return e.Next()
	}
}
