import { MAX_REPORT_IMAGE_BYTES, REPORT_IMAGE_TYPES } from "#lib/models/report.ts";

export type ReportImageError = "image_type" | "image_size";

const HEIC_TYPES = ["image/heic", "image/heif"];
const HEIC_EXTENSION = /\.(heic|heif)$/i;

/** Some browsers report no type for a HEIC photo, so the extension decides then. */
export function isHeic(file: File): boolean {
    const type = file.type.toLowerCase();
    return HEIC_TYPES.includes(type) || (type === "" && HEIC_EXTENSION.test(file.name));
}

async function convertHeic(file: File): Promise<File> {
    const heic2any = (await import("heic2any")).default;
    const converted = await heic2any({ blob: file, toType: "image/jpeg" });
    const blob = Array.isArray(converted) ? converted[0] : converted;
    if (!blob) throw new Error("empty conversion");
    return new File([blob], file.name.replace(HEIC_EXTENSION, "") + ".jpg", { type: "image/jpeg" });
}

/**
 * Checks the picked file against what the server accepts and turns a HEIC photo
 * into a JPEG first. The size is measured on the file that would be sent.
 */
export async function prepareReportImage(file: File): Promise<{ file: File } | { error: ReportImageError }> {
    let prepared = file;
    if (isHeic(file)) {
        try {
            prepared = await convertHeic(file);
        } catch {
            return { error: "image_type" };
        }
    } else if (!(REPORT_IMAGE_TYPES as readonly string[]).includes(file.type)) {
        return { error: "image_type" };
    }

    if (prepared.size > MAX_REPORT_IMAGE_BYTES) return { error: "image_size" };
    return { file: prepared };
}
