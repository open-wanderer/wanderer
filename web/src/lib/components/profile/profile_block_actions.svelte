<script lang="ts">
    import type { Block } from "#lib/models/block.ts";
    import type { Follow } from "#lib/models/follow.ts";
    import type { Profile } from "#lib/models/profile.ts";

    interface Props {
        profile: Profile;
        follow: Follow | null;
        block: Block | null;
        user?: { actor?: string } | null;
        isOwnProfile: boolean;
    }

    let { profile, follow, block, user, isOwnProfile }: Props = $props();
</script>
