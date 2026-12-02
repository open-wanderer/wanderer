import { afterEach, describe, expect, it, vi } from "vitest";
import { buildFilterText, summit_logs_get } from "./summit_log_store";

afterEach(() => vi.unstubAllGlobals());

it.each(["2026-12-02 00:00:00.000Z", "2026-12-02"])(
    "returns an editable date without changing the other fields from the single-entry GET (%s)",
    async date => {
        const wire = {
            id: "entry0000000001",
            date,
            text: "Preserve the newer note",
            photos: ["/api/v1/files/assets/asset0000000001/confirmed.jpg"],
        };
        vi.stubGlobal("fetch", async () => Response.json(wire));

        expect(await summit_logs_get(wire.id)).toEqual({ ...wire, date: "2026-12-02" });
    },
);

describe("summit log filters", () => {
    it("includes the entire end date", () => {
        const filter = buildFilterText({
            startDate: "2026-07-27",
            endDate: "2026-07-27",
            category: [],
            subcategory: [],
        });

        expect(filter).toBe(
            "date>='2026-07-27'&&date<'2026-07-28'",
        );
    });
});
