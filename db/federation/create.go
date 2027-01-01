package federation

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"slices"
	"strconv"
	"strings"
	"time"

	"pocketbase/services/routeimage"
	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/security"
	"golang.org/x/net/html"
)

func CreateTrailActivity(app core.App, ctx context.Context, trail *core.Record, typ pub.ActivityVocabularyType) error {
	if !trail.GetBool("public") {
		// only broadcast the trail if it is public
		return nil
	}
	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}

	trailAuthor, err := app.FindRecordById("activitypub_actors", trail.GetString("author"))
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

	mentionedActors, err := ActorsFromMentions(app, ctx, trail.GetString("description"))
	if err != nil {
		return err
	}

	mentions := []string{}
	cc := pub.ItemCollection{pub.IRI(trailAuthor.GetString("followers"))}
	tags := pub.ItemCollection{}
	for _, m := range mentionedActors {
		inbox := m.GetString("inbox")
		mention := pub.MentionNew(pub.IRI(m.GetString("iri")))
		mention.Href = pub.IRI(m.GetString("iri"))
		mention.Name = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("@%s@%s", m.GetString("preferred_username"), m.GetString("domain"))))
		tags.Append(mention)

		mentions = append(mentions, inbox)
		cc.Append(pub.IRI(inbox))
	}

	trailObject, err := util.ObjectFromTrail(app, trail, &tags)
	if err != nil {
		return err
	}

	activity := pub.ActivityNew(pub.IRI(id), typ, trailObject)
	activity.Actor = pub.IRI(trailAuthor.GetString("iri"))
	activity.To = pub.ItemCollection{pub.IRI(to)}
	activity.CC = cc
	// GoToSocial reads visibility from the object's to/cc.
	trailObject.To = activity.To
	trailObject.CC = activity.CC
	activity.Published = time.Now()

	record := core.NewRecord(collection)
	record.Set("id", recordId)
	record.Set("iri", id)
	record.Set("to", []string{to})
	record.Set("cc", cc)
	record.Set("type", string(typ))
	record.Set("object", trailObject)
	record.Set("actor", trailAuthor.GetString("iri"))
	record.Set("published", time.Now())

	err = app.Save(record)
	if err != nil {
		return err
	}

	inboxes, err := followerInboxes(app, trailAuthor.Id)
	if err != nil {
		return err
	}
	recipients := append(mentions, inboxes...)

	// Also deliver to peer instances.
	instanceInboxes, err := instanceFollowerInboxes(app)
	if err != nil {
		return err
	}
	recipients = append(recipients, instanceInboxes...)

	return PostActivity(app, trailAuthor, activity, recipients)
}

func CreateCommentActivity(app core.App, ctx context.Context, comment *core.Record, typ pub.ActivityVocabularyType) error {
	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}

	// author of the comment
	commentAuthor, err := app.FindRecordById("activitypub_actors", comment.GetString("author"))
	if err != nil {
		return err
	}

	commentTrail, err := app.FindRecordById("trails", comment.GetString("trail"))
	if err != nil {
		return err
	}
	// No fanout for comments on private trails.
	if !commentTrail.GetBool("public") {
		return nil
	}
	commentTrailAuthor, err := app.FindRecordById("activitypub_actors", commentTrail.GetString("author"))
	if err != nil {
		return err
	}

	activityRecordId := security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)

	id := fmt.Sprintf("%s/api/v1/activitypub/activity/%s", origin, activityRecordId)
	to := pub.ItemCollection{pub.IRI("https://www.w3.org/ns/activitystreams#Public")}

	// someone else commented on the trail -> inform the trail's author
	if commentAuthor.Id != commentTrailAuthor.Id {
		to.Append(pub.IRI(commentTrailAuthor.GetString("iri")))
	}

	mentionedActors, err := ActorsFromMentions(app, ctx, comment.GetString("text"))
	if err != nil {
		return err
	}
	recipients := []string{}
	tags := pub.ItemCollection{}
	for _, m := range mentionedActors {
		mention := pub.MentionNew(pub.IRI(m.GetString("iri")))
		mention.Href = pub.IRI(m.GetString("iri"))
		mention.Name = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("@%s@%s", m.GetString("preferred_username"), m.GetString("domain"))))
		tags.Append(mention)

		recipients = append(recipients, m.GetString("inbox"))
	}
	// Only a remote trail author needs HTTP delivery.
	if !commentTrailAuthor.GetBool("is_local") {
		recipients = append(recipients, commentTrailAuthor.GetString("inbox"))
	}

	// Deliver to the comment author's followers.
	followerInboxList, err := followerInboxes(app, commentAuthor.Id)
	if err != nil {
		return err
	}
	recipients = append(recipients, followerInboxList...)

	cc := pub.ItemCollection{}
	for _, r := range recipients {
		cc.Append(pub.IRI(r))
	}

	author := commentAuthor.GetString("iri")

	commentObject, err := util.ObjectFromComment(app, comment, &tags)
	if err != nil {
		return err
	}

	activity := pub.ActivityNew(pub.IRI(id), typ, commentObject)
	activity.Actor = pub.IRI(author)
	activity.To = to
	activity.CC = cc
	// GoToSocial reads visibility from the object's to/cc.
	commentObject.To = activity.To
	commentObject.CC = activity.CC
	activity.Published = time.Now()
	activity.Object = commentObject

	collection, err := app.FindCollectionByNameOrId("activitypub_activities")
	if err != nil {
		return err
	}

	record := core.NewRecord(collection)
	record.Set("id", activityRecordId)
	record.Set("iri", id)
	record.Set("to", to)
	record.Set("cc", recipients)
	record.Set("type", string(typ))
	record.Set("object", commentObject)
	record.Set("actor", author)
	record.Set("published", time.Now())

	err = app.Save(record)
	if err != nil {
		return err
	}

	// Also deliver to peer instances.
	instanceInboxes, err := instanceFollowerInboxes(app)
	if err != nil {
		return err
	}
	recipients = append(recipients, instanceInboxes...)

	// The in-process delivery is what notifies a local trail author.
	if commentTrailAuthor.GetBool("is_local") && commentTrailAuthor.Id != commentAuthor.Id {
		recipients = append(recipients, commentTrailAuthor.GetString("inbox"))
	}

	return PostActivity(app, commentAuthor, activity, recipients)

}

func CreateSummitLogActivity(app core.App, ctx context.Context, summitLog *core.Record, typ pub.ActivityVocabularyType) error {
	if summitLog.GetBool("federation_suppressed") {
		return nil
	}

	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}

	summitLogAuthor, err := app.FindRecordById("activitypub_actors", summitLog.GetString("author"))
	if err != nil {
		return err
	}

	var summitLogAuthorId string
	// first check if we find the trail locally
	summitLogTrail, err := app.FindRecordById("trails", summitLog.GetString("trail"))
	if err != nil {
		return err
	}
	if !summitLogTrail.GetBool("public") {
		// only broadcast the log if the trail it belongs to is public
		return nil
	}
	summitLogAuthorId = summitLogTrail.GetString("author")

	summitLogTrailAuthor, err := app.FindRecordById("activitypub_actors", summitLogAuthorId)
	if err != nil {
		return err
	}

	collection, err := app.FindCollectionByNameOrId("activitypub_activities")
	if err != nil {
		return err
	}

	var trailIRI pub.IRI
	trailIRI = pub.IRI(summitLogTrail.GetString("iri"))

	recordId := security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)

	id := fmt.Sprintf("%s/api/v1/activitypub/activity/%s", origin, recordId)
	to := pub.ItemCollection{pub.IRI("https://www.w3.org/ns/activitystreams#Public")}

	// someone else created the summit log on the trail -> inform the trail's author
	if summitLogAuthor.Id != summitLogTrailAuthor.Id {
		to.Append(pub.IRI(summitLogTrailAuthor.GetString("iri")))
	}

	mentionedActors, err := ActorsFromMentions(app, ctx, summitLog.GetString("text"))
	if err != nil {
		return err
	}

	mentions := []string{}
	cc := pub.ItemCollection{pub.IRI(summitLogAuthor.GetString("followers"))}
	mentionTags := pub.ItemCollection{}
	for _, m := range mentionedActors {
		inbox := m.GetString("inbox")
		mention := pub.MentionNew(pub.IRI(m.GetString("iri")))
		mention.Href = pub.IRI(m.GetString("iri"))
		mention.Name = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("@%s@%s", m.GetString("preferred_username"), m.GetString("domain"))))
		mentionTags.Append(mention)

		mentions = append(mentions, inbox)
		cc.Append(pub.IRI(inbox))
	}

	photos := routeimage.WithoutPlaceholder(summitLog.GetStringSlice("photos"))

	gpx := ""
	if summitLog.GetString("gpx") != "" {
		gpx = fmt.Sprintf("%s/api/v1/files/summit_logs/%s/%s", origin, summitLog.Id, summitLog.GetString("gpx"))
	}

	attachments := make(pub.ItemCollection, 0, len(photos)+1)
	for i := range len(photos) {
		iri := fmt.Sprintf("%s/api/v1/files/summit_logs/%s/%s", origin, summitLog.Id, photos[i])
		attachments.Append(pub.Document{
			Type:      pub.ImageType,
			MediaType: "image/jpeg",
			URL:       pub.IRI(iri),
		})
	}
	if gpx != "" {
		attachments.Append(pub.Document{
			Type:      pub.DocumentType,
			MediaType: "application/xml+gpx",
			URL:       pub.IRI(gpx),
		})
	}

	tags := pub.ItemCollection{
		pub.Object{
			Type:    pub.NoteType,
			Name:    pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "elevation_gain")),
			Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("%fm", summitLog.GetFloat("elevation_gain")))),
		},
		pub.Object{
			Type:    pub.NoteType,
			Name:    pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "elevation_loss")),
			Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("%fm", summitLog.GetFloat("elevation_loss")))),
		},
		pub.Object{
			Type:    pub.NoteType,
			Name:    pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "distance")),
			Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("%fm", summitLog.GetFloat("distance")))),
		},
		pub.Object{
			Type:    pub.NoteType,
			Name:    pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "duration")),
			Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, fmt.Sprintf("%fm", summitLog.GetFloat("duration")))),
		},
	}

	for _, m := range mentionTags {
		tags.Append(m)
	}

	logObject := pub.ObjectNew(pub.NoteType)

	logObject.Content = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, summitLog.GetString("text")))
	logObject.AttributedTo = pub.IRI(summitLogAuthor.GetString("iri"))
	logObject.Published = summitLog.GetDateTime("created").Time()
	logObject.ID = pub.IRI(summitLog.GetString("iri"))
	logObject.URL = pub.IRI(fmt.Sprintf("%s/trail/view/@%s/%s", origin, summitLogTrailAuthor.GetString("preferred_username"), summitLog.GetString("trail")))
	logObject.InReplyTo = trailIRI
	logObject.Tag = tags

	logObject.StartTime = summitLog.GetDateTime("date").Time()
	logObject.Attachment = util.ActivityPubAttachmentArray(attachments)

	activity := pub.ActivityNew(pub.IRI(id), typ, logObject)
	activity.Actor = pub.IRI(summitLogAuthor.GetString("iri"))
	activity.To = to
	activity.CC = cc
	// GoToSocial reads visibility from the object's to/cc.
	logObject.To = activity.To
	logObject.CC = activity.CC
	activity.Published = time.Now()

	// Save the activity record before delivery.
	record := core.NewRecord(collection)
	record.Set("id", recordId)
	record.Set("iri", id)
	record.Set("to", to)
	record.Set("cc", cc)
	record.Set("type", string(typ))
	record.Set("object", logObject)
	record.Set("actor", summitLogAuthor.GetString("iri"))
	record.Set("published", time.Now())

	if err := app.Save(record); err != nil {
		return err
	}

	inboxes, err := followerInboxes(app, summitLogAuthor.Id)
	if err != nil {
		return err
	}
	recipients := append(mentions, inboxes...)

	if summitLogAuthor.Id != summitLogTrailAuthor.Id {
		recipients = append(recipients, summitLogTrailAuthor.GetString("inbox"))
	}

	// Also deliver to peer instances.
	instanceInboxes, err := instanceFollowerInboxes(app)
	if err != nil {
		return err
	}
	recipients = append(recipients, instanceInboxes...)

	return PostActivity(app, summitLogAuthor, activity, recipients)
}

func CreateListActivity(app core.App, list *core.Record, typ pub.ActivityVocabularyType) error {
	if !list.GetBool("public") {
		// only broadcast the list if it is public
		return nil
	}
	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}

	// author of the list
	listAuthor, err := app.FindRecordById("activitypub_actors", list.GetString("author"))
	if err != nil {
		return err
	}

	activityRecordId := security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)

	id := fmt.Sprintf("%s/api/v1/activitypub/activity/%s", origin, activityRecordId)
	to := "https://www.w3.org/ns/activitystreams#Public"
	cc := listAuthor.GetString("followers")
	author := listAuthor.GetString("iri")

	listObject, err := util.ObjectFromList(app, list)
	if err != nil {
		return err
	}

	activity := pub.ActivityNew(pub.IRI(id), typ, listObject)
	activity.Actor = pub.IRI(author)
	activity.To = pub.ItemCollection{pub.IRI(to)}
	activity.CC = pub.ItemCollection{pub.IRI(cc)}
	// GoToSocial reads visibility from the object's to/cc.
	listObject.To = activity.To
	listObject.CC = activity.CC
	activity.Published = time.Now()
	activity.Object = listObject

	collection, err := app.FindCollectionByNameOrId("activitypub_activities")
	if err != nil {
		return err
	}

	// Save the activity record before delivery.
	record := core.NewRecord(collection)
	record.Set("id", activityRecordId)
	record.Set("iri", id)
	record.Set("to", []string{to})
	record.Set("cc", []string{cc})
	record.Set("type", string(typ))
	record.Set("object", listObject)
	record.Set("actor", author)
	record.Set("published", time.Now())

	if err := app.Save(record); err != nil {
		return err
	}

	recipients, err := followerInboxes(app, listAuthor.Id)
	if err != nil {
		return err
	}

	// Also deliver to peer instances.
	instanceInboxes, err := instanceFollowerInboxes(app)
	if err != nil {
		return err
	}
	recipients = append(recipients, instanceInboxes...)

	return PostActivity(app, listAuthor, activity, recipients)
}

func ProcessCreateOrUpdateActivity(app core.App, actor *core.Record, recipient *core.Record, activity pub.Activity) error {
	if pub.IsNil(activity.Object) {
		return fmt.Errorf("activity has no object")
	}

	var err error
	switch util.ObjectKindFromIRI(activity.Object.GetID().String()) {
	case util.ObjectKindTrail:
		err = processCreateOrUpdateTrailActivity(activity, app, actor, recipient)
	case util.ObjectKindSummitLog:
		err = processCreateOrUpdateSummitLogActivity(activity, app, actor, recipient)
	case util.ObjectKindList:
		err = processCreateOrUpdateListActivity(activity, app, actor, recipient)
	default:
		// Unchanged fallback: anything else is treated as a comment, which is
		// what lets replies from other ActivityPub software be accepted.
		err = processCreateOrUpdateCommentActivity(activity, app, actor, recipient)
	}

	if err != nil {
		return err
	}

	return nil

}

func processCreateOrUpdateTrailActivity(activity pub.Activity, app core.App, actor *core.Record, recipient *core.Record) error {
	trail, storedElsewhere, err := util.TrailFromConcurrentActivity(activity, app, actor)
	if err != nil {
		return err
	}

	if err := insertIntoRecipientFeed(app, actor, recipient, trail.Id, util.TrailFeed); err != nil {
		return err
	}

	// Among parallel deliveries of the same activity, only the delivery
	// that stored the trail notifies the mentioned accounts, and of later
	// deliveries of it to another inbox, none does. A local author's
	// activity is delivered to each mentioned account's inbox in turn and
	// notifies only that account.
	if storedElsewhere || (!actor.GetBool("is_local") && !claimMentionNotifications(app, activity)) {
		return nil
	}

	trailObject, err := pub.ToObject(activity.Object)
	if err != nil {
		return err
	}

	for _, t := range trailObject.Tag {
		if t.GetType() == pub.MentionType {
			mention := t.(*pub.Mention)
			mentionedActor, err := app.FindFirstRecordByData("activitypub_actors", "iri", mention.Href.GetID().String())
			if err != nil || (actor.GetBool("is_local") && (recipient == nil || mentionedActor.GetString("inbox") != recipient.GetString("inbox"))) {
				continue
			}
			notification := util.Notification{
				Type: util.TrailMention,
				Metadata: map[string]string{
					"id":     trail.Id,
					"author": fmt.Sprintf("@%s@%s", actor.GetString("preferred_username"), actor.GetString("domain")),
				},
				Seen:   false,
				Author: actor.Id,
			}
			util.SendNotification(app, notification, mentionedActor)
		}
	}

	return nil
}

// Older peers put addressing only on the activity. Each absent object
// address field may inherit its matching activity field; an explicit object
// recipient list remains authoritative, including an explicitly empty list.
func inboundCommentIsPublic(activity pub.Activity, object *pub.Object) bool {
	to, cc := object.To, object.CC
	if to == nil {
		to = activity.To
	}
	if cc == nil {
		cc = activity.CC
	}
	for _, recipients := range []pub.ItemCollection{to, cc} {
		for _, recipient := range recipients {
			if recipient == nil {
				continue
			}
			switch recipient.GetID().String() {
			case pub.PublicNS.String(), "as:Public", "Public":
				return true
			}
		}
	}
	return false
}

func processCreateOrUpdateCommentActivity(activity pub.Activity, app core.App, actor *core.Record, recipient *core.Record) error {

	commentObject, err := pub.ToObject(activity.Object)
	if err != nil {
		return err
	}
	if !inboundCommentIsPublic(activity, commentObject) {
		return fmt.Errorf("comment is not publicly addressed")
	}
	if actor.GetBool("is_local") {
		// A local author's comment is already stored; delivering it to a local
		// inbox only notifies that inbox's account.
		return notifyLocalRecipient(app, actor, recipient, activity, commentObject, util.CommentMention, util.TrailComment,
			map[string]string{"comment": commentObject.Content.First().Value.String()})
	}
	if err := validateInboundObjectAuthor(actor, commentObject); err != nil {
		return err
	}

	if commentObject.InReplyTo == nil {
		return fmt.Errorf("error processing comment: InReplyTo empty")
	}

	trail, trailAuthor, err := inboundReplyTrail(app, actor, commentObject.InReplyTo.GetLink().String())
	if err != nil {
		return err
	}

	record, newComment, err := remoteObjectRecord(app, "comments", commentObject.ID.String(), actor, trail.Id)
	if err != nil {
		return err
	}

	// A peer's comment reaches a user inbox and the instance inbox. A Create of
	// one that is already stored changes nothing; edits arrive as Updates.
	if !newComment && activity.Type == pub.CreateType {
		return nil
	}

	record.Set("iri", commentObject.ID.String())
	record.Set("text", commentObject.Content.First().Value)
	record.Set("author", actor.Id)
	record.Set("trail", trail.Id)

	util.SanitizeHTMLFieldsWithLimits(record)
	err = app.Save(record)
	if err != nil {
		return err
	}

	// Each Create or Update notifies once, through whichever inbox it reaches
	// first.
	if !claimMentionNotifications(app, activity) {
		return nil
	}

	// send notifications to all mentioned actors
	for _, t := range commentObject.Tag {
		if t.GetType() == pub.MentionType {
			mention := t.(*pub.Mention)
			mentionedActor, err := app.FindFirstRecordByData("activitypub_actors", "iri", mention.Href.GetID().String())
			if err != nil {
				continue
			}
			notification := util.Notification{
				Type: util.CommentMention,
				Metadata: map[string]string{
					"comment":      commentObject.Content.First().Value.String(),
					"trail_id":     trail.Id,
					"trail_name":   trail.GetString("name"),
					"trail_author": fmt.Sprintf("@%s@%s", trailAuthor.GetString("preferred_username"), trailAuthor.GetString("domain")),
				},
				Seen:   false,
				Author: actor.Id,
			}
			util.SendNotification(app, notification, mentionedActor)
		}
	}
	if activity.Type == pub.CreateType {
		// send a notification to the trail author
		notification := util.Notification{
			Type: util.TrailComment,
			Metadata: map[string]string{
				"comment":      commentObject.Content.First().Value.String(),
				"trail_id":     trail.Id,
				"trail_name":   trail.GetString("name"),
				"trail_author": fmt.Sprintf("@%s@%s", trailAuthor.GetString("preferred_username"), trailAuthor.GetString("domain")),
			},
			Seen:   false,
			Author: actor.Id,
		}
		return util.SendNotification(app, notification, trailAuthor)
	}

	return nil
}

// notifyLocalRecipient notifies the account whose inbox a local author's
// comment or summit log reached, if the object mentions them or was created on
// their trail. The activity is delivered to each inbox once, so every account
// is only told about itself. Most inboxes belong to followers who are not
// notified, so the trail is only loaded once the activity itself shows that
// the recipient is.
func notifyLocalRecipient(app core.App, actor, recipient *core.Record, activity pub.Activity, object *pub.Object, mentionType, createType util.NotificationType, metadata map[string]string) error {
	if recipient == nil || recipient.Id == actor.Id || isLocalInstanceRecipient(recipient) || object.InReplyTo == nil {
		return nil
	}

	iri := recipient.GetString("iri")
	mentioned := slices.ContainsFunc(object.Tag, func(t pub.Item) bool {
		mention, ok := t.(*pub.Mention)
		return ok && mention.Href.String() == iri
	})
	// Besides the public, only the trail author is addressed in "to".
	createdOnTrail := activity.Type == pub.CreateType && activity.To.Contains(pub.IRI(iri))
	if !mentioned && !createdOnTrail {
		return nil
	}

	trail, err := app.FindFirstRecordByData("trails", "iri", object.InReplyTo.GetLink().String())
	if err != nil {
		return err
	}
	trailAuthor, err := app.FindRecordById("activitypub_actors", trail.GetString("author"))
	if err != nil {
		return err
	}

	metadata["trail_id"] = trail.Id
	metadata["trail_name"] = trail.GetString("name")
	metadata["trail_author"] = fmt.Sprintf("@%s@%s", trailAuthor.GetString("preferred_username"), trailAuthor.GetString("domain"))
	send := func(typ util.NotificationType) error {
		return util.SendNotification(app, util.Notification{Type: typ, Metadata: metadata, Author: actor.Id}, recipient)
	}

	var mentionErr, createErr error
	if mentioned {
		mentionErr = send(mentionType)
	}
	if createdOnTrail && trailAuthor.Id == recipient.Id {
		createErr = send(createType)
	}
	return errors.Join(mentionErr, createErr)
}

func processCreateOrUpdateSummitLogActivity(activity pub.Activity, app core.App, actor *core.Record, recipient *core.Record) error {
	logObject, err := pub.ToObject(activity.Object)
	if err != nil {
		return err
	}
	if actor.GetBool("is_local") {
		// A local author's log is already stored; delivering it to a local
		// inbox only adds it to that account's feed and notifies them.
		return errors.Join(
			insertSummitLogIntoFeed(app, actor, recipient, logObject.ID.String()),
			notifyLocalRecipient(app, actor, recipient, activity, logObject, util.SummitLogMention, util.SummitLogCreate, map[string]string{}),
		)
	}
	if err := validateInboundObjectAuthor(actor, logObject); err != nil {
		return err
	}
	if logObject.InReplyTo == nil {
		return fmt.Errorf("error processing summit log: InReplyTo empty")
	}

	trail, trailAuthor, err := inboundReplyTrail(app, actor, logObject.InReplyTo.GetLink().String())
	if err != nil {
		return err
	}

	record, newSummitLog, err := remoteObjectRecord(app, "summit_logs", logObject.ID.String(), actor, trail.Id)
	if err != nil {
		return err
	}

	// A peer's summit log reaches a user inbox and the instance inbox. A Create of
	// one that is already stored changes nothing; edits arrive as Updates.
	if !newSummitLog && activity.Type == pub.CreateType {
		return insertIntoRecipientFeed(app, actor, recipient, record.Id, util.SummitLogFeed)
	}

	var distance, duration, elevation_gain, elevation_loss float64
	tags, err := pub.ToItemCollection(logObject.Tag)
	if err != nil {
		return err
	}

	for _, tag := range tags.Collection() {
		tagObj, err := pub.ToObject(tag)
		if err != nil {
			continue
		}
		content := tagObj.Content.First().Value.String()
		if len(content) == 0 {
			continue
		}
		numeric := content[:len(content)-1] // strip the unit suffix
		switch tagObj.Name.First().Value.String() {
		case "elevation_gain":
			elevation_gain, err = strconv.ParseFloat(numeric, 64)
		case "elevation_loss":
			elevation_loss, err = strconv.ParseFloat(numeric, 64)
		case "duration":
			duration, err = strconv.ParseFloat(numeric, 64)
		case "distance":
			distance, err = strconv.ParseFloat(numeric, 64)
		}
		if err != nil {
			continue
		}
	}

	record.Set("date", logObject.StartTime)
	record.Set("text", logObject.Content.First().Value)
	record.Set("distance", distance)
	record.Set("duration", duration)
	record.Set("elevation_gain", elevation_gain)
	record.Set("elevation_loss", elevation_loss)
	record.Set("author", actor.Id)
	record.Set("trail", trail.Id)
	record.Set("iri", logObject.ID.String())

	if logObject.Attachment != nil {
		attachments, err := util.ActivityPubAttachmentItems(logObject.Attachment)
		if err != nil {
			return err
		}

		photoURLs := []string{}
		photoLimit := util.RemotePhotoLimit(app, "summit_logs")
		ignoredPhotos := 0
		gpxURL := ""
		for _, a := range attachments.Collection() {
			attachment, err := pub.ToObject(a)
			// An attachment without a URL has nothing to download.
			if err != nil || attachment == nil || pub.IsNil(attachment.URL) {
				continue
			}
			if attachment.Type == pub.DocumentType && attachment.MediaType == "application/xml+gpx" {
				gpxURL = attachment.URL.GetLink().String()
			} else if attachment.Type == pub.ImageType {
				if len(photoURLs) >= photoLimit {
					ignoredPhotos++
					continue
				}
				photoURLs = append(photoURLs, attachment.URL.GetLink().String())
			}
		}
		if ignoredPhotos > 0 {
			app.Logger().Info("ignoring remote summit log photos past the collection limit",
				"iri", logObject.ID.String(), "limit", photoLimit, "ignored", ignoredPhotos)
		}

		if len(photoURLs) == 0 {
			record.Set("photos", []*filesystem.File{})
		} else {
			photos := []*filesystem.File{}
			for _, purl := range photoURLs {
				photo, cleanup, err := util.DownloadRemoteFile(context.Background(), purl, util.RemoteFileLimit(record, "photos", util.RemotePhotoMaxBytes))
				defer cleanup()
				if err != nil {
					continue
				}
				photos = append(photos, photo)
			}

			if len(photos) > 0 {
				record.Set("photos", photos)
			}
		}

		if gpxURL != "" {
			gpx, cleanup, err := util.DownloadRemoteFile(context.Background(), gpxURL, util.RemoteFileLimit(record, "gpx", util.RemoteGPXMaxBytes))
			defer cleanup()
			if err != nil {
				return err
			}

			record.Set("gpx", gpx)
		}
	}

	util.SanitizeHTMLFieldsWithLimits(record)
	err = app.Save(record)
	if util.RemoteObjectStoredMeanwhile(app, "summit_logs", record, err) {
		// A parallel delivery of the same Create stored the log and sends its
		// notifications; this delivery only feeds its own recipient.
		return insertSummitLogIntoFeed(app, actor, recipient, logObject.ID.String())
	}
	if err != nil {
		return err
	}

	if err := insertIntoRecipientFeed(app, actor, recipient, record.Id, util.SummitLogFeed); err != nil {
		return err
	}

	// Each Create or Update notifies once, through whichever inbox it reaches
	// first.
	if !claimMentionNotifications(app, activity) {
		return nil
	}

	// send notifications to all mentioned actors
	for _, t := range logObject.Tag {
		if t.GetType() == pub.MentionType {
			mention := t.(*pub.Mention)
			mentionedActor, err := app.FindFirstRecordByData("activitypub_actors", "iri", mention.Href.GetID().String())
			if err != nil {
				continue
			}
			notification := util.Notification{
				Type: util.SummitLogMention,
				Metadata: map[string]string{
					"trail_id":     trail.Id,
					"trail_name":   trail.GetString("name"),
					"trail_author": fmt.Sprintf("@%s@%s", trailAuthor.GetString("preferred_username"), trailAuthor.GetString("domain")),
				},
				Seen:   false,
				Author: actor.Id,
			}
			util.SendNotification(app, notification, mentionedActor)
		}
	}

	if newSummitLog {
		// send a notification to the trail author
		notification := util.Notification{
			Type: util.SummitLogCreate,
			Metadata: map[string]string{
				"trail_id":     trail.Id,
				"trail_name":   trail.GetString("name"),
				"trail_author": fmt.Sprintf("@%s@%s", trailAuthor.GetString("preferred_username"), trailAuthor.GetString("domain")),
			},
			Seen:   false,
			Author: actor.Id,
		}
		return util.SendNotification(app, notification, trailAuthor)
	}

	return nil
}

// recipientHasFeed reports whether the user whose inbox an activity reached
// gets the activity's object in their feed. The instance inbox has no feed,
// and an author's own items enter their feed when they create them.
func recipientHasFeed(actor, recipient *core.Record) bool {
	return recipient != nil && !isLocalInstanceRecipient(recipient) && recipient.Id != actor.Id
}

func insertIntoRecipientFeed(app core.App, actor, recipient *core.Record, itemID string, feedType util.FeedType) error {
	if !recipientHasFeed(actor, recipient) {
		return nil
	}
	_, err := util.InsertIntoFeed(app, recipient.Id, actor.Id, itemID, feedType)
	return err
}

// insertSummitLogIntoFeed adds the stored summit log with the given IRI to the
// recipient's feed.
func insertSummitLogIntoFeed(app core.App, actor, recipient *core.Record, iri string) error {
	if !recipientHasFeed(actor, recipient) {
		return nil
	}
	summitLog, err := app.FindFirstRecordByData("summit_logs", "iri", iri)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		return err
	}
	return insertIntoRecipientFeed(app, actor, recipient, summitLog.Id, util.SummitLogFeed)
}

func processCreateOrUpdateListActivity(activity pub.Activity, app core.App, actor *core.Record, recipient *core.Record) error {
	list, err := util.ListFromActivity(activity, app, actor)
	if err != nil {
		return err
	}

	if err := insertIntoRecipientFeed(app, actor, recipient, list.Id, util.ListFeed); err != nil {
		return err
	}

	return nil
}

// inboundReplyTrail returns the trail at iri that a comment or summit log by
// sender replies to, and the trail's author. A remote trail that is not present
// on this instance is fetched. A private trail of a local author takes replies
// only from actors it is shared with, as the create rules of both collections
// require of local users. A missing local trail is refused with the same error,
// so the sender cannot tell whether a private one exists.
func inboundReplyTrail(app core.App, sender *core.Record, iri string) (trail, author *core.Record, err error) {
	refused := fmt.Errorf("actor %s cannot reply to trail %s", sender.GetString("iri"), iri)

	trail, err = app.FindFirstRecordByData("trails", "iri", iri)
	if err == sql.ErrNoRows {
		if util.IsLocalIRI(iri) {
			return nil, nil, refused
		}
		trail, err = fetchTrail(app, sender, iri)
	}
	if err != nil {
		return nil, nil, err
	}

	author, err = app.FindRecordById("activitypub_actors", trail.GetString("author"))
	if err != nil {
		return nil, nil, err
	}
	allowed, err := canInteractWithTrail(app, sender, trail, author)
	if err != nil {
		return nil, nil, err
	}
	if !allowed {
		return nil, nil, refused
	}
	return trail, author, nil
}

// canInteractWithTrail reports whether a remote sender may comment on, log or
// like trail. A private trail of a local author is open only to actors it is
// shared with.
func canInteractWithTrail(app core.App, sender, trail, author *core.Record) (bool, error) {
	if trail.GetBool("public") || !author.GetBool("is_local") {
		return true, nil
	}
	_, err := app.FindFirstRecordByFilter("trail_share", "trail={:trail} && actor={:actor}", dbx.Params{"trail": trail.Id, "actor": sender.Id})
	if err == sql.ErrNoRows {
		return false, nil
	}
	return err == nil, err
}

// fetchTrailObject is util.TrailObjectFromIRI, replaceable in tests.
var fetchTrailObject = util.TrailObjectFromIRI

// fetchTrail stores a copy of the remote trail at iri that a comment or
// summit log by sender replies to. The trail belongs to whoever it is
// attributed to, not to the sender: a copy filed under the sender's name
// would show up as theirs and would refuse the real author's Delete.
//
// The object is fetched from the trail's host without authentication, so
// its attributedTo is only trusted for an actor on that same host: a
// Wanderer trail is always its author's, and a host naming an actor
// elsewhere would otherwise file content under a stranger's name.
func fetchTrail(app core.App, sender *core.Record, iri string) (*core.Record, error) {
	trailObject, authorIRI, err := fetchAttributedTrail(iri)
	if err != nil {
		return nil, err
	}

	author := sender
	if authorIRI != sender.GetString("iri") {
		ctx, err := util.GetSafeActorContext(nil, sender)
		if err != nil {
			return nil, err
		}
		// A cached actor comes back even when refreshing it failed, and is
		// good enough to attribute the copy to.
		author, err = GetActorByIRI(app, ctx, authorIRI, false)
		if author == nil {
			return nil, err
		}
	}

	activity := pub.ActivityNew(pub.IRI("new"), pub.CreateType, trailObject)
	return util.TrailFromActivity(*activity, app, author)
}

// fetchAttributedTrail fetches the trail at iri from its host and returns it
// with its author's IRI. The host must serve it under iri and attribute it to
// an actor on that same host.
func fetchAttributedTrail(iri string) (*pub.Object, string, error) {
	trailObject, err := fetchTrailObject(iri)
	if err != nil {
		return nil, "", err
	}
	if trailObject.ID.String() != iri {
		return nil, "", fmt.Errorf("origin returned %q instead of %q", trailObject.ID.String(), iri)
	}

	var authorIRI string
	if trailObject.AttributedTo != nil {
		authorIRI = trailObject.AttributedTo.GetLink().String()
	}
	if authorIRI == "" {
		return nil, "", fmt.Errorf("trail %s is attributed to nobody", iri)
	}
	if !sameHost(authorIRI, iri) {
		return nil, "", fmt.Errorf("trail %s is attributed to %s on another host", iri, authorIRI)
	}
	return trailObject, authorIRI, nil
}

// remoteObjectRecord returns the record a remote actor's Create or Update
// writes to, or a new one if iri is unknown. The object must live on the
// actor's host, and an existing record must already belong to the actor, so a
// remote actor can neither overwrite local records nor another actor's.
func remoteObjectRecord(app core.App, collection, iri string, actor *core.Record, trailID string) (record *core.Record, isNew bool, err error) {
	record, err = app.FindFirstRecordByData(collection, "iri", iri)
	if err == nil {
		if !inboundRecordCanUpdate(app, record, actor, trailID) {
			return nil, false, fmt.Errorf("actor %s is not the author of %s %s", actor.GetString("iri"), collection, iri)
		}
		return record, false, nil
	}
	if err != sql.ErrNoRows {
		return nil, false, err
	}

	col, err := app.FindCollectionByNameOrId(collection)
	if err != nil {
		return nil, false, err
	}
	return core.NewRecord(col), true, nil
}

// isLocalInstanceRecipient reports whether r is this instance's own instance
// actor. It receives federated content but has no personal feed.
func isLocalInstanceRecipient(r *core.Record) bool {
	return r != nil && r.GetString("actor_type") == "instance" && r.GetBool("is_local")
}

func sameHost(a, b string) bool {
	ua, errA := url.Parse(a)
	ub, errB := url.Parse(b)
	return errA == nil && errB == nil && ua.Host != "" && strings.EqualFold(ua.Host, ub.Host)
}

func ActorsFromMentions(app core.App, ctx context.Context, htmlStr string) ([]*core.Record, error) {
	doc, err := html.Parse(strings.NewReader(htmlStr))
	if err != nil {
		return nil, err
	}

	var handles []string
	var actors []*core.Record

	var f func(*html.Node)
	f = func(n *html.Node) {
		if n.Type == html.ElementNode && n.Data == "a" {
			var isMention bool
			for _, attr := range n.Attr {
				if attr.Key == "class" && strings.Contains(attr.Val, "mention") {
					isMention = true
					break
				}
			}
			if isMention && n.FirstChild != nil && n.FirstChild.Type == html.TextNode {
				handle := strings.TrimSpace(n.FirstChild.Data)
				if strings.HasPrefix(handle, "@") {
					handles = append(handles, handle)
				}
			}
		}

		for c := n.FirstChild; c != nil; c = c.NextSibling {
			f(c)
		}
	}

	f(doc)

	for _, h := range handles {
		actor, err := GetActorByHandle(app, ctx, h, false)
		if err != nil {
			continue
		}
		actors = append(actors, actor)
	}

	return actors, nil
}

// The signer writes only objects from its own origin and attribution.
func validateInboundObjectAuthor(actor *core.Record, object *pub.Object) error {
	return util.ValidateRemoteObjectAuthor(actor, object.ID.String(), object.AttributedTo)
}

func inboundRecordCanUpdate(app core.App, record, actor *core.Record, trail string) bool {
	if actor.GetBool("is_local") || util.RecordHasLocalIdentity(app, record) || record.GetString("trail") != trail || !sameHost(record.GetString("iri"), actor.GetString("iri")) {
		return false
	}
	stored, err := app.FindRecordById("activitypub_actors", record.GetString("author"))
	if err != nil || stored.GetBool("is_local") {
		return false
	}
	if record.GetString("author") == actor.Id {
		return true
	}
	if record.Collection().Name != "summit_logs" || sameHost(stored.GetString("iri"), record.GetString("iri")) {
		return false
	}
	parent, err := app.FindRecordById("trails", trail)
	return err == nil && parent.GetString("author") == stored.Id
}
