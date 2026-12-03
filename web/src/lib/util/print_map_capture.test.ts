import type { Map as MapLibreMap } from "maplibre-gl";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { observePrintMap, printMapEffectivePpi, printMapPixelWidth } from "./print_map_capture.ts";

const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/Us4AAAAASUVORK5CYII=";
const restoredPng = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMw9dwNAAHwAToaD5GwAAAAAElFTkSuQmCC";
const target = 3319 / 800;

function fixture() {
    const viewport = { clientWidth: 800, clientHeight: 600 };
    const device = { dpr: 1, bufferWidth: Infinity, clamp: true };
    const route = { required: false, source: {} as object | undefined, ready: true, visible: true };
    const center = { lng: 0, lat: 0 };
    const limits = { viewport: [4096, 4096], texture: 4096, renderbuffer: 4096 };
    let override: number | null = null;
    let visible = false;
    let lost = false;
    let lossHandled = false;
    type Listener = (event?: { sourceId: string; tile?: object }) => void;
    const handlers = new Map<string, Set<Listener>>();
    const fire = (name: string, event?: Parameters<Listener>[0]) =>
        [...(handlers.get(name) ?? [])].forEach((listener) => listener(event));
    const on = (name: string, listener: Listener) => {
        if (!handlers.has(name)) handlers.set(name, new Set());
        handlers.get(name)!.add(listener);
    };
    const off = (name: string, listener: Listener) => handlers.get(name)?.delete(listener);
    const gl = {
        MAX_VIEWPORT_DIMS: "viewport", MAX_TEXTURE_SIZE: "texture", MAX_RENDERBUFFER_SIZE: "renderbuffer",
        getParameter: (param: keyof typeof limits) => limits[param],
        isContextLost: () => lost,
        drawingBufferWidth: 800, drawingBufferHeight: 600,
    };
    const canvas = {
        width: 800, height: 600,
        style: { width: "800px", height: "600px" },
        getContext: () => gl,
        toDataURL: vi.fn(() => png),
        ownerDocument: {
            hidden: false,
            addEventListener: on,
            removeEventListener: off,
            createElement: () => ({
                getContext: () => ({
                    drawImage() {},
                    getImageData: () => ({ data: [0, 0, 0, visible ? 255 : 0] }),
                }),
            }),
        },
    };
    const map = {
        _maxCanvasSize: [4096, 4096],
        getCanvas: () => canvas,
        getContainer: () => viewport,
        getCenter: () => center,
        getPadding: () => ({}),
        getZoom: () => 12,
        getBearing: () => 0,
        getPitch: () => 0,
        getRoll: () => 0,
        getCenterElevation: () => 0,
        getSource: (id: string) => id === "route" ? route.source : undefined,
        getLayer: (id: string) => id === "route" ? route.source : undefined,
        getLayersOrder: () => route.required && route.source ? ["base", "route"] : ["base"],
        getLayoutProperty: () => route.visible ? "visible" : "none",
        isSourceLoaded: () => route.ready,
        getPixelRatio: () => override ?? device.dpr,
        loaded: vi.fn(() => true),
        isMoving: vi.fn(() => false),
        setPixelRatio: vi.fn((ratio: number | null) => {
            override = ratio;
            map.resize();
        }),
        resize: vi.fn(() => {
            if (lossHandled) return;
            const allocate = () => {
                const ratio = Math.min(map.getPixelRatio(),
                    map._maxCanvasSize[0] / viewport.clientWidth, map._maxCanvasSize[1] / viewport.clientHeight);
                canvas.width = Math.round(viewport.clientWidth * ratio);
                canvas.height = Math.round(viewport.clientHeight * ratio);
                canvas.style.width = `${canvas.width / ratio}px`;
                canvas.style.height = `${canvas.height / ratio}px`;
                const bufferRatio = lost ? 0 : Math.min(ratio, device.bufferWidth / viewport.clientWidth);
                gl.drawingBufferWidth = Math.round(viewport.clientWidth * bufferRatio);
                gl.drawingBufferHeight = Math.round(viewport.clientHeight * bufferRatio);
            };
            allocate();
            if (device.clamp && canvas.width !== gl.drawingBufferWidth) {
                map._maxCanvasSize = [gl.drawingBufferWidth, gl.drawingBufferHeight];
                allocate();
            }
            visible = false;
            fire("resize");
        }),
        on,
        off,
        redraw: vi.fn(),
        triggerRepaint: vi.fn(),
    };
    const captureMap = observePrintMap(map as unknown as MapLibreMap);

    function paint(idle = true, opaque = true) {
        visible = opaque;
        fire("render");
        if (idle) fire("idle");
    }

    return {
        canvas, map, viewport, limits, device, gl, route, center, paint, fire,
        get painted() { return visible; },
        setHidden(hidden: boolean) {
            canvas.ownerDocument.hidden = hidden;
            fire("visibilitychange");
        },
        async startExport() { paint(); },
        loseContext(handled: boolean) {
            lost = true;
            gl.drawingBufferWidth = gl.drawingBufferHeight = 0;
            if (handled) {
                lossHandled = true;
                fire("webglcontextlost");
            }
        },
        restoreContext() {
            lost = lossHandled = false;
            map.resize();
            fire("webglcontextrestored");
        },
        capture: (mm = 281, ppi = 300) => captureMap.capture(mm, ppi, route.required ? "route" : undefined),
        expectCleanup() {
            const active = [...handlers.entries()].filter(([, listeners]) => listeners.size > 0)
                .map(([event, listeners]) => [event, listeners.size]);
            expect(active).toEqual(active.length ? [
                ["resize", 1], ["webglcontextrestored", 1], ["render", 1], ["remove", 1],
            ] : []);
            expect(vi.getTimerCount()).toBe(0);
        },
    };
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("print map capture", () => {
    it.each([
        [194, 300, 2291], [281, 300, 3319], [199.9, 300, 2361], [263.4, 300, 3111],
        [194, 150, 1146], [281, 150, 1659], [199.9, 150, 1181], [263.4, 150, 1556],
    ])("prints a %s mm map at %s ppi using %s pixels", (mm, ppi, pixels) => {
        expect(printMapPixelWidth(mm, ppi)).toBe(pixels);
        expect(printMapEffectivePpi(pixels, mm)).toBe(ppi);
    });

    it.each([false, true])("uses the retained preview at the deadline if nothing repaints (tab hidden: %s)", async (hidden) => {
        const f = fixture();
        f.device.dpr = 1.25;
        f.viewport.clientWidth = 801;
        f.map.resize();
        f.map.resize.mockClear();
        f.paint();
        const capture = f.capture();

        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.canvas.width).toBe(3319);
        expect(f.painted).toBe(false);
        expect(f.map.resize).toHaveBeenCalledTimes(1); // only the export resize so far
        if (hidden) f.setHidden(true);
        await vi.advanceTimersByTimeAsync(3499);
        expect(f.map.setPixelRatio).toHaveBeenCalledTimes(1); // still waiting for HD
        await vi.advanceTimersByTimeAsync(1);

        await expect(capture).resolves.toEqual({ image: png, pixelWidth: 1001, width: 801, height: 600 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[3319 / 801], [null]]);
        expect(f.canvas.width).toBe(1001);
        f.expectCleanup();
    });

    it("keeps a rendered preview at DPR 0.8 even when its CSS width is ambiguous", async () => {
        const f = fixture();
        f.device.dpr = 0.8;
        f.viewport.clientWidth = 802;
        f.map.resize();
        f.paint();
        expect(f.canvas.style.width).toBe("802.5px"); // also possible at 803 viewport pixels

        const capture = f.capture();
        f.setHidden(true);
        await Promise.all([
            expect(capture).resolves.toEqual({ image: png, pixelWidth: 642, width: 802, height: 600 }),
            vi.advanceTimersByTimeAsync(4400),
        ]);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[3319 / 802], [null]]);
        expect(printMapEffectivePpi(642, 281)).toBe(58);
        f.expectCleanup();
    });

    it("does not retain pixels from before a same-size scene change when rendering stops", async () => {
        const f = fixture();
        f.route.required = true;
        f.route.source = undefined;
        f.paint(); // opaque map with the trail temporarily hidden
        f.route.source = {}; // restored layer and markers are live, but no new paint
        f.map.loaded.mockReturnValue(false); // addLayer marks style dirty synchronously
        f.setHidden(true);

        await Promise.all([
            expect(f.capture()).rejects.toThrow("did not render an image"),
            vi.advanceTimersByTimeAsync(4400),
        ]);
        expect(f.map.redraw).toHaveBeenCalledTimes(2);
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        f.expectCleanup();
    });

    it("retains a replacement preview from a synchronous render while unrelated tiles load", async () => {
        const f = fixture();
        f.route.required = true;
        f.route.source = undefined;
        f.paint();
        f.route.source = {};
        f.map.loaded.mockReturnValue(false);
        f.map.redraw.mockImplementation(() => {
            f.canvas.toDataURL.mockReturnValue(restoredPng);
            f.paint(false);
        });
        f.setHidden(true);

        await Promise.all([
            expect(f.capture()).resolves.toMatchObject({ image: restoredPng, pixelWidth: 800 }),
            vi.advanceTimersByTimeAsync(3500),
        ]);
        expect(f.map.redraw).toHaveBeenCalledTimes(1);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        f.expectCleanup();
    });

    it.each([false, true])("requires the restored route to be ready in a witnessed render (repaint: %s)", async (repaint) => {
        const f = fixture();
        f.route.required = true;
        f.route.source = undefined;
        f.paint();
        f.route.source = {};
        f.route.ready = false;
        f.map.loaded.mockReturnValue(false);
        f.map.redraw.mockImplementationOnce(() => f.paint(false)); // a fresh base-only frame
        f.setHidden(true);
        const capture = f.capture();
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        await vi.advanceTimersByTimeAsync(850);
        f.route.ready = true; // the worker finished, the canvas hasn't changed yet
        f.fire("idle");
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        expect(f.map.setPixelRatio).not.toHaveBeenCalled();
        if (repaint) f.map.redraw.mockImplementationOnce(() => {
            f.canvas.toDataURL.mockReturnValue(restoredPng);
            f.paint(); // synchronous, including idle
        });

        const result = repaint
            ? expect(capture).resolves.toMatchObject({ image: restoredPng, pixelWidth: 800 })
            : expect(capture).rejects.toThrow("did not render an image");
        await Promise.all([result, vi.advanceTimersByTimeAsync(3550)]);
        expect(f.map.redraw).toHaveBeenCalledTimes(2);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(repaint ? 1 : 0);
        f.expectCleanup();
    });

    it.each(["route reloaded", "route hidden", "camera moved", "style changed", "unrelated tile loading"])(
        "uses the fallback only while the saved scene is current (%s)", async (change) => {
            const f = fixture();
            f.route.required = true;
            f.paint();
            const capture = f.capture();
            if (change === "route reloaded") f.fire("sourcedataloading", { sourceId: "route" });
            if (change === "route hidden") f.route.visible = false;
            if (change === "camera moved") f.center.lng++;
            if (change === "style changed") f.fire("styledata");
            if (change === "unrelated tile loading") f.fire("sourcedataloading", { sourceId: "base" });
            const result = change === "unrelated tile loading"
                ? expect(capture).resolves.toMatchObject({ pixelWidth: 800 })
                : expect(capture).rejects.toThrow("did not render an image");

            await Promise.all([result, vi.advanceTimersByTimeAsync(3500)]);
            expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
            expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
            f.expectCleanup();
        },
    );

    it("takes a painted-only export when the former settled backup no longer matches", async () => {
        const f = fixture();
        f.route.required = true;
        f.paint();
        const capture = f.capture();
        f.fire("sourcedataloading", { sourceId: "route" });
        f.route.ready = false;
        f.paint(false);
        f.route.ready = true;
        f.canvas.toDataURL.mockReturnValue(restoredPng);
        f.paint(false);

        await Promise.all([
            expect(capture).resolves.toMatchObject({ image: restoredPng, pixelWidth: 3319 }),
            vi.advanceTimersByTimeAsync(3500),
        ]);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(2);
        f.expectCleanup();
    });

    it("finishes at 300 ppi when the tab returns and HD reaches idle", async () => {
        const f = fixture();
        f.paint();
        const capture = f.capture();
        f.setHidden(true);
        await vi.advanceTimersByTimeAsync(1000);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target]]);
        f.setHidden(false);
        f.paint();

        await expect(capture).resolves.toMatchObject({ pixelWidth: 3319 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(2);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        f.expectCleanup();
    });

    it.each([
        ["loaded and stationary", true, false, 800, 1],
        ["still loading", false, false, 3319, 2],
        ["moving", true, true, 3319, 2],
    ] as const)("handles painted-only HD at the deadline when the retained preview is %s", async (_state, loaded, moving, pixels, encodes) => {
        const f = fixture();
        f.map.loaded.mockReturnValue(loaded);
        f.map.isMoving.mockReturnValue(moving);
        f.paint(loaded && !moving);
        if (!loaded || moving) f.map.redraw.mockImplementation(() => f.paint(false));
        const capture = f.capture();
        f.paint(false);
        await vi.advanceTimersByTimeAsync(3500);

        await expect(capture).resolves.toMatchObject({ pixelWidth: pixels });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(encodes);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        f.expectCleanup();
    });

    it.each([true, false])("starts HD when already hidden (returns before deadline: %s)", async (returns) => {
        const f = fixture();
        f.device.dpr = 1.25;
        f.map.resize();
        f.paint();
        f.setHidden(true);
        const capture = f.capture();

        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.canvas.width).toBe(3319);
        expect(f.painted).toBe(false);
        await vi.advanceTimersByTimeAsync(returns ? 1000 : 3499);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target]]);
        if (returns) {
            f.setHidden(false);
            f.paint();
        } else await vi.advanceTimersByTimeAsync(1);

        await expect(capture).resolves.toEqual({ image: png, pixelWidth: returns ? 3319 : 1000, width: 800, height: 600 });
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(returns ? 2 : 1);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        expect(f.canvas.width).toBe(1000);
        f.expectCleanup();
    });

    it.each(["blank", "old layout", "ambiguous CSS rounding", "mismatched buffer", "bad PNG"])(
        "does not retain a %s preview on tab switch", async (invalid) => {
            const f = fixture();
            if (invalid === "ambiguous CSS rounding") {
                f.device.dpr = 0.8;
                f.viewport.clientWidth = 802;
                f.map.resize(); // 642 device pixels, styled as 802.5 CSS pixels
                f.viewport.clientWidth = 803;
            }
            if (invalid === "old layout") f.viewport.clientHeight = 500;
            if (invalid === "mismatched buffer") f.gl.drawingBufferHeight = 500;
            if (invalid === "bad PNG") f.canvas.toDataURL.mockReturnValueOnce("data:,");
            if (invalid !== "blank") f.paint();

            const result = expect(f.capture()).rejects.toThrow("did not render an image");
            f.setHidden(true);
            await vi.advanceTimersByTimeAsync(900);
            expect(f.map.setPixelRatio).toHaveBeenCalledTimes(1); // no frame to fall back to
            await Promise.all([result, vi.advanceTimersByTimeAsync(3500)]);
            expect(f.canvas.toDataURL).toHaveBeenCalledTimes(invalid === "bad PNG" ? 1 : 0);
            expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
            f.expectCleanup();
        },
    );

    it("requires a fresh render for a new layout and after a same-size export resize", async () => {
        const f = fixture();
        f.paint();
        f.viewport.clientHeight = 590;
        f.paint(); // rendering alone does not apply the changed container size
        const capture = f.capture();
        f.fire("idle");
        await Promise.resolve();
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        expect(f.canvas.height).toBe(590);
        expect(f.map.setPixelRatio).not.toHaveBeenCalled();
        await f.startExport();
        f.paint(false);
        f.map.resize();
        f.fire("idle");
        await Promise.resolve();
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.canvas.width).toBe(3319);
        f.paint();
        await expect(capture).resolves.toEqual({ image: png, pixelWidth: 3319, width: 800, height: 590 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        expect(f.canvas.width).toBe(800);
        f.expectCleanup();
    });

    it.each(["viewport", "texture", "renderbuffer", "allocation", "mismatch"] as const)(
        "uses real buffer dimensions, limited by %s", async (limit) => {
            const f = fixture();
            let ratio = target;
            let pixels = 1600;
            if (limit === "viewport") {
                f.limits.viewport = [4096, 1200]; // height, not width
                ratio = 2;
            } else if (limit === "texture" || limit === "renderbuffer") {
                f.limits[limit] = 1600;
                ratio = 2;
            } else {
                f.device.bufferWidth = 1600;
                f.device.clamp = limit === "allocation";
                if (!f.device.clamp) pixels = 800; // no retry for a short allocation
            }
            const previewCap = f.map._maxCanvasSize;
            const capture = f.capture();
            await f.startExport();
            f.paint();
            await expect(capture).resolves.toMatchObject({ pixelWidth: pixels });
            expect(printMapEffectivePpi(pixels, 281)).toBe(pixels === 1600 ? 145 : 72);
            expect(f.map.setPixelRatio.mock.calls).toEqual([[ratio], [null]]);
            expect(f.map._maxCanvasSize).toBe(previewCap);
            expect(f.canvas.width).toBe(800);
        },
    );

    it.each(["encode", "blank", "resize throws", "repaint throws"] as const)("falls back after %s without retrying", async (failure) => {
        const f = fixture();
        f.device.dpr = 2;
        const capture = f.capture(194, 150);
        if (failure === "resize throws") {
            const resize = f.map.setPixelRatio.getMockImplementation()!;
            f.map.setPixelRatio.mockImplementationOnce((ratio) => {
                resize(ratio);
                throw new Error("export resize failed");
            });
        }
        if (failure === "repaint throws") {
            f.map.triggerRepaint.mockImplementationOnce(() => { throw new Error("export repaint failed"); });
        }
        await f.startExport();
        if (failure === "encode") f.canvas.toDataURL.mockReturnValueOnce("data:,");
        f.paint(true, failure !== "blank");
        await expect(capture).resolves.toMatchObject({ image: png, pixelWidth: 1600 });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[1146 / 800], [null]]);
        expect(f.canvas.width).toBe(1600);
        f.expectCleanup();
    });

    it.each([
        ["painted", "painted", 3319, 2],
        ["idle", "painted", 800, 1],
        ["idle", "missing", 800, 1],
        ["painted", "blank", 800, 1],
        ["missing", "painted", 3319, 1],
        ["missing", "missing", undefined, 0],
    ] as const)("handles deadline with a %s preview and %s export", async (preview, exported, pixels, encodes) => {
        const f = fixture();
        const capture = f.capture();
        if (preview === "idle") await f.startExport();
        else {
            if (preview === "painted") f.paint(false);
            await vi.advanceTimersByTimeAsync(900);
        }
        if (exported !== "missing") f.paint(false, exported === "painted");
        const result = pixels
            ? expect(capture).resolves.toEqual({ image: png, pixelWidth: pixels, width: 800, height: 600 })
            : expect(capture).rejects.toThrow("did not render an image");
        await Promise.all([result, vi.advanceTimersByTimeAsync(3500)]);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(encodes);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        expect(f.canvas.width).toBe(800);
        f.expectCleanup();
    });

    it.each([false, true])("recovers after context loss (native handler already ran: %s)", async (handled) => {
        const f = fixture();
        const cap = f.map._maxCanvasSize;
        const capture = f.capture();
        await f.startExport();
        expect(f.canvas.width).toBe(3319);
        f.loseContext(handled);
        let capDuringLoss: number[] | undefined;
        if (!handled) {
            const resize = f.map.setPixelRatio.getMockImplementation()!;
            f.map.setPixelRatio.mockImplementationOnce((ratio) => {
                resize(ratio);
                capDuringLoss = f.map._maxCanvasSize;
                throw new Error("lost during resize");
            });
            f.paint();
        }
        await expect(capture).resolves.toMatchObject({ pixelWidth: 800 });
        if (!handled) expect(capDuringLoss).toEqual([0, 0]);
        expect(f.map.setPixelRatio.mock.calls).toEqual([[target], [null]]);
        expect(f.map._maxCanvasSize).toBe(cap);
        f.expectCleanup();

        f.device.dpr = 2;
        f.restoreContext();
        expect([f.canvas.width, f.canvas.height]).toEqual([1600, 1200]);
        const next = f.capture();
        await f.startExport();
        f.paint();
        await expect(next).resolves.toMatchObject({ pixelWidth: 3319 });
        expect(f.canvas.width).toBe(1600);
    });

    it.each(["layout", "preview wait", "restore"])("keeps a real preview cap discovered during %s", async (phase) => {
        const f = fixture();
        if (phase === "layout") f.device.bufferWidth = 750;
        const capture = f.capture();
        if (phase === "preview wait") {
            f.device.bufferWidth = 750;
            f.map.resize();
        }
        if (phase !== "restore") f.device.bufferWidth = 650;
        await f.startExport();
        f.device.bufferWidth = phase === "restore" ? 750 : Infinity;
        f.paint();
        await expect(capture).resolves.toMatchObject({ pixelWidth: phase === "restore" ? 3319 : 650 });
        expect(f.map._maxCanvasSize).toEqual([750, 563]);
        expect(f.canvas.width).toBe(750);
    });

    it.each(["removed", "viewport changed", "viewport changed on tab switch"])("rejects when %s and cleans up", async (reason) => {
        const f = fixture();
        f.paint();
        const capture = f.capture();
        const result = expect(capture).rejects.toThrow(reason === "removed" ? reason : "viewport changed");
        if (reason === "removed") f.fire("remove");
        else {
            f.viewport.clientWidth++;
            f.map.resize();
            if (reason === "viewport changed on tab switch") {
                f.setHidden(true);
                expect(vi.getTimerCount()).toBe(1); // the saved frame no longer fits
                await vi.advanceTimersByTimeAsync(3500);
            } else f.paint();
        }
        await result;
        expect(f.map.setPixelRatio.mock.calls).toEqual(reason === "removed" ? [[target]] : [[target], [null]]);
        f.expectCleanup();
    });
});
