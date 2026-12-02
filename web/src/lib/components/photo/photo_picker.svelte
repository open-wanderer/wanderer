<script lang="ts">
    import type { Asset } from "#lib/models/asset.ts";
    import { assetFileCoordinatesFor, markAssetFileMetadata } from "#lib/stores/asset_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { assetIdFromPhotoURL, expandedPhotoAssets, isGeneratedRoutePreviewAsset } from "#lib/util/asset_link_util.ts";
    import { ASSET_UPLOAD_ACCEPT, convertAssetUploadFile, isAssetUploadImage, isSupportedAssetUpload } from "#lib/util/asset_upload_util.ts";
    import { extractPhotoExifMetadata, type GPSCoordinates } from "#lib/util/exif_util.ts";
    import { getFileURL } from "#lib/util/file_util.ts";
    import { photoFilePreview } from "#lib/util/photo_preview_util.ts";
    import { onDestroy } from "svelte";
    import { _ } from "svelte-i18n";
    import { replacedPreparationFailure, type ModalPhotoSession } from "./modal_photo_save.svelte.ts";
    import PhotoCard from "./photo_card.svelte";

    interface Props {
        id: string;
        photos?: string[];
        photoFiles: File[] | undefined;
        parent: { [key: string]: any };
        thumbnail?: number;
        showThumbnailControls?: boolean;
        showExifControls?: boolean;
        maxSizeBytes?: number;
        trailEditor?: boolean;
        modalSession?: ModalPhotoSession;
        onexif?: (src: string, coordinates?: GPSCoordinates) => void | Promise<void>;
    }

    let {
        id,
        photos = $bindable(undefined),
        photoFiles = $bindable(),
        parent,
        thumbnail = $bindable(0),
        showThumbnailControls = true,
        showExifControls = false,
        maxSizeBytes = 20971520,
        trailEditor = false,
        modalSession,
        onexif,
    }: Props = $props();

    let photoPreviews: string[] = $state([]);
    let saving = $state(false);
    let offerUpload = $state(false);
    const pendingSelections = new Set<Promise<void>>();
    const preparationFailures = new Map<string, symbol>();
    const lifetime = new AbortController();
    const photoPreparationTimeoutMs = 30_000;
    let tracksPreparation = $derived(trailEditor || modalSession !== undefined);

    onDestroy(() => lifetime.abort());

    // Editors take a snapshot after all picks made before Save settle.
    // Lock synchronously, including while those picks are still being prepared.
    export async function beginSave(): Promise<string[]> {
        saving = true;
        offerUpload = false;
        await Promise.all(pendingSelections);
        const failed = [...preparationFailures.keys()];
        preparationFailures.clear();
        return failed;
    }

    export function endSave() {
        saving = false;
    }

    // A generated route preview is only the thumbnail of a trail without other
    // photos (thumbnailPhotoIndex in asset_link_util.ts). While the editor
    // holds a real photo, saved or pending, the preview is not offered as one.
    let routePreviews = $derived(routePreviewPhotos(photos ?? [], expandedPhotoAssets(parent, "trail")));
    let hasRealPhoto = $derived(
        (photos ?? []).some((photo) => !routePreviews.has(photo)) ||
            Boolean(photoFiles?.length),
    );

    function routePreviewPhotos(shown: string[], assets: Asset[]): Set<string> {
        const previewIds = new Set(assets.filter((asset) => isGeneratedRoutePreviewAsset(asset)).map((asset) => asset.id));
        return new Set(shown.filter((photo) => previewIds.has(assetIdFromPhotoURL(photo) ?? "")));
    }

    $effect(() => {
        let canceled = false;
        Promise.all((photoFiles ?? []).map(photoFilePreview)).then((previews) => {
            if (!canceled) photoPreviews = previews;
        }).catch(() => {});
        return () => { canceled = true; };
    });

    function handlePhotoDragOver(e: DragEvent) {
        e.preventDefault();
        if (saving) {
            if (e.dataTransfer) e.dataTransfer.dropEffect = "none";
            return;
        }
        offerUpload = true;
    }

    function handlePhotoDragLeave() {
        offerUpload = false;
    }

    function handlePhotoDrop(e: DragEvent) {
        e.preventDefault();
        offerUpload = false;
        if (saving) return;
        void handlePhotoSelection(Array.from(e.dataTransfer?.files ?? []));
    }

    function openPhotoBrowser() {
        if (saving) return;
        document.getElementById(`${id}-photo-input`)!.click();
    }

    function handlePhotoInput(e: Event & { currentTarget: HTMLInputElement }) {
        const files = Array.from(e.currentTarget.files ?? []);
        if (tracksPreparation) e.currentTarget.value = "";
        void handlePhotoSelection(files);
    }

    async function handlePhotoSelection(files: File[]) {
        if (saving || !files.length) return;
        const session = modalSession;
        const earlierFailures = tracksPreparation ? new Map(preparationFailures) : undefined;
        const preparation = preparePhotos(files, earlierFailures, session);
        if (tracksPreparation) pendingSelections.add(preparation);
        try {
            await preparation;
        } finally {
            pendingSelections.delete(preparation);
        }
    }

    async function preparePhoto(file: File, signal?: AbortSignal) {
        const metadata = isAssetUploadImage(file) ? await extractPhotoExifMetadata(file) : undefined;
        signal?.throwIfAborted();
        const photo = await convertAssetUploadFile(file);
        return { photo, metadata };
    }

    async function prepareBoundedPhoto(file: File, lifetimeSignal: AbortSignal) {
        // heic2any may never settle on a FileReader/worker error. It has no
        // cancel API; only the winning result can enter the selection below.
        lifetimeSignal.throwIfAborted();
        const controller = new AbortController();
        const abort = () => controller.abort();
        const aborted = new Promise<never>((_, reject) =>
            controller.signal.addEventListener("abort", () => reject(controller.signal.reason), { once: true }),
        );
        lifetimeSignal.addEventListener("abort", abort, { once: true });
        const timer = setTimeout(abort, photoPreparationTimeoutMs);
        try {
            return await Promise.race([preparePhoto(file, controller.signal), aborted]);
        } finally {
            clearTimeout(timer);
            lifetimeSignal.removeEventListener("abort", abort);
        }
    }

    function retireReplacedFailure(name: string, earlierFailures: Map<string, symbol>) {
        // A later pick may deliberately replace a file with the same name,
        // or with the same stem in a readable format. An ambiguous stem
        // isn't enough to identify which failure was replaced.
        const failed = replacedPreparationFailure(name, earlierFailures.keys());
        if (failed !== undefined && preparationFailures.get(failed) === earlierFailures.get(failed)) {
            preparationFailures.delete(failed);
        }
    }

    async function preparePhotos(files: File[], earlierFailures?: Map<string, symbol>, session?: ModalPhotoSession) {
        const isCurrent = () => !earlierFailures ||
            (!lifetime.signal.aborted && (!session || session.isCurrent()));
        const rememberFailure = (file: File) => {
            if (earlierFailures) preparationFailures.set(file.name, Symbol());
        };
        for (const file of files) {
            if (!isCurrent()) return;
            if (file.size > maxSizeBytes) {
                rememberFailure(file);
                show_toast({
                    type: "error",
                    text: $_("file-too-big", {
                        values: { file: file.name, size: "20 MB" },
                    }),
                    icon: "close",
                });
                continue;
            }
            if (!isSupportedAssetUpload(file)) {
                rememberFailure(file);
                show_toast({ type: "error", text: $_("photo-file-type-not-supported", { values: { file: file.name } }), icon: "close" });
                continue;
            }

            try {
                const { photo, metadata } = await (earlierFailures
                    ? prepareBoundedPhoto(file, session?.signal ?? lifetime.signal)
                    : preparePhoto(file));
                if (!isCurrent()) return;
                markAssetFileMetadata(photo, metadata);
                photoFiles = [...(photoFiles ?? []), photo];
                // Do not retire a failure raised after this selection started,
                // including a failing sibling or a repeated failure at Save.
                if (earlierFailures) retireReplacedFailure(file.name, earlierFailures);
                session?.notePrepared(file.name);
            } catch {
                if (!isCurrent()) return;
                rememberFailure(file);
                show_toast({ type: "error", text: $_("photo-conversion-failed", { values: { file: file.name } }), icon: "close" });
            }
        }
    }

    function makePhotoThumbnail(index: number) {
        if (saving) return;
        thumbnail = index;
    }

    function handlePhotoDelete(index: number) {
        if (saving) return;
        if (thumbnail == index) {
            thumbnail = 0;
        } else if (thumbnail > index) {
            thumbnail -= 1;
        }

        if (index >= (photos?.length ?? 0)) {
            if (!photoFiles) {
                photoFiles = [];
            }
            const adjustedIndex = index - (photos?.length ?? 0);
            photoFiles = photoFiles.filter((_, i) => i !== adjustedIndex);
            photoPreviews = photoPreviews.filter((_, i) => i !== adjustedIndex);
        } else {
            photos = photos?.filter((_, i) => i !== index);
        }
    }

    function handlePhotoExif(index: number, src: string) {
        if (saving) return;
        const fileIndex = index - (photos?.length ?? 0);
        const coordinates = fileIndex >= 0 ? assetFileCoordinatesFor(photoFiles?.[fileIndex]) : undefined;
        // Thumbnails carry no EXIF data, so saved photos are read from the original file.
        onexif?.(fileIndex >= 0 ? src : getFileURL(parent, (photos ?? [])[index]), coordinates);
    }

</script>

<div
    class="flex gap-x-4 max-w-full shrink-0 rounded-xl {offerUpload && !saving
        ? 'outline-dashed outline-input-border'
        : ''}"
    role="dialog"
    tabindex="0"
    ondragover={handlePhotoDragOver}
    ondragleave={handlePhotoDragLeave}
    ondrop={handlePhotoDrop}
>
    <fieldset class="contents" disabled={saving}>
        <button aria-label="Open photo browser" class="btn-secondary h-32 w-32 shrink-0 grow-0 basis-auto" type="button" onclick={openPhotoBrowser}><i class="fa fa-plus"></i></button>
        <input
            type="file"
            id="{id}-photo-input"
            accept={ASSET_UPLOAD_ACCEPT}
            multiple={true}
            style="display: none;"
            onchange={handlePhotoInput}
        />
        <div class="flex overflow-x-auto gap-x-3 w-full">
            {#each (photos ?? []).concat(photoPreviews) as photo, i}
                <div class="shrink-0 grow-0 basis-auto">
                    <PhotoCard
                        src={i >= (photos?.length ?? 0) ? photo : getFileURL(parent, photo, "600x0")}
                        ondelete={() => handlePhotoDelete(i)}
                        isThumbnail={thumbnail === i}
                        onthumbnail={() => makePhotoThumbnail(i)}
                        onexif={(src) => handlePhotoExif(i, src)}
                        showThumbnailControls={showThumbnailControls && !(hasRealPhoto && routePreviews.has(photo))}
                        {showExifControls}
                    ></PhotoCard>
                </div>
            {/each}
        </div>
    </fieldset>
</div>
{#if modalSession}
    <div role="alert" aria-atomic="true">
        {#if modalSession.failedFiles.length}
            <p class="mt-2 rounded-md border border-red-400 px-3 py-2 text-sm">
                {$_("trail-save-photo-preparation-failed", {
                    values: { files: modalSession.failedFiles.join(", ") },
                })}
            </p>
        {/if}
    </div>
{/if}
