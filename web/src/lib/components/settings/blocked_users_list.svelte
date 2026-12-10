<script lang="ts">
    import Button from "#lib/components/base/button.svelte";
    import type { Actor } from "#lib/models/activitypub/actor.ts";
    import type { Block } from "#lib/models/block.ts";
    import { blocks_index } from "#lib/stores/block_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { unblockUser } from "#lib/util/block_util.ts";
    import type { ListResult } from "pocketbase";
    import { tick, untrack } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        initial: ListResult<Block> | null;
        error?: boolean;
    }

    let { initial, error = false }: Props = $props();

    const PAGE_SIZE = 20;

    let loaded: Block[] = $state.raw(untrack(() => initial?.items ?? []));
    // The next page continues after the last row ever loaded, not by page number,
    // so it stays valid when that row has since been unblocked or is not rendered.
    let cursor: Block | undefined = $state.raw(untrack(() => initial?.items.at(-1)));
    let hasMore = $state(untrack(() => (initial?.totalPages ?? 1) > 1));
    let loadingMore = $state(false);
    let unblocking: string[] = $state([]);

    let root: HTMLElement | undefined = $state();
    let heading: HTMLHeadingElement | undefined = $state();

    function acctOf(actor: Actor) {
        return `@${actor.preferred_username}${!actor.is_local && actor.domain ? "@" + actor.domain : ""}`;
    }

    // A row without a resolvable actor has nothing to show or to link to.
    function shown(block: Block): block is Block & { expand: { blocked: Actor } } {
        return !!block.expand?.blocked?.preferred_username;
    }

    const rows = $derived(loaded.filter(shown));

    function avatar(actor: Actor) {
        return (
            actor.icon ||
            `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(actor.preferred_username)}&backgroundType=gradientLinear`
        );
    }

    function blockedOn(created?: string) {
        if (!created) return "";
        const date = new Date(created.replace(" ", "T"));
        if (isNaN(date.getTime())) return "";
        return date.toLocaleDateString(undefined, {
            month: "2-digit",
            day: "2-digit",
            year: "numeric",
        });
    }

    const byId = (id: string) => root?.querySelector<HTMLElement>(`[id="${id}"]`);

    async function loadMore() {
        if (loadingMore || !cursor) return;
        loadingMore = true;
        let firstNew: Block | undefined;
        try {
            const next = await blocks_index(PAGE_SIZE, fetch, cursor);
            loaded = [...loaded, ...next.items];
            cursor = next.items.at(-1) ?? cursor;
            hasMore = next.totalPages > 1 && next.items.length > 0;
            firstNew = next.items.find(shown);
        } catch {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-loading-blocked-users"),
            });
        } finally {
            loadingMore = false;
        }

        // The button is disabled while loading, which drops focus from it.
        await tick();
        if (hasMore) {
            root?.querySelector<HTMLElement>("[data-load-more] button")?.focus();
        } else if (firstNew) {
            byId(`blocked-user-link-${firstNew.id}`)?.focus();
        }
    }

    async function unblock(block: Block & { expand: { blocked: Actor } }) {
        const id = block.id!;
        if (unblocking.includes(id)) return;

        const index = rows.findIndex((row) => row.id === id);
        const neighbour = rows[index + 1] ?? rows[index - 1];

        unblocking = [...unblocking, id];
        try {
            await unblockUser(block, acctOf(block.expand.blocked), { refresh: false });
        } catch {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-unblocking-user"),
            });
            return;
        } finally {
            unblocking = unblocking.filter((candidate) => candidate !== id);
        }

        loaded = loaded.filter((row) => row.id !== id);
        await tick();
        if (neighbour) {
            byId(`unblock-user-${neighbour.id}`)?.focus();
        } else {
            heading?.focus();
        }
    }
</script>

<section bind:this={root}>
    <h4 class="text-xl font-semibold mt-12 mb-4" tabindex="-1" bind:this={heading}>
        {$_("blocked-users")}
    </h4>
    <p class="text-sm text-gray-500 dark:text-gray-400 mb-6">
        {$_("blocked-users-description")}
    </p>

    {#if error}
        <p class="text-sm" role="alert">{$_("error-loading-blocked-users")}</p>
    {:else}
        {#if rows.length > 0}
            <ul class="border border-input-border rounded-xl divide-y divide-input-border">
                {#each rows as row (row.id)}
                    {@const actor = row.expand.blocked}
                    {@const acct = acctOf(actor)}
                    {@const date = blockedOn(row.created)}
                    <li class="flex flex-wrap sm:flex-nowrap items-center gap-x-4 gap-y-3 px-4 py-4">
                        <img
                            class="w-10 aspect-square rounded-full shrink-0"
                            src={avatar(actor)}
                            alt=""
                        />
                        <div class="min-w-0 flex-1 basis-[calc(100%-3.5rem)] sm:basis-0">
                            <a
                                id="blocked-user-link-{row.id}"
                                class="font-semibold underline-offset-4 hover:underline focus-visible:ring-4 ring-input-ring rounded-md"
                                href="/profile/{acct}"
                            >
                                {actor.username || acct}
                            </a>
                            <p class="text-sm text-gray-500 dark:text-gray-400 break-all">
                                {acct}
                            </p>
                            {#if date}
                                <p class="text-sm text-gray-500 dark:text-gray-400">
                                    {$_("blocked-on", { values: { date } })}
                                </p>
                            {/if}
                        </div>
                        <Button
                            secondary
                            id="unblock-user-{row.id}"
                            extraClasses="shrink-0 min-h-10 ml-14 sm:ml-0"
                            ariaLabel={$_("unblock-user-label", { values: { acct } })}
                            loading={unblocking.includes(row.id!)}
                            onclick={() => unblock(row)}
                        >
                            {$_("unblock-user")}
                        </Button>
                    </li>
                {/each}
            </ul>
        {:else if !hasMore}
            <div>
                <p class="font-semibold">{$_("blocked-users-empty")}</p>
                <p class="text-sm text-gray-500 dark:text-gray-400">
                    {$_("blocked-users-empty-hint")}
                </p>
            </div>
        {/if}

        {#if hasMore}
            <div class="mt-4" data-load-more>
                <Button secondary extraClasses="min-h-10" loading={loadingMore} onclick={loadMore}>
                    {$_("load-more-users")}
                </Button>
            </div>
        {/if}
    {/if}
</section>
