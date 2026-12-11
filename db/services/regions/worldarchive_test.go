package regions

import (
	"bytes"
	"log"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

const worldTestURL = "https://build.protomaps.com/20261003.pmtiles"

// newWorldBuildApp returns an app that only knows its data directory, enough
// for the build functions, with the world switch on.
func newWorldBuildApp(t *testing.T) core.App {
	t.Helper()
	t.Setenv("REGION_ARCHIVE_WORLD", "true")
	return core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
}

// holdExtractor makes the stand-in of failFlag wait after writing its output
// until the returned func is called. The hold is lifted at the end of the test
// in any case.
func holdExtractor(t *testing.T, failFlag string) (release func()) {
	t.Helper()
	hold := filepath.Join(filepath.Dir(failFlag), "hold")
	if err := os.WriteFile(hold, nil, 0o644); err != nil {
		t.Fatal(err)
	}
	release = func() { os.Remove(hold) }
	t.Cleanup(release)
	return release
}

// waitForExtractorRuns returns once the stand-in of failFlag has started n runs.
func waitForExtractorRuns(t *testing.T, failFlag string, n int) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for len(extractorArgs(t, failFlag)) < n {
		if time.Now().After(deadline) {
			t.Fatalf("the extractor did not start run %d within 10s", n)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func worldInFlight() bool {
	inFlightMu.Lock()
	defer inFlightMu.Unlock()
	_, running := inFlight[worldArchiveDir]
	return running
}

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
		{"off", "off", false, false},
		{"No", "No", false, false},
		{"unreadable", "maybe", false, true},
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
	t.Setenv("REGION_ARCHIVE_WORLD", "maybe")

	worldArchiveEnabled()
	worldArchiveEnabled()

	lines := strings.Split(strings.TrimSpace(output.String()), "\n")
	if len(lines) != 1 || !strings.Contains(lines[0], "REGION_ARCHIVE_WORLD") || !strings.Contains(lines[0], `"maybe"`) {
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

func TestWorldArchiveFailedExtractLeavesNoFile(t *testing.T) {
	app := newWorldBuildApp(t)
	calls, failFlag := fakeExtractor(t)
	if err := os.WriteFile(failFlag, nil, 0o644); err != nil {
		t.Fatal(err)
	}
	final := WorldArchivePath(app)

	buildWorldArchive(app, worldTestURL)

	if got := calls(); len(got) != 1 {
		t.Errorf("extracts = %v, want one", got)
	}
	if archiveFileExists(final) || archiveFileExists(final+".building") {
		t.Error("a failed extract left a world file or a temporary file")
	}
	if worldInFlight() {
		t.Error("the build is still marked as running")
	}
}

func TestWorldArchiveTimedOutExtractLeavesNoFile(t *testing.T) {
	app := newWorldBuildApp(t)
	t.Setenv("REGION_ARCHIVE_EXTRACT_TIMEOUT", "300ms")
	_, failFlag := fakeExtractor(t)
	release := holdExtractor(t, failFlag)
	final := WorldArchivePath(app)

	started := time.Now()
	buildWorldArchive(app, worldTestURL)

	if elapsed := time.Since(started); elapsed > 5*time.Second {
		t.Errorf("the build took %s, the extract was not ended at its timeout", elapsed)
	}
	if archiveFileExists(final) || archiveFileExists(final+".building") {
		t.Error("a timed out extract left a world file or a temporary file")
	}

	release()
	t.Setenv("REGION_ARCHIVE_EXTRACT_TIMEOUT", "")
	buildWorldArchive(app, worldTestURL)

	if !archiveFileExists(final) {
		t.Error("the build after the timeout did not produce the archive")
	}
	if archiveFileExists(final + ".building") {
		t.Error("temporary build file left behind")
	}
}

func TestWorldArchiveStartupCleanupRemovesAKilledBuild(t *testing.T) {
	app := newRegionsTestApp(t)
	calls, _ := fakeExtractor(t)
	final := WorldArchivePath(app)
	writeArchiveFile(t, final+".building")

	if err := ReconcileArchives(app); err != nil {
		t.Fatal(err)
	}
	if archiveFileExists(final + ".building") {
		t.Error("the interrupted build file was not removed")
	}
	if archiveFileExists(final) {
		t.Error("the cleanup created a world archive")
	}

	t.Setenv("REGION_ARCHIVE_WORLD", "true")
	protomapsBuildServer(t, func(string) bool { return true })
	buildMissingWorldArchive(app)
	if !archiveFileExists(final) || len(calls()) != 1 {
		t.Errorf("the next build produced no archive (extracts %v)", calls())
	}

	writeArchiveFile(t, final+".building")
	before, err := os.ReadFile(final)
	if err != nil {
		t.Fatal(err)
	}
	if err := ReconcileArchives(app); err != nil {
		t.Fatal(err)
	}
	after, err := os.ReadFile(final)
	if err != nil || !bytes.Equal(before, after) {
		t.Errorf("the finished archive changed: %q, %v", after, err)
	}
	if archiveFileExists(final + ".building") {
		t.Error("the interrupted build file was not removed next to a finished archive")
	}
}

func TestConcurrentWorldArchiveBuildsRunOneExtract(t *testing.T) {
	app := newWorldBuildApp(t)
	_, failFlag := fakeExtractor(t)
	release := holdExtractor(t, failFlag)
	final := WorldArchivePath(app)

	finished := make(chan bool, 2)
	build := func() {
		buildWorldArchive(app, worldTestURL)
		finished <- archiveFileExists(final)
	}
	go build()
	waitForExtractorRuns(t, failFlag, 1)
	go build()
	time.Sleep(100 * time.Millisecond)
	release()

	for range 2 {
		select {
		case present := <-finished:
			if !present {
				t.Error("a build returned before the archive was in place")
			}
		case <-time.After(10 * time.Second):
			t.Fatal("a build did not return")
		}
	}
	if got := extractorArgs(t, failFlag); len(got) != 1 {
		t.Errorf("extracts = %q, want one", got)
	}
}

func TestWorldArchiveBuildPanicReturnsToTheCaller(t *testing.T) {
	t.Setenv("REGION_ARCHIVE_WORLD", "true")

	buildWorldArchive(nil, worldTestURL)
	buildMissingWorldArchive(nil)

	if worldInFlight() {
		t.Error("the build is still marked as running after a panic")
	}
}

// A pass that starts while the startup build is extracting builds the regions
// only after it, and leaves the world archive to that build.
func TestWorldArchivePassWaitsForTheRunningBuild(t *testing.T) {
	for _, test := range []struct {
		name       string
		worldFails bool
	}{
		{"startup build succeeds", false},
		{"startup build fails", true},
	} {
		t.Run(test.name, func(t *testing.T) {
			app := newRegionsTestApp(t)
			t.Setenv("REGION_ARCHIVE_WORLD", "true")
			calls, failFlag := fakeExtractor(t)
			enabledRegion(t, app, "monaco")
			probes := protomapsBuildServer(t, func(string) bool { return true })
			release := holdExtractor(t, failFlag)
			final := WorldArchivePath(app)
			if test.worldFails {
				if err := os.WriteFile(failFlag+"-world", nil, 0o644); err != nil {
					t.Fatal(err)
				}
			}

			go buildMissingWorldArchive(app)
			waitForExtractorRuns(t, failFlag, 1)

			passDone := make(chan struct{})
			go func() {
				defer close(passDone)
				BuildAllLocked(app)
			}()
			deadline := time.Now().Add(10 * time.Second)
			for len(probes()) < 2 {
				if time.Now().After(deadline) {
					t.Fatal("the pass did not look up the daily build")
				}
				time.Sleep(10 * time.Millisecond)
			}
			time.Sleep(100 * time.Millisecond)
			if got := extractorArgs(t, failFlag); len(got) != 1 {
				t.Fatalf("extracts = %q while the world archive is building, want only that one", got)
			}

			release()
			select {
			case <-passDone:
			case <-time.After(30 * time.Second):
				t.Fatal("the pass did not finish")
			}

			lines := extractorArgs(t, failFlag)
			if len(lines) != 3 ||
				!strings.Contains(lines[0], "world.pmtiles.building") ||
				!strings.Contains(lines[1], "vector.pmtiles.building") ||
				!strings.Contains(lines[2], "dem.pmtiles.building") {
				t.Errorf("extracts = %q, want world, vector and DEM in this order", lines)
			}
			if got := len(calls()); got != 3 {
				t.Errorf("%d extracts, want 3", got)
			}
			if present := archiveFileExists(final); present == test.worldFails {
				t.Errorf("world archive present = %v, want %v", present, !test.worldFails)
			}
			archive, err := app.FindFirstRecordByFilter("region_archives", "path = 'monaco'")
			if err != nil || archive.GetString("status") != "ready" {
				t.Errorf("monaco = %v, %v, want a ready region", archive, err)
			}
		})
	}
}

func TestExtractorIsNeededForTheWorldArchiveOrAnEnabledRegion(t *testing.T) {
	app := newRegionsTestApp(t)
	final := WorldArchivePath(app)

	if extractorNeeded(app) {
		t.Error("needed with the switch off and no enabled region")
	}

	t.Setenv("REGION_ARCHIVE_WORLD", "true")
	if !extractorNeeded(app) {
		t.Error("not needed with the switch on and the archive missing")
	}

	writeArchiveFile(t, final)
	if extractorNeeded(app) {
		t.Error("needed with the archive in place and no enabled region")
	}

	enabledRegion(t, app, "monaco")
	if !extractorNeeded(app) {
		t.Error("not needed with an enabled region")
	}
	t.Setenv("REGION_ARCHIVE_WORLD", "false")
	if !extractorNeeded(app) {
		t.Error("not needed with an enabled region and the switch off")
	}
}
