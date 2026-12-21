<script lang="ts">
    import type { Block } from "#lib/models/block.ts";
    import type { ElevationCorrection } from "#lib/models/elevation.ts";
    import type { SummitLog } from "#lib/models/summit_log.ts";
    import { confirmBlock } from "#lib/stores/block_dialog_store.svelte.ts";
    import {
        elevation_correct,
        elevationAction,
        elevationErrorKey,
        elevationRecordState,
        terrain_available,
    } from "#lib/stores/elevation_store.ts";
    import { openReport } from "#lib/stores/report_dialog_store.svelte.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { unblockAuthor } from "#lib/util/block_util.ts";
    import { summitLogReportTarget } from "#lib/util/report_util.ts";

    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatHTMLAsText,
        formatTimeHHMM,
    } from "#lib/util/format_util.ts";
    import {
        displayCategoryName,
        displaySubcategoryLabel,
        displayTrailCategoryBadgeIcon,
        displayTrailCategoryIcon,
        trailCategoryKey,
    } from "#lib/util/category_util.ts";
    import { _, locale } from "svelte-i18n";
    import PhotoGallery from "../photo/photo_gallery.svelte";
    import Dropdown, { type DropdownItem } from "../base/dropdown.svelte";

    interface Props {
        log: SummitLog;
        handle: string;
        showCategory?: boolean;
        showTrail?: boolean;
        showRoute?: boolean;
        showAuthor?: boolean;
        showDescription?: boolean;
        showPhotos?: boolean;
        showMenu?: boolean;
        /** The actor the page revealed although the viewer blocked them. */
        blockedAuthor?: string;
        categoryColorMap?: Record<string, string>;
        ontext?: (summitLog: SummitLog) => void;
        onopen?: (summitLog: SummitLog) => void;
        ondelete?: (summitLog: SummitLog) => void;
        onedit?: (summitLog: SummitLog) => void;
        /** Runs after the author of this log was blocked from its menu; `opener` is the log's id. */
        onblocked?: (block: Block, opener: string) => void;
        onunblock?: () => void | Promise<void>;
        onelevationupdate?: (
            summitLog: SummitLog,
            correction: ElevationCorrection,
        ) => void;
    }

    let {
        log,
        handle,
        showCategory = false,
        showTrail = false,
        showRoute = false,
        showAuthor = false,
        showDescription = false,
        showPhotos = false,
        showMenu = false,
        blockedAuthor = undefined,
        categoryColorMap = {},
        onopen,
        ontext,
        ondelete,
        onedit,
        onblocked,
        onunblock,
        onelevationupdate,
    }: Props = $props();

    let gallery: PhotoGallery | undefined = $state();

    let imgSrc: string[] = $state([]);

    let triggerButton: HTMLButtonElement | undefined = $state();

    const subject = $derived(summitLogReportTarget(log));
    const isOwn = $derived(!!$currentUser && log.author === $currentUser.actor);
    const authorBlocked = $derived(!!blockedAuthor && blockedAuthor === subject?.authorId);

    let terrainAvailable = $state(false);
    let elevationLoading = $state(false);

    // Only the user's own logs can be corrected, and their author is local.
    const elevationDirection = $derived(
        isOwn && log.id
            ? elevationAction(elevationRecordState(log, true), terrainAvailable)
            : null,
    );

    const dropdownItems: DropdownItem[] = $derived(
        isOwn
            ? [
                  { text: $_("edit"), value: "edit" },
                  { text: $_("delete"), value: "delete" },
                  ...(elevationDirection !== null
                      ? [
                            {
                                text: $_(
                                    elevationDirection === "dem"
                                        ? "update-elevation-with-terrain-data"
                                        : "reset-elevation-data",
                                ),
                                value: "elevation",
                            },
                        ]
                      : []),
              ]
            : subject && $currentUser
              ? [
                    { text: $_("report-summit-log"), value: "report", icon: "flag" },
                    authorBlocked
                        ? { text: $_("unblock-user"), value: "unblock", icon: "unlock" }
                        : { text: $_("block-user"), value: "block", icon: "ban" },
                ]
              : [],
    );

    const afterBlock = $derived(
        onblocked && log.id ? (block: Block) => onblocked(block, log.id!) : undefined,
    );

    async function loadTerrainAvailable() {
        terrainAvailable = await terrain_available();
    }

    async function correctLogElevation() {
        const direction = elevationDirection;
        if (elevationLoading || direction === null || !log.id) {
            return;
        }

        elevationLoading = true;
        try {
            const result = await elevation_correct("summit_logs", log.id, direction);
            show_toast({
                type: "success",
                icon: "check",
                text: $_("elevation-updated"),
            });
            onelevationupdate?.(log, result);
        } catch (e) {
            console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: $_(elevationErrorKey(e)),
            });
        } finally {
            elevationLoading = false;
        }
    }
    let categoryIconColor = $derived(
        categoryColorMap[trailCategoryKey(log.expand?.trail)],
    );
    $effect(() => {
        if (log.photos?.length) {
            imgSrc = log.photos
                .filter((_, i) => i < 3)
                .reverse()
                .map((p) => getFileURL(log, p, "300x300"));
        } else {
            imgSrc = [];
        }
    });

    function openText() {
        ontext?.(log);
    }

    function openRoute() {
        onopen?.(log);
    }

    function colCount() {
        return [
            showCategory,
            showTrail,
            showAuthor,
            showRoute,
            showDescription,
            showPhotos,
            showMenu,
        ].reduce((b, v) => (v ? b + 1 : b), 5);
    }

    function handleDropdownClick(item: DropdownItem): void {
        if (item.value == "edit") {
            onedit?.(log);
        } else if (item.value == "delete") {
            ondelete?.(log);
        } else if (item.value == "elevation") {
            void correctLogElevation();
        } else if (item.value == "report" && subject) {
            openReport({
                ...subject,
                authorBlocked,
                onblocked: afterBlock,
                returnFocus: triggerButton,
            });
        } else if (item.value == "block" && subject) {
            confirmBlock({
                actorId: subject.authorId,
                acct: subject.acct,
                onblocked: afterBlock,
                returnFocus: triggerButton,
            });
        } else if (item.value == "unblock" && subject) {
            if (onunblock) {
                onunblock();
            } else {
                unblockAuthor(subject.authorId, subject.acct);
            }
        }
    }
</script>

<tr class="text-sm" data-log-id={log.id}>
    {#if showPhotos}
        <td>
            {#if imgSrc.length}
                <PhotoGallery
                    photos={log.photos.map((p) => getFileURL(log, p))}
                    bind:this={gallery}
                ></PhotoGallery>
                <button
                    class="relative w-16 aspect-square ml-2 mb-3 shrink-0"
                    type="button"
                    onclick={() => gallery?.openGallery()}
                >
                    {#each imgSrc as img, i}
                        {#if isVideoURL(img)}
                            <!-- svelte-ignore a11y_media_has_caption -->
                            <video
                                controls={false}
                                loop
                                class="absolute h-full w-full rounded-xl object-cover"
                                style="top: {4 * i}px; right: {4 *
                                    i}px; transform: rotate(-{i * 5}deg)"
                                onmouseenter={(e) => (e.target as any).play()}
                                onmouseleave={(e) => (e.target as any).pause()}
                                src={img}
                            ></video>
                        {:else}
                            <img
                                class="absolute h-full rounded-xl object-cover"
                                style="top: {4 * i}px; right: {4 *
                                    i}px; transform: rotate(-{i * 5}deg)"
                                src={img}
                                alt="waypoint"
                            />
                        {/if}
                    {/each}
                </button>
            {/if}
        </td>
    {/if}
    <td class:py-4={!log.gpx}
        >{new Date(log.date).toLocaleDateString(undefined, {
            month: "2-digit",
            day: "2-digit",
            year: "numeric",
            timeZone: "UTC",
        })}</td
    >
    <td class="whitespace-nowrap">
        {formatDistance(log.distance)}
    </td>

    <td class="whitespace-nowrap">
        {formatElevation(log.elevation_gain)}
    </td>
    <td class="whitespace-nowrap">
        {formatElevation(log.elevation_loss)}
    </td>
    <td class="whitespace-nowrap">
        {formatTimeHHMM(log.duration ? log.duration : undefined)}
    </td>
    {#if showCategory}
        <td>
            {#if log.expand?.trail?.expand?.category || log.expand?.trail?.category}
                <span
                    class="relative mr-3 inline-block w-4 text-center"
                    style:color={categoryIconColor}
                >
                    <i
                        class="fa {displayTrailCategoryIcon(log.expand.trail)}"
                    ></i>
                    {#if displayTrailCategoryBadgeIcon(log.expand.trail)}
                        <i
                            class="fa {displayTrailCategoryBadgeIcon(
                                log.expand.trail,
                            )} absolute -right-1 -top-1 text-[8px]"
                        ></i>
                    {/if}
                </span>{displayCategoryName(
                    log.expand.trail.expand?.category ?? {
                        name: log.expand.trail.category ?? "",
                    },
                    $locale,
                ) || "-"}
                {#if log.expand.trail.expand?.subcategory}
                    <span class="text-gray-500 whitespace-nowrap">
                        / {displaySubcategoryLabel(
                            log.expand.trail.expand.subcategory,
                            $locale,
                        )}
                    </span>
                {/if}
            {:else}
                -
            {/if}
        </td>
    {/if}
    {#if showTrail}
        <td>
            <a
                aria-label="Go to trail"
                class="btn-icon aspect-square"
                href="/trail/view/{handle}/{log.expand?.trail?.id ?? ''}"
                ><i class="fa fa-arrow-up-right-from-square px-[3px]"></i></a
            >
        </td>
    {/if}
    {#if showDescription}
        <td>
            {#if log.text}
                <button onclick={openText}
                    ><p
                        class="rounded-full bg-menu-item-background-hover hover:bg-menu-item-background-focus text-ellipsis max-w-28 whitespace-nowrap overflow-hidden px-3 py-1"
                    >
                        {formatHTMLAsText(log.text)}
                    </p></button
                >
            {/if}
        </td>
    {/if}
    {#if showAuthor && log.expand?.author}
        <td>
            <p
                class="tooltip flex justify-center"
                data-title="@{log.expand.author.preferred_username}{log.expand.author
                    .is_local
                    ? ''
                    : '@' + log.expand.author.domain}"
            >
                <a
                    href="/profile/@{log.expand.author.preferred_username?.toLowerCase()}{log
                        .expand.author.is_local
                        ? ''
                        : '@' + log.expand.author.domain}"
                >
                    <img
                        class="rounded-full w-7 aspect-square"
                        src={log.expand.author.icon ||
                            `https://api.dicebear.com/7.x/initials/svg?seed=${log.expand.author.preferred_username}&backgroundType=gradientLinear`}
                        alt="avatar"
                    />
                </a>
            </p>
        </td>
    {/if}
    {#if showRoute}
        <td>
            {#if log.gpx}
                <button
                    aria-label="Open route"
                    onclick={openRoute}
                    class="btn-icon"
                >
                    <i class="fa fa-map-location-dot px-[3px] text-xl"
                    ></i></button
                >
            {/if}
        </td>
    {/if}
    {#if showMenu}
        <td>
            {#if dropdownItems.length}
                <Dropdown
                    onchange={handleDropdownClick}
                    items={dropdownItems}
                    onmenuopen={isOwn ? loadTerrainAvailable : undefined}
                >
                    {#snippet children({ toggleMenu: openDropdown, isOpen })}
                        <button
                            aria-label={$_("more-actions")}
                            aria-haspopup="menu"
                            aria-expanded={isOpen}
                            class="btn-icon flex items-center justify-center"
                            type="button"
                            disabled={elevationLoading}
                            aria-busy={elevationLoading}
                            bind:this={triggerButton}
                            onclick={openDropdown}
                        >
                            <i
                                class="fa {elevationLoading
                                    ? 'fa-spinner fa-spin'
                                    : 'fa-ellipsis-vertical'}"
                            ></i>
                        </button>
                    {/snippet}
                </Dropdown>
            {/if}
        </td>
    {/if}
</tr>
<tr>
    <td colspan={colCount()}> <hr class="border-input-border" /> </td>
</tr>

<style>
    td {
        padding: 0.3rem 0.5rem;
    }
</style>
