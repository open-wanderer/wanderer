package federation

import (
	"fmt"
	"slices"
	"sync/atomic"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

// OutgoingFlag is a report this server forwards to the server of the reported
// author. Objects are the reported addresses; the author is always named first.
type OutgoingFlag struct {
	ReportID, AuthorIRI, AuthorInbox string
	Objects                          []string
	Comment                          string
}

// SendFlag delivers a Flag signed by this server's instance actor to the inbox
// of the author. The Flag holds the addresses and the comment and nothing that
// would identify the reporter. It is neither stored nor logged. delivered runs
// once the author's server has accepted it; it may be nil.
func SendFlag(app core.App, out OutgoingFlag, delivered func()) error {
	instance, err := FindLocalInstanceActor(app)
	if err != nil {
		return fmt.Errorf("finding the local instance actor: %w", err)
	}
	instanceIRI := instance.GetString("iri")

	named := []string{out.AuthorIRI}
	objects := pub.ItemCollection{pub.IRI(out.AuthorIRI)}
	for _, object := range out.Objects {
		if object != "" && !slices.Contains(named, object) {
			named = append(named, object)
			objects = append(objects, pub.IRI(object))
		}
	}

	flag := pub.ActivityNew(pub.IRI(instanceIRI+"#flags/"+out.ReportID), pub.FlagType, objects)
	flag.Actor = pub.IRI(instanceIRI)
	flag.To = pub.ItemCollection{pub.IRI(out.AuthorIRI)}
	if out.Comment != "" {
		flag.Content = pub.DefaultNaturalLanguageValue(out.Comment)
	}

	return PostActivityQuietly(app, instance, flag, []string{out.AuthorInbox}, func(string) {
		if delivered != nil {
			delivered()
		}
	})
}

// FlagReport is what an incoming Flag asks for: one report for each of the
// objects it names, made by the server that signed it.
type FlagReport struct {
	Signer  *core.Record
	Objects []string
	Comment string
	// URI is the id of the Flag, set when it is an address of the signer's own
	// server.
	URI string
}

var flagSink atomic.Pointer[func(core.App, FlagReport) error]

// SetFlagSink installs the function that stores the reports of incoming Flags
// and returns a function that puts the previous one back. The sink lives in a
// package that imports this one, so it is handed in at startup.
func SetFlagSink(sink func(core.App, FlagReport) error) (restore func()) {
	var next *func(core.App, FlagReport) error
	if sink != nil {
		next = &sink
	}
	previous := flagSink.Swap(next)
	return func() { flagSink.Store(previous) }
}

// ProcessFlagActivity hands the objects and the comment of a Flag to the sink.
// Without a sink the Flag is dropped.
func ProcessFlagActivity(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	sink := flagSink.Load()
	if sink == nil || actor == nil {
		return nil
	}
	objects := flagObjectIRIs(activity.Object)
	if len(objects) == 0 {
		return nil
	}
	report := FlagReport{Signer: actor, Objects: objects}
	// The text of an absent content is "[]", so only a first value is read.
	if len(activity.Content) > 0 {
		report.Comment = activity.Content.First().Value.String()
	}
	if id := activity.GetID().String(); id != "" && sameHost(id, actor.GetString("iri")) {
		report.URI = id
	}
	return (*sink)(app, report)
}

// flagObjectIRIs reads the addresses a Flag names, from a single address or a
// list, in the order they came.
func flagObjectIRIs(object pub.Item) []string {
	var iris []string
	add := func(item pub.Item) {
		if item == nil {
			return
		}
		if iri := item.GetID().String(); iri != "" && !slices.Contains(iris, iri) {
			iris = append(iris, iri)
		}
	}
	switch object := object.(type) {
	case nil:
	case pub.ItemCollection:
		for _, item := range object {
			add(item)
		}
	case *pub.ItemCollection:
		for _, item := range *object {
			add(item)
		}
	default:
		add(object)
	}
	return iris
}
