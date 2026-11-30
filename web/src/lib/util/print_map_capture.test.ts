import type { Map as MapLibreMap } from "maplibre-gl";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { capturePrintMap, printMapEffectivePpi, printMapPixelWidth } from "./print_map_capture.ts";

const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/Us4AAAAASUVORK5CYII=";
const target = 3319 / 800;

function fixture() {
    const viewport = { clientWidth: 800, clientHeight: 600 };
    const device = { dpr: 1, bufferWidth: Infinity, clamp: true };
    const limits = { viewport: [4096, 4096], texture: 4096, renderbuffer: 4096 };
    let override: number | null = null;
    let visible = false;
    let lost = false;
    let lossHandled = false;
    const handlers = new Map<string, Set<() => void>>();
    const fire = (name: string) => handlers.get(name)?.forEach((listener) => listener());
    const gl = {
        MAX_VIEWPORT_DIMS: "viewport", MAX_TEXTURE_SIZE: "texture", MAX_RENDERBUFFER_SIZE: "renderbuffer",
        getParameter: (param: keyof typeof limits) => limits[param],
        isContextLost: () => lost,
        drawingBufferWidth: 800, drawingBufferHeight: 600,
    };
    const canvas = {
        width: 800, height: 600,
        getContext: () => gl,
        toDataURL: vi.fn(() => png),
        ownerDocument: {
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
        getPixelRatio: () => override ?? device.dpr,
        setPixelRatio: vi.fn((ratio: number | null) => {
            override = ratio;
            map.resize();
        }),
        resize() {
            if (lossHandled) return;
            const allocate = () => {
                const ratio = Math.min(map.getPixelRatio(),
                    map._maxCanvasSize[0] / viewport.clientWidth, map._maxCanvasSize[1] / viewport.clientHeight);
                canvas.width = Math.round(viewport.clientWidth * ratio);
                canvas.height = Math.round(viewport.clientHeight * ratio);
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
        },
        on: (name: string, listener: () => void) => {
            if (!handlers.has(name)) handlers.set(name, new Set());
            handlers.get(name)!.add(listener);
        },
        off: (name: string, listener: () => void) => handlers.get(name)?.delete(listener),
        triggerRepaint: vi.fn(),
    };

    function paint(idle = true, opaque = true) {
        visible = opaque;
        fire("render");
        if (idle) fire("idle");
    }

    return {
        canvas, map, viewport, limits, device, paint, fire,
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
        },
        capture: (mm = 281, ppi = 300) => capturePrintMap(map as unknown as MapLibreMap, mm, ppi),
        expectCleanup() {
            expect([...handlers.values()].every((listeners) => listeners.size === 0)).toBe(true);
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

    it("requires a fresh render before idle, even after a same-size resize", async () => {
        const f = fixture();
        const capture = f.capture();
        f.fire("idle");
        await Promise.resolve();
        expect(f.map.setPixelRatio).not.toHaveBeenCalled();
        await f.startExport();
        f.paint(false);
        f.map.resize();
        f.fire("idle");
        await Promise.resolve();
        expect(f.canvas.toDataURL).toHaveBeenCalledTimes(1);
        expect(f.canvas.width).toBe(3319);
        f.paint();
        await expect(capture).resolves.toEqual({ image: png, pixelWidth: 3319, width: 800, height: 600 });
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

    it.each(["removed", "viewport changed"])("rejects a map that was %s and cleans up", async (reason) => {
        const f = fixture();
        const capture = f.capture();
        await f.startExport();
        if (reason === "removed") f.fire("remove");
        else {
            f.viewport.clientWidth++;
            f.map.resize();
            f.paint();
        }
        await expect(capture).rejects.toThrow(reason);
        expect(f.map.setPixelRatio.mock.calls).toEqual(reason === "removed" ? [[target]] : [[target], [null]]);
        f.expectCleanup();
    });
});
