import { Trail } from "#lib/models/trail.ts";
import type { AuthRecord } from "pocketbase";
import { afterEach, describe, expect, it, vi } from "vitest";
import { trails_create, trails_update } from "./trail_store";

// A picked file without elevation shows 0 gain/loss, the form sends them,
// and the save answers with the DEM numbers it stored. The editor sets its fields
// from what these functions return, so they must hand back the server's record.
afterEach(() => vi.unstubAllGlobals());

const user: AuthRecord = {
    id: "user00000000001", actor: "actor0000000001",
    collectionId: "users0000000001", collectionName: "users",
};

const gpx = new Blob(["<gpx/>"], { type: "application/gpx+xml" });

function flatTrail(id?: string) {
    return new Trail("Flat", { id, elevation_gain: 0, elevation_loss: 0 });
}

describe("saving a trail whose form carried 0 gain and loss", () => {
    it("trails_create returns the gain and loss the server stored", async () => {
        const trail = flatTrail();
        const request = vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
            const path = new URL(String(input), "https://wanderer.test").pathname;
            expect(path).toBe("/api/v1/trail/form");
            expect(options?.method).toBe("PUT");
            const form = options!.body as FormData;
            expect(form.get("elevation_gain")).toBe("0");
            expect(form.get("elevation_loss")).toBe("0");
            expect(form.get("gpx")).toBeInstanceOf(Blob);
            return Response.json({ ...trail, id: "createdtrail001", elevation_gain: 1017, elevation_loss: 2380 });
        });

        const result = await trails_create(trail, [], gpx, request, user);

        expect(request).toHaveBeenCalledOnce();
        expect(result.id).toBe("createdtrail001");
        expect(result.elevation_gain).toBe(1017);
        expect(result.elevation_loss).toBe(2380);
    });

    it("trails_update returns the gain and loss the server stored", async () => {
        const trail = flatTrail("createdtrail001");
        const request = vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
            const path = new URL(String(input), "https://wanderer.test").pathname;
            expect(path).toBe("/api/v1/trail/form/createdtrail001");
            expect(options?.method).toBe("POST");
            const form = options!.body as FormData;
            expect(form.get("elevation_gain")).toBe("0");
            expect(form.get("elevation_loss")).toBe("0");
            expect(form.get("gpx")).toBeInstanceOf(Blob);
            return Response.json({ ...trail, elevation_gain: 1017, elevation_loss: 2380 });
        });
        vi.stubGlobal("fetch", request);

        const result = await trails_update(flatTrail("createdtrail001"), trail, undefined, gpx);

        expect(request).toHaveBeenCalledOnce();
        expect(result.elevation_gain).toBe(1017);
        expect(result.elevation_loss).toBe(2380);
    });
});

describe("saving a trail with a staged elevation source", () => {
    function capture(path: string) {
        return vi.fn(async (input: RequestInfo | URL, _options?: RequestInit) => {
            expect(new URL(String(input), "https://wanderer.test").pathname).toBe(path);
            return Response.json({ id: "createdtrail001", name: "Flat" });
        });
    }

    function formOf(request: ReturnType<typeof capture>): FormData {
        return request.mock.calls[0][1]!.body as FormData;
    }

    it("trails_create sends elevation_source dem", async () => {
        const request = capture("/api/v1/trail/form");

        await trails_create(flatTrail(), [], gpx, request, user, "dem");

        expect(formOf(request).get("elevation_source")).toBe("dem");
    });

    it("trails_create sends no elevation_source without the argument", async () => {
        const request = capture("/api/v1/trail/form");

        await trails_create(flatTrail(), [], gpx, request, user);

        expect(formOf(request).has("elevation_source")).toBe(false);
    });

    it("trails_update sends elevation_source file", async () => {
        const request = capture("/api/v1/trail/form/createdtrail001");
        vi.stubGlobal("fetch", request);

        await trails_update(flatTrail("createdtrail001"), flatTrail("createdtrail001"), undefined, null, undefined, "file");

        expect(formOf(request).get("elevation_source")).toBe("file");
    });

    it("trails_update sends no elevation_source without the argument", async () => {
        const request = capture("/api/v1/trail/form/createdtrail001");
        vi.stubGlobal("fetch", request);

        await trails_update(flatTrail("createdtrail001"), flatTrail("createdtrail001"), undefined, gpx);

        expect(formOf(request).has("elevation_source")).toBe(false);
    });

    it("a trail field of the same name cannot shadow the staged choice", async () => {
        const request = capture("/api/v1/trail/form");
        const trail = Object.assign(flatTrail(), { elevation_source: "file" });

        await trails_create(trail, [], gpx, request, user, "dem");

        expect(formOf(request).getAll("elevation_source")).toEqual(["dem"]);
    });
});
