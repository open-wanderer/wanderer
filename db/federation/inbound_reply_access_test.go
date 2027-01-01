package federation

import (
	"fmt"
	"testing"

	pub "github.com/go-ap/activitypub"
)

// The refusal of a private local trail must read like that of a missing one,
// and neither may be looked up over the network.
func TestReplyToPrivateLocalTrailLooksLikeMissingTrail(t *testing.T) {
	const missingIRI = "https://trails.example.com/api/v1/trail/missing"
	for kind, objectIRI := range map[string]string{
		"comment":    "https://remote.example.com/api/v1/comment/access",
		"summit-log": "https://remote.example.com/api/v1/summit-log/access",
	} {
		t.Run(kind, func(t *testing.T) {
			f := ownerGuardApp(t)
			shares := `[{"id": "pbc_trailshare001", "name": "trail_share", "type": "base", "fields": [
				{"id": "textshareid00001", "name": "id", "type": "text", "autogeneratePattern": "[a-z0-9]{15}", "max": 15, "min": 15, "pattern": "^[a-z0-9]+$", "primaryKey": true, "required": true, "system": true},
				{"id": "textsharetrail01", "name": "trail", "type": "text"},
				{"id": "textshareactor01", "name": "actor", "type": "text"}
			]}]`
			if err := f.app.ImportCollectionsByMarshaledJSON([]byte(shares), false); err != nil {
				t.Fatal(err)
			}
			f.localTrail.Set("public", false)
			if err := f.app.Save(f.localTrail); err != nil {
				t.Fatal(err)
			}
			previous := fetchTrailObject
			t.Cleanup(func() { fetchTrailObject = previous })
			fetchTrailObject = func(iri string) (*pub.Object, error) {
				t.Errorf("fetched local trail %s", iri)
				return nil, fmt.Errorf("unavailable")
			}

			for _, trailIRI := range []string{ownerLocalTrailIRI, missingIRI} {
				activity := ownerCommentActivity(pub.CreateType, ownerYIRI, objectIRI, trailIRI, "reply")
				want := fmt.Sprintf("actor %s cannot reply to trail %s", ownerYIRI, trailIRI)
				if err := ProcessCreateOrUpdateActivity(f.app, f.y, f.alice, activity); err == nil || err.Error() != want {
					t.Errorf("reply to %s: error = %v, want %q", trailIRI, err, want)
				}
			}
		})
	}
}
