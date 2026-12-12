package routes

import (
	"embed"
	"io/fs"
	"net/http"
	"os"
	"path"
	"strings"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

//go:embed regions_ext/regions_ui.html
var regionsUIHTML []byte

// RegionsExtFS is the embedded filesystem for the PocketBase UI extension.
// Registers a header link in the admin panel pointing to /region-catalog/.
//
//go:embed regions_ext
var regionsExtEmbedded embed.FS

// RegionsExtFS returns the sub-filesystem rooted at regions_ext/.
func RegionsExtFS() fs.FS {
	sub, err := fs.Sub(regionsExtEmbedded, "regions_ext")
	if err != nil {
		// fall back to disk for development hot-reload
		return os.DirFS("routes/regions_ext")
	}
	return sub
}

// RegionsDashboard serves the embedded region-catalog admin SPA.
//
// The page contains no secrets or tokens. Most privileged operations go
// directly through PocketBase's own JWT-validated collection REST API
// (/api/collections/regions/records, /api/collections/region_geometry/records).
// The page's hover-preview flow additionally calls the superuser-gated Go
// route /regions/{id}/geometry directly, so there are three privileged
// surfaces in total, not two. The superuser JWT is read at runtime from the
// admin's own localStorage — it is never embedded in the document.
//
// The frame-deny header below prevents clickjacking of the admin page.
func RegionsDashboard(e *core.RequestEvent) error {
	e.Response.Header().Set("Content-Type", "text/html; charset=utf-8")
	e.Response.Header().Set("X-Frame-Options", "DENY")
	e.Response.Header().Set("X-Content-Type-Options", "nosniff")
	// Wider than federation_ui.go's CSP: MapLibre builds its worker pool from a
	// blob: URL and fetches style, tiles, glyphs and sprites from
	// tiles.openfreemap.org. Copying federation's CSP verbatim silently breaks
	// the map (blank pane, no visible error unless devtools are open). Every
	// script, stylesheet and font is served from this origin; the page still
	// carries SRI hashes for the vendored files, because this origin holds the
	// dashboard's superuser token.
	e.Response.Header().Set("Content-Security-Policy",
		"default-src 'none'; "+
			"script-src 'self' 'unsafe-inline' 'unsafe-eval'; "+
			"style-src 'self' 'unsafe-inline'; "+
			"font-src 'self'; "+
			"worker-src blob:; "+
			"connect-src 'self' https://tiles.openfreemap.org; "+
			"img-src 'self' data: blob: https://tiles.openfreemap.org; "+
			"frame-ancestors 'none'")
	e.Response.WriteHeader(http.StatusOK)
	_, err := e.Response.Write(regionsUIHTML)
	return err
}

// regionsAssetExtensions lists the file types RegionsAssets will serve. The
// HTML page lives in the same embedded tree but is not an asset: it is only
// safe behind the headers RegionsDashboard sets.
var regionsAssetExtensions = map[string]bool{
	".css":   true,
	".js":    true,
	".woff2": true,
	".txt":   true,
}

// RegionsAssets serves the region page's vendored libraries and fonts from the
// embedded regions_ext tree, so the page works without reaching a CDN.
//
// A changed file is revalidated on every load. Only the file types in
// regionsAssetExtensions are served, so regions_ui.html is reachable solely
// through RegionsDashboard. apis.Static rejects path traversal and can only
// reach files embedded in the binary.
func RegionsAssets() func(*core.RequestEvent) error {
	static := apis.Static(RegionsExtFS(), false)
	return func(e *core.RequestEvent) error {
		ext := strings.ToLower(path.Ext(e.Request.PathValue("path")))
		if !regionsAssetExtensions[ext] {
			return e.NotFoundError("", nil)
		}
		e.Response.Header().Set("Cache-Control", "no-cache")
		e.Response.Header().Set("X-Content-Type-Options", "nosniff")
		return static(e)
	}
}
