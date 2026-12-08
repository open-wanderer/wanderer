import type { Map as MapLibreMap } from "maplibre-gl";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { observePrintMap, printMapEffectivePpi, printMapPixelWidth } from "./print_map_capture.ts";

const previewPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/Us4AAAAASUVORK5CYII=";
const printPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMw9dwNAAHwAToaD5GwAAAAAElFTkSuQmCC";
const targetRatio = 3319 / 800;

function fixture(dpr = 1) {
    const container = { clientWidth: 800, clientHeight: 600 };
    const device = { dpr, maxWidth: Infinity };
    const limits = { viewport: [4096, 4096], texture: 4096, renderbuffer: 4096 };
    const route = { present: true };
    let override: number | null = null;
    let opaque = false;
    let lost = false;
    const listeners = new Map<string, Set<() => void>>();
    const fire = (event: string) => [...(listeners.get(event) ?? [])].forEach(fn => fn());
    const listenerCount = () => [...listeners.values()].reduce((sum, group) => sum + group.size, 0);
    const gl = {
        MAX_VIEWPORT_DIMS: "viewport", MAX_TEXTURE_SIZE: "texture", MAX_RENDERBUFFER_SIZE: "renderbuffer",
        getParameter: (param: keyof typeof limits) => limits[param],
        isContextLost: () => lost,
        drawingBufferWidth: 0, drawingBufferHeight: 0,
    };
    const canvas = {
        width: 0, height: 0,
        getContext: () => gl,
        toDataURL: vi.fn((): string => override === null ? previewPng : printPng),
        ownerDocument: {
            createElement: () => ({
                getContext: () => ({
                    drawImage() {},
                    getImageData: () => ({ data: [0, 0, 0, opaque ? 255 : 0] }),
                }),
            }),
        },
    };
    const map = {
        _maxCanvasSize: [4096, 4096],
        getCanvas: () => canvas,
        getContainer: () => container,
        getLayer: (id: string) => route.present && id === "route" ? { id } : undefined,
        isSourceLoaded: vi.fn(() => true),
        loaded: vi.fn(() => true),
        on(event: string, fn: () => void) {
            if (!listeners.has(event)) listeners.set(event, new Set());
            listeners.get(event)!.add(fn);
        },
        off: (event: string, fn: () => void) => listeners.get(event)?.delete(fn),
        triggerRepaint() {},
        redraw: vi.fn<() => void>(),
        setPixelRatio: vi.fn((ratio: number | null) => {
            override = ratio;
            map.resize();
        }),
        resize() {
            if (lost) return;
            const { clientWidth: width, clientHeight: height } = container;
            const ratio = Math.min(override ?? device.dpr, map._maxCanvasSize[0] / width, map._maxCanvasSize[1] / height);
            const allocated = Math.min(ratio, device.maxWidth / width);
            gl.drawingBufferWidth = canvas.width = Math.round(width * allocated);
            gl.drawingBufferHeight = canvas.height = Math.round(height * allocated);
            if (allocated < ratio) map._maxCanvasSize = [canvas.width, canvas.height];
            opaque = false; // Resize clears WebGL's buffer, even at the same size.
            fire("resize");
        },
    };
    map.resize();
    const observed = observePrintMap(map as unknown as MapLibreMap);
    const layoutListeners = listenerCount();
    return {
        map, canvas, container, limits, device, route, fire,
        paint({ idle = true, visible = true } = {}) {
            opaque = visible;
            fire("render");
            if (idle) fire("idle");
        },
        loseContext() {
            lost = true;
            gl.drawingBufferWidth = gl.drawingBufferHeight = 0;
            fire("webglcontextlost");
        },
        restoreContext() {
            lost = false;
            map.resize();
            fire("webglcontextrestored");
        },
        capture: (routeId?: string) => observed.capture(281, 300, routeId),
        expectCleanup(removed = false) {
            expect(listenerCount()).toBe(removed ? 0 : layoutListeners);
            expect(vi.getTimerCount()).toBe(0);
        },
    };
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("print map capture", () => {
    it("rounds the target bitmap width and reports ppi from the delivered width", () => {
        expect(printMapPixelWidth(194, 300)).toBe(2291);
        expect(printMapPixelWidth(281, 300)).toBe(3319);
        expect(printMapPixelWidth(199.9, 150)).toBe(1181);
        expect(printMapEffectivePpi(3319, 281)).toBe(300);
        expect(printMapEffectivePpi(800, 281)).toBe(72);
    });

    it("requires a fresh render followed by idle after the export resize", async () => {
        const f = fixture();
        f.paint();
        const capture = f.capture();
        f.fire("idle"); // Before the first export render.
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        f.paint({ idle: false });
        f.map.resize();
        f.fire("idle"); // A resize invalidated that paint, even at the same size.
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio]]);

        f.paint();
        await expect(capture).resolves.toEqual({ image: printPng, pixelWidth: 3319, width: 800, height: 600 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(2);
        f.expectCleanup();
    });

    it("uses a valid preview at the deadline even if high resolution painted without idle", async () => {
        const f = fixture();
        // A slow base tile prevents idle, but the preview already has usable pixels.
        f.map.loaded.mockReturnValue(false);
        f.map.redraw.mockImplementationOnce(() => f.paint({ idle: false }));
        const capture = f.capture();
        await vi.advanceTimersByTimeAsync(0);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.canvas.width).toBe(3319);
        f.paint({ idle: false });
        await vi.advanceTimersByTimeAsync(3499);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio]]);
        await vi.advanceTimersByTimeAsync(1);

        await expect(capture).resolves.toEqual({ image: previewPng, pixelWidth: 800, width: 800, height: 600 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio], [null]]);
        f.expectCleanup();
    });

    it("does not use a prior layout as preview, even when its bitmap dimensions still match", async () => {
        const f = fixture(0.125);
        f.paint();
        f.container.clientWidth = 801;
        f.paint(); // The DOM changed, but MapLibre has not applied the resize.
        const capture = f.capture();
        expect(f.canvas.width).toBe(100); // Both CSS widths round to 100 device px.
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        expect(f.map.setPixelRatio).not.toHaveBeenCalled();

        f.paint();
        await vi.advanceTimersByTimeAsync(0);
        await vi.advanceTimersByTimeAsync(3500);
        await expect(capture).resolves.toEqual({ image: previewPng, pixelWidth: 100, width: 801, height: 600 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        f.expectCleanup();
    });

    it("rejects a preview that no longer fits after a DOM resize during export", async () => {
        const f = fixture();
        f.paint();
        const capture = f.capture();
        const result = expect(capture).rejects.toThrow("The print map viewport changed during capture");
        f.container.clientHeight++;
        f.paint(); // There was no MapLibre resize event yet.

        await vi.advanceTimersByTimeAsync(3500);
        await result;
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio], [null]]);
        f.expectCleanup();
    });

    it("backs up the restored route only after it renders, not just when its source loads", async () => {
        const f = fixture();
        f.map.loaded.mockReturnValue(false);
        f.map.isSourceLoaded.mockReturnValue(false);
        f.map.redraw.mockImplementationOnce(() => f.paint({ idle: false }));
        const capture = f.capture("route");
        f.map.isSourceLoaded.mockReturnValue(true);
        f.fire("idle");
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        expect(f.map.setPixelRatio).not.toHaveBeenCalled();

        // RAF may still be throttled when the worker finishes.
        f.map.redraw.mockImplementationOnce(() => f.paint({ idle: false }));
        await vi.advanceTimersByTimeAsync(900);
        await vi.advanceTimersByTimeAsync(3500);
        await expect(capture).resolves.toMatchObject({ image: previewPng, pixelWidth: 800 });
        f.expectCleanup();
    });

    it.each(["late route", "absent route", "no idle"] as const)(
        "tries high resolution after the preview deadline (%s)", async (state) => {
            const f = fixture();
            f.route.present = false;
            f.paint(); // Usable layout and basemap, but no trail yet.
            const capture = f.capture("route");
            const result = state === "late route"
                ? expect(capture).resolves.toEqual({ image: printPng, pixelWidth: 3319, width: 800, height: 600 })
                : expect(capture).rejects.toThrow("The print map did not render an image");

            await Promise.all([result, (async () => {
                await vi.advanceTimersByTimeAsync(900);
                expect(f.canvas.toDataURL).not.toHaveBeenCalled();
                expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio]]);
                f.route.present = state !== "absent route";
                f.paint({ idle: state !== "no idle" });
                await vi.advanceTimersByTimeAsync(3500);
            })()]);

            expect(f.canvas.toDataURL).toHaveBeenCalledTimes(state === "late route" ? 1 : 0);
            expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio], [null]]);
            f.expectCleanup();
        },
    );

    it.each(["viewport", "texture", "renderbuffer"] as const)("respects the GL %s limit", async (limit) => {
        const f = fixture();
        if (limit === "viewport") f.limits.viewport = [4096, 1200]; // Height bounds both axes.
        else f.limits[limit] = 1600;
        f.paint();
        const capture = f.capture();
        f.paint();
        await expect(capture).resolves.toMatchObject({ image: printPng, pixelWidth: 1600 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[2], [null]]);
        f.expectCleanup();
    });

    it.each(["encode", "blank", "context loss", "resize throws"] as const)("falls back to the preview on %s", async (failure) => {
        const f = fixture();
        const cap = f.map._maxCanvasSize;
        if (failure === "resize throws") {
            const resize = f.map.setPixelRatio.getMockImplementation()!;
            f.map.setPixelRatio.mockImplementationOnce((ratio) => {
                f.device.maxWidth = 600;
                resize(ratio);
                f.device.maxWidth = Infinity;
                throw new Error("export resize failed");
            });
        }
        f.paint();
        const capture = f.capture();
        if (failure === "context loss") {
            f.loseContext();
        } else if (failure !== "resize throws") {
            if (failure === "encode") f.canvas.toDataURL.mockReturnValueOnce("data:,");
            f.paint({ visible: failure !== "blank" });
        }

        await expect(capture).resolves.toMatchObject({ image: previewPng, pixelWidth: 800 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio], [null]]);
        expect(f.map._maxCanvasSize).toBe(cap);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(failure === "encode" ? 2 : 1);
        f.expectCleanup();
        if (failure === "context loss") {
            f.device.dpr = 2;
            f.restoreContext();
        }
        expect(f.canvas.width).toBe(failure === "context loss" ? 1600 : 800);
    });

    it("uses MapLibre's clamped width but restores the live DPR and the previous cap", async () => {
        const f = fixture(1.25);
        const cap = f.map._maxCanvasSize;
        f.device.maxWidth = 1200;
        f.paint();
        const capture = f.capture();
        expect(f.map._maxCanvasSize).toEqual([1200, 900]);
        f.device.maxWidth = Infinity;
        f.device.dpr = 2;
        f.paint();

        await expect(capture).resolves.toMatchObject({ image: printPng, pixelWidth: 1200 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio], [null]]);
        expect(f.map._maxCanvasSize).toBe(cap);
        expect(f.canvas.width).toBe(1600);
        f.expectCleanup();
    });

    it("stops without touching a removed map even with a usable preview", async () => {
        const f = fixture();
        f.paint();
        const capture = f.capture();
        f.fire("remove");
        await expect(capture).rejects.toThrow("The print map was removed");
        expect(f.map.setPixelRatio.mock.calls).toEqual([[targetRatio]]);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        f.expectCleanup(true);
    });
});
