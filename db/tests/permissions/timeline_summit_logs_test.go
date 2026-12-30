package permissions_test

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestTimelineSummitLogsLeaveOutPrivateTrailsAndMergeCopies(t *testing.T) {
	app := newRulesTestApp(t)
	mux := newRulesTestMux(t, app)
	f := queryPlanFixture{app}
	_, actor := f.user(t, "hiker", "public")
	publicTrail := f.trail(t, actor, true, 1, 1, 1, 1)
	privateTrail := f.trail(t, actor, false, 1, 1, 1, 1)

	log := func(trail string, suppressed bool) string {
		t.Helper()
		return saveRulesTestRecord(t, app, "summit_logs", map[string]any{
			"author": actor.Id, "trail": trail, "date": "2026-12-01 00:00:00.000Z", "federation_suppressed": suppressed,
		}).Id
	}
	announced := log(publicTrail.Id, false)
	log(publicTrail.Id, true)
	log(privateTrail.Id, false)

	// The request the web server sends for a visitor.
	query := url.Values{
		"filter": {"author.is_local = true"},
		"sort":   {"-created,-id"},
		"expand": {"log,log.author,log.trail,log.trail.author"},
	}
	response := rulesTestRequest(t, mux, nil, http.MethodGet, "/api/collections/timeline_summit_logs/records?"+query.Encode(), nil)
	if response.Code != http.StatusOK {
		t.Fatalf("status %d: %s", response.Code, response.Body.String())
	}
	if strings.Contains(response.Body.String(), "federation_suppressed") {
		t.Error("internal delivery state appeared in the response")
	}
	var result struct {
		Items []struct {
			ID     string `json:"id"`
			Expand struct {
				Log struct {
					ID     string `json:"id"`
					Expand struct {
						Author struct {
							ID string `json:"id"`
						} `json:"author"`
						Trail struct {
							ID     string `json:"id"`
							Expand struct {
								Author struct {
									ID string `json:"id"`
								} `json:"author"`
							} `json:"expand"`
						} `json:"trail"`
					} `json:"expand"`
				} `json:"log"`
			} `json:"expand"`
		} `json:"items"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if len(result.Items) != 1 || result.Items[0].ID != announced {
		t.Fatalf("timeline logs = %s, want only %s", response.Body.String(), announced)
	}
	expanded := result.Items[0].Expand.Log
	if expanded.ID != announced || expanded.Expand.Author.ID != actor.Id ||
		expanded.Expand.Trail.ID != publicTrail.Id || expanded.Expand.Trail.Expand.Author.ID != actor.Id {
		t.Errorf("expanded log = %+v", expanded)
	}
}
