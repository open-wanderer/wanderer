package routes

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestPluginSystemTrailSendInputIncludesTrailID(t *testing.T) {
	payload, err := json.Marshal(pluginSystemTrailSendInput{TrailID: "abc123def456ghi"})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(payload), `"trailId":"abc123def456ghi"`) {
		t.Fatalf("plugin input = %s, want trailId", payload)
	}
}
