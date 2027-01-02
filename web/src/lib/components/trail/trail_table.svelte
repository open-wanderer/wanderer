<script lang="ts">
    import { goto } from "$app/navigation";
    import type { Trail, TrailFilter } from "#lib/models/trail.ts";
    import {
        formatDistance,
        formatElevation,
        formatTimeHHMM,
        trailDisplayDuration,
    } from "#lib/util/format_util.ts";
    import { _, locale } from "svelte-i18n";
    import { displayCategoryName, displayCategoryIcon } from "#lib/util/category_util.ts";
    import TrailTableDetail from "./trail_table_detail.svelte";
    import type { SelectItem } from "../base/select.svelte";
    import ShareInfo from "../share_info.svelte";
    import TrailTableScroll from "./trail_table_scroll.svelte";
    import TrailColumnResize from "./trail_column_resize.svelte";
    import {
        clampWidth, renderedWidths, selectionWidth, timeHint, trailColumns, defaultColumns,
        type ColumnId, type ColumnWidths, type TrailColumn,
    } from "#lib/models/trail_table.ts";

    interface Props {
        pageScroll?: boolean;
        columns?: readonly TrailColumn[];
        widths?: ColumnWidths;
        onwidths?: (next: ColumnWidths) => void;
        tableHeader?: SelectItem[];
        trails?: Trail[] | null;
        selection: Set<Trail> | undefined;
        filter?: TrailFilter | null;
        items: number;
        onsort?: (value: any) => void;
        onTrailSelect?: (value: any) => void;
        trailHref?: (trail: Trail) => string;
        onhover?: (trail?: Trail) => void;
    }

    let {
        pageScroll = false,
        columns = defaultColumns,
        widths = {},
        onwidths,
        tableHeader: compactHeader = [],
        trails = null,
        selection,
        filter = null,
        items,
        onsort,
        onTrailSelect: onselect,
        trailHref,
        onhover,
    }: Props = $props();

    let element: HTMLTableElement;
    let available = $state(0);
    let preview = $state<ColumnWidths>({});
    // Apply drag previews after distributing space so the grabbed edge follows the pointer.
    const settled = $derived(renderedWidths(widths, available, columns));
    const sizes = $derived(columns.map(({ id }, index) => preview[id] ?? settled[index]));
    const nameLimit = $derived(Math.max(settled[0], Math.min(trailColumns[0].max, Math.floor(available * .45))));
    const nameFill = $derived(available - settled.slice(1).reduce((sum, width) => sum + width, selectionWidth));
    const total = $derived(sizes.reduce((a, b) => a + b, selectionWidth));
    const tableHeader = $derived(pageScroll
        ? columns.map(column => ({ value: column.id, text: $_(column.label) }))
        : compactHeader);
    const dataColumns = $derived(tableHeader.slice(1));
    const showAuthor = $derived(pageScroll && columns.some(column => column.id === "author"));
    const showVisibility = $derived(pageScroll && columns.some(column => column.id === "visibility"));

    function authorName(trail: Trail) {
        const actor = trail.expand?.author;
        if (!actor?.preferred_username) return "";
        const domain = actor.is_local ? "" : actor.domain || trail.domain;
        return `@${actor.preferred_username}${domain ? `@${domain}` : ""}`;
    }

    function tagNames(trail: Trail) {
        return (trail.expand?.tags?.map(tag => tag.name) ?? trail.expand?.searchLabels?.tags ?? []).filter(Boolean);
    }

    function cellText(trail: Trail, id: Exclude<ColumnId, "name">) {
        switch (id) {
            case "distance": return formatDistance(trail.distance ?? undefined);
            case "duration": return formatTimeHHMM(trailDisplayDuration(trail));
            case "moving_duration": return (trail.moving_duration ?? 0) > 0 ? formatTimeHHMM(trail.moving_duration) : "";
            case "elapsed_duration": return formatTimeHHMM(trail.duration);
            case "difficulty": return trail.difficulty ? $_(trail.difficulty) : "";
            case "elevation_gain":
            case "elevation_loss": return formatElevation(trail[id] ?? undefined);
            case "category":
            case "subcategory": return displayCategoryName(trail.expand?.[id], $locale) || trail.expand?.searchLabels?.[id] || "";
            case "author": return authorName(trail);
            case "location": return trail.location ?? "";
            case "completed": return trail.completed == null ? "" : $_(trail.completed ? "completed" : "not-completed");
            case "tags":
            case "visibility": return "";
            case "like_count": return String(trail.like_count ?? "");
            case "date":
            case "created": {
                const date = trail[id];
                if (!date || (pageScroll && date.startsWith("0001-01-01"))) return "";
                return new Date(date).toLocaleDateString(undefined, {
                    month: "2-digit", day: "2-digit", year: "numeric", timeZone: "UTC",
                });
            }
        }
    }

    function resize(id: ColumnId, width?: number, commit = false) {
        preview = width !== undefined && !commit ? { [id]: width } : {};
        if (commit && width !== undefined) {
            if (id === "name" && width > trailColumns[0].max) return;
            onwidths?.({ ...widths, [id]: width });
        }
    }

    export function fitColumns(only?: ColumnId) {
        if (!pageScroll || !trails?.length) return;
        // Let the browser measure the loaded cells, including localized text,
        // icons and padding, in one layout pass. Restore the scroll offset if
        // the intrinsic table was narrower than the current viewport.
        const viewport = element.parentElement!;
        const left = viewport.scrollLeft;
        const next = { ...widths };
        element.classList.add("measuring");
        try {
            const cells = element.tHead!.rows[0].cells;
            columns.forEach((column, i) => {
                if (!only || column.id === only) {
                    next[column.id] = clampWidth(column, Math.ceil(cells[i + 1].getBoundingClientRect().width));
                }
            });
        } finally {
            element.classList.remove("measuring");
            viewport.scrollLeft = left;
        }
        onwidths?.(next);
    }

    function getColumnWidth(columnValue: string): string {
        if (pageScroll) return "";
        switch (columnValue) {
            case "select":
                return "w-[2%]";
            case "name":
                return "w-[25%]";
            case "distance":
                return "w-[15%]";
            case "duration":
            case "difficulty":
                return "w-[11%]";
            case "elevation_gain":
                return "w-[5%] min-w-24";
            case "created":
            case "date":
                return "w-[5%]";
            default:
                return "";
        }
    }

    function setSelectedTrail(e: Event, trail: Trail) {
        e.stopPropagation();

        if (trail !== undefined) {
            if (onselect !== undefined) {
                onselect(trail);
            } else {
                console.error("undefined event handler");
            }
        }
    }

    function setSelectedAllTrails(e: Event) {
        onselect?.(undefined);
    }

    function isSelected(trail: Trail): boolean {
        if (selection === undefined) {
            return false;
        }

        if (trail !== undefined) {
            for (const strail of selection) {
                if (strail !== undefined && strail.id === trail.id) return true;
            }
        }

        return false;
    }

    function allSelected(): boolean {
        if (
            selection === undefined ||
            trails === undefined ||
            trails === null
        ) {
            return false;
        }

        return selection.size === trails.length;
    }

    function handleTrailClick(trail: Trail) {
        if (selection && selection.size > 0) {
            onselect?.(trail);
        } else {
            goto(
                trailHref?.(trail) ?? `/trail/view/@${trail.author}${trail.domain ? `@${trail.domain}` : ""}/${trail.id}`,
            );
        }
    }
</script>

{#if pageScroll}
    <TrailTableScroll bind:available pinnedWidth={selectionWidth + sizes[0]}>{@render table()}</TrailTableScroll>
{:else}
    <div class="table-container w-full border border-input-border rounded-xl overflow-x-auto overflow-y-clip">
        {@render table()}
    </div>
{/if}

{#snippet table()}
    <table bind:this={element} class="w-full" style:--selection-width="{selectionWidth}px"
        style:width={pageScroll ? `${total}px` : undefined}>
        {#if pageScroll}
            <colgroup>
                <col style="width: var(--selection-width)" />
                {#each sizes as width}<col style:width="{width}px" />{/each}
            </colgroup>
        {/if}
        <thead>
            <tr class="bg-secondary-hover">
                <th
                    class="p-4 text-left text-sm font-medium {getColumnWidth(
                        'select',
                    )}"
                >
                    <div class="flex items-center">
                        <input
                            aria-label={$_("trail-results-select-loaded")}
                            type="checkbox"
                            class="w-4 h-4 bg-input-background accent-primary border-input-border focus:ring-input-ring focus:ring-2"
                            onclick={setSelectedAllTrails}
                            checked={allSelected()}
                        />
                    </div>
                </th>
                {#each tableHeader as column, index (column.value)}
                    {const sortable = $derived(!pageScroll || columns[index].sortable)}
                    {const hint = $derived(pageScroll && timeHint(columns[index].id))}
                    <th
                        aria-sort={sortable && filter?.sort === column.value ? (filter?.sortOrder === "-" ? "descending" : "ascending") : undefined}
                        class="relative text-left text-sm font-medium {pageScroll ? 'resizable' : ''} {getColumnWidth(
                            column.value,
                        )}"
                    >
                        {#if sortable}
                            <button type="button" disabled={!onsort} onclick={() => onsort?.(column.value)}
                                class="flex items-center gap-1 whitespace-nowrap w-full p-4"
                                title={hint ? $_(hint) : column.text} aria-label={column.text}>
                                {#if column.value === "elevation_gain" || column.value === "elevation_loss"}
                                    <i class="fa {column.value === 'elevation_gain' ? 'fa-arrow-trend-up' : 'fa-arrow-trend-down'} text-base"
                                        aria-hidden="true"></i>
                                {:else}
                                    <span class="truncate">{column.text}</span>
                                {/if}
                                {#if pageScroll || filter?.sort === column.value}
                                    <i aria-hidden="true"
                                        class={["fa fa-arrow-up shrink-0", { invisible: filter?.sort !== column.value, rotated: filter?.sortOrder === "-" }]}></i>
                                {/if}
                            </button>
                        {:else}
                            <span class="static-label block truncate p-4" title={hint ? $_(hint) : column.text}>{column.text}</span>
                        {/if}
                        {#if pageScroll && onwidths}
                            <TrailColumnResize column={columns[index]} width={sizes[index]}
                                limit={index === 0 ? nameLimit : columns[index].max}
                                fill={index === 0 ? nameFill : 0}
                                resize={(width, commit) => resize(column.value, width, commit)}
                                fit={() => fitColumns(column.value)} />
                        {/if}
                    </th>
                {/each}
            </tr>
        </thead>
        <tbody>
            {#if trails}
                {#each trails as trail}
                    <tr
                        class="border-t border-input-border cursor-pointer hover:bg-secondary-hover transition-colors"
                        onclick={(event) => {
                            if (event.target instanceof Element && event.target.closest("button, [popover], .trail-share-info")) return;
                            handleTrailClick(trail);
                        }}
                        onmouseenter={() => onhover?.(trail)}
                        onmouseleave={() => onhover?.()}
                    >
                        <td class="p-4 text-sm">
                            <div class="flex items-center">
                                <input
                                    type="checkbox"
                                    aria-label={$_("trail-results-select-trail", { values: { name: trail.name } })}
                                    class="w-4 h-4 bg-input-background accent-primary border-input-border focus:ring-input-ring focus:ring-2"
                                    checked={isSelected(trail)}
                                    onclick={(e: Event) =>
                                        setSelectedTrail(e, trail)}
                                />
                            </div>
                        </td>
                        <td>
                          <div class="flex justify-between items-center text-sm relative">
                            <div
                                class="p-4 flex-1 min-w-0 line-clamp-2 wrap-anywhere name-text"
                                title={trail.name}
                            >
                                {trail.name}
                            </div>
                            <div class="flex flex-col items-center">
                                {#if !showAuthor && trail.expand?.author?.preferred_username}
                                    <div class="author-icon">
                                        <img
                                            title={`${!showVisibility && trail.public ? $_("public") + " " : ""}${$_("by")} ${authorName(trail)}`}
                                            class="rounded-full w-5 aspect-square mx-1 inline"
                                            src={trail.expand.author.icon ||
                                                `https://api.dicebear.com/7.x/initials/svg?seed=${trail.expand.author.preferred_username}&backgroundType=gradientLinear`}
                                            alt="avatar"
                                        />
                                    </div>
                                {/if}
                                {#if !showVisibility}
                                <div class="flex gap-x-1">
                                    {#if trail.public}
                                        <div
                                            class="public-icon tooltip"
                                            data-title={$_("public")}
                                        >
                                            <i class="fa fa-globe"></i>
                                        </div>
                                    {/if}
                                    {#if trail.expand?.trail_share_via_trail?.length}
                                        <ShareInfo type="trail" subject={trail} floating={pageScroll}
                                        ></ShareInfo>
                                    {/if}
                                </div>
                                {/if}
                            </div>
                          </div>
                        </td>
                        {#each dataColumns as column (column.value)}
                            {const text = $derived(cellText(trail, column.value))}
                            <td class={["p-4 text-sm", { "whitespace-nowrap": column.value === "elevation_gain" }]}
                                title={pageScroll && text ? text : undefined}>
                                {#if column.value === "visibility"}
                                    <div class="flex items-center gap-2">
                                        {#if trail.public || (trail.public === false && !trail.expand?.trail_share_via_trail?.length)}
                                            {const status = $derived($_(trail.public ? "public" : "private"))}
                                            <i class="fa {trail.public ? 'fa-globe' : 'fa-lock'}" role="img" aria-label={status} title={status}></i>
                                        {:else if !trail.expand?.trail_share_via_trail?.length}–{/if}
                                        {#if trail.expand?.trail_share_via_trail?.length}
                                            <ShareInfo type="trail" subject={trail} floating />
                                        {/if}
                                    </div>
                                {:else if column.value === "tags"}
                                    {const tags = $derived(tagNames(trail))}
                                    {#if tags.length}<TrailTableDetail label={column.text} values={tags} />{:else}–{/if}
                                {:else if column.value === "location" && text}
                                    <TrailTableDetail label={column.text} values={[text]} />
                                {:else if pageScroll && (!text || text === "-")}
                                    –
                                {:else}
                                    {#if column.value === "author" && trail.expand?.author}
                                        <img alt="" class="rounded-full w-5 h-5 inline mr-2"
                                            src={trail.expand.author.icon || `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(trail.expand.author.preferred_username)}&backgroundType=gradientLinear`} />
                                    {:else if column.value === "category"}
                                        <i class="fa {displayCategoryIcon(trail.expand?.category)} mr-2" aria-hidden="true"></i>
                                    {:else if column.value === "completed"}
                                        <i class="fa {trail.completed ? 'fa-flag-checkered' : 'fa-compass-drafting'} mr-2" aria-hidden="true"></i>
                                    {/if}
                                    {text}
                                {/if}
                            </td>
                        {/each}
                    </tr>
                {/each}
            {:else}
                {#each { length: items } as _, index}
                    <tr
                        class="border-t border-input-border cursor-pointer bg-secondary-hover transition-colors animate-pulse"
                    >
                        {#each { length: tableHeader.length + 1 } as _, index}
                            <td class="p-4 text-sm"
                                ><div
                                    class="h-4 bg-menu-item-background-focus rounded w-3/4"
                                ></div></td
                            >
                        {/each}
                    </tr>
                {/each}
            {/if}
        </tbody>
    </table>
{/snippet}

<style>
    /* Keep the grip outside the sort button, including during intrinsic measurement. */
    th.resizable { --grip-width: 14px; padding-right: var(--grip-width); }
    th.resizable button, th.resizable .static-label { padding-right: 2px; }
    @media (pointer: coarse) { th.resizable { --grip-width: 24px; } }
    table:global(.measuring) { table-layout: auto !important; width: max-content !important; }
    table:global(.measuring) col { width: auto !important; }
    table:global(.measuring) .name-text { flex: none; white-space: nowrap; }
    table:global(.measuring) th button { width: max-content; }
    .rotated { transform: rotate(180deg); }
    .table-container {
        container-type: inline-size;
    }

    @container (max-width: 660px) {
        .table-container th:nth-last-child(-n + 2),
        .table-container td:nth-last-child(-n + 2) {
            display: none;
        }
    }
</style>
