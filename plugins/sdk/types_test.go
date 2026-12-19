package sdk

import (
	"encoding/json"
	"reflect"
	"testing"
)

func TestTrailImportDifficultyJSON(t *testing.T) {
	for _, difficulty := range []string{"", "easy", "moderate", "difficult"} {
		t.Run("difficulty="+difficulty, func(t *testing.T) {
			payload, err := json.Marshal(DetailOutput{Item: TrailImport{Difficulty: difficulty}})
			if err != nil {
				t.Fatal(err)
			}
			var wire struct {
				Item map[string]json.RawMessage `json:"item"`
			}
			if err := json.Unmarshal(payload, &wire); err != nil {
				t.Fatal(err)
			}
			value, present := wire.Item["difficulty"]
			if difficulty == "" {
				if present {
					t.Fatalf("unknown difficulty must be omitted, got %s", value)
				}
			} else if string(value) != `"`+difficulty+`"` {
				t.Fatalf("difficulty = %s, want %q", value, difficulty)
			}
			var decoded DetailOutput
			if err := json.Unmarshal(payload, &decoded); err != nil {
				t.Fatal(err)
			}
			if decoded.Item.Difficulty != difficulty {
				t.Fatalf("round-trip difficulty = %q, want %q", decoded.Item.Difficulty, difficulty)
			}
		})
	}
}

func TestTrailSendInputTrailIDJSON(t *testing.T) {
	for _, trailID := range []string{"trail-123", ""} {
		t.Run("trailId="+trailID, func(t *testing.T) {
			input := TrailSendInput{
				Instance: InstanceRef{ID: "instance-1", PluginID: "hammerhead"},
				Auth:     map[string]any{"email": "rider@example.com"},
				Config:   map[string]any{"after": "2026-01-01"},
				TrailID:  trailID,
				Name:     "Lunch Loop",
				Trail:    Track{Format: "gpx", ContentBase64: "PGdweC8+"},
			}
			payload, err := json.Marshal(input)
			if err != nil {
				t.Fatal(err)
			}
			var fields map[string]json.RawMessage
			if err := json.Unmarshal(payload, &fields); err != nil {
				t.Fatal(err)
			}
			value, present := fields["trailId"]
			if trailID == "" {
				if present {
					t.Fatalf("an empty trail id must be omitted, got %s", value)
				}
			} else if string(value) != `"`+trailID+`"` {
				t.Fatalf("trailId = %s, want %q", value, trailID)
			}
			var decoded TrailSendInput
			if err := json.Unmarshal(payload, &decoded); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(decoded, input) {
				t.Fatal("round trip changed the trail send input")
			}
		})
	}
}

// Plugins built against SDK v0.1.0 decode into a struct without TrailID.
// The additional field must not prevent them from reading the existing input.
func TestTrailSendInputTrailIDIgnoredByOlderPlugins(t *testing.T) {
	payload, err := json.Marshal(TrailSendInput{
		Instance: InstanceRef{ID: "instance-1", PluginID: "hammerhead"},
		TrailID:  "trail-123",
		Name:     "Lunch Loop",
		Trail:    Track{Format: "gpx", ContentBase64: "PGdweC8+"},
	})
	if err != nil {
		t.Fatal(err)
	}
	var older struct {
		Instance InstanceRef    `json:"instance"`
		Auth     map[string]any `json:"auth,omitempty"`
		Config   map[string]any `json:"config,omitempty"`
		Name     string         `json:"name,omitempty"`
		Trail    Track          `json:"trail"`
	}
	if err := json.Unmarshal(payload, &older); err != nil {
		t.Fatalf("the v0.1.0 input shape rejected the payload: %v", err)
	}
	if older.Instance.ID != "instance-1" || older.Name != "Lunch Loop" || older.Trail.Format != "gpx" {
		t.Fatal("the v0.1.0 input shape lost existing fields")
	}
}
