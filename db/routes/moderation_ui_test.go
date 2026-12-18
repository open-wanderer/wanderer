package routes

import (
	"bytes"
	"encoding/json"
	"io"
	"io/fs"
	"math"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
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

// moderationIcons are the icons of the review page with the codepoints of the
// font that PocketBase serves.
var moderationIcons = map[string]rune{
	"ri-arrow-left-line":     0xea60,
	"ri-arrow-right-s-line":  0xea6e,
	"ri-arrow-right-up-line": 0xea70,
	"ri-check-line":          0xeb7b,
	"ri-close-line":          0xeb99,
	"ri-error-warning-line":  0xeca1,
	"ri-eye-line":            0xecb5,
	"ri-eye-off-line":        0xecb7,
	"ri-flag-line":           0xed3b,
	"ri-information-line":    0xee59,
	"ri-lock-line":           0xeece,
	"ri-refresh-line":        0xf064,
	"ri-search-line":         0xf0d1,
	"ri-send-plane-line":     0xf0da,
	"ri-shield-keyhole-line": 0xf107,
}

// The review page declares the font and exactly the icons it uses, with the
// codepoints of the font PocketBase serves.
func TestModerationIconFontMatchesPocketBase(t *testing.T) {
	if _, err := fs.Stat(ui.DistDirFS, "fonts/remixicon/remixicon.woff2"); err != nil {
		t.Fatalf("PocketBase's embedded UI no longer has fonts/remixicon/remixicon.woff2: %v", err)
	}
	css := readModerationExtFile(t, "moderation.css")

	face := fontFaceURLs.FindString(css)
	if face == "" {
		t.Fatalf("moderation.css has no @font-face for family remixicon")
	}
	if !strings.Contains(face, "url('/_/fonts/remixicon/remixicon.woff2')") {
		t.Errorf("remixicon @font-face does not use url('/_/fonts/remixicon/remixicon.woff2'): %s", face)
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
	if len(pbIcons) == 0 {
		t.Fatalf("found no .ri-*:before rules in PocketBase's CSS; the rule format changed")
	}

	ours := iconRuleRe.FindAllStringSubmatch(css, -1)
	if len(ours) != len(moderationIcons) {
		t.Fatalf("moderation.css declares %d ri-* rules, want exactly %d", len(ours), len(moderationIcons))
	}
	declared := map[string]bool{}
	for _, m := range ours {
		name := m[1]
		declared[name] = true
		got := decodeCSSContent(t, name, m[2])
		if want, ok := moderationIcons[name]; !ok {
			t.Errorf("moderation.css declares %s, which the page does not list", name)
		} else if got != want {
			t.Errorf("%s: moderation.css has U+%04X, want U+%04X", name, got, want)
		}
		if want, ok := pbIcons[name]; !ok {
			t.Errorf("PocketBase's CSS has no .%s:before rule", name)
		} else if got != want {
			t.Errorf("%s: moderation.css has U+%04X, PocketBase has U+%04X", name, got, want)
		}
	}

	html := readModerationExtFile(t, "moderation_ui.html")
	known := map[string]bool{}
	for _, m := range iconRuleRe.FindAllStringSubmatch(readFederationExtFile(t, "federation.css"), -1) {
		known[m[1]] = true
	}
	for name := range declared {
		known[name] = true
	}
	for _, name := range regexp.MustCompile(`\bri-[a-z0-9-]+`).FindAllString(html, -1) {
		if !known[name] {
			t.Errorf("the page uses %s, which no stylesheet it loads declares", name)
		}
	}
}

var (
	serverBadgeRe = regexp.MustCompile(`<[^>]*x-show="report\.source === 'server'"[^>]*>\s*Sent by server\s*<`)
	forwardedRe   = regexp.MustCompile(`x-show="report\.forwarded_to"[^>]*>[\s\S]{0,300}?x-text="report\.forwarded_to"`)
)

// A report from another server is marked and named by its server, a forwarded
// report names the server it was sent to, and both come from data through
// x-text only.
func TestModerationServerReportMarkup(t *testing.T) {
	html := readModerationExtFile(t, "moderation_ui.html")
	if !serverBadgeRe.MatchString(html) {
		t.Errorf("no element reads \"Sent by server\" under x-show on report.source === 'server'")
	}
	if !forwardedRe.MatchString(html) {
		t.Errorf("no element shows report.forwarded_to through x-text inside an x-show on report.forwarded_to")
	}

	app := readModerationExtFile(t, "moderation_app.js")
	start := strings.Index(app, "reporterLine(report)")
	end := strings.Index(app, "reportFullTime(report)")
	if start < 0 || end < start {
		t.Fatalf("moderation_app.js has no reporterLine")
	}
	line := app[start:end]
	for _, want := range []string{"'from '", "', sent by '", "'from an unknown server'", "is_server", "'by an unknown reporter'"} {
		if !strings.Contains(line, want) {
			t.Errorf("reporterLine does not contain %s", want)
		}
	}
}

// ruleBody returns the declarations of the first rule with exactly this
// selector, or "" when there is none.
func ruleBody(css, selector string) string {
	re := regexp.MustCompile(`(?m)^` + regexp.QuoteMeta(selector) + `\s*\{([^}]*)\}`)
	if m := re.FindStringSubmatch(css); m != nil {
		return m[1]
	}
	return ""
}

// declaration reads the value of one property from a rule body.
func declaration(body, property string) string {
	re := regexp.MustCompile(`(?:^|[\s;])` + regexp.QuoteMeta(property) + `\s*:\s*([^;]+)`)
	if m := re.FindStringSubmatch(body); m != nil {
		return strings.TrimSpace(m[1])
	}
	return ""
}

type rgba struct{ r, g, b, a float64 }

var colorRe = regexp.MustCompile(`^(?:#([0-9a-fA-F]{6})|rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([0-9.]+)\s*)?\))$`)

func parseColor(t *testing.T, value string) rgba {
	t.Helper()
	m := colorRe.FindStringSubmatch(strings.TrimSpace(value))
	if m == nil {
		t.Fatalf("cannot read the colour %q", value)
	}
	if m[1] != "" {
		n, err := strconv.ParseUint(m[1], 16, 32)
		if err != nil {
			t.Fatalf("colour %q: %v", value, err)
		}
		return rgba{float64(n >> 16 & 0xff), float64(n >> 8 & 0xff), float64(n & 0xff), 1}
	}
	number := func(s string) float64 {
		f, err := strconv.ParseFloat(s, 64)
		if err != nil {
			t.Fatalf("colour %q: %v", value, err)
		}
		return f
	}
	alpha := 1.0
	if m[5] != "" {
		alpha = number(m[5])
	}
	return rgba{number(m[2]), number(m[3]), number(m[4]), alpha}
}

// over blends a translucent colour onto an opaque ground.
func (c rgba) over(ground rgba) rgba {
	mix := func(front, back float64) float64 { return front*c.a + back*(1-c.a) }
	return rgba{mix(c.r, ground.r), mix(c.g, ground.g), mix(c.b, ground.b), 1}
}

func (c rgba) luminance() float64 {
	channel := func(v float64) float64 {
		v /= 255
		if v <= 0.03928 {
			return v / 12.92
		}
		return math.Pow((v+0.055)/1.055, 2.4)
	}
	return 0.2126*channel(c.r) + 0.7152*channel(c.g) + 0.0722*channel(c.b)
}

func contrast(a, b rgba) float64 {
	la, lb := a.luminance(), b.luminance()
	if la < lb {
		la, lb = lb, la
	}
	return (la + 0.05) / (lb + 0.05)
}

// The colours the review page overrides reach the contrast that WCAG 2.1 AA
// asks for, computed from the values in the stylesheets: 4.5 for text, badges
// and error lines on each ground, 4.5 for white on the danger fill, and 3 for
// the boundary of a control.
func TestModerationContrast(t *testing.T) {
	base := readFederationExtFile(t, "federation.css")
	css := readModerationExtFile(t, "moderation.css")

	for _, theme := range []struct {
		name     string
		selector string
		badges   map[string]string
	}{
		{"light", ":root", map[string]string{".badge-blue": ".badge-blue", ".badge-amber": ".badge-amber", ".badge-purple": ".badge-purple"}},
		{"dark", "html.dark", map[string]string{".badge-blue": "html.dark .badge-blue", ".badge-amber": "html.dark .badge-amber", ".badge-purple": "html.dark .badge-purple"}},
	} {
		t.Run(theme.name, func(t *testing.T) {
			// A variable is the one the theme sets, else the one of the light theme.
			variable := func(name string) rgba {
				t.Helper()
				for _, body := range []string{
					ruleBody(css, theme.selector), ruleBody(base, theme.selector),
					ruleBody(css, ":root"), ruleBody(base, ":root"),
				} {
					if value := declaration(body, name); value != "" {
						if strings.HasPrefix(value, "var(") {
							return parseColor(t, declaration(ruleBody(base, ":root"), strings.TrimSuffix(strings.TrimPrefix(value, "var("), ")")))
						}
						return parseColor(t, value)
					}
				}
				t.Fatalf("no value for %s in the %s theme", name, theme.name)
				return rgba{}
			}
			grounds := map[string]rgba{"--bg": variable("--bg"), "--surface": variable("--surface"), "--surface2": variable("--surface2")}

			for groundName, ground := range grounds {
				for _, text := range []string{"--text2", "--danger-text", "--link"} {
					if got := contrast(variable(text), ground); got < 4.5 {
						t.Errorf("%s on %s is %.2f:1, want 4.5:1", text, groundName, got)
					}
				}
				for class, selector := range theme.badges {
					tint := parseColor(t, declaration(ruleBody(base, selector), "background")).over(ground)
					textColor := ""
					for _, source := range []string{css, base} {
						if textColor = declaration(ruleBody(source, selector), "color"); textColor != "" {
							break
						}
					}
					if got := contrast(parseColor(t, textColor), tint); got < 4.5 {
						t.Errorf("%s text on its tint over %s is %.2f:1, want 4.5:1", class, groundName, got)
					}
				}
			}
			if got := contrast(rgba{255, 255, 255, 1}, variable("--danger-fill")); got < 4.5 {
				t.Errorf("white on --danger-fill is %.2f:1, want 4.5:1", got)
			}
			if got := contrast(variable("--border-strong"), grounds["--bg"]); got < 3 {
				t.Errorf("--border-strong on --bg is %.2f:1, want 3:1", got)
			}
		})
	}
}
