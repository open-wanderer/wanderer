package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/plugins/migratecmd"
	"github.com/pocketbase/pocketbase/tools/auth"
	"github.com/pocketbase/pocketbase/tools/hook"

	"pocketbase/commands"
	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/pluginsystem"
	"pocketbase/routes"
	"pocketbase/services/regions"

	"pocketbase/migrations"
	"pocketbase/util"
)

const (
	defaultPocketBaseEncryptionKey = "fde406459dc1f6ca6f348e1f44a9a2af"
	defaultMeiliMasterKey          = "vODkljPcfFANYNepCHyDyGjzAMPcdHnrb6X5KyXQPWo"
)

// verifySettings checks if the required environment variables are set.
// If they are not set, it logs a warning.
// It runs before app.Start(), so it logs with log.Printf.
func verifySettings() {
	encryptionKey := os.Getenv("POCKETBASE_ENCRYPTION_KEY")

	if len(encryptionKey) != 32 {
		// terminate if the encryption key is not set or is not exactly 32 bytes long,
		// as this is a requirement for PocketBase to function properly.
		log.Fatal("POCKETBASE_ENCRYPTION_KEY must be exactly 32 bytes long- See https://wanderer.to/run/installation/docker#prerequisites for more information")
	}

	if encryptionKey == defaultPocketBaseEncryptionKey {
		log.Printf("WARN: POCKETBASE_ENCRYPTION_KEY is still set to the default value. Please change it to a secure value")
	}

	meiliMasterKey := os.Getenv("MEILI_MASTER_KEY")

	if len(meiliMasterKey) < 32 {
		log.Printf("WARN: MEILI_MASTER_KEY not set or is shorter than 32 bytes")
	}

	if meiliMasterKey == defaultMeiliMasterKey {
		log.Printf("WARN: MEILI_MASTER_KEY is still set to the default value. Please change it to a secure value")
	}
}

func main() {
	checkPhotos, err := commands.PhotoMigrationCheckRequested(os.LookupEnv)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	if checkPhotos {
		os.Exit(commands.RunPhotoMigrationCheck(context.Background(), pocketbase.New(), os.Args[1:], os.Stdout, os.Stderr))
	}

	if len(os.Args) > 1 && os.Args[1] == "plugin-worker" {
		os.Exit(pluginsystem.RunPluginWorker(context.Background(), os.Stdin, os.Stdout, os.Stderr))
	}

	app := pocketbase.New()
	client := initializeMeilisearch()

	verifySettings()

	registerMigrations(app)
	setupEventHandlers(app, client)

	setupCommands(app)

	configureOIDCScopes()

	if err := app.Start(); err != nil {
		log.Fatal(err)
	}
}

func initializeMeilisearch() meilisearch.ServiceManager {
	return newSearchClient(os.Getenv("MEILI_URL"), os.Getenv("MEILI_MASTER_KEY"), searchRequestTimeout)
}

// searchRequestTimeout bounds a single request to Meilisearch. Without it, a
// Meilisearch that stops answering holds a hook or the nightly repair, and the
// repair's lock with it, until the server restarts.
const searchRequestTimeout = 2 * time.Minute

func newSearchClient(url, key string, timeout time.Duration) meilisearch.ServiceManager {
	return meilisearch.New(url,
		meilisearch.WithAPIKey(key),
		meilisearch.WithCustomClient(&http.Client{Timeout: timeout}),
	)
}

// oidcScopesEnv maps each OIDC provider slot to the environment variable that
// overrides its scopes.
var oidcScopesEnv = map[string]string{
	"oidc":  "OIDC_SCOPES",
	"oidc2": "OIDC2_SCOPES",
	"oidc3": "OIDC3_SCOPES",
}

// configureOIDCScopes overrides the scopes requested by the oidc, oidc2 and
// oidc3 providers with the comma separated list in OIDC_SCOPES, OIDC2_SCOPES
// and OIDC3_SCOPES respectively. A slot without an override keeps the
// PocketBase defaults.
//
// PocketBase asks every OIDC provider for "openid", "profile" and "email".
// Not all providers accept those: OpenStreetMap, for instance, rejects the
// authorization request outright rather than ignoring the unknown scopes, so
// login fails before the user ever sees a consent screen. Such providers need
// their own scope list ("openid" in the OSM case).
func configureOIDCScopes() {
	for name, env := range oidcScopesEnv {
		scopes := parseScopes(os.Getenv(env))
		if len(scopes) == 0 {
			continue
		}

		auth.Providers[name] = func() auth.Provider {
			provider := auth.NewOIDCProvider()
			provider.SetScopes(scopes)
			return provider
		}
	}
}

// parseScopes splits a comma separated scope list, dropping empty entries.
func parseScopes(raw string) []string {
	scopes := []string{}
	for _, scope := range strings.Split(raw, ",") {
		if scope = strings.TrimSpace(scope); scope != "" {
			scopes = append(scopes, scope)
		}
	}
	return scopes
}

// oidcTrustEmailEnv maps each OIDC provider slot to the environment variable
// that opts it into trusting its email and name claims.
var oidcTrustEmailEnv = map[string]string{
	"oidc":  "OIDC_TRUST_EMAIL",
	"oidc2": "OIDC2_TRUST_EMAIL",
	"oidc3": "OIDC3_TRUST_EMAIL",
}

// oidcTrustedProviders returns a lookup for the OIDC provider slots whose
// OIDC_TRUST_EMAIL, OIDC2_TRUST_EMAIL or OIDC3_TRUST_EMAIL is set to true.
//
// Generic OIDC providers such as Cloudflare Access may send an email without an
// email_verified claim, which PocketBase would ignore, and no username. Taking
// those values over is only safe if the administrator knows the provider
// vouches for them, so it is off for every slot unless enabled, and never
// applies to the built-in providers (Google, Microsoft, ...).
func oidcTrustedProviders() func(provider string) bool {
	trusted := map[string]bool{}
	for name, env := range oidcTrustEmailEnv {
		raw := strings.TrimSpace(os.Getenv(env))
		if raw == "" {
			continue
		}

		enabled, err := strconv.ParseBool(raw)
		if err != nil {
			log.Printf("%s must be true or false, got %q; ignoring it", env, raw)
			continue
		}

		trusted[name] = enabled
	}

	return func(provider string) bool {
		return trusted[provider]
	}
}

func registerMigrations(app *pocketbase.PocketBase) {
	migratecmd.MustRegister(app, app.RootCmd, migratecmd.Config{
		Dir:         "migrations",
		Automigrate: true,
	})
}

func setupEventHandlers(app *pocketbase.PocketBase, client meilisearch.ServiceManager) {
	registerSearchBackupHooks(app)
	federationUpdates := hooks.NewFederationUpdates(app)
	trustedOIDC := oidcTrustedProviders()
	app.OnFileDownloadRequest("assets").BindFunc(hooks.AuthorizeAssetFileDownload())
	app.OnRecordEnrich("assets").BindFunc(hooks.HideAssetSourceMetadata())
	app.OnServe().BindFunc(func(event *core.ServeEvent) error {
		event.Router.BindFunc(hooks.PrepareAssetFileResponse)
		return event.Next()
	})
	app.OnRecordCreateRequest("assets").BindFunc(hooks.PreserveAssetSourceMetadata())
	app.OnRecordUpdateRequest("assets").BindFunc(hooks.PreventAssetFileReplacement())
	app.OnRecordUpdateRequest("assets").BindFunc(hooks.PreserveAssetSourceMetadata())
	app.OnRecordCreate("assets").BindFunc(hooks.StoreAssetSourceMetadata())
	app.OnRecordUpdate("assets").BindFunc(hooks.StoreAssetSourceMetadata())
	app.OnRecordUpdate("assets").BindFunc(hooks.InvalidateAssetContentHashOnFileChange())
	app.OnRecordCreate("assets").BindFunc(hooks.HashAssetPhotoOnWrite())
	app.OnRecordUpdate("assets").BindFunc(hooks.HashAssetPhotoOnWrite())
	app.OnRecordCreate("waypoint_assets").Bind(&hook.Handler[*core.RecordEvent]{Func: hooks.WithWaypointAssetLinkTransaction, Priority: -100})
	app.OnRecordUpdate("waypoint_assets").Bind(&hook.Handler[*core.RecordEvent]{Func: hooks.WithWaypointAssetLinkTransaction, Priority: -100})
	app.OnRecordDeleteExecute("trails", "waypoints", "summit_logs", "activitypub_actors").Bind(&hook.Handler[*core.RecordEvent]{Func: hooks.CollectDeletedRecordAssetsHandler(), Priority: 100})
	app.OnRecordAfterDeleteSuccess("trails", "waypoints", "summit_logs", "activitypub_actors").BindFunc(hooks.DeleteOrphanedAssetsHandler())
	app.OnRecordAfterDeleteError("trails", "waypoints", "summit_logs", "activitypub_actors").BindFunc(hooks.DeleteOrphanedAssetsAfterErrorHandler())

	app.OnRecordAuthWithOAuth2Request().BindFunc(hooks.OAuth2UsernameHandler(trustedOIDC))
	app.OnRecordAuthWithOAuth2Request().BindFunc(hooks.OAuth2EmailHandler(trustedOIDC))
	app.OnRecordCreateRequest("users").BindFunc(hooks.GenerateUserRecordIdentity())

	app.OnRecordAfterCreateSuccess("users").BindFunc(hooks.CreateUserHandler(client))
	app.OnRecordAfterUpdateSuccess("users").BindFunc(hooks.UpdateUserHandler(client))

	app.OnRecordAfterCreateSuccess("activitypub_actors").BindFunc(hooks.CreateActorHandler(client))
	app.OnRecordAfterUpdateSuccess("activitypub_actors").BindFunc(hooks.UpdateActorHandler(client))
	app.OnRecordDelete("activitypub_actors").BindFunc(hooks.HandOverContributedAssetsOnActorDelete())
	app.OnRecordDelete("activitypub_actors").BindFunc(hooks.CollectActorDeleteRecipientsHandler())
	app.OnRecordAfterDeleteSuccess("activitypub_actors").BindFunc(hooks.AnnounceActorDeleteHandler())
	app.OnRecordAfterDeleteSuccess("activitypub_actors").BindFunc(hooks.DeleteActorHandler(client))

	app.OnRecordAfterUpdateSuccess("tags").BindFunc(hooks.UpdateTagIndexHandler(client))
	app.OnRecordAfterUpdateSuccess("assets").BindFunc(hooks.ReindexTrailOnAssetChange(client))
	app.OnRecordAfterDeleteSuccess("assets").BindFunc(hooks.ReindexTrailOnAssetChange(client))
	assetLinkReindexHandler := hooks.ReindexTrailOnAssetLinkChange(client)
	app.OnRecordAfterCreateSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkReindexHandler)
	app.OnRecordAfterUpdateSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkReindexHandler)
	app.OnRecordAfterDeleteSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkReindexHandler)

	app.OnRecordCreateRequest("categories").BindFunc(hooks.ValidateCategoryHandler())
	app.OnRecordUpdateRequest("categories").BindFunc(hooks.ValidateCategoryHandler())
	app.OnRecordAfterCreateSuccess("categories").BindFunc(hooks.BackfillRemoteTrailCategoryHandler())
	app.OnRecordAfterUpdateSuccess("categories").BindFunc(hooks.BackfillRemoteTrailCategoryHandler())
	app.OnRecordCreateRequest("subcategories").BindFunc(hooks.ValidateSubcategoryHandler())
	app.OnRecordUpdateRequest("subcategories").BindFunc(hooks.ValidateSubcategoryHandler())
	app.OnRecordAfterCreateSuccess("subcategories").BindFunc(hooks.BackfillRemoteTrailSubcategoryHandler())
	app.OnRecordAfterUpdateSuccess("subcategories").BindFunc(hooks.BackfillRemoteTrailSubcategoryHandler())

	app.OnRecordCreateRequest("user_category_preferences").BindFunc(hooks.ValidateUserCategoryPreferenceHandler())
	app.OnRecordUpdateRequest("user_category_preferences").BindFunc(hooks.ValidateUserCategoryPreferenceHandler())
	app.OnRecordCreateRequest("user_subcategory_preferences").BindFunc(hooks.ValidateUserSubcategoryPreferenceHandler())
	app.OnRecordUpdateRequest("user_subcategory_preferences").BindFunc(hooks.ValidateUserSubcategoryPreferenceHandler())

	app.OnRecordCreateRequest("trails", "lists").BindFunc(hooks.PreserveLocalObjectSyncState())
	app.OnRecordUpdateRequest("trails", "lists").BindFunc(hooks.PreserveLocalObjectSyncState())
	app.OnRecordCreateRequest("trails").BindFunc(hooks.ValidateTrailSubcategoryHandler())
	app.OnRecordUpdateRequest("trails").BindFunc(hooks.ValidateTrailSubcategoryHandler())
	app.OnRecordCreate("trails").BindFunc(hooks.SetTrailCompletedAtHandler())
	app.OnRecordUpdate("trails").BindFunc(hooks.SetTrailCompletedAtHandler())
	app.OnRecordAfterCreateSuccess("trails").BindFunc(hooks.CreateTrailHandler(client, federationUpdates))
	app.OnRecordAfterUpdateSuccess("trails").BindFunc(hooks.UpdateTrailHandler(client, federationUpdates))
	app.OnRecordDelete("trails").BindFunc(hooks.CollectTrailDeleteRecipientsHandler())
	app.OnRecordAfterDeleteSuccess("trails").BindFunc(hooks.DeleteTrailHandler(client))

	app.OnRecordCreateRequest("comments", "summit_logs", "waypoints").BindFunc(hooks.PreserveLocalObjectSyncState("iri"))
	app.OnRecordUpdateRequest("comments", "summit_logs", "waypoints").BindFunc(hooks.PreserveLocalObjectSyncState("iri"))
	app.OnRecordCreateRequest("summit_logs").BindFunc(hooks.PreserveSummitLogFederationSuppression())
	app.OnRecordUpdateRequest("summit_logs").BindFunc(hooks.PreserveSummitLogFederationSuppression())
	app.OnRecordCreateRequest("summit_logs").BindFunc(hooks.CreateSummitLogHandler(client, federationUpdates))
	app.OnRecordUpdateRequest("summit_logs").BindFunc(hooks.UpdateSummitLogHandler(federationUpdates))
	app.OnRecordAfterDeleteSuccess("summit_logs").BindFunc(hooks.DeleteSummitLogHandler(client))
	assetLinkFederationHandler := hooks.FederateOnAssetLinkChange(federationUpdates)
	app.OnRecordAfterCreateSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkFederationHandler)
	app.OnRecordAfterUpdateSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkFederationHandler)
	app.OnRecordAfterDeleteSuccess("trail_assets", "waypoint_assets", "summit_log_assets").BindFunc(assetLinkFederationHandler)

	for _, collection := range []string{"trails", "summit_logs"} {
		app.OnRecordCreate(collection).BindFunc(hooks.RoutePlaceholderHandler())
		app.OnRecordUpdate(collection).BindFunc(hooks.RoutePlaceholderHandler())
	}

	for _, collection := range []string{"trail_assets", "summit_log_assets"} {
		app.OnRecordCreate(collection).BindFunc(hooks.RoutePlaceholderLinkHandler())
		app.OnRecordUpdate(collection).BindFunc(hooks.RoutePlaceholderLinkHandler())
		app.OnRecordDelete(collection).BindFunc(hooks.RoutePlaceholderLinkHandler())
	}

	app.OnRecordCreateRequest("waypoints").BindFunc(hooks.CreateWaypointHandler())

	app.OnRecordCreateRequest("comments").BindFunc(hooks.CreateCommentHandler())
	app.OnRecordUpdateRequest("comments").BindFunc(hooks.UpdateCommentHandler())
	app.OnRecordAfterDeleteSuccess("comments").BindFunc(hooks.DeleteCommentHandler(client))

	app.OnRecordCreateRequest("trail_share").BindFunc(hooks.CreateTrailShareHandler())
	app.OnRecordUpdateRequest("trail_share").BindFunc(hooks.UpdateShareHandler("trails", "trail"))
	app.OnRecordAfterCreateSuccess("trail_share").BindFunc(hooks.UpdateTrailShareIndexHandler(client))
	app.OnRecordAfterUpdateSuccess("trail_share").BindFunc(hooks.UpdateTrailShareIndexHandler(client))
	app.OnRecordAfterDeleteSuccess("trail_share").BindFunc(hooks.UpdateTrailShareIndexHandler(client))
	app.OnRecordUpdateRequest("trail_link_share").BindFunc(hooks.UpdateShareHandler("trails", "trail"))

	app.OnRecordAfterCreateSuccess("trail_like").BindFunc(hooks.CreateTrailLikeHandler(client))
	app.OnRecordAfterDeleteSuccess("trail_like").BindFunc(hooks.DeleteTrailLikeHandler(client))

	app.OnRecordAfterCreateSuccess("lists").BindFunc(hooks.CreateListHandler(client))
	app.OnRecordAfterUpdateSuccess("lists").BindFunc(hooks.UpdateListHandler(client))
	app.OnRecordDelete("lists").BindFunc(hooks.CollectListDeleteRecipientsHandler())
	app.OnRecordAfterDeleteSuccess("lists").BindFunc(hooks.DeleteListHandler(client))

	app.OnRecordCreateRequest("list_share").BindFunc(hooks.CreateListShareHandler())
	app.OnRecordUpdateRequest("list_share").BindFunc(hooks.UpdateShareHandler("lists", "list"))
	app.OnRecordAfterCreateSuccess("list_share").BindFunc(hooks.UpdateListShareIndexHandler(client))
	app.OnRecordAfterUpdateSuccess("list_share").BindFunc(hooks.UpdateListShareIndexHandler(client))
	app.OnRecordAfterDeleteSuccess("list_share").BindFunc(hooks.UpdateListShareIndexHandler(client))

	app.OnRecordCreateRequest("follows").BindFunc(hooks.CreateFollowHandler())
	app.OnRecordUpdateRequest("follows").BindFunc(hooks.UpdateFollowRequestHandler())
	app.OnRecordDeleteRequest("follows").BindFunc(hooks.DeleteFollowHandler())

	app.OnRecordAfterCreateSuccess("follows").BindFunc(hooks.InstanceFollowCreateHandler())
	app.OnRecordAfterUpdateSuccess("follows").BindFunc(hooks.InstanceFollowUpdateHandler())
	app.OnRecordAfterDeleteSuccess("follows").BindFunc(hooks.InstanceFollowDeleteHandler())

	app.OnRecordsListRequest("plugin_instances").BindFunc(hooks.ListPluginInstanceHandler())
	app.OnRecordViewRequest("plugin_instances").BindFunc(hooks.ViewPluginInstanceHandler())
	app.OnRecordCreate("plugin_instances").BindFunc(hooks.CreatePluginInstanceHandler())
	app.OnRecordAfterCreateSuccess("plugin_instances").BindFunc(hooks.CreateUpdatePluginInstanceSuccessHandler())
	app.OnRecordUpdate("plugin_instances").BindFunc(hooks.UpdatePluginInstanceHandler())
	app.OnRecordAfterUpdateSuccess("plugin_instances").BindFunc(hooks.CreateUpdatePluginInstanceSuccessHandler())

	app.OnRecordsListRequest("feed", "profile_feed").BindFunc(hooks.ListFeedHandler())

	app.OnRecordCreate("api_tokens").BindFunc(hooks.CreateAPITokenHandler())

	// Path-based referential integrity: region_archives/region_geometry rows
	// must reference an existing regions.path (there is no PocketBase relation
	// between them — the join is on the stable path natural key). Model hooks
	// (not *Request) so internal builder/geometry-fetch writes are covered too.
	app.OnRecordCreate("region_archives", "region_geometry").BindFunc(hooks.ValidateRegionPathReferenceHandler())
	app.OnRecordUpdate("region_archives", "region_geometry").BindFunc(hooks.ValidateRegionPathReferenceHandler())

	// Cache a leaf's boundary geometry as soon as it is enabled, from whichever
	// path did the enabling (admin picker, REST PATCH, collection editor). Runs
	// post-commit so ResolveGeometry reads back an enabled record and takes its
	// persist branch; the upstream fetch happens off the request goroutine.
	app.OnRecordAfterUpdateSuccess("regions").BindFunc(hooks.CacheGeometryOnEnableHandler(app))

	app.OnBackupCreate().BindFunc(hooks.ExcludeRegionArchivesFromBackupHandler())

	app.OnRecordValidate().BindFunc(util.SanitizeHTML())

	app.OnServe().BindFunc(onBeforeServeHandler(client, federationUpdates))
	app.OnServe().BindFunc(func(event *core.ServeEvent) error {
		ctx, cancel := context.WithCancel(context.Background())
		app.OnTerminate().BindFunc(func(event *core.TerminateEvent) error {
			cancel()
			return event.Next()
		})
		go func() {
			if err := migrations.RunPhotoMigrationCleanup(ctx, event.App); err != nil && ctx.Err() == nil {
				event.App.Logger().Warn("photo migration cleanup requires retry", "error", err)
			}
		}()
		return event.Next()
	})

	app.OnBootstrap().BindFunc(hooks.OnBootstrapHandler())
}

func setupCommands(app *pocketbase.PocketBase) {
	app.RootCmd.AddCommand(commands.Dedup(app))
	app.RootCmd.AddCommand(commands.SeedRegions())
}

func onBeforeServeHandler(client meilisearch.ServiceManager, federationUpdates *hooks.FederationUpdates) func(se *core.ServeEvent) error {
	return func(se *core.ServeEvent) error {
		registerRoutes(se, client, federationUpdates)
		registerCronJobs(se.App, client, federationUpdates)
		if err := initData(se.App, client); err != nil {
			se.App.Logger().Error(fmt.Sprintf("initData failed: %v", err))
		}

		// Startup GC: drop region_archives rows whose backing pmtiles files
		// have vanished from disk (manual deletion / wiped cache volume). Never
		// fatal — a failure here must not block serving.
		if err := regions.ReconcileArchives(se.App); err != nil {
			se.App.Logger().Warn("failed to reconcile region archives on startup", "error", err)
		}
		regions.WarnIfExtractorMissing(se.App)

		return se.Next()
	}

}

func registerRoutes(se *core.ServeEvent, client meilisearch.ServiceManager, federationUpdates *hooks.FederationUpdates) {
	se.Router.Bind(routes.RedactFederatedShareRequestLogs())
	se.Router.BindFunc(routes.ProjectAssetFileDownloadRecord)
	se.Router.BindFunc(routes.LegacyPhotoFileRedirect)
	se.Router.GET("/assets/trail-previews", routes.AssetTrailPreviews)
	routes.RegisterAssetUpload(se.Router)
	se.Router.DELETE("/assets/{id}", routes.AssetDelete)
	se.Router.GET("/assets/{id}/file", routes.AssetFile)
	se.Router.GET("/assets/{id}/owned-copy", routes.AssetOwnedCopy)

	se.Router.GET("/health", routes.Health)
	se.Router.GET("/trail/gpx-limit", routes.TrailGpxLimit)
	se.Router.PATCH("/trail/{id}/thumbnail", routes.SetTrailThumbnail)

	se.Router.POST("/auth/token", routes.AuthToken)
	se.Router.POST("/user/email", routes.UserEmailChange)
	se.Router.POST("/waypoint/cluster", routes.WaypointCluster)
	se.Router.POST("/tags/lookup", routes.TagLookup)
	se.Router.POST("/category-preferences/reorder", routes.CategoryPreferencesReorder)
	se.Router.POST("/subcategory-preferences/reorder", routes.SubcategoryPreferencesReorder)

	se.Router.POST("/trail-merge/suggest", routes.TrailMergeSuggest)
	se.Router.POST("/trail-merge", routes.TrailMerge(client, federationUpdates.EnqueueCreate))
	se.Router.POST("/federation/{kind}/{id}/save/{action}", routes.FederationSaveBatch(federationUpdates.BeginSave, federationUpdates.CompleteSave))

	se.Router.GET("/search/token", routes.SearchToken(client))
	routes.RegisterGeocoding(se)

	se.Router.GET("/plugins", routes.PluginSystemPluginsList)
	se.Router.POST("/plugins/trail-send", routes.PluginSystemTrailSend)
	se.Router.POST("/plugins/sync", routes.PluginSystemSync(client, federationUpdates.EnqueueCreate))
	se.Router.POST("/plugins/auth/validate", routes.PluginSystemSessionAuthValidate)
	se.Router.POST("/plugins/category-remap/preview", routes.PluginSystemCategoryRemapPreview)
	se.Router.POST("/plugins/category-remap/apply", routes.PluginSystemCategoryRemapApply)
	se.Router.POST("/plugins/oauth/start", routes.PluginSystemOAuthStart)
	se.Router.POST("/plugins/oauth/callback", routes.PluginSystemOAuthCallback)
	se.Router.POST("/plugins/oauth/revoke", routes.PluginSystemOAuthRevoke)

	se.Router.GET("/.well-known/nodeinfo", routes.NodeInfo)
	se.Router.GET("/.well-known/nodeinfo/2.1", routes.NodeInfo21)

	se.Router.POST("/activitypub/activity/process", routes.ActivitypubActivityProcess)
	se.Router.POST("/activitypub/instance/inbox", federation.NewInstanceInboxHandler(routes.ResolveInboxSender))
	se.Router.GET("/activitypub/actor", routes.ActivitypubActor)
	se.Router.GET("/activitypub/actor/{id}/{follow}", routes.ActivitypubActorFollow)
	se.Router.GET("/activitypub/trail/{id}", routes.ActivitypubTrail)
	se.Router.GET("/activitypub/comment/{id}", routes.ActivitypubComment)

	se.Router.GET("/remote/trail/{id}", routes.RemoteTrailGet)
	se.Router.GET("/remote/trail/{id}/comments", routes.RemoteTrailCommentsList)

	se.Router.GET("/remote/list/{id}", routes.RemoteListGet)

	se.Router.GET("/remote/profile/{handle}/follows", routes.RemoteProfileFollowsList)

	// Federation admin endpoints
	se.Router.POST("/federation/discover", routes.FederationDiscover)
	se.Router.POST("/federation/follow", routes.FederationFollow)
	se.Router.POST("/federation/approve/{id}", routes.FederationApprove)
	se.Router.POST("/federation/reject/{id}", routes.FederationReject)
	se.Router.POST("/federation/disconnect/{id}", routes.FederationDisconnect)
	se.Router.GET("/federation/peers", routes.FederationPeers)
	se.Router.GET("/federation/", routes.FederationDashboard)
	se.Router.GET("/federation/assets/{path...}", routes.FederationAssets())

	// Adds a "Federation" link to the PocketBase admin header (experimental
	// PocketBase API).
	se.UIExtensions = append(se.UIExtensions, core.UIExtension{
		Name: "wanderer-federation",
		FS:   routes.FederationExtFS(),
	})

	// Custom PocketBase admin extension: a standalone, superuser-gated page
	// at a distinct top-level path (NOT nested under /regions below, which
	// is bound to apis.RequireAuth() for any logged-in user). Auth is enforced
	// entirely by the page's own content: it reads the PocketBase
	// dashboard's own superuser JWT from localStorage and talks directly
	// to PocketBase's built-in collection REST API. regions is superuser-only;
	// any signed-in user can read region_geometry, but only superusers write it.
	se.Router.GET("/region-catalog/", routes.RegionsDashboard)

	// Destructive, admin-only: unlike the page above (which relies on the
	// PocketBase collection API's own superuser-only rules), this is a
	// custom Go route with no collection rules of its own, so it must
	// enforce superuser auth explicitly.
	se.Router.DELETE("/region-catalog/{id}/archive", routes.RegionArchiveDelete).Bind(apis.RequireSuperuserAuth())

	// "Sync now": manually trigger the same BuildAll pass the nightly cron
	// runs, plus a status check the admin page polls. Same superuser-only
	// posture as the delete route above, and for the same reason (custom Go
	// routes with no collection rules of their own).
	se.Router.POST("/region-catalog/sync", routes.RegionSyncStart).Bind(apis.RequireSuperuserAuth())
	se.Router.GET("/region-catalog/sync", routes.RegionSyncStatus).Bind(apis.RequireSuperuserAuth())

	se.UIExtensions = append(se.UIExtensions, core.UIExtension{
		Name: "wanderer-region-catalog",
		FS:   routes.RegionsExtFS(),
	})

	// /regions is an internal-only contract: the literal /api/v1 prefix
	// deviates from every other unprefixed custom Go route in this file. It
	// is reachable only from inside the docker network — a SvelteKit proxy
	// under the same public path forwards external requests to it
	// (web/src/routes/api/v1/regions/**). Auth is ENABLED: any logged-in user, for
	// both the catalog listing and the archive downloads.
	regionsGroup := se.Router.Group("/regions")
	regionsGroup.Bind(apis.RequireAuth())

	regionsGroup.GET("", routes.RegionsList)
	regionsGroup.GET("/{id}/download", routes.RegionArchiveDownload)
	regionsGroup.GET("/{id}/download-dem", routes.RegionArchiveDownloadDem)

	// Standalone, NOT a member of regionsGroup above: this route triggers
	// outbound third-party requests (CoMaps, via ResolveGeometry), so an
	// authenticated-user gate would make it both an open proxy and a way to
	// burn CoMaps' rate limit from outside. It lives under /regions
	// only for URL coherence with its siblings — not because it belongs to
	// the group's weaker RequireAuth() trust class. Mirrors the standalone
	// superuser-bound registrations above (RegionArchiveDelete,
	// RegionSyncStart, RegionSyncStatus).
	se.Router.GET("/regions/{id}/geometry", routes.RegionGeometryGet).Bind(apis.RequireSuperuserAuth())
}

func registerCronJobs(app core.App, client meilisearch.ServiceManager, federationUpdates *hooks.FederationUpdates) {
	schedule := os.Getenv("POCKETBASE_CRON_SYNC_SCHEDULE")
	if len(schedule) == 0 {
		schedule = "0 2 * * *"
	}

	app.Cron().MustAdd("plugin-sync", schedule, func() {
		if err := routes.PluginSystemSyncConfigured(context.Background(), app, client, federationUpdates.EnqueueCreate); err != nil {
			warning := fmt.Sprintf("Error syncing with WASM plugins: %v", err)
			fmt.Println(warning)
			app.Logger().Error(warning)
		}
	})

	app.Cron().MustAdd("region-archive-build", regions.CronSchedule(), func() {
		regions.BuildAll(app)
	})

	repairSchedule := os.Getenv("POCKETBASE_CRON_SEARCH_REPAIR_SCHEDULE")
	if len(repairSchedule) == 0 {
		repairSchedule = "0 4 * * *"
	}

	app.Cron().MustAdd("search-repair", repairSchedule, func() {
		runSearchRepair(app, client)
	})
}

func initData(app core.App, client meilisearch.ServiceManager) error {
	if err := initCategories(app); err != nil {
		app.Logger().Error(fmt.Sprintf("initCategories failed: %v", err))
	}
	if err := util.SeedDefaultSubcategories(app); err != nil {
		return err
	}
	initPlugins(app)
	initMeilisearchConfig(client)
	if err := federation.InitInstanceActor(app); err != nil {
		app.Logger().Error(fmt.Sprintf("Failed to initialize instance actor: %v", err))
	}
	go func() {
		backfilled := backfillPolylines(app)
		rebuilt, err := initMeilisearchDocuments(app, client)
		if err != nil {
			app.Logger().Error(fmt.Sprintf("Unable to initialize search documents: %v", err))
		}
		// The backfill saves without hooks, so its trails are reindexed here.
		if err := reindexSearchTrails(app, client, backfilled); err != nil {
			app.Logger().Error(fmt.Sprintf("Unable to reindex trails with backfilled polylines: %v", err))
		}
		if err := repairRebuiltSearchIndexes(app, client, rebuilt); err != nil {
			app.Logger().Error(fmt.Sprintf("Unable to repair rebuilt search indexes: %v", err))
		}
	}()
	return nil
}

func initPlugins(app core.App) {
	if err := routes.ResetInterruptedPluginSyncs(app); err != nil {
		app.Logger().Error(fmt.Sprintf("Error resetting interrupted plugin syncs: %v", err))
	}
	manager := pluginsystem.NewManager(app, "")
	if err := manager.SyncInstalledPlugins(context.Background()); err != nil {
		warning := fmt.Sprintf("Error discovering WASM plugins: %v", err)
		fmt.Println(warning)
		app.Logger().Error(warning)
	}
}

// backfillPolylines returns the ids of the trails it updated.
func backfillPolylines(app core.App) []string {
	const pageSize int64 = 100
	var lastID string
	var processed int
	var failed int
	var backfilled []string

	log.Printf("backfill polyline started")
	defer func() {
		log.Printf("backfill polyline completed: processed=%d failed=%d", processed, failed)
	}()

	for {
		trails := []*core.Record{}
		query := app.RecordQuery("trails").
			AndWhere(dbx.NewExp("(polyline IS NULL OR polyline = '') AND gpx != ''")).
			OrderBy("id ASC").
			Limit(pageSize)

		if lastID != "" {
			query = query.AndWhere(dbx.NewExp("id > {:lastID}", dbx.Params{"lastID": lastID}))
		}

		err := query.All(&trails)
		if err != nil {
			log.Printf("backfill polyline query failed after trail %q: %v", lastID, err)
			break
		}
		if len(trails) == 0 {
			break
		}
		for _, r := range trails {
			if err := util.SavePolyline(app, r); err != nil {
				failed++
				log.Printf("backfill polyline failed for trail %s (%q), gpx=%q: %v", r.Id, r.GetString("name"), r.GetString("gpx"), err)
			} else {
				processed++
				backfilled = append(backfilled, r.Id)
			}
			lastID = r.Id
		}
	}

	return backfilled
}

func initCategories(app core.App) error {
	query := app.RecordQuery("categories")
	records := []*core.Record{}

	if err := query.All(&records); err != nil {
		return err
	}
	collection, err := app.FindCollectionByNameOrId("categories")
	if err != nil {
		return err
	}

	if len(records) == 0 {
		for _, element := range util.DefaultCategoryNames() {
			record := core.NewRecord(collection)
			record.Set("name", element)
			record.Set("settings", map[string]any{
				"wp_merge_enabled": true,
				"wp_merge_radius":  50,
			})
			err := app.Save(record)
			if err != nil {
				return err
			}
		}
	}
	if err := util.PrepopulateDefaultCategoryTranslations(app); err != nil {
		return err
	}
	if err := util.PrepopulateDefaultCategoryIcons(app); err != nil {
		return err
	}
	return util.PrepopulateDefaultCategoryValhallaProfiles(app)
}

// searchIndexSettings are the settings of each search index.
func searchIndexSettings() map[string]meilisearch.Settings {
	return map[string]meilisearch.Settings{
		"trails": {
			Pagination:           &meilisearch.Pagination{MaxTotalHits: 1_000},
			SearchableAttributes: []string{"author_name", "name", "description", "location", "tags"},
			FilterableAttributes: []string{
				"id", "_geo", "author", "category_id", "subcategory_id",
				"is_federated", "completed", "date", "difficulty", "distance",
				"elevation_gain", "elevation_loss", "likes", "public", "shares",
				"tags", "min_lat", "max_lat", "min_lon", "max_lon", "bounding_box_diagonal",
			},
			SortableAttributes: []string{
				"author", "created", "date", "difficulty", "distance",
				"duration", "elevation_gain", "elevation_loss", "like_count", "name",
				"min_lat", "max_lat", "min_lon", "max_lon",
			},
			RankingRules: []string{"words", "typo", "proximity", "attribute", "sort", "exactness"},
		},
		"lists": {
			SearchableAttributes: []string{"*"},
			FilterableAttributes: []string{"author", "public", "shares"},
			SortableAttributes:   []string{"created", "name"},
			RankingRules:         []string{"words", "typo", "proximity", "attribute", "sort", "exactness"},
		},
		"actors": {
			SearchableAttributes: []string{"username", "preferred_username", "domain"},
			FilterableAttributes: []string{"id"},
			SortableAttributes:   []string{},
			RankingRules:         []string{"words", "typo", "proximity", "attribute", "sort", "exactness"},
		},
	}
}

func initMeilisearchConfig(client meilisearch.ServiceManager) {
	for indexName, settings := range searchIndexSettings() {
		if err := ensureSearchIndex(client, indexName, settings); err != nil {
			log.Printf("Failed to set up index [%s]: %v", indexName, err)
			continue
		}
		log.Printf("Settings synced for index [%s]", indexName)
	}
}

// searchIndexCreateTimeout bounds the wait for a new index, which queues
// behind every task Meilisearch already has, while the caller holds up the
// start or the nightly repair.
var searchIndexCreateTimeout = time.Minute

// ensureSearchIndex creates an index that does not exist, with id as its
// primary key, and applies its settings.
func ensureSearchIndex(client meilisearch.ServiceManager, indexName string, settings meilisearch.Settings) error {
	if _, err := client.GetIndex(indexName); err != nil {
		log.Printf("Index [%s] not found, creating it...", indexName)
		task, err := client.CreateIndex(&meilisearch.IndexConfig{
			Uid:        indexName,
			PrimaryKey: "id",
		})
		if err != nil {
			return fmt.Errorf("create index: %w", err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), searchIndexCreateTimeout)
		defer cancel()
		if _, err := client.WaitForTaskWithContext(ctx, task.TaskUID, 0); err != nil {
			return fmt.Errorf("wait for index creation: %w", err)
		}
	}

	if _, err := client.Index(indexName).UpdateSettings(&settings); err != nil {
		return fmt.Errorf("sync settings: %w", err)
	}
	return nil
}
