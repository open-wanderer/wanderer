package main

import (
	"encoding/json"
	"maps"
	"reflect"
	"slices"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/util"
)

// A preview-like *alias* by itself is not evidence that the stored photo
// was generated. The real reserved stored-filename case is tested separately.
const reuseLegacyAliasName = "wanderer_route_preview_abcdefghij.png"

func TestAssetUploadExactReuseIgnoresLegacyBookkeeping(t *testing.T) {
	for _, tc := range []struct {
		name, layout    string
		withAlias, hint bool
	}{
		{name: "ordinary"},
		{name: "legacy-public-json", layout: "metadata", withAlias: true},
		{name: "legacy-hidden-json", layout: "source_metadata", withAlias: true},
		{name: "legacy-public-json-with-hint", layout: "metadata", withAlias: true, hint: true},
		{name: "legacy-hidden-json-with-hint", layout: "source_metadata", withAlias: true, hint: true},
		{name: "migration-hint-alone", layout: "source_metadata", hint: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-bookkeeping")
			root := f.reuseTrail(owner, false)
			point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
			token := f.token(owner)
			const userJSON = `{"caption":"Ridge"}`
			original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"trail": root.Id, "uploadKey": uploadTestKey, "metadata": userJSON,
			}))
			id := original["id"].(string)
			var wantAliases []migratedReuseAlias
			if tc.layout != "" {
				metadata := map[string]any{}
				if tc.layout == "metadata" {
					metadata = maps.Clone(original["metadata"].(map[string]any))
				}
				if tc.withAlias {
					metadata["source_collection"], metadata["source_record"], metadata["source_file"] = "trails", root.Id, reuseLegacyAliasName
					wantAliases = []migratedReuseAlias{{Asset: id, Collection: "trails", Record: root.Id, File: reuseLegacyAliasName}}
				}
				if tc.hint {
					metadata["source_external_provider"] = "migration-hint"
				}
				f.seedReuseBookkeeping(id, tc.layout, metadata)
			}
			before := f.reuseAssetFields(id)
			if got := f.migratedReuseAliases(); !slices.Equal(got, wantAliases) {
				t.Fatalf("fixture aliases=%v, want %v", got, wantAliases)
			}
			got := uploadedAsset(t, f.reusePost(token, "another_name.png", map[string]string{
				"waypoint": point.Id, "uploadKey": uploadTestOtherKey, "metadata": userJSON, "reuseExactPhoto": "true",
			}))
			if !reflect.DeepEqual(got, original) {
				t.Fatalf("neutral legacy bookkeeping changed the selected asset: %v, want %v", got, original)
			}
			if after := f.reuseAssetFields(id); !reflect.DeepEqual(after, before) {
				t.Fatalf("reuse rewrote the old asset fields: %v", after)
			}
			if after := f.migratedReuseAliases(); !slices.Equal(after, wantAliases) {
				t.Fatalf("reuse rewrote the alias rows: %v", after)
			}
			b := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
			f.assertReuseReceipt(owner.Id, uploadTestOtherKey, original, b.Id)
			f.counts(1, 1, 1, 0, 2, 1)
			f.assertStoredPNG(original)
		})
	}
}

func TestAssetUploadExactReuseChoosesLowestNonoverlappingID(t *testing.T) {
	const low, middle, high = "a00000000000001", "m00000000000001", "z00000000000001"
	for _, marked := range []string{low, high} {
		t.Run("legacy="+marked, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-ranking")
			root := f.reuseTrail(owner, false)
			point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
			assets, err := f.app.FindCollectionByNameOrId("assets")
			if err != nil {
				t.Fatal(err)
			}
			// The low ID is neither first nor last in insertion order.
			for _, id := range []string{high, low, middle} {
				file, err := filesystem.NewFileFromBytes(f.png, reuseTestName)
				if err != nil {
					t.Fatal(err)
				}
				asset := core.NewRecord(assets)
				asset.Id = id
				asset.Load(map[string]any{"author": owner.Id, "type": "photo", "storage_mode": "copy",
					"remote_status": "available", "file": file})
				if err := f.app.Save(asset); err != nil {
					t.Fatal(err)
				}
				f.save("trail_assets", map[string]any{"asset": id, "trail": root.Id})
			}
			f.seedReuseBookkeeping(marked, "source_metadata", map[string]any{
				"source_collection": "trails", "source_record": root.Id, "source_file": reuseLegacyAliasName,
				"source_external_provider": "migration-hint",
			})
			wantAliases := []migratedReuseAlias{{Asset: marked, Collection: "trails", Record: root.Id, File: reuseLegacyAliasName}}
			if got := f.migratedReuseAliases(); !slices.Equal(got, wantAliases) {
				t.Fatalf("fixture aliases=%v, want %v", got, wantAliases)
			}
			got := uploadedAsset(t, f.reusePost(f.token(owner), reuseTestName, map[string]string{
				"waypoint": point.Id, "uploadKey": uploadTestKey, "reuseExactPhoto": "true",
			}))
			if got["id"] != low {
				t.Fatalf("selected %v instead of lowest eligible ID %s, legacy marker on %s", got["id"], low, marked)
			}
			if after := f.migratedReuseAliases(); !slices.Equal(after, wantAliases) {
				t.Fatalf("reuse rewrote the aliases: %v", after)
			}
			b := f.reuseLink("waypoint_assets", "waypoint", point.Id, low)
			f.assertReuseReceipt(owner.Id, uploadTestKey, got, b.Id)
			f.counts(3, 3, 1, 0, 1, 3)
			f.assertStoredPNG(got)
		})
	}
}

func TestAssetUploadExactReuseModeledMetadata(t *testing.T) {
	const capture = "2020-01-02 03:04:05.000Z"
	for _, tc := range []struct {
		name, jsonA, jsonB string
		lat, lon           float64
		takenAt            string
	}{
		{name: "already-public-modeled-values", lat: 47, lon: 8, takenAt: capture},
		{name: "json-does-not-model-fields",
			jsonA: `{"lat":47,"lon":8,"taken_at":"2020-01-02","gps":{"lat":47,"lon":8}}`,
			jsonB: `{"gps":{"lon":8,"lat":47},"taken_at":"2020-01-02","lon":8,"lat":47}`},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-modeled")
			a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
			token := f.token(owner)
			firstFields := map[string]string{"trail": a.Id, "uploadKey": uploadTestKey}
			if tc.jsonA != "" {
				firstFields["metadata"] = tc.jsonA
			}
			original := uploadedAsset(t, f.reusePost(token, reuseTestName, firstFields))
			id := original["id"].(string)
			if tc.takenAt != "" {
				f.reuseFieldUpdate(id, dbx.Params{"lat": tc.lat, "lon": tc.lon, "taken_at": tc.takenAt})
			}
			assetPath := reuseRecordPath("assets", id)
			before := f.reuseRead(assetPath, "")
			if before["lat"] != tc.lat || before["lon"] != tc.lon || before["taken_at"] != tc.takenAt {
				t.Fatalf("unexpected original modeled fields: %v", before)
			}
			if tc.jsonA != "" {
				var userMetadata map[string]any
				if err := json.Unmarshal([]byte(tc.jsonA), &userMetadata); err != nil {
					t.Fatal(err)
				}
				stored, ok := before["metadata"].(map[string]any)
				for key, want := range userMetadata {
					if !ok || !reflect.DeepEqual(stored[key], want) {
						t.Fatalf("original discarded explicit metadata %q: %v", key, stored)
					}
				}
			}
			secondFields := map[string]string{"trail": b.Id, "uploadKey": uploadTestOtherKey, "reuseExactPhoto": "true"}
			if tc.jsonB != "" {
				secondFields["metadata"] = tc.jsonB
			}
			got := uploadedAsset(t, f.reusePost(token, "other_name.png", secondFields))
			if !reflect.DeepEqual(got, before) || !reflect.DeepEqual(f.reuseRead(assetPath, ""), before) {
				t.Fatalf("existing public fields/filename or explicitly supplied JSON changed: %v, want %v", got, before)
			}
			link := f.reuseLink("trail_assets", "trail", b.Id, id)
			f.assertReuseReceipt(owner.Id, uploadTestOtherKey, got, link.Id)
			f.counts(1, 2, 0, 0, 2, 1)
			f.assertStoredPNG(got)
		})
	}
}

func (f *assetUploadFixture) seedReuseBookkeeping(id, layout string, metadata map[string]any) {
	f.t.Helper()
	raw, err := json.Marshal(metadata)
	if err != nil {
		f.t.Fatal(err)
	}
	f.reuseFieldUpdate(id, dbx.Params{layout: string(raw)})
	if err := f.app.RunInTransaction(func(tx core.App) error {
		record, err := tx.FindRecordById("assets", id)
		if err != nil {
			return err
		}
		return util.SyncAssetLegacyPhotoAliases(tx, record)
	}); err != nil {
		f.t.Fatal(err)
	}
}

func (f *assetUploadFixture) reuseAssetFields(id string) map[string]any {
	f.t.Helper()
	record, err := f.app.FindRecordById("assets", id)
	if err != nil {
		f.t.Fatal(err)
	}
	return record.FieldsData()
}
