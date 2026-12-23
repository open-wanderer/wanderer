<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import Tabs from "#lib/components/base/tabs.svelte";
    import TrailDropdown, { type MergeResult } from "#lib/components/trail/trail_dropdown.svelte";
    import type { Block } from "#lib/models/block.ts";
    import { Comment } from "#lib/models/comment.ts";
    import { Tag } from "#lib/models/tag.ts";
    import type { Trail } from "#lib/models/trail.ts";

    import {
        comments,
        comments_create,
        comments_delete,
        comments_index,
        comments_update,
    } from "#lib/stores/comment_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatHTMLAsTextPreview,
        formatTimeHHMM,
        trailDisplayDuration,
    } from "#lib/util/format_util.ts";
    import {
        displayCategoryIcon,
        displayCategoryName,
        displaySubcategoryIcon,
        displaySubcategoryLabel,
    } from "#lib/util/category_util.ts";

    import { browser } from "$app/env";
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import { theme } from "#lib/stores/theme_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import * as M from "maplibre-gl";
    import "photoswipe/style.css";
    import { onMount, tick, untrack } from "svelte";
    import { _, locale } from "svelte-i18n";
    import Button from "../base/button.svelte";
    import Chip from "../base/chip.svelte";
    import SkeletonNotificationCard from "../base/skeleton_notification_card.svelte";
    import CommentCard from "../comment/comment_card.svelte";
    import EmptyStateComment from "../empty_states/empty_state_comment.svelte";
    import EmptyStateDescription from "../empty_states/empty_state_description.svelte";
    import EmptyStatePhotos from "../empty_states/empty_state_photos.svelte";
    import PhotoGallery from "../photo/photo_gallery.svelte";
    import ShareInfo from "../share_info.svelte";
    import SummitLogTable from "../summit_log/summit_log_table.svelte";
    import MapWithElevationMaplibre from "./map_with_elevation_maplibre.svelte";
    import TrailTimeline from "./trail_timeline.svelte";
    import {
        summit_logs_create,
        summit_logs_delete,
        summit_logs_index,
        summit_logs_update,
        summitLog,
        summitLogs,
    } from "#lib/stores/summit_log_store.ts";
    import { SummitLog } from "#lib/models/summit_log.ts";
    import type { ElevationCorrection } from "#lib/models/elevation.ts";
    import SummitLogModal from "../summit_log/summit_log_modal.svelte";
    import SkeletonTable from "../base/skeleton_table.svelte";
    import ConfirmModal from "../confirm_modal.svelte";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { announceBlocked, focusUnblockedRecord, unblockViewerBlock } from "#lib/util/block_util.ts";
    import { nextFocusId } from "#lib/util/next_focus.ts";
    import LikeButton from "./like_button.svelte";
    import Editor from "../base/editor.svelte";
    import {
        fetchDisplayRoute,
        trails_update,
        trails_update_metadata,
    } from "#lib/stores/trail_store.ts";
    import { withDisplayRoute } from "#lib/util/track_util.ts";
    import Combobox, { type ComboboxItem } from "../base/combobox.svelte";
    import { tags_index } from "#lib/stores/tag_store.ts";
    import { withShareToken } from "#lib/util/url_util.ts";
    import { normalizeNewTagName } from "#lib/util/tag_name.ts";

    interface Props {
        initTrail: Trail;
        handle: string;
        mode?: "overview" | "map" | "list";
        markers?: M.Marker[];
        activeTab?: number;
        /** Fetch comments of blocked authors too; set only while the page shows revealed content. */
        showBlocked?: string;
        onback?: () => void;
        /** Takes a block made from this panel; true when the page took care of it. */
        onblocked?: (block: Block) => boolean | Promise<boolean>;
        /** Runs the page's unblock while the page shows revealed content. */
        onunblock?: () => void | Promise<void>;
        /** Called with the trail after a correction from its menu re-read the route it draws. */
        ontrailupdate?: (trail: Trail) => void;
    }

    let {
        initTrail,
        handle,
        mode = "map",
        markers = [],
        activeTab = 0,
        showBlocked = undefined,
        onback,
        onblocked,
        onunblock,
        ontrailupdate,
    }: Props = $props();

    let summitLogModal: SummitLogModal;
    let confirmModal: ConfirmModal;
    let markTrailAsCompletedModal: ConfirmModal;

    let trail = $state(untrack(() => initTrail));

    function trailCategoryIcon() {
        if (trail.expand?.subcategory) {
            return displaySubcategoryIcon(
                trail.expand.subcategory,
                trail.expand?.category,
            );
        }

        return displayCategoryIcon(trail.expand?.category);
    }

    const tabs = [
        $_("summit-book"),
        $_("photos"),
        ...($currentUser ? [$_("comment", { values: { n: 2 } })] : []),
    ];

    const trailIsShared = $derived(
        (trail.expand?.trail_share_via_trail?.length ?? 0) > 0,
    );

    let gallery: PhotoGallery;

    let newComment: Comment = $state({
        text: "",
        author: "",
        trail: untrack(() => `${handle}/${trail.id ?? ""}`),
    });

    let commentsLoading: boolean = $state(untrack(() => activeTab == 2));
    let commentCreateLoading: boolean = $state(false);
    let commentDeleteLoading: boolean = false;

    let summitLogsLoading: boolean = $state(untrack(() => activeTab == 0));
    let summitLogCreateLoading: boolean = $state(false);

    let fullDescription: boolean = $state(false);

    const DESCRIPTION_PREVIEW_LENGTH = 300;

    let descriptionPreview = $derived(
        formatHTMLAsTextPreview(trail.description, DESCRIPTION_PREVIEW_LENGTH),
    );
    let metadataSaving: boolean = $state(false);
    let editingName: boolean = $state(false);
    let editingDescription: boolean = $state(false);
    let editingTags: boolean = $state(false);
    let nameDraft: string = $state("");
    let descriptionDraft: string = $state("");
    let tagDraftItems: ComboboxItem[] = $state([]);
    let tagItems: ComboboxItem[] = $state([]);

    const canEditTrail = $derived(
        Boolean(
            $currentUser &&
                (trail.author === $currentUser.actor ||
                    trail.expand?.trail_share_via_trail?.some(
                        (share) =>
                            share.permission === "edit" &&
                            share.actor === $currentUser.actor,
                    )),
        ),
    );

    onMount(async () => {});

    function openMarkerPopup(i: number) {
        if ((markers[i] as M.Marker).getPopup().isOpen()) {
            return;
        }
        (markers[i] as M.Marker).togglePopup();
    }

    function closeMarkerPopup(i: number) {
        if (!(markers[i] as M.Marker).getPopup().isOpen()) {
            return;
        }
        (markers[i] as M.Marker).togglePopup();
    }

    async function toggleMapFullScreen() {
        goto(
            withShareToken(
                `/map/trail/${handle}/${trail.id!}`,
                page.url.searchParams,
            ),
        );
    }

    let panel: HTMLElement | undefined = $state();

    function requestSummitLogs() {
        return summit_logs_index(
            { trail: trail.iri ? trail.iri : trail.id, category: [] },
            handle,
        );
    }

    // The page's unblock removes the block on the trail's author; any other author is unblocked by the block their log carries.
    async function unblockSummitLogAuthor(log: SummitLog) {
        if (onunblock && log.author === trail.author) {
            await onunblock();
        } else {
            await unblockViewerBlock(log.viewer_block, handleOfActor(log.author));
        }
    }

    function handleOfActor(actorId: string): string {
        const known: Array<{ author?: string; expand?: { author?: unknown } }> = [
            trail,
            ...$comments,
            ...$summitLogs,
        ];
        const record = known.find(
            (candidate) => candidate.author === actorId && candidate.expand?.author,
        );
        try {
            return record ? handleFromRecordWithIRI(record) : "";
        } catch {
            return "";
        }
    }

    function focusAfterBlock(
        tab: number,
        before: string[],
        opener: string | undefined,
    ) {
        const rows = tab === 2 ? $comments : tab === 0 ? $summitLogs : [];
        const id = opener
            ? nextFocusId(
                  before,
                  rows.map((row) => row.id!),
                  opener,
              )
            : null;
        const attribute = tab === 2 ? "data-comment-id" : "data-log-id";
        const row = id
            ? panel?.querySelector<HTMLElement>(`[${attribute}="${id}"]`)
            : null;
        const links = row?.querySelectorAll<HTMLElement>('a[href^="/profile/"]');
        const candidates = [
            row?.querySelector<HTMLElement>('[aria-haspopup="menu"]'),
            links?.item(links.length - 1),
            opener
                ? panel?.querySelectorAll<HTMLElement>("#tabs button.tab")[tab]
                : document.querySelector<HTMLElement>("[data-record-title]"),
        ];
        for (const candidate of candidates) {
            candidate?.focus();
            if (candidate && document.activeElement === candidate) return;
        }
        focusUnblockedRecord();
    }

    // Blocking anybody removes everything of theirs from the thread that is
    // open. The old rows stay until the reload answers, and the rows of the
    // blocked author are filtered locally in any case.
    async function handleBlocked(block: Block, opener?: string) {
        if (await onblocked?.(block)) return;

        const actorId = block.blocked;
        const acct = handleOfActor(actorId);
        const tab = activeTab;
        const before = (tab === 2 ? $comments : tab === 0 ? $summitLogs : []).map(
            (row) => row.id!,
        );

        try {
            if (tab === 2) {
                await comments_index(trail.id!, { showBlocked });
            } else if (tab === 0) {
                await requestSummitLogs();
            }
        } catch {
            // The local filter below covers a reload that failed.
        }
        comments.update((list) => list.filter((c) => c.author !== actorId));
        summitLogs.update((list) => list.filter((l) => l.author !== actorId));

        announceBlocked(acct);
        await tick();
        focusAfterBlock(tab, before, opener);
    }

    async function fetchComments() {
        commentsLoading = true;
        try {
            await comments_index(trail.id!, { showBlocked });
        } catch (e) {
            show_toast({
                type: "error",
                icon: "close",
                text: "Error loading comments.",
            });
        } finally {
            commentsLoading = false;
        }
    }

    async function createComment() {
        if (!$currentUser || !trail.id) {
            return;
        }
        commentCreateLoading = true;
        newComment.author = $currentUser.actor;
        newComment.trail = trail.id;

        try {
            const c = await comments_create(newComment);
            newComment.text = "";

            const newCommentList = [c, ...$comments];
            comments.set(newCommentList);
        } catch (e) {
            show_toast({
                icon: "close",
                type: "error",
                text: $_("error-posting-comment"),
            });
        } finally {
            commentCreateLoading = false;
        }
    }

    async function editComment(data: { comment: Comment; text: string }) {
        data.comment.text = data.text;
        await comments_update(data.comment);
    }

    async function deleteComment(comment: Comment) {
        commentDeleteLoading = true;
        await comments_delete(comment);
        const newCommentList = $comments.filter((c) => c.id !== comment.id);
        comments.set(newCommentList);
        commentDeleteLoading = false;
    }

    function getHeaderPhotos() {
        if (trail.photos.length) {
            return trail.photos.slice(0, 3).map((p) => getFileURL(trail, p, "600x0"));
        } else {
            return $theme === "light"
                ? [emptyStateTrailLight]
                : [emptyStateTrailDark];
        }
    }

    const headerPhotos = getHeaderPhotos();

    $effect(() => {
        if (browser && activeTab == 2) {
            fetchComments();
        }
    });

    $effect(() => {
        if (activeTab == 0) {
            fetchSummitLog();
        }
    });

    async function fetchSummitLog() {
        summitLogsLoading = true;
        try {
            await requestSummitLogs();
        } catch (e) {
            show_toast({
                type: "error",
                icon: "close",
                text: "Error loading summit logs.",
            });
        } finally {
            summitLogsLoading = false;
        }
    }

    function beforeSummitLogModalOpen(currentSummitLog?: SummitLog) {
        currentSummitLog ??= new SummitLog(
            new Date().toISOString().split("T")[0],
        );

        summitLog.set(currentSummitLog);
        summitLogModal.openModal();
    }

    async function saveSummitLog(log: SummitLog) {
        summitLogCreateLoading = true;
        if (log.id) {
            let oldLogIndex = $summitLogs.findIndex((l) => l.id === log.id);
            if (oldLogIndex < 0) {
                return;
            }
            const updatedLog = await summit_logs_update(
                $summitLogs[oldLogIndex],
                log,
            );
            $summitLogs[oldLogIndex] = updatedLog;
        } else {
            log.trail = trail.id;
            const newLog = await summit_logs_create(log);
            summitLogs.set([...$summitLogs, newLog]);
            if (
                $summitLogs.length == 1 &&
                trail.author == $currentUser?.actor &&
                !trail.completed
            ) {
                markTrailAsCompletedModal.openModal();
            }
        }
        summitLogCreateLoading = false;
    }

    function beforeConfirmModalOpen(currentSummitLog: SummitLog) {
        summitLog.set(currentSummitLog);
        confirmModal.openModal();
    }

    async function deleteSummitLog() {
        await summit_logs_delete($summitLog);
        const newSummitLogList = $summitLogs.filter(
            (l) => l.id !== $summitLog.id,
        );
        summitLogs.set(newSummitLogList);
    }

    function applySummitLogElevation(
        log: SummitLog,
        correction: ElevationCorrection,
    ) {
        const index = $summitLogs.findIndex((l) => l.id === log.id);
        if (index < 0) {
            return;
        }

        const current = $summitLogs[index];
        // The cached route holds the old heights; without it the map reads the route again.
        const { track: _track, gpx_data: _gpxData, ...expand } = current.expand ?? {};
        $summitLogs[index] = {
            ...current,
            elevation_gain: correction.elevation_gain,
            elevation_loss: correction.elevation_loss,
            elevation_dem: correction.elevation_dem,
            file_has_elevation: correction.file_has_elevation,
            expand,
        };
    }

    async function handleTrailUpdate(updatedTrails?: Trail[]) {
        const updated = updatedTrails?.find((t) => t.id === trail.id);
        if (!updated) {
            return;
        }

        trail = {
            ...trail,
            elevation_gain: updated.elevation_gain,
            elevation_loss: updated.elevation_loss,
            elevation_dem: updated.elevation_dem,
            file_has_elevation: updated.file_has_elevation,
        };

        const route = await fetchDisplayRoute(
            trail,
            "trails",
            fetch,
            page.url.searchParams.get("share") ?? undefined,
        );
        if (trail.id !== updated.id) {
            return;
        }
        trail = { ...trail, expand: withDisplayRoute(trail.expand, route) };
        ontrailupdate?.(trail);
    }

    function handleTrailMerge(result: MergeResult) {
        if (!trail.id || !result.deletedTrailIds.includes(trail.id)) {
            return;
        }

        const targetHandle = handleFromRecordWithIRI(result.targetTrail);
        const targetPath =
            mode === "map"
                ? `/map/trail/${targetHandle}/${result.targetTrail.id}`
                : `/trail/view/${targetHandle}/${result.targetTrail.id}`;

        const search = page.url.searchParams.toString();
        goto(search ? `${targetPath}?${search}` : targetPath);
    }

    async function markTrailAsCompleted() {
        const oldestSummitLogDate = $summitLogs
            .map((log) => log.date)
            .sort()[0];
        const updatedTrail: Trail = {
            ...trail,
            completed: true,
            completed_at: trail.completed_at || oldestSummitLogDate,
        };
        await trails_update(trail, updatedTrail);
    }

    function cloneTrail(value: Trail): Trail {
        return JSON.parse(JSON.stringify(value));
    }

    function mergeTrailUpdate(previousTrail: Trail, updatedTrail: Trail): Trail {
        return {
            ...previousTrail,
            ...updatedTrail,
            expand: {
                ...previousTrail.expand,
                ...updatedTrail.expand,
                author: previousTrail.expand?.author,
                trail_like_via_trail:
                    previousTrail.expand?.trail_like_via_trail,
            },
        };
    }

    async function saveTrailMetadata(update: (nextTrail: Trail) => void) {
        if (!canEditTrail || metadataSaving) {
            return false;
        }

        metadataSaving = true;
        const oldTrail = cloneTrail(trail);
        const nextTrail = cloneTrail(trail);
        nextTrail.expand ??= {};
        nextTrail.tags = [...(trail.tags ?? [])];
        update(nextTrail);
        const tagsChanged =
            JSON.stringify(nextTrail.expand?.tags ?? []) !==
            JSON.stringify(oldTrail.expand?.tags ?? []);

        try {
            const updatedTrail = await trails_update_metadata(oldTrail, {
                name:
                    nextTrail.name !== oldTrail.name
                        ? nextTrail.name
                        : undefined,
                description:
                    nextTrail.description !== oldTrail.description
                        ? nextTrail.description
                        : undefined,
                expand: tagsChanged ? { tags: nextTrail.expand?.tags } : undefined,
            });
            trail = mergeTrailUpdate(trail, updatedTrail);
            show_toast({
                icon: "check",
                type: "success",
                text: $_("trail-saved-successfully"),
            });
            return true;
        } catch (e) {
            console.error(e);
            show_toast({
                icon: "close",
                type: "error",
                text: $_("error-saving-trail"),
            });
            return false;
        } finally {
            metadataSaving = false;
        }
    }

    function startNameEdit() {
        nameDraft = trail.name;
        editingName = true;
    }

    async function saveNameEdit() {
        const name = nameDraft.trim();
        if (!name) {
            return;
        }
        const saved = await saveTrailMetadata((nextTrail) => {
            nextTrail.name = name;
        });
        editingName = !saved;
    }

    function startDescriptionEdit() {
        descriptionDraft = trail.description ?? "";
        editingDescription = true;
    }

    async function saveDescriptionEdit() {
        const saved = await saveTrailMetadata((nextTrail) => {
            nextTrail.description = descriptionDraft;
        });
        editingDescription = !saved;
        if (saved) {
            fullDescription = true;
        }
    }

    function getTrailTagItems() {
        return (
            trail.expand?.tags?.map((tag) => ({
                text: tag.name,
                value: tag,
            })) ?? []
        );
    }

    function startTagsEdit() {
        tagDraftItems = getTrailTagItems();
        editingTags = true;
    }

    async function searchTags(q: string) {
        const result = await tags_index(q);
        tagItems = result.items.map((tag) => ({
            text: tag.name,
            value: tag,
        }));
    }

    async function saveTagsEdit() {
        const saved = await saveTrailMetadata((nextTrail) => {
            nextTrail.expand!.tags = tagDraftItems.map((item) =>
                item.value ? item.value : new Tag(item.text),
            );
        });
        editingTags = !saved;
    }
</script>

<div
    class="trail-info-panel mx-auto {mode == 'list'
        ? ''
        : 'border border-input-border rounded-3xl'} h-full"
    class:overflow-y-scroll={mode !== "overview"}
    style="max-width: min(100%, 76rem);"
>
    <div class="trail-info-panel-header">
        <section class="relative">
            {#if mode !== "list" || onback}
                <button
                    type="button"
                    aria-label="Back"
                    class="bg-black/40 text-white text-lg rounded-full w-10 h-10 hover:bg-black/50 transition-colors focus:ring-4 focus:ring-primary/70 top-6 left-6 absolute"
                    onclick={onback ?? (() => history.back())}
                >
                    <i class="fa fa-arrow-left"></i>
                </button>
            {/if}
            <div
                class="grid gap-px {headerPhotos.length > 1
                    ? 'grid-cols-[8fr_5fr]'
                    : 'grid-cols-1'} h-80 rounded-t-3xl overflow-hidden cursor-pointer"
            >
                <PhotoGallery
                    photos={trail.photos.map((p) => getFileURL(trail, p))}
                    bind:this={gallery}
                ></PhotoGallery>
                {#each headerPhotos as photo, i}
                    {#if isVideoURL(photo)}
                        <!-- svelte-ignore a11y_media_has_caption -->
                        <video
                            class="object-cover h-full w-full"
                            onclick={trail.photos.length
                                ? () => gallery.openGallery(i)
                                : null}
                            loop
                            src={photo}
                        ></video>
                    {:else}
                        <!-- svelte-ignore a11y_click_events_have_key_events -->
                        <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
                        <img
                            class="object-cover h-full w-full"
                            onclick={trail.photos.length
                                ? () => gallery.openGallery(i)
                                : null}
                            class:row-span-2={i == 0 && headerPhotos.length > 2}
                            src={photo}
                            alt=""
                        />
                    {/if}
                {/each}
            </div>
        </section>
        <section class="border-b border-input-border p-8">
            <div class="flex justify-between items-center gap-x-4">
                {#if editingTags}
                    <div class="flex-1">
                        <Combobox
                            bind:value={tagDraftItems}
                            normalizeNewItemText={normalizeNewTagName}
                            onupdate={searchTags}
                            items={tagItems}
                            placeholder={`${$_("tags")}...`}
                            multiple
                            chips
                        ></Combobox>
                        <div class="flex gap-2 mt-3">
                            <button
                                class="btn-secondary"
                                type="button"
                                disabled={metadataSaving}
                                onclick={() => (editingTags = false)}
                                >{$_("cancel")}</button
                            >
                            <Button
                                primary
                                type="button"
                                loading={metadataSaving}
                                onclick={saveTagsEdit}>{$_("save")}</Button
                            >
                        </div>
                    </div>
                {:else if trail.expand?.tags && trail.expand.tags.length > 0}
                    <div class="group flex flex-wrap items-center gap-2">
                        {#each trail.expand.tags as tag}
                            <Chip text={tag.name} primary={false}></Chip>
                        {/each}
                        {#if canEditTrail}
                            <button
                                class="btn-icon tooltip opacity-0 hover:opacity-100 focus:opacity-100 group-hover:opacity-100 transition-opacity"
                                type="button"
                                aria-label={$_("tags")}
                                data-title={$_("tags")}
                                onclick={startTagsEdit}
                                ><i class="fa fa-pen text-sm"></i></button
                            >
                        {/if}
                    </div>
                {:else if canEditTrail}
                    <button
                        class="btn-icon tooltip opacity-0 hover:opacity-100 focus:opacity-100 group-hover:opacity-100 transition-opacity"
                        type="button"
                        aria-label={$_("tags")}
                        data-title={$_("tags")}
                        onclick={startTagsEdit}
                        ><i class="fa fa-tags text-sm"></i></button
                    >
                {/if}
                {#if (trail.public || trailIsShared) && $currentUser}
                    <div
                        class="flex {trail.public && trailIsShared
                            ? 'w-16'
                            : 'w-8'} h-8 rounded-full items-center"
                    >
                        {#if trail.public && $currentUser}
                            <span
                                class:tooltip={mode != "map"}
                                class:mr-3={trail.public && trailIsShared}
                                data-title={$_("public")}
                            >
                                <i class="fa fa-globe"></i>
                            </span>
                        {/if}
                        {#if trailIsShared}
                            <ShareInfo type="trail" subject={trail}></ShareInfo>
                        {/if}
                    </div>
                {/if}
            </div>
            <div class="flex justify-between items-end w-full gap-y-4">
                <div class=" overflow-hidden">
                    {#if editingName}
                        <div class="flex flex-col gap-3 mb-3">
                            <input
                                class="{mode == 'map'
                                    ? 'text-4xl'
                                    : 'text-5xl'} font-bold bg-input-background border border-input-border rounded-md px-3 py-2 focus:outline-none focus:border-input-border-focus"
                                bind:value={nameDraft}
                                disabled={metadataSaving}
                                aria-label={$_("name")}
                                onkeydown={(e) => {
                                    if (e.key === "Enter") {
                                        void saveNameEdit();
                                    } else if (e.key === "Escape") {
                                        editingName = false;
                                    }
                                }}
                            />
                            <div class="flex gap-2">
                                <button
                                    class="btn-secondary"
                                    type="button"
                                    disabled={metadataSaving}
                                    onclick={() => (editingName = false)}
                                    >{$_("cancel")}</button
                                >
                                <Button
                                    primary
                                    type="button"
                                    loading={metadataSaving}
                                    disabled={!nameDraft.trim()}
                                    onclick={saveNameEdit}>{$_("save")}</Button
                                >
                            </div>
                        </div>
                    {:else}
                        <div class="group flex items-end gap-2">
                            <h4
                                data-record-title
                                tabindex="-1"
                                title={trail.name}
                                class="{mode == 'map'
                                    ? 'text-4xl'
                                    : 'text-5xl'} font-bold line-clamp-3 mb-1 wrap-anywhere"
                                style="line-height: 1.18"
                            >
                                {trail.name}
                            </h4>
                            {#if canEditTrail}
                                <button
                                    class="btn-icon tooltip shrink-0 mb-2 opacity-0 hover:opacity-100 focus:opacity-100 group-hover:opacity-100 transition-opacity"
                                    type="button"
                                    aria-label={$_("name")}
                                    data-title={$_("name")}
                                    onclick={startNameEdit}
                                    ><i class="fa fa-pen text-sm"></i></button
                                >
                            {/if}
                        </div>
                    {/if}
                    {#if trail.date}
                        <h5 class="text-sm text-gray-500">
                            {new Date(trail.date).toLocaleDateString(
                                undefined,
                                {
                                    month: "long",
                                    day: "2-digit",
                                    year: "numeric",
                                    timeZone: "UTC",
                                },
                            )}
                        </h5>
                    {/if}
                    {#if trail.expand?.author}
                        <p class="mt-3 mb-3">
                            {$_("by")}
                            <img
                                class="rounded-full w-8 aspect-square mx-1 inline"
                                src={trail.expand.author.icon ||
                                    `https://api.dicebear.com/7.x/initials/svg?seed=${trail.expand.author.preferred_username}&backgroundType=gradientLinear`}
                                alt="avatar"
                            />
                            <a class="underline" href="/profile/{handle}"
                                >{handleFromRecordWithIRI(trail)}</a
                            >
                        </p>
                    {/if}
                    <div class="flex flex-wrap gap-x-8 gap-y-2 mt-2 mr-8">
                        {#if trail.location}
                            <h3 class="text-lg">
                                <i class="fa fa-location-dot mr-2"></i>
                                {trail.location}
                            </h3>
                        {/if}
                        {#if trail.difficulty}
                            <h3>
                                <i class="fa fa-gauge mr-2"></i>
                                {$_(trail.difficulty)}
                            </h3>
                        {/if}
                        <h3>
                            <i
                                class="fa {trail.completed
                                    ? 'fa-flag-checkered'
                                    : 'fa-compass-drafting'} mr-2"
                            ></i>
                            {$_(
                                trail.completed ? "completed" : "not-completed",
                            )}
                        </h3>
                    </div>
                </div>
                <div class="flex flex-col items-center gap-y-2">
                    {#if ($currentUser && $currentUser.actor == trail.author) || trail.expand?.trail_share_via_trail?.length || trail.public}
                        <LikeButton {trail}></LikeButton>
                    {/if}
                    <TrailDropdown
                        trails={new Set<Trail>([trail])}
                        onDelete={() =>
                            history.length ? history.back() : goto("/trails")}
                        onMerge={handleTrailMerge}
                        onUpdate={handleTrailUpdate}
                        {mode}
                        onBlocked={handleBlocked}
                        onUnblock={onunblock}
                    ></TrailDropdown>
                </div>
            </div>
        </section>
        <section
            class="grid grid-cols-2 sm:grid-cols-5 gap-y-4 py-4 border-b border-input-border px-3"
        >
            <div class="flex flex-col items-center">
                <span class="font-medium text-center"
                    >{#if mode == "overview"}
                        {$_("distance")}
                    {:else}
                        <i class="fa fa-left-right"></i>
                    {/if}</span
                >
                <span class="">{formatDistance(trail.distance)}</span>
            </div>
            <div class="flex flex-col items-center">
                <span class="font-medium text-center"
                    >{#if mode == "overview"}
                        {$_("est-duration")}
                    {:else}
                        <i class="fa fa-clock"></i>
                    {/if}</span
                >
                <span class="">{formatTimeHHMM(trailDisplayDuration(trail))}</span>
            </div>
            <div class="flex flex-col items-center">
                <span class="font-medium text-center"
                    >{#if mode == "overview"}
                        {$_("elevation-gain")}
                    {:else}
                        <i class="fa fa-arrow-trend-up"></i>
                    {/if}</span
                >
                <span class="">{formatElevation(trail.elevation_gain)}</span>
            </div>
            <div class="flex flex-col items-center">
                <span class="font-medium text-center"
                    >{#if mode == "overview"}
                        {$_("elevation-loss")}
                    {:else}
                        <i class="fa fa-arrow-trend-down"></i>
                    {/if}</span
                >
                <span class="">{formatElevation(trail.elevation_loss)}</span>
            </div>
            {#if trail.expand?.category}
                <div class="flex flex-col items-center">
                    <span class="font-medium text-center"
                        >{#if mode == "overview"}
                            {$_("category")}
                        {:else}
                            <i class="fa {trailCategoryIcon()}"></i>
                        {/if}</span
                    >
                    <span class="">
                        {displayCategoryName(trail.expand.category, $locale)}
                        {#if trail.expand?.subcategory}
                            <span class="text-gray-500">
                                / {displaySubcategoryLabel(
                                    trail.expand.subcategory,
                                    $locale,
                                )}
                            </span>
                        {/if}
                    </span>
                </div>
            {/if}
        </section>
    </div>
    <section class="trail-info-panel-content px-8" bind:this={panel}>
        <div
            class="grid grid-cols-1 my-4 gap-8"
            class:xl:grid-cols-[1fr_18rem]={mode == "overview"}
        >
            <div class="order-1 xl:-order-1 min-w-0">
                <div class="group flex items-center gap-2 my-4">
                    <h4 class="text-2xl font-semibold">
                        {$_("description")}
                    </h4>
                    {#if canEditTrail && !editingDescription}
                        <button
                            class="btn-icon tooltip opacity-0 hover:opacity-100 focus:opacity-100 group-hover:opacity-100 transition-opacity"
                            type="button"
                            aria-label={$_("description")}
                            data-title={$_("description")}
                            onclick={startDescriptionEdit}
                            ><i class="fa fa-pen text-sm"></i></button
                        >
                    {/if}
                </div>
                {#if editingDescription}
                    <div class="mb-6">
                        <Editor
                            extraClasses="min-h-24"
                            bind:value={descriptionDraft}
                        ></Editor>
                        <div class="flex gap-2 mt-3">
                            <button
                                class="btn-secondary"
                                type="button"
                                disabled={metadataSaving}
                                onclick={() => (editingDescription = false)}
                                >{$_("cancel")}</button
                            >
                            <Button
                                primary
                                type="button"
                                loading={metadataSaving}
                                onclick={saveDescriptionEdit}>{$_("save")}</Button
                            >
                        </div>
                    </div>
                {:else if trail.description?.length}
                    <article class="text-justify whitespace-pre-line text-sm wrap-anywhere">
                        {#if descriptionPreview.truncated && !fullDescription}
                            <div>{descriptionPreview.text}</div>
                            <button
                                onclick={(e) => {
                                    e.stopPropagation();
                                    e.preventDefault();
                                    fullDescription = true;
                                }}
                            >
                                ... <span class="underline"
                                    >{$_("read-more")}</span
                                ></button
                            >
                        {:else}
                            <div class="prose dark:prose-invert">
                                {@html sanitizeHTML(trail.description)}
                            </div>
                        {/if}
                    </article>
                {:else}
                    <EmptyStateDescription></EmptyStateDescription>
                {/if}
                <h4 class="text-2xl font-semibold mb-6 mt-12">
                    {$_("route", { values: { n: 1 } })}
                </h4>
                {#if mode === "overview"}
                    <div
                        class="relative border border-input-border rounded-xl p-2 mb-6 text-xs"
                        id="epc-container"
                    ></div>
                {/if}
                <TrailTimeline
                    {trail}
                    onmouseenter={openMarkerPopup}
                    onmouseleave={closeMarkerPopup}
                ></TrailTimeline>

                <div class="mb-6 mt-12 flex justify-between flex-wrap gap-y-4">
                    <Tabs {tabs} bind:activeTab></Tabs>
                    {#if $currentUser && activeTab == 0 && mode != "list"}
                        <Button
                            secondary
                            type="button"
                            loading={summitLogCreateLoading}
                            disabled={summitLogCreateLoading}
                            onclick={() => beforeSummitLogModalOpen()}
                            ><i class="fa fa-plus mr-2"></i>{$_(
                                "add-entry",
                            )}</Button
                        >
                    {/if}
                </div>
                {#if activeTab == 0}
                    <div
                        class="overflow-x-auto overflow-y-clip pb-3"
                    >
                        {#if summitLogsLoading}
                            <SkeletonTable></SkeletonTable>
                        {:else}
                            <SummitLogTable
                                {handle}
                                summitLogs={$summitLogs}
                                showAuthor
                                showRoute
                                showPhotos
                                showMenu
                                onedit={(log) => beforeSummitLogModalOpen(log)}
                                ondelete={(log) => beforeConfirmModalOpen(log)}
                                onblocked={handleBlocked}
                                onunblock={unblockSummitLogAuthor}
                                onelevationupdate={applySummitLogElevation}
                            ></SummitLogTable>
                        {/if}
                    </div>
                {/if}
                {#if activeTab == 1}
                    {#if trail.photos.length}
                        <div
                            id="photo-gallery"
                            class="grid grid-cols-1 {mode == 'overview'
                                ? 'sm:grid-cols-2 md:grid-cols-3'
                                : ''} gap-4"
                        >
                            {#each trail.photos ?? [] as photo, i}
                                <!-- svelte-ignore a11y_click_events_have_key_events -->
                                <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
                                {#if isVideoURL(photo)}
                                    <!-- svelte-ignore a11y_media_has_caption -->
                                    <video
                                        controls={false}
                                        loop
                                        class="rounded-xl cursor-pointer hover:scale-105 transition-transform"
                                        onclick={() => gallery.openGallery(i)}
                                        onmouseenter={(e) =>
                                            (e.target as any).play()}
                                        onmouseleave={(e) =>
                                            (e.target as any).pause()}
                                        src={getFileURL(trail, photo)}
                                    ></video>
                                {:else}
                                    <img
                                        class="rounded-xl cursor-pointer hover:scale-105 transition-transform"
                                        onclick={() => gallery.openGallery(i)}
                                        src={getFileURL(trail, photo, "600x0")}
                                        alt=""
                                    />
                                {/if}
                            {/each}
                        </div>
                    {:else}
                        <EmptyStatePhotos></EmptyStatePhotos>
                    {/if}
                {/if}
                {#if activeTab == 2}
                    <div>
                        {#if $currentUser}
                            <div class="flex items-center gap-4">
                                <img
                                    class="rounded-full w-10 aspect-square"
                                    src={getFileURL(
                                        $currentUser,
                                        $currentUser.avatar,
                                        "100x100",
                                    ) ||
                                        `https://api.dicebear.com/7.x/initials/svg?seed=${$currentUser.username?.toLowerCase()}&backgroundType=gradientLinear`}
                                    alt="avatar"
                                />
                                <div class="basis-full">
                                    <Editor
                                        bind:value={newComment.text}
                                        extraClasses="min-h-24 max-w-full"
                                        placeholder="Add comment..."
                                    ></Editor>
                                </div>
                            </div>
                            <div class="flex justify-end mt-3">
                                <Button
                                    onclick={createComment}
                                    loading={commentCreateLoading}
                                    secondary={true}
                                    disabled={commentCreateLoading ||
                                        newComment.text.length == 0}
                                    >Comment</Button
                                >
                            </div>
                        {/if}
                        {#if commentsLoading}
                            {#each { length: 3 } as _, index}
                                <SkeletonNotificationCard
                                ></SkeletonNotificationCard>
                            {/each}
                        {:else if $comments.length == 0}
                            <div class="my-4">
                                <EmptyStateComment></EmptyStateComment>
                            </div>
                        {:else}
                            <ul class="space-y-4">
                                {#each $comments ?? [] as comment (comment.id)}
                                    <li>
                                        <CommentCard
                                            {comment}
                                            mode={comment.author ==
                                            $currentUser?.actor
                                                ? "edit"
                                                : "show"}
                                            ondelete={deleteComment}
                                            onedit={editComment}
                                            onblocked={handleBlocked}
                                            onunblock={comment.author === trail.author
                                                ? onunblock
                                                : undefined}
                                        ></CommentCard>
                                    </li>
                                {/each}
                            </ul>
                        {/if}
                    </div>
                {/if}
            </div>

            {#if mode == "overview"}
                <div
                    class="block xl:sticky top-4 h-72 rounded-xl overflow-hidden"
                >
                    <MapWithElevationMaplibre
                        trails={[trail]}
                        activeTrail={0}
                        waypoints={trail.expand?.waypoints_via_trail}
                        showElevation={true}
                        elevationProfileContainer={"epc-container"}
                        showStyleSwitcher={false}
                        showFullscreen={true}
                        mapOptions={{ attributionControl: { compact: true } }}
                        onfullscreen={toggleMapFullScreen}
                        bind:markers
                    ></MapWithElevationMaplibre>
                </div>
            {/if}
        </div>
    </section>
</div>

<SummitLogModal bind:this={summitLogModal} onsave={(log) => saveSummitLog(log)}
></SummitLogModal>

<ConfirmModal
    id="mark-trail-as-completed-modal"
    title={$_("mark-trail-as-completed")}
    text={$_("mark-trail-as-completed-modal-text")}
    action={$_("yes")}
    deny={$_("no")}
    bind:this={markTrailAsCompletedModal}
    onconfirm={markTrailAsCompleted}
></ConfirmModal>

<ConfirmModal
    id="confirm-summit-log-delete-modal"
    text={$_("delete-summit-log-confirm")}
    bind:this={confirmModal}
    onconfirm={deleteSummitLog}
></ConfirmModal>

<style>
    .trail-info-panel img {
        object-fit: cover;
    }
</style>
