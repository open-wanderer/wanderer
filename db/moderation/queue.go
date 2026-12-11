// Package moderation reads and closes the reports that admins review.
package moderation

import (
	"errors"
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
	Exists      bool     `json:"exists"`
	Locked      bool     `json:"locked"`
	ResolvedAt  string   `json:"resolved_at,omitempty"`
	Action      string   `json:"action,omitempty"`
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
	Action     string `db:"action"`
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
			MAX(created) AS newest, '' AS resolved, '' AS action, group_concat(category) AS categories
			FROM reports WHERE status = 'open' GROUP BY target_kind, target_iri
			ORDER BY oldest, target_kind, target_iri LIMIT {:limit} OFFSET {:offset}`
		total = `SELECT COUNT(*) FROM (SELECT 1 FROM reports WHERE status = 'open' GROUP BY target_kind, target_iri)`
	case ViewResolved:
		rows = `SELECT target_kind, target_iri, COUNT(*) AS report_count, MIN(created) AS oldest,
			MAX(created) AS newest, COALESCE(MAX(resolved_at), '') AS resolved,
			COALESCE((SELECT latest.action FROM reports latest WHERE latest.target_kind = reports.target_kind
				AND latest.target_iri = reports.target_iri AND latest.status = 'resolved'
				ORDER BY latest.resolved_at DESC, latest.id DESC LIMIT 1), '') AS action,
			group_concat(category) AS categories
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
	targets := make([]target, 0, len(records))
	for _, record := range records {
		targets = append(targets, target{record.Kind, record.IRI})
	}
	known := newPeople(app)
	details, err := describeTargets(app, known, targets)
	if err != nil {
		return nil, err
	}
	for _, record := range records {
		detail := details[target{record.Kind, record.IRI}]
		page.Items = append(page.Items, QueueRow{
			Kind:        record.Kind,
			IRI:         record.IRI,
			Title:       detail.title,
			Author:      detail.author,
			ReportCount: record.Count,
			Categories:  orderedCategories(record.Categories),
			Oldest:      isoTime(record.Oldest),
			Newest:      isoTime(record.Newest),
			Exists:      detail.exists,
			Locked:      detail.locked,
			ResolvedAt:  isoTime(record.Resolved),
			Action:      record.Action,
		})
	}
	return page, nil
}

// OpenCases returns the number of objects that have an open report.
func OpenCases(app core.App) (int, error) {
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM (SELECT 1 FROM reports WHERE status = 'open' GROUP BY target_kind, target_iri)").Row(&count)
	return count, err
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
