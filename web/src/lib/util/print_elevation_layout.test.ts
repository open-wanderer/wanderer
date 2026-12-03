import { describe, expect, it } from "vitest";
import { fitPdfElevationProfile } from "./print_elevation_layout";

describe("fitPdfElevationProfile", () => {
    it("preserves the profile size and separator when the full box already clears it", () => {
        expect(
            fitPdfElevationProfile({ top: 150, width: 79.3, height: 20 }, 183, 192),
        ).toEqual({ width: 79.3, height: 20, separatorY: 183 });
    });

    it("moves the separator beneath the entire box before reducing profile size", () => {
        expect(
            fitPdfElevationProfile({ top: 230, width: 79.3, height: 40 }, 263, 278),
        ).toEqual({ width: 79.3, height: 40, separatorY: 275 });
    });

    it("shrinks both dimensions proportionally when the footer limits the separator", () => {
        const profile = { top: 227, width: 79.3, height: 43 };
        const layout = fitPdfElevationProfile(profile, 260, 270);
        expect(layout.separatorY).toBe(270);
        expect(layout.height).toBe(38);
        expect(layout.width / layout.height).toBeCloseTo(profile.width / profile.height);
        expect(layout.separatorY - (profile.top + layout.height)).toBe(5);
    });

    it("does not move the separator farther down if it already reaches the footer limit", () => {
        const profile = { top: 210, width: 79.3, height: 43 };
        const layout = fitPdfElevationProfile(profile, 243, 240);
        expect(layout.separatorY).toBe(243);
        expect(layout.height).toBe(28);
    });

    it("leaves the separator in place if there is no available profile space", () => {
        expect(
            fitPdfElevationProfile({ top: 268, width: 79.3, height: 35 }, 263, 270),
        ).toEqual({ width: 0, height: 0, separatorY: 263 });
    });
});
