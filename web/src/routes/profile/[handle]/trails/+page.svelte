<script lang="ts">
    import { page } from "$app/state";
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import TrailList from "#lib/components/trail/trail_list.svelte";
    import type { TrailFilter } from "#lib/models/trail.ts";
    import { profile_trails_index } from "#lib/stores/profile_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import {
        unblockFromProfileTab,
        useProfileReveal,
    } from "#lib/util/profile_blocked.ts";
    import { untrack } from "svelte";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    const setProfileRevealed = useProfileReveal();

    let loading = $state(true);

    let pagination = $state({
        page: untrack(() => data.trails.page),
        totalPages: untrack(() => data.trails.totalPages),
        items: 12,
    });

    let trails = $state(untrack(() => data.trails));

    let filter: TrailFilter = $state(untrack(() => data.filter));

    // While the blocked author's trails are shown, every request on this page
    // asks for them again, because the normal results leave them out.
    let isRevealed = $state(false);

    // Another profile, or a block that was added or removed, starts from the
    // loaded data again.
    const gateKey = $derived(`${data.profile.acct}|${!!data.block}`);
    $effect(() => {
        gateKey;
        untrack(() => {
            isRevealed = false;
            trails = data.trails;
            pagination.page = data.trails.page;
            pagination.totalPages = data.trails.totalPages;
        });
    });

    function handleFilterUpdate() {
        return paginate(pagination.page);
    }

    async function paginate(newPage: number, items: number = pagination.items) {
        loading = true;
        try {
            const response = await profile_trails_index(
                page.params.handle!,
                filter,
                newPage,
                items,
                fetch,
                isRevealed ? { showBlocked: data.actor.id } : undefined,
            );
            trails = response;
            pagination.page = response.page;
            pagination.totalPages = response.totalPages;
            pagination.items = items;
        } catch (e) {
            show_toast({
                icon: "close",
                text: "Error loading trails.",
                type: "error",
            });
        } finally {
            loading = false;
        }
    }

    async function reveal() {
        const response = await profile_trails_index(
            page.params.handle!,
            filter,
            1,
            pagination.items,
            fetch,
            { showBlocked: data.actor.id },
        );
        trails = response;
        pagination.page = response.page;
        pagination.totalPages = response.totalPages;
        isRevealed = true;
        setProfileRevealed(true);
    }

    function hide() {
        isRevealed = false;
        trails = data.trails;
        pagination.page = data.trails.page;
        pagination.totalPages = data.trails.totalPages;
        setProfileRevealed(false);
    }
</script>

<svelte:head>
    <title>{$_("profile")} | wanderer</title>
</svelte:head>
{#key data.profile.acct}
    <BlockedGate
        blocked={!!data.block}
        acct={data.profile.acct}
        kind="profile"
        onunblock={() => unblockFromProfileTab(data.block!, data.profile.acct)}
        onreveal={reveal}
        onhide={hide}
    >
        <TrailList
            bind:pagination
            {loading}
            fullWidthCards={true}
            bind:trails={trails.items}
            {filter}
            onupdate={handleFilterUpdate}
            onpagination={paginate}
        ></TrailList>
    </BlockedGate>
{/key}
