<script lang="ts">
    import { page } from "$app/state";
    import MetaTags from "#lib/components/base/meta_tags.svelte";
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import TrailInfoPanel from "#lib/components/trail/trail_info_panel.svelte";
    import type { Trail } from "#lib/models/trail.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { unblockUser } from "#lib/util/block_util.ts";
    import { getFileURL } from "#lib/util/file_util.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    // Identifies the record and its block state. The revealed trail is only valid
    // for the key it was fetched under, so navigating to another record, or an
    // unblock, drops it without any explicit reset.
    const recordKey = $derived(
        `${page.params.handle}/${data.trail?.id}/${!!data.block}`,
    );
    let reveal: { key: string; trail: Trail } | undefined = $state();
    const revealedTrail = $derived(
        reveal?.key === recordKey ? reveal.trail : undefined,
    );

    async function revealTrail() {
        const key = recordKey;
        const revealed = await trails_show(
            page.params.id!,
            page.params.handle,
            page.url.searchParams.get("share") ?? undefined,
            true,
            fetch,
            { showBlocked: data.trail!.author },
        );
        reveal = { key, trail: revealed };
    }

    async function unblock() {
        try {
            await unblockUser(data.block!, page.params.handle!);
        } catch {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-unblocking-user"),
            });
        }
    }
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
    {#key recordKey}
        <div
            class={data.block
                ? revealedTrail
                    ? "mx-4 mt-4"
                    : "mx-4 mt-16"
                : "contents"}
        >
            <BlockedGate
                blocked={!!data.block}
                acct={page.params.handle!}
                kind="trail"
                onunblock={unblock}
                onreveal={revealTrail}
                onhide={() => (reveal = undefined)}
            >
                <TrailInfoPanel
                    activeTab={parseInt(page.url.searchParams.get("t") ?? "0")}
                    initTrail={revealedTrail ?? data.trail}
                    showBlocked={revealedTrail?.author}
                    mode="overview"
                    handle={page.params.handle!}
                ></TrailInfoPanel>
            </BlockedGate>
        </div>
    {/key}
{/if}
