<script lang="ts">
    import { type Snippet } from "svelte";

    import { SummitLogCreateSchema } from "#lib/models/api/summit_log_schema.ts";
    import GPX from "#lib/models/gpx/gpx.ts";
    import { summitLog } from "#lib/stores/summit_log_store.ts";
    import { fetchGPX } from "#lib/stores/trail_store.ts";
    import { assetIdFromPhotoURL } from "#lib/util/asset_link_util.ts";
    import { cloneDeep } from "#lib/util/deep_util.ts";
    import { validator } from "#lib/vendor/felte-validator-zod/index.ts";
    import { createForm } from "felte";
    import { _ } from "svelte-i18n";
    import { z } from "zod";
    import Datepicker from "../base/datepicker.svelte";
    import Modal from "../base/modal.svelte";
    import Textarea from "../base/textarea.svelte";
    import PhotoPicker from "../photo/photo_picker.svelte";
    import { createModalPhotoSave } from "../photo/modal_photo_save.svelte.ts";
    import TrailPicker from "../trail/trail_picker.svelte";
    import type { SummitLog } from "#lib/models/summit_log.ts";
    import Editor from "../base/editor.svelte";
    import Button from "../base/button.svelte";
    interface Props {
        children?: Snippet<[any]>;
        onsave?: (summitLog: SummitLog, isCurrent: () => boolean, removedPhotoIds: ReadonlySet<string>) => void | boolean | Promise<void | boolean>;
    }

    let { children, onsave }: Props = $props();

    let modal: Modal;
    let photoPicker = $state.raw<PhotoPicker>();
    const photoSave = createModalPhotoSave(() => modal?.isOpen() ?? false);
    let visiblePhotoIds = new Set<string>();
    let removedPhotoIds = new Set<string>();

    function rememberVisiblePhotos(photos: string[] | undefined) {
        for (const photo of photos ?? []) {
            const id = assetIdFromPhotoURL(photo);
            if (id) visiblePhotoIds.add(id);
        }
    }

    export function openModal() {
        photoSave.open();
        const { _photos, _gpx, ...fields } = $summitLog;
        visiblePhotoIds = new Set();
        removedPhotoIds = new Set();
        rememberVisiblePhotos(fields.photos);
        // Snapshot what this session shows, not what a later list refresh sees.
        setFields({ ...cloneDeep(fields), _photos: _photos?.slice(), _gpx });
        modal.openModal();
    }

    function closeModal() {
        photoSave.close();
        modal.closeModal();
    }

    const ClientSummitLogCreateSchema = SummitLogCreateSchema.extend({
        _photos: z.array(z.instanceof(File)).optional(),
        photos: z.array(z.string()).optional(),
        _assetLinks: z.array(z.string()).optional(),
        _gpx: z.instanceof(Blob).optional().nullable(),
        expand: z
            .object({
                gpx_data: z.string().optional(),
            })
            .optional(),
    });

    const { form, errors, data, setFields, handleSubmit } = createForm<
        z.infer<typeof ClientSummitLogCreateSchema>
    >({
        initialValues: $summitLog,
        extend: validator({ schema: ClientSummitLogCreateSchema }),
        onSubmit: async (form, { event }) => {
            const isCurrent = photoSave.getSubmitGuard(event);
            if (!isCurrent?.()) return;
            const shouldClose = await onsave?.(form, isCurrent, removedPhotoIds);
            if (!isCurrent()) return;
            if (shouldClose === false) {
                // Only this open session can learn from its own retry state.
                setFields(form);
                rememberVisiblePhotos(form.photos);
            } else closeModal();
        },
    });

    function setPickedPhotoURLs(photos: string[]) {
        const selected = new Set(photos.map(assetIdFromPhotoURL));
        // Only picker actions authorize removal. A partial response might
        // itself omit a previously visible photo; that is not user intent.
        for (const photo of $data.photos ?? []) {
            const id = assetIdFromPhotoURL(photo);
            if (id && visiblePhotoIds.has(id) && !selected.has(id)) removedPhotoIds.add(id);
        }
        $data.photos = photos;
    }

    let gpxLoading = $state(false);

    async function ensureGpxDataLoaded() {
        if (gpxLoading || !$data.id || !$data.gpx || $data.expand?.gpx_data) {
            return;
        }
        gpxLoading = true;
        try {
            const gpxData = await fetchGPX($data as any, fetch);
            if (!gpxData) {
                return;
            }
            if (!$data.expand) {
                $data.expand = {};
            }
            $data.expand.gpx_data = gpxData;
        } finally {
            gpxLoading = false;
        }
    }

    $effect(() => {
        void ensureGpxDataLoaded();
    });

    async function handleTrailSelection(trailData: string | null) {
        if (!trailData) {
            $data.duration = undefined;
            $data.elevation_gain = undefined;
            $data.elevation_loss = undefined;
            $data.distance = undefined;
            $data.gpx = "";
            if ($data.expand) {
                $data.expand.gpx_data = undefined;
            }
            $data._gpx = null;
            return;
        }
        const gpxObject = GPX.parse(trailData);
        try {
            await gpxObject.correctElevation();
        } catch (e) {
            console.warn("Unable to correct elevation: " + e);
        }

        const totals = gpxObject.features;
        $data.duration = totals.duration / 1000;
        $data.elevation_gain = totals.elevationGain;
        $data.elevation_loss = totals.elevationLoss;
        $data.distance = totals.distance;
        const gpxDate = gpxObject.trk
            ?.at(0)
            ?.trkseg?.at(0)
            ?.trkpt?.at(0)
            ?.time?.toISOString()
            ?.substring(0, 10);

        if (gpxDate !== undefined) {
            $data.date = gpxDate;
        }
        $data.expand!.gpx_data = trailData;
    }

    const children_render = $derived(children);
</script>

<Modal
    id="summit-log-modal"
    title={$data.id ? $_("edit-entry") : $_("add-entry")}
    size="md:min-w-2xl"
    bind:this={modal}
    onclose={photoSave.onClose}
>
    {#snippet children()}
        {@render children_render?.({ openModal })}
    {/snippet}
    {#snippet content()}
        <form id="summit-log-form" class="modal-content space-y-4" use:form
            onsubmitcapture={(event) => photoSave.submit(event, photoPicker, handleSubmit)}>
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
                {#if photoSave.session}
                    {#key photoSave.session}
                        <PhotoPicker
                            id="summitlog-photo-input"
                            parent={$data}
                            bind:this={photoPicker}
                            modalSession={photoSave.session}
                            bind:photos={() => $data.photos ?? [], setPickedPhotoURLs}
                            bind:photoFiles={$data._photos}
                            showThumbnailControls={false}
                        ></PhotoPicker>
                    {/key}
                {/if}
            </div>
            <div class="flex gap-4 items-end">
                {#if $data.expand}
                    <TrailPicker
                        bind:trailFile={$data._gpx}
                        bind:trailData={$data.expand.gpx_data}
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
            <button class="btn-secondary" onclick={closeModal}
                >{$_("cancel")}</button
            >
            <Button primary type="submit" form="summit-log-form" loading={photoSave.saving}
                aria-label={$_("save")} aria-busy={photoSave.saving}>
                {$_("save")}
            </Button>
        </div>
    {/snippet}
</Modal>
