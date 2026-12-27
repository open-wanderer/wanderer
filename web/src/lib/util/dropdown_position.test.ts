import { describe, expect, it } from "vitest";
import { placeDropdownMenu, type DropdownPlacementInput } from "./dropdown_position";

const viewport = { width: 1000, height: 800 };
const menu = { width: 200, height: 134 };

function toggleAt(top: number, left = 900): DropdownPlacementInput["toggle"] {
    return { top, bottom: top + 24, left, right: left + 24 };
}

function input(overrides: Partial<DropdownPlacementInput> = {}): DropdownPlacementInput {
    return {
        toggle: toggleAt(300),
        menu,
        viewport,
        origin: { x: 0, y: 0 },
        ...overrides,
    };
}

describe("placeDropdownMenu", () => {
    it("opens downward below the toggle with the right edges aligned when the menu fits below", () => {
        const placement = placeDropdownMenu(input());

        expect(placement).toEqual({ top: 332, left: 724, maxHeight: null, upward: false });
    });

    it("opens upward when the menu fits only above the toggle", () => {
        const placement = placeDropdownMenu(input({ toggle: toggleAt(740) }));

        expect(placement).toEqual({ top: 740 - 8 - 134, left: 724, maxHeight: null, upward: true });
    });

    it("uses the side below with a max height when the menu fits on neither side and below has more room", () => {
        const placement = placeDropdownMenu(
            input({
                toggle: { top: 120, bottom: 144, left: 900, right: 924 },
                menu: { width: 200, height: 400 },
                viewport: { width: 1000, height: 300 },
            }),
        );

        expect(placement).toEqual({ top: 152, left: 724, maxHeight: 300 - 144 - 8 - 8, upward: false });
    });

    it("uses the side above with a max height when the menu fits on neither side and above has more room", () => {
        const placement = placeDropdownMenu(
            input({
                toggle: { top: 180, bottom: 204, left: 900, right: 924 },
                menu: { width: 200, height: 400 },
                viewport: { width: 1000, height: 300 },
            }),
        );

        expect(placement).toEqual({ top: 8, left: 724, maxHeight: 180 - 8 - 8, upward: true });
    });

    it("never bounds the menu below 80 px", () => {
        const placement = placeDropdownMenu(
            input({
                toggle: { top: 40, bottom: 64, left: 900, right: 924 },
                menu: { width: 200, height: 400 },
                viewport: { width: 1000, height: 100 },
            }),
        );

        expect(placement.maxHeight).toBe(80);
    });

    it("starts at the padding when the space left of a toggle at the viewport edge is too small", () => {
        const placement = placeDropdownMenu(input({ toggle: { top: 300, bottom: 324, left: 0, right: 20 } }));

        expect(placement.left).toBe(8);
    });

    it("starts at the padding when the menu is wider than the viewport", () => {
        const placement = placeDropdownMenu(input({ viewport: { width: 150, height: 800 } }));

        expect(placement.left).toBe(8);
    });

    it("keeps the menu inside the right padding when the toggle sits at the right viewport edge", () => {
        const placement = placeDropdownMenu(input({ toggle: { top: 300, bottom: 324, left: 990, right: 1014 } }));

        expect(placement.left).toBe(1000 - 8 - 200);
    });

    it("places a menu again when it grows while open: below at 90 px, flipped above at 134 px", () => {
        const toggle = toggleAt(640);

        const before = placeDropdownMenu(input({ toggle, menu: { width: 200, height: 90 } }));
        const after = placeDropdownMenu(input({ toggle, menu: { width: 200, height: 134 } }));

        expect(before).toEqual({ top: 664 + 8, left: 724, maxHeight: null, upward: false });
        expect(after).toEqual({ top: 640 - 8 - 134, left: 724, maxHeight: null, upward: true });
    });

    it("bounds a growing menu to the larger side when it fits on neither side", () => {
        const viewportSmall = { width: 1000, height: 300 };
        const toggle = { top: 120, bottom: 144, left: 900, right: 924 };

        const before = placeDropdownMenu(input({ toggle, viewport: viewportSmall, menu: { width: 200, height: 90 } }));
        const after = placeDropdownMenu(input({ toggle, viewport: viewportSmall, menu: { width: 200, height: 134 } }));

        expect(before).toMatchObject({ top: 152, maxHeight: null, upward: false });
        expect(after).toMatchObject({ top: 152, maxHeight: null, upward: false });

        const tall = placeDropdownMenu(input({ toggle, viewport: viewportSmall, menu: { width: 200, height: 220 } }));
        expect(tall).toMatchObject({ top: 152, maxHeight: 300 - 144 - 8 - 8, upward: false });
    });

    it("shifts a bounded placement by the origin and keeps its max height", () => {
        const bounded = input({
            toggle: { top: 180, bottom: 204, left: 900, right: 924 },
            menu: { width: 200, height: 400 },
            viewport: { width: 1000, height: 300 },
        });

        const plain = placeDropdownMenu(bounded);
        const shifted = placeDropdownMenu({ ...bounded, origin: { x: 100, y: 50 } });

        expect(shifted).toEqual({ top: plain.top - 50, left: plain.left - 100, maxHeight: plain.maxHeight, upward: true });
    });

    it("subtracts the containing block origin from top and left in every direction", () => {
        const origin = { x: 100, y: 50 };
        const cases = [
            input(),
            input({ toggle: toggleAt(740) }),
            input({
                toggle: { top: 120, bottom: 144, left: 900, right: 924 },
                menu: { width: 200, height: 400 },
                viewport: { width: 1000, height: 300 },
            }),
            input({ toggle: { top: 300, bottom: 324, left: 0, right: 20 } }),
        ];

        for (const c of cases) {
            const plain = placeDropdownMenu(c);
            const shifted = placeDropdownMenu({ ...c, origin });

            expect(shifted.top).toBe(plain.top - 50);
            expect(shifted.left).toBe(plain.left - 100);
            expect(shifted.maxHeight).toBe(plain.maxHeight);
            expect(shifted.upward).toBe(plain.upward);
        }
    });
});
