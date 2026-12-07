// Package gpxfile is the one place that turns a record's gpx file into a
// db/gpx Result under the collection's own byte cap (D-03, 46-D-10).
//
// It is a leaf package. It imports only PocketBase and pocketbase/gpx, because
// util imports services/routeimage: a helper living in util could not be used
// by routeimage without an import cycle.
package gpxfile

import (
	"bytes"
	"errors"
	"fmt"
	"io"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
)

// ErrNoFile reports a record that has neither a pending upload nor a stored
// gpx file. It is never a gpx sentinel, so it can not be mistaken for a bad
// file.
var ErrNoFile = errors.New("gpxfile: record has no gpx file")

// Custom record keys. They are not schema fields, so PocketBase neither
// persists them nor puts them in the JSON response (unless the response is
// built with WithCustomData(true)). That was reproduced against a real app in
// the phase research.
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
