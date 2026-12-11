package regions

import (
	"bytes"
	"log"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
)

func TestWorldArchiveSwitch(t *testing.T) {
	for _, test := range []struct {
		name  string
		value string
		unset bool
		want  bool
	}{
		{"unset", "", true, true},
		{"empty", "", false, true},
		{"spaces", "  ", false, true},
		{"true", "true", false, true},
		{"1", "1", false, true},
		{"false", "false", false, false},
		{"0", "0", false, false},
		{"F", "F", false, false},
		{"padded false", " false ", false, false},
		{"off is not a boolean", "off", false, true},
		{"no is not a boolean", "no", false, true},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Setenv("REGION_ARCHIVE_WORLD", test.value)
			if test.unset {
				os.Unsetenv("REGION_ARCHIVE_WORLD")
			}
			if got := worldArchiveEnabled(); got != test.want {
				t.Errorf("worldArchiveEnabled() = %v, want %v", got, test.want)
			}
		})
	}
}

func TestWorldArchiveSwitchLogsAnUnreadableValueOnce(t *testing.T) {
	var output bytes.Buffer
	previous := log.Writer()
	log.SetOutput(&output)
	invalidWorldSwitchWarning = sync.Once{}
	t.Cleanup(func() {
		log.SetOutput(previous)
		invalidWorldSwitchWarning = sync.Once{}
	})
	t.Setenv("REGION_ARCHIVE_WORLD", "off")

	worldArchiveEnabled()
	worldArchiveEnabled()

	lines := strings.Split(strings.TrimSpace(output.String()), "\n")
	if len(lines) != 1 || !strings.Contains(lines[0], "REGION_ARCHIVE_WORLD") || !strings.Contains(lines[0], `"off"`) {
		t.Errorf("log = %q, want one line naming REGION_ARCHIVE_WORLD and the quoted value", output.String())
	}
}

func TestWorldArchivePassBuildsAMissingArchiveOnce(t *testing.T) {
	app := newRegionsTestApp(t)
	calls, failFlag := fakeExtractor(t)
	var published atomic.Bool
	probes := protomapsBuildServer(t, func(string) bool { return published.Load() })
	final := WorldArchivePath(app)

	// Switched off: no lookup, no extract, from the pass and from the startup step.
	BuildAllLocked(app)
	buildMissingWorldArchive(app)
	if got := len(probes()); got != 0 {
		t.Errorf("%d probes with the switch off, want none", got)
	}
	if got := calls(); len(got) != 0 {
		t.Errorf("extracts = %v with the switch off, want none", got)
	}

	// No region is enabled and no daily build is published: one lookup, no file.
	t.Setenv("REGION_ARCHIVE_WORLD", "true")
	BuildAllLocked(app)
	if got := len(probes()); got != protomapsLookbackDays {
		t.Errorf("%d probes, want %d", got, protomapsLookbackDays)
	}
	if got := calls(); len(got) != 0 {
		t.Errorf("extracts = %v without a daily build, want none", got)
	}
	if archiveFileExists(final) {
		t.Fatal("a world archive exists without a daily build")
	}

	// A daily build is published: the pass extracts the archive.
	published.Store(true)
	BuildAllLocked(app)
	if got := calls(); len(got) != 1 || !strings.HasPrefix(got[0], protomapsBuildBaseURL+"/") {
		t.Fatalf("extracts = %v, want one from the daily build", got)
	}
	args := strings.Fields(extractorArgs(t, failFlag)[0])
	if len(args) != 4 || args[0] != "extract" || args[2] != final+".building" || args[3] != "--maxzoom=6" {
		t.Errorf("extract arguments = %v, want extract <url> %s --maxzoom=6", args, final+".building")
	}
	info, err := os.Stat(final)
	if err != nil {
		t.Fatalf("world archive: %v", err)
	}
	if archiveFileExists(final + ".building") {
		t.Error("temporary build file left behind")
	}

	// The archive exists: later passes and the startup step stay off the network.
	seen := len(probes())
	BuildAllLocked(app)
	buildMissingWorldArchive(app)
	if got := len(probes()); got != seen {
		t.Errorf("%d further probes with the archive in place, want none", got-seen)
	}
	if got := calls(); len(got) != 1 {
		t.Errorf("extracts = %v, want still one", got)
	}
	again, err := os.Stat(final)
	if err != nil || !again.ModTime().Equal(info.ModTime()) {
		t.Errorf("archive changed: %v, %v", again, err)
	}
}

func TestWorldArchiveFailureDoesNotStopTheRegionsOfThePass(t *testing.T) {
	app := newRegionsTestApp(t)
	t.Setenv("REGION_ARCHIVE_WORLD", "true")
	calls, failFlag := fakeExtractor(t)
	enabledRegion(t, app, "monaco")
	protomapsBuildServer(t, func(string) bool { return true })
	final := WorldArchivePath(app)
	worldRuns := func() int {
		count := 0
		for _, line := range extractorArgs(t, failFlag) {
			if strings.Contains(line, "world.pmtiles.building") {
				count++
			}
		}
		return count
	}

	if err := os.WriteFile(failFlag+"-world", nil, 0o644); err != nil {
		t.Fatal(err)
	}
	BuildAllLocked(app)

	lines := extractorArgs(t, failFlag)
	if len(lines) != 3 ||
		!strings.Contains(lines[0], "world.pmtiles.building") ||
		!strings.Contains(lines[1], "vector.pmtiles.building") ||
		!strings.Contains(lines[2], "dem.pmtiles.building") {
		t.Fatalf("extracts = %q, want world, vector and DEM in this order", lines)
	}
	archive, err := app.FindFirstRecordByFilter("region_archives", "path = 'monaco'")
	if err != nil || archive.GetString("status") != "ready" {
		t.Errorf("monaco = %v, %v, want a ready region", archive, err)
	}
	if archiveFileExists(final) || archiveFileExists(final+".building") {
		t.Error("a failed build left a world file or a temporary file")
	}
	if got := worldRuns(); got != 1 {
		t.Errorf("%d world extracts in the failed pass, want 1", got)
	}

	if err := os.Remove(failFlag + "-world"); err != nil {
		t.Fatal(err)
	}
	BuildAllLocked(app)

	if !archiveFileExists(final) {
		t.Error("the next pass did not build the world archive")
	}
	if got := worldRuns(); got != 2 {
		t.Errorf("%d world extracts after the next pass, want 2", got)
	}
	if got := len(calls()); got != 4 {
		t.Errorf("%d extracts in all, want 4: the region is not built again", got)
	}
}
