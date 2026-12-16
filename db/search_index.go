package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/util"
)

// searchIndexVersionsFile records, per index, the document version the last
// complete rebuild was made from and the Meilisearch index it went into.
const searchIndexVersionsFile = "meilisearch_index_versions.json"

// searchIndexState is what searchIndexVersionsFile records for one index.
// CreatedAt identifies the Meilisearch index: one recreated after its data was
// wiped gets a new creation time, even when live writes have already put a
// few documents into it.
type searchIndexState struct {
	Version   int    `json:"version"`
	CreatedAt string `json:"created_at"`
}

// searchRepairTaskTimeout bounds the wait for one repair batch. A batch that
// waits this long sits behind a backlog, and the repair gives up on the index
// for the night instead of waiting the same again per batch.
var searchRepairTaskTimeout = 5 * time.Minute

// searchTaskCancelTimeout bounds the wait for a startup cancel.
var searchTaskCancelTimeout = 30 * time.Second

const (
	// searchRepairIDPageSize is how many document ids the orphan scan reads
	// from Meilisearch per request.
	searchRepairIDPageSize = 10000
)

// searchQueueDrainTimeout and searchQueuePollInterval bound how long the
// repair waits for an index's queued document tasks before skipping it. A
// live write clears in milliseconds; only a backlog makes the repair skip.
var (
	searchQueueDrainTimeout = 10 * time.Minute
	searchQueuePollInterval = 5 * time.Second
)

var pendingSearchTaskStatuses = []meilisearch.TaskStatus{
	meilisearch.TaskStatusEnqueued,
	meilisearch.TaskStatusProcessing,
}

// documentSearchTaskTypes limits the queued-task check and the cancel to
// document writes. initMeilisearchConfig queues a settings update on every
// start, which must not be canceled.
var documentSearchTaskTypes = []meilisearch.TaskType{
	meilisearch.TaskTypeDocumentAdditionOrUpdate,
	meilisearch.TaskTypeDocumentDeletion,
}

// searchIndexLock keeps the startup rebuild and the nightly repair from
// writing the same indexes at the same time.
var searchIndexLock sync.Mutex

type searchIndexSource struct {
	index      string
	collection string
	pageLabel  string
	pageSize   int64
	// documents builds the documents of a page of records; documents[i] is
	// nil when errs[i] says why record i could not be indexed.
	documents func(records []*core.Record) (documents []map[string]any, errs []error)
	// repairFields limits the nightly comparison to these fields; nil
	// compares the whole document.
	repairFields []string
	// skip leaves out records that are never searchable, without logging
	// them as failures.
	skip func(*core.Record) bool
	// searchable selects, in SQL, the records skip keeps; the orphan scan
	// uses it to remove documents of skipped records without loading them.
	searchable dbx.Expression
}

func searchIndexSources(app core.App) []searchIndexSource {
	return []searchIndexSource{
		{
			index: "trails", collection: "trails", pageLabel: "trails", pageSize: 100,
			documents: func(records []*core.Record) ([]map[string]any, []error) {
				return util.TrailSearchDocuments(app, records)
			},
			// The documents of a page expand the author, so the state of a
			// page of authors is read once.
			skip:       func(r *core.Record) bool { return util.ActorHidden(r.ExpandedOne("author")) },
			searchable: dbx.NewExp("COALESCE(author, '') NOT IN (" + util.HiddenActorsSQL + ")"),
		},
		{
			index: "lists", collection: "lists", pageLabel: "list", pageSize: 100,
			documents: func(records []*core.Record) ([]map[string]any, []error) {
				return util.ListSearchDocuments(app, records)
			},
			skip:       func(r *core.Record) bool { return util.ActorHidden(r.ExpandedOne("author")) },
			searchable: dbx.NewExp("COALESCE(author, '') NOT IN (" + util.HiddenActorsSQL + ")"),
		},
		{
			// Actor documents hold only the actor's own fields, so they do
			// not drift when other records change. A failed write is the
			// only way one goes stale, and a stale name is the one change
			// that does not repair itself: profiles are opened by handle,
			// and opening one refetches the actor and rewrites its document.
			// Actor documents are a few hundred bytes each, so they go in
			// larger batches to keep the number of queued tasks down.
			index: "actors", collection: "activitypub_actors", pageLabel: "actor", pageSize: 1000,
			documents:    util.ActorSearchDocuments,
			repairFields: []string{"preferred_username"},
			// The instance actor federates the instance, it is not a profile,
			// and a hidden actor is not listed.
			skip:       func(r *core.Record) bool { return util.IsInstanceActor(r) || util.ActorHidden(r) },
			searchable: dbx.NewExp("actor_type IS NOT 'instance' AND id NOT IN (" + util.HiddenActorsSQL + ")"),
		},
	}
}

// initMeilisearchDocuments rebuilds each search index that was built from an
// older document version, or never completely, or was recreated or emptied in
// Meilisearch since. Every other index is left as it is: rebuilding the actors index of an instance that has
// cached hundreds of thousands of remote actors keeps Meilisearch's single
// task queue busy for hours, and the nightly repair keeps the contents
// current.
//
// It returns the indexes it rebuilt.
func initMeilisearchDocuments(app core.App, client meilisearch.ServiceManager) ([]string, error) {
	searchIndexLock.Lock()
	defer searchIndexLock.Unlock()

	// Meilisearch may start after this server; give it a while before
	// leaving the indexes to the nightly repair.
	waitForSearch(app, client)

	built := readSearchIndexVersions(app)
	var rebuilt []string
	var errs []error
	for _, source := range searchIndexSources(app) {
		version := util.SearchDocumentVersions[source.index]
		state, ok := built[source.index]
		reason := "no complete rebuild is recorded"
		if ok && state.Version != version {
			reason = "its documents were built from an older version"
		}
		if ok && state.Version == version {
			stale, err := searchIndexStale(app, client, source, state)
			if err != nil {
				// Meilisearch may not be up yet. Rebuilding now would fail
				// too, and the nightly repair covers the index meanwhile.
				app.Logger().Warn(fmt.Sprintf("Unable to check search index %s, leaving it for the nightly repair: %v", source.index, err))
				continue
			}
			if stale == "" {
				app.Logger().Info(fmt.Sprintf("Search index %s is current, skipping rebuild", source.index))
				continue
			}
			reason = stale
		}

		app.Logger().Info(fmt.Sprintf("Rebuilding search index %s: %s", source.index, reason))
		complete, err := rebuildSearchIndex(app, client, source, func() {
			// Drop the entry once the index is cleared, so a start that
			// interrupts the rebuild rebuilds again instead of keeping a
			// half-filled index.
			delete(built, source.index)
			if err := writeSearchIndexVersions(app, built); err != nil {
				app.Logger().Warn(fmt.Sprintf("Unable to record search index versions: %v", err))
			}
		})
		if err != nil {
			errs = append(errs, fmt.Errorf("rebuild search index %s: %w", source.index, err))
			continue
		}
		rebuilt = append(rebuilt, source.index)
		if !complete {
			continue
		}
		createdAt, err := searchIndexCreatedAt(client, source.index)
		if err != nil {
			app.Logger().Warn(fmt.Sprintf("Unable to read search index %s, it will be rebuilt on the next start: %v", source.index, err))
			continue
		}
		built[source.index] = searchIndexState{Version: version, CreatedAt: createdAt}
		if err := writeSearchIndexVersions(app, built); err != nil {
			app.Logger().Warn(fmt.Sprintf("Unable to record search index versions: %v", err))
		}
	}

	return rebuilt, errors.Join(errs...)
}

// searchStartupWait bounds how long startup waits for Meilisearch to come up.
var searchStartupWait = 5 * time.Minute

// waitForSearch waits, with growing pauses, until Meilisearch answers, and
// reports whether it did within searchStartupWait.
func waitForSearch(app core.App, client meilisearch.ServiceManager) bool {
	deadline := time.Now().Add(searchStartupWait)
	pause := time.Second
	for !client.IsHealthy() {
		if time.Now().Add(pause).After(deadline) {
			app.Logger().Error(fmt.Sprintf("Meilisearch did not answer within %s; the search indexes are left to the nightly repair", searchStartupWait))
			return false
		}
		app.Logger().Warn(fmt.Sprintf("Meilisearch is not answering yet, retrying in %s", pause))
		time.Sleep(pause)
		pause = min(pause*2, 30*time.Second)
	}
	return true
}

// repairRebuiltSearchIndexes runs the repair for the trail and list indexes
// a start rebuilt. A rebuild writes pages built from the database without
// checking them again, so a live edit queued between reading a page and
// writing it is overwritten, which for one could keep a trail just made
// private searchable. The repair waits for the rebuild to be processed and
// brings such documents back in line. Actor documents hold nothing private
// and are left to the nightly repair, as repairing a large actors index takes
// long.
func repairRebuiltSearchIndexes(app core.App, client meilisearch.ServiceManager, rebuilt []string) error {
	searchIndexLock.Lock()
	defer searchIndexLock.Unlock()

	var errs []error
	for _, source := range searchIndexSources(app) {
		if source.index == "actors" || !slices.Contains(rebuilt, source.index) {
			continue
		}
		if err := repairSearchIndex(app, client, source); err != nil {
			errs = append(errs, fmt.Errorf("repair rebuilt search index %s: %w", source.index, err))
		}
	}
	return errors.Join(errs...)
}

// searchIndexStale reports why an index built from the current document
// version has to be rebuilt anyway, or "" when it does not: Meilisearch
// recreated it, as after its data was wiped, or it holds no documents although
// its collection has records.
func searchIndexStale(app core.App, client meilisearch.ServiceManager, source searchIndexSource, state searchIndexState) (string, error) {
	createdAt, err := searchIndexCreatedAt(client, source.index)
	if searchIndexNotFound(err) {
		return "the index does not exist", nil
	}
	if err != nil {
		return "", err
	}
	if createdAt != state.CreatedAt {
		return "Meilisearch recreated the index", nil
	}

	stats, err := client.Index(source.index).GetStats()
	if err != nil {
		return "", err
	}
	if stats.NumberOfDocuments > 0 {
		return "", nil
	}
	records, err := app.CountRecords(source.collection)
	if err != nil {
		return "", err
	}
	if records > 0 {
		return "the index is empty", nil
	}
	return "", nil
}

func searchIndexCreatedAt(client meilisearch.ServiceManager, index string) (string, error) {
	info, err := client.GetIndex(index)
	if err != nil {
		return "", err
	}
	return info.CreatedAt.UTC().Format(time.RFC3339Nano), nil
}

// rebuildSearchIndex replaces every document of an index, calling cleared
// once the old documents are gone. It reports the rebuild complete only when
// Meilisearch accepted every page into its queue; a page it rejects while
// processing, and a record that cannot be turned into a document, are left
// to the nightly repair. Waiting for each page here would hold up the start
// for as long as the actors rebuild takes.
func rebuildSearchIndex(app core.App, client meilisearch.ServiceManager, source searchIndexSource, cleared func()) (bool, error) {
	// The index may be missing, as when Meilisearch came up after this
	// server's config step.
	if err := ensureSearchIndex(client, source.index, searchIndexSettings()[source.index]); err != nil {
		return false, err
	}

	// A rebuild interrupted by a restart leaves its batches queued; cancel
	// them so they do not run ahead of this one.
	if err := cancelPendingSearchTasks(app, client, source.index); err != nil {
		return false, err
	}

	if _, err := client.Index(source.index).DeleteAllDocuments(nil); err != nil {
		return false, err
	}
	cleared()

	complete := true
	var page int64
	err := forEachRecordPage(app, source.collection, source.pageSize, func(records []*core.Record) error {
		documents := searchDocuments(app, source, records)
		if len(documents) > 0 {
			beforeSearchRebuildWrite()
			if _, err := client.Index(source.index).AddDocuments(documents, util.SearchWriteOptions); err != nil {
				// Omit this page from the rebuild and advance to the next one.
				app.Logger().Warn(fmt.Sprintf("Unable to index %s page %d: %v", source.pageLabel, page, err))
				complete = false
			}
		}
		page++
		return nil
	})
	return complete, err
}

// searchDocuments builds the documents of a page of records, leaving out and
// logging the records that fail.
func searchDocuments(app core.App, source searchIndexSource, records []*core.Record) []map[string]any {
	built, errs := source.documents(records)
	documents := make([]map[string]any, 0, len(records))
	for i, r := range records {
		if source.skip != nil && source.skip(r) {
			continue
		}
		if errs[i] != nil {
			app.Logger().Warn(fmt.Sprintf("Unable to index %s %s: %v", source.pageLabel, r.Id, errs[i]))
			continue
		}
		documents = append(documents, built[i])
	}
	return documents
}

// forEachRecordPage pages through a collection by id, so records deleted
// while a long rebuild runs do not shift later pages.
func forEachRecordPage(app core.App, collection string, pageSize int64, fn func([]*core.Record) error) error {
	lastID := ""
	for {
		records := []*core.Record{}
		query := app.RecordQuery(collection).OrderBy("id ASC").Limit(pageSize)
		if lastID != "" {
			query = query.AndWhere(dbx.NewExp("id > {:lastID}", dbx.Params{"lastID": lastID}))
		}
		if err := query.All(&records); err != nil {
			return err
		}
		if len(records) == 0 {
			return nil
		}
		if err := fn(records); err != nil {
			return err
		}
		lastID = records[len(records)-1].Id
	}
}

// forEachRecordIDPage is forEachRecordPage for record ids only.
func forEachRecordIDPage(app core.App, collection string, pageSize int64, fn func([]string) error) error {
	lastID := ""
	for {
		var ids []string
		query := app.DB().Select("id").From(collection).OrderBy("id ASC").Limit(pageSize)
		if lastID != "" {
			query = query.AndWhere(dbx.NewExp("id > {:lastID}", dbx.Params{"lastID": lastID}))
		}
		if err := query.Column(&ids); err != nil {
			return err
		}
		if len(ids) == 0 {
			return nil
		}
		if err := fn(ids); err != nil {
			return err
		}
		lastID = ids[len(ids)-1]
	}
}

// reindexSearchTrails rewrites the documents of the given trails, which were
// changed without hooks.
func reindexSearchTrails(app core.App, client meilisearch.ServiceManager, ids []string) error {
	var source searchIndexSource
	for _, candidate := range searchIndexSources(app) {
		if candidate.index == "trails" {
			source = candidate
		}
	}
	for start := 0; start < len(ids); start += int(source.pageSize) {
		end := min(start+int(source.pageSize), len(ids))
		records, err := app.FindRecordsByIds(source.collection, ids[start:end])
		if err != nil {
			return err
		}
		documents := searchDocuments(app, source, records)
		if len(documents) == 0 {
			continue
		}
		if _, err := client.Index(source.index).AddDocuments(documents, util.SearchWriteOptions); err != nil {
			return err
		}
	}
	return nil
}

// runSearchRepair is the nightly search-repair cron job. A run is skipped
// while the startup rebuild or an earlier run still holds the indexes.
func runSearchRepair(app core.App, client meilisearch.ServiceManager) {
	if !searchIndexLock.TryLock() {
		// An error, not a warning: a repair that hangs keeps the lock, and
		// every later run would otherwise be skipped unnoticed.
		app.Logger().Error("Search repair skipped: the search indexes are still being written")
		return
	}
	defer searchIndexLock.Unlock()
	// PocketBase runs cron jobs without recovering panics, so one would take
	// the whole server down.
	defer func() {
		if r := recover(); r != nil {
			app.Logger().Error(fmt.Sprintf("Search repair panicked: %v", r))
		}
	}()

	if err := repairSearchIndexes(app, client); err != nil {
		app.Logger().Error(fmt.Sprintf("Search repair failed: %v", err))
	}
}

func repairSearchIndexes(app core.App, client meilisearch.ServiceManager) error {
	var errs []error
	for _, source := range searchIndexSources(app) {
		if err := repairSearchIndex(app, client, source); err != nil {
			errs = append(errs, fmt.Errorf("repair search index %s: %w", source.index, err))
			continue
		}
		if err := recordRepairedSearchIndex(app, client, source.index); err != nil {
			app.Logger().Warn(fmt.Sprintf("Unable to record repaired search index %s: %v", source.index, err))
		}
	}
	return errors.Join(errs...)
}

// recordRepairedSearchIndex records the creation time of an index the repair
// filled after Meilisearch recreated it, so the next start does not rebuild
// it again. Only an index recorded at the current document version is
// updated: the repair compares actors by name alone, so it does not bring an
// index built from an older version up to date.
func recordRepairedSearchIndex(app core.App, client meilisearch.ServiceManager, index string) error {
	versions := readSearchIndexVersions(app)
	state, ok := versions[index]
	if !ok || state.Version != util.SearchDocumentVersions[index] {
		return nil
	}
	createdAt, err := searchIndexCreatedAt(client, index)
	if err != nil {
		return err
	}
	if createdAt == state.CreatedAt {
		return nil
	}
	state.CreatedAt = createdAt
	versions[index] = state
	return writeSearchIndexVersions(app, versions)
}

// repairSearchIndex brings an index in line with its collection without
// rebuilding it. Each page of records is compared with the stored documents,
// and only missing or differing documents are written, one batch at a time,
// so live writes queued meanwhile are not held up behind the whole repair.
// Documents whose record no longer exists are removed afterwards. A page that
// fails is logged and skipped, so one bad document cannot stop the repair of
// the rest of the index.
func repairSearchIndex(app core.App, client meilisearch.ServiceManager, source searchIndexSource) error {
	// A live write into an index wiped while this server kept running
	// recreates it without its settings, which breaks every filtered search;
	// apply them on every run, not only when the index is missing.
	if err := ensureSearchIndex(client, source.index, searchIndexSettings()[source.index]); err != nil {
		return err
	}

	// Document tasks still queued, such as a startup rebuild Meilisearch is
	// working through, would make the stored documents look stale and keep
	// every repair batch waiting behind them.
	drained, err := searchQueueDrained(client, source.index)
	if err != nil {
		return err
	}
	if !drained {
		// An error rather than a warning: a backlog that never drains would
		// otherwise skip the repair night after night unnoticed.
		return fmt.Errorf("skipped: document tasks still queued after %s", searchQueueDrainTimeout)
	}

	var fields []string
	if source.repairFields != nil {
		fields = append([]string{"id"}, source.repairFields...)
	}

	var errs []error
	rewritten := 0
	err = forEachRecordIDPage(app, source.collection, source.pageSize, func(ids []string) error {
		// The stored documents are read before the records, so a live write
		// landing in between leaves both sides current instead of making the
		// record read first look stale.
		stored, err := storedSearchDocuments(client, source.index, ids, fields)
		if err != nil {
			errs = append(errs, fmt.Errorf("read documents: %w", err))
			return nil
		}
		records, err := app.FindRecordsByIds(source.collection, ids)
		if err != nil {
			return err
		}

		var stale []map[string]any
		for _, document := range searchDocuments(app, source, records) {
			current, ok := stored[document["id"].(string)]
			if !ok || !searchDocumentMatches(document, current, source.repairFields) {
				stale = append(stale, document)
			}
		}
		if len(stale) == 0 {
			return nil
		}

		afterSearchRepairBuild()
		stale, err = unchangedSearchDocuments(app, source, stale)
		if err != nil {
			return err
		}
		if len(stale) == 0 {
			return nil
		}

		beforeSearchRepairWrite()
		written, err := writeSearchRepairBatch(app, client, source, stale)
		rewritten += written
		if errors.Is(err, errSearchTaskTimeout) {
			return err
		}
		if err != nil {
			errs = append(errs, err)
		}

		corrected, err := verifySearchRepairWrite(app, client, source, stale)
		rewritten += corrected
		if errors.Is(err, errSearchTaskTimeout) {
			return err
		}
		if err != nil {
			errs = append(errs, fmt.Errorf("verify written documents: %w", err))
		}
		return nil
	})
	if err != nil {
		errs = append(errs, err)
	}

	removed := 0
	if !errors.Is(err, errSearchTaskTimeout) {
		removed, err = removeOrphanSearchDocuments(app, client, source)
		if err != nil {
			errs = append(errs, fmt.Errorf("remove orphaned documents: %w", err))
		}
	}

	app.Logger().Info(fmt.Sprintf("Search repair %s: %d documents rewritten, %d removed, %d errors", source.index, rewritten, removed, len(errs)))
	return errors.Join(errs...)
}

// beforeSearchRebuildWrite runs just before a rebuild page is queued; tests
// change records there.
var beforeSearchRebuildWrite = func() {}

// beforeSearchRepairWrite runs just before a repair batch is queued; tests
// change records there.
var beforeSearchRepairWrite = func() {}

// searchRepairVerifyRounds bounds how often verifySearchRepairWrite corrects
// documents that keep changing under it.
const searchRepairVerifyRounds = 3

// verifySearchRepairWrite checks a written batch against the records as they
// are once the batch is in the index. A record changed after the batch was
// built had its hook write queued ahead of the batch, so the batch overwrote
// it with older data, which for one could make a trail just made private
// searchable again; its document is written again. A record deleted meanwhile
// has its document removed. Any change committed after this check queues its
// hook write behind the batch, so it is not lost. documents are compared with
// what was meant to be written, not with the index, so a document Meilisearch
// rejected is not tried again.
func verifySearchRepairWrite(app core.App, client meilisearch.ServiceManager, source searchIndexSource, documents []map[string]any) (int, error) {
	rewritten := 0
	for round := 0; round < searchRepairVerifyRounds && len(documents) > 0; round++ {
		ids := make([]string, len(documents))
		for i, document := range documents {
			ids[i], _ = document["id"].(string)
		}
		records, err := app.FindRecordsByIds(source.collection, ids)
		if err != nil {
			return rewritten, err
		}
		rebuilt := make(map[string]map[string]any, len(records))
		exists := make(map[string]bool, len(records))
		current, errs := source.documents(records)
		for i, r := range records {
			// A record the source skips, such as one whose author was
			// suspended meanwhile, has no document.
			exists[r.Id] = source.skip == nil || !source.skip(r)
			if errs[i] == nil {
				rebuilt[r.Id] = current[i]
			}
		}

		var changed []map[string]any
		var gone []string
		for i, document := range documents {
			if !exists[ids[i]] {
				gone = append(gone, ids[i])
				continue
			}
			now, ok := rebuilt[ids[i]]
			if !ok {
				continue
			}
			written, err := normalizeSearchDocument(document)
			if err != nil || !searchDocumentMatches(now, written, nil) {
				changed = append(changed, now)
			}
		}

		if len(gone) > 0 {
			task, err := client.Index(source.index).DeleteDocuments(gone, nil)
			if err != nil {
				return rewritten, err
			}
			if err := waitForSearchRepairTask(client, task.TaskUID); err != nil {
				return rewritten, err
			}
		}
		if len(changed) == 0 {
			return rewritten, nil
		}
		written, err := writeSearchRepairBatch(app, client, source, changed)
		rewritten += written
		if err != nil {
			return rewritten, err
		}
		documents = changed
	}
	return rewritten, nil
}

// afterSearchRepairBuild runs between building a page's stale documents and
// checking them against the database; tests change records there.
var afterSearchRepairBuild = func() {}

// unchangedSearchDocuments rebuilds the given documents from their records
// as they are now, and keeps only those that come out the same. A record
// changed or deleted after the document was built, or a change to its shares,
// likes or other relations, was written to the index by its own hook, and
// writing the older copy over it could, for one, make a trail just made
// private, or a share just revoked, searchable again. A change committed in
// the moment between this check and queueing the batch can still be
// overwritten; that needs a user to edit an already stale document during
// those milliseconds, and the next repair fixes it.
func unchangedSearchDocuments(app core.App, source searchIndexSource, documents []map[string]any) ([]map[string]any, error) {
	ids := make([]string, len(documents))
	for i, document := range documents {
		ids[i], _ = document["id"].(string)
	}
	records, err := app.FindRecordsByIds(source.collection, ids)
	if err != nil {
		return nil, err
	}
	rebuilt := make(map[string]map[string]any, len(records))
	current, errs := source.documents(records)
	for i, r := range records {
		if errs[i] == nil && (source.skip == nil || !source.skip(r)) {
			rebuilt[r.Id] = current[i]
		}
	}

	unchanged := documents[:0]
	for i, document := range documents {
		now, ok := rebuilt[ids[i]]
		if !ok {
			continue
		}
		normalized, err := normalizeSearchDocument(document)
		if err == nil && searchDocumentMatches(now, normalized, nil) {
			unchanged = append(unchanged, document)
		}
	}
	return unchanged, nil
}

// writeSearchRepairBatch writes a batch of documents and waits for it. When
// Meilisearch rejects the batch for one of its documents, it is split in halves and each half written
// again, so only the documents it rejects are left out, found in about as
// many rounds as it takes to halve the batch down to one document.
func writeSearchRepairBatch(app core.App, client meilisearch.ServiceManager, source searchIndexSource, documents []map[string]any) (int, error) {
	err := writeSearchDocuments(client, source.index, documents)
	if err == nil {
		return len(documents), nil
	}
	if !errors.Is(err, errSearchDocumentRejected) {
		return 0, fmt.Errorf("write documents: %w", err)
	}
	if len(documents) == 1 {
		app.Logger().Warn(fmt.Sprintf("Unable to repair %s %v: %v", source.pageLabel, documents[0]["id"], err))
		return 0, fmt.Errorf("write %s %v: %w", source.pageLabel, documents[0]["id"], err)
	}

	half := len(documents) / 2
	first, firstErr := writeSearchRepairBatch(app, client, source, documents[:half])
	if errors.Is(firstErr, errSearchTaskTimeout) {
		return first, firstErr
	}
	second, secondErr := writeSearchRepairBatch(app, client, source, documents[half:])
	return first + second, errors.Join(firstErr, secondErr)
}

func writeSearchDocuments(client meilisearch.ServiceManager, index string, documents []map[string]any) error {
	task, err := client.Index(index).AddDocuments(documents, util.SearchWriteOptions)
	if err != nil {
		return err
	}
	return waitForSearchRepairTask(client, task.TaskUID)
}

// searchQueueDrained waits for an index's queued document tasks to finish,
// and reports whether they did within searchQueueDrainTimeout.
func searchQueueDrained(client meilisearch.ServiceManager, index string) (bool, error) {
	deadline := time.Now().Add(searchQueueDrainTimeout)
	for {
		pending, err := pendingSearchTasks(client, index)
		if err != nil {
			return false, err
		}
		if pending == 0 {
			return true, nil
		}
		if time.Now().Add(searchQueuePollInterval).After(deadline) {
			return false, nil
		}
		time.Sleep(searchQueuePollInterval)
	}
}

// storedSearchDocuments fetches the stored documents with the given ids,
// keyed by id. fields limits the fetched fields; nil fetches them all.
func storedSearchDocuments(client meilisearch.ServiceManager, index string, ids []string, fields []string) (map[string]map[string]any, error) {
	var result meilisearch.DocumentsResult
	err := client.Index(index).GetDocuments(&meilisearch.DocumentsQuery{
		Ids:    ids,
		Fields: fields,
		Limit:  int64(len(ids)),
	}, &result)
	if searchIndexNotFound(err) {
		// Recreate the index with its primary key and settings, as startup
		// does, so filtering works again before the next start.
		if err := ensureSearchIndex(client, index, searchIndexSettings()[index]); err != nil {
			return nil, err
		}
		return map[string]map[string]any{}, nil
	}
	if err != nil {
		return nil, err
	}
	var documents []map[string]any
	if err := result.Results.Decode(&documents); err != nil {
		return nil, err
	}

	stored := make(map[string]map[string]any, len(documents))
	for _, document := range documents {
		id, _ := document["id"].(string)
		stored[id] = document
	}
	return stored, nil
}

// searchDocumentMatches compares a freshly built document with the stored
// one, field by field after a JSON round trip, which is the form Meilisearch
// returns documents in. fields limits the comparison; nil compares every
// field of the built document.
func searchDocumentMatches(expected, stored map[string]any, fields []string) bool {
	normalized, err := normalizeSearchDocument(expected)
	if err != nil {
		return false
	}
	if fields == nil {
		for field := range normalized {
			fields = append(fields, field)
		}
	}
	for _, field := range fields {
		storedValue, ok := stored[field]
		if !ok || !searchValuesEqual(normalized[field], storedValue) {
			return false
		}
	}
	return true
}

// searchFloatTolerance is the relative difference below which two numbers
// count as equal. Meilisearch returns some floats one unit in the last place
// off what it was given, such as 1913.4985448154225 as 1913.4985448154223.
const searchFloatTolerance = 1e-12

// searchValuesEqual compares two JSON-decoded values, treating numbers that
// differ only by Meilisearch's float round trip as equal.
func searchValuesEqual(a, b any) bool {
	switch a := a.(type) {
	case float64:
		b, ok := b.(float64)
		if !ok {
			return false
		}
		return a == b || math.Abs(a-b) <= searchFloatTolerance*math.Max(math.Abs(a), math.Abs(b))
	case map[string]any:
		b, ok := b.(map[string]any)
		if !ok || len(a) != len(b) {
			return false
		}
		for key, value := range a {
			other, ok := b[key]
			if !ok || !searchValuesEqual(value, other) {
				return false
			}
		}
		return true
	case []any:
		b, ok := b.([]any)
		if !ok || len(a) != len(b) {
			return false
		}
		for i := range a {
			if !searchValuesEqual(a[i], b[i]) {
				return false
			}
		}
		return true
	default:
		return reflect.DeepEqual(a, b)
	}
}

// searchIndexNotFound reports whether err says the index does not exist, as
// after Meilisearch's data was wiped while this server kept running.
func searchIndexNotFound(err error) bool {
	var meiliErr *meilisearch.Error
	return errors.As(err, &meiliErr) && meiliErr.MeilisearchApiError.Code == "index_not_found"
}

func normalizeSearchDocument(document map[string]any) (map[string]any, error) {
	data, err := json.Marshal(document)
	if err != nil {
		return nil, err
	}
	var normalized map[string]any
	err = json.Unmarshal(data, &normalized)
	return normalized, err
}

// removeOrphanSearchDocuments deletes the documents whose record no longer
// exists or is one the source skips, such as an instance actor. All ids are read before anything is deleted, so the deletes
// do not shift the pages being read.
func removeOrphanSearchDocuments(app core.App, client meilisearch.ServiceManager, source searchIndexSource) (int, error) {
	var orphans []string
	for offset := int64(0); ; offset += searchRepairIDPageSize {
		var result meilisearch.DocumentsResult
		err := client.Index(source.index).GetDocuments(&meilisearch.DocumentsQuery{
			Fields: []string{"id"},
			Limit:  searchRepairIDPageSize,
			Offset: offset,
		}, &result)
		if searchIndexNotFound(err) {
			break
		}
		if err != nil {
			return 0, err
		}
		var documents []struct {
			ID string `json:"id"`
		}
		if err := result.Results.Decode(&documents); err != nil {
			return 0, err
		}
		if len(documents) == 0 {
			break
		}

		ids := make([]any, len(documents))
		for i, document := range documents {
			ids[i] = document.ID
		}
		var existing []string
		query := app.DB().Select("id").From(source.collection).Where(dbx.In("id", ids...))
		if source.searchable != nil {
			query = query.AndWhere(source.searchable)
		}
		if err := query.Column(&existing); err != nil {
			return 0, err
		}
		exists := make(map[string]bool, len(existing))
		for _, id := range existing {
			exists[id] = true
		}
		for _, document := range documents {
			if !exists[document.ID] {
				orphans = append(orphans, document.ID)
			}
		}

		if int64(len(documents)) < searchRepairIDPageSize {
			break
		}
	}

	removed := 0
	for start := 0; start < len(orphans); start += searchRepairIDPageSize {
		end := min(start+searchRepairIDPageSize, len(orphans))
		task, err := client.Index(source.index).DeleteDocuments(orphans[start:end], nil)
		if err != nil {
			return removed, err
		}
		if err := waitForSearchRepairTask(client, task.TaskUID); err != nil {
			return removed, err
		}
		removed = end
	}
	return removed, nil
}

// errSearchTaskFailed marks a task Meilisearch processed and rejected, as
// opposed to one that could not be waited for.
var errSearchTaskFailed = errors.New("search task failed")

// errSearchDocumentRejected marks a failed task whose error is about one of
// its documents, which writing the batch in parts can isolate.
var errSearchDocumentRejected = errors.New("search document rejected")

// errSearchTaskTimeout marks a task that did not finish within
// searchRepairTaskTimeout.
var errSearchTaskTimeout = errors.New("search task did not finish in time")

func waitForSearchRepairTask(client meilisearch.ServiceManager, taskUID int64) error {
	ctx, cancel := context.WithTimeout(context.Background(), searchRepairTaskTimeout)
	defer cancel()
	task, err := client.WaitForTaskWithContext(ctx, taskUID, time.Second)
	if ctx.Err() != nil {
		return fmt.Errorf("%w: task %d", errSearchTaskTimeout, taskUID)
	}
	if err != nil {
		return err
	}
	if task.Status == meilisearch.TaskStatusFailed {
		if strings.HasPrefix(task.Error.Code, "invalid_document") {
			return fmt.Errorf("%w: %w: task %d: %s", errSearchTaskFailed, errSearchDocumentRejected, taskUID, task.Error.Message)
		}
		return fmt.Errorf("%w: task %d: %s", errSearchTaskFailed, taskUID, task.Error.Message)
	}
	return nil
}

func pendingSearchTasks(client meilisearch.ServiceManager, index string) (int64, error) {
	tasks, err := client.GetTasks(&meilisearch.TasksQuery{
		IndexUIDS: []string{index},
		Statuses:  pendingSearchTaskStatuses,
		Types:     documentSearchTaskTypes,
		Limit:     1,
	})
	if err != nil {
		return 0, err
	}
	return tasks.Total, nil
}

// cancelPendingSearchTasks cancels the document tasks still queued for an
// index. Meilisearch fixes the tasks a cancel covers when it accepts it and
// applies it whenever it gets to it, so once accepted the cancel happens
// whether or not the wait for it succeeds: a failed wait is only logged, and
// the caller must go on to rewrite the index, or the live writes the cancel
// covers are lost. Writes queued after the cancel are not covered by it.
func cancelPendingSearchTasks(app core.App, client meilisearch.ServiceManager, index string) error {
	pending, err := pendingSearchTasks(client, index)
	if err != nil || pending == 0 {
		return err
	}

	task, err := client.CancelTasks(&meilisearch.CancelTasksQuery{
		IndexUIDS: []string{index},
		Statuses:  pendingSearchTaskStatuses,
		Types:     documentSearchTaskTypes,
	})
	if err != nil {
		return err
	}

	ctx, cancel := context.WithTimeout(context.Background(), searchTaskCancelTimeout)
	defer cancel()
	if _, err := client.WaitForTaskWithContext(ctx, task.TaskUID, 500*time.Millisecond); err != nil {
		app.Logger().Warn(fmt.Sprintf("Cancel of queued %s tasks still pending, rebuilding behind it: %v", index, err))
	}
	return nil
}

// registerSearchBackupHooks keeps the search index state out of backups. The
// state describes the Meilisearch indexes, which a backup does not contain:
// restored with the records, it would make the indexes from before the
// restore look current, and startup would not rebuild them.
func registerSearchBackupHooks(app core.App) {
	app.OnBackupCreate().BindFunc(func(e *core.BackupEvent) error {
		e.Exclude = append(e.Exclude, searchIndexVersionsFile, searchIndexVersionsFile+".tmp")
		return e.Next()
	})
}

func readSearchIndexVersions(app core.App) map[string]searchIndexState {
	versions := map[string]searchIndexState{}
	data, err := os.ReadFile(filepath.Join(app.DataDir(), searchIndexVersionsFile))
	if errors.Is(err, os.ErrNotExist) {
		return versions
	}
	if err == nil {
		err = json.Unmarshal(data, &versions)
	}
	if err != nil {
		app.Logger().Warn(fmt.Sprintf("Unable to read search index versions, rebuilding every index: %v", err))
		return map[string]searchIndexState{}
	}
	return versions
}

// writeSearchIndexVersions replaces the file through a rename, so a crash
// mid-write cannot leave a truncated file behind.
func writeSearchIndexVersions(app core.App, versions map[string]searchIndexState) error {
	data, err := json.Marshal(versions)
	if err != nil {
		return err
	}
	path := filepath.Join(app.DataDir(), searchIndexVersionsFile)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
