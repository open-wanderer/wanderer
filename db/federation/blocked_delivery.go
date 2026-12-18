package federation

import (
	"net/url"
	"strings"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/util"
)

// withoutBlockerServer drops every recipient on the server of contentAuthor
// when contentAuthor is a remote user who blocks sender. Content attached to
// the blocker's own object would be shown to the blocker through any inbox of
// that server. A failed lookup is returned so the caller sends nothing.
func withoutBlockerServer(app core.App, sender, contentAuthor *core.Record, recipients []string) ([]string, error) {
	if contentAuthor == nil || sender == nil || contentAuthor.GetBool("is_local") {
		return recipients, nil
	}
	blocks, err := util.LookupBlock(app, contentAuthor.Id, sender.Id)
	if err != nil {
		return nil, err
	}
	if !blocks {
		return recipients, nil
	}
	host := inboxHost(contentAuthor.GetString("iri"))
	kept := make([]string, 0, len(recipients))
	for _, recipient := range recipients {
		if host == "" || inboxHost(recipient) != host {
			kept = append(kept, recipient)
		}
	}
	return kept, nil
}

func inboxHost(address string) string {
	parsed, err := url.Parse(address)
	if err != nil {
		return ""
	}
	return strings.ToLower(parsed.Host)
}
