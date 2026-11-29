import type { Map as MapLibreMap } from "maplibre-gl";
import { afterEach, describe, expect, it, vi } from "vitest";
import { capturePrintMap, printMapEffectivePpi, printMapPixelWidth } from "./print_map_capture.ts";

function fixture({
    autoPaint = true,
    devicePixelRatio = 1,
    mapMaxHeight = Infinity,
    drawingBufferMaxWidth = Infinity,
    selfClampDrawingBuffer = false,
    encodeMaxWidth = Infinity,
    failedEncodeWidth = -1,
    visible = true,
} = {}) {
    const viewport = { clientWidth: 800, clientHeight: 600 };
    let ratio = devicePixelRatio;
    let painted = false;
    let lost = false;
    let lostHandled = false;
    const handlers = new Map<string, Set<() => void>>();
    const fire = (event: string) => handlers.get(event)?.forEach((handler) => handler());
    const gl = {
        MAX_VIEWPORT_DIMS: 1,
        MAX_TEXTURE_SIZE: 2,
        MAX_RENDERBUFFER_SIZE: 3,
        drawingBufferWidth: 800,
        drawingBufferHeight: 600,
        getParameter: (param: number) => param === 1 ? new Int32Array([4096, 4096]) : 4096,
        isContextLost: () => lost,
    };
    const canvas = {
        width: 800,
        height: 600,
        getContext: () => gl,
        toDataURL: vi.fn(() => canvas.width > encodeMaxWidth || canvas.width === failedEncodeWidth
            ? "data:," : `data:image/png;base64,${canvas.width}`),
        ownerDocument: {
            createElement: () => ({
                getContext: () => ({
                    drawImage() {},
                    getImageData: () => ({ data: [0, 0, 0, painted && visible ? 255 : 0] }),
                }),
            }),
        },
    };

    function resize() {
        if (lostHandled) return;
        painted = false;
        const allocate = () => {
            const applied = Math.min(
                ratio, map._maxCanvasSize[0] / viewport.clientWidth, map._maxCanvasSize[1] / viewport.clientHeight,
            );
            canvas.width = Math.round(viewport.clientWidth * applied);
            canvas.height = Math.round(viewport.clientHeight * applied);
            const effective = Math.min(applied, drawingBufferMaxWidth / viewport.clientWidth);
            gl.drawingBufferWidth = lost ? 0 : Math.round(viewport.clientWidth * effective);
            gl.drawingBufferHeight = lost ? 0 : Math.round(viewport.clientHeight * effective);
        };
        allocate();
        if (selfClampDrawingBuffer && (canvas.width !== gl.drawingBufferWidth || canvas.height !== gl.drawingBufferHeight)) {
            // MapLibre remembers the last allocation that came in under size
            // and immediately resizes again with that cap.
            map._maxCanvasSize = [gl.drawingBufferWidth, gl.drawingBufferHeight];
            allocate();
        }
        fire("resize");
    }

    function frame(idle = true) {
        painted = true;
        fire("render");
        if (idle) fire("idle");
    }

    const map = {
        _maxCanvasSize: [Infinity, mapMaxHeight] as [number, number],
        getCanvas: () => canvas,
        getContainer: () => viewport,
        getPixelRatio: () => ratio,
        setPixelRatio: vi.fn((next: number | null) => {
            ratio = next ?? devicePixelRatio;
            resize();
        }),
        resize: vi.fn(resize),
        on: (name: string, callback: () => void) => {
            if (!handlers.has(name)) handlers.set(name, new Set());
            handlers.get(name)!.add(callback);
        },
        off: (name: string, callback: () => void) => handlers.get(name)?.delete(callback),
        triggerRepaint: vi.fn(() => { if (autoPaint) queueMicrotask(() => frame()); }),
    };

    return {
        map, canvas, fire, frame, viewport, gl,
        setDrawingBufferMaxWidth(width: number) { drawingBufferMaxWidth = width; },
        loseContext() {
            lost = true;
            gl.drawingBufferWidth = gl.drawingBufferHeight = 0;
        },
        dispatchContextLost() {
            lostHandled = true;
            fire("webglcontextlost");
        },
        restoreContext() {
            lost = false;
            lostHandled = false;
            resize();
        },
        capture: (widthMm = 281, ppi = 300) => capturePrintMap(map as unknown as MapLibreMap, widthMm, ppi),
        listeners: () => Array.from(handlers.values()).reduce((size, callbacks) => size + callbacks.size, 0),
    };
}

afterEach(() => vi.useRealTimers());

describe("print map capture", () => {
    it.each([
        [210, 300, 2291], [297, 300, 3319], [215.9, 300, 2361], [279.4, 300, 3111],
        [210, 150, 1146], [297, 150, 1659], [215.9, 150, 1181], [279.4, 150, 1556],
    ])("targets the map width of a %s mm page at %s ppi", (pageWidth, ppi, pixels) => {
        expect(printMapPixelWidth(pageWidth - 16, ppi)).toBe(pixels);
    });

    it.each([[300, 3319], [150, 1659]])("waits for a fresh render and then idle at %s ppi", async (ppi, pixels) => {
        const f = fixture({ autoPaint: false });
        const capture = f.capture(281, ppi);
        f.frame();
        await Promise.resolve();
        expect(f.canvas.width).toBe(pixels);
        f.fire("idle");
        f.frame(false);
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        f.fire("idle");
        await expect(capture).resolves.toEqual({
            image: `data:image/png;base64,${pixels}`, pixelWidth: pixels, width: 800, height: 600,
        });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[pixels / 800], [null]]);
        expect(f.canvas.width).toBe(800);
        expect(f.listeners()).toBe(0);
    });

    it("accepts MapLibre's stable height clamp without upscaling", async () => {
        const f = fixture({ mapMaxHeight: 1400 });
        await expect(f.capture()).resolves.toMatchObject({ image: "data:image/png;base64,1867" });
        expect(f.map.setPixelRatio.mock.calls).toEqual([[3319 / 800], [null]]);
    });

    it("uses the actual buffer limit when the backing-store attributes are too large", async () => {
        const f = fixture({ drawingBufferMaxWidth: 1900 });
        await expect(f.capture()).resolves.toMatchObject({ image: "data:image/png;base64,1900" });
        expect(f.map.setPixelRatio.mock.calls[1]).toEqual([1900 / 800]);
        expect(f.canvas.width).toBe(800);
    });

    it("keeps the larger settled in-target preview after a temporary clamp and restores its cap", async () => {
        const f = fixture({ autoPaint: false, devicePixelRatio: 2, selfClampDrawingBuffer: true });
        const previewCap = f.map._maxCanvasSize;
        const capture = f.capture(194);
        f.setDrawingBufferMaxWidth(1200);
        f.frame();
        await Promise.resolve();
        expect(f.map._maxCanvasSize).toEqual([1200, 900]);
        expect(f.canvas.width).toBe(1200);
        f.setDrawingBufferMaxWidth(Infinity);
        f.frame();
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,1600" });
        expect(f.canvas.toDataURL).toHaveLastReturnedWith("data:image/png;base64,1200");
        expect(f.canvas.width).toBe(1600);
        expect(f.map._maxCanvasSize).toBe(previewCap);

        Object.assign(f.viewport, { clientWidth: 1100, clientHeight: 500 });
        const nextCapture = f.capture(281);
        f.frame();
        await Promise.resolve();
        f.frame();
        await expect(nextCapture).resolves.toMatchObject({ image: "data:image/png;base64,3319" });
        expect(f.canvas.width).toBe(2200);
        expect(f.map._maxCanvasSize).toBe(previewCap);
        expect(f.listeners()).toBe(0);
    });

    it("preserves a cap discovered during the normal layout resize", async () => {
        const f = fixture({ autoPaint: false, drawingBufferMaxWidth: 750, selfClampDrawingBuffer: true });
        const capture = f.capture();
        const postResizeCap = f.map._maxCanvasSize;
        expect(postResizeCap).toEqual([750, 563]);
        f.setDrawingBufferMaxWidth(650);
        f.frame();
        await Promise.resolve();
        expect(f.map._maxCanvasSize).not.toBe(postResizeCap);
        f.setDrawingBufferMaxWidth(Infinity);
        f.frame();
        await capture;
        expect(f.map._maxCanvasSize).toBe(postResizeCap);
        expect(f.canvas.width).toBe(750);
    });

    it("tries smaller native resolutions when encoding fails", async () => {
        const f = fixture({ encodeMaxWidth: 2100 });
        await expect(f.capture()).resolves.toMatchObject({ image: "data:image/png;base64,2060" });
        expect(f.canvas.width).toBe(800);
    });

    it("backs off from the effective size if encoding fails on a clamped buffer", async () => {
        const f = fixture({ mapMaxHeight: 1200, encodeMaxWidth: 1400 });
        await expect(f.capture()).resolves.toMatchObject({ image: "data:image/png;base64,1400" });
        expect(f.map.setPixelRatio.mock.calls[1]).toEqual([1.5]);
        expect(f.canvas.width).toBe(800);
    });

    it.each([
        { failedEncodeWidth: -1, pixels: 1146, ppi: 150 },
        { failedEncodeWidth: 1146, pixels: 1074, ppi: 141 },
    ])("prefers the Compact target or a settled retry near it to a larger DPR2 preview ($pixels px)", async ({
        failedEncodeWidth, pixels, ppi,
    }) => {
        const f = fixture({ devicePixelRatio: 2, failedEncodeWidth });
        const capture = await f.capture(194, 150);
        expect(capture).toMatchObject({ image: `data:image/png;base64,${pixels}`, pixelWidth: pixels });
        expect(printMapEffectivePpi(capture.pixelWidth, 194)).toBe(ppi);
        expect(f.map.setPixelRatio.mock.calls[0]).toEqual([1146 / 800]);
        expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
        expect(f.map.getPixelRatio()).toBe(2);
        expect([f.canvas.width, f.canvas.height]).toEqual([1600, 1200]);
        expect(f.listeners()).toBe(0);
    });

    it.each([
        { maxWidth: 1032, pixels: 1032 },
        { maxWidth: 1031, pixels: 1600 },
    ])("applies the 90% cutoff when both Compact candidates only painted ($maxWidth px retry)", async ({
        maxWidth, pixels,
    }) => {
        vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout", "performance"] });
        const f = fixture({ autoPaint: false, devicePixelRatio: 2, selfClampDrawingBuffer: true });
        const capture = f.capture(194, 150);
        f.frame(false);
        f.setDrawingBufferMaxWidth(maxWidth);
        await vi.advanceTimersByTimeAsync(900);
        expect(f.canvas.width).toBe(maxWidth);
        f.setDrawingBufferMaxWidth(Infinity);
        f.frame(false);
        await vi.advanceTimersByTimeAsync(3500);
        expect(f.canvas.toDataURL).toHaveLastReturnedWith(`data:image/png;base64,${maxWidth}`);
        await expect(capture).resolves.toMatchObject({ image: `data:image/png;base64,${pixels}`, pixelWidth: pixels });
        expect([f.canvas.width, f.canvas.height]).toEqual([1600, 1200]);
        expect(f.listeners()).toBe(0);
        expect(vi.getTimerCount()).toBe(0);
    });

    it.each([
        { previewSettled: true, pixels: 1600, ppi: 209 },
        { previewSettled: false, pixels: 573, ppi: 75 },
    ])("compares preview readiness after Compact encoding failure and retry timeout ($pixels px)", async ({
        previewSettled, pixels, ppi,
    }) => {
        vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout", "performance"] });
        const f = fixture({ autoPaint: false, devicePixelRatio: 2, failedEncodeWidth: 1146 });
        const capture = f.capture(194, 150);
        f.frame(previewSettled);
        if (!previewSettled) await vi.advanceTimersByTimeAsync(900);
        await Promise.resolve();
        expect(f.canvas.width).toBe(1146);
        f.frame();
        await Promise.resolve();
        expect(f.canvas.toDataURL).toHaveLastReturnedWith("data:,");
        expect(f.canvas.width).toBe(573);
        f.frame();
        await Promise.resolve();
        expect(f.canvas.toDataURL).toHaveLastReturnedWith("data:image/png;base64,573");
        expect(f.canvas.width).toBe(860);
        f.frame(false);
        await vi.advanceTimersByTimeAsync(3500);
        const result = await capture;
        expect(result).toMatchObject({ image: `data:image/png;base64,${pixels}`, pixelWidth: pixels });
        expect(printMapEffectivePpi(result.pixelWidth, 194)).toBe(ppi);
        expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
        expect(f.map.getPixelRatio()).toBe(2);
        expect([f.canvas.width, f.canvas.height]).toEqual([1600, 1200]);
        expect(f.listeners()).toBe(0);
        expect(vi.getTimerCount()).toBe(0);
    });

    it("can use a rendered frame at the deadline if the preview hadn't settled either", async () => {
        vi.useFakeTimers();
        const f = fixture({ autoPaint: false });
        const capture = f.capture();
        f.frame(false);
        await vi.advanceTimersByTimeAsync(1000);
        expect(f.canvas.width).toBe(3319);
        f.frame(false);
        await vi.advanceTimersByTimeAsync(5000);
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,3319" });
        expect(f.listeners()).toBe(0);
        expect(vi.getTimerCount()).toBe(0);
    });

    it("keeps an idle preview when the export only painted while tiles were pending", async () => {
        vi.useFakeTimers();
        const f = fixture({ autoPaint: false });
        const capture = f.capture();
        f.frame();
        await Promise.resolve();
        f.frame(false);
        await vi.advanceTimersByTimeAsync(5000);
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,800" });
        expect(f.map.getPixelRatio()).toBe(1);
        expect(f.listeners()).toBe(0);
        expect(vi.getTimerCount()).toBe(0);
    });

    it("does not use a frame invalidated by a resize before the deadline", async () => {
        vi.useFakeTimers();
        const f = fixture({ autoPaint: false });
        const capture = f.capture();
        f.frame();
        await Promise.resolve();
        f.frame(false);
        f.map.resize();
        await vi.advanceTimersByTimeAsync(5000);
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,800" });
        expect(f.map.getPixelRatio()).toBe(1);
        expect(f.listeners()).toBe(0);
        expect(vi.getTimerCount()).toBe(0);
    });

    it("rejects even encodable frames if there are no visible pixels", async () => {
        const f = fixture({ visible: false });
        await expect(f.capture()).rejects.toThrow("did not render an image");
        expect(f.canvas.toDataURL).not.toHaveBeenCalled();
        expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
        expect(f.listeners()).toBe(0);
    });

    it.each([
        { devicePixelRatio: 1, widthMm: 281, ppi: 300, previewWidth: 800 },
        { devicePixelRatio: 2, widthMm: 194, ppi: 150, previewWidth: 1600 },
    ])("uses the same-layout preview after context loss at $ppi ppi and restores the ratio", async ({
        devicePixelRatio, widthMm, ppi, previewWidth,
    }) => {
        const f = fixture({ autoPaint: false, devicePixelRatio });
        const capture = f.capture(widthMm, ppi);
        f.frame();
        await Promise.resolve();
        f.loseContext();
        f.dispatchContextLost();
        await expect(capture).resolves.toMatchObject({ image: `data:image/png;base64,${previewWidth}` });
        expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
        expect(f.map.getPixelRatio()).toBe(devicePixelRatio);
        expect(f.listeners()).toBe(0);
        f.restoreContext();
        expect(f.canvas.width).toBe(previewWidth);
    });

    it("keeps the preview cap when WebGL is lost before MapLibre handles the event", async () => {
        const f = fixture({ autoPaint: false, selfClampDrawingBuffer: true, devicePixelRatio: 2 });
        const previewCap = f.map._maxCanvasSize;
        const capture = f.capture(194);
        f.frame();
        await Promise.resolve();
        expect(f.canvas.width).toBe(2291);

        // WebGL already reports loss, but MapLibre can still run resize().
        f.loseContext();
        expect([f.gl.drawingBufferWidth, f.gl.drawingBufferHeight]).toEqual([0, 0]);
        f.frame();
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,1600" });
        expect(f.map.setPixelRatio).toHaveBeenLastCalledWith(null);
        expect(f.canvas.width).toBe(0);
        expect(f.map._maxCanvasSize).toBe(previewCap);
        expect(f.map.triggerRepaint).toHaveBeenCalledTimes(2);
        expect(f.listeners()).toBe(0);

        f.dispatchContextLost();
        f.restoreContext();
        expect(f.map.getPixelRatio()).toBe(2);
        expect([f.canvas.width, f.canvas.height]).toEqual([1600, 1200]);
    });

    it("keeps a real buffer limit measured during the live preview restore", async () => {
        const f = fixture({ autoPaint: false, selfClampDrawingBuffer: true, devicePixelRatio: 2 });
        const capture = f.capture(194);
        f.frame();
        await Promise.resolve();
        f.setDrawingBufferMaxWidth(1200);
        f.frame();
        await expect(capture).resolves.toMatchObject({ image: "data:image/png;base64,2291" });
        expect(f.gl.isContextLost()).toBe(false);
        expect(f.map.getPixelRatio()).toBe(2);
        expect(f.map._maxCanvasSize).toEqual([1200, 900]);
        expect([f.canvas.width, f.canvas.height]).toEqual([1200, 900]);
    });

    it("cancels on removal without attempting to resize the removed map", async () => {
        const f = fixture({ autoPaint: false });
        const capture = f.capture();
        f.frame();
        await Promise.resolve();
        f.fire("remove");
        await expect(capture).rejects.toThrow("removed");
        expect(f.map.setPixelRatio.mock.calls).toEqual([[3319 / 800]]);
        expect(f.listeners()).toBe(0);
    });
});
