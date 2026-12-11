package util

// ReportKindCollections maps the kind of a reported object to the collection
// that holds it.
var ReportKindCollections = map[string]string{
	"trail":      "trails",
	"list":       "lists",
	"summit_log": "summit_logs",
	"comment":    "comments",
	"actor":      "activitypub_actors",
}

// MaxReportsPerHour is how many reports one user can store within any 60
// minutes.
const MaxReportsPerHour = 20
