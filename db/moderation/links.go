package moderation

import (
	"net/url"
	"os"
	"strings"

	"github.com/pocketbase/pocketbase/core"
)

// websiteURL is the address of a reported object on the website, or empty when
// there is none. trail is the trail a comment or summit log belongs to, and
// trailAuthor its author; for a list or a profile the author is the owner.
func websiteURL(kind string, record *core.Record, author *Person, trail *core.Record, trailAuthor *Person) string {
	origin := strings.TrimRight(os.Getenv("ORIGIN"), "/")
	if record == nil || author == nil || origin == "" {
		return ""
	}
	var address string
	switch kind {
	case "trail":
		address = "/trail/view/" + url.PathEscape(author.Handle) + "/" + url.PathEscape(record.Id)
	case "list":
		address = "/lists/" + url.PathEscape(author.Handle) + "/" + url.PathEscape(record.Id)
	case "actor":
		address = "/profile/" + url.PathEscape(author.Handle)
	case "summit_log", "comment":
		if trail == nil || trailAuthor == nil {
			return ""
		}
		address = "/trail/view/" + url.PathEscape(trailAuthor.Handle) + "/" + url.PathEscape(trail.Id)
		if kind == "comment" {
			address += "?t=2"
		}
	default:
		return ""
	}
	if full := origin + address; strings.HasPrefix(full, "http://") || strings.HasPrefix(full, "https://") {
		return full
	}
	return ""
}

// dashboardUserURL is the address of the user record behind a local account in
// the dashboard, or empty for an account of another server.
func dashboardUserURL(actor *core.Record) string {
	if actor == nil || !actor.GetBool("is_local") || actor.GetString("user") == "" {
		return ""
	}
	return "/_/#/collections?collection=users&record=" + url.QueryEscape(actor.GetString("user"))
}
