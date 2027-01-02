import { afterEach, describe, expect, it, vi } from "vitest";
import { list, lists_show } from "./list_store";

const listId = "listabcde123456";

afterEach(() => vi.restoreAllMocks());

describe("lists_show track previews", () => {
    it("never publishes a cancelled list", async () => {
        const publish = vi.spyOn(list, "set");
        const controller = new AbortController();
        const f = vi.fn(async (_url: RequestInfo | URL, _config?: RequestInit) => {
            controller.abort();
            return Response.json({ id: listId });
        });
        await expect(lists_show(listId, undefined, f, controller.signal)).rejects.toMatchObject({ name: "AbortError" });
        expect(publish).not.toHaveBeenCalled();
        expect(f.mock.calls[0][1]?.signal).toBe(controller.signal);
    });

    it.each([0, 1, 250, 1000])("keeps all %i members without any track or file requests", async count => {
        const trails = Array.from({ length: count }, (_, i) => ({
            id: `trail-${i}`, gpx: "a.gpx", polyline: "???_ibE", min_lon: 0, max_lon: 1,
            expand: { author: { preferred_username: "tester" } },
        }));
        const response = { id: listId, expand: { trails } };
        const f = vi.fn(async (_url: RequestInfo | URL) => Response.json(response));
        expect(await lists_show(listId, "tester", f)).toEqual(response);
        expect(f).toHaveBeenCalledTimes(1);
        expect(String(f.mock.calls[0][0])).toContain(`/api/v1/list/${listId}?`);
        expect(String(f.mock.calls[0][0])).toContain("handle=tester");
    });
});
