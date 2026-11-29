import type { jsPDF } from "jspdf";
import type { PrintElevationProfile, ProfilePathCommand } from "#lib/vendor/maplibre-elevation-profile/print-profile.ts";
import { addAxialPaint } from "./jspdf-axial-shading";

/** Paint the already laid-out print preview using the former image's box. */
export function drawPrintElevationProfile(
    doc: jsPDF, profile: PrintElevationProfile, left: number, top: number, width: number,
) {
    const height = width * profile.aspectRatio;
    const sx = width / profile.width;
    const sy = height / profile.height;
    const x = (pixel: number) => left + pixel * sx;
    const y = (pixel: number) => top + pixel * sy;
    const clip = ({ left, top, right, bottom }: PrintElevationProfile["strokeClip"]) => {
        doc.rect(x(left), y(top), (right - left) * sx, (bottom - top) * sy, null).clip().discardPath();
    };
    // Use top-left millimetres for both the path and its axial shading; keep
    // jsPDF's default mode and graphics state for the rest of the print page.
    const wasAdvanced = doc.isAdvancedAPI();
    if (!wasAdvanced) doc.advancedAPI();
    doc.saveGraphicsState();
    try {
        const { gradient, strokeClip, stroke, fill } = profile;
        const hasCurve = profile.segments.some(commands => commands.length > 1);
        const paint = addAxialPaint(doc, hasCurve ? {
            stops: gradient.stops,
            left: x(gradient.left), right: x(gradient.right),
            clipLeft: x(Math.max(0, strokeClip.left)), clipRight: x(Math.min(profile.width, strokeClip.right)),
        } : undefined);
        clip({ left: 0, top: 0, right: profile.width, bottom: profile.height });

        // Chart.js draws these scale layers before the Filler and dataset.
        for (const { from, to, width, ink, dash, dashOffset } of profile.grid) {
            const vertical = from[0] === to[0];
            const along = vertical ? sy : sx;
            paint.withOpacity(ink.opacity, () => {
                paint.setStroke(width * (vertical ? sx : sy), dash.map(d => d * along), dashOffset * along,
                    "butt", "miter", ink.rgb);
                doc.line(x(from[0]), y(from[1]), x(to[0]), y(to[1]), "S");
            });
        }
        // Preview uses the Helvetica/Arial sans-serif stack. Helvetica is a
        // standard PDF font; retain the browser's measured advance and anchor.
        doc.setFont("helvetica", "normal");
        for (const label of profile.labels) {
            paint.withOpacity(label.ink.opacity, () => {
                doc.setFontSize(label.fontSize * sy * doc.internal.scaleFactor);
                doc.setTextColor(...label.ink.rgb);
                const pdfWidth = doc.getTextWidth(label.text);
                doc.text(label.text, x(label.x), y(label.y), {
                    horizontalScale: pdfWidth ? label.width * sx / pdfWidth : 1,
                });
            });
        }

        // With a zero-range scale Chart.js can render axes but no dataset.
        if (!hasCurve) return;
        const filledPaths = new Map<ProfilePathCommand[], ReturnType<typeof paint.preparePath>>();
        if (fill && Number.isFinite(fill.base) && fill.clip.top < fill.clip.bottom) {
            for (const commands of profile.segments) {
                const start = commands[0].c[0];
                const last = commands.at(-1)!.c;
                const end = last[last.length - 2];
                // The filler closes each open span to the scale origin and
                // clips to its x extent (including any Bézier overshoot).
                const left = Math.max(fill.clip.left, Math.min(start, end));
                const right = Math.min(fill.clip.right, Math.max(start, end));
                if (left >= right) continue;
                paint.withOpacity(fill.opacity, () => {
                    clip({ ...fill.clip, left, right });
                    const drawPath = paint.preparePath(commands, x, y);
                    drawPath({ startX: x(start), endX: x(end), y: y(fill.base) });
                    if (stroke.width > 0) filledPaths.set(commands, drawPath);
                    doc.clip().discardPath();
                    paint.shade();
                });
            }
        }
        if (stroke.width > 0) {
            paint.withOpacity(1, () => {
                clip(strokeClip);
                paint.setStroke(stroke.width * sx, stroke.dash.map(d => d * sx), stroke.dashOffset * sx,
                    stroke.cap, stroke.join);
                for (const commands of profile.segments) {
                    const drawPath = filledPaths.get(commands) ?? paint.preparePath(commands, x, y);
                    drawPath();
                }
                doc.stroke();
            });
        }
    } finally {
        doc.restoreGraphicsState();
        if (!wasAdvanced) doc.compatAPI();
    }
}
