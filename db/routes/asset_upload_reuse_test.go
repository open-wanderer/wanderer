package routes

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/util"
)

func TestAssetUploadReuseCompatible(t *testing.T) {
	const (
		hash     = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
		hashJSON = `"content_hash":"` + hash + `"`
		gpsJSON  = `"gps":{"lat":47,"lon":8}`
		userJSON = `{` + hashJSON + `,` + gpsJSON + `}`
		source   = util.AssetProvenanceField
		preview  = "wanderer_route_preview_abcdefghij.png"
		alias    = `"source_collection":"trails","source_record":"trail0000000001","source_file":"` + preview + `"`
		hint     = `"source_external_provider":"migration-hint"`
	)
	assets := core.NewBaseCollection("assets")
	assets.Fields.Add(
		&core.FileField{Name: "file", MaxSelect: 1},
		&core.SelectField{Name: "storage_mode", MaxSelect: 1, Values: []string{"copy", "link_private"}},
		&core.SelectField{Name: "remote_status", MaxSelect: 1, Values: []string{"available", "missing", "inaccessible"}},
		&core.TextField{Name: "external_provider"},
		&core.TextField{Name: "external_id"},
		&core.JSONField{Name: "metadata"},
		&core.JSONField{Name: source, Hidden: true},
	)
	gps := map[string]any{"gps": map[string]any{"lat": float64(47), "lon": float64(8)}}
	for _, tc := range []struct {
		name, field, value string
		requestMetadata    map[string]any
		want               bool
	}{
		{name: "ordinary", want: true},
		{name: "noncopy", field: "storage_mode", value: "link_private"},
		{name: "unavailable", field: "remote_status", value: "inaccessible"},
		{name: "fileless", field: "file", value: ""},
		{name: "provider", field: "external_provider", value: "fixture"},
		{name: "external-id", field: "external_id", value: "fixture-id"},
		{name: "stored-preview-name", field: "file", value: preview},
		{name: "generated", field: "metadata", value: `{` + hashJSON + `,"generated":{"kind":"route-preview"}}`},
		{name: "remote-metadata", field: "metadata", value: `{` + hashJSON + `,"remote":{"filename":"remote.png"}}`},
		{name: "copy-lineage", field: source, value: `{` + alias + `,` + hint + `,"copied_from":"source000000001"}`},
		{name: "handover", field: source, value: `{` + alias + `,` + hint + `,"source_handover_internal":true}`},
		{name: "malformed-hidden", field: source, value: `["not an object"]`},
		{name: "different-hash", field: "metadata", value: `{"content_hash":"other"}`},
		{name: "same-user-json", field: "metadata", value: userJSON, requestMetadata: gps, want: true},
		{name: "different-user-json", field: "metadata", value: userJSON, requestMetadata: map[string]any{"gps": map[string]any{"lat": float64(47), "lon": float64(9)}}},
		{name: "missing-user-json", field: "metadata", value: userJSON},
		{name: "legacy-public-json", field: "metadata", value: `{` + hashJSON + `,` + alias + `}`, want: true},
		{name: "legacy-hidden-json", field: source, value: `{` + alias + `}`, want: true},
		{name: "legacy-public-json-with-hint", field: "metadata", value: `{` + hashJSON + `,` + gpsJSON + `,` + alias + `,` + hint + `}`, requestMetadata: gps, want: true},
		{name: "legacy-hidden-json-with-hint", field: source, value: `{` + alias + `,` + hint + `}`, want: true},
		{name: "migration-hint-alone", field: source, value: `{` + hint + `}`, want: true},
	} {
		if tc.requestMetadata == nil {
			tc.requestMetadata = map[string]any{}
		}
		t.Run(tc.name, func(t *testing.T) {
			candidate := core.NewRecord(assets)
			candidate.Load(map[string]any{
				"storage_mode": "copy", "remote_status": "available",
				"file": "ridge_photo_abcdefghij.png", "metadata": `{` + hashJSON + `}`, source: "null",
			})
			if tc.field != "" {
				candidate.Set(tc.field, tc.value)
			}
			if got := assetUploadReuseCompatible(candidate, hash, tc.requestMetadata); got != tc.want {
				t.Fatalf("compatible=%t, want %t", got, tc.want)
			}
		})
	}
}

func TestAssetUploadFirstPublicationRejectsUnnormalizedLegacyFilename(t *testing.T) {
	assets := core.NewBaseCollection("assets")
	assets.Fields.Add(&core.FileField{Name: "file", MaxSelect: 1})
	candidate := core.NewRecord(assets)
	candidate.Set("file", "ridge_photo.png") // Old stored form without the PocketBase-generated suffix.
	if assetUploadFirstPublicationMatches(candidate, core.NewRecord(assets), "ridge_photo_abcdefghij.png") {
		t.Fatal("first publication accepted a legacy filename with no established visible-name match")
	}
}
