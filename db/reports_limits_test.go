package main

import (
	"bytes"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// reportSeed stores n open reports of the reporter that point at objects of
// their own, so none of them is a duplicate of a real request. The rows are
// created minutesAgo minutes in the past.
func (w *reportWorld) reportSeed(reporter *core.Record, n, minutesAgo int, status string) {
	w.t.Helper()
	created := time.Now().UTC().Add(-time.Duration(minutesAgo) * time.Minute).Format("2006-01-02 15:04:05.000Z")
	for i := 0; i < n; i++ {
		row := w.f.save("reports", map[string]any{
			"reporter": reporter.Id, "target_actor": w.c.Id, "target_kind": "trail",
			"target_id": fmt.Sprintf("seed%011d", i), "target_iri": fmt.Sprintf("https://example.com/seed/%s/%d/%s", reporter.Id, i, status),
			"category": "spam", "comment": "seed", "status": status, "snapshot": map[string]any{},
		})
		_, err := w.f.app.DB().NewQuery("UPDATE reports SET created = {:created} WHERE id = {:id}").
			Bind(dbx.Params{"created": created, "id": row.Id}).Execute()
		if err != nil {
			w.t.Fatal(err)
		}
	}
}

func (w *reportWorld) publicTrail(owner *core.Record, name string) *core.Record {
	w.t.Helper()
	return w.f.save("trails", map[string]any{"name": name, "author": owner.Id, "public": true})
}

func TestReportDuplicate(t *testing.T) {
	w := newReportWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	list := w.f.save("lists", map[string]any{"name": "Favourites", "author": w.b.Id, "public": true, "trails": []string{trail.Id}})
	a, c := w.api.token(w.a), w.api.token(w.c)

	if status, body := w.send(a, "", "trail", trail.Id, "spam"); status != http.StatusOK {
		t.Fatalf("first report = %d: %s", status, body)
	}

	fields := reportTrailFields(trail)
	fields["comment"] = "different words this time"
	status, body := w.reportPost(a, "", fields, nil)
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_duplicate" {
		t.Fatalf("repeat = %d: %s", status, body)
	}
	if rows := w.reportRows(); len(rows) != 1 || rows[0].GetString("comment") != "see this" {
		t.Fatalf("%d rows after the repeat, first comment %q", len(rows), rows[0].GetString("comment"))
	}

	for name, request := range map[string]struct {
		token, kind, id, category string
	}{
		"another category":   {a, "trail", trail.Id, "other"},
		"another reporter":   {c, "trail", trail.Id, "spam"},
		"list of the author": {a, "list", list.Id, "spam"},
	} {
		if status, body := w.send(request.token, "", request.kind, request.id, request.category); status != http.StatusOK {
			t.Errorf("%s = %d: %s", name, status, body)
		}
	}
	if got := len(w.reportRows()); got != 4 {
		t.Fatalf("%d rows, want 4", got)
	}

	t.Run("a resolved report no longer counts", func(t *testing.T) {
		first := w.reportRows()[0]
		status, body := w.api.do(http.MethodPatch, "/api/collections/reports/records/"+first.Id, w.superuserToken(),
			map[string]string{"status": "resolved"})
		if status != http.StatusOK {
			t.Fatalf("resolving = %d: %s", status, body)
		}
		if status, body := w.send(a, "", "trail", trail.Id, "spam"); status != http.StatusOK {
			t.Fatalf("report after resolving = %d: %s", status, body)
		}
		status, body = w.send(a, "", "trail", trail.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_duplicate" {
			t.Fatalf("third report = %d: %s", status, body)
		}
	})

	t.Run("the view check comes first", func(t *testing.T) {
		hidden := w.publicTrail(w.b, "Soon private")
		if status, body := w.send(a, "", "trail", hidden.Id, "spam"); status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		hidden.Set("public", false)
		if err := w.f.app.SaveNoValidate(hidden); err != nil {
			t.Fatal(err)
		}
		status, body := w.send(a, "", "trail", hidden.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
			t.Errorf("repeat of a private trail = %d: %s", status, body)
		}
	})

	t.Run("the unique index is mapped to the duplicate code", func(t *testing.T) {
		raced := w.publicTrail(w.b, "Raced")
		var once sync.Once
		handler := w.f.app.OnRecordCreate("reports").BindFunc(func(e *core.RecordEvent) error {
			once.Do(func() {
				competitor := core.NewRecord(e.Record.Collection())
				competitor.Id = core.GenerateDefaultRandomId()
				competitor.Load(map[string]any{"reporter": w.a.Id, "target_actor": w.b.Id, "target_kind": "trail",
					"target_id": raced.Id, "target_iri": raced.GetString("iri"), "category": "spam", "comment": "first",
					"status": "open", "snapshot": map[string]any{}})
				if err := e.App.UnsafeWithoutHooks().SaveNoValidate(competitor); err != nil {
					t.Error(err)
				}
			})
			return e.Next()
		})
		defer w.f.app.OnRecordCreate("reports").Unbind(handler)

		before := len(w.reportRows())
		status, body := w.send(a, "", "trail", raced.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_duplicate" {
			t.Errorf("report that loses against the index = %d: %s", status, body)
		}
		if got := len(w.reportRows()); got != before {
			t.Errorf("%d rows, want %d", got, before)
		}
	})
}

func TestReportHourlyCap(t *testing.T) {
	t.Run("the twentieth is stored and the next refused", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.publicTrail(w.b, "Ridge walk")
		w.reportSeed(w.a, 19, 0, "open")
		a := w.api.token(w.a)

		if status, body := w.send(a, "", "trail", trail.Id, "spam"); status != http.StatusOK {
			t.Fatalf("report 20 = %d: %s", status, body)
		}
		statusReal, real := w.send(a, "", "trail", trail.Id, "other")
		statusUnknown, unknown := w.send(a, "", "trail", "aaaaaaaaaaaaaaa", "other")
		if statusReal != http.StatusBadRequest || reportAnswerCode(t, real) != "report_rate_limited" {
			t.Fatalf("report 21 = %d: %s", statusReal, real)
		}
		if statusUnknown != statusReal || !bytes.Equal(real, unknown) {
			t.Errorf("a capped user gets %d %s for an unknown target and %d %s for an existing one",
				statusUnknown, unknown, statusReal, real)
		}
		own := w.publicTrail(w.a, "Mine")
		if status, body := w.send(a, "", "trail", own.Id, "other"); !bytes.Equal(body, real) || status != statusReal {
			t.Errorf("own content of a capped user = %d %s", status, body)
		}
		if got := w.count("SELECT COUNT(*) FROM reports"); got != 20 {
			t.Errorf("%d rows, want 20", got)
		}
		if status, body := w.send(w.api.token(w.c), "", "trail", trail.Id, "spam"); status != http.StatusOK {
			t.Errorf("another user = %d: %s", status, body)
		}
	})

	t.Run("only the last hour counts", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.publicTrail(w.b, "Ridge walk")
		a := w.api.token(w.a)

		w.reportSeed(w.a, 20, 59, "open")
		status, body := w.send(a, "", "trail", trail.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_rate_limited" {
			t.Fatalf("20 reports 59 minutes ago = %d: %s", status, body)
		}

		if _, err := w.f.app.DB().NewQuery("UPDATE reports SET created = {:created}").
			Bind(dbx.Params{"created": time.Now().UTC().Add(-61 * time.Minute).Format("2006-01-02 15:04:05.000Z")}).Execute(); err != nil {
			t.Fatal(err)
		}
		if status, body := w.send(a, "", "trail", trail.Id, "spam"); status != http.StatusOK {
			t.Fatalf("20 reports 61 minutes ago = %d: %s", status, body)
		}
	})

	t.Run("resolved reports count", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.publicTrail(w.b, "Ridge walk")
		w.reportSeed(w.a, 20, 5, "resolved")
		status, body := w.send(w.api.token(w.a), "", "trail", trail.Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_rate_limited" {
			t.Fatalf("report after 20 resolved ones = %d: %s", status, body)
		}
	})

	t.Run("refused requests don't count", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.publicTrail(w.b, "Ridge walk")
		own := w.publicTrail(w.a, "Mine")
		a := w.api.token(w.a)
		for i := 0; i < 30; i++ {
			switch i % 3 {
			case 0:
				w.send(a, "", "trail", "aaaaaaaaaaaaaaa", "spam")
			case 1:
				w.send(a, "", "trail", own.Id, "spam")
			default:
				w.send(a, "", "trail", trail.Id, "rude")
			}
		}
		if got := w.count("SELECT COUNT(*) FROM reports"); got != 0 {
			t.Fatalf("%d rows after the refusals", got)
		}
		if status, body := w.send(a, "", "trail", trail.Id, "spam"); status != http.StatusOK {
			t.Fatalf("report after 30 refusals = %d: %s", status, body)
		}
	})
}

func TestReportConcurrent(t *testing.T) {
	t.Run("identical", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.publicTrail(w.b, "Ridge walk")
		a := w.api.token(w.a)

		type answer struct {
			status int
			body   []byte
		}
		answers := make([]answer, 8)
		var wg sync.WaitGroup
		start := make(chan struct{})
		for i := range answers {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				answers[i].status, answers[i].body = w.reportPost(a, "", reportTrailFields(trail), nil)
			}()
		}
		close(start)
		wg.Wait()

		stored, duplicates := 0, 0
		for _, got := range answers {
			switch {
			case got.status == http.StatusOK:
				stored++
			case got.status == http.StatusBadRequest && reportAnswerCode(t, got.body) == "report_duplicate":
				duplicates++
			default:
				t.Errorf("unexpected answer %d: %s", got.status, got.body)
			}
		}
		if stored != 1 || duplicates != 7 {
			t.Errorf("%d stored and %d duplicates, want 1 and 7", stored, duplicates)
		}
		rows := w.reportRows()
		if len(rows) != 1 {
			t.Fatalf("%d rows, want 1", len(rows))
		}
		snapshot := reportSnapshotOf(t, rows[0])
		if snapshot["name"] != "Ridge walk" || snapshot["kind"] != "trail" || snapshot["author"] == nil {
			t.Errorf("snapshot of the surviving row = %v", snapshot)
		}
	})

	t.Run("distinct", func(t *testing.T) {
		w := newReportWorld(t)
		a := w.api.token(w.a)
		trails := make([]*core.Record, 25)
		for i := range trails {
			trails[i] = w.publicTrail(w.b, fmt.Sprintf("Trail %d", i))
		}

		var stored, limited, other atomic.Int32
		var wg sync.WaitGroup
		start := make(chan struct{})
		for _, trail := range trails {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				status, body := w.reportPost(a, "", reportTrailFields(trail), nil)
				switch {
				case status == http.StatusOK:
					stored.Add(1)
				case status == http.StatusBadRequest && strings.Contains(string(body), "report_rate_limited"):
					limited.Add(1)
				default:
					other.Add(1)
					t.Errorf("unexpected answer %d: %s", status, body)
				}
			}()
		}
		close(start)
		wg.Wait()

		if stored.Load() != 20 || limited.Load() != 5 || other.Load() != 0 {
			t.Errorf("%d stored, %d limited, %d other, want 20, 5, 0", stored.Load(), limited.Load(), other.Load())
		}
		if got := len(w.reportRows()); got != 20 {
			t.Errorf("%d rows, want 20", got)
		}
	})
}

// An invalid report is refused before the target is looked up, with the same
// answer whether or not the target exists.
func TestReportInputCheckedBeforeTarget(t *testing.T) {
	w := newReportWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	a := w.api.token(w.a)
	for name, change := range map[string]struct{ field, value, code string }{
		"empty comment":    {"comment", " ", "validation_required"},
		"long comment":     {"comment", strings.Repeat("a", 1001), "validation_max_text_constraint"},
		"unknown category": {"category", "nonsense", "validation_invalid_value"},
	} {
		var answers []string
		for _, id := range []string{trail.Id, "aaaaaaaaaaaaaaa"} {
			fields := reportTrailFields(trail)
			fields["target_id"], fields[change.field] = id, change.value
			status, body := w.reportPost(a, "", fields, nil)
			if status != http.StatusBadRequest || !strings.Contains(string(body), change.code) {
				t.Errorf("%s on %s = %d: %s", name, id, status, body)
			}
			answers = append(answers, string(body))
		}
		if answers[0] != answers[1] {
			t.Errorf("%s: the answers differ: %s and %s", name, answers[0], answers[1])
		}
	}
	if got := len(w.reportRows()); got != 0 {
		t.Errorf("%d rows stored", got)
	}
}

func TestReportEmptyInput(t *testing.T) {
	w := newReportWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	a := w.api.token(w.a)

	post := func(mutate func(map[string]string)) (int, []byte) {
		fields := reportTrailFields(trail)
		mutate(fields)
		return w.reportPost(a, "", fields, nil)
	}

	refused := map[string]func(map[string]string){
		"no category":      func(f map[string]string) { delete(f, "category") },
		"empty category":   func(f map[string]string) { f["category"] = "" },
		"no comment":       func(f map[string]string) { delete(f, "comment") },
		"empty comment":    func(f map[string]string) { f["comment"] = "" },
		"spaces":           func(f map[string]string) { f["comment"] = "     " },
		"only line breaks": func(f map[string]string) { f["comment"] = "\r\n\n\r\n" },
		"tabs and breaks":  func(f map[string]string) { f["comment"] = " \t\r\n " },
		"1001 letters":     func(f map[string]string) { f["comment"] = strings.Repeat("a", 1001) },
		"1001 emoji":       func(f map[string]string) { f["comment"] = strings.Repeat("😀", 1001) },
	}
	for name, mutate := range refused {
		status, body := post(mutate)
		if status != http.StatusBadRequest {
			t.Errorf("%s = %d: %s", name, status, body)
		}
	}
	if got := len(w.reportRows()); got != 0 {
		t.Fatalf("%d rows stored by refused requests", got)
	}

	status, body := post(func(f map[string]string) { f["comment"] = strings.Repeat("a", 1001) })
	if !strings.Contains(string(body), "validation_max_text_constraint") {
		t.Errorf("1001 letters = %d: %s", status, body)
	}

	for name, request := range map[string]struct {
		category, comment, want string
	}{
		"1000 emoji":            {"spam", strings.Repeat("😀", 1000), strings.Repeat("😀", 1000)},
		"1000 letters and tail": {"other", strings.Repeat("b", 1000) + strings.Repeat(" ", 50) + "\r\n", strings.Repeat("b", 1000)},
		"line breaks counted once": {"harassment", strings.Repeat("c\r\n", 400) + "end",
			strings.Repeat("c\n", 400) + "end"},
	} {
		status, body := post(func(f map[string]string) { f["category"], f["comment"] = request.category, request.comment })
		if status != http.StatusOK {
			t.Errorf("%s = %d: %s", name, status, body)
			continue
		}
		stored := reportLastRow(t, w).GetString("comment")
		if stored != request.want || utf8.RuneCountInString(stored) > 1000 {
			t.Errorf("%s: stored %d code points, want %d", name, utf8.RuneCountInString(stored), utf8.RuneCountInString(request.want))
		}
	}

	t.Run("a first report is never a duplicate", func(t *testing.T) {
		fresh := newReportWorld(t)
		own := fresh.publicTrail(fresh.b, "Ridge walk")
		if status, body := fresh.send(fresh.api.token(fresh.c), "", "trail", own.Id, "illegal"); status != http.StatusOK {
			t.Errorf("first report = %d: %s", status, body)
		}
	})
}

func TestReportLimitLookupFails(t *testing.T) {
	for name, column := range map[string]string{"hourly count": "created", "duplicate lookup": "status"} {
		t.Run(name, func(t *testing.T) {
			w := newReportWorld(t)
			trail := w.publicTrail(w.b, "Ridge walk")
			a := w.api.token(w.a)
			if status, body := w.send(a, "", "trail", trail.Id, "other"); status != http.StatusOK {
				t.Fatalf("control = %d: %s", status, body)
			}

			var saves atomic.Int32
			w.f.app.OnRecordCreateExecute("reports").BindFunc(func(e *core.RecordEvent) error {
				saves.Add(1)
				return e.Next()
			})
			if _, err := w.f.app.DB().NewQuery("ALTER TABLE reports RENAME COLUMN " + column + " TO renamed").Execute(); err != nil {
				t.Fatal(err)
			}

			status, body := w.send(a, "", "trail", trail.Id, "spam")
			if status == http.StatusOK {
				t.Fatalf("report with a failing lookup = %d: %s", status, body)
			}
			if got := saves.Load(); got != 0 {
				t.Errorf("%d save attempts, want none: the request has to fail before the write", got)
			}
			if got := w.count("SELECT COUNT(*) FROM reports"); got != 1 {
				t.Errorf("%d rows, want 1", got)
			}
		})
	}
}
