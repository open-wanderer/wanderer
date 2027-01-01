import { EventEmitter } from "node:events";
import type { Map as MapLibreMap } from "maplibre-gl";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { observePrintMap, printMapEffectivePpi, printMapPixelWidth } from "./print_map_capture.ts";

const previewPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/Us4AAAAASUVORK5CYII=";
const printPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMw9dwNAAHwAToaD5GwAAAAAElFTkSuQmCC";

function fixture(maxViewportHeight = 4096) {
    const container = { clientWidth: 800, clientHeight: 600 };
    const device = { dpr: 1, maxWidth: Infinity };
    const route = { present: true };
    const events = new EventEmitter();
    let override: number | null = null;
    const toDataURL = vi.fn((): string => override === null ? previewPng : printPng);
    const gl = {
        MAX_VIEWPORT_DIMS: 1, MAX_TEXTURE_SIZE: 2, MAX_RENDERBUFFER_SIZE: 3,
        getParameter: (limit: number) => limit === gl.MAX_VIEWPORT_DIMS ? [4096, maxViewportHeight] : 4096,
        isContextLost: () => false,
        get drawingBufferWidth(): number { return canvas.width; },
        get drawingBufferHeight(): number { return canvas.height; },
    };
    const canvas = {
        width: container.clientWidth,
        height: container.clientHeight,
        getContext: () => gl,
        toDataURL,
        ownerDocument: {
            createElement: () => ({
                getContext: () => ({
                    drawImage() {},
                    // A readable buffer alone doesn't prove the right frame was rendered.
                    getImageData: () => ({ data: [0, 0, 0, 255] }),
                }),
            }),
        },
    };
    const map = {
        _maxCanvasSize: [4096, 4096],
        getCanvas: () => canvas,
        getContainer: () => container,
        getLayer: (id: string) => route.present && id === "route" ? { id } : undefined,
        isSourceLoaded: () => true,
        loaded: () => true,
        on: events.on.bind(events),
        off: events.off.bind(events),
        triggerRepaint() {},
        redraw: vi.fn(() => { events.emit("render"); }),
        setPixelRatio: vi.fn((ratio: number | null) => {
            override = ratio;
            map.resize();
        }),
        resize() {
            const { clientWidth: width, clientHeight: height } = container;
            const [maxWidth, maxHeight] = map._maxCanvasSize;
            const ratio = Math.min(override ?? device.dpr, maxWidth / width, maxHeight / height);
            const allocated = Math.min(ratio, device.maxWidth / width);
            canvas.width = Math.round(width * allocated);
            canvas.height = Math.round(height * allocated);
            if (allocated < ratio) map._maxCanvasSize = [canvas.width, canvas.height];
            events.emit("resize");
        },
    };
    const observed = observePrintMap(map as unknown as MapLibreMap);
    return { map, canvas, toDataURL, device, route, events, capture: (routeId?: string) => observed.capture(281, 300, routeId) };
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("print map capture", () => {
    it("rounds the target bitmap width and reports ppi from the actual width", () => {
        expect(printMapPixelWidth(194, 300)).toBe(2291);
        expect(printMapPixelWidth(281, 300)).toBe(3319);
        expect(printMapEffectivePpi(800, 281)).toBe(72);
    });

    it("captures HD when a route arrives after the preview deadline", async () => {
        const f = fixture();
        const listeners = () => f.events.eventNames().map((event) => [event, f.events.listeners(event)]);
        const observerListeners = listeners();
        f.route.present = false;
        f.events.emit("render"); // The preview has pixels but not the expected route.
        const capture = f.capture("route").catch((error: unknown) => error);
        await vi.advanceTimersByTimeAsync(900);
        expect(f.canvas.width).toBe(3319);

        f.events.emit("render"); // The HD basemap painted, but the route is still absent.
        f.events.emit("idle");
        expect(f.toDataURL).not.toHaveBeenCalled();
        f.route.present = true;
        f.events.emit("render");
        expect(f.toDataURL).not.toHaveBeenCalled();
        f.events.emit("idle");
        expect(await capture).toEqual({ image: printPng, pixelWidth: 3319, width: 800, height: 600 });
        expect(listeners()).toEqual(observerListeners);
        expect(vi.getTimerCount()).toBe(0);
    });

    it("restores live DPR and the previous cap after a clamped HD resize throws", async () => {
        const f = fixture(1200); // The GL viewport height limits the requested ratio to 2.
        const previousCap = f.map._maxCanvasSize;
        let learnedCap: number[] | undefined;
        f.events.emit("render");
        f.device.maxWidth = 1200;
        f.events.once("resize", () => {
            learnedCap = f.map._maxCanvasSize;
            f.device.maxWidth = Infinity;
            f.device.dpr = 1.75;
            throw new Error("export resize failed");
        });

        await expect(f.capture()).resolves.toMatchObject({ image: previewPng, pixelWidth: 800 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[2], [null]]);
        expect(learnedCap).toEqual([1200, 900]);
        expect(f.canvas).toMatchObject({ width: 1400, height: 1050 });
        expect(f.map._maxCanvasSize).toBe(previousCap);
    });

    it("reuses the preview when HD encoding fails", async () => {
        const f = fixture();
        f.events.emit("render");
        const capture = f.capture();
        f.events.emit("idle"); // The preview's render does not count at HD size.
        expect(f.toDataURL).toHaveBeenCalledTimes(1);
        f.toDataURL.mockReturnValueOnce("data:,");
        f.events.emit("render");
        f.events.emit("idle");

        await expect(capture).resolves.toMatchObject({ image: previewPng, pixelWidth: 800 });
        expect(f.toDataURL).toHaveBeenCalledTimes(2);
    });

    it("uses the deadline redraw's preview when HD renders without idle", async () => {
        const f = fixture();
        f.route.present = false;
        const capture = f.capture("route").catch((error: unknown) => error);
        f.route.present = true; // The route finishes while RAF is throttled.
        await vi.advanceTimersByTimeAsync(899);
        expect(f.toDataURL).not.toHaveBeenCalled();
        await vi.advanceTimersByTimeAsync(1);
        expect(f.canvas.width).toBe(3319);

        f.events.emit("render");
        await vi.advanceTimersByTimeAsync(3499);
        expect(f.canvas.width).toBe(3319);
        await vi.advanceTimersByTimeAsync(1);

        expect(await capture).toEqual({ image: previewPng, pixelWidth: 800, width: 800, height: 600 });
        expect(f.toDataURL).toHaveBeenCalledTimes(1);
    });

    it("aborts on removal without restoring the removed map", async () => {
        const f = fixture();
        f.events.emit("render");
        const capture = f.capture();
        f.events.emit("remove");

        await expect(capture).rejects.toThrow("The print map was removed");
        expect(f.map.setPixelRatio.mock.calls).toEqual([[3319 / 800]]);
        expect(f.events.eventNames()).toEqual([]);
        expect(vi.getTimerCount()).toBe(0);
    });
});
