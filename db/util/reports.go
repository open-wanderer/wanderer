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

const (
	// MaxReportCommentLength is the longest comment a reporter can write.
	MaxReportCommentLength = 1000
	// MaxReportAttachmentSize is the largest image a report can carry.
	MaxReportAttachmentSize = 10 << 20
	// MaxReportsPerHour is how many reports one user can store within any 60
	// minutes.
	MaxReportsPerHour = 20
	// MaxReportSnapshotSize bounds the stored text snapshot of the content.
	MaxReportSnapshotSize = 1 << 20
)
