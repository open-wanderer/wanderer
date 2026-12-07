package hooks

import (
	"net/http"
	"os"
	"testing"
	"time"

	"pocketbase/federation"
)

// Tests here receive deliveries on httptest servers, which the production
// delivery client refuses as loopback.
func TestMain(m *testing.M) {
	// No test may reach a real Valhalla through the gpx request hook.
	os.Setenv("VALHALLA_URL", "")
	os.Setenv("PUBLIC_VALHALLA_URL", "")
	federation.SetDeliveryClientForTesting(&http.Client{Timeout: 10 * time.Second})
	os.Exit(m.Run())
}
