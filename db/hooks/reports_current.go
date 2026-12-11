package hooks

import (
	"database/sql"
	"errors"
	"strings"

	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// ReportTargetIRI is the stored address of a reported object.
func ReportTargetIRI(kind string, record *core.Record) string {
	return reportTargetIRI(kind, record)
}

// FindReportedContent looks a reported object up by the address a report stored.
// Content of this server that was created before addresses were stored has none
// and is found by the id at the end of its computed address. The record is nil
// when the content is gone; the author is nil when that is gone too.
func FindReportedContent(app core.App, kind, iri string) (record, author *core.Record, err error) {
	collection, ok := util.ReportKindCollections[kind]
	if !ok || iri == "" {
		return nil, nil, nil
	}
	record, err = app.FindFirstRecordByData(collection, "iri", iri)
	if errors.Is(err, sql.ErrNoRows) && util.IsLocalIRI(iri) {
		record, err = findByComputedAddress(app, kind, collection, iri)
	}
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil, nil
	}
	if err != nil {
		return nil, nil, err
	}

	if kind == "actor" {
		return record, record, nil
	}
	author, err = app.FindRecordById("activitypub_actors", record.GetString("author"))
	if errors.Is(err, sql.ErrNoRows) {
		return record, nil, nil
	}
	return record, author, err
}

func findByComputedAddress(app core.App, kind, collection, iri string) (*core.Record, error) {
	id := iri[strings.LastIndex(iri, "/")+1:]
	if ComputedReportIRI(kind, id) != iri {
		return nil, sql.ErrNoRows
	}
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		return nil, err
	}
	if record.GetString("iri") != "" {
		return nil, sql.ErrNoRows
	}
	return record, nil
}

// CurrentContent describes a reported object the way a report saved it, so both
// come from the same code with the same limits and differ only where the
// content differs. It does not ask whether anybody may view the object, because
// a superuser reviews content that was made private after it was reported.
func CurrentContent(app core.App, kind string, record, author *core.Record) (map[string]any, error) {
	if author == nil {
		collection, err := app.FindCollectionByNameOrId("activitypub_actors")
		if err != nil {
			return nil, err
		}
		author = core.NewRecord(collection)
	}
	target := &reportTarget{kind: kind, record: record, author: author, iri: reportTargetIRI(kind, record)}
	return buildReportSnapshot(app, &core.RequestInfo{}, target)
}
