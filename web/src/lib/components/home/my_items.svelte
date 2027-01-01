<script lang="ts">
    import type { List } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { lists_recent } from "#lib/stores/list_store.ts";
    import { trails_recent } from "#lib/stores/trail_store.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";
    import SideRow, { thumbURL, trailMeta, trailThumb } from "./side_row.svelte";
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

    onMount(() => {
        trails_recent(actor, SIZE).then(
            (items) => (trails = items),
            (e) => {
                console.warn(e);
                trails = [];
            },
        );
        lists_recent(actor, SIZE).then(
            (items) => (lists = items),
            (e) => {
                console.warn(e);
                lists = [];
            },
        );
    });

    let handle = $derived(`@${username.toLowerCase()}`);
</script>

{#if trails === null || trails.length > 0}
    <SideSection id="my-trails" title={$_("my-trails")} busy={trails === null}>
        {#if trails === null}
            <SkeletonRows></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each trails ?? [] as trail (trail.id)}
                <li>
                    <SideRow
                        href="/trail/view/{handle}/{trail.id}"
                        title={trail.name}
                        meta={trailMeta(trail)}
                        image={trailThumb(trail)}
                    ></SideRow>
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
                    <SideRow
                        href="/lists/{handle}/{list.id}"
                        title={list.name}
                        meta="{list.trails?.length ?? 0} {$_('trail', { values: { n: list.trails?.length ?? 0 } })}"
                        image={thumbURL(list, list.avatar)}
                        placeholder={{ icon: "fa-list-ul" }}
                    ></SideRow>
                </li>
            {/each}
        </ul>
        <a class="side-link" href="/profile/{handle}/lists">{$_("show-all")}</a>
    </SideSection>
{/if}
