const windowsDevice = /^(?:con|prn|aux|nul|com[0-9]|lpt[0-9]|conin\$|conout\$)$/i;
const encoder = new TextEncoder();

// Produce one portable ZIP path segment, bounded in bytes after normalization.
// Keep the UTF-8 code points intact, and reserve room for any device prefix.
export function zipPathSegment(name: string, fallback: string, maxBytes = 80): string {
    const clean = name.normalize("NFKC").replace(/[<>:"/\\|?*\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/gu, "_").replace(/^[ .]+|[ .]+$/g, "");
    const bounded = clip(clean, maxBytes) || fallback;
    return windowsDevice.test(bounded.split(".", 1)[0].trimEnd()) ? `_${clip(bounded, maxBytes - 1)}` : bounded;
}

function clip(value: string, maxBytes: number): string {
    let clipped = "";
    let size = 0;
    for (const char of value) {
        size += encoder.encode(char).length;
        if (size > maxBytes) break;
        clipped += char;
    }
    return clipped.replace(/[ .]+$/g, "");
}
