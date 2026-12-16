package moderation

import (
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

// SnapshotRetention is how long the saved content and the picture of a report
// are kept after the report was resolved.
const SnapshotRetention = 30 * 24 * time.Hour

const retentionPage = 100

// DropOldSnapshots removes the saved content and the attached picture of every
// report that was resolved SnapshotRetention ago or longer, and returns the
// number of reports it changed. Open reports are never touched. A report that
// can't be saved is logged and skipped.
func DropOldSnapshots(app core.App, now time.Time) (int, error) {
	cutoff := now.UTC().Add(-SnapshotRetention).Format(types.DefaultDateLayout)
	dropped, after := 0, ""
	for {
		var ids []string
		err := app.DB().NewQuery(`SELECT id FROM reports WHERE status = 'resolved'
			AND COALESCE(resolved_at, '') != '' AND resolved_at <= {:cutoff} AND id > {:after}
			AND (` + holdsSnapshot + `) ORDER BY id LIMIT {:limit}`).
			Bind(dbx.Params{"cutoff": cutoff, "after": after, "limit": retentionPage}).Column(&ids)
		if err != nil {
			return dropped, err
		}
		for _, id := range ids {
			done, err := DropSnapshotIfDue(app, id, now)
			if err != nil {
				app.Logger().Error("The saved content of a report could not be dropped", "report", id, "error", err)
				continue
			}
			if done {
				dropped++
			}
		}
		if len(ids) < retentionPage {
			return dropped, nil
		}
		after = ids[len(ids)-1]
	}
}

// holdsSnapshot is true for a report that still has a saved copy or a picture.
const holdsSnapshot = `(snapshot IS NOT NULL AND snapshot != '' AND snapshot != 'null')
	OR (attachment IS NOT NULL AND attachment != '')`

// DropSnapshotIfDue drops the saved content and the picture of one report when
// it is resolved and was resolved SnapshotRetention ago or longer. The
// conditions are read again inside the write, so a report that was reopened
// since it was chosen keeps its data.
func DropSnapshotIfDue(app core.App, id string, now time.Time) (bool, error) {
	cutoff := now.UTC().Add(-SnapshotRetention).Format(types.DefaultDateLayout)
	changed := false
	err := app.RunInTransaction(func(tx core.App) error {
		var due int
		err := tx.DB().NewQuery(`SELECT COUNT(*) FROM reports WHERE id = {:id} AND status = 'resolved'
			AND COALESCE(resolved_at, '') != '' AND resolved_at <= {:cutoff} AND (` + holdsSnapshot + `)`).
			Bind(dbx.Params{"id": id, "cutoff": cutoff}).Row(&due)
		if err != nil || due == 0 {
			return err
		}
		report, err := tx.FindRecordById("reports", id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		hadPicture := report.GetString("attachment") != ""
		report.Set("snapshot", nil)
		report.Set("attachment", nil)
		if hadPicture {
			report.Set("attachment_dropped", true)
		}
		if err := tx.Save(report); err != nil {
			return fmt.Errorf("save report: %w", err)
		}
		changed = true
		return nil
	})
	return changed && err == nil, err
}
