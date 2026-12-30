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
type Viewport = { width: number; height: number; rendered: boolean };

/** Attach at construction (the print map doesn't supply an initial style), before its first render. */
export function observePrintMap(map: Map) {
    const container = map.getContainer();
    const viewport: Viewport = { width: 0, height: 0, rendered: false };
    const resize = () => {
        // MapLibre reads the container synchronously in its constructor and
        // before emitting resize. A render alone does not apply new DOM sizes.
        viewport.width = container.clientWidth;
        viewport.height = container.clientHeight;
        viewport.rendered = false;
    };
    const render = () => { viewport.rendered = true; };
    function dispose() {
        viewport.rendered = false;
        map.off("resize", resize);
        map.off("webglcontextrestored", resize);
        map.off("render", render);
        map.off("remove", dispose);
    }

    resize();
    map.on("resize", resize);
    // Context restoration also resizes internally after the public resize event.
    map.on("webglcontextrestored", resize);
    map.on("render", render);
    map.on("remove", dispose);
    return {
        capture: (widthMm: number, ppi: number, routeId?: string) =>
            capturePrintMap(map, viewport, widthMm, ppi, routeId),
        dispose,
    };
}

function waitForFrame(
    map: Map,
    signal: AbortSignal,
    event: "render" | "idle",
    ready: () => boolean,
    read: () => Frame | undefined,
): Promise<Frame | undefined> {
    if (signal.aborted) return Promise.resolve(undefined);

    return new Promise((resolve) => {
        const preview = event === "render";
        let finished = false;
        function onFrame() {
            if (finished || !ready()) return;
            const frame = read();
            if (frame || !preview) finish(frame);
        }

        function finish(frame?: Frame) {
            if (finished) return;
            finished = true;
            clearTimeout(timer);
            map.off(event, onFrame);
            signal.removeEventListener("abort", abort);
            resolve(frame);
        }

        function redrawPreview() {
            try {
                map.redraw();
            } catch {
                // The preview style or context may not be ready yet.
            }
        }

        const abort = () => finish();
        const timer = setTimeout(() => {
            // The worker can finish the route while RAF is throttled.
            if (preview) redrawPreview();
            finish();
        }, preview ? PREVIEW_WAIT_MS : PRINT_WAIT_MS);
        map.on(event, onFrame);
        signal.addEventListener("abort", abort);
        try {
            if (preview) redrawPreview();
            else map.triggerRepaint();
        } catch {
            finish();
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
async function capturePrintMap(map: Map, viewport: Viewport, pdfWidthMm: number, ppi: number, routeId?: string) {
    const canvas = map.getCanvas();
    const gl = canvas.getContext("webgl2");
    if (!gl || gl.isContextLost()) throw new Error("No WebGL context for the print map");

    const container = map.getContainer();
    const { clientWidth: width, clientHeight: height } = container;
    if (!width || !height) throw new Error("The print map has no layout");

    const sameLayout = () => width === container.clientWidth && height === container.clientHeight;
    const layoutApplied = () => viewport.width === width && viewport.height === height && sameLayout();
    const read = () => readFrame(canvas, gl);
    const frameReady = () => viewport.rendered && layoutApplied() && (
        // The requested route may still be loading or just restored after "m".
        !routeId || (!!map.getLayer(routeId) && map.isSourceLoaded(routeId))
    );

    let frame: Frame | undefined;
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
        // A loaded map at the current size can reuse its preview backing store.
        frame = map.loaded() && frameReady() ? read() : undefined;
        if (!frame && !interrupted.signal.aborted && !gl.isContextLost()) {
            if (!layoutApplied()) map.resize();
            frame = await waitForFrame(map, interrupted.signal, "render", frameReady, read);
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
                // Let MapLibre clamp further and keep its current tiles.
                map.setPixelRatio(ratio);
                viewport.rendered = false;
                if (hasDrawingBuffer(canvas, gl)) {
                    // A fresh render followed by idle is required, even if
                    // a high-resolution buffer already has visible pixels.
                    frame = await waitForFrame(map, interrupted.signal, "idle", frameReady, read) ?? frame;
                }
            } catch {
                // Keep any saved preview; no second resize attempt.
            }
        }
    } finally {
        try {
            if (previewCanvasLimit && !removed) {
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
            if (!gl.isContextLost()) throw error;
        } finally {
            map.off("remove", onRemove);
            map.off("webglcontextlost", stopWaiting);
        }
    }

    if (removed) throw new Error("The print map was removed");
    if (!sameLayout()) throw new Error("The print map viewport changed during capture");
    if (!frame) throw new Error("The print map did not render an image");
    return { ...frame, width, height };
}
