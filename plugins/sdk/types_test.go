package sdk

import (
	"encoding/json"
	"os"
	"reflect"
	"strings"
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

func TestTrailSendV2SharedWire(t *testing.T) {
	data, err := os.ReadFile("manifestcheck/testdata/send_v2_wire.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Input  json.RawMessage
		Output json.RawMessage
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	var input TrailSendV2Input
	var output TrailSendV2Output
	if err := json.Unmarshal(fixture.Input, &input); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(fixture.Output, &output); err != nil {
		t.Fatal(err)
	}
	for _, pair := range []struct {
		name     string
		value    any
		expected json.RawMessage
	}{{"input", input, fixture.Input}, {"output", output, fixture.Output}} {
		t.Run(pair.name, func(t *testing.T) {
			got, err := json.Marshal(pair.value)
			if err != nil {
				t.Fatal(err)
			}
			var gotJSON, expectedJSON any
			if err := json.Unmarshal(got, &gotJSON); err != nil {
				t.Fatal(err)
			}
			if err := json.Unmarshal(pair.expected, &expectedJSON); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(gotJSON, expectedJSON) {
				t.Fatalf("wire payload changed: got %s, want %s", got, pair.expected)
			}
		})
	}
}

func TestTrailSendInputIncludesTrailID(t *testing.T) {
	payload, err := json.Marshal(TrailSendInput{TrailID: "abc123def456ghi"})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(payload), `"trailId":"abc123def456ghi"`) {
		t.Fatalf("trail send input = %s, want trailId", payload)
	}
}
