// Package moderation reads and closes the reports that admins review.
package moderation

import (
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"strings"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// PageSize is the number of rows of one page of the queue.
const PageSize = 50

const (
	ViewOpen     = "open"
	ViewResolved = "resolved"

	titleLimit = 120
)

var (
	ErrUnknownView = errors.New("unknown view")
	ErrUnknownKind = errors.New("unknown kind")
)

// categoryOrder is the order in which a row lists its categories.
var categoryOrder = []string{"spam", "illegal", "harassment", "sexual", "other"}

// QueueRow is one reported object with the reports of the view it is listed in.
type QueueRow struct {
	Kind        string   `json:"kind"`
	IRI         string   `json:"iri"`
	Title       string   `json:"title"`
	Author      *Person  `json:"author"`
	ReportCount int      `json:"report_count"`
	Categories  []string `json:"categories"`
	Oldest      string   `json:"oldest"`
	Newest      string   `json:"newest"`
	ResolvedAt  string   `json:"resolved_at,omitempty"`
}

// QueuePage is one page of a view.
type QueuePage struct {
	Items  []QueueRow `json:"items"`
	Total  int        `json:"total"`
	Offset int        `json:"offset"`
	Limit  int        `json:"limit"`
}

type queueRecord struct {
	Kind       string `db:"target_kind"`
	IRI        string `db:"target_iri"`
	Count      int    `db:"report_count"`
	Oldest     string `db:"oldest"`
	Newest     string `db:"newest"`
	Resolved   string `db:"resolved"`
	Categories string `db:"categories"`
}

// ValidKind reports whether kind is a kind of object that can be reported.
func ValidKind(kind string) bool {
	_, ok := util.ReportKindCollections[kind]
	return ok
}

// Queue lists reported objects, grouped by kind and address. The address, not
// the id, names an object, because the id of a copy of remote content can
// change. The open view holds objects with an open report, oldest report first.
// The resolved view holds objects whose reports are all resolved, the one
// resolved last first. Every order ends in kind and address, so equal times
// never move a row from one page to the next.
func Queue(app core.App, view string, offset int) (*QueuePage, error) {
	var rows, total string
	switch view {
	case ViewOpen:
		rows = `SELECT target_kind, target_iri, COUNT(*) AS report_count, MIN(created) AS oldest,
			MAX(created) AS newest, '' AS resolved, group_concat(category) AS categories
			FROM reports WHERE status = 'open' GROUP BY target_kind, target_iri
			ORDER BY oldest, target_kind, target_iri LIMIT {:limit} OFFSET {:offset}`
		total = `SELECT COUNT(*) FROM (SELECT 1 FROM reports WHERE status = 'open' GROUP BY target_kind, target_iri)`
	case ViewResolved:
		rows = `SELECT target_kind, target_iri, COUNT(*) AS report_count, MIN(created) AS oldest,
			MAX(created) AS newest, COALESCE(MAX(resolved_at), '') AS resolved, group_concat(category) AS categories
			FROM reports GROUP BY target_kind, target_iri HAVING SUM(status = 'open') = 0
			ORDER BY resolved DESC, target_kind, target_iri LIMIT {:limit} OFFSET {:offset}`
		total = `SELECT COUNT(*) FROM (SELECT 1 FROM reports GROUP BY target_kind, target_iri HAVING SUM(status = 'open') = 0)`
	default:
		return nil, ErrUnknownView
	}
	if offset < 0 {
		offset = 0
	}

	page := &QueuePage{Items: []QueueRow{}, Offset: offset, Limit: PageSize}
	if err := app.DB().NewQuery(total).Row(&page.Total); err != nil {
		return nil, err
	}
	var records []queueRecord
	if err := app.DB().NewQuery(rows).Bind(dbx.Params{"limit": PageSize, "offset": offset}).All(&records); err != nil {
		return nil, err
	}
	known := newPeople(app)
	for _, record := range records {
		title, author, err := describeTarget(app, known, record.Kind, record.IRI)
		if err != nil {
			return nil, err
		}
		page.Items = append(page.Items, QueueRow{
			Kind:        record.Kind,
			IRI:         record.IRI,
			Title:       title,
			Author:      author,
			ReportCount: record.Count,
			Categories:  orderedCategories(record.Categories),
			Oldest:      isoTime(record.Oldest),
			Newest:      isoTime(record.Newest),
			ResolvedAt:  isoTime(record.Resolved),
		})
	}
	return page, nil
}

func orderedCategories(joined string) []string {
	present := strings.Split(joined, ",")
	categories := []string{}
	for _, category := range categoryOrder {
		if slices.Contains(present, category) {
			categories = append(categories, category)
		}
	}
	return categories
}

// isoTime turns a stored date into the ISO form that browsers parse.
func isoTime(stored string) string {
	return strings.Replace(stored, " ", "T", 1)
}

// describeTarget gives the title of a reported object, from the newest saved
// copy of it, and its author, from the newest report that names one. Both are
// empty when no report has them any more.
func describeTarget(app core.App, known *people, kind, iri string) (string, *Person, error) {
	params := dbx.Params{"kind": kind, "iri": iri}

	var authorID string
	err := app.DB().NewQuery(`SELECT target_actor FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri}
		AND target_actor != '' ORDER BY created DESC, id DESC LIMIT 1`).Bind(params).Row(&authorID)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return "", nil, fmt.Errorf("find author: %w", err)
	}
	author, err := known.get(authorID)
	if err != nil {
		return "", nil, err
	}

	var saved struct {
		Name     string `db:"name"`
		Text     string `db:"text"`
		Username string `db:"username"`
	}
	err = app.DB().NewQuery(`SELECT COALESCE(json_extract(snapshot, '$.name'), '') AS name,
		COALESCE(json_extract(snapshot, '$.text'), '') AS text,
		COALESCE(json_extract(snapshot, '$.username'), json_extract(snapshot, '$.preferred_username'), '') AS username
		FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri}
		AND CASE WHEN json_valid(snapshot) THEN json_type(snapshot) = 'object' ELSE 0 END
		ORDER BY created DESC, id DESC LIMIT 1`).Bind(params).One(&saved)
	if errors.Is(err, sql.ErrNoRows) {
		return "", author, nil
	}
	if err != nil {
		return "", nil, fmt.Errorf("find title: %w", err)
	}
	switch {
	case strings.TrimSpace(saved.Name) != "":
		return cut(strings.Join(strings.Fields(saved.Name), " "), titleLimit), author, nil
	case strings.TrimSpace(saved.Text) != "":
		return excerpt(saved.Text, titleLimit), author, nil
	default:
		return cut(strings.Join(strings.Fields(saved.Username), " "), titleLimit), author, nil
	}
}
