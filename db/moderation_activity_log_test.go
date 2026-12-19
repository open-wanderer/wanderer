package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/logger"
)

// moderationScenario walks a world through everything that sends or receives a
// Block, an Undo of a Block or a Flag.
type moderationScenario struct {
	*flagWorld
	log     *announceRecorder
	remote  *core.Record
	blocker *core.Record
	trail   *core.Record
	flagged *core.Record
}

const (
	scenarioReportComment = "forwarded comment of the reporter"
	scenarioFlagComment   = "comment of the incoming flag"
	scenarioRefusedText   = "comment of the refused flag"
	scenarioLimitText     = "comment of the flag past the limit"
)

func newModerationScenario(t *testing.T) *moderationScenario {
	t.Helper()
	s := &moderationScenario{flagWorld: newFlagWorld(t), log: &announceRecorder{answers: map[string]func() (*http.Response, error){}}}
	restore := federation.SetDeliveryClientForTesting(&http.Client{Transport: s.log})
	t.Cleanup(func() {
		s.settle()
		restore()
	})
	if err := federation.InitInstanceActor(s.f.app); err != nil {
		t.Fatal(err)
	}
	s.remote = saveRemotePerson(s.f, "r", "other.example")
	s.blocker = saveRemotePerson(s.f, "s", "third.example")
	s.trail = s.f.save("trails", map[string]any{"name": "Ridge", "author": s.remote.Id, "public": true,
		"iri": "https://other.example/api/v1/trail/ridge"})
	s.flagged = s.publicTrail(s.b, "Flagged")
	s.settle()
	s.log.reset()
	return s
}

// startLogging stores what the application logs from now on, at every level.
// The lines logged while the world was built are written while storage is
// still off, which drops them.
func (s *moderationScenario) startLogging() {
	s.t.Helper()
	if err := s.f.app.Logger().Handler().(*logger.BatchHandler).WriteAll(context.Background()); err != nil {
		s.t.Fatal(err)
	}
	s.f.app.Settings().Logs.MaxDays = 1
	s.f.app.Settings().Logs.MinLevel = -4
}

// run takes part in every kind of exchange of the three activities and
// returns the strings that must not appear in a log.
func (s *moderationScenario) run() []string {
	t := s.t
	t.Helper()
	tokenA := s.api.token(s.a)

	if status := s.api.block(tokenA, s.a, s.remote); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	if status := s.api.unblock(tokenA, s.a, s.remote); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}

	status, body := s.reportPost(tokenA, "", map[string]string{
		"target_kind": "trail", "target_id": s.trail.Id, "category": "spam", "comment": scenarioReportComment, "forward": "true",
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}

	blockID := s.blocker.GetString("iri") + "#blocks/one"
	if err := federation.ProcessInboxActivity(s.f.app, s.blocker, s.b, blockFrom(s.blocker, s.b, blockID)); err != nil {
		t.Fatal(err)
	}
	if err := federation.ProcessInboxActivity(s.f.app, s.blocker, s.b, undoBlockFrom(s.blocker, embeddedBlock(s.blocker, s.b, blockID))); err != nil {
		t.Fatal(err)
	}

	t.Cleanup(util.ReplaceInboxRateLimitersForTesting())
	flagIDs := []string{
		s.flag(s.srv, s.b, scenarioFlagComment, address("trail", s.flagged)),
		s.flag(s.srv, s.b, scenarioRefusedText, "https://other.example/nothing/here"),
	}
	for i := 0; i < 10; i++ {
		flagIDs = append(flagIDs, s.flag(s.srv, s.b, scenarioLimitText, address("trail", s.flagged)))
	}
	s.settle()

	return append([]string{"Block", "Flag", scenarioReportComment, scenarioFlagComment, scenarioRefusedText,
		scenarioLimitText, s.remote.GetString("inbox"), blockID}, flagIDs...)
}

// logged returns every line the application logged, one string for each.
func (s *moderationScenario) logged() []string {
	t := s.t
	t.Helper()
	if err := s.f.app.Logger().Handler().(*logger.BatchHandler).WriteAll(context.Background()); err != nil {
		t.Fatal(err)
	}
	var rows []*core.Log
	if err := s.f.app.LogQuery().All(&rows); err != nil {
		t.Fatal(err)
	}
	lines := make([]string, 0, len(rows))
	for _, row := range rows {
		data, err := json.Marshal(row.Data)
		if err != nil {
			t.Fatal(err)
		}
		lines = append(lines, fmt.Sprintf("%s %s", row.Message, data))
	}
	return lines
}

func TestModerationActivitiesNotLogged(t *testing.T) {
	s := newModerationScenario(t)
	s.startLogging()
	forbidden := s.run()

	delivered := 0
	for _, request := range s.log.all() {
		var activity struct {
			Type string `json:"type"`
		}
		if err := json.Unmarshal(request.body, &activity); err != nil {
			t.Fatal(err)
		}
		if activity.Type == "Block" || activity.Type == "Undo" || activity.Type == "Flag" {
			delivered++
		}
	}
	if delivered != 3 {
		t.Fatalf("%d Block, Undo and Flag deliveries, want 3, so the scenario does not reach the send path", delivered)
	}

	lines := s.logged()
	if len(lines) == 0 {
		t.Fatal("the capture saw no log line at all, so it proves nothing")
	}
	for _, line := range lines {
		for _, word := range forbidden {
			if strings.Contains(line, word) {
				t.Errorf("a log line contains %q: %s", word, line)
			}
		}
	}
}

func TestModerationActivitiesNotInOutbox(t *testing.T) {
	s := newModerationScenario(t)
	before := activityRows(t, s.f.app)
	s.run()
	if after := activityRows(t, s.f.app); after != before {
		t.Fatalf("activitypub_activities went from %d to %d rows", before, after)
	}
	for _, typ := range []string{"Block", "Flag", "Undo"} {
		var n int
		if err := s.f.app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_activities WHERE type = {:t}").Bind(map[string]any{"t": typ}).Row(&n); err != nil {
			t.Fatal(err)
		}
		if n != 0 {
			t.Fatalf("%d %s activities are stored", n, typ)
		}
	}
}
