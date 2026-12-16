package routes

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"math"
	"net/http"
	"pocketbase/federation"
	"pocketbase/util"
	"strconv"
	"sync"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

func RemoteProfileFollowsList(e *core.RequestEvent) error {
	handle := e.Request.PathValue("handle")
	if handle == "" {
		return e.BadRequestError("Missing required parameter 'handle'", nil)
	}
	// Resolving a remote page stores every listed actor, so anonymous
	// callers (crawlers) would fill activitypub_actors.
	if e.Auth == nil && federation.IsRemoteHandle(handle) {
		return e.UnauthorizedError("Unauthorized", nil)
	}

	followType := e.Request.URL.Query().Get("type")
	if followType != "following" {
		followType = "followers"
	}

	pageQuery := e.Request.URL.Query().Get("page")
	if pageQuery == "" {
		pageQuery = "1"
	}
	page, _ := strconv.Atoi(pageQuery)

	var userActor *core.Record
	if e.Auth != nil {
		var err error
		userActor, err = e.App.FindFirstRecordByData("activitypub_actors", "user", e.Auth.Id)
		// An account without an actor has no blocks; a failed lookup must not
		// fall through to the unfiltered list.
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return e.InternalServerError("Failed to load the viewer", err)
		}
	}

	ctx, err := util.GetSafeActorContext(e.Request, userActor)
	if err != nil {
		return err
	}

	// 1. Resolve Target Actor
	actor, err := federation.GetActorByHandle(e.App, ctx, handle, false)
	if err != nil {
		return e.NotFoundError("Actor not found", err)
	}

	if util.ActorHidden(actor) {
		// Nobody enumerates the followers of a suspended account, and its
		// server is not asked.
		return e.JSON(http.StatusOK, map[string]any{
			"page": page, "perPage": 10, "totalItems": 0, "totalPages": 0,
			"items": []*core.Record{}, "next": "",
		})
	}

	collectionIRI := actor.GetString(followType)
	if collectionIRI == "" {
		return e.BadRequestError(fmt.Sprintf("Actor has no %s collection", followType), nil)
	}

	// 2. Fetch the requested page, following the collection's own links
	// A cursor names the page directly and costs one remote request
	var collection *pub.OrderedCollectionPage
	if cursor := e.Request.URL.Query().Get("cursor"); cursor != "" {
		collection, err = federation.FetchCollectionCursor(e.App, ctx, collectionIRI, cursor)
	} else {
		collection, err = federation.FetchCollectionPage(e.App, ctx, collectionIRI, page)
	}
	if err != nil {
		if errors.Is(err, federation.ErrInvalidCursor) {
			return e.BadRequestError("Invalid cursor", err)
		}
		if errors.Is(err, util.ErrRateLimited) {
			return e.TooManyRequestsError("Too many requests", err)
		}
		return e.InternalServerError("Failed to fetch remote collection", err)
	}
	items := collection.OrderedItems
	totalItems := collection.TotalItems

	// 5. Resolve IRIs to Local Records
	timeoutCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()

	var wg sync.WaitGroup
	// Each goroutine fills the slot of its page position, so the result keeps
	// the order of the remote page regardless of which lookup finishes first.
	slots := make([]*core.Record, len(items))

	for i, item := range items {
		iri := item.GetLink().String()
		if iri == "" {
			continue
		}

		wg.Add(1)
		go func(slot int, actorIRI string) {
			defer wg.Done()

			// We use a channel to wrap the GetActorByIRI call
			// so we can respect the context timeout
			done := make(chan *core.Record, 1)
			go func() {
				// Exactly one value reaches done, also after a panic: the
				// outer goroutine waits on the request context, not on the
				// timeout, so a skipped send would hold the request open.
				var found *core.Record
				defer func() { done <- found }()
				defer recoverBackgroundSync(e.App, "activitypub_actors", actorIRI)
				// Pass false to sync to prevent deep recursion/heavy syncing if possible
				res, err := federation.GetActorByIRI(e.App, timeoutCtx, actorIRI, false)
				// An unreachable instance keeps its followers listed from the
				// stored copy, so the list matches the follower count.
				if err == nil || (errors.Is(err, federation.ErrActorUnreachable) && federation.CachedActorIdentityMatchesOrigin(res)) {
					found = res
				}
			}()

			select {
			case itemActor := <-done:
				slots[slot] = itemActor
			case <-ctx.Done():
				// Timeout reached for this specific resolution
				return
			}
		}(i, iri)
	}

	wg.Wait()

	// The viewer's blocked actors are left out of the page. A failing lookup
	// must not fall back to the unfiltered list.
	var blocked map[string]bool
	if userActor != nil {
		blockedIDs, err := util.BlockedActorIDs(e.App, userActor.Id)
		if err != nil {
			return e.InternalServerError("Failed to load blocks", err)
		}
		blocked = make(map[string]bool, len(blockedIDs))
		for _, id := range blockedIDs {
			blocked[id] = true
		}
	}
	resolvedItems := make([]*core.Record, 0, len(items))
	for _, itemActor := range slots {
		if itemActor != nil && !blocked[itemActor.Id] && !util.ActorHidden(itemActor) {
			resolvedItems = append(resolvedItems, itemActor)
		}
	}

	// 6. Pagination Metadata
	perPage := 10
	if len(items) > 0 {
		perPage = len(items)
	}

	return e.JSON(http.StatusOK, map[string]any{
		"page":       page,
		"perPage":    perPage,
		"totalItems": totalItems,
		"totalPages": math.Ceil(float64(totalItems) / float64(perPage)),
		"items":      resolvedItems,
		"next":       federation.CollectionNext(collectionIRI, collection, page),
	})
}
