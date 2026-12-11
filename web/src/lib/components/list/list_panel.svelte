<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import type { List } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { confirmBlock, type OnBlocked } from "#lib/stores/block_dialog_store.svelte.ts";
    import { openReport } from "#lib/stores/report_dialog_store.svelte.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { unblockAuthor } from "#lib/util/block_util.ts";
    import { getFileURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatHTMLAsTextPreview,
        formatTimeHHMM,
    } from "#lib/util/format_util.ts";
    import { _ } from "svelte-i18n";
    import Dropdown, { type DropdownItem } from "../base/dropdown.svelte";
    import ShareInfo from "../share_info.svelte";
    import TrailListItem from "../trail/trail_list_item.svelte";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { listReportTarget } from "#lib/util/report_util.ts";

    const DESCRIPTION_PREVIEW_LENGTH = 100;

    interface Props {
        list: List;
        onback?: () => void;
        onclick?: (data: { trail: Trail; index: number }) => void;
        onmouseenter?: (data: { trail: Trail; index: number }) => void;
        onmouseleave?: (data: { trail: Trail; index: number }) => void;
        onchange?: (item: DropdownItem) => void;
        /** The viewer blocked the author and the page shows the list anyway. */
        authorBlocked?: boolean;
        /** Runs after the author was blocked from this menu. */
        onblocked?: OnBlocked;
        onunblock?: () => void | Promise<void>;
    }

    let {
        list,
        onback,
        onclick,
        onmouseenter,
        onmouseleave,
        onchange,
        authorBlocked = false,
        onblocked,
        onunblock,
    }: Props = $props();

    let triggerButton: HTMLButtonElement | undefined = $state();

    // The trails the list shows; the stored ids also name trails of blocked authors.
    let trailCount = $derived(list.expand?.trails?.length ?? list.trails?.length ?? 0);

    let cumulativeDistance = $derived(
        list.expand?.trails?.reduce((s, b) => s + b.distance!, 0),
    );

    let cumulativeElevationGain = $derived(
        list.expand?.trails?.reduce((s, b) => s + b.elevation_gain!, 0),
    );

    let cumulativeElevationLoss = $derived(
        list.expand?.trails?.reduce((s, b) => s + b.elevation_loss!, 0),
    );

    let cumulativeDuration = $derived(
        list.expand?.trails?.reduce((s, b) => s + b.duration!, 0),
    );

    let allowEdit = $derived(
        list.author == $currentUser?.actor ||
            list.expand?.list_share_via_list?.some(
                (s) => s.permission == "edit",
            ),
    );

    let allowShare = $derived(
        list.author == $currentUser?.actor &&
            !list.expand?.trails?.some(
                (t) => !t.public && t.author !== $currentUser?.actor,
            ),
    );

    const reportSubject = $derived(listReportTarget(list));
    const allowReport = $derived(
        !!$currentUser && !!reportSubject && list.author !== $currentUser.actor,
    );

    let dropdownItems: DropdownItem[] = $derived.by(() => {
        const own: DropdownItem[] = [
            ...(allowShare
                ? [{ text: $_("share"), value: "share", icon: "share" }]
                : []),
            ...(allowEdit
                ? [{ text: $_("edit"), value: "edit", icon: "pen" }]
                : []),
            ...(list.author == $currentUser?.actor
                ? [{ text: $_("delete"), value: "delete", icon: "trash" }]
                : []),
        ];
        if (!allowReport) return own;
        return [
            ...own,
            ...(own.length
                ? [{ text: "", value: "sep-report", separator: true }]
                : []),
            { text: $_("report-list"), value: "report", icon: "flag" },
            authorBlocked
                ? { text: $_("unblock-user"), value: "unblock", icon: "unlock" }
                : { text: $_("block-user"), value: "block", icon: "ban" },
        ];
    });

    async function handleMenu(item: DropdownItem) {
        const subject = reportSubject;
        if (item.value === "report" && subject) {
            openReport({
                ...subject,
                authorBlocked,
                onblocked,
                returnFocus: triggerButton,
            });
        } else if (item.value === "block" && subject) {
            confirmBlock({
                actorId: subject.authorId,
                acct: subject.acct,
                onblocked,
                returnFocus: triggerButton,
            });
        } else if (item.value === "unblock" && subject) {
            if (onunblock) {
                await onunblock();
            } else {
                await unblockAuthor(subject.authorId, subject.acct);
            }
        } else {
            onchange?.(item);
        }
    }

    let listIsShared = $derived(
        (list.expand?.list_share_via_list?.length ?? 0) > 0,
    );

    let fullDescription: boolean = $state(false);

    let descriptionPreview = $derived(
        formatHTMLAsTextPreview(list.description, DESCRIPTION_PREVIEW_LENGTH),
    );

    function handleTrailSelect(trail: Trail, index: number) {
        onclick?.({ trail, index });
    }

    function handleTrailMouseEnter(trail: Trail, index: number) {
        onmouseenter?.({ trail, index });
    }

    function handleTrailMouseLeave(trail: Trail, index: number) {
        onmouseleave?.({ trail, index });
    }
</script>

<div class="relative">
    {#if onback}
        <button
            type="button"
            aria-label="Back"
            class="bg-black/40 text-white text-lg rounded-full w-10 h-10 hover:bg-black/50 transition-colors focus:ring-4 focus:ring-primary/70 top-6 left-6 absolute"
            onclick={onback}
        >
            <i class="fa fa-arrow-left"></i>
        </button>
    {/if}
    {#if (list.public || listIsShared) && $currentUser}
        <div
            class="flex absolute top-4 right-6 {list.public && listIsShared
                ? 'w-16'
                : 'w-8'} h-8 rounded-full items-center justify-center bg-white text-primary"
        >
            {#if list.public}
                <span
                    class="tooltip"
                    class:mr-3={list.public && listIsShared}
                    data-title={$_("public")}
                >
                    <i class="fa fa-globe"></i>
                </span>
            {/if}
            {#if listIsShared}
                <ShareInfo type="list" subject={list}></ShareInfo>
            {/if}
        </div>
    {/if}
    {#if dropdownItems.length}
        <div class="absolute bottom-8 right-8">
            <Dropdown items={dropdownItems} onchange={handleMenu}
                >{#snippet children({ toggleMenu: openDropdown, isOpen })}
                    <button
                        aria-label={$_("more-actions")}
                        aria-haspopup="menu"
                        aria-expanded={isOpen}
                        bind:this={triggerButton}
                        class="rounded-full bg-white text-black hover:bg-gray-200 focus:ring-4 ring-gray-100/50 transition-colors h-12 w-12"
                        onclick={openDropdown}
                    >
                        <i class="fa fa-ellipsis-vertical"></i>
                    </button>
                {/snippet}
            </Dropdown>
        </div>
    {/if}
    <img
        class="w-full object-cover max-h-64"
        src={list.avatar
            ? getFileURL(list, list.avatar, "600x0")
            : $theme === "light"
              ? emptyStateTrailLight
              : emptyStateTrailDark}
        alt="avatar"
    />
</div>

<div class="p-4 md:p-6">
    <h4 data-record-title tabindex="-1" class="text-2xl font-semibold mb-4">{list.name}</h4>
    {#if list.expand?.author}
        <p class="my-3 text-gray-500 text-sm">
            {$_("by")}
            <img
                class="rounded-full w-8 aspect-square mx-1 inline"
                src={list.expand.author.icon ||
                    `https://api.dicebear.com/7.x/initials/svg?seed=${list.expand.author.preferred_username}&backgroundType=gradientLinear`}
                alt="avatar"
            />
            <a class="underline" href="/profile/{handleFromRecordWithIRI(list)}"
                >{handleFromRecordWithIRI(list)}</a
            >
        </p>
    {/if}
    <hr />
    <div
        class="grid grid-cols-2 my-4 gap-4 font-semibold whitespace-nowrap flex-wrap justify-around"
    >
        <span
            ><i class="fa fa-left-right mr-2"></i>{formatDistance(
                cumulativeDistance,
            )}</span
        >
        <span
            ><i class="fa fa-clock mr-2"></i>{formatTimeHHMM(
                cumulativeDuration,
            )}</span
        >
        <span
            ><i class="fa fa-arrow-trend-up mr-2"></i>{formatElevation(
                cumulativeElevationGain,
            )}</span
        >
        <span
            ><i class="fa fa-arrow-trend-down mr-2"></i>{formatElevation(
                cumulativeElevationLoss,
            )}</span
        >
    </div>
    <hr class="mb-4" />
    {#if list.description}
        <div class="text-gray-500 whitespace-pre-wrap">
            {#if descriptionPreview.truncated && !fullDescription}
                <div>{descriptionPreview.text}</div>
                <button type="button" onclick={() => (fullDescription = true)}>
                    ... <span class="underline">{$_("read-more")}</span></button
                >
            {:else}
                <div class="prose dark:prose-invert">
                    {@html sanitizeHTML(list.description)}
                </div>
            {/if}
        </div>
    {/if}
    <h5 class="text-xl font-semibold my-4">
        {trailCount}
        {$_("trail", { values: { n: trailCount } })}
    </h5>
    <div class="space-y-2">
        {#each list.expand?.trails ?? [] as trail, i}
            <div
                role="presentation"
                onclick={() => handleTrailSelect(trail, i)}
                onmouseenter={() => handleTrailMouseEnter(trail, i)}
                onmouseleave={() => handleTrailMouseLeave(trail, i)}
            >
                <TrailListItem selected={false} hovered={false} {trail} showDescription={false}></TrailListItem>
            </div>
        {/each}
    </div>
</div>
