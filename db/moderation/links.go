package moderation

import (
	"net/url"

	"github.com/pocketbase/pocketbase/core"
)

// dashboardUserURL is the address of the user record behind a local account in
// the dashboard, or empty for an account of another server.
func dashboardUserURL(actor *core.Record) string {
	if actor == nil || !actor.GetBool("is_local") || actor.GetString("user") == "" {
		return ""
	}
	return "/_/#/collections?collection=users&record=" + url.QueryEscape(actor.GetString("user"))
}
