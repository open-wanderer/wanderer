package importer_test

import (
	"context"
	"encoding/base64"
	"errors"
	"testing"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/gpx"
	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"
)

func encodedTrack(doc string) pluginsystem.Track {
	return pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(doc))}
}

// TestImportUnusableTrackSavesNothing pins every D-06 track-content case as an
// ErrUnusableTrack that saves no trail and no external reference, so the next
// sync can try the item again.
func TestImportUnusableTrackSavesNothing(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	good := providerDifficultyGPX()
	goodDoc, err := base64.StdEncoding.DecodeString(good.ContentBase64)
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name     string
		track    pluginsystem.Track
		sentinel error
	}{
		{"unsupported format", pluginsystem.Track{Format: "tcx", ContentBase64: good.ContentBase64}, nil},
		{"empty contentBase64", pluginsystem.Track{Format: "gpx"}, nil},
		{"invalid base64", pluginsystem.Track{Format: "gpx", ContentBase64: "!!!not-base64"}, nil},
		{"malformed document", encodedTrack(" \n\t "), gpx.ErrMalformed},
		{"truncated document", encodedTrack(string(goodDoc[:len(goodDoc)/2])), gpx.ErrTruncated},
		// D-07: a trackless file is skipped, never saved at 0,0.
		{"no track", encodedTrack(`<gpx version="1.1"></gpx>`), gpx.ErrNoTrack},
		{"track without a usable point", encodedTrack(`<gpx version="1.1"><trk><trkseg></trkseg></trk></gpx>`), gpx.ErrNoTrack},
	}
	for i, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			trails := providerDifficultyRecordCount(t, app, "trails")
			refs := providerDifficultyRecordCount(t, app, "trail_external_reference")
			item := pluginsystem.TrailImport{
				Name:   "Unusable",
				Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "unusable-" + string(rune('a'+i))},
				Track:  tc.track,
			}
			result, err := importer.ImportTrail(context.Background(), app, item, opts)
			if result != nil {
				t.Fatalf("result = %#v, want nil", result)
			}
			if !errors.Is(err, importer.ErrUnusableTrack) {
				t.Fatalf("error is not ErrUnusableTrack: %v", err)
			}
			if tc.sentinel != nil && !errors.Is(err, tc.sentinel) {
				t.Fatalf("error lost %v: %v", tc.sentinel, err)
			}
			if got := providerDifficultyRecordCount(t, app, "trails"); got != trails {
				t.Fatalf("trails %d -> %d, want unchanged", trails, got)
			}
			if got := providerDifficultyRecordCount(t, app, "trail_external_reference"); got != refs {
				t.Fatalf("trail_external_reference %d -> %d, want unchanged", refs, got)
			}
		})
	}
}

// TestImportAppFaultsAreNotUnusableTrack pins the other half of D-06: a fault
// of the app, not of the track, must keep aborting the sync.
func TestImportAppFaultsAreNotUnusableTrack(t *testing.T) {
	validItem := func(id string) pluginsystem.TrailImport {
		return pluginsystem.TrailImport{
			Name:   "Valid",
			Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: id},
			Track:  providerDifficultyGPX(),
		}
	}

	t.Run("origin", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		t.Setenv("ORIGIN", "")
		opts.CreateSummitLogForCompleted = true
		item := validItem("origin")
		item.Kind = "completed"
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if result != nil || err == nil || errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("result=%v err=%v, want a plain app error", result, err)
		}
	})

	t.Run("trail create hook", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		app.OnRecordCreate("trails").BindFunc(func(*core.RecordEvent) error {
			return errors.New("trail save failed")
		})
		result, err := importer.ImportTrail(context.Background(), app, validItem("hook"), opts)
		if result != nil || err == nil || errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("result=%v err=%v, want a plain app error", result, err)
		}
		if got := providerDifficultyRecordCount(t, app, "trails"); got != 0 {
			t.Fatalf("trails = %d, want 0", got)
		}
		if got := providerDifficultyRecordCount(t, app, "trail_external_reference"); got != 0 {
			t.Fatalf("trail_external_reference = %d, want 0", got)
		}
	})

	t.Run("cancelled", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		ctx := &cancelAfterChecks{Context: context.Background(), remaining: 0}
		result, err := importer.ImportTrail(ctx, app, validItem("cancelled"), opts)
		if err == nil {
			t.Fatalf("a cancelled import succeeded: %#v", result)
		}
		if errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("a cancelled context carries ErrUnusableTrack: %v", err)
		}
	})
}
