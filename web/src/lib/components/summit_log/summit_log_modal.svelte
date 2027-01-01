<script lang="ts">
    import { type Snippet } from "svelte";

    import { SummitLogCreateSchema } from "#lib/models/api/summit_log_schema.ts";
    import { summitLog } from "#lib/stores/summit_log_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { fetchDisplayRoute, trails_measure } from "#lib/stores/trail_store.ts";
    import { cloneDeep } from "#lib/util/deep_util.ts";
    import { gpxErrorMessage, isGpxRejection } from "#lib/util/gpx_error.ts";
    import { createLatestRequest } from "#lib/util/latest_request.ts";
    import GPX from "#lib/models/gpx/gpx.ts";
    import type { FeatureCollection } from "geojson";
    import { validator } from "#lib/vendor/felte-validator-zod/index.ts";
    import { createForm } from "felte";
    import { _ } from "svelte-i18n";
    import { z } from "zod";
    import Datepicker from "../base/datepicker.svelte";
    import Modal from "../base/modal.svelte";
    import Textarea from "../base/textarea.svelte";
    import PhotoPicker from "../photo/photo_picker.svelte";
    import TrailPicker from "../trail/trail_picker.svelte";
    import type { SummitLog } from "#lib/models/summit_log.ts";
    import Editor from "../base/editor.svelte";
    interface Props {
        children?: Snippet<[any]>;
        onsave?: (summitLog: SummitLog) => void;
    }

    let { children, onsave }: Props = $props();

    let modal: Modal;

    export function openModal() {
        modal.openModal();
    }

    const ClientSummitLogCreateSchema = SummitLogCreateSchema.extend({
        _photos: z.array(z.instanceof(File)).optional(),
        _gpx: z.instanceof(Blob).optional().nullable(),
        expand: z
            .object({
                gpx_data: z.string().optional(),
            })
            .optional(),
    });

    const { form, errors, data, setFields } = createForm<
        z.infer<typeof ClientSummitLogCreateSchema>
    >({
        initialValues: $summitLog,
        extend: validator({ schema: ClientSummitLogCreateSchema }),
        onSubmit: async (form) => {
            onsave?.(form);
            modal.closeModal!();
        },
    });

    const trailSelection = createLatestRequest();

    // The stored route of the log being edited, for the preview only. It lives
    // here and not in the form data, so it can never be posted.
    let existingTrack: FeatureCollection | undefined = $state();
    let trackLoading = $state(false);
    let trackRequestedFor: string | undefined;

    $effect(() => {
        setFields(cloneDeep($summitLog));
        trailSelection.invalidate();
        existingTrack = undefined;
        trackRequestedFor = undefined;
    });

    $effect(() => {
        if ($summitLog._gpx) {
            $data._gpx = $summitLog._gpx;
        }
    });

    function parseRoute(gpxData: string | undefined): FeatureCollection | undefined {
        if (!gpxData) {
            return undefined;
        }
        try {
            return GPX.parse(gpxData).toGeoJSON();
        } catch {
            return undefined;
        }
    }

    async function ensureTrackLoaded() {
        if (
            trackLoading ||
            !$data.id ||
            !$data.gpx ||
            existingTrack ||
            $data.expand?.gpx_data ||
            trackRequestedFor === $data.id
        ) {
            return;
        }
        const id = $data.id;
        trackRequestedFor = id;
        trackLoading = true;
        try {
            const route = await fetchDisplayRoute($data, "summit_logs", fetch);
            // The form may have moved on to another log or cleared the route.
            if ($data.id === id && $data.gpx) {
                existingTrack = route.track ?? parseRoute(route.gpx_data);
            }
        } finally {
            trackLoading = false;
        }
    }

    $effect(() => {
        void ensureTrackLoaded();
    });

    function clearMetrics(): void {
        $data.duration = undefined;
        $data.elevation_gain = undefined;
        $data.elevation_loss = undefined;
        $data.distance = undefined;
    }

    function clearTrailSelection(): void {
        clearMetrics();
        $data.gpx = "";
        if ($data.expand) {
            $data.expand.gpx_data = undefined;
        }
        $data._gpx = null;
        existingTrack = undefined;
    }

    async function handleTrailSelection(trailData: string | null) {
        const isCurrent = trailSelection.begin();
        if (!trailData) {
            clearTrailSelection();
            return;
        }

        // A date picked while the preview is pending wins over the file's.
        const dateBefore = $data.date;
        // The preview has no elevation correction; the save applies it.
        try {
            const measurement = await trails_measure(trailData, { collection: "summit_logs" });
            if (!isCurrent()) return;
            $data.duration = measurement.duration;
            $data.elevation_gain = measurement.elevation_gain;
            $data.elevation_loss = measurement.elevation_loss;
            $data.distance = measurement.distance;
            if (measurement.date && $data.date === dateBefore) {
                $data.date = measurement.date;
            }
        } catch (e) {
            console.error(e);
            if (!isCurrent()) return;

            if (isGpxRejection(e)) {
                show_toast({
                    type: "error",
                    icon: "close",
                    text: $_(gpxErrorMessage(e, "error-reading-file")),
                });
                clearTrailSelection();
                return;
            }
            // The file may be fine: keep it, the save measures it. The old
            // values must not reach the server as if they were this file's.
            show_toast({
                type: "warning",
                icon: "warning",
                text: $_("gpx-preview-unavailable"),
            });
            clearMetrics();
        }
        existingTrack = undefined;
        $data.expand!.gpx_data = trailData;
    }

    const children_render = $derived(children);
</script>

<Modal
    id="summit-log-modal"
    title={$data.id ? $_("edit-entry") : $_("add-entry")}
    size="md:min-w-2xl"
    bind:this={modal}
>
    {#snippet children({ openModal })}
        {@render children_render?.({ openModal })}
    {/snippet}
    {#snippet content()}
        <form id="summit-log-form" class="modal-content space-y-4" use:form>
            <div class="flex">
                <Datepicker
                    name="date"
                    label={$_("date")}
                    error={$errors.date}
                    bind:value={$data.date}
                ></Datepicker>
            </div>
            <div>
                <label
                    for="summitlog-photo-input"
                    class="text-sm font-medium pb-1"
                >
                    {$_("photos")}
                </label>
                <PhotoPicker
                    id="summitlog-photo-input"
                    parent={$data}
                    bind:photos={$data.photos}
                    bind:photoFiles={$data._photos}
                    showThumbnailControls={false}
                ></PhotoPicker>
            </div>
            <div class="flex gap-4 items-end">
                {#if $data.expand}
                    <TrailPicker
                        bind:trailFile={$data._gpx}
                        bind:trailData={$data.expand.gpx_data}
                        track={existingTrack}
                        hasTrail={Boolean($data.gpx)}
                        label={$_("trail", { values: { n: 1 } })}
                        onchange={(trail) => handleTrailSelection(trail)}
                    ></TrailPicker>
                {/if}
                <div class="basis-full">
                    <Editor
                        bind:value={$data.text}
                        extraClasses="min-h-28"
                        label={$_("text")}
                        error={$errors.text}
                        searchListPosition="fixed"
                    ></Editor>
                </div>
            </div>
        </form>
    {/snippet}
    {#snippet footer()}
        <div class="flex items-center gap-4">
            <button class="btn-secondary" onclick={() => modal.closeModal()}
                >{$_("cancel")}</button
            >
            <button class="btn-primary" type="submit" form="summit-log-form"
                >{$_("save")}</button
            >
        </div>
    {/snippet}
</Modal>
