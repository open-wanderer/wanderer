package suspension

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"pocketbase/util"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

const (
	// removalTimeout bounds everything the removal of one actor's documents
	// sends, so a search server that does not answer can't hold up a moderator.
	removalTimeout = 5 * time.Second
	// restorePageSize is the number of records one page of restoring writes.
	restorePageSize = 100
	// sweepPageSize is the number of hidden actors one sweep request names.
	sweepPageSize = 500
	// sweepRequestTimeout bounds one request of a sweep.
	sweepRequestTimeout = time.Minute
	// restoreRequestTimeout bounds the write of one page of restoring.
	restoreRequestTimeout = time.Minute
)

// searchGuard orders what changes the documents of hidden actors: the removal,
// the sweep and every page of restoring. A page checks the state of its actor
// and writes while it holds the guard, so a removal that follows a new
// suspension can't run ahead of a page that still sees the old state.
type searchGuard chan struct{}

var guard = make(searchGuard, 1)

func (g searchGuard) acquire(ctx context.Context) bool {
	select {
	case g <- struct{}{}:
		return true
	case <-ctx.Done():
		return false
	}
}

func (g searchGuard) release() { <-g }

// background tracks the goroutines that restore documents.
var background sync.WaitGroup

// WaitForIndexing waits until every restoring and re-indexing that a change
// started has finished.
func WaitForIndexing() { background.Wait() }

// updateSearch follows a change of the hidden state of an actor in the search
// indexes. Nothing here returns an error: the removal is sent once and left to
// the sweep when it fails, and restoring is repeated by the nightly repair.
func updateSearch(app core.App, client meilisearch.ServiceManager, actorID string, hidden bool) {
	if hidden {
		removeDocuments(app, client, actorID)
		goBackground(app, actorID, "re-index lists that held its trails", func() error {
			return reindexListsWithTrailsOf(app, client, actorID)
		})
		return
	}
	goBackground(app, actorID, "restore documents", func() error {
		return restoreDocuments(app, client, actorID)
	})
	goBackground(app, actorID, "re-index lists that hold its trails", func() error {
		return reindexListsWithTrailsOf(app, client, actorID)
	})
}

func goBackground(app core.App, actorID, what string, work func() error) {
	background.Add(1)
	go func() {
		defer background.Done()
		defer func() {
			if r := recover(); r != nil {
				app.Logger().Error(fmt.Sprintf("Search: %s for actor %s panicked: %v", what, actorID, r))
			}
		}()
		if err := work(); err != nil {
			app.Logger().Error(fmt.Sprintf("Search: unable to %s for actor %s: %v", what, actorID, err))
		}
	}()
}

// idFilter selects the documents whose field is one of the ids. Ids are
// alphanumeric; anything else is dropped rather than quoted. The filter is
// empty when no id is left.
func idFilter(field string, ids []string) string {
	quoted := make([]string, 0, len(ids))
	for _, id := range ids {
		if id != "" && strings.IndexFunc(id, func(r rune) bool {
			return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '_' || r == '-')
		}) < 0 {
			quoted = append(quoted, `"`+id+`"`)
		}
	}
	if len(quoted) == 0 {
		return ""
	}
	return field + " IN [" + strings.Join(quoted, ", ") + "]"
}

// removeDocuments deletes the trails, lists and the profile of an actor from
// the indexes: one request each, five seconds for all of them. A request that
// fails is logged and left to the sweep.
func removeDocuments(app core.App, client meilisearch.ServiceManager, actorID string) {
	ctx, cancel := context.WithTimeout(context.Background(), removalTimeout)
	defer cancel()
	if !guard.acquire(ctx) {
		app.Logger().Warn("Search: documents of actor " + actorID + " were not removed because the index was busy; the sweep removes them")
		return
	}
	defer guard.release()

	filter := idFilter("author", []string{actorID})
	if filter == "" {
		return
	}
	for _, index := range []string{"trails", "lists"} {
		if _, err := client.Index(index).DeleteDocumentsByFilterWithContext(ctx, filter, nil); err != nil {
			app.Logger().Warn(fmt.Sprintf("Search: unable to remove %s of actor %s; the sweep removes them: %v", index, actorID, err))
		}
	}
	if _, err := client.Index("actors").DeleteDocumentWithContext(ctx, actorID, nil); err != nil {
		app.Logger().Warn(fmt.Sprintf("Search: unable to remove the profile of actor %s; the sweep removes it: %v", actorID, err))
	}
}

// restoreDocuments writes the documents of an actor that is visible again: the
// profile, then its trails and lists in pages. Each page looks the state up
// again under the guard, so a suspension that follows stops it.
func restoreDocuments(app core.App, client meilisearch.ServiceManager, actorID string) error {
	var errs []error
	step := func(write func(ctx context.Context) error) bool {
		ctx, cancel := context.WithTimeout(context.Background(), restoreRequestTimeout)
		defer cancel()
		guard <- struct{}{}
		defer guard.release()
		hidden, err := util.ActorHiddenByID(app, actorID)
		if err != nil {
			errs = append(errs, err)
			return false
		}
		if hidden {
			return false
		}
		if err := write(ctx); err != nil {
			errs = append(errs, err)
		}
		return true
	}

	if !step(func(ctx context.Context) error {
		actor, err := app.FindRecordById("activitypub_actors", actorID)
		if err != nil {
			return err
		}
		if util.IsInstanceActor(actor) {
			return nil
		}
		return util.IndexActors(app, []*core.Record{actor}, client)
	}) {
		return errors.Join(errs...)
	}

	for _, source := range []struct {
		collection, index string
		documents         func(core.App, []*core.Record) ([]map[string]any, []error)
	}{
		{"trails", "trails", util.TrailSearchDocuments},
		{"lists", "lists", util.ListSearchDocuments},
	} {
		last := ""
		for {
			var ids []string
			err := app.DB().Select("id").From(source.collection).
				Where(dbx.HashExp{"author": actorID}).AndWhere(dbx.NewExp("id > {:last}", dbx.Params{"last": last})).
				OrderBy("id ASC").Limit(restorePageSize).Column(&ids)
			if err != nil {
				return errors.Join(append(errs, err)...)
			}
			if len(ids) == 0 {
				break
			}
			last = ids[len(ids)-1]
			if !step(func(ctx context.Context) error {
				return writePage(ctx, app, client, source.collection, source.index, ids, source.documents)
			}) {
				return errors.Join(errs...)
			}
		}
	}
	return errors.Join(errs...)
}

// writePage writes the documents of the records with the given ids. A record
// whose document can't be built is logged and left out.
func writePage(ctx context.Context, app core.App, client meilisearch.ServiceManager, collection, index string, ids []string,
	build func(core.App, []*core.Record) ([]map[string]any, []error)) error {
	records, err := app.FindRecordsByIds(collection, ids)
	if err != nil {
		return err
	}
	built, errs := build(app, records)
	documents := make([]map[string]any, 0, len(records))
	for i, r := range records {
		if errs[i] != nil {
			app.Logger().Warn(fmt.Sprintf("Search: unable to index %s %s: %v", collection, r.Id, errs[i]))
			continue
		}
		documents = append(documents, built[i])
	}
	if len(documents) == 0 {
		return nil
	}
	_, err = client.Index(index).AddDocumentsWithContext(ctx, documents, util.SearchWriteOptions)
	return err
}

// reindexListsWithTrailsOf writes the documents of the lists of other authors
// that contain a trail of the actor again: their totals count the trails of an
// actor while it is visible and leave them out while it is hidden.
func reindexListsWithTrailsOf(app core.App, client meilisearch.ServiceManager, actorID string) error {
	last := ""
	for {
		lists, err := app.FindRecordsByFilter("lists", "trails.author ?= {:actor} && author != {:actor} && id > {:last}",
			"id", restorePageSize, 0, dbx.Params{"actor": actorID, "last": last})
		if err != nil {
			return err
		}
		if len(lists) == 0 {
			return nil
		}
		last = lists[len(lists)-1].Id
		if err := util.IndexLists(app, lists, client); err != nil {
			return err
		}
	}
}

// SweepSearch removes the documents of hidden actors that are still in the
// indexes: what an unanswered request, a crash between the commit and the
// removal, or a write that was on its way left behind. It keeps no state and
// asks before it deletes, so a sweep that finds nothing adds nothing to the
// queue of the search server, and it sends no request when nobody is hidden.
func SweepSearch(app core.App, client meilisearch.ServiceManager) error {
	guard <- struct{}{}
	defer guard.release()

	var hidden []string
	if err := app.DB().NewQuery("SELECT id FROM activitypub_actors WHERE id IN (" + util.HiddenActorsSQL + ") ORDER BY id").
		Column(&hidden); err != nil {
		return err
	}

	var errs []error
	for start := 0; start < len(hidden); start += sweepPageSize {
		page := hidden[start:min(start+sweepPageSize, len(hidden))]
		for _, index := range []struct{ name, field string }{{"trails", "author"}, {"lists", "author"}, {"actors", "id"}} {
			if err := sweepIndex(client, index.name, idFilter(index.field, page)); err != nil {
				errs = append(errs, fmt.Errorf("sweep %s: %w", index.name, err))
			}
		}
	}
	return errors.Join(errs...)
}

// sweepIndex deletes the documents a filter selects, when there are any.
func sweepIndex(client meilisearch.ServiceManager, index, filter string) error {
	if filter == "" {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), sweepRequestTimeout)
	defer cancel()
	var found meilisearch.DocumentsResult
	err := client.Index(index).GetDocumentsWithContext(ctx, &meilisearch.DocumentsQuery{
		Fields: []string{"id"}, Filter: filter, Limit: 1,
	}, &found)
	if indexNotFound(err) {
		return nil
	}
	if err != nil {
		return err
	}
	if found.Total == 0 && len(found.Results) == 0 {
		return nil
	}
	_, err = client.Index(index).DeleteDocumentsByFilterWithContext(ctx, filter, nil)
	return err
}

func indexNotFound(err error) bool {
	var apiError *meilisearch.Error
	return errors.As(err, &apiError) && apiError.MeilisearchApiError.Code == "index_not_found"
}
