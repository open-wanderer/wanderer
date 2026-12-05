package main

import (
	"fmt"
	"slices"
	"testing"

	"pocketbase/internal/routepreview"
	"pocketbase/services/trailmerge"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

func TestRepeatedTrailMergesLinkRealPhotosToEntriesAndKeepTargetGallery(t *testing.T) {
	for _, deleteSource := range []bool{false, true} {
		t.Run(fmt.Sprintf("delete=%t", deleteSource), func(t *testing.T) {
			f := newRecordHooksFixture(t)
			owner := f.localActor("owner")
			target := f.save("trails", map[string]any{"name": "Target", "author": owner.Id})
			shared := f.save("trails", map[string]any{"name": "Shared preview", "author": owner.Id})
			raw := mergeOriginalBytes(t)
			cover := saveMergePhoto(t, f, owner, "cover.webp", raw)
			f.save("trail_assets", map[string]any{"trail": target.Id, "asset": cover.Id, "is_thumbnail": true})
			f.bindHooks()
			search := mergeTestSearch(t)

			for i := range 4 {
				text := fmt.Sprintf("Source%d", i)
				source := f.save("trails", map[string]any{
					"name": text, "description": text, "author": owner.Id, "date": "2026-01-01 00:00:00.000Z",
					"gpx": mergeFile(t, []byte(placeholderGPX), "route.gpx"),
				})
				preview := requireProvenMergePreview(t, f, source)
				sourcePreview := placeholderLinks(t, f.app, source)[0]
				rendered := readMergeStoredBytes(t, f.app, preview, "file")
				var sharedPreview *core.Record
				if i == 0 {
					sharedPreview = f.save("trail_assets", map[string]any{"trail": shared.Id, "asset": preview.Id})
				}
				var real, realLink *core.Record
				if i < 3 {
					real = saveMergePhoto(t, f, owner, "route.webp", raw)
					realLink = seedMergeTrailLink(t, f, source, real, "2026-01-01 00:00:00.000Z")
				}
				if err := trailmerge.Merge(f.app, search, t.Context(), owner, source.Id, target.Id,
					trailmerge.MergeSettings{Photos: true, Delete: deleteSource}, func(*core.Record) {}); err != nil {
					t.Fatal(err)
				}
				assertMergeCover(t, f, target, cover)
				entry := findMergeEntry(t, f.app, target.Id, text)
				assertMergeStoredBytes(t, f.app, entry, "gpx", []byte(placeholderGPX))
				if real != nil {
					if links := placeholderLinks(t, f.app, entry); len(links) != 1 || links[0].GetString("asset") != real.Id {
						t.Fatal("new entry must link only the original, not the proven preview")
					}
					assertMergeStoredBytes(t, f.app, real, "file", raw)
				} else if regenerated := requireProvenMergePreview(t, f, entry); regenerated.Id == preview.Id {
					t.Fatal("primary entry reused the source's proven preview instead of rendering its own")
				}
				if f.exists(source) != !deleteSource || f.exists(sourcePreview) != !deleteSource ||
					realLink != nil && f.exists(realLink) != !deleteSource {
					t.Fatalf("source and source links must follow delete=%t", deleteSource)
				}
				if sharedPreview != nil && !f.exists(sharedPreview) {
					t.Fatal("merge removed the other trail's preview link")
				}
				keepPreview := !deleteSource || sharedPreview != nil
				if f.exists(preview) != keepPreview {
					t.Fatalf("proven source preview should remain=%t", keepPreview)
				}
				if keepPreview {
					assertMergeStoredBytes(t, f.app, preview, "file", rendered)
				} else {
					waitForMergeFileRemoval(t, f.app, preview, "file")
				}
			}
		})
	}
}

func TestTrailMergeLinksOnlySourceRealPhotosToEntryAndKeepsCover(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner := f.localActor("owner")
	f.bindHooks()
	source := saveMergeSource(t, f, owner)
	requireProvenMergePreview(t, f, source)
	target := f.save("trails", map[string]any{"name": "Target", "author": owner.Id})
	raw := mergeOriginalBytes(t)
	cover := saveMergePhoto(t, f, owner, "cover.webp", raw)
	f.save("trail_assets", map[string]any{"trail": target.Id, "asset": cover.Id, "is_thumbnail": true})
	ordinary := saveMergePhoto(t, f, owner, "ordinary.webp", raw)
	filenameOnly := saveMergePhoto(t, f, owner, "wanderer-route-preview.webp", raw)
	if !util.IsGeneratedRoutePreviewAsset(filenameOnly) || routepreview.FileProof(filenameOnly) != "" {
		t.Fatal("reserved filename must look like a preview without authenticating it")
	}
	// Insertion order differs from the gallery order read by the merge.
	seedMergeTrailLink(t, f, source, ordinary, "2026-01-03 00:00:00.000Z")
	seedMergeTrailLink(t, f, source, filenameOnly, "2026-01-02 00:00:00.000Z")

	want := []string{filenameOnly.Id, ordinary.Id}
	var attached []string
	f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
		if id := e.Record.GetString("asset"); slices.Contains(want, id) {
			attached = append(attached, id)
		}
		return e.Next()
	})
	if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), owner, source.Id, target.Id,
		trailmerge.MergeSettings{Photos: true, Delete: true}, func(*core.Record) {}); err != nil {
		t.Fatal(err)
	}
	// Writes within one batch can share a millisecond; observe transfer
	// order from the hook rather than relying on the DB's timestamp ties.
	if !slices.Equal(attached, want) {
		t.Fatalf("source photo attachment order was %v, want %v", attached, want)
	}
	entry := findMergeEntry(t, f.app, target.Id, mergeSourceText)
	photos, err := util.PhotoAssetsForTarget(f.app, "summit_log", entry.Id, -1)
	if err != nil || len(photos) != len(want) {
		t.Fatalf("target entry photos=%v err=%v", photos, err)
	}
	for _, photo := range photos {
		if !slices.Contains(want, photo.Id) {
			t.Fatalf("unexpected photo %s on merged entry", photo.Id)
		}
		assertMergeStoredBytes(t, f.app, photo, "file", raw)
	}
	assertMergeCover(t, f, target, cover)
}

func saveMergePhoto(t *testing.T, f *recordHooksFixture, owner *core.Record, name string, raw []byte) *core.Record {
	t.Helper()
	return f.save("assets", map[string]any{
		"author": owner.Id, "type": "photo", "storage_mode": "copy", "file": mergeFile(t, raw, name),
	})
}

func seedMergeTrailLink(t *testing.T, f *recordHooksFixture, trail, asset *core.Record, created string) *core.Record {
	t.Helper()
	// Model stored mixed state without running the link hook, which would
	// otherwise displace the proven preview before the merge can see it.
	id := core.GenerateDefaultRandomId()
	if _, err := f.app.DB().Insert("trail_assets", dbx.Params{
		"id": id, "trail": trail.Id, "asset": asset.Id, "created": created, "updated": created, "is_thumbnail": false,
	}).Execute(); err != nil {
		t.Fatal(err)
	}
	link, err := f.app.FindRecordById("trail_assets", id)
	if err != nil {
		t.Fatal(err)
	}
	return link
}

func requireProvenMergePreview(t *testing.T, f *recordHooksFixture, parent *core.Record) *core.Record {
	t.Helper()
	preview := onlyGeneratedPlaceholder(t, f.app, parent)
	if routepreview.FileProof(preview) == "" {
		t.Fatal("renderer did not persist proof for its exact original")
	}
	return preview
}

func assertMergeCover(t *testing.T, f *recordHooksFixture, trail, cover *core.Record) {
	t.Helper()
	gallery := placeholderLinks(t, f.app, trail)
	if len(gallery) != 1 || gallery[0].GetString("asset") != cover.Id || !gallery[0].GetBool("is_thumbnail") {
		t.Fatal("merge changed the target trail gallery or cover")
	}
}
