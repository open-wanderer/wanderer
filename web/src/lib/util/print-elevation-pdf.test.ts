import { jsPDF } from "jspdf";
import { describe, expect, it } from "vitest";
import { readJsPdf } from "../../../tests/jspdf-fixture-reader";
import { drawPrintElevationProfile } from "./print-elevation-pdf";
import type { PrintElevationProfile, ProfilePathCommand } from "#lib/vendor/maplibre-elevation-profile/print-profile.ts";

const profile: PrintElevationProfile = {
    width: 120, height: 40, aspectRatio: 1 / 3,
    grid: [], labels: [],
    // The outline clip sees both exterior colors of the repeated endpoint stops.
    gradient: {
        left: 10, right: 110,
        stops: [
            { offset: 0, color: "#000000" }, { offset: 0, color: "#00ff00" },
            { offset: 1e-9, color: "#0000ff" },
            { offset: 0.5, color: "#ff0000" }, { offset: 0.5, color: "#ffffff" },
            { offset: 1, color: "#ffff00" }, { offset: 1, color: "#ff00ff" },
        ],
    },
    segments: [[{ op: "m", c: [0, 25] }, { op: "c", c: [20, 5, 100, 5, 120, 22] }]],
    stroke: { width: 3, dash: [], dashOffset: 0 },
    strokeClip: { left: 0, top: 0, right: 120, bottom: 40 },
    fill: { base: 30, clip: { left: 0, top: 0, right: 120, bottom: 40 }, opacity: 0x22 / 255 },
};

describe("print elevation jsPDF serialization", () => {
    it("stitches narrow and repeated stops, pads visible endpoints, and leaves following content intact", () => {
        const doc = new jsPDF({ orientation: "landscape", compress: true, format: [140, 100], precision: 2 });
        const before = { font: doc.getFont(), size: doc.getFontSize(), color: doc.getTextColor() };
        drawPrintElevationProfile(doc, profile, 5, 10, 120);
        expect(doc.isAdvancedAPI()).toBe(false);
        expect({ font: doc.getFont(), size: doc.getFontSize(), color: doc.getTextColor() }).toEqual(before);
        doc.addPage().text("Next page", 8, 9);

        const pdf = readJsPdf(Buffer.from(doc.output("arraybuffer")));
        const [first, second] = pdf.pageStreams;
        const resources = pdf.get(pdf.reference(first.page, "Resources"));
        const shadeId = pdf.reference(resources, "ElevationShading");
        const shading = pdf.get(shadeId);
        const pattern = pdf.get(pdf.reference(resources, "ElevationStroke"));
        expect(pdf.version).toBe("1.4");
        expect(pdf.get(pdf.reference(first.page, "Contents"))).toContain("/FlateDecode");
        expect(first.content).toContain("/ElevationShading sh");
        expect(first.content).toMatch(/\/Pattern CS\n\/ElevationStroke SCN\n[\s\S]+ c\nS/);
        expect(second.content).toContain("(Next page) Tj");
        expect(second.content).not.toContain("Elevation");
        expect(pattern).toContain(`/PatternType 2 /Shading ${shadeId} 0 R`);
        expect(pattern).toContain(`/Matrix [${first.content.match(/^([-\d. ]+) cm$/m)?.[1]}]`);
        expect(shading).toContain("/Coords [5 0 125 0]");
        expect(shading).toContain("/Domain [-0.1 1.1]");
        expect(shading).toContain("/Bounds [0 0.000000001 0.5 1]");
        const intervals = [...shading.matchAll(/\/C0 (\[[^\]]+\]) \/C1 (\[[^\]]+\])/g)]
            .map(([, from, to]) => [from, to]);
        expect(intervals).toEqual([
            ["[0 0 0]", "[0 0 0]"], ["[0 1 0]", "[0 0 1]"], ["[0 0 1]", "[1 0 0]"],
            ["[1 1 1]", "[1 1 0]"], ["[1 0 1]", "[1 0 1]"],
        ]);
        const alpha = pdf.get(pdf.reference(resources, "ElevationInk0"));
        expect(Number(alpha.match(/\/ca ([\d.]+)/)?.[1])).toBe(0x22 / 255);
        expect([...pdf.objects.values()].filter(body => /\/Subtype \/Image\b/.test(body))).toHaveLength(0);
    });

    it("extends a single color all the way from start to finish", () => {
        const doc = new jsPDF();
        drawPrintElevationProfile(doc, {
            ...profile,
            gradient: { ...profile.gradient, stops: [{ offset: 0, color: "#0033ff" }] },
        }, 5, 10, 120);
        const pdf = readJsPdf(Buffer.from(doc.output("arraybuffer")));
        const resources = pdf.get(pdf.reference(pdf.pageStreams[0].page, "Resources"));
        const shading = pdf.get(pdf.reference(resources, "ElevationShading"));
        expect(shading).toContain("/Extend [true true] /Domain [0 1]");
        expect(shading).toContain("/C0 [0 0.2 1] /C1 [0 0.2 1]");
        expect(shading).toContain("/Bounds []");
    });

    it("keeps both copies of a 10,000-cubic profile compact without dropping commands", () => {
        const count = 10_000;
        const width = 79.3;
        const top = 6.789123;
        const step = profile.width / count;
        const heightAt = (i: number) => 20 + 10 * Math.sin(i / 513);
        const commands: ProfilePathCommand[] = [
            { op: "m", c: [-0.000001, heightAt(0)] }, { op: "l", c: [0, heightAt(0)] },
        ];
        for (let i = 0; i < count; i++) {
            commands.push({
                op: "c",
                c: [(i + 0.3) * step, heightAt(i + 0.3), (i + 0.7) * step, heightAt(i + 0.7),
                    (i + 1) * step, heightAt(i + 1)],
            });
        }
        const doc = new jsPDF({ unit: "mm", compress: false });
        drawPrintElevationProfile(doc, { ...profile, segments: [commands] }, 0, top, width);
        const pdf = readJsPdf(Buffer.from(doc.output("arraybuffer")));
        const { content, page } = pdf.pageStreams[0];
        expect(pdf.get(pdf.reference(page, "Contents"))).not.toContain("/FlateDecode");
        expect(Buffer.byteLength(content)).toBeLessThan(count * 120);
        const stroke = content.match(/\/ElevationStroke SCN\n([^]*?)\nS\n/)![1];
        const clipMarker = "\nW\nn\n";
        const fill = content.split("\nh\nW\nn\n/ElevationShading sh")[0];
        const fillCommands = fill.slice(fill.lastIndexOf(clipMarker) + clipMarker.length).split("\n");
        expect(fillCommands.slice(0, -2).join("\n")).toBe(stroke);
        expect(fillCommands.slice(-2).every(line => line.endsWith(" l"))).toBe(true);

        const lines = stroke.split("\n");
        expect(lines).toHaveLength(commands.length);
        expect(stroke).not.toMatch(/\.\d{6}|\.\d*0(?= )|(?:^| )-0(?= )/m);
        const sx = width / profile.width;
        const sy = width * profile.aspectRatio / profile.height;
        let maxAxisError = 0;
        lines.forEach((line, i) => {
            const coords = line.split(" ");
            const { op, c } = commands[i];
            if (coords.pop() !== op || coords.length !== c.length) throw new Error(`Changed profile command ${i}`);
            coords.forEach((coord, j) => {
                const exact = j % 2 ? top + c[j] * sy : c[j] * sx;
                maxAxisError = Math.max(maxAxisError, Math.abs(Number(coord) - exact));
            });
        });
        expect(maxAxisError).toBeLessThanOrEqual(0.000005001);
    });
});
