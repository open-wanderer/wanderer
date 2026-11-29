import type { Map, MapSourceDataEvent } from "maplibre-gl";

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
type Scene = {
    camera: string;
    layers: string;
    revision: number;
    route: ReturnType<Map["getSource"]>;
};
type SceneFrame = Frame & { scene: Scene };
type ReadyFrame = { frame: SceneFrame; settled: boolean };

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

// Wait for the current scene to be painted, preferably followed by idle
// (tiles and fades). A route source can finish loading without painting.
function waitForFrame(
    map: Map,
    signal: AbortSignal,
    ready: () => boolean,
    read: () => SceneFrame | undefined,
    timeoutMs: number,
    allowPainted: () => boolean,
    retryRedraw?: () => void,
): Promise<ReadyFrame | undefined> {
    if (signal.aborted) return Promise.resolve(undefined);

    return new Promise((resolve, reject) => {
        let finished = false;
        const idle = () => { if (ready()) finish("idle"); };
        const abort = () => finish();
        const timer = setTimeout(() => {
            if (!ready()) retryRedraw?.();
            finish(allowPainted() && ready() ? "painted" : undefined);
        }, timeoutMs);

        function cleanup() {
            clearTimeout(timer);
            map.off("idle", idle);
            signal.removeEventListener("abort", abort);
        }

        function finish(ready?: "idle" | "painted") {
            if (finished) return; // A synchronous redraw may already have fired idle.
            finished = true;
            cleanup();
            const frame = ready && !signal.aborted ? read() : undefined;
            resolve(frame && { frame, settled: ready === "idle" });
        }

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

function cameraKey(map: Map): string {
    const { lng, lat } = map.getCenter();
    const { top, right, bottom, left } = map.getPadding();
    return [lng, lat, map.getZoom(), map.getBearing(), map.getPitch(), map.getRoll(),
        map.getCenterElevation(), top, right, bottom, left].join(",");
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
    const renderedLayout = () => viewport.rendered && viewport.width === width && viewport.height === height && sameLayout();
    let revision = 0;
    const styleChanged = () => { revision++; };
    const routeChanged = (event: MapSourceDataEvent) => {
        // Ignore individual tiles: a new tile for the same route doesn't
        // make an already rendered preview stale.
        if (routeId && event.sourceId === routeId && !event.tile) revision++;
    };
    const visibleRoute = () => routeId && map.getLayer(routeId) && map.getLayoutProperty(routeId, "visibility") !== "none"
        ? map.getSource(routeId) : undefined;
    const routeReady = () => !routeId || (!!visibleRoute() && map.isSourceLoaded(routeId));
    const scene = (): Scene => ({
        camera: cameraKey(map), layers: map.getLayersOrder().join("\0"),
        revision, route: visibleRoute(),
    });
    const sameScene = (old: Scene) => old.revision === revision && old.camera === cameraKey(map) &&
        // MapLibre discards its style on context loss, not its last good image.
        (gl.isContextLost() || (old.route === visibleRoute() && old.layers === map.getLayersOrder().join("\0")));
    const read = (state: Scene): SceneFrame | undefined => {
        const frame = readFrame(canvas, gl);
        return frame && { ...frame, scene: state };
    };

    let painted: Scene | undefined;
    const onRender = () => { painted = renderedLayout() && routeReady() ? scene() : undefined; };
    const ready = () => !!painted && renderedLayout() && !!routeReady() && sameScene(painted);
    const readFresh = () => painted && ready() ? read(painted) : undefined;
    const readyOrResized = () => !sameLayout() || ready();
    const redraw = () => {
        try {
            if (!interrupted.signal.aborted && !gl.isContextLost()) map.redraw();
        } catch {
            // A style or context may not be ready yet; keep the bounded wait.
        }
    };

    let preview: ReadyFrame | undefined;
    let exported: ReadyFrame | undefined;
    let capture: ReadyFrame | undefined;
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
    map.on("render", onRender);
    map.on("styledata", styleChanged);
    map.on("styledataloading", styleChanged);
    map.on("sourcedataloading", routeChanged);

    try {
        const clean = map.loaded() && !map.isMoving() && routeReady();
        // Never read a previously painted buffer when style, sources or
        // camera changes may still be waiting for their first render.
        let frame = clean && renderedLayout() ? read(scene()) : undefined;
        if (!frame && !interrupted.signal.aborted && !gl.isContextLost()) {
            if (clean || !renderedLayout()) map.resize();
            if (!interrupted.signal.aborted && !gl.isContextLost()) {
                previewCanvasLimit = map._maxCanvasSize;
                if (!clean) {
                    redraw();
                    frame = readFresh();
                }
                // The worker may make the route ready while RAF is throttled.
                if (!frame) {
                    preview = await waitForFrame(map, interrupted.signal, readyOrResized, readFresh,
                        PREVIEW_WAIT_MS, () => true, clean ? undefined : redraw);
                }
            }
        }
        if (frame) preview = { frame, settled: map.loaded() && !map.isMoving() };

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
                painted = undefined;
                map.setPixelRatio(ratio);
                if (hasDrawingBuffer(canvas, gl)) {
                    // Prefer a settled preview to a painted-only export at the deadline.
                    exported = await waitForFrame(map, interrupted.signal, readyOrResized, readFresh, PRINT_WAIT_MS,
                        () => !preview?.settled || !sameScene(preview.frame.scene));
                }
            } catch (error) {
                exportError = error;
            }
        }
        if (!removed) {
            capture = [exported, preview].find(candidate => candidate && sameScene(candidate.frame.scene));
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
            map.off("render", onRender);
            map.off("styledata", styleChanged);
            map.off("styledataloading", styleChanged);
            map.off("sourcedataloading", routeChanged);
        }
    }

    if (removed) throw new Error("The print map was removed");
    if (!sameLayout()) throw new Error("The print map viewport changed during capture");
    if (!capture || capture.frame.scene.camera !== cameraKey(map)) {
        throw exportError ?? new Error("The print map did not render an image");
    }
    if (restoreError !== undefined) throw restoreError;
    return { image: capture.frame.image, pixelWidth: capture.frame.pixelWidth, width, height };
}
