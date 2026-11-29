import { LineElement, type Chart, type Color, type LinearScaleOptions, type Scale } from "chart.js";
import { _alignPixel, color, getDatasetClipArea } from "chart.js/helpers";

type RGB = readonly [number, number, number];
type Ink = { rgb: RGB; opacity: number };
type Point = [number, number];
type Bounds = { left: number; top: number; right: number; bottom: number };
type PrintScale = Scale<LinearScaleOptions>;

export type ElevationGradient = {
    left: number;
    right: number;
    stops: readonly { offset: number; color: string }[];
};

export type ProfilePathCommand =
    | { op: "m" | "l"; c: Point }
    | { op: "c"; c: [number, number, number, number, number, number] };

export type ProfileStroke = {
    width: number;
    dash: readonly number[];
    dashOffset: number;
    cap?: CanvasLineCap;
    join?: CanvasLineJoin;
};

/** A snapshot in the preview's logical canvas pixels, not GPX or device pixels. */
export type PrintElevationProfile = {
    width: number;
    height: number;
    aspectRatio: number;
    grid: (ProfileStroke & { from: Point; to: Point; ink: Ink })[];
    labels: { text: string; x: number; y: number; width: number; fontSize: number; ink: Ink }[];
    segments: ProfilePathCommand[][];
    gradient: ElevationGradient;
    stroke: ProfileStroke;
    strokeClip: Bounds;
    fill?: { base: number; opacity: number; clip: Bounds };
};

type PreviewPaint = {
    gradient: ElevationGradient;
    fill: CanvasGradient;
    fillOpacity: number;
};

function inkFromColor(value: Color | undefined): Ink | undefined {
    if (typeof value !== "string") return;
    const parsed = color(value);
    const hex = parsed.hexString();
    if (!hex) return;
    const { r, g, b } = parsed.rgb;
    // Chart.js' color helper rounds rgb.a to two decimals. Its hex retains the
    // full 8-bit alpha for the print labels and grid (e.g. #0002).
    const alpha = hex.length === 5 ? hex[4].repeat(2) : hex.length === 9 ? hex.slice(-2) : "ff";
    // The default axis border is an rgba() with a fractional alpha, not hex.
    const rgbaAlpha = /^rgba\([^,]+,[^,]+,[^,]+,\s*([\d.]+)\)$/.exec(value)?.[1];
    return { rgb: [r, g, b], opacity: rgbaAlpha ? Number(rgbaAlpha) : parseInt(alpha, 16) / 255 };
}

type GridLineItem = {
    x1: number; y1: number; x2: number; y2: number;
    tx1: number; ty1: number; tx2: number; ty2: number;
    color: Color; width: number; borderDash: number[]; borderDashOffset: number;
    tickColor: Color; tickWidth: number; tickBorderDash: number[]; tickBorderDashOffset: number;
};

function collectGrid(chart: Chart, scales: PrintScale[]): PrintElevationProfile["grid"] {
    const result: PrintElevationProfile["grid"] = [];
    const add = (from: Point, to: Point, width: number, color: Color, dash: number[] = [], dashOffset = 0) => {
        const ink = inkFromColor(color);
        if (ink?.opacity && width > 0 && [...from, ...to].every(Number.isFinite)) {
            result.push({ from, to, width, ink, dash: [...dash], dashOffset });
        }
    };

    const borders: Parameters<typeof add>[] = [];
    for (const scale of scales) {
        // Chart.js 4.6 caches the resolved, pixel-aligned segments during drawGrid.
        // There is no public getter; read just these fields, without laying out new ticks.
        const { _gridLineItems: items, _borderValue: borderValue } = scale as PrintScale & {
            readonly _gridLineItems?: readonly GridLineItem[];
            readonly _borderValue?: number;
        };
        if (!scale.options.display || !items || borderValue === undefined) continue;
        const { grid, border } = scale.options;
        if (grid.display) {
            for (const item of items) {
                if (grid.drawOnChartArea) {
                    add([item.x1, item.y1], [item.x2, item.y2], item.width, item.color,
                        item.borderDash, item.borderDashOffset);
                }
                if (grid.drawTicks) {
                    add([item.tx1, item.ty1], [item.tx2, item.ty2], item.tickWidth, item.tickColor,
                        item.tickBorderDash, item.tickBorderDashOffset);
                }
            }
        }
        // drawBorder uses the cached border position and extends the ends by half
        // the line widths. The axis border itself is solid, unlike the y grid.
        if (!border.display || typeof border.width !== "number" || typeof border.color !== "string") continue;
        const width = border.width;
        const endWidth = items[0]?.width ?? width;
        if (scale.isHorizontal()) {
            borders.push([
                [_alignPixel(chart, scale.left, width) - width / 2, borderValue],
                [_alignPixel(chart, scale.right, endWidth) + endWidth / 2, borderValue],
                width, border.color,
            ]);
        } else {
            borders.push([
                [borderValue, _alignPixel(chart, scale.top, width) - width / 2],
                [borderValue, _alignPixel(chart, scale.bottom, endWidth) + endWidth / 2],
                width, border.color,
            ]);
        }
    }
    for (const args of borders) add(...args);
    return result;
}

function collectLabels(chart: Chart, scales: PrintScale[]): PrintElevationProfile["labels"] {
    const labels: PrintElevationProfile["labels"] = [];
    const { ctx } = chart;
    ctx.save();
    try {
        for (const scale of scales) {
            if (!scale.options.display || !scale.options.ticks.display) continue;
            for (const { label, font, textOffset, options } of scale.getLabelItems()) {
                const ink = inkFromColor(options.color);
                if (!options.translation || !ink?.opacity) continue;
                const [x, y] = options.translation;
                if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(textOffset)) continue;
                ctx.font = font.string;
                // The two print axes have no label rotation. Keep the resolved
                // alignment, text width and canvas baseline when writing PDF text.
                const baseline = options.textBaseline ?? "alphabetic";
                ctx.textBaseline = baseline;
                (Array.isArray(label) ? label : [label]).forEach((value, i) => {
                    const text = String(value);
                    const metrics = ctx.measureText(text);
                    const align = options.textAlign === "right" ? 1 : options.textAlign === "center" ? 0.5 : 0;
                    // Older browsers do not expose the baseline metric.
                    const shift = metrics.alphabeticBaseline ??
                        (baseline === "bottom" ? font.size * 0.2 : baseline === "middle" ? -font.size * 0.28 : 0);
                    labels.push({
                        text, x: x - align * metrics.width, y: y + textOffset + i * Number(font.lineHeight) - shift,
                        width: metrics.width, fontSize: font.size, ink,
                    });
                });
            }
        }
    } finally {
        ctx.restore();
    }
    return labels;
}

export function snapshotPrintProfile(
    chart: Chart<"line", number[], number>,
    paints: WeakMap<CanvasGradient, PreviewPaint>,
): PrintElevationProfile | undefined {
    const { chartArea, width, height } = chart;
    if (!chartArea || ![chartArea.width, chartArea.height, width, height]
        .every(size => Number.isFinite(size) && size > 0)) return;
    const meta = chart.getDatasetMeta(0);
    const line = meta.dataset;
    if (!(line instanceof LineElement) || !meta.visible || !line.points?.length) return;
    const { borderColor, backgroundColor, fill, borderWidth, borderDash, borderDashOffset,
        borderCapStyle, borderJoinStyle } = line.options;
    const paint = borderColor instanceof CanvasGradient ? paints.get(borderColor) : undefined;
    const bounds = chart.canvas.getBoundingClientRect();
    // Match the former image box, which measured the canvas via integer
    // HTMLImageElement.width/height (independent of the device pixel ratio).
    const displayWidth = Math.trunc(bounds.width);
    const displayHeight = Math.trunc(bounds.height);
    if (!paint || !displayWidth || !displayHeight) return;

    const segments: ProfilePathCommand[][] = [];
    for (const segment of line.segments) {
        const commands: ProfilePathCommand[] = [];
        const path = {
            moveTo: (...c: Point) => commands.push({ op: "m", c }),
            lineTo: (...c: Point) => commands.push({ op: "l", c }),
            bezierCurveTo: (...c: [number, number, number, number, number, number]) => commands.push({ op: "c", c }),
        };
        // The line has already been drawn with animations disabled. Chart.js
        // emits the existing control points to this path sink (like a Path2D).
        line.pathSegment(path as unknown as CanvasRenderingContext2D, segment, {});
        if (commands.length && commands.every(({ c }) => c.every(Number.isFinite))) segments.push(commands);
    }
    const strokeClip = getDatasetClipArea(chart, meta) || { left: 0, top: 0, right: width, bottom: height };
    const x = chart.scales.x as PrintScale;
    const y = chart.scales.y as PrintScale;
    const scales = [x, y];
    const xMin = x.getPixelForValue(x.min);
    const xMax = x.getPixelForValue(x.max);
    return {
        width, height, aspectRatio: displayHeight / displayWidth,
        grid: collectGrid(chart, scales),
        labels: collectLabels(chart, scales),
        segments,
        gradient: paint.gradient,
        stroke: { width: borderWidth, dash: [...borderDash], dashOffset: borderDashOffset,
            cap: borderCapStyle, join: borderJoinStyle },
        strokeClip,
        // Chart.js Filler resolves `true` to 'origin', not to the plot bottom.
        // Reuse the actual base on both sides of zero (and for all-negative data).
        fill: fill === true && backgroundColor === paint.fill ? {
            base: y.getBasePixel(),
            opacity: paint.fillOpacity,
            clip: {
                left: Math.max(chartArea.left, strokeClip.left, Math.min(xMin, xMax)),
                right: Math.min(chartArea.right, strokeClip.right, Math.max(xMin, xMax)),
                top: Math.max(chartArea.top, strokeClip.top),
                bottom: Math.min(chartArea.bottom, strokeClip.bottom),
            },
        } : undefined,
    };
}
