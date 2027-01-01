package gpx

import (
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"testing"
)

// sentinels are the five typed errors a caller can test with errors.Is.
var sentinels = []error{ErrTruncated, ErrNoTrack, ErrTooLarge, ErrMalformed, ErrTooComplex}

// sentinelCount counts how many sentinels err matches. Every error Parse
// returns must match exactly one.
func sentinelCount(err error) int {
	n := 0
	for _, s := range sentinels {
		if errors.Is(err, s) {
			n++
		}
	}
	return n
}

// wantErr asserts Parse failed with exactly the sentinel want and no Result.
func wantErr(t *testing.T, res *Result, err error, want error) {
	t.Helper()
	if res != nil {
		t.Errorf("Result is non-nil on error %v", err)
	}
	if !errors.Is(err, want) {
		t.Errorf("err = %v, want %v", err, want)
		return
	}
	if n := sentinelCount(err); n != 1 {
		t.Errorf("err %q matches %d sentinels, want exactly 1", err, n)
	}
}

func parseString(s string) (*Result, error) {
	return Parse(strings.NewReader(s), 25<<20, "")
}

// repeatReader streams head, n copies of item and tail without ever holding
// the whole document, so the cap tests never build a multi-megabyte slice.
type repeatReader struct {
	head, item, tail string
	n                int
	stage, idx, off  int
}

func (r *repeatReader) Read(p []byte) (int, error) {
	total := 0
	for total < len(p) {
		var src string
		switch r.stage {
		case 0:
			src = r.head
		case 1:
			if r.idx >= r.n {
				r.stage, r.off = 2, 0
				continue
			}
			src = r.item
		case 2:
			src = r.tail
		default:
			if total == 0 {
				return 0, io.EOF
			}
			return total, nil
		}
		k := copy(p[total:], src[r.off:])
		total += k
		r.off += k
		if r.off == len(src) {
			r.off = 0
			if r.stage == 1 {
				r.idx++
			} else {
				r.stage++
			}
		}
	}
	return total, nil
}

const onePoint = `<trk><trkseg><trkpt lat="47" lon="11"/></trkseg></trk>`

func readFixture10(t *testing.T) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(corpusRoot, "10-realistic-track", "input.gpx"))
	if err != nil {
		t.Fatalf("fixture 10: %v", err)
	}
	return string(b)
}

func TestTruncated(t *testing.T) {
	full := readFixture10(t)
	if _, err := parseString(full); err != nil {
		t.Fatalf("the intact fixture must parse: %v", err)
	}
	// Three places to cut: in the middle of text, in the middle of a tag, and
	// right after a complete child.
	cuts := map[string]int{
		"mid-text":                   strings.Index(full, "Alpine Ridge Loop") + 6,
		"mid-tag":                    strings.Index(full, "<trkpt") + 8,
		"after a complete </trkpt>":  strings.Index(full, "</trkpt>") + len("</trkpt>"),
		"inside the xml declaration": 20,
		"inside an end tag":          strings.Index(full, "</gpx>") + 4,
	}
	for name, at := range cuts {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(full[:at])
			wantErr(t, res, err, ErrTruncated)
		})
	}

	// A document cut inside CDATA, a comment or a processing instruction is
	// truncated too. encoding/xml words the CDATA case differently.
	tolerant, err := os.ReadFile(filepath.Join("testdata", "exporters", "tolerant-fields.gpx"))
	if err != nil {
		t.Fatal(err)
	}
	const cdataOpen = "<![CDATA["
	cdataAt := strings.Index(string(tolerant), cdataOpen)
	if cdataAt < 0 {
		t.Fatalf("tolerant-fields.gpx has no CDATA section")
	}
	inside := map[string]string{
		"cut inside CDATA, inline":          `<gpx><metadata><desc><![CDATA[abc`,
		"cut inside CDATA, exporter sample": string(tolerant[:cdataAt+len(cdataOpen)+3]),
		"cut inside a comment":              `<gpx><!-- abc`,
		"cut inside a processing instruct":  `<gpx><?pi abc`,
	}
	for name, doc := range inside {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(doc)
			wantErr(t, res, err, ErrTruncated)
		})
	}

	t.Run("stdlib reports a cut inside CDATA as an unexpected EOF", func(t *testing.T) {
		d := xml.NewDecoder(strings.NewReader(`<gpx><desc><![CDATA[abc`))
		d.Strict = false
		var err error
		for err == nil {
			_, err = d.Token()
		}
		var se *xml.SyntaxError
		if !errors.As(err, &se) || !strings.HasPrefix(se.Msg, "unexpected EOF") {
			t.Fatalf("decoder error = %#v, want *xml.SyntaxError whose Msg starts with %q", err, "unexpected EOF")
		}
		t.Logf("stdlib message for a cut inside CDATA: %q", se.Msg)
	})

	// The classification rests on the stdlib reporting a truncated document as
	// a SyntaxError with exactly this message. If a Go release changes it,
	// this test fails instead of truncated files turning into ErrMalformed.
	t.Run("stdlib still reports unexpected EOF", func(t *testing.T) {
		d := xml.NewDecoder(strings.NewReader(full[:strings.Index(full, "</trkpt>")+len("</trkpt>")]))
		d.Strict = false
		d.Entity = xml.HTMLEntity
		var err error
		for err == nil {
			_, err = d.Token()
		}
		var se *xml.SyntaxError
		if !errors.As(err, &se) || se.Msg != "unexpected EOF" {
			t.Fatalf("decoder error = %#v, want *xml.SyntaxError with Msg %q", err, "unexpected EOF")
		}
	})
}

func TestNoTrack(t *testing.T) {
	cases := map[string]string{
		"only waypoints": `<gpx><wpt lat="47" lon="11"><name>x</name></wpt><wpt lat="47.1" lon="11"/></gpx>`,
		"trk with only positionless points": `<gpx><trk><trkseg>` +
			`<trkpt><time>2024-05-01T10:00:00Z</time></trkpt><trkpt lat="N/A" lon="11"/></trkseg></trk></gpx>`,
		"trk without points": `<gpx><trk><name>x</name><trkseg/></trk></gpx>`,
		"bare gpx":           `<gpx/>`,
	}
	for name, doc := range cases {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(doc)
			wantErr(t, res, err, ErrNoTrack)
		})
	}
}

func TestNoTrackKeepsDocumentText(t *testing.T) {
	doc := `<gpx><metadata><name>Huts</name><desc>Alps</desc></metadata>` +
		`<trk><name>Ignored</name><trkseg/></trk>` +
		`<wpt lat="47" lon="11"><name>Hut</name><desc>Open</desc><sym>Lodge</sym></wpt></gpx>`
	_, err := parseString(doc)
	var noTrack *NoTrackError
	if !errors.As(err, &noTrack) {
		t.Fatalf("err = %v, want a *NoTrackError", err)
	}
	if noTrack.Name != "Huts" || noTrack.Description != "Alps" {
		t.Errorf("name %q description %q, want Huts and Alps", noTrack.Name, noTrack.Description)
	}
	want := []Waypoint{{Lat: 47, Lon: 11, Name: "Hut", Description: "Open", Icon: iconFor("Lodge")}}
	if !reflect.DeepEqual(noTrack.Waypoints, want) {
		t.Errorf("waypoints = %+v, want %+v", noTrack.Waypoints, want)
	}

	_, err = Parse(strings.NewReader(`<gpx><wpt lat="47" lon="11"/></gpx>`), 1<<20, "huts")
	if !errors.As(err, &noTrack) || noTrack.Name != "huts" {
		t.Errorf("err = %v, want a *NoTrackError named by the fallback", err)
	}
}

func TestTracksWithoutPointsPromoteRoutes(t *testing.T) {
	cases := map[string]string{
		"childless trk":            `<gpx><trk/><rte><name>r</name><rtept lat="47" lon="11"/><rtept lat="47.1" lon="11"/></rte></gpx>`,
		"trk with an empty trkseg": `<gpx><rte><name>r</name><rtept lat="47" lon="11"/><rtept lat="47.1" lon="11"/></rte><trk><name>t</name><trkseg/></trk></gpx>`,
		"trk with positionless points": `<gpx><trk><name>t</name><trkseg><trkpt lat="N/A" lon="11"/></trkseg></trk>` +
			`<rte><name>r</name><rtept lat="47" lon="11"/><rtept lat="47.1" lon="11"/></rte></gpx>`,
	}
	for name, doc := range cases {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(doc)
			if err != nil {
				t.Fatalf("got %v, want the routes measured", err)
			}
			if res.PointCount != 2 || res.Name != "r" || res.Start.Lat != 47 {
				t.Errorf("points %d, name %q, start %v; want 2, \"r\" and the route start", res.PointCount, res.Name, res.Start)
			}
		})
	}
}

func TestLeadingEmptyTrackSuppliesNothing(t *testing.T) {
	res, err := parseString(`<gpx><trk><name>empty</name><trkseg/></trk>` +
		`<trk><name>real</name><trkseg><trkpt lat="47" lon="11"><time>2024-05-01T08:00:00Z</time></trkpt>` +
		`<trkpt lat="47.1" lon="11"><time>2024-05-01T08:05:00Z</time></trkpt></trkseg></trk></gpx>`)
	if err != nil {
		t.Fatal(err)
	}
	if res.Name != "real" || res.Start.Lat != 47 || res.StartDate != "2024-05-01" {
		t.Errorf("name %q, start %v, date %q; want the second track's", res.Name, res.Start, res.StartDate)
	}
}

func TestActivityType(t *testing.T) {
	const seg = `<trkseg><trkpt lat="47" lon="11"/><trkpt lat="47.1" lon="11"/></trkseg>`
	const rte = `<rtept lat="47" lon="11"/><rtept lat="47.1" lon="11"/>`
	cases := []struct{ name, doc, want string }{
		{"plain", `<gpx><trk><type>running</type>` + seg + `</trk></gpx>`, "running"},
		{"trimmed", `<gpx><trk><type>  hiking </type>` + seg + `</trk></gpx>`, "hiking"},
		{"with an attribute", `<gpx><trk><type lang="en">running</type>` + seg + `</trk></gpx>`, "running"},
		{"repeated, first wins", `<gpx><trk><type>running</type><type>hiking</type>` + seg + `</trk></gpx>`, "running"},
		{"CDATA", `<gpx><trk><type><![CDATA[cycling]]></type>` + seg + `</trk></gpx>`, "cycling"},
		{"absent", `<gpx><trk>` + seg + `</trk></gpx>`, ""},
		{"empty", `<gpx><trk><type/>` + seg + `</trk></gpx>`, ""},
		{"from a later track", `<gpx><trk>` + seg + `</trk><trk><type>walking</type>` + seg + `</trk></gpx>`, "walking"},
		{"not from a track without points", `<gpx><trk><type>running</type><trkseg/></trk><trk><type>cycling</type>` + seg + `</trk></gpx>`, "cycling"},
		{"from a promoted route", `<gpx><rte><type>cycling</type>` + rte + `</rte></gpx>`, "cycling"},
		{"not from an extension", `<gpx><trk><extensions><type>running</type></extensions>` + seg + `</trk></gpx>`, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			res, err := parseString(c.doc)
			if err != nil {
				t.Fatal(err)
			}
			if res.ActivityType != c.want {
				t.Errorf("ActivityType = %q, want %q", res.ActivityType, c.want)
			}
		})
	}
}

func TestMalformed(t *testing.T) {
	cases := map[string]string{
		"empty input":           "",
		"whitespace only":       " \n\t \r\n",
		"text without a root":   "this is not a gpx file",
		"only a declaration":    `<?xml version="1.0"?>`,
		"only a comment":        `<!-- nothing here -->`,
		"attribute without end": `<gpx a=">`,
	}
	for name, doc := range cases {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(doc)
			if errors.Is(err, ErrTruncated) {
				wantErr(t, res, err, ErrTruncated)
				return
			}
			wantErr(t, res, err, ErrMalformed)
		})
	}
	t.Run("empty and whitespace-only are malformed, not truncated", func(t *testing.T) {
		for _, doc := range []string{"", " \n\t "} {
			res, err := parseString(doc)
			wantErr(t, res, err, ErrMalformed)
		}
	})
}

func TestLimits(t *testing.T) {
	// nesting hides inside <extensions>, which the builder skips, so the depth
	// check has to sit in the token loop.
	nested := func(depth int) string {
		k := depth - 2 // <gpx> and <extensions> take two levels
		return `<gpx>` + onePoint + `<extensions>` + strings.Repeat("<a>", k) + strings.Repeat("</a>", k) + `</extensions></gpx>`
	}
	t.Run("nesting to exactly maxDepth parses", func(t *testing.T) {
		if _, err := parseString(nested(maxDepth)); err != nil {
			t.Fatalf("got %v", err)
		}
	})
	t.Run("nesting past maxDepth is malformed", func(t *testing.T) {
		res, err := parseString(nested(maxDepth + 1))
		wantErr(t, res, err, ErrMalformed)
	})
	t.Run("a deep unclosed run is malformed, not unbounded", func(t *testing.T) {
		res, err := Parse(&repeatReader{head: "<gpx>", item: "<a>", n: 100_000, tail: ""}, 25<<20, "")
		wantErr(t, res, err, ErrMalformed)
	})

	points := func(n int) io.Reader {
		return &repeatReader{head: `<gpx><trk><trkseg>`, item: `<trkpt lat="47.0" lon="11.0"/>`, n: n,
			tail: `</trkseg></trk></gpx>`}
	}
	t.Run("exactly maxPoints parses", func(t *testing.T) {
		res, err := Parse(points(maxPoints), 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != maxPoints {
			t.Errorf("PointCount = %d, want %d", res.PointCount, maxPoints)
		}
	})
	t.Run("points past maxPoints are too large", func(t *testing.T) {
		res, err := Parse(points(maxPoints+1), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("route points count towards maxPoints", func(t *testing.T) {
		res, err := Parse(&repeatReader{head: `<gpx><rte>`, item: `<rtept lat="47.0" lon="11.0"/>`, n: maxPoints + 1,
			tail: `</rte></gpx>`}, 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("positionless points are not stored and not counted", func(t *testing.T) {
		res, err := Parse(&repeatReader{head: `<gpx><trk><trkseg><trkpt lat="47" lon="11"/>`, item: `<trkpt lat="N/A" lon="11"/>`,
			n: maxPoints + 10, tail: `</trkseg></trk></gpx>`}, 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
	})

	segments := func(n int, item string) io.Reader {
		return &repeatReader{head: `<gpx><trk>`, item: item, n: n, tail: `</trk></gpx>`}
	}
	seg := `<trkseg><trkpt lat="47" lon="11"/></trkseg>`
	t.Run("exactly maxSegments parses", func(t *testing.T) {
		res, err := Parse(segments(maxSegments, seg), 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != maxSegments {
			t.Errorf("PointCount = %d, want %d", res.PointCount, maxSegments)
		}
	})
	t.Run("segments past maxSegments are too large", func(t *testing.T) {
		res, err := Parse(segments(maxSegments+1, seg), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("empty segments are not stored", func(t *testing.T) {
		res, err := Parse(&repeatReader{head: `<gpx><trk><trkseg><trkpt lat="47" lon="11"/></trkseg>`, item: `<trkseg/>`,
			n: 3 * maxSegments, tail: `</trk></gpx>`}, 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
	})

	waypoints := func(n int) io.Reader {
		return &repeatReader{head: `<gpx>`, item: `<wpt lat="47" lon="11"/>`, n: n, tail: onePoint + `</gpx>`}
	}
	t.Run("exactly maxWaypoints parses", func(t *testing.T) {
		res, err := Parse(waypoints(maxWaypoints), 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if len(res.Waypoints) != maxWaypoints {
			t.Errorf("%d waypoints, want %d", len(res.Waypoints), maxWaypoints)
		}
	})
	t.Run("waypoints past maxWaypoints are too large", func(t *testing.T) {
		res, err := Parse(waypoints(maxWaypoints+1), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("unusable waypoints are not stored and not counted", func(t *testing.T) {
		res, err := Parse(&repeatReader{head: `<gpx>`, item: `<wpt lat="N/A" lon="11"/>`, n: maxWaypoints + 10,
			tail: onePoint + `</gpx>`}, 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if len(res.Waypoints) != 0 {
			t.Errorf("%d waypoints, want 0", len(res.Waypoints))
		}
	})

	// Every root-level <trk> and <rte> counts against maxTracks, empty or not.
	const realTrack = `<trk><trkseg><trkpt lat="47" lon="11"/></trkseg></trk>`
	trackElements := func(n int, item string) io.Reader {
		return &repeatReader{head: `<gpx>`, item: item, n: n, tail: realTrack + `</gpx>`}
	}
	t.Run("exactly maxTracks parses", func(t *testing.T) {
		res, err := Parse(trackElements(maxTracks-1, `<trk/>`), 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 || res.Name != "" {
			t.Errorf("PointCount %d Name %q, want 1 and empty", res.PointCount, res.Name)
		}
	})
	t.Run("tracks past maxTracks are too large", func(t *testing.T) {
		res, err := Parse(trackElements(maxTracks, `<trk/>`), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
		if err != nil && !strings.Contains(err.Error(), "too many tracks") {
			t.Errorf("err = %q, want it to say \"too many tracks\"", err)
		}
	})
	t.Run("routes count towards maxTracks", func(t *testing.T) {
		res, err := Parse(trackElements(maxTracks, `<rte/>`), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("nested track elements are not counted", func(t *testing.T) {
		doc := &repeatReader{head: `<gpx><trk>`, item: `<trk/><rte/>`, n: maxTracks,
			tail: `<trkseg><trkpt lat="47" lon="11"/></trkseg></trk></gpx>`}
		res, err := Parse(doc, 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 || len(res.tracks) != 1 {
			t.Errorf("PointCount %d, %d tracks, want 1 and 1", res.PointCount, len(res.tracks))
		}
	})
	t.Run("tracks and routes share maxTracks", func(t *testing.T) {
		res, err := Parse(trackElements(maxTracks/2, `<trk/><rte/>`), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
		doc := &repeatReader{head: `<gpx>`, item: `<trk/><rte/>`, n: maxTracks/2 - 1, tail: `<rte/>` + realTrack + `</gpx>`}
		if res, err = Parse(doc, 64<<20, ""); err != nil {
			t.Fatalf("exactly maxTracks elements: got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
	})

	// 8 MiB of retained text is exactly 8192 chunks of 1 KiB. CDATA chunks are
	// separate tokens, so the budget has to be charged as they arrive.
	const chunkText = 1024
	chunk := "<![CDATA[" + strings.Repeat("x", chunkText) + "]]>"
	descText := func(chunks int, extra string) io.Reader {
		return &repeatReader{head: `<gpx><metadata><desc>`, item: chunk, n: chunks,
			tail: extra + `</desc></metadata>` + onePoint + `</gpx>`}
	}
	t.Run("retained text of exactly maxTextBytes parses", func(t *testing.T) {
		n := maxTextBytes / chunkText
		if n*chunkText != maxTextBytes {
			t.Fatalf("chunks do not add up to maxTextBytes")
		}
		res, err := Parse(descText(n, ""), 64<<20, "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if len(res.Description) != maxTextBytes {
			t.Errorf("Description length %d, want %d", len(res.Description), maxTextBytes)
		}
	})
	t.Run("retained text one byte past maxTextBytes is too large", func(t *testing.T) {
		res, err := Parse(descText(maxTextBytes/chunkText, "<![CDATA[x]]>"), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})
	t.Run("the text budget is shared between elements", func(t *testing.T) {
		half := maxTextBytes / chunkText / 2
		shared := func(extra string) io.Reader {
			return &repeatReader{head: `<gpx><metadata><name>`, item: chunk, n: half,
				tail: `</name><desc>` + strings.Repeat(chunk, half) + extra + `</desc></metadata>` + onePoint + `</gpx>`}
		}
		if _, err := Parse(shared(""), 64<<20, ""); err != nil {
			t.Errorf("two halves of the budget must parse: %v", err)
		}
		res, err := Parse(shared("<![CDATA[x]]>"), 64<<20, "")
		wantErr(t, res, err, ErrTooLarge)
	})

	t.Run("an ele of 10000 CDATA chunks is unusable without an error", func(t *testing.T) {
		huge := strings.Repeat("<![CDATA[1]]>", 10000)
		doc := `<gpx><trk><trkseg>` +
			`<trkpt lat="47.0" lon="11"><ele>100</ele></trkpt>` +
			`<trkpt lat="47.001" lon="11"><ele>` + huge + `</ele></trkpt>` +
			`<trkpt lat="47.002" lon="11"><ele>120</ele></trkpt>` +
			`</trkseg></trk></gpx>`
		d := xml.NewDecoder(strings.NewReader(doc))
		d.Strict = false
		b := newBuilder()
		longest := 0
		for {
			tok, err := d.Token()
			if err == io.EOF {
				break
			}
			if err != nil {
				t.Fatal(err)
			}
			switch tk := tok.(type) {
			case xml.StartElement:
				b.start(tk)
			case xml.EndElement:
				b.end(tk.Name.Local)
			case xml.CharData:
				b.text(tk)
			}
			if len(b.buf) > longest {
				longest = len(b.buf)
			}
			if b.err != nil {
				t.Fatalf("builder error %v", b.err)
			}
		}
		if longest > maxNumberText {
			t.Errorf("numeric text buffer reached %d bytes, want at most %d", longest, maxNumberText)
		}
		res, err := b.finish("")
		if err != nil {
			t.Fatal(err)
		}
		ele := res.tracks[0].segments[0].ele
		if len(ele) != 3 || ele[0] != 100 || !math.IsNaN(ele[1]) || ele[2] != 120 {
			t.Errorf("ele = %v, want [100 NaN 120]", ele)
		}
	})
	t.Run("the same through Parse", func(t *testing.T) {
		huge := strings.Repeat("<![CDATA[1]]>", 10000)
		doc := `<gpx><trk><trkseg><trkpt lat="47" lon="11"><ele>` + huge + `</ele><time>` + huge + `</time></trkpt></trkseg></trk></gpx>`
		res, err := parseString(doc)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 || res.HasElevation {
			t.Errorf("PointCount %d HasElevation %v", res.PointCount, res.HasElevation)
		}
	})
}

// TestNesting: only the element that directly encloses a child may
// receive it, as in the TypeScript reader, which looks at direct children only.
// Malformed nesting must neither move data to another owner nor end an owner
// early.
func TestNesting(t *testing.T) {
	const pointA, pointB = `<trkpt lat="47" lon="11"/>`, `<trkpt lat="47.001" lon="11"/>`

	t.Run("nested trk", func(t *testing.T) {
		res, err := parseString(`<gpx><trk><name>A</name><trk><name>B</name></trk>` +
			`<trkseg>` + pointA + pointB + `</trkseg></trk></gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.Name != "A" || res.PointCount != 2 {
			t.Errorf("Name %q PointCount %d, want A and 2", res.Name, res.PointCount)
		}
		if len(res.tracks) != 1 || len(res.tracks[0].segments) != 1 {
			t.Errorf("%d tracks, want exactly one with one segment", len(res.tracks))
		}
	})
	t.Run("nested trkseg", func(t *testing.T) {
		res, err := parseString(`<gpx><trk><trkseg>` + pointA + `<trkseg></trkseg>` + pointB + `</trkseg></trk></gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 2 {
			t.Errorf("PointCount = %d, want 2", res.PointCount)
		}
		if len(res.tracks) != 1 || len(res.tracks[0].segments) != 1 {
			t.Errorf("want one track with one segment holding both points")
		}
	})
	t.Run("nested wpt", func(t *testing.T) {
		res, err := parseString(`<gpx><wpt lat="47.5" lon="11.5"><name>outer</name>` +
			`<wpt lat="1" lon="1"><name>inner</name></wpt><desc>d</desc></wpt>` + onePoint + `</gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if len(res.Waypoints) != 1 {
			t.Fatalf("%d waypoints, want exactly the outer one: %+v", len(res.Waypoints), res.Waypoints)
		}
		if w := res.Waypoints[0]; w.Lat != 47.5 || w.Lon != 11.5 || w.Name != "outer" || w.Description != "d" {
			t.Errorf("waypoint %+v, want 47.5, 11.5, outer, d", w)
		}
	})
	t.Run("nested trkpt", func(t *testing.T) {
		res, err := parseString(`<gpx><trk><trkseg><trkpt lat="47" lon="11">` +
			`<trkpt lat="1" lon="1"><ele>999</ele></trkpt><ele>100</ele></trkpt></trkseg></trk></gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Fatalf("PointCount = %d, want 1", res.PointCount)
		}
		seg := res.tracks[0].segments[0]
		if seg.lat[0] != 47 || seg.lon[0] != 11 || seg.ele[0] != 100 {
			t.Errorf("point %v,%v ele %v, want 47,11 and 100", seg.lat[0], seg.lon[0], seg.ele[0])
		}
	})
	t.Run("trk inside rte does not block promotion", func(t *testing.T) {
		res, err := parseString(`<gpx><rte><name>R</name><rtept lat="47" lon="11"/><trk/>` +
			`<rtept lat="47.001" lon="11"/></rte></gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.Name != "R" || res.PointCount != 2 {
			t.Errorf("Name %q PointCount %d, want R and 2", res.Name, res.PointCount)
		}
	})
	t.Run("root-level trkseg is ignored", func(t *testing.T) {
		res, err := parseString(`<gpx><trkseg><trkpt lat="1" lon="1"/></trkseg>` + onePoint + `</gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if want := (LatLon{Lat: 47, Lon: 11}); res.PointCount != 1 || res.Start != want {
			t.Errorf("PointCount %d Start %+v, want 1 and %+v", res.PointCount, res.Start, want)
		}
	})

	// Content after the first top-level element is not parsed, as the node
	// (xml2js) path of the TypeScript reader does.
	t.Run("double root reads only the first", func(t *testing.T) {
		res, err := parseString(`<gpx>` + onePoint + `</gpx><gpx><trk><trkseg><trkpt lat="48" lon="12"/></trkseg></trk></gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
		if want := (LatLon{Lat: 47, Lon: 11}); res.Start != want {
			t.Errorf("Start %+v, want %+v", res.Start, want)
		}
		if want := (Bounds{MinLat: 47, MaxLat: 47, MinLon: 11, MaxLon: 11}); res.Bounds != want {
			t.Errorf("Bounds %+v, want %+v", res.Bounds, want)
		}
		if len(res.tracks) != 1 {
			t.Errorf("%d tracks, want 1", len(res.tracks))
		}
	})
	t.Run("incomplete tail after the root is ignored", func(t *testing.T) {
		for _, tail := range []string{`<!-- c`, `<tr`, `<![CDATA[x`, `<?pi x`} {
			res, err := parseString(`<gpx>` + onePoint + `</gpx>` + tail)
			if err != nil {
				t.Errorf("tail %q: got %v", tail, err)
				continue
			}
			if res.PointCount != 1 {
				t.Errorf("tail %q: PointCount = %d, want 1", tail, res.PointCount)
			}
		}
	})
	t.Run("stray end tag after the root is ignored", func(t *testing.T) {
		res, err := parseString(`<gpx>` + onePoint + `</gpx></foo>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
	})
	t.Run("a root other than <gpx> is malformed", func(t *testing.T) {
		docs := map[string]string{
			"leading empty element": `<foo/><gpx>` + onePoint + `</gpx>`,
			"kml": `<?xml version="1.0"?><kml xmlns="http://www.opengis.net/kml/2.2"><Document>` +
				`<Placemark><LineString><coordinates>11,47 11.001,47</coordinates></LineString>` +
				`</Placemark></Document></kml>`,
			"upper case": `<GPX>` + onePoint + `</GPX>`,
		}
		for name, doc := range docs {
			t.Run(name, func(t *testing.T) {
				res, err := parseString(doc)
				wantErr(t, res, err, ErrMalformed)
			})
		}
	})
	t.Run("a prefixed <gpx> root is read", func(t *testing.T) {
		res, err := parseString(`<g:gpx xmlns:g="http://www.topografix.com/GPX/1/1">` + onePoint + `</g:gpx>`)
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
	})
	t.Run("stray end tag inside the root stays malformed", func(t *testing.T) {
		docs := map[string]string{
			"between points": `<gpx><trk><trkseg><trkpt lat="47" lon="11"/></foo>` +
				`<trkpt lat="47.001" lon="11"/></trkseg></trk></gpx>`,
			"after the last child": `<gpx>` + onePoint + `</foo></gpx>`,
		}
		for name, doc := range docs {
			t.Run(name, func(t *testing.T) {
				res, err := parseString(doc)
				wantErr(t, res, err, ErrMalformed)
			})
		}
	})
	t.Run("bytes past the cap after a complete root are not read", func(t *testing.T) {
		head := `<gpx>` + onePoint + `</gpx>`
		src := hostileSource(head, " x", 4096, "")
		res, err := Parse(src, int64(len(head)), "")
		if err != nil {
			t.Fatalf("got %v", err)
		}
		if res.PointCount != 1 {
			t.Errorf("PointCount = %d, want 1", res.PointCount)
		}
		if src.n > int64(len(head))+1 {
			t.Errorf("read %d bytes, want at most %d", src.n, len(head)+1)
		}
	})
	t.Run("stdlib unwinds a stray end tag without reading input", func(t *testing.T) {
		d := xml.NewDecoder(strings.NewReader(`<a><b></c>`))
		d.Strict = false
		var got []string
		var offsets []int64
		var final error
		for {
			tok, err := d.Token()
			if err != nil {
				final = err
				offsets = append(offsets, d.InputOffset())
				break
			}
			switch el := tok.(type) {
			case xml.StartElement:
				got = append(got, "start "+el.Name.Local)
			case xml.EndElement:
				got = append(got, "end "+el.Name.Local)
				offsets = append(offsets, d.InputOffset())
			}
		}
		if want := []string{"start a", "start b", "end b", "end a"}; strings.Join(got, ",") != strings.Join(want, ",") {
			t.Errorf("tokens %v, want %v", got, want)
		}
		var se *xml.SyntaxError
		if !errors.As(final, &se) {
			t.Fatalf("final error %v, want a *xml.SyntaxError", final)
		}
		if len(offsets) != 3 || offsets[0] != 10 || offsets[1] != 10 || offsets[2] != 10 {
			t.Errorf("offsets %v, want 10 after each of the two end elements and the error", offsets)
		}
	})
}

func TestNoInputEcho(t *testing.T) {
	const marker = "ZZ-SECRET-MARKER"
	cases := map[string]string{
		"marker as an unterminated attribute": `<gpx ` + marker + `="`,
		"marker in an unclosed tag":           `<gpx><trk><trkseg><trkpt lat="` + marker,
		"marker as the only text":             marker,
		"marker in a bad entity":              `<gpx><name>&` + marker + `;</name><` + marker + ` ="></gpx>`,
		"marker in a comment before nothing":  `<!-- ` + marker + ` -->`,
		"marker in deep element names":        `<gpx>` + strings.Repeat("<"+marker+">", maxDepth+1),
		"marker in a waypoint-only file":      `<gpx><wpt lat="47" lon="11"><name>` + marker + `</name></wpt></gpx>`,
		"marker in a processing instruction":  `<?` + marker + ` ?>`,
		"marker in an over-long text run":     `<gpx><desc>` + marker + strings.Repeat("x", maxRun) + `</desc></gpx>`,
		"marker in the declared charset":      `<?xml version="1.0" encoding="` + marker + `"?><gpx>`,
		"marker in an end tag":                `<gpx></` + marker + `>`,
	}
	for name, doc := range cases {
		t.Run(name, func(t *testing.T) {
			res, err := parseString(doc)
			if err == nil {
				t.Fatalf("expected an error, got a Result %+v", res)
			}
			if res != nil {
				t.Error("Result is non-nil on error")
			}
			if strings.Contains(err.Error(), marker) {
				t.Errorf("error echoes input: %q", err.Error())
			}
			if n := sentinelCount(err); n != 1 {
				t.Errorf("error %q matches %d sentinels, want exactly 1", err, n)
			}
		})
	}
}

func TestParseNumber(t *testing.T) {
	rejected := []string{
		"NaN", "nan", "Inf", "+Inf", "-inf", "infinity", "0x1p4", "0X1.8p1", "1_000", "1e400", "-1e400",
		"1,5", "\u0661\u0662\u0663", "1.5f", "", "   ", "&nbsp;", "--1", "1e", "e5", ".", "+", "1.2.3",
		"1 2", strings.Repeat("1", 300), "0." + strings.Repeat("0", 300) + "1",
	}
	for _, in := range rejected {
		if v, ok := parseNumber(in); ok {
			t.Errorf("parseNumber(%.30q) = (%v, true), want rejected", in, v)
		}
	}
	accepted := []struct {
		in   string
		want float64
	}{
		{"4.7E1", 47}, {" 1.5 ", 1.5}, {"\u00a01.5\u00a0", 1.5}, {"\t-2.25\n", -2.25}, {"+3", 3}, {".5", 0.5}, {"5.", 5},
		{"1e-400", 0}, {"0", 0}, {"1E+2", 100}, {strings.Repeat("1", 200), 1.1111111111111111e199},
	}
	for _, tc := range accepted {
		v, ok := parseNumber(tc.in)
		if !ok || v != tc.want {
			t.Errorf("parseNumber(%.30q) = (%v, %v), want (%v, true)", tc.in, v, ok, tc.want)
		}
	}
	if v, ok := parseNumber("-0"); !ok || v != 0 || !math.Signbit(v) {
		t.Errorf("parseNumber(\"-0\") = (%v, %v), want negative zero accepted", v, ok)
	}

	// Differential test against the reference rule: the decimal grammar, then
	// ParseFloat, then a finite result. The grammar is hand-rolled here so the
	// check does not share the production regexp.
	refGrammar := func(s string) bool {
		i, n := 0, len(s)
		digits := func() int {
			start := i
			for i < n && s[i] >= '0' && s[i] <= '9' {
				i++
			}
			return i - start
		}
		if i < n && (s[i] == '+' || s[i] == '-') {
			i++
		}
		switch {
		case i < n && s[i] == '.':
			i++
			if digits() == 0 {
				return false
			}
		default:
			if digits() == 0 {
				return false
			}
			if i < n && s[i] == '.' {
				i++
				digits()
			}
		}
		if i < n && (s[i] == 'e' || s[i] == 'E') {
			i++
			if i < n && (s[i] == '+' || s[i] == '-') {
				i++
			}
			if digits() == 0 {
				return false
			}
		}
		return i == n
	}
	reference := func(raw string) (float64, bool) {
		s := strings.TrimSpace(raw)
		if len(s) > maxNumberText || !refGrammar(s) {
			return 0, false
		}
		f, err := strconv.ParseFloat(s, 64)
		if err != nil || math.IsInf(f, 0) || math.IsNaN(f) {
			return 0, false
		}
		return f, true
	}
	alphabet := []string{"0", "1", "2", "5", "9", "+", "-", ".", "e", "E", "x", "_", ",", " ", "\u00a0", "N", "a", "\u0663"}
	rng := rand.New(rand.NewPCG(3, 4))
	for i := 0; i < 10000; i++ {
		var sb strings.Builder
		for j, n := 0, 1+rng.IntN(8); j < n; j++ {
			sb.WriteString(alphabet[rng.IntN(len(alphabet))])
		}
		in := sb.String()
		gv, gok := parseNumber(in)
		wv, wok := reference(in)
		if gok != wok || (gok && math.Float64bits(gv) != math.Float64bits(wv)) {
			t.Fatalf("parseNumber(%q) = (%v, %v), reference (%v, %v)", in, gv, gok, wv, wok)
		}
	}
}

func TestParseBounded(t *testing.T) {
	for _, in := range []string{"1000000", "-1000000", " 1e6 ", "0", "-0.5"} {
		if _, ok := parseBounded(in, 1e6); !ok {
			t.Errorf("parseBounded(%q, 1e6) rejected, want kept", in)
		}
	}
	for _, in := range []string{"1000000.1", "-1000000.1", "1e7", "1e308", "-1e308", "N/A", "NaN", ""} {
		if v, ok := parseBounded(in, 1e6); ok {
			t.Errorf("parseBounded(%q, 1e6) = (%v, true), want rejected", in, v)
		}
	}
}

func TestDropsBadPositions(t *testing.T) {
	good := func(i int) string {
		return fmt.Sprintf(`<trkpt lat="%.3f" lon="%.3f"/>`, 47+float64(i)*0.001, 11+float64(i)*0.001)
	}
	bad := []string{
		`<trkpt lat="" lon="11"/>`,
		`<trkpt lat="N/A" lon="11"/>`,
		`<trkpt lat="1e999" lon="11"/>`,
		`<trkpt lat="47" lon="NaN"/>`,
		`<trkpt lat="47"/>`,
		`<trkpt lon="11"/>`,
		`<trkpt/>`,
		`<trkpt lat="  " lon="  "/>`,
		`<trkpt lat="47" lon="1e999"/>`,
		`<trkpt lat="Infinity" lon="11"/>`,
		`<trkpt lat="1e308" lon="11"/>`,
		`<trkpt lat="47" lon="-1000000.5"/>`,
	}
	var sb strings.Builder
	sb.WriteString(`<gpx><trk><trkseg>`)
	valid := 0
	for i, b := range bad {
		sb.WriteString(good(i))
		valid++
		sb.WriteString(b)
	}
	sb.WriteString(good(len(bad)))
	valid++
	sb.WriteString(`</trkseg></trk>`)
	// A route-only twin and a waypoint, to cover the other two position paths.
	sb.WriteString(`<wpt lat="N/A" lon="11"><name>bad</name></wpt><wpt lat="1e7" lon="11"><name>far</name></wpt><wpt lat="47.5" lon="11.5"><name>good</name></wpt></gpx>`)

	res, err := parseString(sb.String())
	if err != nil {
		t.Fatalf("got %v", err)
	}
	if res.PointCount != valid {
		t.Errorf("PointCount = %d, want %d", res.PointCount, valid)
	}
	if res.Bounds.MinLat < 47 || res.Bounds.MinLon < 11 || res.Bounds.MaxLat > 47.02 {
		t.Errorf("Bounds %+v include a point that is not one of the valid ones (a 0,0 point?)", res.Bounds)
	}
	if res.Start == (LatLon{}) || res.Start.Lat < 47 {
		t.Errorf("Start = %+v", res.Start)
	}
	if len(res.Waypoints) != 1 || res.Waypoints[0].Name != "good" {
		t.Errorf("Waypoints = %+v, want just the good one", res.Waypoints)
	}
	for _, tr := range res.tracks {
		for _, s := range tr.segments {
			for i := range s.lat {
				if s.lat[i] == 0 && s.lon[i] == 0 {
					t.Fatalf("a point sits at 0,0")
				}
			}
		}
	}
}

// TestElevationBound pins the elevation bound through Parse: exactly 1e6 in
// either direction is kept, anything beyond is no elevation.
func TestElevationBound(t *testing.T) {
	res, err := parseString(`<gpx><trk><trkseg>` +
		`<trkpt lat="47" lon="11"><ele>1000000</ele></trkpt>` +
		`<trkpt lat="47.001" lon="11"><ele>-1000000</ele></trkpt>` +
		`<trkpt lat="47.002" lon="11"><ele>1000000.1</ele></trkpt>` +
		`</trkseg></trk></gpx>`)
	if err != nil {
		t.Fatalf("got %v", err)
	}
	ele := res.tracks[0].segments[0].ele
	if len(ele) != 3 || ele[0] != 1000000 || ele[1] != -1000000 || !math.IsNaN(ele[2]) {
		t.Errorf("stored elevations = %v, want [1e6 -1e6 NaN]", ele)
	}
}

// TestMeasurementBackstop feeds the builder out-of-bound stored values that no
// input can produce through Parse once the bounds hold. A non-finite total must
// still come out as ErrMalformed and no Result.
func TestMeasurementBackstop(t *testing.T) {
	b := newBuilder()
	b.tracks = []measuredTrack{{segments: []measuredSegment{{
		lat:    []float64{1e308, 1e308},
		lon:    []float64{11, 11},
		ele:    []float64{math.NaN(), math.NaN()},
		timeMs: []int64{noTime, noTime},
	}}}}
	res, err := b.finish("")
	wantErr(t, res, err, ErrMalformed)
	if err != nil && !strings.Contains(err.Error(), "measurement out of range") {
		t.Errorf("err = %q, want the static reason \"measurement out of range\"", err)
	}
}
