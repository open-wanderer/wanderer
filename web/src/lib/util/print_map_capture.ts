import type { Map } from "maplibre-gl";

const MILLIMETERS_PER_INCH = 25.4;
const PREVIEW_WAIT_MS = 900;
const PRINT_WAIT_MS = 3500;

export function printMapPixelWidth(widthMm: number, ppi: number): number {
    return Math.round(widthMm * ppi / MILLIMETERS_PER_INCH);
}

export function printMapEffectivePpi(pixelWidth: number, widthMm: number): number {
    return Math.round(pixelWidth * MILLIMETERS_PER_INCH / widthMm);
}

type Frame = { image: string; pixelWidth: number };
type ReadyFrame = { frame: Frame; idle: boolean };

// A resize (even to the same dimensions) clears the backing store. Require a
// render after the last resize, preferably followed by idle (tiles and fades).
function waitForFrame(
    map: Map,
    signal: AbortSignal,
    read: () => Frame | undefined,
    timeoutMs: number,
    allowPainted: boolean,
): Promise<ReadyFrame | undefined> {
    if (signal.aborted) return Promise.resolve(undefined);

    return new Promise((resolve, reject) => {
        let painted = false;
        const render = () => { painted = true; };
        const resize = () => { painted = false; };
        const idle = () => { if (painted) finish("idle"); };
        const abort = () => finish();
        const timer = setTimeout(() => finish(allowPainted && painted ? "painted" : undefined), timeoutMs);

        function cleanup() {
            clearTimeout(timer);
            map.off("render", render);
            map.off("resize", resize);
            map.off("idle", idle);
            signal.removeEventListener("abort", abort);
        }

        function finish(ready?: "idle" | "painted") {
            cleanup();
            const frame = ready && !signal.aborted ? read() : undefined;
            resolve(frame && { frame, idle: ready === "idle" });
        }

        map.on("render", render);
        map.on("resize", resize);
        map.on("idle", idle);
        signal.addEventListener("abort", abort);
        try {
            map.triggerRepaint();
        } catch (error) {
            cleanup();
            reject(error);
        }
    });
}

function hasDrawingBuffer(canvas: HTMLCanvasElement, gl: WebGL2RenderingContext): boolean {
    return !gl.isContextLost() && canvas.width > 0 && canvas.height > 0 &&
        canvas.width === gl.drawingBufferWidth && canvas.height === gl.drawingBufferHeight;
}

function readFrame(canvas: HTMLCanvasElement, gl: WebGL2RenderingContext): Frame | undefined {
    try {
        if (!hasDrawingBuffer(canvas, gl)) return;

        // A cleared (transparent) buffer can still encode as a valid PNG.
        // Check for visible pixels without allocating another full-size image.
        const probe = canvas.ownerDocument.createElement("canvas");
        probe.width = probe.height = 128;
        const ctx = probe.getContext("2d");
        if (!ctx) return;
        ctx.drawImage(canvas, 0, 0, probe.width, probe.height);
        const { data } = ctx.getImageData(0, 0, probe.width, probe.height);
        if (!data.some((value, i) => i % 4 === 3 && value > 0)) return;

        const image = canvas.toDataURL("image/png");
        // Browsers can return "data:," instead of throwing on allocation failure.
        if (image.startsWith("data:image/png;base64,iVBORw0KGgo") && hasDrawingBuffer(canvas, gl)) {
            return { image, pixelWidth: gl.drawingBufferWidth };
        }
    } catch {
        // Readback/encoding can fail independently of WebGL's buffer dimensions.
    }
}

/** Capture the live print preview; its map uses the default (device) pixel ratio. */
export async function capturePrintMap(map: Map, pdfWidthMm: number, ppi: number) {
    const canvas = map.getCanvas();
    const gl = canvas.getContext("webgl2");
    if (!gl || gl.isContextLost()) throw new Error("No WebGL context for the print map");

    const container = map.getContainer();
    let width: number;
    let height: number;
    const sameLayout = () => width === container.clientWidth && height === container.clientHeight;
    const read = () => sameLayout() ? readFrame(canvas, gl) : undefined;
    let preview: ReadyFrame | undefined;
    let exported: ReadyFrame | undefined;
    let exportError: unknown;
    let restoreError: unknown;
    let overridden = false;
    let previewCanvasLimit = map._maxCanvasSize;
    let removed = false;
    const interrupted = new AbortController();
    const stopWaiting = () => interrupted.abort();
    const onRemove = () => {
        removed = true;
        stopWaiting();
    };
    map.on("remove", onRemove);
    map.on("webglcontextlost", stopWaiting);

    try {
        // The caller has flushed Svelte. Don't rely on ResizeObserver having
        // applied the new paper dimensions, and don't refit the camera here.
        map.resize();
        width = container.clientWidth;
        height = container.clientHeight;
        if (!width || !height) throw new Error("The print map has no layout");

        if (!gl.isContextLost()) {
            previewCanvasLimit = map._maxCanvasSize;
            preview = await waitForFrame(map, interrupted.signal, read, PREVIEW_WAIT_MS, true);
        }

        if (!interrupted.signal.aborted && !gl.isContextLost() && sameLayout()) {
            try {
                const [maxWidth, maxHeight] = gl.getParameter(gl.MAX_VIEWPORT_DIMS) as Int32Array;
                const maxAttachment = Math.min(
                    gl.getParameter(gl.MAX_TEXTURE_SIZE),
                    gl.getParameter(gl.MAX_RENDERBUFFER_SIZE),
                );
                const ratio = Math.min(
                    printMapPixelWidth(pdfWidthMm, ppi) / width,
                    Math.min(maxWidth, maxAttachment) / width,
                    Math.min(maxHeight, maxAttachment) / height,
                );
                previewCanvasLimit = map._maxCanvasSize;
                overridden = true;
                // Let MapLibre clamp further and keep its current tiles.
                map.setPixelRatio(ratio);
                if (hasDrawingBuffer(canvas, gl)) {
                    // Prefer an idle preview to a painted-only export at the deadline.
                    exported = await waitForFrame(map, interrupted.signal, read, PRINT_WAIT_MS, !preview?.idle);
                }
            } catch (error) {
                exportError = error;
            }
        }
    } finally {
        try {
            if (overridden && !removed) {
                // Discard any cap learned at the temporary export size, but
                // leave any real limit discovered while resizing the preview.
                map._maxCanvasSize = previewCanvasLimit;
                // @ts-expect-error MapLibre documents null to resume live DPR, but types only number.
                map.setPixelRatio(null);
                if (!removed && !gl.isContextLost()) map.triggerRepaint();
            }
        } catch (error) {
            // MapLibre sets the override before resizing; on loss its own
            // restoration handler will resize again with the live ratio.
            if (!gl.isContextLost()) restoreError = error;
        } finally {
            // Before MapLibre handles webglcontextlost, a resize can record
            // the lost context's 0×0 buffer as its canvas limit.
            if (!removed && gl.isContextLost() && map._maxCanvasSize.includes(0)) {
                map._maxCanvasSize = previewCanvasLimit;
            }
            map.off("remove", onRemove);
            map.off("webglcontextlost", stopWaiting);
        }
    }

    if (removed) throw new Error("The print map was removed");
    if (!sameLayout()) throw new Error("The print map viewport changed during capture");
    const capture = exported ?? preview;
    if (!capture) throw exportError ?? new Error("The print map did not render an image");
    if (restoreError !== undefined) throw restoreError;
    return { ...capture.frame, width, height };
}
