import { SummitLog } from "#lib/models/summit_log.ts";
import type { AuthRecord } from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { buildFilterText, summit_logs_create } from "./summit_log_store";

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

describe("summit_logs_create", () => {
    const user: AuthRecord = {
        id: "user00000000001", actor: "actor0000000001",
        collectionId: "users0000000001", collectionName: "users",
    };

    // The log is sent with 0 gain/loss from the preview; the save answers
    // with the DEM numbers it stored, and the caller shows those.
    it("returns the gain and loss the server stored for a track without elevation", async () => {
        const log = new SummitLog("2024-01-01", { elevation_gain: 0, elevation_loss: 0 });
        log._gpx = new Blob(["<gpx/>"], { type: "application/gpx+xml" });
        const request = vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
            const path = new URL(String(input), "https://wanderer.test").pathname;
            expect(path).toBe("/api/v1/summit-log/form");
            expect(options?.method).toBe("PUT");
            const form = options!.body as FormData;
            expect(form.get("elevation_gain")).toBe("0");
            expect(form.get("elevation_loss")).toBe("0");
            expect(form.get("gpx")).toBeInstanceOf(Blob);
            return Response.json({ ...log, id: "createdlog00001", elevation_gain: 1017, elevation_loss: 2380 });
        });

        const result = await summit_logs_create(log, request, user);

        expect(request).toHaveBeenCalledOnce();
        expect(result.elevation_gain).toBe(1017);
        expect(result.elevation_loss).toBe(2380);
    });
});
