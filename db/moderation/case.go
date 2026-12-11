package moderation

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/url"
	"slices"
	"strings"

	"pocketbase/hooks"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrNoCase is returned when no report names the object.
var ErrNoCase = errors.New("no report names this object")

// How a report relates to the content as it is now.
const (
	compareSame    = "same"
	compareChanged = "changed"
	compareDropped = "dropped"
	compareGone    = "gone"
)

// File names a stored file; the page builds the address with its own token.
type File struct {
	Collection string `json:"collection"`
	Record     string `json:"record"`
	File       string `json:"file"`
}

// Author is the account that owns the reported object.
type Author struct {
	Person
	SuspendedHere     bool   `json:"suspended_here"`
	SuspendedByOrigin bool   `json:"suspended_by_origin"`
	OpenReports       int64  `json:"open_reports"`
	DashboardURL      string `json:"dashboard_url"`
}

// Report is one report of a case. Compare says how the content relates to what
// the report saved: Changed holds the saved value of every field that differs,
// MarkupOnly and TooLong name fields that can not be shown as a change.
type Report struct {
	ID                string   `json:"id"`
	Category          string   `json:"category"`
	Comment           string   `json:"comment"`
	Reporter          *Person  `json:"reporter"`
	Created           string   `json:"created"`
	Status            string   `json:"status"`
	Action            string   `json:"action"`
	ResolvedAt        string   `json:"resolved_at"`
	Attachment        *File    `json:"attachment"`
	AttachmentDropped bool     `json:"attachment_dropped"`
	Compare           string   `json:"compare"`
	Changed           []Field  `json:"changed"`
	MarkupOnly        []string `json:"markup_only"`
	TooLong           []string `json:"too_long"`
}

// Current is the content as it is now.
type Current struct {
	Fields []Field `json:"fields"`
	Photos []File  `json:"photos"`
}

// LastSaved is the newest saved copy of content that is gone.
type LastSaved struct {
	TakenAt string  `json:"taken_at"`
	Fields  []Field `json:"fields"`
}

// Case is a reported object with all its reports, oldest first. SeenUntil is
// the stored time of the newest open report, in the form Dismiss reads, so a
// report that arrives later is never closed by what an admin has not seen.
type Case struct {
	Kind            string     `json:"kind"`
	IRI             string     `json:"iri"`
	Title           string     `json:"title"`
	Exists          bool       `json:"exists"`
	IsLocal         bool       `json:"is_local"`
	Host            string     `json:"host"`
	Locked          bool       `json:"locked"`
	WebsiteURL      string     `json:"website_url"`
	PostedImageHost string     `json:"posted_image_host"`
	Author          *Author    `json:"author"`
	OpenCount       int        `json:"open_count"`
	SeenUntil       string     `json:"seen_until"`
	Current         *Current   `json:"current"`
	LastSaved       *LastSaved `json:"last_saved"`
	Reports         []Report   `json:"reports"`
}

type reportRecord struct {
	ID                string `db:"id"`
	Category          string `db:"category"`
	Comment           string `db:"comment"`
	Reporter          string `db:"reporter"`
	Created           string `db:"created"`
	Status            string `db:"status"`
	Action            string `db:"action"`
	ResolvedAt        string `db:"resolved_at"`
	Attachment        string `db:"attachment"`
	AttachmentDropped bool   `db:"attachment_dropped"`
	Snapshot          string `db:"snapshot"`
}

// HasReports reports whether any report, open or resolved, names the object.
func HasReports(app core.App, kind, iri string) (bool, error) {
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri}").
		Bind(dbx.Params{"kind": kind, "iri": iri}).Row(&count)
	return count > 0, err
}

// LoadCase returns the reports of one object, found by its kind and address,
// with the content as it is now. Content that is private by now is shown, since
// the one who reviews it is an admin.
func LoadCase(app core.App, kind, iri string) (*Case, error) {
	if !ValidKind(kind) {
		return nil, ErrUnknownKind
	}
	var records []reportRecord
	err := app.DB().NewQuery(`SELECT id, category, comment, reporter, created, status,
		COALESCE(action, '') AS action, COALESCE(resolved_at, '') AS resolved_at,
		COALESCE(attachment, '') AS attachment, COALESCE(attachment_dropped, 0) AS attachment_dropped,
		COALESCE(CAST(snapshot AS TEXT), '') AS snapshot
		FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri} ORDER BY created, id`).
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
	record, contentAuthor, err := hooks.FindReportedContent(app, kind, iri)
	if err != nil {
		return nil, err
	}
	found := &Case{Kind: kind, IRI: iri, Title: title, Exists: record != nil, Reports: []Report{}}

	var now map[string]any
	if record != nil {
		if now, err = currentSnapshot(app, kind, record, contentAuthor); err != nil {
			return nil, err
		}
		if author == nil && contentAuthor != nil {
			author = personFromActor(contentAuthor)
		}
		if found.Title == "" {
			found.Title = titleOf(now)
		}
		found.Current = &Current{Fields: withoutPictures(snapshotFields(kind, now))}
		if found.Current.Photos, err = currentPhotos(app, kind, record); err != nil {
			return nil, err
		}
		found.PostedImageHost = postedImageHost(kind, record)
		if found.WebsiteURL, err = linkOf(app, known, kind, record, contentAuthor); err != nil {
			return nil, err
		}
	}

	if author != nil {
		found.IsLocal, found.Host = author.IsLocal, author.Host
		if found.Author, err = authorOf(app, author); err != nil {
			return nil, err
		}
	} else {
		found.IsLocal = util.IsLocalIRI(iri)
		if address, err := url.Parse(iri); err == nil {
			found.Host = address.Host
		}
	}
	if err := app.DB().NewQuery("SELECT COUNT(*) > 0 FROM tombstones WHERE iri = {:iri}").
		Bind(dbx.Params{"iri": iri}).Row(&found.Locked); err != nil {
		return nil, err
	}

	var newest map[string]any
	for _, record := range records {
		reporter, err := known.get(record.Reporter)
		if err != nil {
			return nil, err
		}
		if record.Status == "open" {
			found.OpenCount++
			found.SeenUntil = record.Created
		}
		saved := parseSnapshot(record.Snapshot)
		if saved != nil {
			newest = saved
		}
		report := Report{
			ID:                record.ID,
			Category:          record.Category,
			Comment:           record.Comment,
			Reporter:          reporter,
			Created:           isoTime(record.Created),
			Status:            record.Status,
			Action:            record.Action,
			ResolvedAt:        isoTime(record.ResolvedAt),
			AttachmentDropped: record.AttachmentDropped,
			Changed:           []Field{},
			MarkupOnly:        []string{},
			TooLong:           []string{},
		}
		if record.Attachment != "" && !record.AttachmentDropped {
			report.Attachment = &File{Collection: "reports", Record: record.ID, File: record.Attachment}
		}
		switch {
		case saved == nil:
			report.Compare = compareDropped
		case !found.Exists:
			report.Compare = compareGone
		default:
			report.Compare = compareSame
			if result := compareSnapshot(kind, saved, now); result.differs() {
				report.Compare = compareChanged
				report.Changed, report.MarkupOnly, report.TooLong = result.Changed, result.MarkupOnly, result.TooLong
			}
		}
		found.Reports = append(found.Reports, report)
	}
	if !found.Exists && newest != nil {
		found.LastSaved = &LastSaved{TakenAt: textOf(newest["taken_at"]), Fields: snapshotFields(kind, newest)}
	}
	return found, nil
}

// currentSnapshot describes the content now in the shape of a saved copy. Both
// are read as decoded JSON, so their values have the same types.
func currentSnapshot(app core.App, kind string, record, author *core.Record) (map[string]any, error) {
	built, err := hooks.CurrentContent(app, kind, record, author)
	if err != nil {
		return nil, err
	}
	encoded, err := json.Marshal(built)
	if err != nil {
		return nil, err
	}
	var decoded map[string]any
	return decoded, json.Unmarshal(encoded, &decoded)
}

// parseSnapshot reads a stored copy. A copy that was dropped, and anything that
// is not an object, gives nil.
func parseSnapshot(stored string) map[string]any {
	var snapshot map[string]any
	if json.Unmarshal([]byte(stored), &snapshot) != nil {
		return nil
	}
	return snapshot
}

// titleOf names an object from a copy of it.
func titleOf(snapshot map[string]any) string {
	switch {
	case strings.TrimSpace(textOf(snapshot["name"])) != "":
		return cut(strings.Join(strings.Fields(textOf(snapshot["name"])), " "), titleLimit)
	case strings.TrimSpace(textOf(snapshot["text"])) != "":
		return excerpt(textOf(snapshot["text"]), titleLimit)
	default:
		username := textOf(snapshot["username"])
		if username == "" {
			username = textOf(snapshot["preferred_username"])
		}
		return cut(strings.Join(strings.Fields(username), " "), titleLimit)
	}
}

func withoutPictures(fields []Field) []Field {
	return slices.DeleteFunc(fields, func(field Field) bool { return field.Key == "photos" || field.Key == "avatar" })
}

// currentPhotos lists the stored pictures of the content. The picture of a
// profile of another server is a link to that server and is not listed.
func currentPhotos(app core.App, kind string, record *core.Record) ([]File, error) {
	photos := []File{}
	add := func(collection, id string, names ...string) {
		for _, name := range names {
			photos = append(photos, File{Collection: collection, Record: id, File: name})
		}
	}
	switch kind {
	case "trail", "summit_log":
		add(record.Collection().Name, record.Id, record.GetStringSlice("photos")...)
	case "list":
		if avatar := record.GetString("avatar"); avatar != "" {
			add("lists", record.Id, avatar)
		}
	case "actor":
		if !record.GetBool("is_local") {
			break
		}
		user, err := app.FindRecordById("users", record.GetString("user"))
		if errors.Is(err, sql.ErrNoRows) {
			break
		}
		if err != nil {
			return nil, err
		}
		if avatar := user.GetString("avatar"); avatar != "" {
			add("users", user.Id, avatar)
		}
	}
	return photos, nil
}

// postedImageHost is the host that serves the picture of a profile of another
// server, empty for anything else.
func postedImageHost(kind string, record *core.Record) string {
	if kind != "actor" || record.GetBool("is_local") || record.GetString("icon") == "" {
		return ""
	}
	if address, err := url.Parse(record.GetString("icon")); err == nil && address.Host != "" {
		return address.Host
	}
	return record.GetString("domain")
}

// linkOf builds the address of the content on the website.
func linkOf(app core.App, known *people, kind string, record, contentAuthor *core.Record) (string, error) {
	var owner *Person
	if contentAuthor != nil {
		owner = personFromActor(contentAuthor)
	}
	var trail *core.Record
	var trailAuthor *Person
	if kind == "comment" || kind == "summit_log" {
		var err error
		trail, err = app.FindRecordById("trails", record.GetString("trail"))
		if errors.Is(err, sql.ErrNoRows) {
			return "", nil
		}
		if err != nil {
			return "", err
		}
		if trailAuthor, err = known.get(trail.GetString("author")); err != nil {
			return "", err
		}
	}
	return websiteURL(kind, record, owner, trail, trailAuthor), nil
}

// authorOf adds to a person what the page needs to act on the account.
func authorOf(app core.App, person *Person) (*Author, error) {
	author := &Author{Person: *person}
	actor, err := app.FindRecordById("activitypub_actors", person.ID)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return author, nil
		}
		return nil, err
	}
	author.SuspendedHere = actor.GetString("suspended_at") != ""
	author.SuspendedByOrigin = actor.GetBool("origin_suspended")
	author.DashboardURL = dashboardUserURL(actor)
	if author.DashboardURL != "" {
		if _, err := app.FindRecordById("users", actor.GetString("user")); err != nil {
			if !errors.Is(err, sql.ErrNoRows) {
				return nil, err
			}
			author.DashboardURL = ""
		}
	}
	if author.OpenReports, err = CountOpenForActor(app, person.ID); err != nil {
		return nil, err
	}
	return author, nil
}
