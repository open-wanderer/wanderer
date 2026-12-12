package routepreview

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

const Kind = "route-preview"

func RawFileProof(asset *core.Record) string {
	// Do not read the legacy provenance accessor: it also reads public JSON.
	var source map[string]any
	if err := asset.UnmarshalJSONField(util.AssetProvenanceField, &source); err != nil {
		return ""
	}
	proof, _ := source[util.AssetRoutePreviewProofKey].(string)
	return proof
}

// FileProof returns the renderer's proof only for the exact current original.
// Display metadata and filenames alone cannot authorize dropping a photo.
func FileProof(asset *core.Record) string {
	proof := RawFileProof(asset)
	file := asset.GetString("file")
	if proof == "" || asset.Id == "" || file == "" || proof != asset.BaseFilesPath()+"/"+file ||
		asset.GetString("type") != "photo" || asset.GetString("storage_mode") != "copy" {
		return ""
	}
	var metadata map[string]any
	if err := asset.UnmarshalJSONField("metadata", &metadata); err != nil || util.AssetMetadataString(metadata, "generated", "kind") != Kind {
		return ""
	}
	return proof
}
