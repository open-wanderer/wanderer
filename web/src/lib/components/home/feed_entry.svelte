<script lang="ts">
    import type { Actor } from "#lib/models/activitypub/actor.ts";
    import type { FeedItem } from "#lib/models/feed.ts";
    import type { List } from "#lib/models/list.ts";
    import type { SummitLog } from "#lib/models/summit_log.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import {
        displayCategoryName,
        displaySubcategoryLabel,
    } from "#lib/util/category_util.ts";
    import { coverFirst } from "#lib/util/feed_util.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatHTMLAsTextPreview,
        formatTimeHHMM,
        formatTimeSince,
    } from "#lib/util/format_util.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { _, locale } from "svelte-i18n";
    import TrailDropdown from "../trail/trail_dropdown.svelte";
    import PersonAvatar from "./person_avatar.svelte";
    import SideRow, { trailMeta, trailThumb } from "./side_row.svelte";

    interface Props {
        entry: FeedItem;
        ontraildelete?: (trailId: string) => void;
        ontrailupdate?: (trail: Trail) => void;
    }

    let { entry, ontraildelete, ontrailupdate }: Props = $props();

    let author = $derived(entry.expand.item.expand?.author as Actor | undefined);
    let handle = $derived(
        author ? `@${author.preferred_username}@${author.domain}` : "",
    );
    let since = $derived(formatTimeSince(new Date(entry.created)));

    let trail = $derived(entry.type === "trail" ? (entry.expand.item as Trail) : null);
    let list = $derived(entry.type === "list" ? (entry.expand.item as List) : null);
    let log = $derived(
        entry.type === "summit_log" ? (entry.expand.item as SummitLog) : null,
    );

    let photos = $derived(coverFirst(trail?.photos, trail?.thumbnail).slice(0, 3));

    let listText = $derived(formatHTMLAsTextPreview(list?.description, 160));
    let listPreview = $derived(list?.expand?.trails ?? []);
    let listMore = $derived(Math.max(0, (list?.trails?.length ?? 0) - listPreview.length));

    let logTrail = $derived(log?.expand?.trail);
    let logTrailAuthor = $derived(
        (logTrail?.expand as { author?: Actor } | undefined)?.author,
    );
    let logText = $derived(formatHTMLAsTextPreview(log?.text, 160));

    let href = $derived.by(() => {
        if (trail && author) {
            return `/trail/view/${handle}/${trail.id}`;
        }
        if (list && author) {
            return `/lists/${handle}/${list.id}`;
        }
        if (logTrail && logTrailAuthor) {
            return `/trail/view/@${logTrailAuthor.preferred_username}@${logTrailAuthor.domain}/${logTrail.id}`;
        }
        return undefined;
    });

    let category = $derived(trail?.expand?.category);
    let subcategory = $derived(trail?.expand?.subcategory);

    async function reloadTrail(updated?: Trail[]) {
        const id = trail?.id;
        if (!id) {
            return;
        }
        const fresh = updated?.find((t) => t.id === id);
        if (fresh) {
            ontrailupdate?.(fresh);
            return;
        }
        try {
            ontrailupdate?.(await trails_show(id));
        } catch (e) {
            console.warn(e);
        }
    }

    function trailHref(t: Trail) {
        const a = t.expand?.author as Actor | undefined;
        return a ? `/trail/view/@${a.preferred_username}@${a.domain}/${t.id}` : `/trail/view/${t.id}`;
    }

    function dateLabel(value?: string) {
        if (!value) {
            return "";
        }
        return new Date(value).toLocaleDateString($locale ?? undefined, {
            day: "numeric",
            month: "short",
        });
    }
</script>

<article class="entry" aria-label={trail?.name ?? list?.name ?? logTrail?.name}>
    <header class="entry-who">
        <a class="entry-person" href="/profile/{handle}">
            <PersonAvatar actor={author} size={32}></PersonAvatar>
            <span class="entry-name">{author?.preferred_username}</span>
        </a>
        <span class="entry-handle">{handle}</span>
        <span class="entry-verb">
            {#if trail}
                {$_("feed-shared-trail")}
            {:else if list}
                {$_("feed-created-list")}
            {:else}
                {$_("feed-logged-summit")}
            {/if}
        </span>
        <time class="entry-time" datetime={entry.created}>
            {$_(`n-${since.unit}-ago`, { values: { n: since.value } })}
        </time>
    </header>

    {#if trail}
        <div class="entry-card">
            <a class="entry-link" {href}>
                {#if photos.length > 0}
                <div class="entry-media">
                    {#each photos as photo}
                        {#if isVideoURL(photo)}
                            <!-- svelte-ignore a11y_media_has_caption -->
                            <video
                                class="entry-photo"
                                muted
                                playsinline
                                preload="metadata"
                                src={getFileURL({ collectionId: "trails", id: trail.id }, photo)}
                            ></video>
                        {:else}
                            <img
                                class="entry-photo"
                                loading="lazy"
                                alt=""
                                src={getFileURL({ collectionId: "trails", id: trail.id }, photo, "600x0")}
                            />
                        {/if}
                    {/each}
                </div>
                {/if}
                <div class="entry-body">
                    <h3 class="entry-title">{trail.name}</h3>
                    {#if trail.location || category}
                        <p class="entry-meta">
                            {trail.location}{#if trail.location && category}&ensp;·&ensp;{/if}{#if category}{displayCategoryName(category, $locale)}{#if subcategory}
                                    / {displaySubcategoryLabel(subcategory, $locale)}{/if}{/if}
                        </p>
                    {/if}
                    <p class="entry-stats">
                        <span><i class="fa fa-left-right" aria-hidden="true"></i>{formatDistance(trail.distance)}</span>
                        <span><i class="fa fa-arrow-trend-up" aria-hidden="true"></i>{formatElevation(trail.elevation_gain)}</span>
                        {#if trail.duration}
                            <span><i class="fa fa-clock" aria-hidden="true"></i>{formatTimeHHMM(trail.duration)}</span>
                        {/if}
                    </p>
                </div>
            </a>
            <footer class="entry-foot">
                <span>{#if trail.date}{dateLabel(trail.date)}{/if}</span>
                <TrailDropdown
                    trails={new Set<Trail>([trail])}
                    mode="overview"
                    onDelete={() => ontraildelete?.(trail.id!)}
                    onUpdate={reloadTrail}
                >
                    {#snippet toggle({ toggleMenu })}
                        <button
                            class="entry-more"
                            onclick={toggleMenu}
                            aria-label={$_("trail-actions")}
                            type="button"
                            ><i class="fa fa-ellipsis" aria-hidden="true"></i></button
                        >
                    {/snippet}
                </TrailDropdown>
            </footer>
        </div>
    {:else if list}
        <div class="entry-card entry-list">
            <a class="entry-slim" {href}>
                {#if list.avatar}
                    <img
                        class="entry-list-avatar"
                        loading="lazy"
                        alt=""
                        src={getFileURL({ collectionId: "lists", id: list.id }, list.avatar, "100x0")}
                    />
                {/if}
                <div>
                    <h3 class="entry-title small">{list.name}</h3>
                    <p class="entry-meta">
                        {list.trails?.length ?? 0}
                        {$_("trail", { values: { n: list.trails?.length ?? 0 } })}
                    </p>
                    {#if listText.text}
                        <p class="entry-text">{listText.text}{#if listText.truncated}…{/if}</p>
                    {/if}
                </div>
            </a>
            {#if listPreview.length > 0}
                <ul class="side-list entry-list-trails">
                    {#each listPreview as t (t.id)}
                        <li>
                            <SideRow href={trailHref(t)} title={t.name} meta={trailMeta(t)} image={trailThumb(t)}></SideRow>
                        </li>
                    {/each}
                </ul>
                {#if listMore > 0}
                    <a class="entry-list-more" {href}>{$_("feed-list-more", { values: { n: listMore } })}</a>
                {/if}
            {/if}
        </div>
    {:else if log}
        <a class="entry-card entry-slim" {href}>
            <div>
                <h3 class="entry-title small">{logTrail?.name ?? $_("summit-log", { values: { n: 1 } })}</h3>
                <p class="entry-meta">
                    {dateLabel(log.date)}{#if log.distance}&ensp;·&ensp;{formatDistance(log.distance)}{/if}{#if log.elevation_gain}&ensp;·&ensp;{formatElevation(log.elevation_gain)}{/if}
                </p>
                {#if logText.text}
                    <p class="entry-text">{logText.text}{#if logText.truncated}…{/if}</p>
                {/if}
            </div>
        </a>
    {/if}
</article>

<style>
    .entry {
        min-width: 0;
    }

    .entry-who {
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        column-gap: 0.5rem;
        row-gap: 0.125rem;
        margin-bottom: 0.625rem;
        font-size: 0.875rem;
        color: var(--home-fog);
    }

    .entry-person {
        display: inline-flex;
        align-items: center;
        gap: 0.625rem;
        color: var(--home-text);
    }

    .entry-name {
        font-weight: 600;
    }

    .entry-handle {
        overflow-wrap: anywhere;
    }

    .entry-verb {
        color: var(--home-text);
    }

    .entry-time {
        margin-left: auto;
        font-size: 0.8125rem;
        white-space: nowrap;
    }

    .entry-card {
        display: block;
        border: 1px solid var(--home-line);
        border-radius: 1rem;
        background: var(--home-surface);
        color: var(--home-text);
    }

    .entry-link {
        display: block;
        color: inherit;
    }

    .entry-link:focus-visible,
    .entry-slim:focus-visible,
    .entry-list-more:focus-visible {
        outline: 2px solid var(--home-text);
        outline-offset: 2px;
    }

    .entry-media {
        display: grid;
        grid-template-columns: 1.25fr 1fr 1fr;
        gap: 1px;
        height: 12rem;
        background: var(--home-line);
        overflow: hidden;
        border-radius: calc(1rem - 1px) calc(1rem - 1px) 0 0;
    }

    .entry-media:has(> :only-child) {
        grid-template-columns: 1fr;
        height: 16rem;
    }

    .entry-media:has(> :nth-child(2):last-child) {
        grid-template-columns: 1fr 1fr;
    }

    .entry-media > * {
        min-height: 0;
    }

    .entry-photo {
        width: 100%;
        height: 100%;
        object-fit: cover;
        display: block;
    }

    .entry-body {
        padding: 0.875rem 1.125rem 0.25rem;
    }

    .entry-title {
        font-size: 1.25rem;
        font-weight: 600;
        letter-spacing: -0.01em;
        line-height: 1.3;
        text-wrap: balance;
    }

    .entry-title.small {
        font-size: 1rem;
    }

    .entry-meta {
        color: var(--home-fog);
        font-size: 0.875rem;
        margin-top: 0.125rem;
    }

    .entry-stats {
        display: flex;
        flex-wrap: wrap;
        gap: 0.25rem 1.25rem;
        margin-top: 0.375rem;
        color: var(--home-fog);
        font-size: 0.875rem;
        font-variant-numeric: tabular-nums;
    }

    .entry-stats i {
        margin-right: 0.4rem;
    }

    .entry-foot {
        display: flex;
        justify-content: space-between;
        align-items: center;
        margin: 0.75rem 1.125rem 0;
        padding: 0.375rem 0;
        border-top: 1px solid var(--home-line);
        font-size: 0.8125rem;
        color: var(--home-fog);
    }

    .entry-more {
        width: 2.75rem;
        height: 2.75rem;
        margin-right: -0.75rem;
        border-radius: 0.5rem;
        color: var(--home-fog);
    }

    .entry-more:hover {
        color: var(--home-text);
        background: var(--home-ghost-hover);
    }

    .entry-slim {
        display: flex;
        align-items: center;
        gap: 0.875rem;
        padding: 0.875rem 1rem;
        border-radius: 0.5rem;
    }

    .entry-list {
        padding-bottom: 0.25rem;
    }

    .entry-list .entry-slim {
        align-items: flex-start;
    }

    .entry-list-trails {
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        column-gap: 1.5rem;
        margin: 0 1rem;
        border-top: 1px solid var(--home-line);
    }

    .entry-list-trails > li:last-child {
        border-bottom: none;
    }

    .entry-list-more {
        display: block;
        border-top: 1px solid var(--home-line);
        margin: 0 1rem;
        padding: 0.5rem 0;
        font-size: 0.8125rem;
        color: var(--home-fog);
    }

    .entry-list-more:hover {
        color: var(--home-text);
    }

    @media (min-width: 768px) {
        .entry-list-trails {
            grid-template-columns: repeat(2, minmax(0, 1fr));
        }

        .entry-list-trails > li:nth-last-child(2):nth-child(odd) {
            border-bottom: none;
        }
    }

    .entry-list-avatar {
        flex: none;
        width: 3.5rem;
        height: 3.5rem;
        border-radius: 0.375rem;
        object-fit: cover;
    }

    .entry-text {
        margin-top: 0.5rem;
        font-size: 0.875rem;
        max-width: 65ch;
    }

    @media (max-width: 640px) {
        .entry-media {
            grid-template-columns: 1fr 1fr;
            height: 10rem;
        }

        .entry-media > :nth-child(3) {
            display: none;
        }
    }
</style>
