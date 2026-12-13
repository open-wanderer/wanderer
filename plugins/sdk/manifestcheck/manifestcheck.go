package manifestcheck

import (
	"encoding/json"
	"fmt"
	"io"
	"os"

	"github.com/open-wanderer/wanderer/plugins/sdk"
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
		Capabilities []sdk.CapabilityManifest `json:"capabilities"`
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
