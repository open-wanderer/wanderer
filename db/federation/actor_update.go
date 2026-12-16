package federation

import (
	"encoding/json"
	"fmt"
	"os"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"

	"pocketbase/util"
)

// actorUpdateObject is the account's own document as it goes out in an
// Update. It has the fields and values of the document the website serves at
// the account's address, apart from the context, so a server that reads either
// gets the same account. Encoding is done by hand: the typed actor has no
// place for the suspended marker and spells time and empty values its own way.
type actorUpdateObject struct {
	pub.Actor
	document actorUpdateDocument
}

type actorUpdateDocument struct {
	ID                        string         `json:"id"`
	Type                      string         `json:"type"`
	Inbox                     string         `json:"inbox"`
	Outbox                    string         `json:"outbox"`
	Summary                   *string        `json:"summary,omitempty"`
	Name                      *string        `json:"name,omitempty"`
	PreferredUsername         string         `json:"preferredUsername"`
	Followers                 string         `json:"followers"`
	Following                 string         `json:"following"`
	ManuallyApprovesFollowers bool           `json:"manuallyApprovesFollowers"`
	URL                       string         `json:"url"`
	Published                 string         `json:"published"`
	Suspended                 bool           `json:"suspended,omitempty"`
	Icon                      *actorIcon     `json:"icon,omitempty"`
	PublicKey                 actorPublicKey `json:"publicKey"`
}

type actorIcon struct {
	Type string `json:"type"`
	URL  string `json:"url,omitempty"`
}

type actorPublicKey struct {
	ID           string `json:"id"`
	Owner        string `json:"owner"`
	PublicKeyPem string `json:"publicKeyPem"`
}

func (o actorUpdateObject) MarshalJSON() ([]byte, error) {
	return json.Marshal(o.document)
}

// buildActorUpdateObject reads the account's document from the stored rows.
// While the account is suspended it has the marker and no name, bio or
// picture; otherwise it has them and no marker.
func buildActorUpdateObject(app core.App, actor *core.Record, origin string) (actorUpdateObject, error) {
	userID := actor.GetString("user")
	user, err := app.FindRecordById("users", userID)
	if err != nil {
		return actorUpdateObject{}, fmt.Errorf("user of actor %s: %w", actor.Id, err)
	}
	iri := actor.GetString("iri")

	document := actorUpdateDocument{
		ID:                        iri,
		Type:                      string(pub.PersonType),
		Inbox:                     iri + "/inbox",
		Outbox:                    iri + "/outbox",
		PreferredUsername:         actor.GetString("preferred_username"),
		Followers:                 iri + "/followers",
		Following:                 iri + "/following",
		ManuallyApprovesFollowers: false,
		URL:                       fmt.Sprintf("%s/profile/@%s", origin, actor.GetString("preferred_username")),
		Published:                 user.GetDateTime("created").Time().UTC().Format("2006-01-02T15:04:05.000Z"),
		PublicKey: actorPublicKey{
			ID:           iri + "#main-key",
			Owner:        iri,
			PublicKeyPem: actor.GetString("public_key"),
		},
	}

	if util.ActorHidden(actor) {
		document.Suspended = true
	} else {
		var bio string
		if settings, err := app.FindFirstRecordByData("settings", "user", userID); err == nil {
			bio = settings.GetString("bio")
		}
		name := actor.GetString("username")
		document.Summary = &bio
		document.Name = &name
		document.Icon = &actorIcon{Type: "Image"}
		if avatar := user.GetString("avatar"); avatar != "" {
			document.Icon.URL = fmt.Sprintf("%s/api/v1/files/users/%s/%s", origin, user.Id, avatar)
		}
	}

	object := actorUpdateObject{document: document}
	object.ID = pub.ID(iri)
	object.Type = pub.PersonType
	return object, nil
}

// CreateActorUpdateActivity tells recipients that a local account changed:
// the Update carries the account's document, with the suspended marker while
// the account is suspended here and without it otherwise. It stores the
// activity and delivers it signed by the account. Nothing is sent for an
// account of another server.
func CreateActorUpdateActivity(app core.App, actor *core.Record, recipients []string) error {
	if !actor.GetBool("is_local") || util.IsInstanceActor(actor) {
		return nil
	}
	recipients = remoteInboxes(recipients)
	if len(recipients) == 0 {
		return nil
	}

	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}

	object, err := buildActorUpdateObject(app, actor, origin)
	if err != nil {
		return err
	}

	collection, err := app.FindCollectionByNameOrId("activitypub_activities")
	if err != nil {
		return err
	}

	recordId := security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)

	id := fmt.Sprintf("%s/api/v1/activitypub/activity/%s", origin, recordId)
	to := "https://www.w3.org/ns/activitystreams#Public"
	cc := actor.GetString("iri") + "/followers"
	iri := actor.GetString("iri")
	published := time.Now()

	record := core.NewRecord(collection)
	record.Set("id", recordId)
	record.Set("iri", id)
	record.Set("type", string(pub.UpdateType))
	record.Set("to", to)
	record.Set("cc", cc)
	record.Set("object", object)
	record.Set("actor", iri)
	record.Set("published", published)

	if err := app.Save(record); err != nil {
		return err
	}

	activity := pub.ActivityNew(pub.IRI(id), pub.UpdateType, object)
	activity.Actor = pub.IRI(iri)
	activity.To = pub.ItemCollection{pub.IRI(to)}
	activity.CC = pub.ItemCollection{pub.IRI(cc)}
	activity.Published = published

	return PostActivity(app, actor, activity, recipients)
}
