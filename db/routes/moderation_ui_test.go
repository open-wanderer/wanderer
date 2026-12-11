package routes

import (
	"bytes"
	"encoding/json"
	"io"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/ui"
)

// newModerationUIHandler serves both admin pages the way db/main.go registers
// them, on the real schema.
func newModerationUIHandler(t *testing.T) (http.Handler, *core.BaseApp) {
	t.Helper()

	app := newRemoteRealSchemaApp(t)
	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatalf("new router: %v", err)
	}
	router.GET("/federation/", FederationDashboard)
	router.GET("/federation/assets/{path...}", FederationAssets())
	RegisterModeration(&core.ServeEvent{App: app, Router: router})

	mux, err := router.BuildMux()
	if err != nil {
		t.Fatalf("build mux: %v", err)
	}
	return mux, app
}

func readModerationExtFile(t *testing.T, name string) string {
	t.Helper()
	b, err := fs.ReadFile(ModerationExtFS(), name)
	if err != nil {
		t.Fatalf("read %s from ModerationExtFS: %v", name, err)
	}
	return string(b)
}

func moderationRequest(h http.Handler, method, path, token string, body any) *httptest.ResponseRecorder {
	var payload []byte
	if body != nil {
		payload, _ = json.Marshal(body)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(payload))
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestModerationRoutesRequireSuperuser(t *testing.T) {
	h, app := newModerationUIHandler(t)

	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.Load(map[string]any{"email": "user@example.com", "username": "plain", "password": "test-password", "verified": true})
	if err := app.SaveNoValidate(user); err != nil {
		t.Fatal(err)
	}
	userToken, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	report := core.NewRecord(reports)
	report.Load(map[string]any{"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa", "target_iri": "https://example.test/trail/1",
		"category": "spam", "comment": "spam", "status": "open"})
	if err := app.SaveNoValidate(report); err != nil {
		t.Fatal(err)
	}
	seen := report.GetString("created")

	routes := moderationAPIRoutes()
	if len(routes) == 0 {
		t.Fatal("no moderation routes")
	}
	for _, route := range routes {
		path := route.path
		var body any
		if route.method == http.MethodPost {
			body = map[string]string{"kind": "trail", "iri": "https://example.test/trail/1", "seen_until": seen}
		} else {
			path += "?view=open&kind=trail&iri=https%3A%2F%2Fexample.test%2Ftrail%2F1"
		}
		for name, tc := range map[string]struct {
			token string
			want  int
		}{
			"anonymous":   {"", http.StatusUnauthorized},
			"normal user": {userToken, http.StatusForbidden},
		} {
			t.Run(route.method+" "+route.path+" as "+name, func(t *testing.T) {
				if got := moderationRequest(h, route.method, path, tc.token, body).Code; got != tc.want {
					t.Errorf("%s %s as %s = %d, want %d", route.method, route.path, name, got, tc.want)
				}
			})
		}
	}

	stored, err := app.FindRecordById("reports", report.Id)
	if err != nil {
		t.Fatal(err)
	}
	if stored.GetString("status") != "open" || !stored.GetDateTime("resolved_at").IsZero() {
		t.Errorf("a refused request changed the report: status %q, resolved_at %v",
			stored.GetString("status"), stored.GetDateTime("resolved_at"))
	}
}

var (
	adminAssetRefRe = regexp.MustCompile(`/(federation|moderation)/assets/([A-Za-z0-9_./-]+)`)
	styleAttrRe     = regexp.MustCompile(`(?i)\sstyle\s*=`)
)

func TestModerationDashboardHeaders(t *testing.T) {
	h, _ := newModerationUIHandler(t)

	page := federationGet(t, h, "/moderation/")
	if page.Code != http.StatusOK {
		t.Fatalf("page status = %d, want 200", page.Code)
	}
	if got := page.Header().Get("Content-Security-Policy"); got != federationCSP {
		t.Errorf("Content-Security-Policy =\n  %q\nwant the one of the federation page\n  %q", got, federationCSP)
	}
	if got := federationGet(t, h, "/federation/").Header().Get("Content-Security-Policy"); got != page.Header().Get("Content-Security-Policy") {
		t.Errorf("the pages send different policies")
	}
	if got := page.Header().Get("X-Frame-Options"); got != "DENY" {
		t.Errorf("X-Frame-Options = %q, want DENY", got)
	}
	if got := page.Header().Get("X-Content-Type-Options"); got != "nosniff" {
		t.Errorf("X-Content-Type-Options = %q, want nosniff", got)
	}
	if ct := page.Header().Get("Content-Type"); !strings.HasPrefix(ct, "text/html") {
		t.Errorf("Content-Type = %q, want text/html", ct)
	}

	html := readModerationExtFile(t, "moderation_ui.html")
	if page.Body.String() != html {
		t.Errorf("the page differs from the embedded file")
	}
	for _, tag := range scriptTagRe.FindAllString(html, -1) {
		if !strings.Contains(tag, "src=") {
			t.Errorf("inline script tag %q", tag)
		}
	}
	if m := eventAttrRe.FindStringSubmatch(html); m != nil {
		t.Errorf("inline event handler attribute %q", m[1])
	}
	if styleAttrRe.MatchString(html) || strings.Contains(html, "<style") {
		t.Errorf("html holds inline style")
	}
	for _, banned := range []string{"x-html", "x-init", ":style", "innerHTML"} {
		if strings.Contains(html, banned) {
			t.Errorf("html contains %q", banned)
		}
	}
	if !strings.Contains(html, `<body x-data="moderationApp">`) {
		t.Errorf(`body does not use x-data="moderationApp"`)
	}

	order := []string{
		`<script src="/federation/assets/federation_theme.js"></script>`,
		`<link rel="stylesheet" href="/federation/assets/federation.css">`,
		`<link rel="stylesheet" href="/moderation/assets/moderation.css">`,
		`<script defer src="/moderation/assets/moderation_app.js"></script>`,
		`<script defer src="/federation/assets/` + federationAlpineFile + `"></script>`,
	}
	prev := -1
	for _, want := range order {
		i := strings.Index(html, want)
		if i < 0 {
			t.Errorf("head is missing %s", want)
			continue
		}
		if i < prev {
			t.Errorf("%s is out of order", want)
		}
		prev = i
	}

	for _, m := range alpineAttrRe.FindAllStringSubmatch(html, -1) {
		name, val := m[1], strings.TrimSpace(m[2])
		for _, banned := range []string{"?.", "`", "=>"} {
			if strings.Contains(val, banned) {
				t.Errorf("%s=%q contains %q, which the Alpine CSP build cannot evaluate", name, val, banned)
			}
		}
	}
	rest := strings.ReplaceAll(html, `xmlns="http://www.w3.org/2000/svg"`, "")
	if strings.Contains(rest, "http://") || strings.Contains(rest, "https://") {
		t.Errorf("html references an absolute URL beyond the svg xmlns")
	}

	app := readModerationExtFile(t, "moderation_app.js")
	listener := strings.Index(app, "document.addEventListener('alpine:init'")
	register := strings.Index(app, "Alpine.data('moderationApp'")
	if listener < 0 || register < listener {
		t.Errorf("moderation_app.js must register Alpine.data('moderationApp', ...) inside an alpine:init listener")
	}
	for _, banned := range []string{"innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function"} {
		if strings.Contains(app, banned) {
			t.Errorf("moderation_app.js contains %q", banned)
		}
	}

	if rec := federationGet(t, h, "/moderation/assets/moderation_ui.html"); rec.Code != http.StatusNotFound {
		t.Errorf("/moderation/assets/moderation_ui.html status = %d, want 404", rec.Code)
	}
	for _, name := range []string{"moderation.css", "moderation_app.js", "main.js"} {
		rec := federationGet(t, h, "/moderation/assets/"+name)
		if rec.Code != http.StatusOK {
			t.Errorf("/moderation/assets/%s status = %d, want 200", name, rec.Code)
			continue
		}
		if got := rec.Header().Get("Cache-Control"); got != "no-cache" {
			t.Errorf("/moderation/assets/%s Cache-Control = %q, want no-cache", name, got)
		}
	}

	refs := adminAssetRefRe.FindAllString(html+readModerationExtFile(t, "moderation.css"), -1)
	if len(refs) == 0 {
		t.Fatal("the page references no assets")
	}
	for _, ref := range refs {
		if rec := federationGet(t, h, ref); rec.Code != http.StatusOK {
			t.Errorf("%s status = %d, want 200", ref, rec.Code)
		}
	}
}

// The review page declares the icons federation.css does not have, with the
// codepoints of the font PocketBase serves.
func TestModerationIconFontMatchesPocketBase(t *testing.T) {
	css := readModerationExtFile(t, "moderation.css")
	if strings.Contains(css, "@font-face") {
		t.Fatalf("moderation.css declares a font; the icon font comes from federation.css")
	}

	bundles, err := fs.Glob(ui.DistDirFS, "assets/index-*.css")
	if err != nil || len(bundles) == 0 {
		t.Fatalf("no assets/index-*.css in PocketBase's embedded UI (err=%v)", err)
	}
	pbIcons := map[string]rune{}
	for _, name := range bundles {
		f, err := ui.DistDirFS.Open(name)
		if err != nil {
			t.Fatalf("open %s: %v", name, err)
		}
		b, err := io.ReadAll(f)
		f.Close()
		if err != nil {
			t.Fatalf("read %s: %v", name, err)
		}
		for _, m := range iconRuleRe.FindAllStringSubmatch(string(b), -1) {
			if runes := []rune(m[2]); len(runes) == 1 {
				pbIcons[m[1]] = runes[0]
			}
		}
	}

	ours := iconRuleRe.FindAllStringSubmatch(css, -1)
	if len(ours) == 0 {
		t.Fatalf("moderation.css declares no ri-* rules")
	}
	declared := map[string]bool{}
	for _, m := range iconRuleRe.FindAllStringSubmatch(readFederationExtFile(t, "federation.css"), -1) {
		declared[m[1]] = true
	}
	for _, m := range ours {
		name := m[1]
		if declared[name] {
			t.Errorf("%s is declared in federation.css already", name)
		}
		want, ok := pbIcons[name]
		if !ok {
			t.Errorf("PocketBase's CSS has no .%s:before rule", name)
			continue
		}
		if got := decodeCSSContent(t, name, m[2]); got != want {
			t.Errorf("%s: moderation.css has U+%04X, PocketBase has U+%04X", name, got, want)
		}
	}

	html := readModerationExtFile(t, "moderation_ui.html")
	iconUse := regexp.MustCompile(`\bri-[a-z0-9-]+`)
	used := map[string]bool{}
	for _, name := range iconUse.FindAllString(html, -1) {
		used[name] = true
	}
	for name := range used {
		if !declared[name] {
			found := false
			for _, m := range ours {
				found = found || m[1] == name
			}
			if !found {
				t.Errorf("the page uses %s, which no stylesheet it loads declares", name)
			}
		}
	}
}
