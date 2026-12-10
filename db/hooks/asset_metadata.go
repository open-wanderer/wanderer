package hooks

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// Migration provenance may identify private records whose photo was later
// copied or shared. Only the asset's author and administrators may export it,
// and retained provenance from an account-deletion handover is internal-only.
func HideAssetSourceMetadata() func(*core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo != nil && e.RequestInfo.Auth != nil && e.RequestInfo.Auth.Id != "" {
			if e.RequestInfo.Auth.IsSuperuser() {
				metadata, hideSource := util.AssetMetadataForPrivilegedExport(e.Record)
				if hideSource {
					// PocketBase unhides schema fields for superusers in
					// the enrichment finalizer, including for expands.
					defer e.Record.Hide(util.AssetProvenanceField)
				}
				e.Record.Set("metadata", metadata)
				return e.Next()
			}
			if assetAuthorOwnedForRequest(e.App, e.RequestInfo, e.Record.GetString("author")) {
				e.Record.Set("metadata", util.AssetMetadataWithProvenance(e.Record))
				return e.Next()
			}
		}
		// Malformed optional metadata must not hide an entire requested
		// relation during PocketBase enrichment.
		e.Record.Set("metadata", util.AssetPublicMetadata(e.Record))
		return e.Next()
	}
}
