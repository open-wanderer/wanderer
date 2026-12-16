<script lang="ts">
    import type { Actor } from "#lib/models/activitypub/actor.ts";

    interface Props {
        actor?: Pick<Actor, "icon" | "preferred_username"> | null;
        size?: number;
    }

    let { actor, size = 32 }: Props = $props();

    let initials = $derived(
        (actor?.preferred_username ?? "?").slice(0, 2).toUpperCase(),
    );
    let failed = $state(false);
</script>

{#if actor?.icon && !failed}
    <img
        class="person-avatar"
        style="width: {size}px; height: {size}px"
        src={actor.icon}
        alt=""
        loading="lazy"
        onerror={() => (failed = true)}
    />
{:else}
    <span
        class="person-avatar initials"
        style="width: {size}px; height: {size}px; font-size: {Math.max(11, size * 0.36)}px"
        aria-hidden="true">{initials}</span
    >
{/if}

<style>
    .person-avatar {
        flex: none;
        border-radius: 9999px;
        object-fit: cover;
        border: 1px solid var(--home-line);
    }

    .initials {
        display: inline-grid;
        place-items: center;
        background: var(--home-band);
        color: var(--home-text);
        font-weight: 600;
        letter-spacing: 0.02em;
    }
</style>
