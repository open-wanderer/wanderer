import type { jsPDF } from "jspdf";

type Stop = { offset: number; color: string };
type AxialGradient = {
    left: number;
    right: number;
    stops: readonly Stop[];
    clipLeft: number;
    clipRight: number;
};
type PathCommand = { op: "m" | "l" | "c"; c: readonly number[] };

const shadingName = "ElevationShading";
const strokeName = "ElevationStroke";
const opaqueKey = "ElevationOpaque";

// PDF reals don't allow exponent notation. In particular, don't round very
// close stop offsets to the same PDF number (stitching bounds must increase).
function real(value: number) {
    const [mantissa, exponent] = String(value).split("e");
    if (!exponent) return mantissa;
    const sign = mantissa.startsWith("-") ? "-" : "";
    const [integer, fraction = ""] = mantissa.slice(sign.length).split(".");
    const digits = integer + fraction;
    const point = integer.length + Number(exponent);
    if (point <= 0) return `${sign}0.${"0".repeat(-point)}${digits}`;
    if (point >= digits.length) return sign + digits + "0".repeat(point - digits.length);
    return `${sign}${digits.slice(0, point)}.${digits.slice(point)}`;
}

const array = (items: readonly number[]) => `[${items.map(real).join(" ")}]`;
const hexRGB = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255);

// Only the profile path uses this precision: at most 0.000005 mm per
// coordinate. Number-to-string conversion drops trailing zeros and minus zero.
const pathCoordinate = (value: number) => Math.round(value * 100_000) / 100_000;

function axialDefinition({ left, right, stops, clipLeft, clipRight }: AxialGradient) {
    const groups: { offset: number; before: string; after: string }[] = [];
    for (const { offset, color } of stops) {
        const previous = groups.at(-1);
        // At an equal offset, interpolate TO the first stop and FROM the last,
        // a jump rather than a zero-length (invalid) PDF function interval.
        if (previous?.offset === offset) previous.after = color;
        else groups.push({ offset, before: color, after: color });
    }
    const first = groups[0];
    const last = groups.at(-1)!;
    let start = left;
    let end = right;
    if (first.offset > 0) {
        groups.unshift({ ...first, offset: 0, after: first.before });
    } else if (first.before !== first.after && clipLeft < left) {
        // /Extend pads with the function's endpoints. If an endpoint itself
        // jumps and the clip can see past it, make the outer color explicit.
        start = clipLeft;
        groups.unshift({ ...first, offset: (start - left) / (right - left), after: first.before });
    }
    if (last.offset < 1) {
        groups.push({ ...last, offset: 1, before: last.after });
    } else if (last.before !== last.after && clipRight > right) {
        end = clipRight;
        groups.push({ ...last, offset: 1 + (end - right) / (right - left), before: last.after });
    }
    const functions = groups.slice(1).map(({ before }, i) =>
        `<< /FunctionType 2 /Domain [0 1] /C0 ${array(hexRGB(groups[i].after))} /C1 ${array(hexRGB(before))} /N 1 >>`);
    const domain = array([groups[0].offset, groups.at(-1)!.offset]);
    return [
        `<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords ${array([start, 0, end, 0])}`,
        `/Extend [true true] /Domain ${domain} /Function << /FunctionType 3 /Domain ${domain}`,
        `/Functions [${functions.join("\n")}]`,
        `/Bounds ${array(groups.slice(1, -1).map(s => s.offset))}`,
        `/Encode ${array(functions.flatMap(() => [0, 1]))} >> >>`,
    ].join("\n");
}

/**
 * Install one print profile's paint resources into this jsPDF document, in
 * advanced mode. jsPDF 4.2's public API samples shading to 21 colors and has
 * no shading stroke. Keep the small resource extension here; jsPDF still
 * writes pages, path painting, text, images, stream filters and xref entries.
 */
export function addAxialPaint(doc: jsPDF, gradient?: AxialGradient) {
    const { events, newObject, write, scaleFactor: k, pageSize } = doc.internal as jsPDF["internal"] & {
        newObject(): number;
        write(value: string): void;
    };
    const { __private__: version } = doc as jsPDF & {
        __private__: { getPdfVersion(): string; setPdfVersion(version: string): void };
    };
    if (Number(version.getPdfVersion()) < 1.4) version.setPdfVersion("1.4"); // ExtGState alpha.

    // A real jsPDF pattern/state activates the respective resource hooks in 4.2.
    // The sampled placeholder is never referenced by page content.
    const definition = gradient && axialDefinition(gradient);
    if (definition) {
        const black = [0, 0, 0];
        doc.addShadingPattern("ElevationResourceHook", doc.ShadingPattern("axial", [0, 0, 1, 0],
            [{ offset: 0, color: black }, { offset: 1, color: black }]));
    }
    doc.addGState(opaqueKey, doc.GState({ opacity: 1, "stroke-opacity": 1 }));

    const alphas = new Map<number, { name: string; objectId?: number }>();
    // Pattern matrices are in default PDF user space, not the advanced-mode CTM.
    const matrix = doc.Matrix(k, 0, 0, -k, 0, pageSize.getHeight() * k).toString();
    let shadingId: number;
    let strokeId: number;
    events.subscribe("putResources", () => {
        if (definition) {
            shadingId = newObject();
            write(definition);
            write("endobj");
            strokeId = newObject();
            write(`<< /Type /Pattern /PatternType 2 /Shading ${shadingId} 0 R /Matrix [${matrix}] >>`);
            write("endobj");
        }
        for (const [opacity, entry] of alphas) {
            entry.objectId = newObject();
            // Stock GState alpha is serialized with f2(). Write only these
            // resources ourselves to preserve precision elsewhere in the PDF.
            write(`<< /Type /ExtGState /ca ${real(opacity)} /CA ${real(opacity)} >>`);
            write("endobj");
        }
    });
    if (definition) {
        events.subscribe("putShadingPatternDict", () => write(`/${shadingName} ${shadingId} 0 R`));
        events.subscribe("putTilingPatternDict", () => write(`/${strokeName} ${strokeId} 0 R`));
    }
    events.subscribe("putGStateDict", () => {
        for (const { name, objectId } of alphas.values()) write(`/${name} ${objectId} 0 R`);
    });

    const caps = { butt: 0, round: 1, square: 2 };
    const joins = { miter: 0, round: 1, bevel: 2 };
    return {
        withOpacity(opacity: number, draw: () => void) {
            doc.saveGraphicsState();
            try {
                if (opacity === 1) {
                    doc.setGState(opaqueKey);
                } else {
                    let alpha = alphas.get(opacity);
                    if (!alpha) {
                        alpha = { name: `ElevationInk${alphas.size}` };
                        alphas.set(opacity, alpha);
                    }
                    write(`/${alpha.name} gs`);
                }
                draw();
            } finally {
                doc.restoreGraphicsState();
            }
        },
        setStroke(width: number, dash: readonly number[], dashOffset: number, cap: CanvasLineCap = "butt",
            join: CanvasLineJoin = "miter", rgb?: readonly number[]) {
            // Scope these operators to q/Q rather than changing jsPDF's cached
            // line styles/colors on the surrounding print document.
            write(`${real(width)} w\n${caps[cap]} J\n${joins[join]} j\n10 M\n${array(dash)} ${real(dashOffset)} d`);
            write(rgb ? `${rgb.map(channel => real(channel / 255)).join(" ")} RG` : `/Pattern CS\n/${strokeName} SCN`);
        },
        preparePath(commands: readonly PathCommand[], x: (pixel: number) => number, y: (pixel: number) => number) {
            // Advanced mode already maps top-left mm to PDF space. Format once
            // so that the area clip and stroke can replay the same operators.
            const operators = commands.map(({ op, c }) =>
                `${c.map((n, i) => pathCoordinate(i % 2 ? y(n) : x(n))).join(" ")} ${op}`
            ).join("\n");
            return (base?: { startX: number; endX: number; y: number }) => {
                write(operators);
                if (base) {
                    const y = pathCoordinate(base.y);
                    write(`${pathCoordinate(base.endX)} ${y} l\n${pathCoordinate(base.startX)} ${y} l\nh`);
                }
            };
        },
        shade() {
            write(`/${shadingName} sh`);
        },
    };
}
