<script lang="ts">
    import type { ActorSearchResult, AuthorSelection } from "#lib/models/activitypub/actor.ts";
    import { searchActors } from "#lib/stores/search_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { _ } from "svelte-i18n";
    import Search, { type SearchItem } from "./base/search.svelte";

    interface Props {
        label?: string;
        placeholder?: string;
        value?: string;
        includeSelf?: boolean;
        clearAfterSelect?: boolean;
        dismissOnEscape?: boolean;
        onclear?: () => void;
        onclick?: (item: SearchItem) => void;
    }

    let {
        label = "",
        placeholder,
        value = $bindable(""),
        includeSelf = true,
        clearAfterSelect = true,
        dismissOnEscape = false,
        onclear,
        onclick,
    }: Props = $props();

    let searchItems: SearchItem[] = $state([]);
    let searchRevision = 0;
    let shortcut = $derived(includeSelf && $currentUser?.actor && $currentUser.username
        ? {
            text: $_("author-me"),
            icon: "user-check",
            value: {
                id: $currentUser.actor,
                preferred_username: $currentUser.username.toLowerCase(),
                is_local: true,
            } satisfies AuthorSelection,
        }
        : undefined);

    async function updateActors(q: string) {
        const revision = ++searchRevision;
        if (!q.length) {
            searchItems = [];
            onclear?.();
            return;
        }
        try {
            const actors: ActorSearchResult[] = await searchActors(q, includeSelf);
            if (revision !== searchRevision || q !== value) return;
            searchItems = actors.map((a) => ({
                text: a.username,
                description: `@${a.preferred_username}${a.is_local ? "" : "@" + a.domain}`,
                value: a,
                icon: "user",
            }));
        } catch (e) {
            if (revision !== searchRevision || q !== value) return;
            console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: "Error during search",
            });
        }
    }

    function onClick(item: SearchItem) {
        searchRevision++;
        value = item.value.preferred_username ?? value;

        onclick?.(item);
        searchItems = [];
    }
</script>

<Search
    onupdate={updateActors}
    onclick={onClick}
    placeholder={placeholder ?? `${$_("username")}...`}
    items={searchItems}
    {shortcut}
    {clearAfterSelect}
    {dismissOnEscape}
    {label}
    ariaLabel={label || undefined}
    bind:value
>
    {#snippet prepend({ item })}
        <img
            class="rounded-full w-8 aspect-square mr-2"
            src={item.value.icon ||
                `https://api.dicebear.com/7.x/initials/svg?seed=${item.value.preferred_username}&backgroundType=gradientLinear`}
            alt="avatar"
        />
    {/snippet}
</Search>
