<script lang="ts">
    import Button from "#lib/components/base/button.svelte";
    import Datepicker from "#lib/components/base/datepicker.svelte";
    import Select from "#lib/components/base/select.svelte";
    import TextField from "#lib/components/base/text_field.svelte";
    import Toggle from "#lib/components/base/toggle.svelte";
    import ListSearchModal from "#lib/components/list/list_search_modal.svelte";
    import SummitLogCard from "#lib/components/summit_log/summit_log_card.svelte";
    import SummitLogModal from "#lib/components/summit_log/summit_log_modal.svelte";
    import MapWithElevationMaplibre from "#lib/components/trail/map_with_elevation_maplibre.svelte";
    import PhotoPicker from "#lib/components/photo/photo_picker.svelte";
    import TrailAnchorList from "#lib/components/trail/trail_anchor_list.svelte";
    import WaypointCard from "#lib/components/waypoint/waypoint_card.svelte";
    import WaypointMergeModal, {
        type WaypointMergeOptions,
    } from "#lib/components/waypoint/waypoint_merge_modal.svelte";
    import WaypointModal from "#lib/components/waypoint/waypoint_modal.svelte";
    import { SummitLogCreateSchema } from "#lib/models/api/summit_log_schema.ts";
    import { TrailCreateSchema } from "#lib/models/api/trail_schema.ts";
    import { WaypointCreateSchema } from "#lib/models/api/waypoint_schema.ts";
    import GPX from "#lib/models/gpx/gpx.ts";
    import type { List } from "#lib/models/list.ts";
    import { SummitLog } from "#lib/models/summit_log.ts";
    import { Trail } from "#lib/models/trail.ts";
    import type { RoutingOptions, ValhallaAnchor } from "#lib/models/valhalla.ts";
    import type { OverpassPopupActionFactory } from "#lib/vendor/maplibre-layer-manager/overpass-layer.ts";
    import { type OverpassPopupAction } from "#lib/util/maplibre_util.ts";
    import { Waypoint } from "#lib/models/waypoint.ts";
    import {
        lists_add_trail,
        lists_remove_trail,
    } from "#lib/stores/list_store.ts";
    import { summitLog } from "#lib/stores/summit_log_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import {
        trail,
        trails_create,
        trails_update,
        shownTrailPhotos,
    } from "#lib/stores/trail_store.ts";
    import {
        valhallaStore,
        calculateRouteBetween,
        clearAnchors,
        clearRoute,
        deleteFromRoute,
        editRoute,
        insertIntoRoute,
        normalizeRouteTime,
        recalculateHeight,
        rememberMovingDuration,
        resetRoute,
        reverseRoute,
        setRoute,
        splitSegment,
        undo,
        redo,
        revertRouteChange,
        clearUndoRedoStack,
    } from "#lib/stores/valhalla_store.svelte.ts";
    import { waypoint } from "#lib/stores/waypoint_store.ts";
    import { getFileURL } from "#lib/util/file_util.ts";
    import {
        formatDistance,
        formatElevation,
        formatTimeHHMM,
    } from "#lib/util/format_util.ts";
    import { cropGPX, fromFile, gpx2trail } from "#lib/util/gpx_util.ts";
    import { invalidFields } from "#lib/util/form_util.ts";
    import { getCoordinateAtDistance, hasCropInterpolationBasis } from "#lib/models/gpx/crop.ts";
    import { routeToStoredGpx, splitTrackSegmentsAtAnchors, storedDurationMs } from "#lib/util/gpx_segment_util.ts";

    import { beforeNavigate } from "$app/navigation";
    import { page } from "$app/state";
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import Combobox, {
        type ComboboxItem,
    } from "#lib/components/base/combobox.svelte";
    import type { DropdownItem } from "#lib/components/base/dropdown.svelte";
    import Editor from "#lib/components/base/editor.svelte";
    import Search, {
        type SearchItem,
    } from "#lib/components/base/search.svelte";
    import RouteEditor from "#lib/components/trail/route_editor.svelte";
    import { TagCreateSchema } from "#lib/models/api/tag_schema.ts";
    import { Tag } from "#lib/models/tag.ts";
    import {
        searchLocationReverse,
        searchLocations,
    } from "#lib/stores/search_store.ts";
    import { tags_index } from "#lib/stores/tag_store.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { designSelectableCategories } from "#lib/util/category_util.ts";
    import {
        dateInputValue,
    } from "#lib/util/date_util.ts";
    import { getIconForLocation } from "#lib/util/icon_util.ts";
    import { normalizeNewTagName } from "#lib/util/tag_name.ts";
    import {
        createAnchorMarker,
        createEditTrailMapPopup,
        FontawesomeMarker,
    } from "#lib/util/maplibre_util.ts";
    import {
        renderValhallaAnchorMarker,
        valhallaAnchorTitle,
    } from "#lib/util/valhalla_anchor_util.ts";
    import { prepareWaypointDevicePhotos, DEVICE_PHOTO_ACCEPT } from "#lib/util/waypoint_device_photo_util.ts";
    import { markAssetFileMetadata } from "#lib/stores/asset_store.ts";
    import { APIError } from "#lib/util/api_util.ts";
    import PhotoConversionProgress from "#lib/components/photo/photo_conversion_progress.svelte";
    import { MAX_PHOTO_SIZE_BYTES, MAX_WAYPOINT_PHOTOS } from "#lib/util/photo_limits.ts";
    import {
        haversineCumulatedDistanceWgs84,
        MIN_STORED_DISTANCE_METERS,
    } from "#lib/vendor/maplibre-elevation-profile/tools.ts";
    import { validator } from "#lib/vendor/felte-validator-zod/index.ts";
    import cryptoRandomString from "crypto-random-string";
    import { createForm } from "felte";
    import {
        completionDateValue,
        copyTrailEditorValues,
        initialTrailFormValues,
        preserveExistingWaypointDistances,
        sameTrailEditorFields,
        snapshotTrailEditorFields,
    } from "#lib/util/trail_editor_util.ts";
    import * as M from "maplibre-gl";
    import { onDestroy, onMount, untrack } from "svelte";
    import { _, locale } from "svelte-i18n";
    import { backInOut } from "svelte/easing";
    import { fly } from "svelte/transition";
    import { z } from "zod";
    import Track from "#lib/models/gpx/track.ts";
    import TrackSegment from "#lib/models/gpx/track-segment.ts";
    import ConfirmModal from "#lib/components/confirm_modal.svelte";
    import CategoryPicker from "#lib/components/trail/category_picker.svelte";

    let { data } = $props();

    let map: M.Map | undefined = $state();
    let mapWithElevation: MapWithElevationMaplibre | undefined = $state();
    let mapPopup: M.Popup | undefined;
    let mapTrail: Trail[] = $state([]);
    let lists = $state(untrack(() => data.lists));
    // For the federation hints: whether the stored trail is public, and what
    // the toggle started at, which for a new trail is the privacy default.
    // Only moving the toggle away from where it started explains publishing.
    let savedPublic = $state(untrack(() => !!data.trail.id && data.trail.public));
    let startPublic = $state(
        untrack(() =>
            data.trail.id
                ? data.trail.public
                : page.data.settings?.privacy?.trails === "public",
        ),
    );

    let waypointModal: WaypointModal;
    let waypointMergeModal: WaypointMergeModal;
    let summitLogModal: SummitLogModal;
    let listSelectModal: ListSearchModal;
    let markTrailAsCompletedModal: ConfirmModal;
    let replaceRouteModal: ConfirmModal;

    let loading = $state(false);

    let editingBasicInfo: boolean = $state(false);

    let photoFiles: File[] = $state([]);
    let photoPicker: PhotoPicker | undefined;
    let trailForm: HTMLFormElement;
    const editorAddress = untrack(() => page.url.pathname + page.url.search);
    let editorGeneration = 0;
    let editorDestroyed = false;
    let editorNeedsReload = false;
    let routeRevision = 0;

    beforeNavigate(({ from, to }) => {
        if (from?.url.pathname !== to?.url.pathname || from?.url.search !== to?.url.search) editorGeneration++;
    });
    onDestroy(() => { editorDestroyed = true; });

    let gpxFile: File | Blob | null = null;
    const manualDifficulty: NonNullable<Trail["difficulty"]> | "" = untrack(
        () => data.trail.difficulty ?? "",
    );
    let defaultDifficulty = manualDifficulty;
    let difficultyEdited = false;
    const importDifficultyBeforeReset = new WeakMap<
        (typeof valhallaStore.undoStack)[number],
        typeof manualDifficulty
    >();

    let drawingActive = $state(false);
    let showWaypointsWhileDrawing = $state(true);
    let replacingRoute = $state(false);
    let isNewTrail = $derived(page.params.id === "new");
    let shouldStartDrawingOnLoad = $derived(
        Boolean(data.duplicateOptions) || (!isNewTrail && !data.trail.completed),
    );

    function routeCalculationErrorText(error: unknown) {
        if (error instanceof Error && error.message) {
            return error.message;
        }
        return "Error calculating route";
    }
    let overwriteGPX = false;
    let draggingMarker = false;
    
    let pendingWaypointMerge:
        | { incoming: Waypoint; existing: Waypoint }
        | undefined = $state();

    let searchDropdownItems: SearchItem[] = $state([]);
    let selectedSearchLocation: SearchItem | null = $state(null);
    let cropStartMarker: FontawesomeMarker | null = null;
    let cropEndMarker: FontawesomeMarker | null = null;

    // Pending, uncommitted crop. This is PREVIEW state and must never reach
    // $formData — $formData is committed trail state that onSubmit() persists
    // verbatim, so writing a preview into it both destroys whatever the user
    // had typed and lets a Save mid-preview persist cropped metrics next to
    // the uncropped GPX. Only confirmCrop() promotes a preview to committed
    // state, and it does so by mutating the route and letting the normal
    // updateTrailWithRouteData() path recompute the form.
    // Optional to mirror GPXFeature: the format helpers render `-` for a
    // missing value, which is the honest display for a GPX carrying no
    // elevation data. Defaulting to 0 here would invent a reading.
    type CropTotals = {
        distance?: number;
        duration?: number;
        elevationGain?: number;
        elevationLoss?: number;
    };
    let cropPreview: { gpx: GPX; totals: CropTotals } | null = $state(null);
    // Whether the crop panel is open. Together with the interpolation basis
    // this is the single source of truth for crop marker visibility — see the
    // $effect below.
    let cropPanelOpen = $state(false);

    const ClientSummitLogCreateSchema = SummitLogCreateSchema.extend({
        photos: z.array(z.string()).optional(),
        _photos: z.array(z.instanceof(File)).optional(),
        _gpx: z.instanceof(Blob).optional().nullable(),
        _assetLinks: z.array(z.string()).optional(),
        expand: z
            .object({
                gpx_data: z.string().optional(),
            })
            .optional(),
    });

    const ClientWaypointCreateSchema = WaypointCreateSchema.extend({
        photos: z.array(z.string()).optional(),
        _photos: z.array(z.instanceof(File)).optional(),
        _assetLinks: z.array(z.string()).optional(),
    });

    const ClientTrailCreateSchema = TrailCreateSchema.extend({
        // The shared schema already accepts blank. Keep "" in the editor form type
        // so multipart serialization can send it explicitly to clear the grade.
        difficulty: z.literal("").or(TrailCreateSchema.shape.difficulty),
        _assetLinks: z.array(z.string()).optional(),
        photos: z.array(z.string()).optional(),
        expand: z
            .object({
                gpx_data: z.string().optional(),
                summit_logs_via_trail: z
                    .array(ClientSummitLogCreateSchema)
                    .optional(),
                waypoints_via_trail: z
                    .array(
                        ClientWaypointCreateSchema.extend({
                            marker: z.any().optional(),
                            _time: z.date().optional(),
                        }),
                    )
                    .optional(),
                tags: z.array(TagCreateSchema).optional(),
            })
            .optional(),
    });

    let routingOptions: RoutingOptions = $state({
        autoRouting: true,
        modeOfTransport: "pedestrian",
    });
    let routeAnchorListUpdating = $state(false);
    let routeSegments = $state<TrackSegment[]>([]);

    let savedAtLeastOnce = $state(false);
    let waypointPhotoProgress: { file: string; current: number; total: number } | undefined = $state();

    let tagItems: ComboboxItem[] = $state([]);

    function defaultCategoryId() {
        const existingCategory = data.trail.category;
        if (existingCategory) {
            return existingCategory;
        }

        // Pre-select the highest-priority visible category for new trails.
        return (
            designSelectableCategories(
                data.categories,
                data.categoryPreferences,
                $locale,
            )[0]?.id ?? data.categories[0]?.id ?? ""
        );
    }

    function requiresTrailEditorReload(id?: string) {
        if (editorNeedsReload || page.url.pathname + page.url.search !== editorAddress) return true;
        const routeId = page.params.id;
        return (routeId !== "new" || savedAtLeastOnce) &&
            (!id || $trail.id !== id || (routeId !== "new" && routeId !== id));
    }

    function showTrailSaveNoWrite(text: string) {
        show_toast({ type: "error", icon: "close", text }, 10000);
    }

    const {
        form,
        errors,
        data: formData,
        setFields,
    } = createForm<z.infer<typeof ClientTrailCreateSchema>>({
        initialValues: untrack(() =>
            initialTrailFormValues(data.trail, {
                public: page.data.settings?.privacy?.trails === "public",
                category: defaultCategoryId(),
            }),
        ),
        extend: [
            validator({
                schema: ClientTrailCreateSchema,
            }),
            // Felte only fills $errors, and not every field shows its error.
            () => ({
                onSubmitError: ({ errors }) => {
                    if (editorDestroyed || loading) return;
                    if (requiresTrailEditorReload($formData.id)) {
                        showTrailSaveNoWrite($_("trail-save-editor-reload-required"));
                        return;
                    }
                    show_toast({
                        type: "error",
                        icon: "close",
                        text: `${$_("error-saving-trail")}: ${invalidFields(errors).join(", ")}`,
                    });
                },
            }),
        ],
        onSubmit: async (form) => {
            if (loading || editorDestroyed || !trailForm?.isConnected) return;
            if (requiresTrailEditorReload(form.id)) {
                showTrailSaveNoWrite($_("trail-save-editor-reload-required"));
                return;
            }
            loading = true;
            const picker = photoPicker;
            const generation = editorGeneration;
            const htmlForm = trailForm;
            const isCurrentEditor = () => !editorDestroyed && htmlForm.isConnected && editorGeneration === generation &&
                page.url.pathname + page.url.search === editorAddress;
            let photoBatch: File[] | undefined;
            let batchSize = 0;
            let saveStarted = false;
            let updateBaseline: Trail | undefined;
            let publishedResult = false;
            let routeChangedDuringWrite: (() => boolean) | undefined;
            let previouslySavedWaypointIds: (string | undefined)[] = [];
            const publishIfCurrent = (model: Trail) => {
                if (!isCurrentEditor()) return;
                publishedResult = true;
                trail.set(model);
            };
            const fieldsWithCurrentRoute = (model: Trail) => {
                const fields = copyTrailEditorValues(model);
                if (!routeChangedDuringWrite?.()) return fields;
                // The write used an earlier route; keep its acknowledged IDs
                // and attachments, but don't undo a newer edit's metrics.
                const current = $formData;
                preserveExistingWaypointDistances(
                    fields.expand?.waypoints_via_trail,
                    current.expand?.waypoints_via_trail,
                    previouslySavedWaypointIds,
                );
                const start = valhallaStore.route.flatten().at(0);
                return {
                    ...fields,
                    lat: start?.$.lat ?? current.lat,
                    lon: start?.$.lon ?? current.lon,
                    distance: current.distance,
                    duration: current.duration,
                    moving_duration: current.moving_duration,
                    elevation_gain: current.elevation_gain,
                    elevation_loss: current.elevation_loss,
                    expand: { ...fields.expand, gpx_data: current.expand?.gpx_data },
                };
            };
            try {
                if (!isCurrentEditor()) return;
                const creating = page.params.id === "new" && !savedAtLeastOnce;
                const originalTrail = $trail;
                const route = valhallaStore.route;
                const revision = routeRevision;
                const originalGpxFile = gpxFile;
                const submittedFields = picker && snapshotTrailEditorFields(form as Trail);
                form = copyTrailEditorValues(form);

                // Felte captured the statistics at submit. Take the matching
                // track, start point and other live form inputs before waiting.
                const publicField = new FormData(htmlForm).get("public");
                if (!publicField) {
                    form.public = false;
                }
                form.photos = (form.photos ?? []).filter(
                    (p) => !p.startsWith("data:image/svg+xml;base64"),
                );

                // A crop, reverse or deleted leg moves the start of the route.
                const startPoint = route.flatten().at(0);
                if (startPoint) {
                    form.lat = startPoint.$.lat;
                    form.lon = startPoint.$.lon;
                }
                const storedGpx = routeToStoredGpx(route);
                form.expand!.gpx_data = storedGpx;
                const submissionGpx = storedGpx && (overwriteGPX || (creating && !originalGpxFile && startPoint))
                    ? new Blob([storedGpx], { type: "text/xml" }) : originalGpxFile;

                const failedPhotos = picker ? await picker.beginSave() : [];
                if (!isCurrentEditor()) return;
                if (requiresTrailEditorReload(form.id)) {
                    showTrailSaveNoWrite($_("trail-save-editor-reload-required"));
                    return;
                }
                if (failedPhotos.length) {
                    showTrailSaveNoWrite($_("trail-save-photo-preparation-failed", { values: { files: failedPhotos.join(", ") } }));
                    return;
                }
                if (revision !== routeRevision || route !== valhallaStore.route || originalGpxFile !== gpxFile) {
                    showTrailSaveNoWrite($_("trail-save-route-changed-during-photo-preparation"));
                    return;
                }
                if (submittedFields && (!sameTrailEditorFields(submittedFields, snapshotTrailEditorFields($formData as Trail)) ||
                    new FormData(htmlForm).get("public") !== publicField)) {
                    showTrailSaveNoWrite($_("trail-save-form-changed-during-photo-preparation"));
                    return;
                }
                photoBatch = [...photoFiles];
                batchSize = photoBatch.length;
                // Store retries mutate their baseline as they acknowledge work.
                // Only publish that private attempt state to the same editor.
                updateBaseline = creating ? undefined : copyTrailEditorValues(originalTrail);
                previouslySavedWaypointIds = updateBaseline?.expand?.waypoints_via_trail?.map((point) => point.id) ?? [];
                gpxFile = submissionGpx;
                routeChangedDuringWrite = () =>
                    revision !== routeRevision || route !== valhallaStore.route || submissionGpx !== gpxFile;
                saveStarted = true;

                const saved = updateBaseline
                    ? await trails_update(updateBaseline, form as Trail, photoBatch, submissionGpx, undefined, true, publishIfCurrent)
                    : await trails_create(form as Trail, photoBatch, submissionGpx, undefined, undefined, publishIfCurrent);
                if (isCurrentEditor()) {
                    setFields({
                        ...fieldsWithCurrentRoute(saved),
                        completed_at: completionDateValue(saved.completed_at),
                    });
                    if (creating) trail.set(saved);
                    savedAtLeastOnce = true;
                    savedPublic = !!form.public;
                    startPublic = !!form.public;
                }
                show_toast({
                    type: "success",
                    icon: "check",
                    text: $_("trail-saved-successfully"),
                });
            } catch (e) {
                if (isCurrentEditor()) {
                    const savedTrail = e instanceof APIError ? e.detail?.savedTrail as Trail | undefined : undefined;
                    if (savedTrail?.id) {
                        form.id = savedTrail.id;
                        $formData.id = savedTrail.id;
                        trail.set(savedTrail);
                        savedAtLeastOnce = true;
                    } else if (updateBaseline && !publishedResult) {
                        trail.set(updateBaseline);
                    }
                    form.photos = shownTrailPhotos(form as Trail);
                    setFields(fieldsWithCurrentRoute(form as Trail));
                } else if (!saveStarted) {
                    return;
                }
                console.error(e);

                const assetError = e instanceof APIError && e.detail?.importError instanceof APIError
                    ? e.detail.importError : e;
                show_toast({
                    type: "error",
                    icon: "close",
                    text: assetError instanceof APIError && assetError.detail?.completedAttachments?.rejectedFile
                        ? $_("photo-upload-not-replayed") : $_("error-saving-trail"),
                });
            } finally {
                // The store removes a prefix from its private batch: confirmed
                // files (and any separately reported terminal key conflict).
                if (isCurrentEditor()) {
                    if (photoBatch && photoBatch.length < batchSize) {
                        photoFiles.splice(0, batchSize - photoBatch.length);
                    }
                } else if (saveStarted) {
                    // A reused instance must not retry an unreconciled attempt.
                    editorNeedsReload = true;
                }
                picker?.endSave();
                loading = false;
            }
        },
    });

    let categorySelectValue = $derived(
        $formData.subcategory
            ? `subcategory:${$formData.subcategory}`
            : $formData.category
              ? `category:${$formData.category}`
              : "",
    );

    function handleCategoryChange(selection: {
        category: string;
        subcategory: string;
    }) {
        setFields("category", selection.category);
        setFields("subcategory", selection.subcategory);
    }

    function usesAutomaticDifficulty() {
        return isNewTrail && !savedAtLeastOnce && !data.duplicateOptions && !difficultyEdited;
    }

    function setAutomaticDifficulty(difficulty: typeof manualDifficulty) {
        if (!usesAutomaticDifficulty() || defaultDifficulty === difficulty) return;
        defaultDifficulty = difficulty;
        setFields("difficulty", difficulty);
    }

    onMount(() => {
        if (!isNewTrail || data.duplicateOptions) return;
        // Remember an explicit grade change, even if the user later picks Easy again.
        return formData.subscribe(({ difficulty }) => {
            if ((difficulty ?? "") !== defaultDifficulty) difficultyEdited = true;
        });
    });

    onMount(async () => {
        clearAnchors();
        clearRoute();
        clearUndoRedoStack();

        const initialGpxData = $formData.expand?.gpx_data;
        if (initialGpxData) {
            $formData.id ??= cryptoRandomString({ length: 15 });
            const gpx = GPX.parse(initialGpxData);
            if (!(gpx instanceof Error)) {
                gpx.convertRoutesToTracks();
                splitTrackSegmentsAtAnchors(gpx);
                setRoute(gpx);
                initRouteAnchors(gpx);

                updateTrailOnMap();

                if (shouldStartDrawingOnLoad) {
                    startDrawing();
                }
            }
        }

    });

    function fitCurrentRoute() {
        const bounds = valhallaStore.route.toGeoJSON().bbox;
        if (!bounds) {
            return;
        }

        mapWithElevation?.fitToBounds(bounds as M.LngLatBoundsLike);
    }

    function handleMapInit(initializedMap: M.Map) {
        if (drawingActive) {
            for (const anchor of valhallaStore.anchors) {
                anchor.marker?.addTo(initializedMap);
            }
        }
        if ($formData.expand?.gpx_data) {
            fitCurrentRoute();
        }
    }

    function openFileBrowser() {
        document.getElementById("fileInput")!.click();
    }

    async function handleFileSelection() {
        const selectedFile = (
            document.getElementById("fileInput") as HTMLInputElement
        ).files?.[0];

        if (!selectedFile) {
            return;
        }

        const replaceExistingRoute = replacingRoute && !isNewTrail;
        if (!replaceExistingRoute) {
            clearWaypoints();
        }
        clearAnchors();
        clearUndoRedoStack();
        clearRoute();
        mapTrail = [];
        drawingActive = false;
        overwriteGPX = false;

        const { gpxData, gpxFile: file } = await fromFile(selectedFile);
        gpxFile = file;

        try {
            const prevId = $formData.id;
            const parseResult = await gpx2trail(gpxData, selectedFile.name);
            if (replaceExistingRoute) {
                setFields("lat", parseResult.trail.lat);
                setFields("lon", parseResult.trail.lon);
                setFields("distance", parseResult.trail.distance);
                setFields("duration", parseResult.trail.duration);
                setFields("elevation_gain", parseResult.trail.elevation_gain);
                setFields("elevation_loss", parseResult.trail.elevation_loss);
                // The web computes no moving time, so a recording's value
                // would otherwise outlive its replaced track; see
                // updateTrailWithRouteData for why it is 0, not undefined.
                setFields("moving_duration", 0);
            } else {
                const useFileDefault = usesAutomaticDifficulty();
                if (useFileDefault) defaultDifficulty = parseResult.trail.difficulty ?? "";
                setFields({
                    ...copyTrailEditorValues(parseResult.trail),
                    difficulty: useFileDefault ? defaultDifficulty : $formData.difficulty,
                });
            }
            $formData.id = prevId ?? cryptoRandomString({ length: 15 });
            $formData.expand!.gpx_data = gpxData;

            if (!replaceExistingRoute) {
                setFields(
                    "category",
                    defaultCategoryId(),
                );
                setFields("subcategory", "");
                setFields(
                    "public",
                    page.data.settings?.privacy?.trails === "public",
                );
            }

            // const log = new SummitLog(parseResult.trail.date as string, {
            //     distance: $formData.distance,
            //     elevation_gain: $formData.elevation_gain,
            //     elevation_loss: $formData.elevation_loss,
            //     duration: $formData.duration
            //         ? $formData.duration * 60
            //         : undefined,
            // });

            // log.expand!.gpx_data = gpxData;
            // const blob = new Blob([gpxData], { type: selectedFile.type });
            // log._gpx = new File([blob], selectedFile.name, {
            //     type: selectedFile.type,
            // });

            // $formData.expand!.summit_logs?.push(log);

            splitTrackSegmentsAtAnchors(parseResult.gpx);
            setRoute(parseResult.gpx);
            initRouteAnchors(parseResult.gpx);
            replacingRoute = false;
            if (!isNewTrail) {
                startDrawing();
                fitCurrentRoute();
            }

            updateTrailOnMap();
        } catch (e) {
            console.error(e);

            show_toast({
                icon: "close",
                type: "error",
                text: $_("error-reading-file"),
            });
            return;
        }
        const r = await searchLocationReverse($formData.lat!, $formData.lon!);

        if (r) {
            setFields("location", r);
        }
    }

    function clearWaypoints() {
        for (const waypoint of $formData.expand!.waypoints_via_trail ?? []) {
            waypoint.marker?.remove();
        }
        $formData.expand!.waypoints_via_trail = [];
    }

    function initRouteAnchors(gpx: GPX, addToMap: boolean = false) {
        const segments = gpx.trk?.at(0)?.trkseg ?? [];

        for (let i = 0; i < segments.length; i++) {
            const segment = segments[i];
            const points = segment.trkpt ?? [];

            if (points.length === 0) continue;

            if (points.length > 0) {
                addAnchor(
                    points[0].$.lat!,
                    points[0].$.lon!,
                    valhallaStore.anchors.length,
                    addToMap,
                );
            }
            if (i == segments.length - 1) {
                addAnchor(
                    points[points.length - 1].$.lat!,
                    points[points.length - 1].$.lon!,
                    valhallaStore.anchors.length,
                    addToMap,
                );
            }
        }
    }

    function openMarkerPopup(waypoint: Waypoint) {
        waypoint.marker?.togglePopup();
    }

    function handleWaypointMenuClick(
        currentWaypoint: Waypoint,
        index: number,
        item: DropdownItem,
    ) {
        if (item.value === "edit") {
            waypoint.set(currentWaypoint);
            waypointModal.openModal();
        } else if (item.value === "delete") {
            currentWaypoint.marker?.remove();
            deleteWaypoint(index);
        }
    }

    function beforeWaypointModalOpen(lat?: number, lon?: number) {
        if (!map) {
            return;
        }
        const mapCenter = map.getCenter();
        waypoint.set(new Waypoint(lat ?? mapCenter.lat, lon ?? mapCenter.lng));
        waypointModal.openModal();
    }

    function deleteWaypoint(index: number) {
        const wp = $formData.expand!.waypoints_via_trail?.splice(index, 1);

        if (!$formData.expand!.waypoints_via_trail?.length) {
            $formData.expand!.waypoints_via_trail = [];
        }
        $formData.expand!.waypoints_via_trail =
            $formData.expand!.waypoints_via_trail;

        // updateTrailOnMap();
    }

    function commitWaypoint(savedWaypoint: Waypoint) {
        let editedWaypointIndex =
            $formData.expand!.waypoints_via_trail?.findIndex(
                (s) => s.id == savedWaypoint.id,
            ) ?? -1;

        if (editedWaypointIndex >= 0) {
            const editedWaypoint =
                $formData.expand!.waypoints_via_trail![editedWaypointIndex];
            if (
                editedWaypoint.lat !== savedWaypoint.lat ||
                editedWaypoint.lon !== savedWaypoint.lon
            ) {
                // The elevation profile keeps a moved waypoint on its previous
                // pass of the track unless its placement hints are cleared.
                savedWaypoint.distance_from_start = undefined;
                savedWaypoint._time = undefined;
            }
            $formData.expand!.waypoints_via_trail![editedWaypointIndex] =
                savedWaypoint;
        } else {
            savedWaypoint.id = cryptoRandomString({ length: 15 });
            $formData.expand!.waypoints_via_trail = [
                ...($formData.expand!.waypoints_via_trail ?? []),
                savedWaypoint,
            ];

            // updateTrailOnMap();
        }
    }

    function getExistingWaypointClusterInputs() {
        return (
            $formData.expand?.waypoints_via_trail
                ?.filter((wp) => wp.id)
                .map((wp) => ({
                    id: wp.id!,
                    lat: wp.lat,
                    lon: wp.lon,
                    time: wp._time?.getTime(),
                })) ?? []
        );
    }

    async function saveWaypoint(savedWaypoint: Waypoint, isCurrent: () => boolean) {
        const editedWaypointIndex =
            $formData.expand!.waypoints_via_trail?.findIndex(
                (s) => s.id == savedWaypoint.id,
            ) ?? -1;

        if (editedWaypointIndex >= 0) {
            commitWaypoint(savedWaypoint);
            return true;
        }

        const matchingWaypoint = await findMergeableWaypoint(savedWaypoint, isCurrent);
        // The lookup itself doesn't save anything. Don't accept the old
        // draft or open the merge prompt if its dialog was dismissed.
        if (!isCurrent()) return false;
        if (matchingWaypoint) {
            pendingWaypointMerge = {
                incoming: savedWaypoint,
                existing: matchingWaypoint,
            };
            waypointModal.closeModal();
            waypointMergeModal.openModal();
            return false;
        }

        commitWaypoint(savedWaypoint);
        return true;
    }

    async function findMergeableWaypoint(savedWaypoint: Waypoint, isCurrent: () => boolean) {
        const existingWaypoints = getExistingWaypointClusterInputs();

        if (!existingWaypoints.length) {
            return;
        }

        try {
            const clusterResponse = await clusterWaypointPhotos({
                category: $formData.category,
                photos: [
                    {
                        id: waypointMergeCheckPhotoId,
                        lat: savedWaypoint.lat,
                        lon: savedWaypoint.lon,
                    },
                ],
                waypoints: existingWaypoints,
            });

            const matchingCluster = clusterResponse.clusters.find(
                (cluster) =>
                    cluster.waypoint &&
                    cluster.photos.includes(waypointMergeCheckPhotoId),
            );

            if (!matchingCluster?.waypoint) {
                return;
            }

            return $formData.expand?.waypoints_via_trail?.find(
                (wp) => wp.id === matchingCluster.waypoint,
            );
        } catch (e) {
            if (!isCurrent()) return;
            show_toast(
                {
                    type: "error",
                    icon: "warning",
                    text: $_("waypoint-cluster-error"),
                },
                10000,
            );
        }
    }

    function createPendingWaypointAnyway() {
        if (!pendingWaypointMerge) {
            return;
        }

        commitWaypoint(pendingWaypointMerge.incoming);
        closeWaypointMergeModal();
    }

    function addPendingWaypointToExisting(options: WaypointMergeOptions) {
        if (!pendingWaypointMerge) {
            return;
        }

        const { incoming, existing } = pendingWaypointMerge;
        const mergedWaypoint = {
            ...existing,
            icon: options.icon ? incoming.icon : existing.icon,
            name: options.title
                ? appendDistinctText(existing.name, incoming.name, " / ")
                : existing.name,
            description: options.description
                ? appendDistinctText(
                      existing.description,
                      incoming.description,
                      "\n\n",
                  )
                : existing.description,
            photos: existing.photos ?? [],
            _photos: options.photos
                ? [
                      ...((existing as Waypoint)._photos ?? []),
                      ...(incoming._photos ?? []),
                  ]
                : (existing as Waypoint)._photos,
        } as Waypoint;

        closeWaypointMergeModal();
        waypoint.set(mergedWaypoint);
        waypointModal.openModal();
    }

    function appendDistinctText(
        existing: string | undefined,
        incoming: string | undefined,
        separator: string,
    ) {
        const existingText = existing?.trim() ?? "";
        const incomingText = incoming?.trim() ?? "";

        if (!incomingText || existingText === incomingText) {
            return existing ?? "";
        }

        if (!existingText) {
            return incomingText;
        }

        return `${existingText}${separator}${incomingText}`;
    }

    function closeWaypointMergeModal() {
        pendingWaypointMerge = undefined;
        waypointMergeModal.closeModal();
    }

    function cancelPendingWaypointMerge() {
        if (pendingWaypointMerge) {
            waypoint.set(pendingWaypointMerge.incoming);
        }

        closeWaypointMergeModal();
        waypointModal.openModal();
    }

    function moveMarker(marker: M.Marker, wpId?: string) {
        const position = marker.getLngLat();
        const editableWaypointIndex =
            $formData.expand!.waypoints_via_trail?.findIndex(
                (w) => w.id == wpId,
            ) ?? -1;
        const editableWaypoint =
            $formData.expand!.waypoints_via_trail![editableWaypointIndex];
        if (!editableWaypoint) {
            return;
        }
        editableWaypoint.lat = position.lat;
        editableWaypoint.lon = position.lng;
        editableWaypoint.distance_from_start = undefined;
        editableWaypoint._time = undefined;
        $formData.expand!.waypoints_via_trail = [
            ...($formData.expand!.waypoints_via_trail ?? []),
        ];
        // updateTrailOnMap();
    }

    function beforeSummitLogModalOpen() {
        const newSummitLog = new SummitLog(
            new Date().toISOString().split("T")[0],
        );
        newSummitLog.author = $currentUser?.actor;
        summitLog.set(newSummitLog);
        summitLogModal.openModal();
    }

    function saveSummitLog(log: SummitLog) {
        let editedSummitLogIndex =
            $formData.expand!.summit_logs_via_trail?.findIndex(
                (s) => s.id == log.id,
            );
        if ((editedSummitLogIndex ?? -1) >= 0) {
            $formData.expand!.summit_logs_via_trail![editedSummitLogIndex!] =
                log;
        } else {
            log.id = cryptoRandomString({ length: 15 });
            $formData.expand!.summit_logs_via_trail = [
                ...($formData.expand!.summit_logs_via_trail ?? []),
                log,
            ];
        }

        if (
            $formData.expand?.summit_logs_via_trail?.length == 1 &&
            !$formData.completed
        ) {
            markTrailAsCompletedModal.openModal();
        }
    }

    function handleSummitLogMenuClick(
        currentSummitLog: SummitLog,
        index: number,
        item: DropdownItem,
    ) {
        if (item.value === "edit") {
            summitLog.set(currentSummitLog);
            summitLogModal.openModal();
        } else if (item.value === "delete") {
            $formData.expand!.summit_logs_via_trail?.splice(index, 1);
            $formData.expand!.summit_logs_via_trail =
                $formData.expand!.summit_logs_via_trail;
        }
    }

    async function handleListSelection(list: List) {
        if (!$formData.id) {
            return;
        }
        try {
            if (list.trails?.includes($formData.id!)) {
                list = await lists_remove_trail(list, $formData as Trail);
            } else {
                list = await lists_add_trail(list, $formData as Trail);
            }
            const index = lists.items.findIndex((l: List) => l.id == list.id);
            if (index >= 0) {
                lists.items[index] = list;
            }
            // await lists_index({ q: "", author: $currentUser?.id ?? "" }, 1, -1);
        } catch (e) {
            console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: "Error adding trail to list.",
            });
        }
    }

    function startDrawing() {
        drawingActive = true;
        routeSegments = [...(valhallaStore.route.trk?.at(0)?.trkseg ?? [])];

        if (!map) {
            return;
        }

        for (const anchor of valhallaStore.anchors) {
            anchor.marker?.addTo(map);
        }
    }

    function startReplacementDrawing() {
        replacingRoute = false;
        startDrawing();
    }

    async function stopDrawing() {
        drawingActive = false;
        for (const anchor of valhallaStore.anchors) {
            anchor.marker?.remove();
        }
        toggleCropMarkers(false);
        clearUndoRedoStack();

        if (valhallaStore.route.trk?.at(0)?.trkseg?.at(0)?.trkpt?.at(0)) {
            $formData.lat = valhallaStore.route.trk
                ?.at(0)
                ?.trkseg?.at(0)
                ?.trkpt?.at(0)?.$.lat;
            $formData.lon = valhallaStore.route.trk
                ?.at(0)
                ?.trkseg?.at(0)
                ?.trkpt?.at(0)?.$.lon;
        }

        if ($formData.lat && $formData.lon) {
            const r = await searchLocationReverse($formData.lat, $formData.lon);
            if (r) {
                setFields("location", r);
            }
        }
    }

    function openWaypointActionPopup(lngLat: M.LngLat) {
        mapPopup?.remove();

        mapPopup = createEditTrailMapPopup(lngLat, () => {
            mapPopup?.remove();
            beforeWaypointModalOpen(lngLat.lat, lngLat.lng);
        });
        mapPopup.addTo(map!);
    }

    async function handleMapClick(e: M.MapMouseEvent) {
        if (!drawingActive) {
            if (
                (
                    e.originalEvent.target as HTMLElement
                ).tagName.toLowerCase() !== "canvas"
            ) {
                return;
            }
            openWaypointActionPopup(e.lngLat);
        } else {
            const anchorCount = valhallaStore.anchors.length;
            if (anchorCount == 0) {
                addAnchor(
                    e.lngLat.lat,
                    e.lngLat.lng,
                    valhallaStore.anchors.length,
                );
            } else {
                await addAnchorAndRecalculate(e.lngLat.lat, e.lngLat.lng);
            }
        }
    }

    function handleMapContextMenu(e: M.MapMouseEvent) {
        if (!drawingActive || !showWaypointsWhileDrawing) {
            return;
        }
        if (
            (e.originalEvent.target as HTMLElement).tagName.toLowerCase() !==
            "canvas"
        ) {
            return;
        }
        e.preventDefault();
        openWaypointActionPopup(e.lngLat);
    }

    async function addAnchorAndRecalculate(lat: number, lon: number) {
        const previousAnchor =
            valhallaStore.anchors[valhallaStore.anchors.length - 1];
        if (!previousAnchor) {
            addAnchor(lat, lon, 0);
            return;
        }

        const anchor = addAnchor(lat, lon, valhallaStore.anchors.length);
        startAnchorLoading(anchor);
        try {
            const routeWaypoints = await calculateRouteBetween(
                previousAnchor.lat,
                previousAnchor.lon,
                lat,
                lon,
                routingOptions,
            );
            await insertIntoRoute(routeWaypoints);
            normalizeRouteTime();
            updateTrailWithRouteData();
        } catch (e) {
            console.error(e);
            show_toast({
                text: routeCalculationErrorText(e),
                icon: "close",
                type: "error",
            });
        } finally {
            stopAnchorLoading(anchor);
        }
    }

    function addAnchor(
        lat: number,
        lon: number,
        index: number,
        addtoMap: boolean = true,
    ) {
        const anchor: ValhallaAnchor = {
            id: cryptoRandomString({ length: 15 }),
            lat: lat,
            lon: lon,
        };
        const marker = createAnchorMarker(
            lat,
            lon,
            () => {
                removeAnchor(
                    valhallaStore.anchors.findIndex((a) => a.id == anchor.id),
                );
            },
            () => {
                const thisAnchor = valhallaStore.anchors.find(
                    (a) => a.id == anchor.id,
                );
                addAnchorAndRecalculate(
                    thisAnchor?.lat ?? lat,
                    thisAnchor?.lon ?? lon,
                );
                marker.togglePopup();
            },
            (e) => {
                draggingMarker = true;
            },
            async (_) => {
                if (!drawingActive) {
                    return;
                }
                const anchorIndex = valhallaStore.anchors.findIndex(
                    (a) => a.id == anchor.id,
                );
                const thisAnchor = valhallaStore.anchors[anchorIndex];
                const position = marker.getLngLat();
                thisAnchor.lat = position.lat;
                thisAnchor.lon = position.lng;

                await recalculateRoute(anchorIndex);

                draggingMarker = false;
            },
        );
        if (addtoMap && map) {
            marker.addTo(map);
        }
        anchor.marker = marker;
        valhallaStore.anchors.splice(index, 0, anchor);
        refreshAnchorLabels(Math.max(0, index - 1));

        return anchor;
    }

    function startAnchorLoading(anchor: ValhallaAnchor) {
        const markerIcon = anchor.marker?.getElement();
        if (!markerIcon) {
            return;
        }
        markerIcon.classList.add("spinner", "spinner-light", "spinner-small");
        markerIcon.replaceChildren();
    }

    function stopAnchorLoading(anchor: ValhallaAnchor) {
        const markerIcon = anchor.marker?.getElement();
        if (!markerIcon) {
            return;
        }
        markerIcon.classList.remove(
            "spinner",
            "spinner-light",
            "spinner-small",
        );
        refreshAnchorLabel(valhallaStore.anchors.findIndex((a) => a.id === anchor.id));
    }

    function refreshAnchorLabel(index: number) {
        if (index < 0) {
            return;
        }

        const anchor = valhallaStore.anchors[index];
        const markerIcon = anchor.marker?.getElement();
        if (markerIcon) {
            renderValhallaAnchorMarker(
                markerIcon,
                index,
                valhallaStore.anchors.length,
            );
            anchor
                .marker!.getPopup()
                ._content.getElementsByTagName("h5")[0].textContent =
                valhallaAnchorTitle(index, valhallaStore.anchors.length, $_);
        }
    }

    function refreshAnchorLabels(startIndex: number = 0) {
        for (let i = startIndex; i < valhallaStore.anchors.length; i++) {
            refreshAnchorLabel(i);
        }
    }

    function highlightAnchorMarker(index: number | null) {
        for (const anchor of valhallaStore.anchors) {
            anchor.marker?.getElement().classList.remove("anchor-list-highlight");
        }

        if (index === null) {
            return;
        }

        valhallaStore.anchors[index]?.marker
            ?.getElement()
            .classList.add("anchor-list-highlight");
    }

    async function removeAnchor(anchorIndex: number) {
        if (!drawingActive) {
            return;
        }
        valhallaStore.anchors[anchorIndex]?.marker?.remove();
        valhallaStore.anchors.splice(anchorIndex, 1);
        refreshAnchorLabels(anchorIndex);
        if (anchorIndex == 0) {
            deleteFromRoute(anchorIndex);
            if ($formData.expand?.gpx_data) {
                updateTrailWithRouteData();
            }
        } else if (anchorIndex == valhallaStore.anchors.length) {
            deleteFromRoute(anchorIndex - 1);
            updateTrailWithRouteData();
        } else {
            deleteFromRoute(anchorIndex - 1);
            await recalculateRoute(anchorIndex, [anchorIndex - 1, anchorIndex]);
        }
    }

    async function recalculateRouteFromAnchors(fromIndex: number, toIndex: number) {
        const anchors = valhallaStore.anchors;
        const N = anchors.length;

        if (N < 2) {
            setRoute(new GPX({ trk: [new Track({ trkseg: [] })] }), true);
            updateTrailWithRouteData();
            return;
        }

        // Segments not touching the moved anchor are reused (shifted by ±1); only the 2–3 boundary segments are recalculated.
        const oldSegments = valhallaStore.route.trk?.at(0)?.trkseg ?? [];
        const newSegments: (TrackSegment | null)[] = new Array(N - 1).fill(null);
        const toRecalc: number[] = [];

        if (fromIndex < toIndex) {
            for (let i = 0; i < fromIndex - 1; i++) newSegments[i] = oldSegments[i] ?? null;
            for (let i = fromIndex; i <= toIndex - 2; i++) newSegments[i] = oldSegments[i + 1] ?? null;
            for (let i = toIndex + 1; i < N - 1; i++) newSegments[i] = oldSegments[i] ?? null;
            if (fromIndex > 0) toRecalc.push(fromIndex - 1);
            toRecalc.push(toIndex - 1);
            if (toIndex < N - 1) toRecalc.push(toIndex);
        } else {
            for (let i = 0; i < toIndex - 1; i++) newSegments[i] = oldSegments[i] ?? null;
            for (let i = toIndex + 1; i <= fromIndex - 1; i++) newSegments[i] = oldSegments[i - 1] ?? null;
            for (let i = fromIndex + 1; i < N - 1; i++) newSegments[i] = oldSegments[i] ?? null;
            if (toIndex > 0) toRecalc.push(toIndex - 1);
            toRecalc.push(toIndex);
            if (fromIndex < N - 1) toRecalc.push(fromIndex);
        }

        const loadingAnchorIndexes = [...new Set(toRecalc.flatMap((i) => [i, i + 1]))];
        for (const index of loadingAnchorIndexes) {
            startAnchorLoading(anchors[index]);
        }
        try {
            const recalcResults = await Promise.all(
                toRecalc.map((i) =>
                    calculateRouteBetween(
                        anchors[i].lat,
                        anchors[i].lon,
                        anchors[i + 1].lat,
                        anchors[i + 1].lon,
                        routingOptions,
                    ).then((pts) => ({ i, segment: new TrackSegment({ trkpt: pts }) })),
                ),
            );

            for (const { i, segment } of recalcResults) {
                newSegments[i] = segment;
            }

            setRoute(
                new GPX({ trk: [new Track({ trkseg: newSegments.filter((s): s is TrackSegment => s !== null) })] }),
                true,
            );
            normalizeRouteTime();
            updateTrailWithRouteData();
        } finally {
            for (const index of loadingAnchorIndexes) {
                stopAnchorLoading(anchors[index]);
            }
        }
    }

    async function moveAnchor(fromIndex: number, toIndex: number) {
        if (
            routeAnchorListUpdating ||
            !drawingActive ||
            fromIndex === toIndex ||
            fromIndex < 0 ||
            toIndex < 0 ||
            fromIndex >= valhallaStore.anchors.length ||
            toIndex >= valhallaStore.anchors.length
        ) {
            return;
        }

        const previousAnchors = [...valhallaStore.anchors];
        const previousUndoStackLength = valhallaStore.undoStack.length;
        const [anchor] = valhallaStore.anchors.splice(fromIndex, 1);
        valhallaStore.anchors.splice(toIndex, 0, anchor);
        refreshAnchorLabels(Math.min(fromIndex, toIndex));

        routeAnchorListUpdating = true;
        try {
            await recalculateRouteFromAnchors(fromIndex, toIndex);
            const lastEntry = valhallaStore.undoStack.at(-1);
            if (lastEntry && valhallaStore.undoStack.length > previousUndoStackLength) {
                lastEntry.anchorsBefore = previousAnchors;
                lastEntry.anchorsAfter = [...valhallaStore.anchors];
            }
        } catch (e) {
            while (valhallaStore.undoStack.length > previousUndoStackLength) {
                revertRouteChange();
            }
            routeSegments = [...(valhallaStore.route.trk?.at(0)?.trkseg ?? [])];
            valhallaStore.anchors = previousAnchors;
            refreshAnchorLabels(Math.min(fromIndex, toIndex));
            console.error(e);
            show_toast({
                text: routeCalculationErrorText(e),
                icon: "close",
                type: "error",
            });
        } finally {
            routeAnchorListUpdating = false;
        }
    }

    async function recalculateRoute(anchorIndex: number, loadingAnchorIndexes = [anchorIndex]) {
        const anchor = valhallaStore.anchors[anchorIndex];
        if (!anchor) {
            return;
        }
        const anchors = valhallaStore.anchors;
        const loadingAnchors = [
            ...new Set(
                loadingAnchorIndexes
                    .map((index) => anchors[index])
                    .filter((anchor): anchor is ValhallaAnchor => Boolean(anchor)),
            ),
        ];
        for (const loadingAnchor of loadingAnchors) {
            startAnchorLoading(loadingAnchor);
        }
        let nextRouteSegment;
        let previousRouteSegment;
        try {
            if (anchorIndex < anchors.length - 1) {
                const nextAnchor = anchors[anchorIndex + 1];

                nextRouteSegment = await calculateRouteBetween(
                    anchor.lat,
                    anchor.lon,
                    nextAnchor.lat,
                    nextAnchor.lon,
                    routingOptions,
                );
            }
            if (anchorIndex > 0) {
                const previousAnchor = anchors[anchorIndex - 1];
                previousRouteSegment = await calculateRouteBetween(
                    previousAnchor.lat,
                    previousAnchor.lon,
                    anchor.lat,
                    anchor.lon,
                    routingOptions,
                );
            }

            if (nextRouteSegment) {
                await editRoute(anchorIndex, nextRouteSegment);
            }
            if (previousRouteSegment) {
                await editRoute(anchorIndex - 1, previousRouteSegment);
            }
            normalizeRouteTime();
            updateTrailWithRouteData();
        } catch (e) {
            console.error(e);
            show_toast({
                text: routeCalculationErrorText(e),
                icon: "close",
                type: "error",
            });
        } finally {
            for (const loadingAnchor of loadingAnchors) {
                stopAnchorLoading(loadingAnchor);
            }
        }
    }

    async function handleSegmentDragEnd(data: {
        segment: number;
        event: M.MapMouseEvent;
    }) {
        if (draggingMarker) {
            return;
        }
        const anchor = addAnchor(
            data.event.lngLat.lat,
            data.event.lngLat.lng,
            data.segment + 1,
        );
        startAnchorLoading(anchor);

        const previousAnchor = valhallaStore.anchors[data.segment];
        const nextAnchor = valhallaStore.anchors[data.segment + 2];

        try {
            const previousRouteSegment = await calculateRouteBetween(
                previousAnchor.lat,
                previousAnchor.lon,
                anchor.lat,
                anchor.lon,
                routingOptions,
            );
            const nextRouteSegment = await calculateRouteBetween(
                anchor.lat,
                anchor.lon,
                nextAnchor.lat,
                nextAnchor.lon,
                routingOptions,
            );

            await editRoute(data.segment, previousRouteSegment);
            await insertIntoRoute(nextRouteSegment, data.segment + 1);
            normalizeRouteTime();
            updateTrailWithRouteData();
        } catch (e) {
            console.error(e);
            show_toast({
                text: routeCalculationErrorText(e),
                icon: "close",
                type: "error",
            });
        } finally {
            stopAnchorLoading(anchor);
        }
    }

    async function handleSegmentClick(data: {
        segment: number;
        event: M.MapMouseEvent;
    }) {
        addAnchor(
            data.event.lngLat.lat,
            data.event.lngLat.lng,
            data.segment + 1,
        );

        await splitSegment(data.segment, data.event.lngLat);
        updateTrailWithRouteData();
    }

    function reverseTrail() {
        reverseRoute();
        mirrorWaypointDistances();

        updateTrailWithRouteData();
    }

    // Keeps the elevation profile placing each waypoint on the same pass of the
    // reversed track. Reversing does not change the total distance, so this
    // also undoes itself when the reversal is undone.
    function mirrorWaypointDistances() {
        const total = haversineCumulatedDistanceWgs84(
            valhallaStore.route
                .flatten()
                .map((pt) => [pt.$.lon ?? 0, pt.$.lat ?? 0]),
        ).at(-1);
        for (const wp of $formData.expand?.waypoints_via_trail ?? []) {
            if (wp.distance_from_start != null) {
                wp.distance_from_start =
                    total !== undefined
                        ? Math.max(
                              MIN_STORED_DISTANCE_METERS,
                              total - wp.distance_from_start,
                          )
                        : undefined;
            }
        }
    }

    // Stored distances from start no longer fit a cropped or replaced track.
    function clearWaypointDistances() {
        for (const wp of $formData.expand?.waypoints_via_trail ?? []) {
            wp.distance_from_start = undefined;
        }
    }

    function resetTrail() {
        resetRoute();

        // Discarding the imported track restores the manual default. Tie that
        // change to this reset so an undo can restore the import default.
        const previousDefault = defaultDifficulty;
        setAutomaticDifficulty(manualDifficulty);
        const entry = valhallaStore.undoStack.at(-1);
        if (entry && previousDefault !== defaultDifficulty) {
            importDifficultyBeforeReset.set(entry, previousDefault);
        }

        // No explicit preview reset needed: updateTrailWithRouteData() is the
        // single invalidation point and every route mutation funnels through it.
        updateTrailWithRouteData();
    }

    function requestReplaceRoute() {
        replaceRouteModal.openModal();
    }

    function replaceRoute() {
        resetRoute();
        clearUndoRedoStack();
        gpxFile = null;
        overwriteGPX = true;
        replacingRoute = true;
        drawingActive = false;
        routeSegments = [];
        $formData.expand!.gpx_data = undefined;
        clearWaypointDistances();
        updateTrailWithRouteData();
    }

    async function recalculateElevationData() {
        await recalculateHeight();

        // New heights do not change how long the track took.
        updateTrailWithRouteData($formData.moving_duration ?? 0);
    }

    // Sole entry point for the crop panel's open/closed state. Marker
    // visibility is NOT set here — it is derived by the $effect below, so
    // that opening the panel and the slider's first synchronous update
    // cannot fight over it (whichever ran last used to win).
    //
    // Closing simply discards the preview. There is deliberately no "restore
    // totals" step: the preview never touched $formData, so there is nothing
    // to restore. The previous implementation recomputed from
    // valhallaStore.route here, which silently overwrote hand-entered
    // distance/duration/elevation values — with zeros when no route existed.
    function toggleCropMarkers(active: boolean) {
        cropPanelOpen = active;
        if (!active) {
            cropPreview = null;
        }
    }

    // Single writer for crop marker visibility. Derived from panel state and
    // whether an actual preview resolved, so ordering between the panel
    // transition and DoubleSlider's mount-time update event is irrelevant.
    $effect(() => {
        const opacity = cropPanelOpen && cropPreview !== null ? "1" : "0";
        cropStartMarker?.setOpacity(opacity);
        cropEndMarker?.setOpacity(opacity);
    });

    function updateCropMarkers(range: [start: number, end: number]) {
        const [start, end] = range;

        const flatRoute = valhallaStore.route.flatten();

        // features.distance is the smoothed total while
        // cumulativeRoute accumulates raw per-point hops. getCoordinateAtDistance()
        // interpolates between adjacent entries of the raw array, so its
        // percentage basis must be that array's own total (rawRouteTotal) or the
        // crop pins drift off the polyline — the drift grows with GPS jitter.
        const cumulativeRoute = valhallaStore.route.features.cumulativeDistance;
        const rawRouteTotal = cumulativeRoute[cumulativeRoute.length - 1];

        // features is a cache refreshed by getTotals(); flatten() is live. If a
        // mutation ever leaves the two out of step, cumulativeRoute describes
        // different geometry than flatRoute and every interpolated index lands
        // on the wrong point. Treat that as no basis rather than silently
        // placing pins somewhere plausible-looking but wrong.
        const basisMatchesRoute = cumulativeRoute.length === flatRoute.length;

        if (!basisMatchesRoute || !hasCropInterpolationBasis(cumulativeRoute)) {
            // No usable interpolation basis (empty, too short, fully
            // degenerate/coincident-point, or a stale cache);
            // getCoordinateAtDistance() would otherwise produce NaN coordinates
            // that MapLibre's setLngLat rejects at runtime. Dropping the preview
            // hides the markers via the visibility $effect.
            cropPreview = null;
            return;
        }

        const targetStartDistance = rawRouteTotal * (start / 100);
        const [startLon, startLat, startIndex] = getCoordinateAtDistance(
            flatRoute,
            cumulativeRoute,
            targetStartDistance,
        );

        const targetEndDistance = rawRouteTotal * (end / 100);
        const [endLon, endLat, endIndex] = getCoordinateAtDistance(
            flatRoute,
            cumulativeRoute,
            targetEndDistance,
        );

        // Created only once a real coordinate exists, so there is no window in
        // which two pins sit at 0N 0E waiting to be hidden.
        if (!cropStartMarker || !cropEndMarker) {
            cropStartMarker = new FontawesomeMarker(
                {
                    id: "crop-start-marker",
                    icon: "fa-regular fa-circle",
                    fontSize: "xs",
                    style: "w-6",
                    width: 4,
                    backgroundColor: "bg-primary",
                    fontColor: "white",
                },
                {},
            );
            cropEndMarker = new FontawesomeMarker(
                {
                    id: "crop-end-marker",
                    icon: "fa fa-flag-checkered",
                    fontSize: "xs",
                    style: "w-6",
                    width: 4,
                    backgroundColor: "bg-primary",
                    fontColor: "white",
                },
                {},
            );

            cropStartMarker.setOpacity("0").setLngLat([startLon, startLat]).addTo(map!);
            cropEndMarker.setOpacity("0").setLngLat([endLon, endLat]).addTo(map!);
        }

        cropStartMarker.setLngLat([startLon, startLat]);
        cropEndMarker.setLngLat([endLon, endLat]);

        const previewGPX = cropGPX(
            flatRoute[startIndex],
            flatRoute[endIndex],
            valhallaStore.route,
        );

        // Preview only — deliberately NOT written into $formData. The crop
        // panel renders these totals; the form keeps showing the committed
        // route's numbers until confirmCrop().
        cropPreview = {
            gpx: previewGPX,
            totals: {
                distance: previewGPX.features.distance,
                duration:
                    previewGPX.features.duration === undefined
                        ? undefined
                        : previewGPX.features.duration / 1000,
                elevationGain: previewGPX.features.elevationGain,
                elevationLoss: previewGPX.features.elevationLoss,
            },
        };
    }

    // The ONLY path that promotes a crop preview into committed state. It does
    // so indirectly: mutate the route, then let updateTrailWithRouteData()
    // recompute $formData from it, exactly as any other route mutation does.
    function confirmCrop() {
        // Hoisted locally: updateTrailWithRouteData() below (called between this and
        // initRouteAnchors()) clears cropPreview, so re-reading the field after
        // that call would pass null into initRouteAnchors and break the crop feature.
        const confirmedCrop = cropPreview?.gpx;
        if (!confirmedCrop) {
            return;
        }
        setRoute(confirmedCrop, true);
        clearWaypointDistances();
        updateTrailWithRouteData();
        clearAnchors();
        initRouteAnchors(confirmedCrop, true);
    }

    function updateTrailWithRouteData(movingDuration?: number) {
        routeRevision++;
        cropPreview = null;
        overwriteGPX = true;
        routeSegments = [...(valhallaStore.route.trk?.at(0)?.trkseg ?? [])];
        updateTotals(valhallaStore.route, movingDuration);

        if (!$formData.id) {
            $formData.id = cryptoRandomString({ length: 15 });
        }
        updateTrailOnMap();
    }

    // Legs that meet are stored as one marked segment, and the time between
    // them is then measured differently. Metrics must match the stored file.
    function storedDuration(gpx: GPX) {
        const segmented = (gpx.trk?.at(0)?.trkseg?.length ?? 0) > 1;
        return (segmented ? storedDurationMs(gpx) : gpx.features.duration) / 1000;
    }

    function updateTotals(gpx: GPX, movingDuration?: number) {
        const totals = gpx.features;
        if (movingDuration === undefined) {
            rememberMovingDuration($formData.moving_duration ?? 0);
        }
        formData.set({
            ...$formData,
            distance: totals.distance,
            duration: storedDuration(gpx),
            elevation_gain: totals.elevationGain,
            elevation_loss: totals.elevationLoss,
            // This function is the single choke point for every route
            // mutation (nudge/undo/redo/crop/reverse/reset), so it is also the
            // one place that can guarantee a replaced track does not keep a
            // recording's `moving_duration`, unless the caller passes the value
            // that still applies (an undo, or new heights on the same track). Moving time describes a traversal
            // of a specific geometry; once the geometry is replaced it
            // describes nothing, yet `trailDisplayDuration` would keep
            // PREFERRING it over the `duration` just recomputed above -
            // showing the old route's moving time on the new route in every
            // card, list item, table row and map popup. Cleared as `0`, not
            // `undefined`: `buildFormData` skips null/undefined outright, so
            // only an explicit `0` overwrites the stored value - and `0` is
            // exactly what the display rule reads as "no moving time".
            moving_duration: movingDuration ?? 0,
        });
    }

    function updateTrailOnMap() {
        const t: Trail = JSON.parse(JSON.stringify($formData));
        t.expand!.gpx = valhallaStore.route;
        mapTrail = [t];
    }

    function handleSearchClick(item: SearchItem) {
        map?.flyTo({
            center: [item.value.lon, item.value.lat],
            zoom: 13,
            animate: false,
        });
        selectedSearchLocation = item;
    }

    function clearSelectedSearchLocation() {
        selectedSearchLocation = null;
    }

    const buildPoiAnchorAction: OverpassPopupActionFactory = (
        _feature,
        coordinates,
    ) => {
        const [lon, lat] = coordinates;
        if (typeof lat !== "number" || typeof lon !== "number") {
            return null;
        }
        if (!drawingActive) {
            return null;
        }
        return {
            label: $_("add-as-endpoint"),
            icon: "fa fa-flag-checkered",
            onClick: () => addAnchorAndRecalculate(lat, lon),
        } satisfies OverpassPopupAction;
    };

    async function addSelectedLocationAsEndpoint() {
        if (!selectedSearchLocation) {
            return;
        }
        const { lat, lon } = selectedSearchLocation.value;
        if (valhallaStore.anchors.length === 0) {
            addAnchor(lat, lon, 0);
        } else {
            await addAnchorAndRecalculate(lat, lon);
        }
        selectedSearchLocation = null;
    }

    async function searchCities(q: string) {
        const r = await searchLocations(q);
        searchDropdownItems = r.map((h) => ({
            text: h.name,
            description: h.description,
            value: h,
            icon: getIconForLocation(h),
        }));
    }

    function getTrailTags() {
        return (
            $formData.expand?.tags?.map((t) => ({
                text: t.name,
                value: t,
            })) ?? []
        );
    }

    function setTrailTags(items: ComboboxItem[]) {
        $formData.expand!.tags = items.map((i) =>
            i.value ? i.value : new Tag(i.text),
        );
    }

    async function searchTags(q: string) {
        const result = await tags_index(q);
        tagItems = result.items.map((t) => ({ text: t.name, value: t }));
    }

    function openPhotoBrowser() {
        document.getElementById("waypoint-photo-input")!.click();
    }

    interface GPXCoord {
        id: string;
        longitude: number;
        latitude: number;
        time?: Date;
        file: File;
    }

    interface WaypointPhotoCluster {
        lat: number;
        lon: number;
        waypoint?: string;
        photos: string[];
    }

    interface WaypointPhotoClusterResponse {
        mergeEnabled: boolean;
        mergeRadius: number;
        clusters: WaypointPhotoCluster[];
    }

    interface WaypointClusterPoint {
        id: string;
        lat: number;
        lon: number;
        time?: number;
    }

    interface WaypointPhotoClusterRequest {
        category?: string;
        photos: WaypointClusterPoint[];
        waypoints: WaypointClusterPoint[];
    }

    async function clusterWaypointPhotos(
        data: WaypointPhotoClusterRequest,
    ): Promise<WaypointPhotoClusterResponse> {
        const response = await fetch("/api/v1/waypoint/cluster", {
            method: "POST",
            headers: {
                "content-type": "application/json",
            },
            body: JSON.stringify(data),
        });

        if (!response.ok) {
            throw await response.json();
        }

        return (await response.json()) as WaypointPhotoClusterResponse;
    }

    const waypointMergeCheckPhotoId = "__waypoint_merge_check__";

    async function handleWaypointPhotoSelection() {
        const files = (
            document.getElementById("waypoint-photo-input") as HTMLInputElement
        ).files;

        if (!files) {
            return;
        }

        const photoCoords: GPXCoord[] = [];
        let skippedPhotos = 0;
        const reportSkippedPhotos = () => {
            if (!skippedPhotos) return;
            show_toast({
                type: "warning",
                icon: "warning",
                text: $_("waypoint-photos-skipped-limits", { values: {
                    n: skippedPhotos,
                    size: MAX_PHOTO_SIZE_BYTES / (1024 * 1024),
                    max: MAX_WAYPOINT_PHOTOS,
                } }),
            }, 10000);
        };

        if (waypointPhotoProgress) return;
        const deviceFiles = Array.from(files);
        const supportedFiles = deviceFiles.filter((file) => {
            if (file.size <= MAX_PHOTO_SIZE_BYTES) return true;
            skippedPhotos++;
            return false;
        });
        const preparedPhotos = await prepareWaypointDevicePhotos(supportedFiles, (file, reason) => {
            const text = reason === "unsupported"
                ? $_("device-photo-file-type-not-supported", { values: { file: file.name } })
                : reason === "conversion"
                    ? $_("photo-conversion-failed", { values: { file: file.name } })
                    : `${file.name}: ${$_("no-gps-data-in-image")}`;
            show_toast({ type: reason === "missing_gps" ? "warning" : "error", icon: "warning", text }, 10000);
        }, (file, current, total) => { waypointPhotoProgress = { file: file.name, current, total }; })
            .finally(() => { waypointPhotoProgress = undefined; });
        for (const prepared of preparedPhotos) {
            const { coordinates } = prepared;
            photoCoords.push({ id: deviceFiles.indexOf(supportedFiles[prepared.index]).toString(), latitude: coordinates.lat, longitude: coordinates.lon,
                time: coordinates.time, file: markAssetFileMetadata(prepared.file, prepared.metadata) });
        }

        if (!photoCoords.length) {
            reportSkippedPhotos();
            return;
        }

        let clusterResponse: WaypointPhotoClusterResponse;
        try {
            clusterResponse = await clusterWaypointPhotos({
                category: $formData.category,
                photos: photoCoords.map((coords) => ({
                    id: coords.id,
                    lat: coords.latitude,
                    lon: coords.longitude,
                    time: coords.time?.getTime(),
                })),
                waypoints: getExistingWaypointClusterInputs(),
            });
        } catch (e) {
            reportSkippedPhotos();
            show_toast(
                {
                    type: "error",
                    icon: "warning",
                    text: $_("waypoint-cluster-error"),
                },
                10000,
            );
            return;
        }

        const photoMap = new Map(photoCoords.map((coords) => [coords.id, coords]));

        for (const cluster of clusterResponse.clusters) {
            const clusterPhotos = cluster.photos
                .map((id) => photoMap.get(id))
                .filter((coords): coords is GPXCoord => coords != null);
            const existingWaypoint = cluster.waypoint
                ? $formData.expand?.waypoints_via_trail?.find((wp) => wp.id === cluster.waypoint)
                : undefined;
            const existingWaypointPhotos = (existingWaypoint as Waypoint | undefined)?._photos ?? [];
            const remaining = Math.max(0, MAX_WAYPOINT_PHOTOS -
                (existingWaypoint?.photos?.length ?? 0) - existingWaypointPhotos.length);
            const assignedPhotos = clusterPhotos.slice(0, remaining);
            skippedPhotos += clusterPhotos.length - assignedPhotos.length;
            const photos = assignedPhotos.map((coords) => coords.file);

            if (!photos.length) {
                continue;
            }

            if (existingWaypoint) {
                commitWaypoint({
                    ...existingWaypoint,
                    photos: existingWaypoint.photos ?? [],
                    _photos: [...existingWaypointPhotos, ...photos],
                } as Waypoint);
                continue;
            }

            const wp: Waypoint = new Waypoint(
                cluster.lat,
                cluster.lon,
                {
                    icon: photos.length > 1 ? "images" : "image",
                },
            );
            wp._photos = photos;
            wp._time = assignedPhotos.find((coords) => coords.time)?.time;
            commitWaypoint(wp);
        }
        reportSkippedPhotos();
    }

    function undoRouteEdit() {
        const entry = undo();
        const importDefault = entry && importDifficultyBeforeReset.get(entry);
        if (importDefault !== undefined) {
            setAutomaticDifficulty(importDefault);
        }
        if (entry?.reversesRoute) {
            mirrorWaypointDistances();
        }
        if (entry?.anchorsBefore) {
            valhallaStore.anchors = entry.anchorsBefore;
            refreshAnchorLabels();
        } else {
            clearAnchors();
            initRouteAnchors(valhallaStore.route, true);
        }
        updateTrailWithRouteData(
            entry?.movingDurationBefore ?? $formData.moving_duration ?? 0,
        );
    }

    function redoRouteEdit() {
        const entry = redo();
        if (entry && importDifficultyBeforeReset.has(entry)) {
            setAutomaticDifficulty(manualDifficulty);
        }
        if (entry?.reversesRoute) {
            mirrorWaypointDistances();
        }
        if (entry?.anchorsAfter) {
            valhallaStore.anchors = entry.anchorsAfter;
            refreshAnchorLabels();
        } else {
            clearAnchors();
            initRouteAnchors(valhallaStore.route, true);
        }
        updateTrailWithRouteData();
    }

    function ensureCompletedAt(defaultDate?: string) {
        if (!$formData.completed_at) {
            setFields(
                "completed_at",
                completionDateValue(defaultDate) ?? dateInputValue(new Date()),
            );
        }
    }

    function oldestSummitLogDate(): string | undefined {
        return $formData.expand?.summit_logs_via_trail
            ?.map((log) => log.date)
            .sort()[0];
    }

    function handleCompletedChange(completed: boolean) {
        setFields("completed", completed);
        if (completed) {
            ensureCompletedAt(oldestSummitLogDate());
        }
    }

    function markTrailAsCompleted() {
        setFields("completed", true);
        ensureCompletedAt(oldestSummitLogDate());
    }
</script>

<svelte:head>
    <title
        >{page.params.id !== "new"
            ? `${$formData.name} | ${$_("edit")}`
            : $_("new-trail")} | wanderer</title
    >
</svelte:head>

<main class="grid grid-cols-1 md:grid-cols-[400px_1fr]">
    <form
        id="trail-form"
        bind:this={trailForm}
        class="overflow-y-auto overflow-x-hidden flex flex-col gap-4 px-8 order-1 md:order-0 mt-8 md:mt-0"
        use:form
    >
        <Search
            onupdate={(q) => searchCities(q)}
            onclick={(item) => handleSearchClick(item)}
            placeholder="{$_('search-places')}..."
            items={searchDropdownItems}
        ></Search>
        {#if selectedSearchLocation && drawingActive}
            <div
                class="rounded-xl border border-input-border bg-menu-item-background px-4 py-3 flex flex-col gap-3"
            >
                <div class="flex items-start gap-3">
                    <button
                        type="button"
                        class="flex h-9 w-9 shrink-0 items-center justify-center self-start rounded-full p-0 text-xl text-content hover:bg-secondary-hover"
                        aria-label={$_("add-as-endpoint")}
                        title={$_("add-as-endpoint")}
                        onclick={addSelectedLocationAsEndpoint}
                    >
                        <i class="fa fa-flag-checkered"></i>
                    </button>
                    <div class="flex-1">
                        <p class="font-semibold">
                            {selectedSearchLocation.text}
                        </p>
                        {#if selectedSearchLocation.description}
                            <p class="text-sm text-gray-500">
                                {selectedSearchLocation.description}
                            </p>
                        {/if}
                    </div>
                    <button
                        type="button"
                        class="btn-icon"
                        aria-label={$_("clear-all")}
                        onclick={clearSelectedSearchLocation}
                    >
                        <i class="fa fa-close text-sm"></i>
                    </button>
                </div>
            </div>
        {/if}
        <hr class="border-input-border" />
        {#if isNewTrail || replacingRoute || drawingActive || $formData.expand?.gpx_data}
            {#if isNewTrail || replacingRoute}
                <h3 class="text-xl font-semibold">{$_("pick-a-trail")}</h3>
            {/if}
            <button
                class="btn-primary"
                type="button"
                onclick={async () => {
                    if (drawingActive) {
                        await stopDrawing();
                    } else if (replacingRoute) {
                        startReplacementDrawing();
                    } else {
                        startDrawing();
                    }
                }}
            >
                {$formData.expand?.gpx_data
                    ? drawingActive
                        ? $_("stop-editing")
                        : $_("edit-route")
                    : drawingActive
                      ? $_("stop-drawing")
                      : $_("draw-a-route")}</button
            >
        {/if}
        {#if drawingActive && valhallaStore.anchors.length}
            <TrailAnchorList
                anchors={valhallaStore.anchors}
                segments={routeSegments}
                disabled={routeAnchorListUpdating}
                onMove={moveAnchor}
                onDelete={removeAnchor}
                onHover={highlightAnchorMarker}
            ></TrailAnchorList>
        {/if}
        {#if !drawingActive && (isNewTrail || replacingRoute)}
            <div class="flex gap-4 items-center w-full">
                <hr class="basis-full border-input-border" />
                <span class="text-gray-500 uppercase">{$_("or")}</span>
                <hr class="basis-full border-input-border" />
            </div>
            <Button primary={true} type="button" onclick={openFileBrowser}
                >{$formData.expand?.gpx_data
                    ? $_("upload-new-file")
                    : $_("upload-file")}</Button
            >
        {/if}
        <input
            type="file"
            id="fileInput"
            accept=".gpx,.GPX,.tcx,.TCX,.kml,.KML,.kmz,.KMZ,.fit,.FIT"
            style="display: none;"
            onchange={handleFileSelection}
        />
        <hr class="border-separator" />
        <div class="flex gap-x-2">
            <h3 class="text-xl font-semibold">{$_("basic-info")}</h3>
            <button
                aria-label="Edit basic info"
                type="button"
                class="btn-icon"
                style="font-size: 0.9rem"
                onclick={() => (editingBasicInfo = !editingBasicInfo)}
                ><i class="fa fa-{editingBasicInfo ? 'check' : 'pen'}"
                ></i></button
            >
        </div>

        <fieldset
            class="grid grid-cols-2 gap-4 justify-around"
            data-felte-keep-on-remove
        >
            {#if editingBasicInfo}
                <TextField
                    bind:value={$formData.distance}
                    name="distance"
                    label={$_("distance")}
                ></TextField>
                <TextField
                    bind:value={$formData.duration}
                    name="duration"
                    label={$_("est-duration")}
                ></TextField><TextField
                    bind:value={$formData.elevation_gain}
                    name="elevation_gain"
                    label={$_("elevation-gain")}
                ></TextField>
                <TextField
                    bind:value={$formData.elevation_loss}
                    name="elevation_loss"
                    label={$_("elevation-loss")}
                ></TextField>
            {:else}
                <div>
                    <p>{$_("distance")}</p>
                    <span class="font-medium"
                        >{formatDistance($formData.distance)}</span
                    >
                    <input
                        type="hidden"
                        name="distance"
                        value={$formData.distance}
                    />
                </div>
                <div>
                    <p>{$_("est-duration")}</p>
                    <span class="font-medium"
                        >{formatTimeHHMM($formData.duration)}</span
                    >
                    <input
                        type="hidden"
                        name="duration"
                        value={$formData.duration}
                    />
                </div>
                <div>
                    <p>{$_("elevation-gain")}</p>
                    <span class="font-medium"
                        >{formatElevation($formData.elevation_gain)}</span
                    >
                    <input
                        type="hidden"
                        name="elevation_gain"
                        value={$formData.elevation_gain}
                    />
                </div>
                <div>
                    <p>{$_("elevation-loss")}</p>
                    <span class="font-medium"
                        >{formatElevation($formData.elevation_loss)}</span
                    >
                    <input
                        type="hidden"
                        name="elevation_loss"
                        value={$formData.elevation_loss}
                    />
                </div>
            {/if}
        </fieldset>
        <TextField name="name" label={$_("name")} error={$errors.name}
        ></TextField>
        <TextField
            name="location"
            label={$_("location")}
            error={$errors.location}
        ></TextField>
        <Datepicker label={$_("date")} bind:value={$formData.date}></Datepicker>
        <Editor
            extraClasses="min-h-24"
            bind:value={$formData.description}
            label={$_("describe-your-trail")}
        ></Editor>
        <Combobox
            bind:value={getTrailTags, setTrailTags}
            normalizeNewItemText={normalizeNewTagName}
            onupdate={searchTags}
            items={tagItems}
            label={$_("tags")}
            multiple
            chips
        ></Combobox>
        <div class="grid grid-cols-1 gap-y-4">
            <!-- Felte owns the value and writes it from the native change event. -->
            <Select
                id="difficulty"
                name="difficulty"
                label={$_("difficulty")}
                error={$errors.difficulty}
                bind:value={() => $formData.difficulty ?? "", () => {}}
                items={[
                    { text: $_("no-difficulty"), value: "" },
                    { text: $_("easy"), value: "easy" },
                    { text: $_("moderate"), value: "moderate" },
                    { text: $_("difficult"), value: "difficult" },
                ]}
            ></Select>
            <CategoryPicker
                value={categorySelectValue}
                hiddenInputs
                currentCategoryId={data.trail.category}
                fixedDropdown
                onchange={handleCategoryChange}
            ></CategoryPicker>
        </div>

        <Toggle
            name="completed"
            label={$formData.completed ? $_("completed") : $_("not-completed")}
            icon={$formData.completed ? "flag-checkered" : "compass-drafting"}
            onchange={handleCompletedChange}
        ></Toggle>
        {#if $formData.completed}
            <Datepicker
                name="completed_at"
                label={$_("completed-at")}
                error={$errors.completed_at}
                bind:value={$formData.completed_at}
            ></Datepicker>
        {/if}
        <Toggle
            name="public"
            label={$formData.public ? $_("public") : $_("private")}
            icon={$formData.public ? "globe" : "lock"}
        ></Toggle>
        {#if $formData.public && !startPublic}
            <p class="text-sm text-gray-500">{$_("public-federation-hint")}</p>
        {:else if !$formData.public && savedPublic}
            <p class="text-sm text-gray-500">{$_("private-federation-hint")}</p>
        {/if}
        <hr class="border-separator" />
        <h3 class="text-xl font-semibold">
            {$_("waypoints", { values: { n: 2 } })}
        </h3>
        <ul>
            {#each $formData.expand?.waypoints_via_trail ?? [] as waypoint, i}
                <li
                    onmouseenter={() => openMarkerPopup(waypoint)}
                    onmouseleave={() => openMarkerPopup(waypoint)}
                >
                    <WaypointCard
                        {waypoint}
                        mode="edit"
                        onchange={(item) =>
                            handleWaypointMenuClick(waypoint, i, item)}
                    ></WaypointCard>
                </li>
            {/each}
        </ul>
        <button
            class="btn-secondary"
            type="button"
            onclick={() => beforeWaypointModalOpen()}
            ><i class="fa fa-plus mr-2"></i>{$_("add-waypoint")}</button
        >
        <button
            class="btn-secondary"
            type="button"
            onclick={() => openPhotoBrowser()}
            ><i class="fa fa-image mr-2"></i>{$_("from-photos")}</button
        >
        <input
            type="file"
            id="waypoint-photo-input"
            accept={DEVICE_PHOTO_ACCEPT}
            multiple={true}
            style="display: none;"
            onchange={() => handleWaypointPhotoSelection()}
        />
        <PhotoConversionProgress progress={waypointPhotoProgress} />
        <hr class="border-separator" />
        <h3 class="text-xl font-semibold">{$_("photos")}</h3>
        <PhotoPicker
            id="trail"
            trailEditor
            parent={$formData}
            bind:this={photoPicker}
            bind:photos={() => $formData.photos ?? [], (value) => $formData.photos = value}
            bind:thumbnail={$formData.thumbnail}
            bind:photoFiles
        ></PhotoPicker>
        <hr class="border-separator" />
        <h3 class="text-xl font-semibold">{$_("summit-book")}</h3>
        <ul>
            {#each $formData.expand?.summit_logs_via_trail ?? [] as log, i}
                <li>
                    <SummitLogCard
                        {log}
                        mode={log.author == $currentUser?.actor
                            ? "edit"
                            : "show"}
                        onchange={(item) =>
                            handleSummitLogMenuClick(log, i, item)}
                    ></SummitLogCard>
                </li>
            {/each}
        </ul>
        <button
            class="btn-secondary"
            type="button"
            onclick={beforeSummitLogModalOpen}
            ><i class="fa fa-plus mr-2"></i>{$_("add-entry")}</button
        >
        {#if lists.items.length}
            <hr class="border-separator" />
            <h3 class="text-xl font-semibold">
                {$_("list", { values: { n: 2 } })}
            </h3>
            <div class="flex gap-4 flex-wrap">
                {#each lists.items as list}
                    {#if $formData.id && list.trails?.includes($formData.id)}
                        <div
                            class="flex gap-2 items-center border border-input-border rounded-xl p-2"
                        >
                            <img
                                class="w-8 aspect-square rounded-full object-cover"
                                src={list.avatar
                                    ? getFileURL(list, list.avatar, "100x100")
                                    : $theme === "light"
                                      ? emptyStateTrailLight
                                      : emptyStateTrailDark}
                                alt="avatar"
                            />

                            <span class="text-sm">{list.name}</span>
                        </div>
                    {/if}
                {/each}
            </div>
            <Button
                secondary={true}
                tooltip={$_("save-your-trail-first")}
                disabled={page.params.id == "new" && !savedAtLeastOnce}
                type="button"
                onclick={() => listSelectModal.openModal()}
                ><i class="fa fa-plus mr-2"></i>{$_("add-to-list")}</Button
            >
        {/if}
        <hr class="border-separator" />
        <Button
            primary={true}
            large={true}
            type="submit"
            extraClasses="mb-2"
            {loading}>{$_("save-trail")}</Button
        >
    </form>
    <div class="relative">
        {#if drawingActive}
            <div
                in:fly={{ easing: backInOut, x: -30 }}
                out:fly={{ easing: backInOut, x: -30 }}
                class="absolute top-8 left-2 z-50"
            >
                <RouteEditor
                    bind:options={routingOptions}
                    onReverse={reverseTrail}
                    onReset={isNewTrail ? resetTrail : requestReplaceRoute}
                    resetLabel="reset-route"
                    resetAriaLabel="reset-route"
                    onCropToggle={toggleCropMarkers}
                    onCrop={confirmCrop}
                    onUpdateCropRange={updateCropMarkers}
                    cropPreviewTotals={cropPreview?.totals ?? null}
                    onRecalculateElevationData={recalculateElevationData}
                    onUndo={undoRouteEdit}
                    onRedo={redoRouteEdit}
                    bind:showWaypoints={showWaypointsWhileDrawing}
                ></RouteEditor>
            </div>
        {/if}
        <div id="trail-map">
            <MapWithElevationMaplibre
                trails={mapTrail}
                waypoints={$formData.expand?.waypoints_via_trail}
                drawing={drawingActive}
                displayWaypoints={!drawingActive || showWaypointsWhileDrawing}
                showTerrain={true}
                autoGeolocateOnDrawing={page.params.id === "new"}
                onmarkerdragend={moveMarker}
                activeTrail={0}
                bind:map
                bind:this={mapWithElevation}
                oninit={handleMapInit}
                onclick={(target) => handleMapClick(target)}
                oncontextmenu={(target) => handleMapContextMenu(target)}
                onsegmentclick={(data) => handleSegmentClick(data)}
                onsegmentdragend={(data) => handleSegmentDragEnd(data)}
                {buildPoiAnchorAction}
            ></MapWithElevationMaplibre>
        </div>
    </div>
</main>
<WaypointModal bind:this={waypointModal} onsave={saveWaypoint}></WaypointModal>
<WaypointMergeModal
    merge={pendingWaypointMerge}
    bind:this={waypointMergeModal}
    oncreate={createPendingWaypointAnyway}
    onmerge={addPendingWaypointToExisting}
    oncancel={cancelPendingWaypointMerge}
></WaypointMergeModal>
<SummitLogModal bind:this={summitLogModal} onsave={(log) => saveSummitLog(log)}
></SummitLogModal>
<ListSearchModal
    lists={lists.items}
    bind:this={listSelectModal}
    onchange={(e) => handleListSelection(e)}
></ListSearchModal>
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
    id="replace-route-modal"
    title={$_("reset-route")}
    text={$_("reset-route-confirm")}
    action="reset-route"
    deny="cancel"
    bind:this={replaceRouteModal}
    onconfirm={replaceRoute}
></ConfirmModal>

<style>
    #trail-map {
        height: calc(50vh);
    }
    @media only screen and (min-width: 768px) {
        #trail-map,
        form {
            height: calc(100vh - 124px);
        }
    }

    :global(.route-anchor.anchor-list-highlight) {
        border-color: rgb(255 255 255);
        box-shadow:
            0 0 0 4px rgba(var(--primary), 0.35),
            0 0 0 8px rgba(var(--primary), 0.16);
        z-index: 1;
    }
</style>
