<script lang="ts">
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import type { List } from "#lib/models/list.ts";
    import type { Trail, TrailDuplicateOptions } from "#lib/models/trail.ts";
    import {
        lists_add_trail,
        lists_index,
        lists_remove_trail,
    } from "#lib/stores/list_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import {
        trails_delete,
        trails_show,
        trails_update,
    } from "#lib/stores/trail_store.ts";
    import { confirmBlock, type OnBlocked } from "#lib/stores/block_dialog_store.svelte.ts";
    import { openReport } from "#lib/stores/report_dialog_store.svelte.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { unblockViewerBlock } from "#lib/util/block_util.ts";
    import { trailReportTarget } from "#lib/util/report_util.ts";
    import { getFileURL, saveAs } from "#lib/util/file_util.ts";
    import { trail2gpx } from "#lib/util/gpx_util.ts";
    import { gpx } from "#lib/vendor/toGeoJSON/toGeoJSON.js";
    import JSZip from "jszip";
    import { type Snippet } from "svelte";
    import { _ } from "svelte-i18n";
    import Dropdown, { type DropdownItem } from "../base/dropdown.svelte";
    import ConfirmModal from "../confirm_modal.svelte";
    import ListSearchModal from "../list/list_search_modal.svelte";
    import TrailExportModal from "./trail_export_modal.svelte";
    import TrailBulkEditModal, {
        type TrailBulkEditChanges,
    } from "./trail_bulk_edit_modal.svelte";
    import TrailSendModal from "./trail_send_modal.svelte";
    import TrailShareModal from "./trail_share_modal.svelte";
    import TrailDuplicateModal from "./trail_duplicate_modal.svelte";
    import {
        mergeStore,
        processMergeQueue,
        type Merge,
    } from "#lib/stores/trail_merge_store.svelte.ts";
    import TrailMergeModal from "./trail_merge_modal.svelte";
    import type { MergeSelection, MergeSettings } from "./trail_merge_types.ts";
    import MergeDialog from "#lib/components/trail/trail_merge_dialog.svelte";
    import { trail_merge } from "#lib/stores/trail_merge_api.ts";
    import { hasSendCapablePlugin } from "#lib/stores/plugin_store.ts";
    import {
        elevation_correct,
        elevationAction,
        elevationErrorKey,
        elevationRecordState,
        hasLocalAuthor,
        planElevationBulk,
        runElevationBulk,
        terrain_available,
        type ElevationBulkPlan,
    } from "#lib/stores/elevation_store.ts";
    import type {
        ElevationCorrection,
        ElevationDirection,
        ElevationRecordState,
    } from "#lib/models/elevation.ts";

    export interface MergeResult {
        targetTrail: Trail;
        deletedTrailIds: string[];
        successfulMergeCount: number;
    }

    interface Props {
        trails?: Set<Trail> | undefined;
        mode: "overview" | "map" | "list" | "multi-select";
        toggle?: Snippet<[any]>;
        showMergeDialog?: boolean;
        onDelete?: () => void;
        onShare?: () => void;
        onUpdate?: (updatedTrails?: Trail[]) => void;
        onMerge?: (result: MergeResult) => void;
        /** The surface knows the viewer blocked the trail's author; a trail record that carries the viewer's block says so itself. */
        authorBlocked?: boolean;
        /** What follows a block made from this menu or from the report dialog; without it a toast confirms. */
        onBlocked?: OnBlocked;
        /** What follows "Unblock user"; without it the block is removed and a toast confirms. */
        onUnblock?: () => void | Promise<void>;
        /** The actor to report and block when the surface knows it better than the trail, as a profile does for the trails of another server. */
        author?: { id: string; acct: string };
        /** Loads this server's copy of the trail before it is reported, for a trail that came from another server's answer. */
        resolveTrail?: () => Promise<Trail>;
    }

    let {
        trails,
        mode,
        toggle,
        showMergeDialog = true,
        onDelete,
        onShare,
        onUpdate,
        onMerge,
        authorBlocked = false,
        onBlocked,
        onUnblock,
        author,
        resolveTrail,
    }: Props = $props();

    let confirmModal: ConfirmModal;
    let listSelectModal: ListSearchModal;
    let trailExportModal: TrailExportModal;
    let trailSendModal: TrailSendModal;
    let trailShareModal: TrailShareModal;
    let trailMergeModal: TrailMergeModal;
    let trailBulkEditModal: TrailBulkEditModal;
    let trailDuplicateModal: TrailDuplicateModal;

    let lists: List[] = $state([]);

    let loading: boolean = $state(false);
    let triggerButton: HTMLButtonElement | undefined = $state();

    let terrainAvailable = $state(false);

    let elevationProgress: { done: number; total: number } | null = $state(null);

    function trailElevationState(candidate: Trail): ElevationRecordState {
        return elevationRecordState(
            candidate,
            canEditTrail(candidate) && hasLocalAuthor(candidate),
        );
    }

    function bulkElevationPlan(): ElevationBulkPlan | null {
        if (!isMultiselectMode() || !allowBulkEdit()) {
            return null;
        }

        const selected = [...(trails ?? [])].filter((candidate) => candidate.id);
        return planElevationBulk(
            selected.map((candidate) => candidate.id!),
            Object.fromEntries(
                selected.map((candidate) => [
                    candidate.id!,
                    trailElevationState(candidate),
                ]),
            ),
            terrainAvailable,
        );
    }

    async function loadTerrainAvailable() {
        terrainAvailable = await terrain_available();
    }

    function singleElevationDirection(): ElevationDirection | null {
        const candidate = trail();
        if (!allowEdit() || !candidate?.id) {
            return null;
        }

        return elevationAction(trailElevationState(candidate), terrainAvailable);
    }

    function withCorrection(candidate: Trail, correction: ElevationCorrection): Trail {
        return {
            ...candidate,
            elevation_gain: correction.elevation_gain,
            elevation_loss: correction.elevation_loss,
            elevation_dem: correction.elevation_dem,
            file_has_elevation: correction.file_has_elevation,
        };
    }

    function elevationItem(
        direction: ElevationDirection,
    ): Pick<DropdownItem, "text" | "icon"> {
        return {
            text: $_(
                direction === "dem"
                    ? "update-elevation-with-terrain-data"
                    : "reset-elevation-data",
            ),
            icon: direction === "dem" ? "mountain" : "rotate-left",
        };
    }

    function canEditTrail(candidate: Trail | undefined): boolean {
        if (!candidate || !$currentUser) {
            return false;
        }

        return (
            candidate.expand?.author?.id === $currentUser.actor ||
            Boolean(
                candidate.expand?.trail_share_via_trail?.some(
                    (s) =>
                        s.permission == "edit" &&
                        s.actor == $currentUser.actor,
                ),
            )
        );
    }

    function getMergeTarget(): Trail | undefined {
        if (!trails || trails.size === 0) {
            return undefined;
        }

        for (const candidate of trails) {
            if (
                candidate.expand?.summit_logs_via_trail &&
                candidate.expand.summit_logs_via_trail.length > 0
            ) {
                return candidate;
            }
        }

        return [...trails][0];
    }

    function allowEdit(): boolean {
        return (
            hasTrail() &&
            !isMultiselectMode() &&
            canEditTrail(trail())
        );
    }

    function allowMerge(): boolean {
        if (!hasTrail() || !isMultiselectMode() || !Boolean($currentUser)) {
            return false;
        }

        const targetTrail = getMergeTarget();
        if (!canEditTrail(targetTrail)) {
            return false;
        }

        for (const cTrail of trails ?? []) {
            if (cTrail.id === targetTrail?.id) {
                continue;
            }

            if (!allowDeleteTrail(cTrail)) {
                return false;
            }
        }

        return true;
    }

    function allowFindSimilarTrails(): boolean {
        return hasTrail() && !isMultiselectMode() && Boolean($currentUser) && hasGpx() && isFromCurrentUser(trail());
    }

    function majorityOfSelectedTrailsArePublic(): boolean {
        if (trails === undefined || trails.size === 0) return false;

        if (!Boolean($currentUser)) return false;

        let publicCount = 0;

        for (const cTrail of trails) {
            if (!canEditTrail(cTrail)) {
                return false;
            }

            if (cTrail.public) {
                publicCount += 1;
            }
        }
        return publicCount >= trails.size / 2;
    }

    function allowCopy(): boolean {
        if ((trails?.size ?? 0) > 1) return false;

        return hasTrail() && !isMultiselectMode();
    }

    function allowSend(): boolean {
        return (
            hasTrail() &&
            !isMultiselectMode() &&
            hasGpx() &&
            Boolean($currentUser) &&
            $hasSendCapablePlugin
        );
    }

    function allowPublish(): boolean {
        if (mode !== "multi-select") return false;

        if (trails === undefined || trails.size === 0) return false;

        if (!Boolean($currentUser)) {
            return false;
        }

        for (const cTrail of trails) {
            if (!canEditTrail(cTrail)) {
                return false;
            }
        }

        return true;
    }

    function allowBulkEdit(): boolean {
        return allowPublish();
    }

    function selectedCategorySelection():
        | TrailBulkEditChanges["category"]
        | undefined {
        if (!trails || trails.size === 0) {
            return undefined;
        }

        const selectedTrails = [...trails];
        const firstCategory =
            selectedTrails[0]?.category ??
            selectedTrails[0]?.expand?.category?.id ??
            selectedTrails[0]?.expand?.subcategory?.category ??
            "";
        const firstSubcategory =
            selectedTrails[0]?.subcategory ??
            selectedTrails[0]?.expand?.subcategory?.id ??
            "";

        if (!firstCategory) {
            return undefined;
        }

        const allSame = selectedTrails.every((candidate) => {
            const category =
                candidate.category ??
                candidate.expand?.category?.id ??
                candidate.expand?.subcategory?.category ??
                "";
            const subcategory =
                candidate.subcategory ?? candidate.expand?.subcategory?.id ?? "";

            return (
                category === firstCategory &&
                subcategory === firstSubcategory
            );
        });

        if (!allSame) {
            return undefined;
        }

        return {
            category: firstCategory,
            subcategory: firstSubcategory,
        };
    }

    function selectedDifficulty():
        | TrailBulkEditChanges["difficulty"]
        | undefined {
        if (!trails || trails.size === 0) {
            return undefined;
        }

        const selectedTrails = [...trails];
        const firstDifficulty = selectedTrails[0]?.difficulty;
        if (!firstDifficulty) {
            return undefined;
        }

        if (
            !selectedTrails.every(
                (candidate) => candidate.difficulty === firstDifficulty,
            )
        ) {
            return undefined;
        }

        return firstDifficulty;
    }

    function dropdownItems(): DropdownItem[] {
        const separator = (value: string): DropdownItem => ({
            text: "",
            value,
            separator: true,
        });
        const allowListManagement = isFromCurrentUser();
        const allowShareSingleTrail = !isMultiselectMode() && isFromCurrentUser();
        const allowSingleOutput = canExport();

        if (isMultiselectMode()) {
            return [
                ...(allowBulkEdit()
                    ? [
                          {
                              text: $_("adjust"),
                              value: "bulk-edit",
                              icon: "pen",
                          },
                      ]
                    : []),
                ...(bulkElevationPlan() !== null
                    ? [
                          {
                              ...elevationItem(bulkElevationPlan()!.direction),
                              value: "elevation-bulk",
                          },
                      ]
                    : []),
                ...(allowMerge()
                    ? [{ text: $_("link"), value: "merge", icon: "link" }]
                    : []),
                ...((allowBulkEdit() || allowMerge()) &&
                (canExport() || allowListManagement || allowPublish() || allowDelete())
                    ? [separator("sep-multi-actions")]
                    : []),
                ...(canExport()
                    ? [
                          {
                              text: $_("export"),
                              value: "download",
                              icon: "download",
                          },
                      ]
                    : []),
                ...(!allowListManagement
                    ? []
                    : [
                          {
                              text: $_("add-to-list"),
                              value: "list",
                              icon: "bookmark",
                          },
                      ]),
                ...(((canExport() || allowListManagement) && (allowPublish() || allowDelete()))
                    ? [separator("sep-multi-visibility")]
                    : []),
                ...(allowPublish()
                    ? [
                          {
                              text: `${majorityOfSelectedTrailsArePublic() ? $_("set-private") : $_("set-public")}`,
                              value: "publish",
                              icon: majorityOfSelectedTrailsArePublic()
                                  ? "lock"
                                  : "globe",
                          },
                      ]
                    : []),
                ...(allowDelete()
                    ? [
                          separator("sep-multi-danger"),
                          {
                              text: $_("delete"),
                              value: "delete",
                              icon: "trash",
                              danger: true,
                          },
                      ]
                    : []),
            ];
        }

        return [
            ...(hasTrail()
                ? [
                      mode == "overview" || mode == "multi-select"
                          ? {
                                text: $_("show-on-map"),
                                value: "show",
                                icon: "map",
                            }
                          : {
                                text: $_("show-in-overview"),
                                value: "show",
                                icon: "table-columns",
                            },
                      {
                          text: $_("directions"),
                          value: "direction",
                          icon: "car",
                      },
                  ]
                : []),
            ...((hasTrail() && (allowEdit() || allowFindSimilarTrails() || allowCopy()))
                ? [separator("sep-single-edit")]
                : []),
            ...(allowEdit()
                ? [
                      {
                          text: $_("edit"),
                          value: "edit",
                          icon: "pen",
                      },
                  ]
                : []),
            ...(singleElevationDirection() !== null
                ? [
                      {
                          ...elevationItem(singleElevationDirection()!),
                          value: "elevation",
                      },
                  ]
                : []),
            ...(allowFindSimilarTrails()
                ? [
                      {
                          text: $_("find-similar-trails"),
                          value: "find-similar-trails",
                          icon: "link",
                      },
                  ]
                : []),
            ...(allowCopy()
                ? [
                      {
                          text: $_("duplicate"),
                          value: "copy",
                          icon: "copy",
                      },
                  ]
                : []),
            ...((allowListManagement || allowShareSingleTrail || allowPublish())
                ? [separator("sep-single-organize")]
                : []),
            ...(!allowListManagement
                ? []
                : [
                      {
                          text: $_("add-to-list"),
                          value: "list",
                          icon: "bookmark",
                      },
                  ]),
            ...(!allowShareSingleTrail
                ? []
                : [
                      {
                          text: $_("share"),
                          value: "share",
                          icon: "share",
                      },
                  ]),
            ...(allowPublish()
                ? [
                      {
                          text: `${majorityOfSelectedTrailsArePublic() ? $_("set-private") : $_("set-public")}`,
                          value: "publish",
                          icon: majorityOfSelectedTrailsArePublic()
                              ? "lock"
                              : "globe",
                      },
                  ]
                : []),
            ...((allowSingleOutput || allowDelete())
                ? [separator("sep-single-output")]
                : []),
            ...(canExport()
                ? [
                      {
                          text: $_("export"),
                          value: "download",
                          icon: "download",
                      },
                  ]
                : []),
            ...(allowSend()
                ? [
                      {
                          text: $_("send-to"),
                          value: "send-to",
                          icon: "upload",
                      },
                  ]
                : []),
            ...(!isMultiselectMode()
                ? [
                      {
                          text: $_("print"),
                          value: "print",
                          icon: "print",
                      },
                  ]
                : []),
            ...(allowReport()
                ? [
                      separator("sep-single-report"),
                      {
                          text: $_("report-trail"),
                          value: "report",
                          icon: "flag",
                      },
                      isAuthorBlocked()
                          ? {
                                text: $_("unblock-user"),
                                value: "unblock",
                                icon: "unlock",
                            }
                          : {
                                text: $_("block-user"),
                                value: "block",
                                icon: "ban",
                            },
                  ]
                : []),
            ...(allowDelete()
                ? [
                      separator("sep-single-danger"),
                      {
                          text: $_("delete"),
                          value: "delete",
                          icon: "trash",
                          danger: true,
                      },
                  ]
                : []),
        ];
    }

    function isAuthorBlocked(): boolean {
        return authorBlocked || !!trail()?.viewer_block;
    }

    function allowReport(): boolean {
        return (
            mode !== "multi-select" &&
            $currentUser != null &&
            hasTrail() &&
            trailReportTarget(trail()!, author) !== null &&
            (author?.id ?? authorId(trail()!)) !== $currentUser.actor
        );
    }

    function authorId(t: Trail): string {
        return t.expand?.author?.id ?? t.author;
    }

    let resolving = false;

    // A second choice while the first one loads the trail does nothing.
    async function reportTrail() {
        if (resolving) return;
        const opener = triggerButton ?? (document.activeElement as HTMLElement | null);

        let reported = trail()!;
        if (resolveTrail) {
            resolving = true;
            try {
                reported = await resolveTrail();
            } catch {
                show_toast({
                    type: "error",
                    icon: "close",
                    text: $_("report-error-unavailable"),
                });
                return;
            } finally {
                resolving = false;
            }
        }

        const subject = trailReportTarget(reported, author);
        if (!subject) {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("report-error-unavailable"),
            });
            return;
        }
        openReport({
            ...subject,
            authorBlocked: isAuthorBlocked(),
            onblocked: onBlocked,
            returnFocus: opener,
        });
    }

    function isMultiselectMode(): boolean {
        return trails !== undefined && trails.size > 1;
    }

    function hasTrail(): boolean {
        return (
            trails !== undefined &&
            trails.size > 0 &&
            [...trails][0] !== undefined
        );
    }

    function hasGpx(): boolean {
        if (!hasTrail()) return false;

        for (const gTrail of trails!) {
            if (gTrail.gpx) return true;
        }

        return false;
    }

    function canExport(): boolean {
        return hasGpx();
    }

    function trailId(): string | undefined {
        return trail()?.id;
    }

    function getTrails(): Set<Trail> | undefined {
        return trails;
    }

    function trail(): Trail | undefined {
        return hasTrail() ? [...trails!][0] : undefined;
    }

    function isFromCurrentUser(uTrail?: Trail): boolean {
        if (!$currentUser) {
            return false;
        }
        if (uTrail !== undefined) {
            return uTrail.expand?.author?.id === $currentUser?.actor;
        } else if (trails !== undefined && trails.size > 0) {
            for (const sTrail of trails) {
                if (sTrail.expand?.author?.id === $currentUser?.actor) {
                    return true;
                }
            }
        }

        return false;
    }

    function allowDelete(): boolean {
        return isFromCurrentUser();
    }

    function allowDeleteTrail(dTrail?: Trail): boolean {
        return isFromCurrentUser(dTrail);
    }

    async function handleDropdownClick(item: { text: string; value: any }) {
        if (!trail()) {
            return;
        }

        const handle = page.params.handle ?? handleFromRecordWithIRI(trail());

        const ddVal = item.value as string;

        if (ddVal == "show") {
            if (hasTrail()) {
                const url =
                    mode == "overview" || mode == "multi-select"
                        ? `/map/trail/${handle}/${trailId()}`
                        : `/trail/view/${handle}/${trailId()}`;

                goto(url + "?" + page.url.searchParams);
            }
        } else if (ddVal == "report") {
            await reportTrail();
        } else if (ddVal == "block") {
            const subject = trailReportTarget(trail()!, author);
            if (subject) {
                confirmBlock({
                    actorId: subject.authorId,
                    acct: subject.acct,
                    onblocked: onBlocked,
                    returnFocus: triggerButton ?? undefined,
                });
            }
        } else if (ddVal == "unblock") {
            const subject = trailReportTarget(trail()!, author);
            if (onUnblock) {
                await onUnblock();
            } else if (subject) {
                await unblockViewerBlock(trail()!.viewer_block, subject.acct);
            }
        } else if (ddVal == "list") {
            lists = (
                await lists_index(
                    { q: "", author: $currentUser?.actor ?? "" },
                    1,
                    -1,
                )
            ).items;
            listSelectModal.openModal();
        } else if (ddVal == "direction") {
            if (hasTrail()) {
                window
                    .open(
                        `https://www.openstreetmap.org/directions?to=${trail()!.lat},${trail()!.lon}`,
                        "_blank",
                    )
                    ?.focus();
            }
        } else if (ddVal == "print") {
            if (hasTrail()) {
                goto(
                    `/map/trail/${handle}/${trailId()}/print?${page.url.searchParams}`,
                );
            }
        } else if (ddVal == "share") {
            trailShareModal.openModal();
        } else if (ddVal == "send-to") {
            trailSendModal.openModal();
        } else if (ddVal == "download") {
            trailExportModal.openModal();
        } else if (ddVal == "edit") {
            if (hasTrail()) {
                goto(`/trail/edit/${trailId()}`);
            }
        } else if (ddVal == "elevation") {
            await correctSingleTrailElevation();
        } else if (ddVal == "elevation-bulk") {
            await correctSelectedTrailsElevation();
        } else if (ddVal == "copy") {
            if (hasTrail()) {
                const sourceTrail = trail()!;
                trailDuplicateModal.openModal(sourceTrail, isFromCurrentUser(sourceTrail));
            }
        } else if (ddVal == "publish") {
            updateTrailsVisibility();
        } else if (ddVal == "bulk-edit") {
            trailBulkEditModal.openModal();
        } else if (ddVal == "delete") {
            confirmModal.openModal();
        } else if (item.value == "merge") {
            await trailMergeModal.openModal(Array.from(trails ?? []));
        } else if (item.value == "find-similar-trails") {
            if (trail()) {
                await trailMergeModal.openSimilarTrailsModal(trail()!);
            }
        }
    }

    async function correctSingleTrailElevation() {
        const t = trail();
        const direction = singleElevationDirection();
        if (!t?.id || !direction || loading) {
            return;
        }

        loading = true;
        try {
            const result = await elevation_correct("trails", t.id, direction);
            show_toast({
                type: "success",
                icon: "check",
                text: $_("elevation-updated"),
            });
            onUpdate?.([withCorrection(t, result)]);
        } catch (e) {
            console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: $_(elevationErrorKey(e)),
            });
        } finally {
            loading = false;
        }
    }

    async function correctSelectedTrailsElevation() {
        const plan = bulkElevationPlan();
        if (!plan || loading) {
            return;
        }

        const selected = [...(trails ?? [])];

        loading = true;
        elevationProgress = { done: 0, total: plan.apply.length };
        const result = await runElevationBulk(
            plan,
            (id, direction) => elevation_correct("trails", id, direction),
            (done, total) => (elevationProgress = { done, total }),
        );
        loading = false;
        elevationProgress = null;

        const updatedCount = result.updated.length;
        const failedCount = result.failed.length;
        show_toast(
            {
                type:
                    failedCount === 0
                        ? "success"
                        : updatedCount > 0
                          ? "warning"
                          : "error",
                icon:
                    failedCount === 0
                        ? "check"
                        : updatedCount > 0
                          ? "triangle-exclamation"
                          : "close",
                text: $_("elevation-bulk-summary", {
                    values: {
                        updated: updatedCount,
                        failed: failedCount,
                        skipped: result.skipped.length,
                    },
                }),
            },
            6000,
        );
        if (failedCount > 0) {
            console.error("Elevation update failed for", result.failed);
        }

        const correctionById = new Map(
            result.updated.map((correction) => [correction.id, correction]),
        );
        const updatedTrails: Trail[] = selected
            .filter((candidate) => candidate.id && correctionById.has(candidate.id))
            .map((candidate) =>
                withCorrection(candidate, correctionById.get(candidate.id!)!),
            );
        if (updatedTrails.length > 0) {
            onUpdate?.(updatedTrails);
        }
    }

    async function mergeTrails(settings: MergeSettings, selection: MergeSelection) {
        let trailTarget = selection.targetTrail;
        if (!trailTarget.id) {
            return;
        }

        if (!trailTarget.expand) {
            trailTarget = await trails_show(trailTarget.id);
        }

        for (const t of selection.sourceTrails) {
            if (t.id === trailTarget.id) continue;

            const u: Merge = {
                trailTarget: trailTarget,
                trailSource: t,
                progress: 0,
                status: "enqueued",
                settings: settings,
                function: trails_merge_backend
            };
            mergeStore.enqueuedMerges.push(u);
        }

        const completedBeforeRun = mergeStore.completedMerges.length;
        await processMergeQueue();
        const completedThisRun = mergeStore.completedMerges.slice(completedBeforeRun);
        const successfulMerges = completedThisRun.filter(
            (merge) => merge.status === "success",
        );
        const successfulThisRun = successfulMerges.length;

        if (settings.delete && successfulThisRun > 0) {
            onMerge?.({
                targetTrail: trailTarget,
                deletedTrailIds: successfulMerges
                    .map((merge) => merge.trailSource.id)
                    .filter((id): id is string => Boolean(id)),
                successfulMergeCount: successfulThisRun,
            });
        }
    }

    async function trails_merge_backend(trailTarget: Trail, trailSource: Trail, settings: MergeSettings, onProgress?: (progress: number) => void) {
        if (!trailTarget.id || !trailSource.id) {
            throw new Error($_("error-merging-trail"));
        }

        onProgress?.(0.2);
        await trail_merge(trailSource.id, trailTarget.id, settings);
        onProgress?.(1);
    }
    async function updateTrailsVisibility() {
        const newVisibility = !majorityOfSelectedTrailsArePublic();

        loading = true;
        for (const cTrail of trails ?? []) {
            if (!cTrail) continue;

            if (!cTrail.expand?.author?.id) continue;

            const origTrail: Trail = {
                ...cTrail,
                author: cTrail.expand!.author!.id,
            };
            const updatedTrail: Trail = {
                ...origTrail,
                public: newVisibility,
            };

            try {
                await trails_update(
                    origTrail,
                    updatedTrail,
                    undefined,
                    undefined,
                    ["tags", "category"],
                );
            } catch (e) {
                console.error(e);

                show_toast({
                    type: "error",
                    icon: "close",
                    text: `${$_("error-saving-trail")}: ${cTrail.name}`,
                });
            }
        }

        loading = false;
        onUpdate?.();
    }

    async function updateTrailsBulk(changes: TrailBulkEditChanges) {
        loading = true;
        let updatedCount = 0;
        const updatedTrails: Trail[] = [];

        for (const cTrail of trails ?? []) {
            if (!cTrail || !canEditTrail(cTrail)) continue;
            if (!cTrail.expand?.author?.id) continue;

            const origTrail: Trail = {
                ...cTrail,
                author: cTrail.expand.author.id,
            };
            const updatedTrail: Trail = {
                ...origTrail,
                ...(changes.category
                    ? {
                          category: changes.category.category,
                          subcategory: changes.category.subcategory,
                      }
                    : {}),
                ...(changes.difficulty
                    ? { difficulty: changes.difficulty }
                    : {}),
            };

            try {
                const updated = await trails_update(
                    origTrail,
                    updatedTrail,
                    undefined,
                    undefined,
                    ["tags"],
                );
                updatedTrails.push(updated);
                updatedCount += 1;
            } catch (e) {
                console.error(e);

                show_toast({
                    type: "error",
                    icon: "close",
                    text: `${$_("error-saving-trail")}: ${cTrail.name}`,
                });
            }
        }

        loading = false;
        if (updatedCount > 0) {
            show_toast({
                type: "success",
                icon: "check",
                text: $_("bulk-edit-updated-trails", {
                    values: { n: updatedCount },
                }),
            });
        }
        onUpdate?.(updatedTrails);
    }

    async function exportTrails(exportSettings: {
        fileFormat: "gpx" | "json";
        photos: boolean;
        summitLog: boolean;
    }) {
        if (trails !== undefined && trails.size > 0) {
            for (const cTrail of trails) {
                await doExportTrail(exportSettings, cTrail);
            }
        }
    }

    async function doExportTrail(
        exportSettings: {
            fileFormat: "gpx" | "json";
            photos: boolean;
            summitLog: boolean;
        },
        eTrail: Trail,
    ) {
        try {
            if (eTrail !== undefined) {
                let fileData: string = await trail2gpx(
                    eTrail,
                    $currentUser,
                    page.url.searchParams.get("share") ?? undefined,
                );
                if (exportSettings.fileFormat == "json") {
                    fileData = JSON.stringify(
                        gpx(
                            new DOMParser().parseFromString(
                                fileData,
                                "text/xml",
                            ),
                        ),
                    );
                }
                if (!exportSettings.photos && !exportSettings.summitLog) {
                    const blob = new Blob([fileData], {
                        type:
                            exportSettings.fileFormat == "json"
                                ? "application/json"
                                : "application/gpx+xml",
                    });
                    saveAs(blob, `${eTrail.name}.${exportSettings.fileFormat}`);
                } else {
                    const zip = new JSZip();
                    zip.file(
                        `${eTrail.name}.${exportSettings.fileFormat}`,
                        fileData,
                    );
                    if (exportSettings.photos) {
                        const photoFolder = zip.folder($_("photos"));
                        for (const photo of eTrail.photos) {
                            const photoURL = getFileURL(eTrail, photo);
                            const photoBlob = await fetch(photoURL).then(
                                (response) => response.blob(),
                            );
                            const photoData = new File([photoBlob], photo);
                            photoFolder?.file(photo, photoData, {
                                base64: true,
                            });
                        }
                    }
                    if (exportSettings.summitLog) {
                        let summitLogString = "";
                        for (const summitLog of eTrail.expand
                            ?.summit_logs_via_trail ?? []) {
                            summitLogString += `${summitLog.date},${summitLog.text}\n`;
                        }
                        zip.file(
                            `${eTrail.name} - ${$_("summit-book")}.csv`,
                            summitLogString,
                        );
                    }
                    const blob = await zip.generateAsync({ type: "blob" });
                    saveAs(blob, `${eTrail.name}.zip`);
                }
            }
        } catch (e) {
            console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-exporting-trail"),
            });
        }
    }

    async function deleteTrails() {
        if (hasTrail()) {
            loading = true;

            for (const dTrail of trails!) {
                await doDeleteTrail(dTrail);
            }
            loading = false;

            onDelete?.();
        }
    }

    async function doDeleteTrail(dTrail: Trail) {
        if (dTrail === undefined) return;

        if (!allowDeleteTrail(dTrail)) return;

        await trails_delete(dTrail);
    }

    async function handleShareUpdate() {
        onShare?.();
    }

    function duplicateTrail(settings: TrailDuplicateOptions) {
        const sourceTrail = trail();
        if (!sourceTrail?.id) {
            return;
        }

        goto(`/trail/edit/new?${new URLSearchParams({
            orig: sourceTrail.id,
            copyWaypoints: String(settings.waypoints),
            copySummitLogs: String(settings.summitLogs),
            copyTrailPhotos: String(settings.trailPhotos),
            copyWaypointPhotos: String(settings.waypointPhotos),
            copySummitLogPhotos: String(settings.summitLogPhotos),
        })}`);
    }

    async function handleListSelection(list: List) {
        try {
            let deleted = false;
            let multiple = false;

            if (hasTrail()) {
                multiple = true;
                for (const lTrail of trails!) {
                    if (await doHandleListSelection(list, lTrail)) {
                        deleted = true;
                    }
                }
            }

            if (deleted) {
                show_toast({
                    type: "success",
                    icon: "check",
                    text: multiple
                        ? `${$_("removed-trails-from")} "${list.name}"`
                        : `${$_("removed-trail-from")} "${list.name}"`,
                });
            } else {
                show_toast({
                    type: "success",
                    icon: "check",
                    text: multiple
                        ? `${$_("added-trails-to")} "${list.name}"`
                        : `${$_("added-trail-to")} "${list.name}"`,
                });
            }
        } catch (e) {
            console.error(e);

            show_toast({
                type: "error",
                icon: "close",
                text: "Error adding trail to list.",
            });
        }
    }

    async function doHandleListSelection(
        list: List,
        lTrail: Trail,
    ): Promise<boolean> {
        if (list.trails?.includes(lTrail.id!)) {
            if (listContainsAllTrails(list)) {
                await lists_remove_trail(list, lTrail);
                return true;
            }
        } else {
            await lists_add_trail(list, lTrail);
        }

        return false;
    }
    function listContainsAllTrails(list: List): boolean {
        if (trails === undefined) {
            return false;
        } else if (list.trails !== undefined) {
            for (const lTrail of trails) {
                if (!list.trails!.includes(lTrail.id!)) return false;
            }

            return true;
        }

        return false;
    }
</script>

{#if dropdownItems().some(item => !item.separator)}
<Dropdown
    items={dropdownItems()}
    onchange={(item) => handleDropdownClick(item)}
    onmenuopen={loadTerrainAvailable}
>
    {#snippet children({ toggleMenu: openDropdown, isOpen })}
        {#if toggle}{@render toggle({
                toggleMenu: openDropdown,
                loading,
                isOpen,
                progress: elevationProgress,
            })}
        {:else if loading}
            <div class:w-16={isMultiselectMode()}></div>
            <div class="spinner light:spinner-dark"></div>
            {#if elevationProgress}
                <span class="text-sm tabular-nums" aria-hidden="true"
                    >{elevationProgress.done} / {elevationProgress.total}</span
                >
                <span class="sr-only" aria-live="polite"
                    >{$_("elevation-progress", {
                        values: {
                            done: elevationProgress.done,
                            total: elevationProgress.total,
                        },
                    })}</span
                >
            {/if}
        {:else if mode == "multi-select"}
            <button
                aria-label="Open dropdown"
                class="btn-primary shrink-0 font-medium!"
                onclick={openDropdown}
            >
                <span
                    >{trails?.size}
                    {$_("selected")}
                    <i class="fa fa-caret-down ml-1"></i></span
                >
            </button>
        {:else}
            <button
                aria-label={$_("more-actions")}
                aria-haspopup="menu"
                aria-expanded={isOpen}
                class="btn-primary rounded-full! h-12 w-12"
                bind:this={triggerButton}
                onclick={openDropdown}
            >
                <i class="fa fa-ellipsis-vertical"></i>
            </button>
        {/if}
    {/snippet}
</Dropdown>
{/if}

<ConfirmModal
    text={$_("delete-trail-confirm")}
    bind:this={confirmModal}
    onconfirm={deleteTrails}
></ConfirmModal>
<ListSearchModal
    {lists}
    trails={getTrails()}
    bind:this={listSelectModal}
    onchange={(list) => handleListSelection(list)}
></ListSearchModal>
<TrailExportModal
    bind:this={trailExportModal}
    onexport={(settings) => exportTrails(settings)}
></TrailExportModal>
<TrailShareModal
    trail={trail()}
    onsave={handleShareUpdate}
    bind:this={trailShareModal}
></TrailShareModal>
<TrailDuplicateModal
    bind:this={trailDuplicateModal}
    onduplicate={(settings) => duplicateTrail(settings)}
></TrailDuplicateModal>
<TrailSendModal
    trail={trail()}
    share={page.url.searchParams.get("share") ?? undefined}
    bind:this={trailSendModal}
></TrailSendModal>
<TrailMergeModal
    bind:this={trailMergeModal}
    onmerge={(settings, selection) => mergeTrails(settings, selection)}
></TrailMergeModal>
<TrailBulkEditModal
    selectedCount={trails?.size ?? 0}
    initialCategorySelection={selectedCategorySelection()}
    initialDifficulty={selectedDifficulty()}
    bind:this={trailBulkEditModal}
    onapply={(changes) => updateTrailsBulk(changes)}
></TrailBulkEditModal>

{#if showMergeDialog}<MergeDialog />{/if}
