<script lang="ts">
    import type { HomeDiscovery, Suggestion } from "#lib/stores/home_discovery_store.svelte.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { _ } from "svelte-i18n";
    import SideSection from "./side_section.svelte";
    import SkeletonRows from "./skeleton_rows.svelte";
    import PersonAvatar from "./person_avatar.svelte";

    interface Props {
        discovery: HomeDiscovery;
    }

    let { discovery }: Props = $props();

    let people = $derived(discovery.people);
    let pending: string | null = $state(null);

    async function follow(person: Suggestion) {
        pending = person.actor.id!;
        try {
            await discovery.follow(person);
        } catch (e) {
            console.error(e);
            show_toast({ type: "error", icon: "close", text: $_("error-following") });
        } finally {
            pending = null;
        }
    }

    function label(person: Suggestion) {
        if (person.follow === "accepted") {
            return $_("following");
        }
        if (person.follow === "pending") {
            return $_("follow-request-pending");
        }
        return $_("follow");
    }
</script>

{#if !people || people.length > 0}
    <SideSection id="people" title={$_("people-on-instance")} busy={!people}>
        {#if !people}
            <SkeletonRows thumb="round"></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each people ?? [] as person (person.actor.id)}
                <li class="side-row">
                    <a class="person" href="/profile/@{person.actor.preferred_username}">
                        <PersonAvatar actor={person.actor} size={32}></PersonAvatar>
                        <span class="side-row-text">
                            <span class="side-row-title">{person.actor.preferred_username}</span>
                            <span class="side-row-meta">
                                {$_("n-public-trails", { values: { n: person.publicTrails } })}
                            </span>
                        </span>
                    </a>
                    <button
                        class="follow"
                        type="button"
                        disabled={!!person.follow || pending === person.actor.id}
                        onclick={() => follow(person)}
                        >{label(person)}</button
                    >
                </li>
            {/each}
        </ul>
    </SideSection>
{/if}

<style>
    .person {
        display: flex;
        align-items: center;
        gap: 0.75rem;
        min-width: 0;
        flex: 1;
        color: inherit;
    }

    .follow {
        flex: none;
        min-height: 2.25rem;
        padding: 0 0.875rem;
        border: 1px solid var(--home-line);
        border-radius: 0.5rem;
        font-size: 0.8125rem;
        font-weight: 600;
        color: var(--home-text);
    }

    .follow:hover:not(:disabled) {
        background: var(--home-ghost-hover);
    }

    .follow:disabled {
        color: var(--home-fog);
        cursor: default;
    }
</style>
