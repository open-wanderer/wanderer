import type { Map } from "maplibre-gl";

const MILLIMETERS_PER_INCH = 25.4;
const PREVIEW_WAIT_MS = 900;
const PRINT_WAIT_MS = 3500;
const MAX_RESOLUTION_ATTEMPTS = 5;
const MIN_TARGET_FRACTION = 0.9;

export function printMapPixelWidth(widthMm: number, ppi: number): number {
    return Math.round(widthMm * ppi / MILLIMETERS_PER_INCH);
}

export function printMapEffectivePpi(pixelWidth: number, widthMm: number): number {
    return Math.round(pixelWidth * MILLIMETERS_PER_INCH / widthMm);
}

type FrameReadiness = "missing" | "painted" | "idle";

// A resize (even to the same dimensions) clears the backing store. Require a
// render after the last resize, preferably followed by idle (tiles and fades).
function waitForFrame(map: Map, signal: AbortSignal, timeoutMs: number): Promise<FrameReadiness> {
    if (signal.aborted) return Promise.resolve("missing");

    return new Promise((resolve, reject) => {
        let painted = false;
        const render = () => { painted = true; };
        const resize = () => { painted = false; };
        const idle = () => { if (painted) finish("idle"); };
        const abort = () => finish("missing");
        const timer = setTimeout(() => finish(painted ? "painted" : "missing"), timeoutMs);

        function cleanup() {
            clearTimeout(timer);
            map.off("render", render);
            map.off("resize", resize);
            map.off("idle", idle);
            signal.removeEventListener("abort", abort);
        }

        function finish(ready: FrameReadiness) {
            cleanup();
            resolve(ready);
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

function readFrame(canvas: HTMLCanvasElement, gl: WebGL2RenderingContext) {
    if (!hasDrawingBuffer(canvas, gl)) return;

    try {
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
        if (image.startsWith("data:image/png;base64,") && hasDrawingBuffer(canvas, gl)) {
            return { image, pixelWidth: canvas.width };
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
    let currentRatio = map.getPixelRatio();
    let overridden = false;
    let previewCanvasLimit: Map["_maxCanvasSize"] | undefined;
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
        const width = container.clientWidth;
        const height = container.clientHeight;
        if (!width || !height) throw new Error("The print map has no layout");
        const targetWidth = printMapPixelWidth(pdfWidthMm, ppi);

        // Keep only a fresh preview of this layout as a fallback, in case
        // raising the resolution loses the context or makes encoding fail.
        const previewReadiness = await waitForFrame(map, interrupted.signal, PREVIEW_WAIT_MS);
        const previewFrame = previewReadiness === "missing" ? undefined : readFrame(canvas, gl);
        const preview = previewFrame && { ...previewFrame, settled: previewReadiness === "idle" };
        let best = preview && preview.pixelWidth <= targetWidth ? preview : undefined;
        // Keep an oversized HiDPI preview out of the search bounds so a
        // successful Compact export still uses the requested smaller frame.
        const oversizedPreview = best ? undefined : preview;

        if (!interrupted.signal.aborted && !gl.isContextLost()) {
            const [maxWidth, maxHeight] = gl.getParameter(gl.MAX_VIEWPORT_DIMS) as Int32Array;
            const maxAttachment = Math.min(
                gl.getParameter(gl.MAX_TEXTURE_SIZE),
                gl.getParameter(gl.MAX_RENDERBUFFER_SIZE),
            );
            const targetRatio = Math.min(
                targetWidth / width,
                maxWidth / width, maxHeight / height,
                maxAttachment / width, maxAttachment / height,
            );
            let ratio = targetRatio;
            let lower = best ? best.pixelWidth / width : 0;
            let upper = targetRatio;
            const deadline = performance.now() + PRINT_WAIT_MS;

            for (let attempt = 0; attempt < MAX_RESOLUTION_ATTEMPTS; attempt++) {
                if (interrupted.signal.aborted || gl.isContextLost() || performance.now() >= deadline) break;
                if (best && ratio === currentRatio) break;

                if (!overridden) previewCanvasLimit = map._maxCanvasSize;
                overridden = true;
                currentRatio = ratio;
                // Render again at this pixel ratio, keeping the current tiles
                // and leaving any further tile loading to MapLibre.
                map.setPixelRatio(ratio);
                if (interrupted.signal.aborted || gl.isContextLost()) break;

                let bufferLimit = 0;
                if (hasDrawingBuffer(canvas, gl)) {
                    const readiness = await waitForFrame(map, interrupted.signal, Math.max(0, deadline - performance.now()));
                    if (readiness === "missing") break;
                    const fallback = best ?? oversizedPreview;
                    if (fallback?.settled && readiness !== "idle") break;

                    const frame = readFrame(canvas, gl);
                    if (frame) {
                        const settled = readiness === "idle";
                        if (!best || (settled && !best.settled) || (settled === best.settled && frame.pixelWidth > best.pixelWidth)) {
                            best = { ...frame, settled };
                        }
                        // Accept MapLibre's stable clamp, or the full target.
                        if (attempt === 0 || frame.pixelWidth < Math.round(width * ratio)) break;
                        lower = ratio;
                    } else {
                        // Encoding can fail even below the request if MapLibre
                        // clamped it. Don't retry the same backing-store size.
                        upper = Math.min(ratio, canvas.width / width);
                    }
                } else {
                    upper = ratio;
                    bufferLimit = Math.min(gl.drawingBufferWidth / width, gl.drawingBufferHeight / height);
                }

                // Try the hardware-reported size first, or narrow the range
                // between the largest successful and the last failed request.
                if ((upper - lower) * width <= 1) break;
                ratio = bufferLimit > lower && bufferLimit < upper ? bufferLimit : (lower + upper) / 2;
            }
        }

        if (removed) throw new Error("The print map was removed");
        if (width !== container.clientWidth || height !== container.clientHeight) {
            throw new Error("The print map viewport changed during capture");
        }
        let capture = best ?? oversizedPreview;
        // Honor the target within 10% when frames are equally complete.
        // If retries fall well short, prefer a sharper same-layout preview
        // that's at least as complete. Neither candidate is rescaled.
        if (best && oversizedPreview && oversizedPreview.pixelWidth > best.pixelWidth &&
            (oversizedPreview.settled || !best.settled) &&
            best.pixelWidth < targetWidth * MIN_TARGET_FRACTION) {
            capture = oversizedPreview;
        }
        if (!capture) throw new Error("The print map did not render an image");
        return { image: capture.image, pixelWidth: capture.pixelWidth, width, height };
    } finally {
        map.off("remove", onRemove);
        map.off("webglcontextlost", stopWaiting);
        if (!removed && overridden) {
            // MapLibre's internal resize replaces this cap if allocation
            // falls short. Keep the normal post-layout cap, not the one
            // discovered for the temporary export size/aspect ratio.
            if (previewCanvasLimit && map._maxCanvasSize !== previewCanvasLimit) {
                map._maxCanvasSize = previewCanvasLimit;
            }
            // Restore live DPR tracking, not a permanent override of today's DPR.
            // @ts-expect-error MapLibre documents null to clear the override, but types only number.
            map.setPixelRatio(null);
            if (gl.isContextLost()) {
                // Before MapLibre handles webglcontextlost, resize can still
                // record the lost context's 0×0 buffer as its canvas limit.
                if (previewCanvasLimit && map._maxCanvasSize !== previewCanvasLimit) {
                    map._maxCanvasSize = previewCanvasLimit;
                }
            } else {
                map.triggerRepaint();
            }
        }
    }
}
