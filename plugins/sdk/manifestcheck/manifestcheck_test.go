package manifestcheck

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestSendCapabilityFixtures(t *testing.T) {
	data, err := os.ReadFile("testdata/send_capabilities.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixtures []struct {
		Name     string
		Valid    bool
		Manifest json.RawMessage
	}
	if err := json.Unmarshal(data, &fixtures); err != nil {
		t.Fatal(err)
	}
	for _, fixture := range fixtures {
		t.Run(fixture.Name, func(t *testing.T) {
			err := ValidateSendCapabilities(fixture.Manifest)
			if (err == nil) != fixture.Valid {
				t.Fatalf("valid=%t, error=%v", fixture.Valid, err)
			}
			path := filepath.Join(t.TempDir(), "plugin.json")
			if err := os.WriteFile(path, fixture.Manifest, 0600); err != nil {
				t.Fatal(err)
			}
			var output bytes.Buffer
			err = PrintFile(&output, path)
			if (err == nil) != fixture.Valid {
				t.Fatalf("PrintFile valid=%t, error=%v", fixture.Valid, err)
			}
			if !fixture.Valid && output.Len() != 0 {
				t.Fatal("invalid manifest was emitted")
			}
		})
	}
}
