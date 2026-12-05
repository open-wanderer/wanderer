package hooks

import (
	"database/sql"
	"errors"
	"pocketbase/internal/routepreview"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// Migration source fields identify previously published URLs. Only internal
// writes may establish or change them; metadata sent through the records API
// must retain the original trusted mapping and cannot create a new one.
func PreserveAssetSourceMetadata() func(*core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		metadata, err := assetMetadataMap(e.Record)
		if err != nil {
			return err
		}
		// The hash describes stored bytes and is populated by the upload hook.
		delete(metadata, "content_hash")
		originalMetadata, err := assetMetadataMap(e.Record.Original())
		if err != nil {
			return err
		}
		if hash, ok := originalMetadata["content_hash"]; ok {
			metadata["content_hash"] = hash
		}
		original := util.AssetProvenanceMetadata(e.Record.Original())
		copyID, _ := metadata["copied_from"].(string)
		filename, _ := metadata["original_filename"].(string)
		for key := range metadata {
			if util.IsAssetProvenanceKey(key) {
				delete(metadata, key)
			}
		}
		// The records API cannot write the hidden field directly, including
		// through superuser requests. Only the model hook may populate it.
		e.Record.Set(util.AssetProvenanceField, e.Record.Original().Get(util.AssetProvenanceField))
		for key, value := range original {
			metadata[key] = value
		}
		if e.Record.Original().Id == "" && copyID != "" {
			source, err := e.App.FindRecordById("assets", copyID)
			if err != nil {
				return e.NotFoundError("Photo source not found", err)
			}
			info, err := e.RequestInfo()
			if err != nil {
				return err
			}
			allowed, err := e.App.CanAccessRecord(source, info, source.Collection().ViewRule)
			if err != nil || !allowed || source.GetString("type") != "photo" {
				return e.NotFoundError("Photo source not found", err)
			}
			metadata["copied_from"] = source.Id
			if filename != "" {
				metadata["original_filename"] = filename
			}
		}
		e.Record.Set("metadata", metadata)
		return e.Next()
	}
}

// StoreAssetSourceMetadata separates trusted server provenance from public JSON.
func StoreAssetSourceMetadata() func(*core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		metadata, err := assetMetadataMap(e.Record)
		if err != nil {
			metadata = map[string]any{}
		}
		provenance := util.AssetProvenanceMetadata(e.Record)
		original := e.Record.Original()
		var existingProof string
		if e.Record.IsNew() {
			// Even a trusted import or copy cannot mint cleanup authority.
			if e.Context.Value(renderedRoutePreviewKey{}) == e.Record {
				if proof := routepreview.RawFileProof(e.Record); proof != "" {
					provenance[util.AssetRoutePreviewProofKey] = proof
				}
			}
		} else if len(e.Record.GetUnsavedFiles("file")) == 0 && e.Record.GetString("author") == original.GetString("author") {
			// An upload is a replacement even if an internal caller reused
			// the same basename. A handover or change of kind also revokes proof.
			if proof := routepreview.FileProof(e.Record); proof != "" && proof == routepreview.FileProof(original) {
				existingProof = proof
			}
		}
		for key := range metadata {
			if util.IsAssetProvenanceKey(key) {
				delete(metadata, key)
			}
		}
		e.Record.Set("metadata", metadata)
		e.Record.Set(util.AssetProvenanceField, provenance)
		syncAliases := len(util.AssetLegacyPhotoAliases(e.Record)) != 0 || len(util.AssetLegacyPhotoAliases(original)) != 0
		if !syncAliases && existingProof == "" {
			return e.Next()
		}
		originalApp := e.App
		return originalApp.RunInTransaction(func(tx core.App) error {
			e.App = tx
			defer func() { e.App = originalApp }()
			if existingProof != "" {
				// A stale Record.Original snapshot must not resurrect proof
				// revoked by a prior replacement. Check under the same writer.
				stored, err := tx.FindRecordById(e.Record.Collection(), e.Record.Id)
				if err != nil && !errors.Is(err, sql.ErrNoRows) {
					return err
				}
				if stored != nil && routepreview.FileProof(stored) == existingProof {
					provenance[util.AssetRoutePreviewProofKey] = existingProof
					e.Record.Set(util.AssetProvenanceField, provenance)
				}
			}
			if err := e.Next(); err != nil {
				return err
			}
			if !syncAliases {
				return nil
			}
			return util.SyncAssetLegacyPhotoAliases(tx, e.Record)
		})
	}
}
