package main

import (
	"errors"
	"net/http"
	"strings"
	"testing"
	"time"

	"pocketbase/moderation"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

type retainedReport struct {
	Snapshot   string `db:"snapshot"`
	Attachment string `db:"attachment"`
	Dropped    bool   `db:"attachment_dropped"`
	Rest       string `db:"rest"`
}

func (r retainedReport) hasSnapshot() bool { return r.Snapshot != "" && r.Snapshot != "null" }

// retained reads what retention can change, and in rest everything it must
// not.
func (c *caseWorld) retained(id string) retainedReport {
	c.t.Helper()
	var row retainedReport
	err := c.f.app.DB().NewQuery(`SELECT COALESCE(CAST(snapshot AS TEXT), '') AS snapshot,
		COALESCE(attachment, '') AS attachment, COALESCE(attachment_dropped, 0) AS attachment_dropped,
		status || '|' || COALESCE(resolved_at, '') || '|' || COALESCE(action, '') || '|' || COALESCE(notified_at, '') || '|' ||
		created || '|' || COALESCE(reporter, '') || '|' || COALESCE(target_actor, '') || '|' || target_kind || '|' ||
		target_id || '|' || target_iri || '|' || category || '|' || comment AS rest
		FROM reports WHERE id = {:id}`).Bind(dbx.Params{"id": id}).One(&row)
	if err != nil {
		c.t.Fatal(err)
	}
	return row
}

// reportWithPicture stores a report through the records API with a picture.
func (c *caseWorld) reportWithPicture(actor *core.Record, trail *core.Record, category string) string {
	c.t.Helper()
	return c.storeApiReport(actor, trail, category, &reportFile{"attachment", "evidence.png", "image/png", reportPNGBytes(c.t)})
}

func (c *caseWorld) storeApiReport(actor *core.Record, trail *core.Record, category string, picture *reportFile) string {
	c.t.Helper()
	fields := reportTrailFields(trail)
	fields["category"] = category
	status, body := c.reportPostParts(c.api.token(actor), fields, picture)
	if status != http.StatusOK {
		c.t.Fatalf("report = %d: %s", status, body)
	}
	var id string
	err := c.f.app.DB().NewQuery("SELECT id FROM reports WHERE reporter = {:r} AND target_id = {:t} AND category = {:c}").
		Bind(dbx.Params{"r": actor.Id, "t": trail.Id, "c": category}).Row(&id)
	if err != nil {
		c.t.Fatal(err)
	}
	return id
}

func (c *caseWorld) settleReport(id, resolvedAt string) {
	c.t.Helper()
	if _, err := c.f.app.DB().NewQuery(`UPDATE reports SET status = 'resolved', resolved_at = {:at}, action = 'deleted',
		notified_at = '2026-01-02 03:04:05.000Z' WHERE id = {:id}`).Bind(dbx.Params{"at": resolvedAt, "id": id}).Execute(); err != nil {
		c.t.Fatal(err)
	}
}

func TestReportRetention(t *testing.T) {
	now := time.Date(2026, 12, 16, 10, 0, 0, 0, time.UTC)
	const (
		exactly   = "2026-11-16 10:00:00.000Z"
		justAfter = "2026-11-16 10:00:00.001Z"
	)

	t.Run("a report is dropped at 30 days and not a millisecond earlier", func(t *testing.T) {
		c := newCaseWorld(t)
		t1, t2, t3 := c.publicTrail(c.b, "one"), c.publicTrail(c.b, "two"), c.publicTrail(c.b, "three")
		dueWithPicture := c.reportWithPicture(c.a, t1, "spam")
		dueWithout := c.storeApiReport(c.c, t2, "spam", nil)
		young := c.reportWithPicture(c.a, t3, "other")
		open := c.reportWithPicture(c.c, t3, "other")
		c.settleReport(dueWithPicture, exactly)
		c.settleReport(dueWithout, exactly)
		c.settleReport(young, justAfter)
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET created = '2025-01-01 00:00:00.000Z' WHERE id = {:id}").
			Bind(dbx.Params{"id": open}).Execute(); err != nil {
			t.Fatal(err)
		}

		before := map[string]retainedReport{}
		for name, id := range map[string]string{"picture": dueWithPicture, "without": dueWithout, "young": young, "open": open} {
			before[name] = c.retained(id)
		}
		if got := len(c.reportStoredFiles()); got != 3 {
			t.Fatalf("%d files stored, want 3", got)
		}

		dropped, err := moderation.DropOldSnapshots(c.f.app, now)
		if err != nil || dropped != 2 {
			t.Fatalf("dropped = %d, %v, want 2", dropped, err)
		}

		picture, without := c.retained(dueWithPicture), c.retained(dueWithout)
		if picture.hasSnapshot() || picture.Attachment != "" || !picture.Dropped {
			t.Errorf("report with a picture after = %+v, want no snapshot, no picture and the dropped flag", picture)
		}
		if without.hasSnapshot() || without.Attachment != "" || without.Dropped {
			t.Errorf("report without a picture after = %+v, want no snapshot and no dropped flag", without)
		}
		for name, id := range map[string]string{"picture": dueWithPicture, "without": dueWithout, "young": young, "open": open} {
			if got := c.retained(id).Rest; got != before[name].Rest {
				t.Errorf("%s: other fields changed:\n%s\nwas\n%s", name, got, before[name].Rest)
			}
		}
		for name, id := range map[string]string{"young": young, "open": open} {
			if got := c.retained(id); !got.hasSnapshot() || got.Attachment == "" || got.Dropped {
				t.Errorf("%s report after = %+v, want snapshot and picture kept", name, got)
			}
		}

		kept := []string{c.retained(young).Attachment, c.retained(open).Attachment}
		if !reportWaitFor(func() bool { return len(c.reportStoredFiles()) == 2 }) {
			t.Fatalf("storage holds %v, want the two pictures of the reports that stay", c.reportStoredFiles())
		}
		for _, path := range c.reportStoredFiles() {
			if !strings.HasSuffix(path, kept[0]) && !strings.HasSuffix(path, kept[1]) {
				t.Errorf("storage holds %s, which belongs to a dropped report", path)
			}
		}
		if strings.Contains(strings.Join(c.reportStoredFiles(), " "), before["picture"].Attachment) {
			t.Error("the picture of the dropped report is still in storage")
		}

		if again, err := moderation.DropOldSnapshots(c.f.app, now); err != nil || again != 0 {
			t.Errorf("second run = %d, %v, want nothing", again, err)
		}
	})

	t.Run("a day later the report that was a millisecond short is dropped", func(t *testing.T) {
		c := newCaseWorld(t)
		id := c.reportWithPicture(c.a, c.publicTrail(c.b, "one"), "spam")
		c.settleReport(id, justAfter)
		if dropped, err := moderation.DropOldSnapshots(c.f.app, now); err != nil || dropped != 0 {
			t.Fatalf("dropped = %d, %v, want 0", dropped, err)
		}
		if dropped, err := moderation.DropOldSnapshots(c.f.app, now.Add(time.Millisecond)); err != nil || dropped != 1 {
			t.Fatalf("dropped = %d, %v a millisecond later, want 1", dropped, err)
		}
	})

	t.Run("many reports are done in one run", func(t *testing.T) {
		c := newCaseWorld(t)
		const total = 1250
		err := c.f.app.RunInTransaction(func(tx core.App) error {
			collection, err := tx.FindCollectionByNameOrId("reports")
			if err != nil {
				return err
			}
			for i := range total {
				report := core.NewRecord(collection)
				report.Load(map[string]any{"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa", "category": "spam",
					"target_iri": "https://example.com/api/v1/trail/bulk" + string(rune('a'+i%26)), "comment": "bulk",
					"status": "resolved", "resolved_at": exactly, "action": "dismissed",
					"snapshot": map[string]any{"name": "bulk"}})
				if err := tx.SaveNoValidate(report); err != nil {
					return err
				}
			}
			return nil
		})
		if err != nil {
			t.Fatal(err)
		}
		dropped, err := moderation.DropOldSnapshots(c.f.app, now)
		if err != nil || dropped != total {
			t.Fatalf("dropped = %d, %v, want %d", dropped, err, total)
		}
		if left := c.count("SELECT COUNT(*) FROM reports WHERE snapshot IS NOT NULL AND snapshot != 'null'"); left != 0 {
			t.Errorf("%d reports still hold a snapshot", left)
		}
	})

	t.Run("a report that was reopened since it was chosen keeps its data", func(t *testing.T) {
		c := newCaseWorld(t)
		id := c.reportWithPicture(c.a, c.publicTrail(c.b, "one"), "spam")
		c.settleReport(id, exactly)
		before := c.retained(id)

		if result, err := moderation.Reopen(c.f.app, id); err != nil || !result.Reopened {
			t.Fatalf("reopen = %+v, %v", result, err)
		}
		dropped, err := moderation.DropSnapshotIfDue(c.f.app, id, now)
		if err != nil || dropped {
			t.Fatalf("drop of a reopened report = %v, %v, want nothing", dropped, err)
		}
		after := c.retained(id)
		if !after.hasSnapshot() || after.Attachment != before.Attachment || after.Dropped {
			t.Errorf("reopened report = %+v, want snapshot and picture kept", after)
		}
	})

	t.Run("a report that cannot be saved is logged and the others are done", func(t *testing.T) {
		c := newCaseWorld(t)
		c.f.app.Settings().Logs.MaxDays = 7
		ids := []string{
			c.reportWithPicture(c.a, c.publicTrail(c.b, "one"), "spam"),
			c.reportWithPicture(c.c, c.publicTrail(c.b, "two"), "spam"),
			c.reportWithPicture(c.a, c.publicTrail(c.b, "three"), "other"),
		}
		for _, id := range ids {
			c.settleReport(id, exactly)
		}
		stuck := ids[1]
		c.f.app.OnRecordUpdate("reports").BindFunc(func(e *core.RecordEvent) error {
			if e.Record.Id == stuck {
				return errors.New("disk full")
			}
			return e.Next()
		})

		dropped, err := moderation.DropOldSnapshots(c.f.app, now)
		if err != nil || dropped != 2 {
			t.Fatalf("dropped = %d, %v, want the two that can be saved", dropped, err)
		}
		if got := c.retained(stuck); !got.hasSnapshot() || got.Attachment == "" {
			t.Errorf("the report that failed = %+v, want its data kept", got)
		}
		for _, id := range []string{ids[0], ids[2]} {
			if got := c.retained(id); got.hasSnapshot() || got.Attachment != "" {
				t.Errorf("report %s = %+v, want it dropped", id, got)
			}
		}
		if text := loggedText(t, c.f.app); !strings.Contains(text, "could not be dropped") || !strings.Contains(text, stuck) {
			t.Errorf("the failure was not logged: %q", text)
		}
	})

	t.Run("the case shows that the saved content is gone", func(t *testing.T) {
		c := newCaseWorld(t)
		trail := c.publicTrail(c.b, "Ridge walk")
		iri := trail.GetString("iri")
		id := c.reportWithPicture(c.a, trail, "spam")
		c.settleReport(id, exactly)
		if err := c.f.app.Delete(trail); err != nil {
			t.Fatal(err)
		}

		if found := c.load("trail", iri); found.LastSaved == nil || found.Reports[0].Compare != "gone" || found.Reports[0].Attachment == nil {
			t.Fatalf("case before = %+v, want the last saved copy and the picture", found)
		}
		if dropped, err := moderation.DropOldSnapshots(c.f.app, now); err != nil || dropped != 1 {
			t.Fatalf("dropped = %d, %v", dropped, err)
		}
		found := c.load("trail", iri)
		report := found.Reports[0]
		if found.LastSaved != nil {
			t.Errorf("last_saved = %+v, want none once the copy is dropped", found.LastSaved)
		}
		if report.Compare != "dropped" || report.Attachment != nil || !report.AttachmentDropped || report.Action != "deleted" {
			t.Errorf("report in the case = %+v, want compare dropped, no picture, the dropped flag and the action", report)
		}
	})
}
