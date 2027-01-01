// Package gpxfile turns a record's gpx file into a db/gpx Result under the
// collection's own byte cap.
//
// It is a leaf package. It imports only PocketBase and pocketbase/gpx, because
// util imports services/routeimage: a helper living in util could not be used
// by routeimage without an import cycle. It also holds the name limit applied
// when a GPX name fills a record.
package gpxfile

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
)

// ErrNoFile reports a record that has neither a pending upload nor a stored
// gpx file. It is not a gpx sentinel, so it is never mistaken for a bad file.
var ErrNoFile = errors.New("gpxfile: record has no gpx file")

// Custom record keys. They are not schema fields, so PocketBase neither
// persists them nor puts them in the JSON response (unless the response is
// built with WithCustomData(true)).
const (
	parsedKey  = "__gpx_parsed"
	derivedKey = "__gpx_derived"
)

// Parsed is what Load read from a record.
type Parsed struct {
	// Content is the raw bytes read, at most MaxSize+1 of them.
	Content []byte
	// Result is nil when Parse failed, including gpx.ErrNoTrack.
	Result *gpx.Result
	// FileHeights records whether the file had usable heights before a forced
	// terrain step, which Result no longer tells; nil means derive it from Result.
	FileHeights *bool
}

// MaxSize returns the byte cap of the collection's own gpx file field. A field
// without a size limit gets PocketBase's default, which is what the upload
// itself is held to.
func MaxSize(c *core.Collection) (int64, error) {
	field, ok := c.Fields.GetByName("gpx").(*core.FileField)
	if !ok {
		return 0, fmt.Errorf("%s has no gpx file field", c.Name)
	}
	if field.MaxSize <= 0 {
		return core.DefaultFileFieldMaxSize, nil
	}
	return field.MaxSize, nil
}

// Load reads and parses the record's gpx: the upload that is pending with this
// save (the last one, as the field holds a single file), or else the stored
// file.
//
// A read failure or a missing file returns (nil, err) where err is never a gpx
// sentinel, so storage problems are not reported as bad files. A parse failure
// returns the Parsed bytes together with the gpx sentinel error. On success
// both are set.
func Load(app core.App, r *core.Record, fallbackName string) (*Parsed, error) {
	limit, err := MaxSize(r.Collection())
	if err != nil {
		return nil, err
	}

	content, err := readSource(app, r, limit)
	if err != nil {
		return nil, err
	}

	res, err := gpx.Parse(bytes.NewReader(content), limit, fallbackName)
	return &Parsed{Content: content, Result: res}, err
}

// readSource reads at most limit+1 bytes, so a file over the cap reaches Parse
// as more than limit bytes and is rejected there as too large.
func readSource(app core.App, r *core.Record, limit int64) ([]byte, error) {
	var src io.ReadCloser
	if uploads := r.GetUnsavedFiles("gpx"); len(uploads) > 0 {
		rd, err := uploads[len(uploads)-1].Reader.Open()
		if err != nil {
			return nil, fmt.Errorf("read gpx: %w", err)
		}
		src = rd
	} else {
		name := r.GetString("gpx")
		if name == "" {
			return nil, ErrNoFile
		}
		fsys, err := app.NewFilesystem()
		if err != nil {
			return nil, fmt.Errorf("read gpx: %w", err)
		}
		defer fsys.Close()
		rd, err := fsys.GetReader(r.BaseFilesPath() + "/" + name)
		if err != nil {
			return nil, fmt.Errorf("read gpx: %w", err)
		}
		src = rd
	}
	defer src.Close()

	content, err := io.ReadAll(io.LimitReader(src, limit+1))
	if err != nil {
		return nil, fmt.Errorf("read gpx: %w", err)
	}
	return content, nil
}

// SameAsStored reports whether the record's pending gpx upload has exactly the
// bytes of the gpx file already stored on it. Any read failure, a new record or
// a record without a stored file reports false, so the upload is then measured
// as usual.
func SameAsStored(app core.App, r *core.Record) bool {
	uploads := r.GetUnsavedFiles("gpx")
	if r.IsNew() || len(uploads) == 0 {
		return false
	}
	upload := uploads[len(uploads)-1]
	name := r.Original().GetString("gpx")
	if name == "" {
		return false
	}
	limit, err := MaxSize(r.Collection())
	if err != nil || upload.Size > limit {
		return false
	}

	fsys, err := app.NewFilesystem()
	if err != nil {
		return false
	}
	defer fsys.Close()
	key := r.BaseFilesPath() + "/" + name
	attrs, err := fsys.Attributes(key)
	if err != nil || attrs.Size != upload.Size {
		return false
	}
	stored, err := readAll(fsys.GetReader(key))
	if err != nil {
		return false
	}
	pending, err := readAll(upload.Reader.Open())
	if err != nil {
		return false
	}
	return bytes.Equal(stored, pending)
}

func readAll(rc io.ReadCloser, err error) ([]byte, error) {
	if err != nil {
		return nil, err
	}
	defer rc.Close()
	return io.ReadAll(rc)
}

// Stash keeps a parsed gpx on the record for later hooks of the same request.
// It lives on the request's own record, never in a package variable, so
// parallel saves share no state.
func Stash(r *core.Record, p *Parsed) {
	r.Set(parsedKey, p)
}

// Stashed returns what Stash stored, if anything.
func Stashed(r *core.Record) (*Parsed, bool) {
	p, ok := r.GetRaw(parsedKey).(*Parsed)
	if !ok || p == nil {
		return nil, false
	}
	return p, true
}

// MarkDerived records that the request hook already derived this record's
// gpx values from the very bytes being saved.
func MarkDerived(r *core.Record) {
	r.Set(derivedKey, true)
}

// IsDerived reports whether MarkDerived was called on the record.
func IsDerived(r *core.Record) bool {
	v, _ := r.GetRaw(derivedKey).(bool)
	return v
}

// defaultNameMax is PocketBase's text field limit when TextField.Max is 0.
const defaultNameMax = 5000

// NameMax returns the name field limit of the collection in code points.
func NameMax(c *core.Collection) int {
	if field, ok := c.Fields.GetByName("name").(*core.TextField); ok && field.Max > 0 {
		return field.Max
	}
	return defaultNameMax
}

// TruncateRunes cuts s to at most max code points. PocketBase measures text
// length in code points, so cutting by bytes would split a character or still
// fail validation.
func TruncateRunes(s string, max int) string {
	if max < 0 || utf8.RuneCountInString(s) <= max {
		return s
	}
	return string([]rune(s)[:max])
}
