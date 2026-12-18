<script lang="ts" module>
    import type { Trail } from "#lib/models/trail.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import { coverFirst } from "#lib/util/feed_util.ts";
    import { formatDistance, formatElevation } from "#lib/util/format_util.ts";

    /** A small image of file, or undefined for none or a video. */
    export function thumbURL(record: { collectionId?: string; id?: string }, file: string | undefined) {
        return file && !isVideoURL(file) ? getFileURL(record, file, "100x0") : undefined;
    }

    export function trailThumb(trail: Trail) {
        return thumbURL(trail, coverFirst(trail.photos, trail.thumbnail)[0]);
    }

    export function trailMeta(trail: Trail) {
        return `${formatDistance(trail.distance)} · ${formatElevation(trail.elevation_gain)}`;
    }
</script>

<script lang="ts">
    interface Props {
        href: string;
        title: string;
        meta: string;
        image?: string;
        /** Shown without an image: an empty frame, an icon in the frame, or nothing. */
        placeholder?: "frame" | "none" | { icon: string };
    }

    let { href, title, meta, image, placeholder = "frame" }: Props = $props();
</script>

<a class="side-row" {href}>
    {#if image}
        <img class="side-thumb" src={image} alt="" loading="lazy" />
    {:else if typeof placeholder === "object"}
        <span class="side-thumb side-thumb-icon" aria-hidden="true"><i class="fa {placeholder.icon}"></i></span>
    {:else if placeholder === "frame"}
        <span class="side-thumb" aria-hidden="true"></span>
    {/if}
    <span class="side-row-text">
        <span class="side-row-title">{title}</span>
        <span class="side-row-meta">{meta}</span>
    </span>
</a>

<style>
    .side-thumb {
        flex: none;
        width: 4rem;
        height: 2.75rem;
        border-radius: 0.25rem;
        object-fit: cover;
        background: var(--home-route-ground);
    }

    .side-thumb-icon {
        display: grid;
        place-items: center;
        color: var(--home-fog);
        font-size: 0.875rem;
    }
</style>
