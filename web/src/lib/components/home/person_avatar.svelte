<script lang="ts">
    import type { Actor } from "#lib/models/activitypub/actor.ts";

    interface Props {
        actor?: Pick<Actor, "icon" | "preferred_username"> | null;
        size?: number;
    }

    let { actor, size = 32 }: Props = $props();

    let fallback = $derived(
        `https://api.dicebear.com/7.x/initials/svg?seed=${actor?.preferred_username ?? ""}&backgroundType=gradientLinear`,
    );
    let failed = $state(false);
</script>

<img
    class="person-avatar"
    style="width: {size}px; height: {size}px"
    src={actor?.icon && !failed ? actor.icon : fallback}
    alt=""
    loading="lazy"
    onerror={() => (failed = true)}
/>

<style>
    .person-avatar {
        flex: none;
        border-radius: 9999px;
        object-fit: cover;
        border: 1px solid var(--home-line);
    }
</style>
