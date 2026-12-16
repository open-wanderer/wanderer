package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/suspension"

	"github.com/pocketbase/pocketbase/core"
)

// openReport stores an open report of an object of the actor, the way the
// report route would, without going through it.
func (w *reportWorld) openReport(reporter, author *core.Record, kind, id, category string) *core.Record {
	w.t.Helper()
	return w.f.save("reports", map[string]any{
		"reporter": reporter.Id, "target_actor": author.Id, "target_kind": kind, "target_id": id,
		"target_iri": fmt.Sprintf("https://example.com/%s/%s", kind, id), "category": category,
		"comment": "see this", "status": "open", "snapshot": map[string]any{},
	})
}

func (w *reportWorld) reportRow(id string) *core.Record {
	w.t.Helper()
	row, err := w.f.app.FindRecordById("reports", id)
	if err != nil {
		w.t.Fatal(err)
	}
	return row
}

func (w *reportWorld) actorRow(actor *core.Record) *core.Record {
	w.t.Helper()
	row, err := w.f.app.FindRecordById("activitypub_actors", actor.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	return row
}

// countTransitions counts the saves of an actor that changed its hidden state, as
// the reactions to a change see them.
func countTransitions(app core.App) *atomic.Int32 {
	var count atomic.Int32
	app.OnRecordAfterUpdateSuccess("activitypub_actors").BindFunc(func(e *core.RecordEvent) error {
		if change := suspension.ChangeOf(e.Record); change.WasSuspended != change.Suspended {
			count.Add(1)
		}
		return e.Next()
	})
	return &count
}

func TestSuspendResolvesReports(t *testing.T) {
	w := newReportWorld(t)
	d := w.account("d")
	app := w.f.app

	reports := []*core.Record{
		w.openReport(w.a, w.b, "actor", w.b.Id, "spam"),
		w.openReport(w.c, w.b, "trail", "trailtrailtrail1", "spam"),
		w.openReport(d, w.b, "list", "listlistlistlis1", "harassment"),
		w.openReport(w.a, w.b, "comment", "commentcomment01", "spam"),
		w.openReport(w.c, w.b, "summit_log", "summitlogsummit1", "other"),
	}
	elsewhere := w.openReport(w.a, w.c, "trail", "trailtrailtrail2", "spam")

	t.Run("a number that changed refuses and changes nothing", func(t *testing.T) {
		result, err := suspension.Suspend(app, w.b.Id, 4)
		if !errors.Is(err, suspension.ErrReportsChanged) || result == nil || result.OpenReports != 5 {
			t.Fatalf("Suspend with 4 = %+v, %v; want ErrReportsChanged with 5 open", result, err)
		}
		if !w.actorRow(w.b).GetDateTime("suspended_at").IsZero() {
			t.Error("the actor was suspended")
		}
		for _, report := range reports {
			if got := w.reportRow(report.Id).GetString("status"); got != "open" {
				t.Errorf("report %s is %s, want open", report.Id, got)
			}
		}
	})

	t.Run("the right number suspends and closes all of them at once", func(t *testing.T) {
		result, err := suspension.Suspend(app, w.b.Id, 5)
		if err != nil || result.Outcome != suspension.OutcomeSuspended || result.Resolved != 5 {
			t.Fatalf("Suspend with 5 = %+v, %v", result, err)
		}
		if w.actorRow(w.b).GetDateTime("suspended_at").IsZero() {
			t.Error("the actor is not suspended")
		}
		times := map[string]bool{}
		for _, report := range reports {
			row := w.reportRow(report.Id)
			if row.GetString("status") != "resolved" || row.GetString("action") != "suspended" || row.GetString("resolved_at") == "" {
				t.Errorf("report %s: status %q action %q resolved_at %q", report.Id,
					row.GetString("status"), row.GetString("action"), row.GetString("resolved_at"))
			}
			times[row.GetString("resolved_at")] = true
		}
		if len(times) != 1 {
			t.Errorf("%d different resolved_at values, want one", len(times))
		}
		if got := w.reportRow(elsewhere.Id); got.GetString("status") != "open" {
			t.Errorf("the report on another author is %s, want open", got.GetString("status"))
		}
	})
}

func TestSuspendIdempotent(t *testing.T) {
	w := newReportWorld(t)
	app := w.f.app
	transitions := countTransitions(app)

	first, err := suspension.Suspend(app, w.b.Id, 0)
	if err != nil || first.Outcome != suspension.OutcomeSuspended {
		t.Fatalf("first Suspend = %+v, %v", first, err)
	}
	suspendedAt := w.actorRow(w.b).GetString("suspended_at")
	if suspendedAt == "" || transitions.Load() != 1 {
		t.Fatalf("suspended_at %q after %d transitions", suspendedAt, transitions.Load())
	}

	// A report that came in through the dashboard after the suspension.
	late := w.openReport(w.a, w.b, "trail", "trailtrailtrail1", "spam")
	time.Sleep(20 * time.Millisecond)

	second, err := suspension.Suspend(app, w.b.Id, 99)
	if err != nil || second.Outcome != suspension.OutcomeAlreadySuspended || second.Resolved != 1 {
		t.Fatalf("second Suspend = %+v, %v; want already_suspended closing the late report", second, err)
	}
	if got := w.actorRow(w.b).GetString("suspended_at"); got != suspendedAt {
		t.Errorf("suspended_at = %q, want the first time %q", got, suspendedAt)
	}
	if got := w.reportRow(late.Id); got.GetString("status") != "resolved" || got.GetString("action") != "suspended" {
		t.Errorf("late report is %s with action %q", got.GetString("status"), got.GetString("action"))
	}
	third, err := suspension.Suspend(app, w.b.Id, 0)
	if err != nil || third.Outcome != suspension.OutcomeAlreadySuspended || third.Resolved != 0 {
		t.Fatalf("third Suspend = %+v, %v; want nothing closed twice", third, err)
	}
	if transitions.Load() != 1 {
		t.Errorf("%d transitions after the repeats, want 1", transitions.Load())
	}

	lifted, err := suspension.Unsuspend(app, w.b.Id)
	if err != nil || lifted.Outcome != suspension.OutcomeUnsuspended {
		t.Fatalf("Unsuspend = %+v, %v", lifted, err)
	}
	again, err := suspension.Unsuspend(app, w.b.Id)
	if err != nil || again.Outcome != suspension.OutcomeNotSuspended {
		t.Fatalf("second Unsuspend = %+v, %v", again, err)
	}
	if transitions.Load() != 2 {
		t.Errorf("%d transitions after the lift, want 2", transitions.Load())
	}
	if got := w.reportRow(late.Id).GetString("status"); got != "resolved" {
		t.Errorf("lifting reopened a report: %s", got)
	}

	t.Run("the suspension of the origin is not touched", func(t *testing.T) {
		setSuspension(t, app, w.c, false, true)
		result, err := suspension.Suspend(app, w.c.Id, 0)
		if err != nil || result.Outcome != suspension.OutcomeSuspended {
			t.Fatalf("Suspend of an account its origin suspended = %+v, %v", result, err)
		}
		if _, err := suspension.Unsuspend(app, w.c.Id); err != nil {
			t.Fatal(err)
		}
		row := w.actorRow(w.c)
		if !row.GetBool("origin_suspended") || !row.GetDateTime("suspended_at").IsZero() {
			t.Errorf("origin_suspended %v suspended_at %q after the lift", row.GetBool("origin_suspended"), row.GetString("suspended_at"))
		}
	})

	t.Run("the instance actor and unknown ids", func(t *testing.T) {
		instance := w.f.save("activitypub_actors", map[string]any{"actor_type": "instance", "is_local": true,
			"preferred_username": "instance", "iri": "https://example.com/api/v1/activitypub/instance", "domain": "example.com"})
		if _, err := suspension.Suspend(app, instance.Id, 0); !errors.Is(err, suspension.ErrInstanceActor) {
			t.Errorf("Suspend of the instance actor = %v, want ErrInstanceActor", err)
		}
		if !w.actorRow(instance).GetDateTime("suspended_at").IsZero() {
			t.Error("the instance actor was suspended")
		}
		if _, err := suspension.Suspend(app, "doesnotexist123", 0); !errors.Is(err, sql.ErrNoRows) {
			t.Errorf("Suspend of an unknown id = %v, want sql.ErrNoRows", err)
		}
		if _, err := suspension.Unsuspend(app, "doesnotexist123"); !errors.Is(err, sql.ErrNoRows) {
			t.Errorf("Unsuspend of an unknown id = %v, want sql.ErrNoRows", err)
		}
	})
}

func TestSuspendConcurrent(t *testing.T) {
	w := newReportWorld(t)
	app := w.f.app
	transitions := countTransitions(app)

	const workers = 20
	outcomes := make([]string, workers)
	errs := make([]error, workers)
	start := make(chan struct{})
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			var result *suspension.Result
			// Two lifts for every three suspensions, in no fixed order.
			if i%5 < 2 {
				result, errs[i] = suspension.Unsuspend(app, w.b.Id)
			} else {
				result, errs[i] = suspension.Suspend(app, w.b.Id, 0)
			}
			if result != nil {
				outcomes[i] = result.Outcome
			}
		}()
	}
	close(start)
	wg.Wait()

	suspended, lifted := 0, 0
	for i, err := range errs {
		if err != nil {
			t.Fatalf("worker %d: %v", i, err)
		}
		switch outcomes[i] {
		case suspension.OutcomeSuspended:
			suspended++
		case suspension.OutcomeUnsuspended:
			lifted++
		}
	}
	// The changes alternate, starting with a suspension, so the state at the
	// end is the one the last of them left.
	if suspended-lifted != 0 && suspended-lifted != 1 {
		t.Fatalf("%d suspensions and %d lifts do not alternate", suspended, lifted)
	}
	wantSuspended := suspended-lifted == 1
	if got := !w.actorRow(w.b).GetDateTime("suspended_at").IsZero(); got != wantSuspended {
		t.Errorf("suspended = %v, want %v after %d suspensions and %d lifts", got, wantSuspended, suspended, lifted)
	}
	if got := int(transitions.Load()); got != suspended+lifted {
		t.Errorf("%d transitions seen, want %d", got, suspended+lifted)
	}
}

// injectSuspension raises a suspension the moment the next save of an actor
// reaches its write, after the record was loaded, and removes itself.
func injectSuspension(t *testing.T, w *reportWorld, actor *core.Record) {
	t.Helper()
	var once sync.Once
	handler := w.f.app.OnRecordUpdate("activitypub_actors").BindFunc(func(e *core.RecordEvent) error {
		once.Do(func() {
			setSuspension(t, w.f.app, actor, true, false)
		})
		return e.Next()
	})
	t.Cleanup(func() { w.f.app.OnRecordUpdate("activitypub_actors").Unbind(handler) })
}

func TestSuspendSurvivesStaleSave(t *testing.T) {
	w := newReportWorld(t)
	app := w.f.app

	t.Run("a copy loaded before the suspension", func(t *testing.T) {
		stale := w.actorRow(w.b)
		if _, err := suspension.Suspend(app, w.b.Id, 0); err != nil {
			t.Fatal(err)
		}
		stale.Set("summary", "a new summary")
		if err := app.SaveNoValidate(stale); err != nil {
			t.Fatal(err)
		}
		row := w.actorRow(w.b)
		if row.GetString("summary") != "a new summary" {
			t.Errorf("summary = %q, want the new one stored", row.GetString("summary"))
		}
		if row.GetDateTime("suspended_at").IsZero() {
			t.Error("the stale save lifted the suspension")
		}
	})

	t.Run("a profile request", func(t *testing.T) {
		settings, err := app.FindFirstRecordByData("settings", "user", w.a.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		settings.Set("bio", "the bio of a")
		if err := app.SaveNoValidate(settings); err != nil {
			t.Fatal(err)
		}
		injectSuspension(t, w, w.a)
		profile, err := federation.GetActorByIRI(app, context.Background(), w.a.GetString("iri"), false)
		if err != nil {
			t.Fatal(err)
		}
		row := w.actorRow(w.a)
		if row.GetString("summary") != "the bio of a" || profile.GetString("summary") != "the bio of a" {
			t.Errorf("summary = %q, want the profile's write stored", row.GetString("summary"))
		}
		if row.GetDateTime("suspended_at").IsZero() {
			t.Error("viewing the profile lifted the suspension")
		}
	})

	t.Run("an edit of the user", func(t *testing.T) {
		actor := w.actorRow(w.c)
		actor.Set("icon", "https://example.com/old-icon.png")
		if err := app.SaveNoValidate(actor); err != nil {
			t.Fatal(err)
		}
		user, err := app.FindRecordById("users", w.c.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		injectSuspension(t, w, w.c)
		user.Set("name", "Carl")
		if err := app.SaveNoValidate(user); err != nil {
			t.Fatal(err)
		}
		row := w.actorRow(w.c)
		if row.GetString("icon") != "" {
			t.Errorf("icon = %q, want the edit of the user stored", row.GetString("icon"))
		}
		if row.GetDateTime("suspended_at").IsZero() {
			t.Error("editing the user lifted the suspension")
		}
	})
}

// waitForBlockedReport waits until a report request has passed its checks and
// waits for the transaction that stores it.
func waitForBlockedReport(t *testing.T) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		buf := make([]byte, 1<<22)
		buf = buf[:runtime.Stack(buf, true)]
		for _, stack := range strings.Split(string(buf), "\n\n") {
			if strings.Contains(stack, "CreateReportHandler") && strings.Contains(stack, "RunInTransaction") {
				return
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("the report request never reached its transaction")
}

func TestSuspendReportRace(t *testing.T) {
	w := newReportWorld(t)
	app := w.f.app
	trail := w.publicTrail(w.b, "Ridge walk")
	a := w.api.token(w.a)

	t.Run("a report that stores after the suspension is refused", func(t *testing.T) {
		var status int
		var body []byte
		done := make(chan struct{})
		// The open transaction holds the only writer, so the request waits
		// for it right before it stores, and the suspension commits first.
		err := app.RunInTransaction(func(tx core.App) error {
			go func() {
				defer close(done)
				status, body = w.send(a, "", "trail", trail.Id, "spam")
			}()
			waitForBlockedReport(t)
			_, err := suspension.Suspend(tx, w.b.Id, 0)
			return err
		})
		if err != nil {
			t.Fatal(err)
		}
		<-done
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
			t.Fatalf("report = %d: %s; want target_unavailable", status, body)
		}
		if rows := w.reportRows(); len(rows) != 0 {
			t.Errorf("%d reports stored, want none", len(rows))
		}
	})

	t.Run("the profile of a suspended local account", func(t *testing.T) {
		status, body := w.send(a, "", "actor", w.b.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
			t.Errorf("report = %d: %s; want target_unavailable", status, body)
		}
	})

	t.Run("the profile of a remote account its server suspended", func(t *testing.T) {
		remote := w.f.save("activitypub_actors", map[string]any{"preferred_username": "r", "domain": "remote.example",
			"iri": "https://remote.example/users/r", "is_local": false})
		if status, body := w.send(a, "", "actor", remote.Id, "spam"); status != http.StatusOK {
			t.Fatalf("report before the suspension = %d: %s", status, body)
		}
		setSuspension(t, app, remote, false, true)
		status, body := w.send(a, "", "actor", remote.Id, "other")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
			t.Errorf("report = %d: %s; want target_unavailable", status, body)
		}
	})

	t.Run("an account that is not suspended can still be reported", func(t *testing.T) {
		if status, body := w.send(a, "", "actor", w.c.Id, "spam"); status != http.StatusOK {
			t.Errorf("report = %d: %s", status, body)
		}
	})
}
