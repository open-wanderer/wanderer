package moderation

import (
	"fmt"
	"strings"

	"pocketbase/hooks"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// target names a reported object.
type target struct{ kind, iri string }

// described is what the queue and the case show about an object before its
// reports: the name, the owner, and whether it is there and locked.
type described struct {
	title  string
	author *Person
	exists bool
	locked bool
}

// titleColumns select, per kind, the columns a title is made of, so an object
// whose saved copy was dropped is named from what is there now.
var titleColumns = map[string]string{
	"trail":      "name, '' AS text, '' AS username",
	"list":       "name, '' AS text, '' AS username",
	"summit_log": "'' AS name, text, '' AS username",
	"comment":    "'' AS name, text, '' AS username",
	"actor":      "'' AS name, '' AS text, COALESCE(NULLIF(username, ''), preferred_username, '') AS username",
}

// describeTargets describes a number of objects with a fixed number of queries,
// however many objects and reports there are. The owner comes from the newest
// report that names one, the title from the newest saved copy, and an object
// whose copies were all dropped is named from its current content.
func describeTargets(app core.App, known *people, targets []target) (map[target]described, error) {
	result := make(map[target]described, len(targets))
	if len(targets) == 0 {
		return result, nil
	}
	pairs, params := valuesOf(targets)

	owners := map[target]string{}
	var ownerRows []struct {
		Kind  string `db:"target_kind"`
		IRI   string `db:"target_iri"`
		Actor string `db:"target_actor"`
	}
	if err := app.DB().NewQuery(newestReport("target_actor", "target_actor != ''", pairs)).Bind(params).All(&ownerRows); err != nil {
		return nil, fmt.Errorf("find owners: %w", err)
	}
	ids := make([]string, 0, len(ownerRows))
	for _, row := range ownerRows {
		owners[target{row.Kind, row.IRI}] = row.Actor
		ids = append(ids, row.Actor)
	}
	if err := known.load(ids); err != nil {
		return nil, err
	}

	titles := map[target]string{}
	var titleRows []struct {
		Kind     string `db:"target_kind"`
		IRI      string `db:"target_iri"`
		Name     string `db:"name"`
		Text     string `db:"text"`
		Username string `db:"username"`
	}
	if err := app.DB().NewQuery(newestReport(`COALESCE(json_extract(snapshot, '$.name'), '') AS name,
		COALESCE(json_extract(snapshot, '$.text'), '') AS text,
		COALESCE(NULLIF(json_extract(snapshot, '$.username'), ''), json_extract(snapshot, '$.preferred_username'), '') AS username`,
		"CASE WHEN json_valid(snapshot) THEN json_type(snapshot) = 'object' ELSE 0 END", pairs)).Bind(params).All(&titleRows); err != nil {
		return nil, fmt.Errorf("find titles: %w", err)
	}
	for _, row := range titleRows {
		titles[target{row.Kind, row.IRI}] = titleFrom(row.Name, row.Text, row.Username)
	}

	present, current, err := currentTitles(app, targets)
	if err != nil {
		return nil, err
	}
	locked, err := lockedAddresses(app, targets)
	if err != nil {
		return nil, err
	}

	for _, key := range targets {
		person, err := known.get(owners[key])
		if err != nil {
			return nil, err
		}
		title := titles[key]
		if title == "" {
			title = current[key]
		}
		result[key] = described{title: title, author: person, exists: present[key], locked: locked[key.iri]}
	}
	return result, nil
}

// valuesOf writes the objects as a list of value pairs with its parameters.
func valuesOf(targets []target) (string, dbx.Params) {
	params := dbx.Params{}
	var pairs strings.Builder
	for i, key := range targets {
		if i > 0 {
			pairs.WriteString(", ")
		}
		fmt.Fprintf(&pairs, "({:k%d}, {:i%d})", i, i)
		params[fmt.Sprintf("k%d", i)] = key.kind
		params[fmt.Sprintf("i%d", i)] = key.iri
	}
	return pairs.String(), params
}

// newestReport selects the columns for the newest report per object among the
// reports that match the condition.
func newestReport(columns, condition, pairs string) string {
	return `SELECT target_kind, target_iri, ` + columns + ` FROM (
		SELECT *, ROW_NUMBER() OVER (PARTITION BY target_kind, target_iri ORDER BY created DESC, id DESC) AS newest
		FROM reports WHERE ` + condition + ` AND (target_kind, target_iri) IN (VALUES ` + pairs + `)
	) WHERE newest = 1`
}

// currentTitles finds which objects are on this server and names each from its
// current content, with two queries per kind at most.
func currentTitles(app core.App, targets []target) (present map[target]bool, titles map[target]string, err error) {
	present, titles = map[target]bool{}, map[target]string{}
	byKind := map[string][]string{}
	for _, key := range targets {
		byKind[key.kind] = append(byKind[key.kind], key.iri)
	}
	for kind, iris := range byKind {
		collection := util.ReportKindCollections[kind]
		if collection == "" {
			continue
		}
		type row struct {
			ID       string `db:"id"`
			IRI      string `db:"iri"`
			Name     string `db:"name"`
			Text     string `db:"text"`
			Username string `db:"username"`
		}
		var rows []row
		query := "SELECT id, iri, " + titleColumns[kind] + " FROM " + collection + " WHERE "
		params := dbx.Params{}

		// Content without a stored address is named by the address this server
		// computes from its id.
		byID := map[string]string{}
		var placeholders, idPlaceholders []string
		for i, iri := range iris {
			placeholders = append(placeholders, fmt.Sprintf("{:a%d}", i))
			params[fmt.Sprintf("a%d", i)] = iri
			if id := iri[strings.LastIndex(iri, "/")+1:]; id != "" && hooks.ComputedReportIRI(kind, id) == iri {
				byID[id] = iri
				idPlaceholders = append(idPlaceholders, fmt.Sprintf("{:b%d}", len(idPlaceholders)))
				params[fmt.Sprintf("b%d", len(idPlaceholders)-1)] = id
			}
		}
		query += "iri IN (" + strings.Join(placeholders, ", ") + ")"
		if len(idPlaceholders) > 0 {
			query += " OR (iri = '' AND id IN (" + strings.Join(idPlaceholders, ", ") + "))"
		}
		if err := app.DB().NewQuery(query).Bind(params).All(&rows); err != nil {
			return nil, nil, fmt.Errorf("find %s content: %w", kind, err)
		}
		for _, found := range rows {
			iri := found.IRI
			if iri == "" {
				iri = byID[found.ID]
			}
			key := target{kind, iri}
			present[key] = true
			titles[key] = titleFrom(found.Name, found.Text, found.Username)
		}
	}
	return present, titles, nil
}

// lockedAddresses finds which addresses have a lock, with one query.
func lockedAddresses(app core.App, targets []target) (map[string]bool, error) {
	locked := map[string]bool{}
	params := dbx.Params{}
	placeholders := make([]string, 0, len(targets))
	for i, key := range targets {
		placeholders = append(placeholders, fmt.Sprintf("{:a%d}", i))
		params[fmt.Sprintf("a%d", i)] = key.iri
	}
	var found []string
	err := app.DB().NewQuery("SELECT iri FROM tombstones WHERE iri IN (" + strings.Join(placeholders, ", ") + ")").
		Bind(params).Column(&found)
	if err != nil {
		return nil, fmt.Errorf("find locks: %w", err)
	}
	for _, iri := range found {
		locked[iri] = true
	}
	return locked, nil
}
