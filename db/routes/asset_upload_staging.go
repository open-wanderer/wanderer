package routes

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

// stagedAssetFileField is installed on a private, per-upload schema copy, not
// the live collection. PocketBase still validates the typed upload normally
// and runs record/model hooks. Only the actual I/O in the file interceptor is
// replaced: this one field was uploaded before acquiring the SQLite writer.
type stagedAssetFileField struct{ *core.FileField }

type stagedAssetFileContextKey struct{}

type stagedAssetFile struct {
	record   *core.Record
	file     *filesystem.File
	filename string
	key      string
	fs       *filesystem.System
	started  bool // upload may have created the object even if it returned an error

	writerEntered  bool
	writerFinished bool
	readyToCommit  bool
	committed      bool
	keep           bool
}

func newStagedAssetDraft(collection *core.Collection, body map[string]any) (*core.Record, error) {
	schema := *collection
	schema.Fields = slices.Clone(collection.Fields)
	for i, field := range schema.Fields {
		if field.GetName() != "file" {
			continue
		}
		if fileField, ok := field.(*core.FileField); ok && !fileField.IsMultiple() {
			schema.Fields[i] = &stagedAssetFileField{fileField}
			record := core.NewRecord(&schema)
			record.Load(body)
			return record, nil
		}
		break
	}
	return nil, errors.New("expected a single asset file field")
}

func (f *stagedAssetFileField) Intercept(ctx context.Context, app core.App, record *core.Record, action string, next func() error) error {
	switch action {
	case core.InterceptorActionCreateExecute:
		stage, _ := ctx.Value(stagedAssetFileContextKey{}).(*stagedAssetFile)
		if stage == nil || !app.IsTransactional() || !stage.matches(record) {
			return errors.New("staged asset file does not match the validated record")
		}
		// FileField.ValidateValue rejects a new plain filename. The swap must
		// happen here, after typed validation and just before the INSERT.
		record.SetRaw(f.Name, stage.filename)
		return next()
	case core.InterceptorActionAfterCreate, core.InterceptorActionAfterCreateError:
		// This field didn't do a native upload. In particular, don't let
		// FileField list/delete an empty record directory on rollback:
		// only the caller owns cleanup of the exact staged object.
		return next()
	default:
		return f.FileField.Intercept(ctx, app, record, action, next)
	}
}

func (s *stagedAssetFile) matches(record *core.Record) bool {
	files := record.GetUnsavedFiles("file")
	return record == s.record && record.IsNew() && trailRecordID.MatchString(record.Id) &&
		len(files) == 1 && files[0] == s.file && files[0].Name == s.filename &&
		s.filename != "" && !strings.ContainsAny(s.filename, `/\`) && record.BaseFilesPath()+"/"+s.filename == s.key
}

func (s *stagedAssetFile) upload(ctx context.Context, app core.App) error {
	if !s.matches(s.record) {
		return errors.New("invalid staged asset file")
	}
	fs, err := app.NewFilesystem()
	if err != nil {
		return err
	}
	s.fs = fs
	fs.SetContext(ctx)
	// Write the randomized key directly, as PocketBase's FileField does.
	// S3 can refuse HEAD on a missing key even when PUT is allowed.
	s.started = true
	return fs.UploadFile(s.file, s.key)
}

func (s *stagedAssetFile) trackWriter(tx *core.TxAppInfo) {
	s.writerEntered = true
	tx.OnComplete(func(txErr error) error {
		// This receives SQL's result, not errors subsequently returned by
		// the record after-commit hooks.
		s.writerFinished = true
		s.committed = txErr == nil && s.readyToCommit
		return nil
	})
}

func (s *stagedAssetFile) finish(app core.App) {
	if s.fs == nil {
		return
	}
	defer s.fs.Close()
	if !s.started || s.keep || s.committed {
		return
	}
	if s.writerEntered && (!s.writerFinished || s.readyToCommit) {
		// A missing completion or failed COMMIT can be ambiguous. Leaking
		// an unreferenced object is safer than deleting committed media.
		app.Logger().Warn("Retained staged upload after uncertain database outcome", "file", s.key)
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	s.fs.SetContext(ctx)
	if err := s.fs.Delete(s.key); err != nil && !errors.Is(err, filesystem.ErrNotFound) {
		app.Logger().Warn("Failed to delete staged asset file", "file", s.key, "error", err)
	}
}
