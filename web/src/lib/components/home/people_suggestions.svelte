<script lang="ts">
    import type { Actor } from "#lib/models/activitypub/actor.ts";
    import { follows_create } from "#lib/stores/follow_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";
    import SideSection from "./side_section.svelte";
    import SkeletonRows from "./skeleton_rows.svelte";
    import PersonAvatar from "./person_avatar.svelte";

    type Suggestion = { actor: Actor; publicTrails: number; followed?: boolean };

    let people: Suggestion[] = $state([]);
    let pending: string | null = $state(null);
    let loaded = $state(false);

    onMount(async () => {
        try {
            const r = await fetch("/api/v1/feed/people");
            if (r.ok) {
                people = await r.json();
            }
        } catch (e) {
            console.warn(e);
        } finally {
            loaded = true;
        }
    });

    async function follow(person: Suggestion) {
        pending = person.actor.id!;
        try {
            await follows_create(person.actor.id!);
            person.followed = true;
        } catch (e) {
            console.error(e);
            show_toast({ type: "error", icon: "close", text: $_("error-following") });
        } finally {
            pending = null;
        }
    }
</script>

{#if !loaded || people.length > 0}
    <SideSection id="people" title={$_("people-on-instance")} busy={!loaded}>
        {#if !loaded}
            <SkeletonRows thumb="round"></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each people as person (person.actor.id)}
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
                        disabled={person.followed || pending === person.actor.id}
                        onclick={() => follow(person)}
                        >{person.followed ? $_("following") : $_("follow")}</button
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
