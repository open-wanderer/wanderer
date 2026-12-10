import { beforeEach, describe, expect, it, vi } from "vitest";
import { isHeic, prepareReportImage } from "./report_image.ts";

const loaded = vi.hoisted(() => ({ modules: 0, convert: vi.fn() }));

vi.mock("heic2any", () => {
    loaded.modules++;
    return { default: loaded.convert };
});

const LIMIT = 10 * 1024 * 1024;

function file(name: string, type: string, size = 10) {
    return new File([new Uint8Array(size)], name, { type });
}

beforeEach(() => {
    loaded.convert.mockReset();
});

describe("prepareReportImage", () => {
    it.each([
        ["a.jpg", "image/jpeg"],
        ["a.png", "image/png"],
        ["a.webp", "image/webp"],
    ])("returns %s unchanged", async (name, type) => {
        const original = file(name, type);
        const result = await prepareReportImage(original);

        expect(result).toEqual({ file: original });
        expect("file" in result && result.file).toBe(original);
    });

    it("accepts a file of exactly 10 MiB and refuses one byte more", async () => {
        expect(await prepareReportImage(file("a.png", "image/png", LIMIT))).toHaveProperty("file");
        expect(await prepareReportImage(file("a.png", "image/png", LIMIT + 1))).toEqual({ error: "image_size" });
    });

    it.each([
        ["a.gif", "image/gif"],
        ["a.svg", "image/svg+xml"],
        ["a.pdf", "application/pdf"],
        ["a.mp4", "video/mp4"],
        ["a.txt", ""],
    ])("refuses %s as a wrong type", async (name, type) => {
        expect(await prepareReportImage(file(name, type))).toEqual({ error: "image_type" });
    });

    it("checks the type before the size", async () => {
        expect(await prepareReportImage(file("a.gif", "image/gif", LIMIT + 1))).toEqual({ error: "image_type" });
    });

    it("loads the HEIC converter for a HEIC photo only", async () => {
        loaded.modules = 0;
        vi.resetModules();
        const fresh = await import("./report_image.ts");
        loaded.convert.mockResolvedValue(new Blob(["jpeg"], { type: "image/jpeg" }));

        await fresh.prepareReportImage(file("a.jpg", "image/jpeg"));
        expect(loaded.modules).toBe(0);

        await fresh.prepareReportImage(file("a.heic", "image/heic"));
        expect(loaded.modules).toBe(1);
    });
});

describe("HEIC", () => {
    it.each([
        ["IMG_1.heic", "image/heic"],
        ["IMG_1.heif", "image/heif"],
        ["IMG_1.HEIC", ""],
    ])("converts %s (%s) to a JPEG named IMG_1.jpg", async (name, type) => {
        loaded.convert.mockResolvedValue(new Blob(["jpeg"], { type: "image/jpeg" }));
        const result = await prepareReportImage(file(name, type));

        expect(loaded.convert).toHaveBeenCalledTimes(1);
        expect(loaded.convert.mock.calls[0][0]).toMatchObject({ toType: "image/jpeg" });
        expect(result).toHaveProperty("file");
        const converted = (result as { file: File }).file;
        expect(converted.type).toBe("image/jpeg");
        expect(converted.name).toBe("IMG_1.jpg");
    });

    it("uses the first picture when the converter returns several", async () => {
        loaded.convert.mockResolvedValue([new Blob(["first"], { type: "image/jpeg" }), new Blob(["second-longer"])]);
        const result = await prepareReportImage(file("IMG_2.heic", "image/heic"));

        expect((result as { file: File }).file.size).toBe(5);
    });

    it("refuses a conversion that throws as a wrong type", async () => {
        loaded.convert.mockRejectedValue(new Error("broken"));

        expect(await prepareReportImage(file("IMG_1.heic", "image/heic"))).toEqual({ error: "image_type" });
    });

    it("lets a HEIC above the limit through when its JPEG is below it", async () => {
        loaded.convert.mockResolvedValue(new Blob(["small"], { type: "image/jpeg" }));
        const result = await prepareReportImage(file("big.heic", "image/heic", LIMIT + 1));

        expect(result).toHaveProperty("file");
    });

    it("refuses a JPEG that is still above the limit", async () => {
        loaded.convert.mockResolvedValue(new Blob([new Uint8Array(LIMIT + 1)], { type: "image/jpeg" }));

        expect(await prepareReportImage(file("big.heic", "image/heic"))).toEqual({ error: "image_size" });
    });
});

describe("isHeic", () => {
    it("recognises the two types and an untyped HEIC name", () => {
        expect(isHeic(file("a.bin", "image/heic"))).toBe(true);
        expect(isHeic(file("a.bin", "image/HEIF"))).toBe(true);
        expect(isHeic(file("a.heif", ""))).toBe(true);
        expect(isHeic(file("a.jpg", ""))).toBe(false);
        expect(isHeic(file("a.heic", "image/png"))).toBe(false);
    });
});
