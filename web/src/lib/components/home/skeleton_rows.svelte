<script lang="ts">
    interface Props {
        count?: number;
        /** "rect" for trail and list thumbnails, "round" for avatars. */
        thumb?: "rect" | "round";
    }

    let { count = 3, thumb = "rect" }: Props = $props();
</script>

<ul class="side-list" aria-hidden="true">
    {#each { length: count } as _}
        <li>
            <div class="side-row">
                <span class="skel skel-thumb" class:round={thumb === "round"}></span>
                <span class="side-row-text skel-text">
                    <span class="skel skel-line"></span>
                    <span class="skel skel-line short"></span>
                </span>
            </div>
        </li>
    {/each}
</ul>

<style>
    .skel-thumb {
        flex: none;
        width: 4rem;
        height: 2.75rem;
    }

    .skel.skel-thumb.round {
        width: 2rem;
        height: 2rem;
        border-radius: 9999px;
    }

    .skel-text {
        flex: 1;
        gap: 0.375rem;
    }

    .skel-line {
        height: 0.75rem;
        width: 75%;
    }

    .skel-line.short {
        width: 45%;
    }
</style>
