package manifestcheck

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"strings"
)

func PrintFile(w io.Writer, path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}

	if err := ValidateSendCapabilities(data); err != nil {
		return err
	}

	var manifest map[string]any
	if err := json.Unmarshal(data, &manifest); err != nil {
		return err
	}
	encoded, err := json.MarshalIndent(manifest, "", "  ")
	if err != nil {
		return err
	}
	_, err = fmt.Fprintln(w, string(encoded))
	return err
}

// ValidateSendCapabilities checks the additive send feature contract without
// imposing unrelated host manifest rules on plugin build tools.
func ValidateSendCapabilities(data []byte) error {
	var manifest struct {
		Capabilities []capabilityManifest `json:"capabilities"`
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		return err
	}
	for _, capability := range manifest.Capabilities {
		if capability.Supports != nil && (capability.Name != "prepare_trail_send" || capability.Version != "v2") {
			return fmt.Errorf("supports is only allowed for prepare_trail_send.v2")
		}
	}
	return nil
}

type capabilityManifest struct {
	Name              string             `json:"name"`
	Version           string             `json:"version"`
	Export            string             `json:"export"`
	RequiredFunctions []string           `json:"requiredHostFunctions,omitempty"`
	Job               string             `json:"job,omitempty"`
	Supports          *capabilitySupport `json:"supports,omitempty"`
}

type capabilitySupport struct {
	Waypoints *struct{} `json:"waypoints,omitempty"`
}

// UnmarshalJSON rejects unsupported feature declarations instead of silently
// dropping them and advertising incomplete support.
func (s *capabilitySupport) UnmarshalJSON(data []byte) error {
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err != nil {
		return err
	}
	if fields == nil {
		return fmt.Errorf("capability supports must be an object")
	}
	var value capabilitySupport
	for key, raw := range fields {
		if key != "waypoints" {
			return fmt.Errorf("unknown capability support %q", key)
		}
		var options map[string]json.RawMessage
		if err := json.Unmarshal(raw, &options); err != nil || options == nil {
			return fmt.Errorf("waypoints support must be an object")
		}
		if len(options) != 0 {
			return fmt.Errorf("waypoints support does not accept options")
		}
		value.Waypoints = &struct{}{}
	}
	*s = value
	return nil
}

func (c *capabilityManifest) UnmarshalJSON(data []byte) error {
	type plain capabilityManifest
	var value plain
	if err := json.Unmarshal(data, &value); err != nil {
		return err
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err != nil {
		return err
	}
	for key, raw := range fields {
		if strings.EqualFold(key, "supports") {
			if key != "supports" {
				return fmt.Errorf("unknown capability field %q", key)
			}
			if bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
				return fmt.Errorf("capability supports must be an object")
			}
		}
	}
	*c = capabilityManifest(value)
	return nil
}
