package moderation

import (
	"errors"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrNoCase is returned when no report names the object.
var ErrNoCase = errors.New("no report names this object")

// Report is one report of a case.
type Report struct {
	ID       string  `json:"id"`
	Category string  `json:"category"`
	Comment  string  `json:"comment"`
	Reporter *Person `json:"reporter"`
	Created  string  `json:"created"`
	Status   string  `json:"status"`
}

// Case is a reported object with all its reports, oldest first. SeenUntil is
// the stored time of the newest open report, in the form Dismiss reads, so a
// report that arrives later is never closed by what an admin has not seen.
type Case struct {
	Kind      string   `json:"kind"`
	IRI       string   `json:"iri"`
	Title     string   `json:"title"`
	Author    *Person  `json:"author"`
	OpenCount int      `json:"open_count"`
	SeenUntil string   `json:"seen_until"`
	Reports   []Report `json:"reports"`
}

type reportRecord struct {
	ID       string `db:"id"`
	Category string `db:"category"`
	Comment  string `db:"comment"`
	Reporter string `db:"reporter"`
	Created  string `db:"created"`
	Status   string `db:"status"`
}

// HasReports reports whether any report, open or resolved, names the object.
func HasReports(app core.App, kind, iri string) (bool, error) {
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri}").
		Bind(dbx.Params{"kind": kind, "iri": iri}).Row(&count)
	return count > 0, err
}

// LoadCase returns the reports of one object, found by its kind and address.
func LoadCase(app core.App, kind, iri string) (*Case, error) {
	if !ValidKind(kind) {
		return nil, ErrUnknownKind
	}
	var records []reportRecord
	err := app.DB().NewQuery(`SELECT id, category, comment, reporter, created, status FROM reports
		WHERE target_kind = {:kind} AND target_iri = {:iri} ORDER BY created, id`).
		Bind(dbx.Params{"kind": kind, "iri": iri}).All(&records)
	if err != nil {
		return nil, err
	}
	if len(records) == 0 {
		return nil, ErrNoCase
	}

	known := newPeople(app)
	title, author, err := describeTarget(app, known, kind, iri)
	if err != nil {
		return nil, err
	}
	found := &Case{Kind: kind, IRI: iri, Title: title, Author: author, Reports: []Report{}}
	for _, record := range records {
		reporter, err := known.get(record.Reporter)
		if err != nil {
			return nil, err
		}
		if record.Status == "open" {
			found.OpenCount++
			found.SeenUntil = record.Created
		}
		found.Reports = append(found.Reports, Report{
			ID:       record.ID,
			Category: record.Category,
			Comment:  record.Comment,
			Reporter: reporter,
			Created:  isoTime(record.Created),
			Status:   record.Status,
		})
	}
	return found, nil
}
