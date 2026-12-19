package util

import (
	"fmt"
	"net/url"
	"strings"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

// IRIHasRecordIdentity recognizes the stable path used when this instance
// creates an object. Remote copies receive a different database ID.
func IRIHasRecordIdentity(iri, collection, id string) bool {
	kind := map[string]string{"trails": "trail", "lists": "list", "summit_logs": "summit-log", "comments": "comment", "waypoints": "waypoint"}[collection]
	parsed, err := url.Parse(iri)
	return err == nil && kind != "" && id != "" && parsed.Host != "" && parsed.User == nil &&
		(parsed.Scheme == "http" || parsed.Scheme == "https") && parsed.RawQuery == "" && parsed.Fragment == "" &&
		parsed.EscapedPath() == parsed.Path && strings.HasSuffix(parsed.Path, "/api/v1/"+kind+"/"+id)
}

func ValidateRemoteObjectAuthor(actor *core.Record, iri string, attribution pub.Item) error {
	object, objectErr := url.Parse(iri)
	signer, signerErr := url.Parse(actor.GetString("iri"))
	if actor.GetBool("is_local") || objectErr != nil || signerErr != nil || object.User != nil || signer.User != nil ||
		(object.Scheme != "http" && object.Scheme != "https") || (signer.Scheme != "http" && signer.Scheme != "https") ||
		object.Host == "" || !strings.EqualFold(object.Host, signer.Host) || IsLocalIRI(iri) {
		return fmt.Errorf("inbound object origin does not match its author")
	}
	if attribution != nil && ItemID(attribution) != actor.GetString("iri") {
		return fmt.Errorf("inbound object attribution does not match its author")
	}
	return nil
}

// RecordHasLocalIdentity includes objects created before an ORIGIN change.
// A local author alone does not establish provenance for a historical cache.
func RecordHasLocalIdentity(app core.App, record *core.Record) bool {
	if IsLocalIRI(record.GetString("iri")) {
		return true
	}
	if !IRIHasRecordIdentity(record.GetString("iri"), record.Collection().Name, record.Id) {
		return false
	}

	author, err := app.FindRecordById("activitypub_actors", record.GetString("author"))
	return err == nil && author.GetBool("is_local")
}

// InboxBelongsToActor tells whether an actor's inbox is on the actor's own
// server: the hosts are equal or the inbox is on a subdomain of the actor's
// host, as with threads.net and www.threads.net. An actor document names its
// inbox freely, so an inbox elsewhere may belong to somebody else, and so may
// one on a parent domain, which a hosting platform shares with its customers.
func InboxBelongsToActor(actorIRI, inbox string) bool {
	actor, err := url.Parse(actorIRI)
	if err != nil {
		return false
	}
	target, err := url.Parse(inbox)
	if err != nil {
		return false
	}
	a, b := strings.ToLower(actor.Hostname()), strings.ToLower(target.Hostname())
	if a == "" || b == "" || actor.Port() != target.Port() {
		return false
	}
	return a == b || strings.HasSuffix(b, "."+a)
}
