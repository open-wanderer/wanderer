package gpxfile

import (
	"errors"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
)

const trackGPX = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
<trkpt lat="46.60" lon="7.20"/><trkpt lat="46.61" lon="7.22"/><trkpt lat="46.63" lon="7.21"/>
</trkseg></trk></gpx>`

const emptyTrackGPX = `<gpx><trk><trkseg></trkseg></trk></gpx>`

// newTrailsApp builds a trails collection whose gpx field has the given
// MaxSize, the way the real schema declares it.
func newTrailsApp(t *testing.T, maxSize int64) (*pbtests.TestApp, *core.Collection) {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.TextField{Name: "name"},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: maxSize},
	)
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	return app, trails
}

func upload(t *testing.T, content string) *filesystem.File {
	t.Helper()
	file, err := filesystem.NewFileFromBytes([]byte(content), "track.gpx")
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func TestMaxSize(t *testing.T) {
	t.Run("uses the field's own size", func(t *testing.T) {
		c := core.NewBaseCollection("summit_logs")
		c.Fields.Add(&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 2 << 30})
		got, err := MaxSize(c)
		if err != nil || got != 2<<30 {
			t.Fatalf("MaxSize = %d, %v; want %d", got, err, int64(2<<30))
		}
	})
	t.Run("falls back to the PocketBase default without a limit", func(t *testing.T) {
		c := core.NewBaseCollection("trails")
		c.Fields.Add(&core.FileField{Name: "gpx", MaxSelect: 1})
		got, err := MaxSize(c)
		if err != nil || got != core.DefaultFileFieldMaxSize {
			t.Fatalf("MaxSize = %d, %v; want %d", got, err, int64(core.DefaultFileFieldMaxSize))
		}
	})
	t.Run("rejects a gpx field that is not a file field", func(t *testing.T) {
		c := core.NewBaseCollection("trails")
		c.Fields.Add(&core.TextField{Name: "gpx"})
		if _, err := MaxSize(c); err == nil {
			t.Fatal("MaxSize on a text field gpx returned no error")
		}
	})
	t.Run("rejects a collection without a gpx field", func(t *testing.T) {
		c := core.NewBaseCollection("lists")
		if _, err := MaxSize(c); err == nil {
			t.Fatal("MaxSize without a gpx field returned no error")
		}
	})
}

func TestLoadPendingUpload(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("gpx", upload(t, trackGPX))

	p, err := Load(app, record, "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if p.Result == nil || p.Result.PointCount != 3 {
		t.Fatalf("Result = %+v, want 3 points", p.Result)
	}
	if string(p.Content) != trackGPX {
		t.Error("Content differs from the upload")
	}
}

func TestLoadTakesTheLastUpload(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("gpx", upload(t, emptyTrackGPX))
	record.Set("gpx", upload(t, trackGPX))

	p, err := Load(app, record, "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if p.Result.PointCount != 3 {
		t.Errorf("PointCount = %d, want 3 (the last selection)", p.Result.PointCount)
	}
}

func TestLoadStoredFile(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("name", "stored")
	record.Set("gpx", upload(t, trackGPX))
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}

	fresh, err := app.FindRecordById("trails", record.Id)
	if err != nil {
		t.Fatal(err)
	}
	if len(fresh.GetUnsavedFiles("gpx")) != 0 {
		t.Fatal("fresh record has a pending upload")
	}
	p, err := Load(app, fresh, "")
	if err != nil {
		t.Fatalf("Load stored: %v", err)
	}
	if p.Result.PointCount != 3 {
		t.Errorf("PointCount = %d, want 3", p.Result.PointCount)
	}
}

func TestLoadWithoutFile(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	p, err := Load(app, core.NewRecord(trails), "")
	if p != nil || !errors.Is(err, ErrNoFile) {
		t.Fatalf("Load = %v, %v; want nil, ErrNoFile", p, err)
	}
}

func TestLoadStoredFileMissingFromStorageIsNotAGpxError(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("gpx", "gone_abc123.gpx")

	p, err := Load(app, record, "")
	if p != nil || err == nil {
		t.Fatalf("Load = %v, %v; want nil and an error", p, err)
	}
	for _, sentinel := range []error{gpx.ErrTruncated, gpx.ErrNoTrack, gpx.ErrTooLarge, gpx.ErrMalformed, gpx.ErrTooComplex} {
		if errors.Is(err, sentinel) {
			t.Errorf("an I/O failure was reported as %v", sentinel)
		}
	}
}

func TestLoadOverTheCap(t *testing.T) {
	app, trails := newTrailsApp(t, 100)
	padded := strings.Replace(trackGPX, "<trk>", "<!-- "+strings.Repeat("x", 200)+" --><trk>", 1)
	if len(padded) <= 300 {
		t.Fatalf("test input is %d bytes, want at least 300", len(padded))
	}
	record := core.NewRecord(trails)
	record.Set("gpx", upload(t, padded))

	p, err := Load(app, record, "")
	if !errors.Is(err, gpx.ErrTooLarge) {
		t.Fatalf("err = %v, want gpx.ErrTooLarge", err)
	}
	if p == nil {
		t.Fatal("Load returned no Parsed for a parse failure")
	}
	if len(p.Content) != 101 {
		t.Errorf("len(Content) = %d, want 101 (cap + 1)", len(p.Content))
	}
	if p.Result != nil {
		t.Error("Result is set for a rejected file")
	}
}

func TestLoadNoTrack(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("gpx", upload(t, emptyTrackGPX))

	p, err := Load(app, record, "")
	if !errors.Is(err, gpx.ErrNoTrack) {
		t.Fatalf("err = %v, want gpx.ErrNoTrack", err)
	}
	if p == nil || p.Result != nil || string(p.Content) != emptyTrackGPX {
		t.Fatalf("Parsed = %+v, want Content set and a nil Result", p)
	}
}

func TestLoadPassesTheFallbackName(t *testing.T) {
	app, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	record.Set("gpx", upload(t, trackGPX))

	p, err := Load(app, record, "Morning Hike")
	if err != nil {
		t.Fatal(err)
	}
	if p.Result.Name != "Morning Hike" {
		t.Errorf("Name = %q, want the fallback", p.Result.Name)
	}
}

func TestStash(t *testing.T) {
	_, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	if p, ok := Stashed(record); ok || p != nil {
		t.Fatalf("fresh record: Stashed = %v, %v", p, ok)
	}

	want := &Parsed{Content: []byte("x")}
	Stash(record, want)
	got, ok := Stashed(record)
	if !ok || got != want {
		t.Fatalf("Stashed = %p, %v; want %p, true", got, ok, want)
	}
	if other, ok := Stashed(core.NewRecord(trails)); ok || other != nil {
		t.Error("a second record shares the stash")
	}
}

func TestMarkDerived(t *testing.T) {
	_, trails := newTrailsApp(t, 10<<20)
	record := core.NewRecord(trails)
	if IsDerived(record) {
		t.Fatal("fresh record is marked derived")
	}
	MarkDerived(record)
	if !IsDerived(record) {
		t.Error("IsDerived = false after MarkDerived")
	}
	if IsDerived(core.NewRecord(trails)) {
		t.Error("a second record shares the marker")
	}
}

func TestTruncateRunes(t *testing.T) {
	long := strings.Repeat("ä", 6000)
	got := TruncateRunes(long, 5000)
	if n := utf8.RuneCountInString(got); n != 5000 {
		t.Errorf("rune count = %d, want 5000", n)
	}
	if !utf8.ValidString(got) {
		t.Error("truncated string is not valid UTF-8")
	}
	if short := "short"; TruncateRunes(short, 5000) != short {
		t.Error("a string under the limit must be unchanged")
	}
	if TruncateRunes("abc", 3) != "abc" {
		t.Error("a string at the limit must be unchanged")
	}
	if TruncateRunes("abc", -1) != "abc" {
		t.Error("a negative limit must leave the string unchanged")
	}
}

func TestNameMax(t *testing.T) {
	collectionWith := func(max int) *core.Collection {
		c := core.NewBaseCollection("trails")
		c.Fields.Add(&core.TextField{Name: "name", Max: max})
		return c
	}
	if got := NameMax(collectionWith(0)); got != 5000 {
		t.Fatalf("Max 0 gives %d, want 5000", got)
	}
	if got := NameMax(collectionWith(80)); got != 80 {
		t.Fatalf("Max 80 gives %d, want 80", got)
	}
	if got := NameMax(core.NewBaseCollection("trails")); got != 5000 {
		t.Fatalf("a collection without a name field gives %d, want 5000", got)
	}
}
