package util

import (
	"maps"
	"strings"

	"github.com/pocketbase/pocketbase/core"
)

const AssetProvenanceField = "source_metadata"

// AssetRoutePreviewProofKey is private to the renderer and cleanup hooks. It
// binds cleanup authority to the PocketBase storage key (record ID and file).
const AssetRoutePreviewProofKey = "source_route_preview_file"

// The source_ prefix keeps this server-owned flag out of public metadata, even
// when the write hooks accept legacy metadata input.
const assetHandoverProvenanceKey = "source_handover_internal"

func IsAssetProvenanceKey(key string) bool {
	return strings.HasPrefix(key, "source_") || key == "copied_from" || key == "original_filename" || key == "merged_assets"
}

// AssetProvenanceMetadata returns lineage, not internal route preview proof.
// The schema hides the source field from public responses and filters.
func AssetProvenanceMetadata(record *core.Record) map[string]any {
	metadata, _ := readAssetMetadataObject(record, "metadata")
	provenance, _ := assetRecordProvenance(record, metadata)
	delete(provenance, AssetRoutePreviewProofKey)
	return provenance
}

func assetRecordProvenance(record *core.Record, metadata map[string]any) (map[string]any, bool) {
	provenance, valid := readAssetMetadataObject(record, AssetProvenanceField)
	// A handed-over asset's retained aliases belong to the hidden field only.
	// Do not rebuild its old lineage or replace its aliases from legacy input.
	if _, internal := provenance[assetHandoverProvenanceKey]; internal {
		return provenance, valid
	}
	// Internal migration/import callers can still use the legacy input form.
	for key, value := range metadata {
		if key != AssetRoutePreviewProofKey && IsAssetProvenanceKey(key) {
			provenance[key] = value
		}
	}
	return provenance, valid
}

func AssetMetadataWithProvenance(record *core.Record) map[string]any {
	metadata, _ := AssetMetadataForPrivilegedExport(record)
	return metadata
}

// AssetMetadataForPrivilegedExport returns the author/admin metadata view and
// whether the raw provenance field must also stay hidden from superusers.
func AssetMetadataForPrivilegedExport(record *core.Record) (metadata map[string]any, hideSource bool) {
	metadata, valid := readAssetMetadataObject(record, "metadata")
	if !valid {
		return metadata, true
	}
	provenance, valid := assetRecordProvenance(record, metadata)
	if _, internal := provenance[assetHandoverProvenanceKey]; internal || !valid {
		return stripAssetProvenance(metadata), true
	}
	_, hideSource = provenance[AssetRoutePreviewProofKey]
	delete(provenance, AssetRoutePreviewProofKey)
	delete(metadata, AssetRoutePreviewProofKey)
	maps.Copy(metadata, provenance)
	return metadata, hideSource
}

func AssetPublicMetadata(record *core.Record) map[string]any {
	metadata, _ := readAssetMetadataObject(record, "metadata")
	return stripAssetProvenance(metadata)
}

func readAssetMetadataObject(record *core.Record, field string) (map[string]any, bool) {
	var metadata map[string]any
	if err := record.UnmarshalJSONField(field, &metadata); err != nil {
		return map[string]any{}, false
	}
	if metadata == nil {
		metadata = map[string]any{}
	}
	return metadata, true
}

func stripAssetProvenance(metadata map[string]any) map[string]any {
	for key := range metadata {
		if IsAssetProvenanceKey(key) {
			delete(metadata, key)
		}
	}
	return metadata
}

func retainAssetHandoverProvenance(record *core.Record, identityCollision bool) {
	previous := AssetProvenanceMetadata(record)
	retained := map[string]any{assetHandoverProvenanceKey: true}
	collection, _ := previous["source_collection"].(string)
	source, _ := previous["source_record"].(string)
	file, _ := previous["source_file"].(string)
	switch strings.TrimSpace(collection) {
	case "trails", "waypoints", "summit_logs":
		if strings.TrimSpace(source) != "" && strings.TrimSpace(file) != "" {
			retained["source_collection"], retained["source_record"], retained["source_file"] = collection, source, file
		}
	}
	// The collision identity is already public before this handover. Keep it
	// only as internal conflict history, not as an inherited provider hint.
	if identityCollision {
		retained["source_external_provider"] = record.GetString("external_provider")
		retained["source_external_id"] = record.GetString("external_id")
	} else if _, internal := previous[assetHandoverProvenanceKey]; internal {
		provider, _ := previous["source_external_provider"].(string)
		id, _ := previous["source_external_id"].(string)
		if provider != "" && id != "" {
			retained["source_external_provider"], retained["source_external_id"] = provider, id
		}
	}
	// In particular, copied_from is indexed for reuse by the author who made
	// the copy. It must not be inherited as a reusable copy of the old source.
	record.Set(AssetProvenanceField, retained)
	record.Set("metadata", AssetPublicMetadata(record))
}
