package routeimage

import (
	"bytes"
	"encoding/xml"
	"errors"
	"image"
	"image/jpeg"
	"io"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
)

const trackGPX = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
<trkpt lat="46.60" lon="7.20"/><trkpt lat="46.61" lon="7.22"/><trkpt lat="46.63" lon="7.21"/>
</trkseg></trk></gpx>`

const otherTrackGPX = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
<trkpt lat="47.00" lon="8.00"/><trkpt lat="47.02" lon="8.01"/>
</trkseg></trk></gpx>`

const routeGPX = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><rte>
<rtept lat="46.60" lon="7.20"/><rtept lat="46.62" lon="7.25"/>
</rte></gpx>`

func setupApp(t *testing.T) *pbtests.TestApp {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(&core.BoolField{Name: "is_local"})
	if err := app.Save(actors); err != nil {
		t.Fatal(err)
	}

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.TextField{Name: "author"},
		&core.TextField{Name: "name"},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 10 << 20},
		&core.FileField{Name: "photos", MaxSelect: 99, MaxSize: 10 << 20},
		&core.NumberField{Name: "thumbnail"},
	)
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}

	summitLogs := core.NewBaseCollection("summit_logs")
	summitLogs.Fields.Add(
		&core.TextField{Name: "author"},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 10 << 20},
		&core.FileField{Name: "photos", MaxSelect: 99, MaxSize: 10 << 20},
	)
	if err := app.Save(summitLogs); err != nil {
		t.Fatal(err)
	}

	// What hooks.RoutePlaceholderHandler does, minus logging.
	apply := func(e *core.RecordEvent) error {
		Apply(e.App, e.Record)
		return e.Next()
	}
	for _, c := range []string{"trails", "summit_logs"} {
		app.OnRecordCreate(c).BindFunc(apply)
		app.OnRecordUpdate(c).BindFunc(apply)
	}
	return app
}

func newTrail(t *testing.T, app core.App, local bool, gpxContent string, photos ...string) *core.Record {
	t.Helper()
	return newRecord(t, app, "trails", local, gpxContent, photos...)
}

func newRecord(t *testing.T, app core.App, collection string, local bool, gpxContent string, photos ...string) *core.Record {
	t.Helper()
	actors, _ := app.FindCollectionByNameOrId("activitypub_actors")
	author := core.NewRecord(actors)
	author.Set("is_local", local)
	if err := app.Save(author); err != nil {
		t.Fatal(err)
	}

	c, _ := app.FindCollectionByNameOrId(collection)
	record := core.NewRecord(c)
	record.Set("author", author.Id)
	if gpxContent != "" {
		gpxFile, _ := filesystem.NewFileFromBytes([]byte(gpxContent), "track.gpx")
		record.Set("gpx", gpxFile)
	}
	files := []any{}
	for _, name := range photos {
		files = append(files, upload(t, name))
	}
	record.Set("photos", files)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
	return reload(t, app, record)
}

func upload(t *testing.T, name string) *filesystem.File {
	t.Helper()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 8, 8)), nil); err != nil {
		t.Fatal(err)
	}
	f, err := filesystem.NewFileFromBytes(buf.Bytes(), name)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

func reload(t *testing.T, app core.App, record *core.Record) *core.Record {
	t.Helper()
	fresh, err := app.FindRecordById(record.Collection().Name, record.Id)
	if err != nil {
		t.Fatal(err)
	}
	return fresh
}

func storedFileExists(t *testing.T, app core.App, record *core.Record, name string) bool {
	t.Helper()
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	ok, err := fsys.Exists(record.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatal(err)
	}
	return ok
}

func onlyPlaceholder(t *testing.T, record *core.Record) string {
	t.Helper()
	photos := record.GetStringSlice("photos")
	if len(photos) != 1 || !IsPlaceholder(photos[0]) || !strings.HasSuffix(photos[0], ".svg") {
		t.Fatalf("photos = %v, want one generated svg", photos)
	}
	return photos[0]
}

func TestPlaceholderOnCreate(t *testing.T) {
	for _, collection := range []string{"trails", "summit_logs"} {
		t.Run(collection, func(t *testing.T) {
			app := setupApp(t)
			record := newRecord(t, app, collection, true, trackGPX)
			name := onlyPlaceholder(t, record)

			fsys, _ := app.NewFilesystem()
			defer fsys.Close()
			r, err := fsys.GetReader(record.BaseFilesPath() + "/" + name)
			if err != nil {
				t.Fatal(err)
			}
			defer r.Close()
			data, _ := io.ReadAll(r)
			checkSVG(t, data)
			if !bytes.Contains(data, []byte(`class="route"`)) {
				t.Fatal("the placeholder has no route")
			}
		})
	}
}

// Activities leave the placeholder out, so every instance renders its own
// for the trails it receives.
func TestPlaceholderForRemoteAuthor(t *testing.T) {
	app := setupApp(t)
	onlyPlaceholder(t, newTrail(t, app, false, trackGPX))
}

func TestPlaceholderFromRouteOnlyGPX(t *testing.T) {
	app := setupApp(t)
	onlyPlaceholder(t, newTrail(t, app, true, routeGPX))
}

func TestNoPlaceholder(t *testing.T) {
	cases := []struct {
		name   string
		local  bool
		gpx    string
		photos []string
	}{
		{"author photo", true, trackGPX, []string{"summit.jpg"}},
		{"no route", true, "", nil},
		{"broken route", true, "<gpx", nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			app := setupApp(t)
			record := newTrail(t, app, c.local, c.gpx, c.photos...)
			for _, p := range record.GetStringSlice("photos") {
				if IsPlaceholder(p) {
					t.Fatalf("photos = %v, want no placeholder", record.GetStringSlice("photos"))
				}
			}
		})
	}
}

func TestPlaceholderFollowsRoute(t *testing.T) {
	app := setupApp(t)
	trail := newTrail(t, app, true, trackGPX)
	old := onlyPlaceholder(t, trail)

	trail.Set("name", "renamed")
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}
	trail = reload(t, app, trail)
	if got := onlyPlaceholder(t, trail); got != old {
		t.Fatalf("an unrelated edit rendered the placeholder again: %s -> %s", old, got)
	}

	gpxFile, _ := filesystem.NewFileFromBytes([]byte(otherTrackGPX), "track.gpx")
	trail.Set("gpx", gpxFile)
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}
	trail = reload(t, app, trail)
	if got := onlyPlaceholder(t, trail); got == old {
		t.Fatal("a new route kept the old placeholder")
	}
	if storedFileExists(t, app, trail, old) {
		t.Fatalf("the replaced placeholder %s is still stored", old)
	}
}

// Uploading photos replaces the generated one, with the thumbnail still
// pointing at the photo it pointed at before.
func TestPlaceholderMakesWayForUploads(t *testing.T) {
	app := setupApp(t)
	trail := newTrail(t, app, true, trackGPX)
	placeholder := onlyPlaceholder(t, trail)

	trail.Set("photos+", []any{upload(t, "alpha.jpg"), upload(t, "bravo.jpg")})
	trail.Set("thumbnail", 2)
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}

	trail = reload(t, app, trail)
	photos := trail.GetStringSlice("photos")
	if len(photos) != 2 || !strings.HasPrefix(photos[0], "alpha_") || !strings.HasPrefix(photos[1], "bravo_") {
		t.Fatalf("photos = %v, want the two uploads", photos)
	}
	if got := trail.GetInt("thumbnail"); got != 1 {
		t.Fatalf("thumbnail = %d, want 1 (still bravo.jpg)", got)
	}
	if storedFileExists(t, app, trail, placeholder) {
		t.Fatalf("the placeholder %s is still stored", placeholder)
	}

	trail.Set("photos", []string{})
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}
	onlyPlaceholder(t, reload(t, app, trail))
}

func TestSummitLogPlaceholderMakesWayForUploads(t *testing.T) {
	app := setupApp(t)
	log := newRecord(t, app, "summit_logs", true, trackGPX)
	onlyPlaceholder(t, log)

	log.Set("photos+", upload(t, "summit.jpg"))
	if err := app.Save(log); err != nil {
		t.Fatal(err)
	}
	photos := reload(t, app, log).GetStringSlice("photos")
	if len(photos) != 1 || !strings.HasPrefix(photos[0], "summit_") {
		t.Fatalf("photos = %v, want only the upload", photos)
	}
}

func TestDropPlaceholderThumbnail(t *testing.T) {
	cases := []struct{ thumbnail, want int }{{0, 0}, {1, 0}, {2, 1}}
	collection := core.NewBaseCollection("trails")
	collection.Fields.Add(
		&core.FileField{Name: "photos", MaxSelect: 99},
		&core.NumberField{Name: "thumbnail"},
	)
	for _, c := range cases {
		trail := core.NewRecord(collection)
		trail.Set("photos", []string{"a_1.jpg", placeholderName + "_x.jpg", "b_2.jpg"})
		trail.Set("thumbnail", c.thumbnail)
		DropPlaceholder(trail)
		if got := trail.GetInt("thumbnail"); got != c.want {
			t.Errorf("thumbnail %d: got %d, want %d", c.thumbnail, got, c.want)
		}
		if got := strings.Join(trail.GetStringSlice("photos"), ","); got != "a_1.jpg,b_2.jpg" {
			t.Errorf("photos = %s", got)
		}
	}
}

func parseGPX(t *testing.T, content string) *gpx.Result {
	t.Helper()
	res, err := gpx.Parse(strings.NewReader(content), 10<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func TestSegmentsFromRouteOnlyResult(t *testing.T) {
	segments := Segments(parseGPX(t, routeGPX))
	if len(segments) != 1 || len(segments[0]) != 2 {
		t.Fatalf("segments = %v, want the route's two points", segments)
	}
}

// failingReader stands in for an upload whose bytes can not be read a second
// time: any reopen fails.
type failingReader struct{}

func (failingReader) Open() (io.ReadSeekCloser, error) {
	return nil, errors.New("the upload must not be reopened")
}

// pendingTrail is an unsaved trail whose gpx upload can not be opened. Saving
// it would make PocketBase open the reader too, so the tests call Apply on it
// directly.
func pendingTrail(t *testing.T, app core.App) *core.Record {
	t.Helper()
	c, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(c)
	record.Set("gpx", &filesystem.File{Reader: failingReader{}, Name: "x.gpx", OriginalName: "x.gpx", Size: 1})
	return record
}

func TestPlaceholderReusesStashedParse(t *testing.T) {
	app := setupApp(t)
	record := pendingTrail(t, app)
	gpxfile.Stash(record, &gpxfile.Parsed{Content: []byte(trackGPX), Result: parseGPX(t, trackGPX)})

	if err := Apply(app, record); err != nil {
		t.Fatalf("Apply = %v, want nil (the stashed parse must be used, not the upload)", err)
	}
	photos, _ := record.GetRaw("photos").([]any)
	if len(photos) != 1 {
		t.Fatalf("photos = %v, want one generated file", photos)
	}
	file, ok := photos[0].(*filesystem.File)
	if !ok || !IsPlaceholder(file.Name) {
		t.Fatalf("photos[0] = %#v, want a placeholder file", photos[0])
	}
}

func TestPlaceholderSkipsStashedNoTrack(t *testing.T) {
	app := setupApp(t)
	record := pendingTrail(t, app)
	gpxfile.Stash(record, &gpxfile.Parsed{Content: []byte("<gpx><trk></trk></gpx>"), Result: nil})

	if err := Apply(app, record); err != nil {
		t.Fatalf("Apply = %v, want nil", err)
	}
	if photos := photoEntries(record); len(photos) != 0 {
		t.Fatalf("photos = %v, want none", photos)
	}
}

// An empty <trk> beside a populated <rte> is "no track" for db/gpx. The
// placeholder used to fall back to the route here.
func TestNoPlaceholderForEmptyTrackBesideRoute(t *testing.T) {
	const emptyTrackBesideRoute = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg></trkseg></trk><rte>
<rtept lat="46.60" lon="7.20"/><rtept lat="46.62" lon="7.25"/>
</rte></gpx>`

	app := setupApp(t)
	c, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(c)
	file, err := filesystem.NewFileFromBytes([]byte(emptyTrackBesideRoute), "track.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)
	if err := Apply(app, record); err != nil {
		t.Fatalf("Apply = %v, want nil", err)
	}
	if photos := photoEntries(record); len(photos) != 0 {
		t.Fatalf("photos = %v, want none", photos)
	}

	saved := newTrail(t, app, true, emptyTrackBesideRoute)
	if photos := saved.GetStringSlice("photos"); len(photos) != 0 {
		t.Fatalf("saved photos = %v, want none", photos)
	}
}

// The seed hashes every byte of the file, also what follows the closing root
// element that Parse never reads (Pitfall 8), so existing placeholders keep
// their look.
func TestPlaceholderSeedCoversWholeFile(t *testing.T) {
	full := []byte(trackGPX + "\n<!-- tail -->\n")

	app := setupApp(t)
	c, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(c)
	upload, err := filesystem.NewFileFromBytes(full, "track.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", upload)
	if err := Apply(app, record); err != nil {
		t.Fatal(err)
	}

	photos, _ := record.GetRaw("photos").([]any)
	if len(photos) != 1 {
		t.Fatalf("photos = %v, want one generated file", photos)
	}
	rd, err := photos[0].(*filesystem.File).Reader.Open()
	if err != nil {
		t.Fatal(err)
	}
	defer rd.Close()
	got, err := io.ReadAll(rd)
	if err != nil {
		t.Fatal(err)
	}

	segments := Segments(parseGPX(t, trackGPX))
	if want := Render(segments, seed(full)); !bytes.Equal(got, want) {
		t.Fatal("the placeholder is not seeded from the whole file")
	}
	if bytes.Equal(Render(segments, seed([]byte(trackGPX))), Render(segments, seed(full))) {
		t.Fatal("the tail does not change the seed, so this test proves nothing")
	}
}

func TestRenderEdgeCases(t *testing.T) {
	cases := map[string]struct {
		segments [][]Point
		route    bool
	}{
		"no segments":      {nil, false},
		"single point":     {[][]Point{{{46.6, 7.2}}}, true},
		"north-south only": {[][]Point{{{46.6, 7.2}, {46.7, 7.2}}}, true},
		"invalid points":   {[][]Point{{{91, 7.2}, {46.6, 181}}}, false},
	}
	for name, c := range cases {
		t.Run(name, func(t *testing.T) {
			data := Render(c.segments, 1)
			checkSVG(t, data)
			if got := bytes.Contains(data, []byte(`class="route"`)); got != c.route {
				t.Fatalf("has route = %v, want %v", got, c.route)
			}
			if bytes.Contains(data, []byte("NaN")) || bytes.Contains(data, []byte("Inf")) {
				t.Fatal("the SVG holds an invalid number")
			}
		})
	}
}

// The route is fitted into the centred square, so the square crop of the
// trail list keeps all of it.
func TestRouteFitsCentreSquare(t *testing.T) {
	wide := [][]Point{{{46.6, 6.0}, {46.6, 9.0}}}
	for _, line := range project(wide) {
		for _, p := range line {
			left := float64(Width-Height) / 2
			if p.x < left || p.x > left+Height || p.y < 0 || p.y > Height {
				t.Fatalf("point %v lies outside the centre square", p)
			}
		}
	}
}

func TestSimplify(t *testing.T) {
	line := []vec{{0, 0}, {1, 0.1}, {2, 0}, {3, 5}, {4, 0}}
	got := simplify(line, 0.5)
	want := []vec{{0, 0}, {2, 0}, {3, 5}, {4, 0}}
	if len(got) != len(want) {
		t.Fatalf("simplify = %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("simplify = %v, want %v", got, want)
		}
	}
}

func checkSVG(t *testing.T, data []byte) {
	t.Helper()
	var root struct {
		XMLName xml.Name
		Width   int `xml:"width,attr"`
		Height  int `xml:"height,attr"`
	}
	if err := xml.Unmarshal(data, &root); err != nil {
		t.Fatalf("not well-formed XML: %v", err)
	}
	if root.XMLName.Local != "svg" || root.Width != Width || root.Height != Height {
		t.Fatalf("root = %s %dx%d, want svg %dx%d", root.XMLName.Local, root.Width, root.Height, Width, Height)
	}
}
