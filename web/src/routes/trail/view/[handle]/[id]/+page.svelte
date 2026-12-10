<script lang="ts">
    import { page } from "$app/state";
    import MetaTags from "#lib/components/base/meta_tags.svelte";
    import TrailBlockGate from "#lib/components/trail/trail_block_gate.svelte";
    import TrailInfoPanel from "#lib/components/trail/trail_info_panel.svelte";
    import { getFileURL } from "#lib/util/file_util.ts";
    import { _ } from "svelte-i18n";

    let { data } = $props();
</script>

{#if data.trail}
    <MetaTags
        title={`${data.trail.name} | ${$_("trail", { values: { n: 1 } })} | wanderer`}
        openGraph={{
            title: data.trail.name,
            description: data.trail.description,
            url: page.url.origin + page.url.pathname,
            type: "article",
            article: {
                publishedTime: data.trail.created,
                modifiedTime: data.trail.updated,
                authors: [
                    `${page.url.origin}/profile/@${data.trail.expand?.author?.preferred_username ?? ""}`,
                ],
                tags: [...new Set(data.trail.expand?.tags?.map((t) => t.name) ?? [])],
            },
            images: data.trail.photos
                // Link previews can't show SVG, like the generated route image.
                .filter((p) => !p.endsWith(".svg"))
                .map((p) => ({
                    url: page.url.origin + getFileURL(data.trail, p),
                })),
        }}
    ></MetaTags>
    <TrailBlockGate
        trail={data.trail}
        block={data.block}
        handle={page.params.handle!}
        id={page.params.id!}
        share={page.url.searchParams.get("share") ?? undefined}
    >
        {#snippet children({ trail, showBlocked, onblocked, onunblock })}
            <TrailInfoPanel
                activeTab={parseInt(page.url.searchParams.get("t") ?? "0")}
                initTrail={trail}
                {showBlocked}
                {onblocked}
                {onunblock}
                mode="overview"
                handle={page.params.handle!}
            ></TrailInfoPanel>
        {/snippet}
    </TrailBlockGate>
{/if}
