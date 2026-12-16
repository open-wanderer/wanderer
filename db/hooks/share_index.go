package hooks

import (
	"database/sql"
	"errors"
	"slices"
	"sort"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/util"
)

func UpdateTrailShareIndexHandler(client meilisearch.ServiceManager) func(*core.RecordEvent) error {
	return updateShareIndexHandler("trail_share", "trail", "trails", client)
}

func UpdateListShareIndexHandler(client meilisearch.ServiceManager) func(*core.RecordEvent) error {
	return updateShareIndexHandler("list_share", "list", "lists", client)
}

func updateShareIndexHandler(collection, relation, index string, client meilisearch.ServiceManager) func(*core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		ids := []string{e.Record.GetString(relation)}
		if previous := e.Record.Original().GetString(relation); previous != "" && previous != ids[0] {
			ids = append(ids, previous)
		}
		for _, id := range ids {
			if err := syncShareIndex(e.App, collection, relation, index, id, client); err != nil {
				return err
			}
		}
		return nil
	}
}

// syncShareIndex writes the actors a trail or list is shared with into the
// search index. Actors that block the record's author are left out: a share
// from a blocked user grants the blocker nothing, search included.
func syncShareIndex(app core.App, collection, relation, index, id string, client meilisearch.ServiceManager) error {
	if id == "" {
		return nil
	}
	// A cascade from deleting the parent must not recreate an index stub.
	parent, err := app.FindRecordById(index, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	} else if err != nil {
		return err
	}
	// The patch below would create a document that is missing, so a hidden
	// author's trail or list is left alone.
	if hidden, err := util.ActorHiddenByID(app, parent.GetString("author")); err != nil || hidden {
		return err
	}
	shares, err := app.FindAllRecords(collection, dbx.HashExp{relation: id})
	if err != nil {
		return err
	}
	actors := []string{}
	for _, share := range shares {
		if actor := share.GetString("actor"); actor != "" {
			actors = append(actors, actor)
		}
	}
	actors, err = util.WithoutBlockers(app, parent.GetString("author"), actors)
	if err != nil {
		return err
	}
	sort.Strings(actors)
	patch := map[string]any{"id": id, "shares": slices.Compact(actors)}
	_, err = client.Index(index).UpdateDocuments([]map[string]any{patch}, util.SearchWriteOptions)
	return err
}
