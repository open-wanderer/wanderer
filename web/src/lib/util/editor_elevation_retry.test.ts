import { SummitLog } from "#lib/models/summit_log.ts";
import { Tag } from "#lib/models/tag.ts";
import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { trails_create, trails_update } from "#lib/stores/trail_store.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { formAfterRefusedSave, isElevationSaveError, recoverFromRefusedSave } from "./editor_elevation";

// A Save the terrain step refuses has already written waypoints, summit logs and tags, because
// trails_update writes them before the trail request. A retry must send only the trail request.

const trailId = "trail0000000001";
const actor = "actor0000000001";

interface Recorded {
    method: string;
    path: string;
    body: BodyInit | null | undefined;
}

function stubServer(answer: (request: Recorded) => Response | undefined): Recorded[] {
    const requests: Recorded[] = [];
    vi.stubGlobal(
        "fetch",
        vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
            const request: Recorded = {
                method: options?.method ?? "GET",
                path: new URL(String(input), "https://wanderer.test").pathname,
                body: options?.body,
            };
            requests.push(request);
            const response = answer(request);
            if (!response) {
                throw new Error(`unexpected request ${request.method} ${request.path}`);
            }
            return response;
        }),
    );
    return requests;
}

function refused(status: number, message: string): Response {
    return Response.json({ message, detail: {} }, { status });
}

function summary(requests: Recorded[]): string[] {
    return requests.map((r) => `${r.method} ${r.path}`);
}

const trailPath = `/api/v1/trail/form/${trailId}`;

function isTrailPost(request: Recorded): boolean {
    return request.method === "POST" && request.path === trailPath;
}

function formOf(request: Recorded): FormData {
    return request.body as FormData;
}

beforeEach(() => {
    currentUser.set({ id: "user00000000001", actor } as never);
});

afterEach(() => {
    vi.unstubAllGlobals();
    currentUser.set(null);
});

function storedTrail(parts: { waypoints?: Waypoint[]; summit_logs?: SummitLog[]; tags?: Tag[] } = {}): Trail {
    return new Trail("Trail", {
        id: trailId,
        elevation_gain: 100,
        elevation_loss: 90,
        ...parts,
    });
}

function editedForm(parts: { waypoints?: Waypoint[]; summit_logs?: SummitLog[]; tags?: Tag[] } = {}): Trail {
    return new Trail("Trail", {
        id: trailId,
        elevation_gain: 700,
        elevation_loss: 650,
        ...parts,
    });
}

describe("a Save refused by the terrain step, then saved again", () => {
    it("writes the waypoint of the refused save once and sends only the trail on the retry", async () => {
        const waypoint = new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" });
        const baseline = storedTrail();
        const form = editedForm({ waypoints: [waypoint] });

        let refuse = true;
        const requests = stubServer((request) => {
            if (request.method === "PUT" && request.path === "/api/v1/waypoint") {
                return Response.json({ ...JSON.parse(request.body as string), author: actor });
            }
            if (isTrailPost(request)) {
                return refuse ? refused(503, "server_busy") : Response.json({ ...form, id: trailId });
            }
            return undefined;
        });

        let error: unknown;
        try {
            await trails_update(baseline, form, [], null, undefined, "dem");
        } catch (e) {
            error = e;
        }

        expect(error).toBeInstanceOf(APIError);
        expect(isElevationSaveError(error)).toBe(true);
        expect(summary(requests)).toEqual(["PUT /api/v1/waypoint", `POST ${trailPath}`]);

        // The page reloads the stored trail, which now lists the waypoint, and merges it in.
        // The server's record differs from the form's in fields the server sets (the author), so
        // a form that kept its own copy would be sent again as a changed waypoint.
        const reloaded = storedTrail({
            waypoints: [
                Object.assign(new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut", trail: trailId }), {
                    author: actor,
                }),
            ],
        });
        const mergedForm = formAfterRefusedSave(form, reloaded);
        requests.length = 0;
        refuse = false;

        await trails_update(reloaded, mergedForm, [], null, undefined, "dem");

        expect(summary(requests)).toEqual([`POST ${trailPath}`]);
        const sent = formOf(requests[0]);
        expect(sent.get("elevation_source")).toBe("dem");
        expect(sent.get("elevation_gain")).toBe("700");
        expect(sent.get("elevation_loss")).toBe("650");
    });
});

describe("the retry after other kinds of related changes", () => {
    it("deletes a removed waypoint and updates a changed summit log once", async () => {
        const storedWaypoint = new Waypoint(47, 11, { id: "wpstored0000001", name: "Old hut", trail: trailId });
        const storedLog = new SummitLog("2026-01-01", { id: "logstored00001", text: "before" });
        const baseline = storedTrail({ waypoints: [storedWaypoint], summit_logs: [storedLog] });
        const changedLog = new SummitLog("2026-01-01", { id: "logstored00001", text: "after" });
        const form = editedForm({ waypoints: [], summit_logs: [changedLog] });

        let refuse = true;
        const requests = stubServer((request) => {
            if (request.method === "DELETE" && request.path === `/api/v1/waypoint/${storedWaypoint.id}`) {
                return Response.json(true);
            }
            if (request.method === "POST" && request.path === `/api/v1/summit-log/form/${storedLog.id}`) {
                return Response.json({ ...changedLog, author: actor });
            }
            if (isTrailPost(request)) {
                return refuse ? refused(503, "terrain_unavailable") : Response.json({ ...form });
            }
            return undefined;
        });

        let error: unknown;
        try {
            await trails_update(baseline, form, [], null, undefined, "dem");
        } catch (e) {
            error = e;
        }

        expect(isElevationSaveError(error)).toBe(true);
        expect(summary(requests)).toEqual([
            `DELETE /api/v1/waypoint/${storedWaypoint.id}`,
            `POST /api/v1/summit-log/form/${storedLog.id}`,
            `POST ${trailPath}`,
        ]);

        // The reload no longer lists the waypoint and lists the summit log as changed.
        const reloaded = storedTrail({
            waypoints: [],
            summit_logs: [
                Object.assign(new SummitLog("2026-01-01", { id: "logstored00001", text: "after" }), {
                    created: "2026-12-03 10:00:00.000Z",
                }),
            ],
        });
        requests.length = 0;
        refuse = false;

        await trails_update(reloaded, formAfterRefusedSave(form, reloaded), [], null, undefined, "dem");

        expect(summary(requests)).toEqual([`POST ${trailPath}`]);
    });

    it("sends the related records again when the form is not merged with the reload (control)", async () => {
        const waypoint = new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" });
        const baseline = storedTrail();
        const form = editedForm({ waypoints: [waypoint] });
        const requests = stubServer((request) => {
            if (request.method === "PUT" && request.path === "/api/v1/waypoint") {
                return Response.json({ ...JSON.parse(request.body as string), author: actor });
            }
            return isTrailPost(request) ? refused(503, "server_busy") : undefined;
        });

        await expect(trails_update(baseline, form, [], null, undefined, "dem")).rejects.toBeInstanceOf(APIError);
        await expect(trails_update(baseline, form, [], null, undefined, "dem")).rejects.toBeInstanceOf(APIError);

        expect(summary(requests).filter((r) => r === "PUT /api/v1/waypoint")).toHaveLength(2);
    });

    it("creates an added tag once and still sends it with the retry", async () => {
        const known = new Map<string, string>();
        const baseline = storedTrail();
        const form = editedForm({ tags: [new Tag("alpine")] });

        let refuse = true;
        const requests = stubServer((request) => {
            if (request.method === "POST" && request.path === "/api/v1/tag/lookup") {
                const { name } = JSON.parse(request.body as string);
                return Response.json({ items: known.has(name) ? [{ id: known.get(name), name }] : [] });
            }
            if (request.method === "PUT" && request.path === "/api/v1/tag") {
                const { name } = JSON.parse(request.body as string);
                known.set(name, "tagalpine00001");
                return Response.json({ id: "tagalpine00001", name });
            }
            if (isTrailPost(request)) {
                return refuse ? refused(503, "server_busy") : Response.json({ ...form });
            }
            return undefined;
        });

        await expect(trails_update(baseline, form, [], null, undefined, "dem")).rejects.toSatisfy(
            isElevationSaveError,
        );
        expect(summary(requests)).toEqual([
            "POST /api/v1/tag/lookup",
            "PUT /api/v1/tag",
            `POST ${trailPath}`,
        ]);

        // The reload still lists the old tags; the form keeps the user's tag change.
        const reloaded = storedTrail({ tags: [] });
        const merged = formAfterRefusedSave(form, reloaded);
        expect(merged.expand?.tags?.map((t) => t.name)).toEqual(["alpine"]);
        requests.length = 0;
        refuse = false;

        await trails_update(reloaded, merged, [], null, undefined, "dem");

        expect(summary(requests)).toEqual(["POST /api/v1/tag/lookup", `POST ${trailPath}`]);
        expect(formOf(requests[1]).getAll("tags")).toContain("tagalpine00001");
    });
});

describe("a refused create and other refusals", () => {
    it("writes no waypoint or summit log when the first save of a new trail is refused", async () => {
        const waypoint = new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" });
        const log = new SummitLog("2026-01-01", { id: "logclient00001", text: "up" });
        const form = new Trail("New", { waypoints: [waypoint], summit_logs: [log] });
        const requests: Recorded[] = [];
        const f = vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
            requests.push({
                method: options?.method ?? "GET",
                path: new URL(String(input), "https://wanderer.test").pathname,
                body: options?.body,
            });
            return refused(503, "server_busy");
        });

        let error: unknown;
        try {
            await trails_create(form, [], null, f, { id: "user00000000001", actor } as never, "dem");
        } catch (e) {
            error = e;
        }

        expect(isElevationSaveError(error)).toBe(true);
        expect(summary(requests)).toEqual(["PUT /api/v1/trail/form"]);
    });

    it("does not treat another refusal of the trail request as an elevation refusal", async () => {
        const requests = stubServer((request) =>
            isTrailPost(request) ? refused(400, "validation_gpx_malformed") : undefined,
        );

        let error: unknown;
        try {
            await trails_update(storedTrail(), editedForm(), [], null, undefined, "dem");
        } catch (e) {
            error = e;
        }

        expect(error).toBeInstanceOf(APIError);
        expect(isElevationSaveError(error)).toBe(false);
        expect(summary(requests)).toEqual([`POST ${trailPath}`]);
    });
});

describe("the reload after a refused save", () => {
    function reloadedWithWaypoint(): Trail {
        return storedTrail({
            waypoints: [
                Object.assign(new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut", trail: trailId }), {
                    author: actor,
                }),
            ],
        });
    }

    it("merges the reloaded related records into the form", async () => {
        const form = editedForm({ waypoints: [new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" })] });
        const reload = vi.fn(async () => reloadedWithWaypoint());

        const recovered = await recoverFromRefusedSave(() => form, reload, 2, 0);

        expect(recovered?.expand?.waypoints_via_trail?.[0]).toMatchObject({ author: actor });
        expect(reload).toHaveBeenCalledTimes(1);
    });

    it("tries a failed reload once more before it gives up", async () => {
        vi.spyOn(console, "error").mockImplementation(() => undefined);
        const form = editedForm();
        const reload = vi
            .fn<() => Promise<Trail>>()
            .mockRejectedValueOnce(new Error("network"))
            .mockResolvedValueOnce(reloadedWithWaypoint());

        const recovered = await recoverFromRefusedSave(() => form, reload, 2, 0);

        expect(recovered).not.toBeNull();
        expect(reload).toHaveBeenCalledTimes(2);
    });

    it("returns null when the reload keeps failing, so the editor can block the retry", async () => {
        vi.spyOn(console, "error").mockImplementation(() => undefined);
        const reload = vi.fn<() => Promise<Trail>>().mockRejectedValue(new Error("network"));

        expect(await recoverFromRefusedSave(() => editedForm(), reload, 2, 0)).toBeNull();
        expect(reload).toHaveBeenCalledTimes(2);
    });

    it("merges into the form as it is when the reload returns, not as it was when it started", async () => {
        let form = editedForm({ waypoints: [new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" })] });
        let finishReload: (reloaded: Trail) => void = () => undefined;
        const reload = vi.fn(() => new Promise<Trail>((resolve) => (finishReload = resolve)));

        const pending = recoverFromRefusedSave(() => form, reload, 2, 0);
        // The user keeps editing while the reload runs.
        form = { ...form, name: "Typed during the reload", elevation_gain: 710 } as Trail;
        finishReload(reloadedWithWaypoint());
        const recovered = await pending;

        expect(recovered?.name).toBe("Typed during the reload");
        expect(recovered?.elevation_gain).toBe(710);
        expect(recovered?.expand?.waypoints_via_trail?.[0]).toMatchObject({ author: actor });
    });

    it("waits between the two attempts of a failed reload", async () => {
        vi.useFakeTimers();
        vi.spyOn(console, "error").mockImplementation(() => undefined);
        try {
            const reload = vi
                .fn<() => Promise<Trail>>()
                .mockRejectedValueOnce(new Error("network"))
                .mockResolvedValueOnce(reloadedWithWaypoint());

            const pending = recoverFromRefusedSave(() => editedForm(), reload, 2, 500);
            await vi.advanceTimersByTimeAsync(499);
            expect(reload).toHaveBeenCalledTimes(1);
            await vi.advanceTimersByTimeAsync(1);
            expect(await pending).not.toBeNull();
            expect(reload).toHaveBeenCalledTimes(2);
        } finally {
            vi.useRealTimers();
        }
    });

    it("recovers on a later Save after a reload that failed, and the retry then sends only the trail", async () => {
        vi.spyOn(console, "error").mockImplementation(() => undefined);
        const waypoint = new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" });
        const baseline = storedTrail();
        const form = editedForm({ waypoints: [waypoint] });

        let refuse = true;
        const requests = stubServer((request) => {
            if (request.method === "PUT" && request.path === "/api/v1/waypoint") {
                return Response.json({ ...JSON.parse(request.body as string), author: actor });
            }
            if (isTrailPost(request)) {
                return refuse ? refused(503, "server_busy") : Response.json({ ...form, id: trailId });
            }
            return undefined;
        });

        await expect(trails_update(baseline, form, [], null, undefined, "dem")).rejects.toSatisfy(
            isElevationSaveError,
        );

        // The reload fails twice: the editor has no baseline and blocks the next Save.
        const down = vi.fn<() => Promise<Trail>>().mockRejectedValue(new Error("network"));
        expect(await recoverFromRefusedSave(() => form, down, 2, 0)).toBeNull();

        // The next Save does not send anything; it retries the reload, which now works.
        requests.length = 0;
        const up = vi.fn(async () => reloadedWithWaypoint());
        const recovered = await recoverFromRefusedSave(() => form, up, 2, 0);
        expect(recovered).not.toBeNull();
        expect(requests).toEqual([]);

        // The Save after that is safe: only the trail request goes out.
        refuse = false;
        await trails_update(reloadedWithWaypoint(), recovered!, [], null, undefined, "dem");
        expect(summary(requests)).toEqual([`POST ${trailPath}`]);
    });

    it("is what keeps the stale baseline away from the store: a retry on it would write the waypoint twice (control)", async () => {
        const waypoint = new Waypoint(47, 11, { id: "wpclient0000001", name: "Hut" });
        const baseline = storedTrail();
        const form = editedForm({ waypoints: [waypoint] });
        const requests = stubServer((request) => {
            if (request.method === "PUT" && request.path === "/api/v1/waypoint") {
                return Response.json({ ...JSON.parse(request.body as string), author: actor });
            }
            return isTrailPost(request) ? Response.json({ ...form, id: trailId }) : undefined;
        });

        // The refused save wrote the waypoint; the reload failed, so the baseline stayed stale.
        await trails_update(baseline, form, [], null, undefined, "dem");
        requests.length = 0;
        await trails_update(baseline, form, [], null, undefined, "dem");

        expect(summary(requests)).toContain("PUT /api/v1/waypoint");
    });
});
