package util

import (
	"errors"
	"fmt"
	"slices"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// SearchWriteOptions is passed with every document write. Naming the primary
// key keeps a write into a missing index from failing: trail documents have
// several fields ending in "id", so Meilisearch cannot infer it.
var SearchWriteOptions = &meilisearch.DocumentOptions{PrimaryKey: meilisearch.StringPtr("id")}

// SearchDocumentVersions identifies the shape of the documents each index is
// built from. Bump an index's version whenever its document builder changes,
// or a migration rewrites indexed fields without running hooks, so instances
// rebuild that index on their next start. The nightly repair compares trail
// and list documents in full but actor documents by preferred_username only,
// so a change to any other actor field is only picked up through a bump.
var SearchDocumentVersions = map[string]int{
	"trails": 4, // Rebuilds with a single, nullable difficulty field.
	"lists":  2,
	"actors": 2,
}

func documentFromTrailRecord(r *core.Record, author *core.Record, includeShares bool) (map[string]interface{}, error) {
	if author == nil {
		return nil, fmt.Errorf("trail %s has missing author reference %q", r.Id, r.GetString("author"))
	}

	photos := r.GetStringSlice("photos")
	thumbnail := ""
	if len(photos) > 0 {
		thumbnailIndex := r.GetInt("thumbnail")
		if thumbnailIndex >= len(photos) {
			thumbnailIndex = 0
		}
		thumbnail = photos[thumbnailIndex]
	}

	tagRecords := r.ExpandedAll("tags")
	tags := make([]string, len(tagRecords))

	for i, v := range tagRecords {
		tags[i] = v.GetString("name")
	}

	categoryID := r.GetString("category")
	var categoryIDValue any
	if categoryID != "" {
		categoryIDValue = categoryID
	}

	subcategoryID := r.GetString("subcategory")
	var subcategoryIDValue any
	if subcategoryID != "" {
		subcategoryIDValue = subcategoryID
	}

	category := ""
	categoryIcon := ""
	trailCategory := r.ExpandedOne("category")
	if trailCategory != nil {
		category = trailCategory.GetString("name")
		categoryIcon = trailCategory.GetString("icon")
	}

	bounds := getStoredBounds(r)

	domain := ""
	if !author.GetBool("is_local") {
		domain = author.GetString("domain")
	}

	diagonal := r.GetFloat("bounding_box_diagonal")
	if diagonal == 0 && (bounds[0] != bounds[1] || bounds[2] != bounds[3]) {
		diagonal = HaversineDistance(bounds[0], bounds[2], bounds[1], bounds[3])
	}

	document := map[string]any{
		"id":                         r.Id,
		"author":                     author.Id,
		"author_name":                author.GetString("preferred_username"),
		"author_avatar":              author.GetString("icon"),
		"name":                       r.GetString("name"),
		"description":                r.GetString("description"),
		"location":                   r.GetString("location"),
		"distance":                   r.GetFloat("distance"),
		"elevation_gain":             r.GetFloat("elevation_gain"),
		"elevation_loss":             r.GetFloat("elevation_loss"),
		"duration":                   r.GetFloat("duration"),
		"moving_duration":            r.GetFloat("moving_duration"),
		"elevation_dem":              r.GetBool("elevation_dem"),
		"file_has_elevation":         r.GetBool("file_has_elevation"),
		"difficulty":                 trailSearchDifficulty(r.GetString("difficulty")),
		"category":                   category,
		"category_id":                categoryIDValue,
		"category_icon":              categoryIcon,
		"subcategory_id":             subcategoryIDValue,
		"is_federated":               !author.GetBool("is_local"),
		"federated_category_name":    r.GetString("federated_category_name"),
		"federated_subcategory_name": r.GetString("federated_subcategory_name"),
		"completed":                  r.GetBool("completed"),
		"date":                       r.GetDateTime("date").Time().Unix(),
		"created":                    r.GetDateTime("created").Time().Unix(),
		"public":                     r.GetBool("public"),
		"thumbnail":                  thumbnail,
		"gpx":                        r.GetString("gpx"),
		"tags":                       tags,
		"polyline":                   r.GetString("polyline"),
		"domain":                     domain,
		"iri":                        r.GetString("iri"),
		"min_lat":                    bounds[0],
		"max_lat":                    bounds[1],
		"min_lon":                    bounds[2],
		"max_lon":                    bounds[3],
		"bounding_box_diagonal":      diagonal,
		"_geo": map[string]float64{
			"lat": r.GetFloat("lat"),
			"lng": r.GetFloat("lon"),
		},
	}

	if includeShares {
		document["shares"] = sharedActorIDs(r.ExpandedAll("trail_share_via_trail"))

		trailLikes := r.ExpandedAll("trail_like_via_trail")
		likeIDs := make([]string, len(trailLikes))
		for i, v := range trailLikes {
			likeIDs[i] = v.GetString("actor")
		}
		slices.Sort(likeIDs)
		document["likes"] = likeIDs
		document["like_count"] = len(trailLikes)
	}

	return document, nil
}

// trailSearchDifficulty returns the JSON value for difficulty, including an
// explicit null to clear a rating even on a partial document update.
func trailSearchDifficulty(difficulty string) any {
	switch difficulty {
	case "easy":
		return 0
	case "moderate":
		return 1
	case "difficult":
		return 2
	default:
		return nil
	}
}

func getStoredBounds(r *core.Record) [4]float64 {
	lat := r.GetFloat("lat")
	lon := r.GetFloat("lon")
	defaultBounds := [4]float64{lat, lat, lon, lon}

	minLat := r.GetFloat("min_lat")
	maxLat := r.GetFloat("max_lat")
	minLon := r.GetFloat("min_lon")
	maxLon := r.GetFloat("max_lon")
	if minLat == 0 && maxLat == 0 && minLon == 0 && maxLon == 0 && (lat != 0 || lon != 0) {
		return defaultBounds
	}

	return [4]float64{minLat, maxLat, minLon, maxLon}
}

// documentFromListRecord builds a list's search document. Its totals are
// summed from the list's trails in this database; a remote list has local
// copies of its trails once it has been opened here and fully synced.
func documentFromListRecord(app core.App, r *core.Record, author *core.Record, includeShares bool) (map[string]any, error) {
	if author == nil {
		return nil, fmt.Errorf("list %s has missing author reference %q", r.Id, r.GetString("author"))
	}

	totalElevationGain := 0.0
	totalElevationLoss := 0.0
	totalDistance := 0.0
	totalDuration := 0.0
	readable, err := listTrailsReadableByAuthor(app, author.Id, r.ExpandedAll("trails"))
	if err != nil {
		return nil, err
	}
	trails := len(readable)

	for _, t := range readable {
		totalElevationGain += t.GetFloat("elevation_gain")
		totalElevationLoss += t.GetFloat("elevation_loss")
		totalDistance += t.GetFloat("distance")
		totalDuration += t.GetFloat("duration")
	}

	domain := ""
	if !author.GetBool("is_local") {
		domain = author.GetString("domain")
	}

	document := map[string]any{
		"id":             r.Id,
		"author":         author.Id,
		"author_name":    author.GetString("preferred_username"),
		"author_avatar":  author.GetString("icon"),
		"avatar":         r.GetString("avatar"),
		"name":           r.GetString("name"),
		"description":    r.GetString("description"),
		"elevation_gain": totalElevationGain,
		"elevation_loss": totalElevationLoss,
		"distance":       totalDistance,
		"duration":       totalDuration,
		"domain":         domain,
		"public":         r.GetBool("public"),
		"created":        r.GetDateTime("created").Time().Unix(),
		"trails":         trails,
		"iri":            r.GetString("iri"),
	}

	if includeShares {
		document["shares"] = sharedActorIDs(r.ExpandedAll("list_share_via_list"))
	}

	return document, nil
}

// ActorSearchDocument builds the search document of an actor.
func ActorSearchDocument(r *core.Record) (map[string]any, error) {
	return documentFromActorRecord(r)
}

func documentFromActorRecord(r *core.Record) (map[string]any, error) {

	document := map[string]any{
		"id":                 r.Id,
		"username":           r.GetString("username"),
		"preferred_username": r.GetString("preferred_username"),
		"domain":             r.GetString("domain"),
		"iri":                r.GetString("iri"),
		"icon":               r.GetString("icon"),
		"is_local":           r.GetBool("is_local"),
	}

	return document, nil
}

// trailSearchExpands are the relations a trail's full search document reads.
var trailSearchExpands = []string{"tags", "category", "trail_share_via_trail", "trail_like_via_trail", "author"}

// TrailSearchDocuments builds the full search documents of a page of trails,
// expanding their relations together. documents[i] is nil when errs[i] says
// why record i could not be indexed.
func TrailSearchDocuments(app core.App, records []*core.Record) (documents []map[string]any, errs []error) {
	return searchDocumentsOf(app, records, trailSearchExpands,
		func(r *core.Record) (map[string]any, error) {
			return withoutBlockingShares(app, r, func() (map[string]any, error) {
				return documentFromTrailRecord(r, r.ExpandedOne("author"), true)
			})
		},
		func(r *core.Record) (map[string]any, error) { return TrailSearchDocument(app, r) })
}

// Search totals obey the list author's access, including explicitly shared
// private trails, and leave out the trails of hidden authors. Lookup shares in
// bounded batches instead of one per trail.
func listTrailsReadableByAuthor(app core.App, authorID string, trails []*core.Record) ([]*core.Record, error) {
	authors := make([]string, 0, len(trails))
	for _, trail := range trails {
		authors = append(authors, trail.GetString("author"))
	}
	hidden, err := HiddenActorIDs(app, slices.Compact(slices.Sorted(slices.Values(authors))))
	if err != nil {
		return nil, err
	}
	privateIDs := []string{}
	allowed := map[string]bool{}
	for _, trail := range trails {
		if hidden[trail.GetString("author")] {
			continue
		}
		if trail.GetBool("public") || trail.GetString("author") == authorID {
			allowed[trail.Id] = true
		} else {
			privateIDs = append(privateIDs, trail.Id)
		}
	}
	shares, err := recordsByFieldValues(app, "trail_share", "trail", privateIDs, "actor={:actor}", dbx.Params{"actor": authorID})
	if err != nil {
		return nil, err
	}
	for _, share := range shares {
		allowed[share.GetString("trail")] = true
	}
	readable := make([]*core.Record, 0, len(trails))
	for _, trail := range trails {
		if allowed[trail.Id] {
			readable = append(readable, trail)
		}
	}
	return readable, nil
}

// listSearchExpands are the relations a list's full search document reads.
var listSearchExpands = []string{"trails", "list_share_via_list", "author"}

// ListSearchDocuments is TrailSearchDocuments for lists.
func ListSearchDocuments(app core.App, records []*core.Record) (documents []map[string]any, errs []error) {
	return searchDocumentsOf(app, records, listSearchExpands,
		func(r *core.Record) (map[string]any, error) {
			return withoutBlockingShares(app, r, func() (map[string]any, error) {
				return documentFromListRecord(app, r, r.ExpandedOne("author"), true)
			})
		},
		func(r *core.Record) (map[string]any, error) { return ListSearchDocument(app, r) })
}

// ActorSearchDocuments is TrailSearchDocuments for actors, which have no
// relations to expand.
func ActorSearchDocuments(records []*core.Record) (documents []map[string]any, errs []error) {
	documents = make([]map[string]any, len(records))
	errs = make([]error, len(records))
	for i, r := range records {
		documents[i], errs[i] = documentFromActorRecord(r)
	}
	return documents, errs
}

// searchDocumentsOf expands a page of records at once and builds each
// document. When the shared expand fails, every record is built on its own,
// so the error is reported against the records it concerns.
func searchDocumentsOf(app core.App, records []*core.Record, expands []string, build, buildAlone func(*core.Record) (map[string]any, error)) ([]map[string]any, []error) {
	if len(app.ExpandRecords(records, expands, nil)) > 0 {
		build = buildAlone
	}
	documents := make([]map[string]any, len(records))
	errs := make([]error, len(records))
	for i, r := range records {
		documents[i], errs[i] = build(r)
	}
	return documents, errs
}

// TrailSearchDocument builds the full search document of a trail, as a
// rebuild indexes it.
func TrailSearchDocument(app core.App, r *core.Record) (map[string]any, error) {
	errs := app.ExpandRecord(r, []string{"tags"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand tags: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"category"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand category: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"trail_share_via_trail"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand trail_share_via_trail: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"trail_like_via_trail"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand trail_like_via_trail: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"author"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand author: %v", errs)
	}

	return withoutBlockingShares(app, r, func() (map[string]any, error) {
		return documentFromTrailRecord(r, r.ExpandedOne("author"), true)
	})
}

// IndexTrails writes the full documents of trails. Trails of a hidden author
// are left out, so no writer can bring one back.
func IndexTrails(app core.App, trails []*core.Record, client meilisearch.ServiceManager) error {
	documents := make([]map[string]any, 0, len(trails))

	for _, r := range trails {
		doc, err := TrailSearchDocument(app, r)
		if err != nil {
			return err
		}
		if ActorHidden(r.ExpandedOne("author")) {
			continue
		}

		documents = append(documents, doc)
	}
	if len(documents) == 0 {
		return nil
	}

	if _, err := client.Index("trails").AddDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

func UpdateTrail(app core.App, r *core.Record, author *core.Record, client meilisearch.ServiceManager) error {
	if author != nil {
		// The partial update below would create a document that is missing.
		if hidden, err := ActorHiddenByID(app, author.Id); err != nil || hidden {
			return err
		}
	}
	errs := app.ExpandRecord(r, []string{"tags"}, nil)
	if len(errs) > 0 {
		return fmt.Errorf("meilisearch update trail: failed to expand tags: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"category"}, nil)
	if len(errs) > 0 {
		return fmt.Errorf("meilisearch update trail: failed to expand category: %v", errs)
	}

	doc, err := documentFromTrailRecord(r, author, false)
	if err != nil {
		return err
	}
	documents := []map[string]interface{}{doc}

	if _, err = client.Index("trails").UpdateDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

// sharedActorIDs lists the actors of a record's shares sorted and without
// duplicates, the form the share hooks write, so a rebuilt document compares
// equal to one the hooks kept up to date.
func sharedActorIDs(shares []*core.Record) []string {
	actors := make([]string, 0, len(shares))
	for _, share := range shares {
		if actor := share.GetString("actor"); actor != "" {
			actors = append(actors, actor)
		}
	}
	slices.Sort(actors)
	return slices.Compact(actors)
}

// withoutBlockingShares builds a trail or list document and drops from its
// shares the actors that block the record's author, the form the share hooks
// write.
func withoutBlockingShares(app core.App, r *core.Record, build func() (map[string]any, error)) (map[string]any, error) {
	document, err := build()
	if err != nil {
		return nil, err
	}
	shares, ok := document["shares"].([]string)
	if !ok {
		return document, nil
	}
	if document["shares"], err = WithoutBlockers(app, r.GetString("author"), shares); err != nil {
		return nil, err
	}
	return document, nil
}

// UpdateTrailLikes writes a trail's likes, sorted as a rebuild writes them. A
// trail of a hidden author is left alone, because the update would create a
// document for it.
func UpdateTrailLikes(app core.App, trailId string, likes []string, client meilisearch.ServiceManager) error {
	if hidden, err := RecordAuthorHidden(app, "trails", trailId); err != nil || hidden {
		return err
	}
	likes = slices.Sorted(slices.Values(likes))
	documents := []map[string]interface{}{
		{
			"id":         trailId,
			"like_count": len(likes),
			"likes":      likes,
		},
	}
	if _, err := client.Index("trails").UpdateDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}
	return nil
}

// ListSearchDocument builds the full search document of a list, as a
// rebuild indexes it.
func ListSearchDocument(app core.App, r *core.Record) (map[string]any, error) {
	errs := app.ExpandRecord(r, []string{"trails"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand trails: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"list_share_via_list"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand list_share_via_list: %v", errs)
	}
	errs = app.ExpandRecord(r, []string{"author"}, nil)
	if len(errs) > 0 {
		return nil, fmt.Errorf("failed to expand author: %v", errs)
	}

	return withoutBlockingShares(app, r, func() (map[string]any, error) {
		return documentFromListRecord(app, r, r.ExpandedOne("author"), true)
	})
}

// IndexLists writes the full documents of lists. Lists of a hidden author are
// left out.
func IndexLists(app core.App, lists []*core.Record, client meilisearch.ServiceManager) error {
	documents := make([]map[string]any, 0, len(lists))

	for _, r := range lists {
		doc, err := ListSearchDocument(app, r)
		if err != nil {
			return err
		}
		if ActorHidden(r.ExpandedOne("author")) {
			continue
		}
		documents = append(documents, doc)
	}
	if len(documents) == 0 {
		return nil
	}
	if _, err := client.Index("lists").AddDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

func UpdateList(app core.App, r *core.Record, author *core.Record, client meilisearch.ServiceManager) error {
	if author != nil {
		if hidden, err := ActorHiddenByID(app, author.Id); err != nil || hidden {
			return err
		}
	}
	errs := app.ExpandRecord(r, []string{"trails"}, nil)
	if len(errs) > 0 {
		return fmt.Errorf("failed to expand trails: %v", errs)
	}

	documents, err := documentFromListRecord(app, r, author, false)
	if err != nil {
		return err
	}

	if _, err = client.Index("lists").UpdateDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

// IndexActors writes actor documents. Hidden actors are left out; the state is
// read from the database, as the records may be older than a suspension.
func IndexActors(app core.App, actors []*core.Record, client meilisearch.ServiceManager) error {
	documents := make([]map[string]any, 0, len(actors))

	for _, r := range actors {
		if hidden, err := ActorHiddenByID(app, r.Id); err != nil || hidden {
			if err != nil {
				return err
			}
			continue
		}
		doc, err := documentFromActorRecord(r)
		if err != nil {
			return err
		}
		documents = append(documents, doc)
	}
	if len(documents) == 0 {
		return nil
	}
	if _, err := client.Index("actors").AddDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

// UpdateActor rewrites the document of an actor, unless the actor is hidden.
func UpdateActor(app core.App, r *core.Record, client meilisearch.ServiceManager) error {
	if hidden, err := ActorHiddenByID(app, r.Id); err != nil || hidden {
		return err
	}
	documents, err := documentFromActorRecord(r)
	if err != nil {
		return err
	}

	if _, err = client.Index("actors").UpdateDocuments(documents, SearchWriteOptions); err != nil {
		return err
	}

	return nil
}

func GenerateMeilisearchToken(rules map[string]interface{}, client meilisearch.ServiceManager) (string, error) {
	var apiKeyUid string
	var apiKey string

	keys, err := client.GetKeys(&meilisearch.KeysQuery{Limit: 20})
	if err != nil {
		return "", fmt.Errorf("meilisearch connection error: %w", err)
	}

	for _, k := range keys.Results {
		for _, action := range k.Actions {
			if action == "search" || k.Name == "Default Search API Key" {
				apiKeyUid = k.UID
				apiKey = k.Key
				break
			}
		}
		if apiKey != "" {
			break
		}
	}

	if apiKey == "" || apiKeyUid == "" {
		return "", errors.New("unable to locate a valid search API key")
	}

	expiresAt := time.Now().Add(24 * time.Hour)

	options := &meilisearch.TenantTokenOptions{
		APIKey:    apiKey,
		ExpiresAt: expiresAt,
	}

	return client.GenerateTenantToken(apiKeyUid, rules, options)
}
