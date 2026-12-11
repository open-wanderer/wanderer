package routes

import (
	"embed"
	"io/fs"
	"os"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

//go:embed moderation_ext/moderation_ui.html
var moderationUIHTML []byte

// moderationExtEmbedded holds the files of the review page and the script that
// adds its link to the dashboard header. The scripts, fonts and styles of the
// federation page are used by address and are not copied.
//
//go:embed moderation_ext
var moderationExtEmbedded embed.FS

// ModerationExtFS returns the sub-filesystem rooted at moderation_ext/.
func ModerationExtFS() fs.FS {
	sub, err := fs.Sub(moderationExtEmbedded, "moderation_ext")
	if err != nil {
		// fall back to disk for development hot-reload
		return os.DirFS("routes/moderation_ext")
	}
	return sub
}

// ModerationDashboard serves the review page. The page holds no data and no
// token: it reads the superuser token from the admin's own localStorage and
// sends it to the routes of moderationAPIRoutes.
func ModerationDashboard(e *core.RequestEvent) error {
	return writeAdminPage(e, moderationUIHTML)
}

// ModerationAssets serves the first-party files of the review page.
func ModerationAssets() func(*core.RequestEvent) error {
	return adminPageAssets(ModerationExtFS())
}

// RegisterModeration registers the review page, its files and every route of
// moderationAPIRoutes, each behind superuser authentication, and adds the
// "Moderation" link to the dashboard header.
func RegisterModeration(se *core.ServeEvent) {
	se.Router.GET("/moderation/", ModerationDashboard)
	se.Router.GET("/moderation/assets/{path...}", ModerationAssets())
	for _, route := range moderationAPIRoutes() {
		se.Router.Route(route.method, route.path, route.handler).Bind(apis.RequireSuperuserAuth())
	}
	se.UIExtensions = append(se.UIExtensions, core.UIExtension{
		Name: "wanderer-moderation",
		FS:   ModerationExtFS(),
	})
}
