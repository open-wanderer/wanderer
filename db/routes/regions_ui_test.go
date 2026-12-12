package routes

import (
	"crypto/sha256"
	"crypto/sha512"
	"encoding/base64"
	"encoding/hex"
	"io/fs"
	"net/http"
	"regexp"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
)

// newRegionsUIHandler builds a router with the two region page routes
// registered exactly as db/main.go registers them.
func newRegionsUIHandler(t *testing.T) http.Handler {
	t.Helper()

	app := newFederationAdminTestApp(t)
	r, err := apis.NewRouter(app)
	if err != nil {
		t.Fatalf("new router: %v", err)
	}
	r.GET("/region-catalog/", RegionsDashboard)
	r.GET("/region-catalog/assets/{path...}", RegionsAssets())

	mux, err := r.BuildMux()
	if err != nil {
		t.Fatalf("build mux: %v", err)
	}
	return mux
}

func readRegionsExtFile(t *testing.T, name string) []byte {
	t.Helper()
	b, err := fs.ReadFile(RegionsExtFS(), name)
	if err != nil {
		t.Fatalf("read %s from RegionsExtFS: %v", name, err)
	}
	return b
}

func TestRegionsAssetsServesEmbeddedFiles(t *testing.T) {
	h := newRegionsUIHandler(t)

	for name, wantType := range map[string]string{
		"vendor/alpinejs-3.14.8.min.js":              "text/javascript",
		"vendor/maplibre-gl-5.24.0.js":               "text/javascript",
		"vendor/maplibre-gl-5.24.0.css":              "text/css",
		"vendor/remixicon-4.5.0/remixicon.css":       "text/css",
		"vendor/remixicon-4.5.0/remixicon.woff2":     "font/woff2",
		"fonts/ibm-plex-sans-latin-600-normal.woff2": "font/woff2",
	} {
		rec := federationGet(t, h, "/region-catalog/assets/"+name)
		if rec.Code != http.StatusOK {
			t.Errorf("%s status = %d, want 200", name, rec.Code)
			continue
		}
		if ct := rec.Header().Get("Content-Type"); !strings.HasPrefix(ct, wantType) {
			t.Errorf("%s Content-Type = %q, want %s", name, ct, wantType)
		}
		if got := rec.Header().Get("X-Content-Type-Options"); got != "nosniff" {
			t.Errorf("%s X-Content-Type-Options = %q, want nosniff", name, got)
		}
		if rec.Body.String() != string(readRegionsExtFile(t, name)) {
			t.Errorf("%s body differs from the embedded file", name)
		}
	}

	if missing := federationGet(t, h, "/region-catalog/assets/missing.js"); missing.Code != http.StatusNotFound {
		t.Errorf("missing.js status = %d, want 404", missing.Code)
	}
}

// The page HTML is only safe behind the headers RegionsDashboard sets, so the
// asset route must not hand it out, nor the notes.
func TestRegionsAssetsRefuseNonAssetFiles(t *testing.T) {
	h := newRegionsUIHandler(t)

	for _, name := range []string{"regions_ui.html", "REGIONS_UI.HTML", "THIRD_PARTY.md"} {
		rec := federationGet(t, h, "/region-catalog/assets/"+name)
		if rec.Code != http.StatusNotFound {
			t.Errorf("/region-catalog/assets/%s status = %d, want 404", name, rec.Code)
		}
		if strings.Contains(rec.Body.String(), "<html") {
			t.Errorf("/region-catalog/assets/%s leaked the page HTML", name)
		}
	}
}

func TestRegionsDashboardLoadsNothingFromThirdPartyHosts(t *testing.T) {
	h := newRegionsUIHandler(t)
	rec := federationGet(t, h, "/region-catalog/")
	if rec.Code != http.StatusOK {
		t.Fatalf("dashboard status = %d, want 200", rec.Code)
	}

	csp := rec.Header().Get("Content-Security-Policy")
	for _, directive := range []string{"script-src", "style-src", "font-src"} {
		for _, token := range cspDirective(csp, directive) {
			if strings.HasPrefix(token, "http") {
				t.Errorf("%s allows the third-party host %s", directive, token)
			}
		}
	}

	page := rec.Body.String()
	for _, m := range regexp.MustCompile(`<(?:script|link)\b[^>]*\s(?:src|href)="([^"]+)"`).FindAllStringSubmatch(page, -1) {
		if strings.HasPrefix(m[1], "http") || strings.HasPrefix(m[1], "//") {
			t.Errorf("page loads %s from a third-party host", m[1])
		}
	}
	for _, m := range regexp.MustCompile(`/region-catalog/assets/([A-Za-z0-9_./-]+)`).FindAllStringSubmatch(page, -1) {
		if _, err := fs.Stat(RegionsExtFS(), m[1]); err != nil {
			t.Errorf("page references /region-catalog/assets/%s which is not embedded: %v", m[1], err)
		}
	}
}

// Every vendored file the page loads carries an integrity attribute, and the
// hash must match the embedded bytes or the browser refuses the file.
func TestRegionsDashboardIntegrityMatchesVendoredFiles(t *testing.T) {
	re := regexp.MustCompile(`(?:src|href)="/region-catalog/assets/(vendor/[^"]+)" integrity="sha384-([^"]+)"`)
	matches := re.FindAllStringSubmatch(string(regionsUIHTML), -1)
	if len(matches) != 4 {
		t.Fatalf("found %d vendored files with integrity, want 4", len(matches))
	}
	for _, m := range matches {
		sum := sha512.Sum384(readRegionsExtFile(t, m[1]))
		if got := base64.StdEncoding.EncodeToString(sum[:]); got != m[2] {
			t.Errorf("%s sha384 = %s, page expects %s", m[1], got, m[2])
		}
	}
}

func TestRegionsThirdPartyRecordsVendoredHashes(t *testing.T) {
	notes := string(readRegionsExtFile(t, "THIRD_PARTY.md"))
	for _, name := range []string{
		"vendor/alpinejs-3.14.8.min.js",
		"vendor/maplibre-gl-5.24.0.js",
		"vendor/maplibre-gl-5.24.0.css",
		"vendor/remixicon-4.5.0/remixicon.css",
		"vendor/remixicon-4.5.0/remixicon.woff2",
	} {
		sum := sha256.Sum256(readRegionsExtFile(t, name))
		if hash := hex.EncodeToString(sum[:]); !strings.Contains(notes, hash) {
			t.Errorf("THIRD_PARTY.md does not record the sha256 %s of %s", hash, name)
		}
	}
}
