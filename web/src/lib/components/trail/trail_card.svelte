<script lang="ts">
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import type { Trail } from "#lib/models/trail.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatTimeHHMM,
        trailDisplayDuration,
    } from "#lib/util/format_util.ts";
    import {
        displayCategoryName,
        displaySubcategoryLabel,
        displayTrailCategoryBadgeIcon,
        displayTrailCategoryIcon,
    } from "#lib/util/category_util.ts";
    import { _, locale } from "svelte-i18n";
    import Chip from "../base/chip.svelte";

    interface Props {
        trail: Trail;
        fullWidth?: boolean;
        selected: boolean;
        hovered: boolean;
    }

    let {
        trail,
        fullWidth = false,
        selected = false,
        hovered = false,
    }: Props = $props();

    // Without a photo, both placeholders render and CSS picks one by theme,
    // so the server-rendered markup matches the client in either theme.
    let thumbnail = $derived(
        (trail.photos ?? []).length
            ? getFileURL(
                  trail,
                  (trail.photos ?? []).at(trail.thumbnail ?? 0) ?? (trail.photos ?? [])[0],
                  "600x0",
              )
            : null,
    );

    let trailIsShared = $derived(
        (trail.expand?.trail_share_via_trail?.length ?? 0) > 0,
    );

    // expand and collapse the tags
    let expandedTags = $state(false);

    function toggleExpandTags(e: MouseEvent) {
        e.preventDefault();
        e.stopPropagation();
        expandedTags = !expandedTags;
    }

</script>

<div
    class="trail-card relative rounded-2xl border border-input-border min-w-72 h-[386px] bg-background {fullWidth
        ? ''
        : 'lg:w-72'} cursor-pointer flex flex-col"
    class:hovered
    class:bg-secondary-hover={selected}
    role="listitem"
>
    <div
        class="relative w-full basis-full max-h-48 overflow-hidden rounded-t-2xl"
    >
        {#if !thumbnail}
            <img
                loading="lazy"
                class="header-img w-full h-full dark:hidden"
                src={emptyStateTrailLight}
                alt=""
                aria-hidden="true"
            />
            <img
                loading="lazy"
                class="header-img w-full h-full hidden dark:block"
                src={emptyStateTrailDark}
                alt=""
                aria-hidden="true"
            />
        {:else if isVideoURL(thumbnail)}
            <!-- svelte-ignore a11y_media_has_caption -->
            <video
                class="header-img w-full h-full object-cover"
                autoplay
                loop
                src={thumbnail}
            ></video>
        {:else}
            <img
                loading="lazy"
                class="header-img w-full h-full"
                src={thumbnail}
                alt=""
            />
        {/if}
    </div>
    {#if (trail.public || trailIsShared) && $currentUser}
        <div
            class="flex absolute top-4 right-4 {trail.public && trailIsShared
                ? 'w-14'
                : 'w-8'} h-8 rounded-full items-center justify-center bg-background text-content"
        >
            {#if trail.public && $currentUser}
                <span
                    class="tooltip"
                    class:mr-2={trail.public && trailIsShared}
                    data-title={$_("public")}
                >
                    <i class="fa fa-globe"></i>
                </span>
            {/if}
            {#if trail.expand?.trail_share_via_trail?.length}
                <span class="tooltip" data-title={$_("shared")}>
                    <i class="fa fa-share-nodes"></i>
                </span>
            {/if}
        </div>
    {/if}
    {#if $currentUser && trail.like_count > 0}
        <div
            class="flex absolute items-center justify-center {trailIsShared ||
            trail.public
                ? 'top-14'
                : 'top-4'} right-4 bg-background w-8 h-8 rounded-full"
        >
            <span class="tooltip" data-title={$_("likes")}>
                <i class="fa fa-heart"></i>
            </span>
            <div
                class="absolute pointer-events-none left-5 -top-1 text-xs rounded-full bg-menu-background px-1 text-center"
            >
                {trail.like_count}
            </div>
        </div>
    {/if}
    <div class="p-4">
        <div>
            <h3 class="font-semibold text-lg line-clamp-2 wrap-anywhere">
                {trail.name}
            </h3>
            {#if trail.date}
                <p class="text-xs text-gray-500 dark:text-gray-400 mb-3">
                    {new Date(trail.date).toLocaleDateString(undefined, {
                        month: "long",
                        day: "2-digit",
                        year: "numeric",
                        timeZone: "UTC",
                    })}
                </p>
            {/if}
            {#if trail.expand?.author}
                <p class="text-xs text-gray-500 dark:text-gray-400 mb-3">
                    {$_("by")}
                    <img
                        class="rounded-full w-5 aspect-square mx-1 inline"
                        src={trail.expand.author.icon ||
                            `https://api.dicebear.com/7.x/initials/svg?seed=${trail.expand.author.preferred_username}&backgroundType=gradientLinear`}
                        alt="avatar"
                    />
                    {trail.expand.author.preferred_username}{trail.expand.author
                        .is_local
                        ? ""
                        : "@" + trail.expand.author.domain}
                </p>
            {/if}
            {#if trail.tags.length}
                <div class="flex flex-wrap gap-1 mb-3 items-center">
                    {#each expandedTags ? trail.tags : trail.tags.slice(0, 2) as t}
                        <Chip text={t} closable={false} primary={false}></Chip>
                    {/each}

                    {#if trail.tags.length > 2}
                        <button
                            onclick={toggleExpandTags}
                            class="text-sm text-gray-500 dark:text-gray-400 hover:underline focus:outline-none"
                            type="button"
                        >
                            {#if expandedTags}
                                {$_("show-less")}
                            {:else}
                                +{trail.tags.length - 2} {$_("more")}
                            {/if}
                        </button>
                    {/if}
                </div>
            {/if}
            <div class="flex gap-x-4 gap-y-1 text-base flex-wrap">
                {#if trail.expand?.category?.name || trail.category}
                    <p>
                        <span class="relative mr-3 inline-block w-4 text-center">
                            <i class="fa {displayTrailCategoryIcon(trail)}"></i>
                            {#if displayTrailCategoryBadgeIcon(trail)}
                                <i
                                    class="fa {displayTrailCategoryBadgeIcon(
                                        trail,
                                    )} absolute -right-1 -top-1 text-[8px]"
                                ></i>
                            {/if}
                        </span>{displayCategoryName(
                            trail.expand?.category ?? { name: trail.category ?? "" },
                            $locale,
                        ) || "-"}
                        {#if trail.expand?.subcategory}
                            <span class="text-gray-500 dark:text-gray-400">
                                / {displaySubcategoryLabel(
                                    trail.expand.subcategory,
                                    $locale,
                                )}
                            </span>
                        {/if}
                    </p>
                {/if}
                {#if trail.location}
                    <p>
                        <i class="fa fa-location-dot mr-3"></i>{trail.location}
                    </p>
                {/if}
                {#if trail.difficulty}
                    <p class="whitespace-nowrap">
                        <i class="fa fa-gauge mr-3"></i>{$_(trail.difficulty)}
                    </p>
                {/if}
            </div>
        </div>
        <div
            class="grid grid-cols-2 mt-2 gap-1 text-sm text-gray-500 dark:text-gray-400 whitespace-nowrap"
        >
            <span
                ><i class="fa fa-left-right mr-2"></i>{formatDistance(
                    trail.distance,
                )}</span
            >
            <span
                ><i class="fa fa-clock mr-2"></i>{formatTimeHHMM(
                    trailDisplayDuration(trail),
                )}</span
            >
            <span
                ><i class="fa fa-arrow-trend-up mr-2"></i>{formatElevation(
                    trail.elevation_gain,
                )}</span
            >
            <span
                ><i class="fa fa-arrow-trend-down mr-2"></i>{formatElevation(
                    trail.elevation_loss,
                )}</span
            >
        </div>
    </div>
</div>

<style>
    .trail-card .header-img {
        object-fit: cover;
        transition: 0.25s ease;
    }

    @media (hover: hover) {
        .trail-card:hover .header-img,
        .trail-card.hovered .header-img {
            scale: 1.075;
        }
    }
</style>
