<script lang="ts">
    import emptyStateUploadDark from "#lib/assets/svgs/empty_states/empty_state_upload_dark.svg";
    import emptyStateUploadLight from "#lib/assets/svgs/empty_states/empty_state_upload_light.svg";
    import Button from "#lib/components/base/button.svelte";
    import TrailExportModal from "#lib/components/trail/trail_export_modal.svelte";
    import { RecordIdValueSchema } from "#lib/models/api/base_schema.ts";
    import { ASSET_INVENTORY_UNAVAILABLE } from "#lib/models/asset.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { fetchGPX, trails_upload } from "#lib/stores/trail_store.ts";
    import { processUploadQueue, enqueueUpload, type Upload } from "#lib/stores/upload_store.svelte.ts";
    import { ownedTrailExportPages } from "#lib/stores/trail_export_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { accountSummitLogCsv } from "#lib/util/account_export_csv.ts";
    import { APIError } from "#lib/util/api_util.ts";
    import { saveAs } from "#lib/util/file_util.ts";
    import { appendExportPhotos, addMissingPhotoReport, missingExportPhotoNames, type MissingExportPhoto } from "#lib/util/photo_export_archive.ts";
    import { trail2gpx } from "#lib/util/gpx_util.ts";
    import { zipPathSegment } from "#lib/util/zip_path.ts";
    import { gpx } from "#lib/vendor/toGeoJSON/toGeoJSON.js";
    import JSZip from "jszip";
    import { _ } from "svelte-i18n";

    let exportModal: TrailExportModal;

    let offerUpload: boolean = $state(false);

    function openFileBrowser() {
        document.getElementById("file-input")!.click();
    }

    function handleDragOver(e: DragEvent) {
        e.preventDefault();
        offerUpload = true;
    }

    function handleDragLeave(e: DragEvent) {
        offerUpload = false;
    }

    function handleDrop(e: DragEvent) {
        e.preventDefault();
        offerUpload = false;
        handleFileSelection(e.dataTransfer?.files);
    }

    async function handleFileSelection(files?: FileList | null) {
        if (!files) {
            files = (document.getElementById("file-input") as HTMLInputElement)
                .files;
        }

        if (!files) {
            return;
        }

        for (let i = 0; i < files.length; i++) {
            const u: Upload = {
                file: files[i],
                progress: 0,
                status: "enqueued",
                function: trails_upload,
            };
            enqueueUpload(u);
        }

        await processUploadQueue();
    }

    async function exportTrails({ fileFormat, photos, summitLog }: {
        fileFormat: "gpx" | "json";
        photos: boolean;
        summitLog: boolean;
    }) {
        try {
            if (!$currentUser?.actor) throw new Error("Unauthenticated");

            const zip = new JSZip();
            const photoDir = zipPathSegment($_("photos"), "Photos", 32);
            const summitName = zipPathSegment($_("summit-book"), "Summit Book", 32);
            const missing: MissingExportPhoto[] = [];

            for await (const trails of ownedTrailExportPages($currentUser.actor, photos)) {
                for (const trail of trails) {
                    const id = RecordIdValueSchema.parse(trail.id);
                    const name = zipPathSegment(trail.name, "Trail");
                    const accountTrailFolder = `${name} [${id}]`;
                    const trailFolder = zip.folder(accountTrailFolder)!;
                    const gpxData: string = await fetchGPX(trail);
                    (trail.expand ??= {}).gpx_data = gpxData;
                    let fileData: string = await trail2gpx(trail, $currentUser);
                    if (fileFormat === "json") {
                        fileData = JSON.stringify(
                            gpx(
                                new DOMParser().parseFromString(
                                    fileData,
                                    "text/xml",
                                ),
                            ),
                        );
                    }
                    trailFolder.file(`${name}.${fileFormat}`, fileData);
                    if (photos) {
                        missing.push(...await appendExportPhotos(trailFolder.folder(photoDir), trail, { accountTrailFolder }));
                    }
                    if (summitLog) {
                        trailFolder.file(`${name} - ${summitName}.csv`, accountSummitLogCsv(trail.expand.summit_logs_via_trail));
                    }
                }
            }

            addMissingPhotoReport(zip, missing);
            const blob = await zip.generateAsync({ type: "blob" });
            saveAs(blob, `wanderer-export-${Date.now()}.zip`);
            if (missing.length) show_toast({ type: "warning", icon: "warning", text: $_("export-photos-skipped", { values: { n: missing.length, names: missingExportPhotoNames(missing) } }) }, 10000);
        } catch (e) {
            const inventoryUnavailable = e instanceof APIError && e.status === 503 && e.message === ASSET_INVENTORY_UNAVAILABLE;
            if (!inventoryUnavailable) console.error(e);
            show_toast({
                type: "error",
                icon: "close",
                text: $_(inventoryUnavailable ? "error-exporting-photo-inventory" : "error-exporting-trail"),
            });
        }
    }

</script>

<svelte:head>
    <title>{$_("settings")} | wanderer</title>
</svelte:head>

<div class="space-y-6">
    <h3 class="text-2xl font-semibold">{$_("import")}</h3>
    <hr class="mt-4 mb-6 border-input-border" />
    <button
        class="drop-area relative h-64 w-full p-4 border border-content border-dashed rounded-xl flex items-center justify-center text-gray-500 bg-background cursor-pointer hover:bg-menu-item-background-hover focus:bg-menu-item-background-focus transition-colors"
        class:border-2={offerUpload}
        onclick={openFileBrowser}
        ondragover={handleDragOver}
        ondragleave={handleDragLeave}
        ondrop={handleDrop}
    >
        <div class="">
            <img
                class="rounded-full aspect-square mx-auto"
                src={$theme === "light"
                    ? emptyStateUploadLight
                    : emptyStateUploadDark}
                alt="Empty State showing a wanderer going into the distance"
            />
            {$_("import-hint")}
        </div>
    </button>

    <input
        type="file"
        id="file-input"
        accept=".gpx,.GPX,.tcx,.TCX,.kml,.KML,.fit,.FIT"
        multiple={true}
        style="display: none;"
        onchange={() => handleFileSelection()}
    />
    <h3 class="text-2xl font-semibold">{$_("export")}</h3>
    <hr class="mt-4 mb-6 border-input-border" />
    <Button secondary={true} onclick={() => exportModal.openModal()}
        >{$_("export-all-trails")}</Button
    >
</div>

<TrailExportModal bind:this={exportModal} onexport={exportTrails}
></TrailExportModal>
