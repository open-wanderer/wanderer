import { get } from "svelte/store";
import { _ } from "svelte-i18n";
import type JSZip from "jszip";
import { assetIdFromPhotoURL } from "./asset_link_util";
import { fetchPhotoForExport, getFileURL, photoExportFilename } from "./file_util";
import { zipPathSegment } from "./zip_path";

export interface MissingExportPhoto {
    trail: string;
    filename: string;
    inventory?: { position: number; assetId?: string };
}

// Both single-trail and account exports use this loop. Photo failures cannot
// discard the GPX/JSON and the photos already written to the archive.
export async function appendExportPhotos(
    folder: JSZip | null | undefined,
    trail: { name: string; photos?: string[]; collectionId?: string; id?: string },
    { accountTrailFolder, request = fetch }: { accountTrailFolder?: string; request?: typeof fetch } = {},
): Promise<MissingExportPhoto[]> {
    if (!folder) throw new Error("Photo export folder unavailable");
    const missing: MissingExportPhoto[] = [];
    const usedNames = new Set<string>();
    for (const [index, photo] of (trail.photos ?? []).entries()) {
        try {
            const blob = await fetchPhotoForExport(getFileURL(trail, photo), request);
            const filename = accountTrailFolder
                ? portablePhotoFilename(photoExportFilename(photo, blob.type), usedNames)
                : photoExportFilename(photo, blob.type, usedNames);
            folder.file(filename, new Uint8Array(await blob.arrayBuffer()));
        } catch {
            const filename = photoExportFilename(photo);
            if (!accountTrailFolder) {
                missing.push({ trail: trail.name, filename });
                continue;
            }
            const assetId = assetIdFromPhotoURL(photo);
            missing.push({
                trail: accountTrailFolder,
                // The /assets/{id}/file endpoint doesn't supply a source
                // filename in the URL. Don't invent an archive path for it.
                filename: assetId && photo.split(/[?#]/, 1)[0].endsWith(`/api/v1/assets/${assetId}/file`) ? "" : zipPathSegment(filename, "photo"),
                inventory: { position: index + 1, assetId },
            });
        }
    }
    return missing;
}

function portablePhotoFilename(filename: string, usedNames: Set<string>): string {
    const extension = filename.match(/\.[a-z0-9]{1,12}$/i)?.[0] ?? "";
    const stem = filename.slice(0, filename.length - extension.length);
    for (let i = 1; ; i++) {
        const suffix = (i === 1 ? "" : `-${i}`) + extension;
        const name = zipPathSegment(stem, "photo", 80 - suffix.length) + suffix;
        const key = name.toUpperCase();
        if (usedNames.has(key)) continue;
        usedNames.add(key);
        return name;
    }
}

export function missingExportPhotoNames(missing: MissingExportPhoto[]): string {
    const names = missing.slice(0, 5).map((photo) => {
        if (photo.inventory) return accountPhotoIdentity(photo.trail, photo.inventory);
        const filename = /^[a-z0-9]{15}\.bin$/.test(photo.filename) ? `${get(_)("export-photo-name-unavailable")} (${photo.filename.slice(0, 15)})` : photo.filename;
        return `${photo.trail}: ${filename}`.slice(0, 120);
    }).join("; ");
    return missing.length > 5 ? `${names}; ${get(_)("photo-names-more", { values: { n: missing.length - 5 } })}` : names;
}

export function addMissingPhotoReport(zip: JSZip, missing: MissingExportPhoto[]): void {
    if (!missing.length) return;
    const lines = missing.map((photo) => {
        if (!photo.inventory) return `${photo.trail}: ${photo.filename}`;
        return accountPhotoIdentity(photo.trail, photo.inventory) + (photo.filename ? `, source filename: ${photo.filename}` : "");
    });
    zip.file("missing-photos.txt", lines.join("\n") + "\n");
}

function accountPhotoIdentity(trail: string, photo: NonNullable<MissingExportPhoto["inventory"]>): string {
    return `${trail}: #${photo.position}${photo.assetId ? ` [${photo.assetId}]` : ""}`;
}
