<script lang="ts">
    import type { List } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import { formatDistance, formatElevation } from "#lib/util/format_util.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";
    import SideSection from "./side_section.svelte";
    import SkeletonRows from "./skeleton_rows.svelte";

    interface Props {
        username: string;
        /** The actor id of the signed-in user. */
        actor: string;
    }

    let { username, actor }: Props = $props();

    const SIZE = 5;

    let trails: Trail[] | null = $state(null);
    let lists: List[] | null = $state(null);

    async function recent<T>(path: string): Promise<T[]> {
        const r = await fetch(
            `${path}?` +
                new URLSearchParams({
                    filter: `author="${actor.replace(/[^A-Za-z0-9]/g, "")}"`,
                    sort: "-created",
                    perPage: SIZE.toString(),
                }),
        );
        if (!r.ok) {
            throw new Error(`${path}: ${r.status}`);
        }
        return (await r.json()).items as T[];
    }

    onMount(() => {
        recent<Trail>("/api/v1/trail").then(
            (items) => (trails = items),
            (e) => {
                console.warn(e);
                trails = [];
            },
        );
        recent<List>("/api/v1/list").then(
            (items) => (lists = items),
            (e) => {
                console.warn(e);
                lists = [];
            },
        );
    });

    let handle = $derived(`@${username.toLowerCase()}`);

    function image(record: { collectionId?: string; id?: string }, file: string | undefined) {
        return file && !isVideoURL(file) ? getFileURL(record, file, "100x0") : undefined;
    }
</script>

{#if trails === null || trails.length > 0}
    <SideSection id="my-trails" title={$_("my-trails")} busy={trails === null}>
        {#if trails === null}
            <SkeletonRows></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each trails ?? [] as trail (trail.id)}
                <li>
                    <a class="side-row" href="/trail/view/{handle}/{trail.id}">
                        {#if image(trail, trail.photos?.[0])}
                            <img class="my-thumb" src={image(trail, trail.photos[0])} alt="" loading="lazy" />
                        {:else}
                            <span class="my-thumb" aria-hidden="true"></span>
                        {/if}
                        <span class="side-row-text">
                            <span class="side-row-title">{trail.name}</span>
                            <span class="side-row-meta">
                                {formatDistance(trail.distance)} · {formatElevation(trail.elevation_gain)}
                            </span>
                        </span>
                    </a>
                </li>
            {/each}
        </ul>
        <a class="side-link" href="/profile/{handle}/trails">{$_("show-all")}</a>
    </SideSection>
{/if}

{#if lists === null || lists.length > 0}
    <SideSection id="my-lists" title={$_("my-lists")} busy={lists === null}>
        {#if lists === null}
            <SkeletonRows></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each lists ?? [] as list (list.id)}
                <li>
                    <a class="side-row" href="/lists/{handle}/{list.id}">
                        {#if image(list, list.avatar)}
                            <img class="my-thumb" src={image(list, list.avatar)} alt="" loading="lazy" />
                        {:else}
                            <span class="my-thumb my-thumb-icon" aria-hidden="true"><i class="fa fa-list-ul"></i></span>
                        {/if}
                        <span class="side-row-text">
                            <span class="side-row-title">{list.name}</span>
                            <span class="side-row-meta">
                                {list.trails?.length ?? 0}
                                {$_("trail", { values: { n: list.trails?.length ?? 0 } })}
                            </span>
                        </span>
                    </a>
                </li>
            {/each}
        </ul>
        <a class="side-link" href="/lists">{$_("show-all")}</a>
    </SideSection>
{/if}

<style>
    .my-thumb {
        flex: none;
        width: 4rem;
        height: 2.75rem;
        border-radius: 0.25rem;
        object-fit: cover;
        background: var(--home-route-ground);
    }

    .my-thumb-icon {
        display: grid;
        place-items: center;
        color: var(--home-fog);
        font-size: 0.875rem;
    }
</style>
