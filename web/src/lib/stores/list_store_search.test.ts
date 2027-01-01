import { describe, expect, it, vi } from "vitest";
import type { ListFilter } from "#lib/models/list.ts";
import { lists_search_page } from "./list_store";

vi.mock("./trail_store", () => ({ fetchDisplayRoute: vi.fn() }));
vi.mock("./user_store", async () => {
    const { writable } = await import("svelte/store");
    return { currentUser: writable({ id: "user", actor: "owner" }) };
});

const filter: ListFilter = { q: "Alps", public: true, shared: true, sort: "created", sortOrder: "+" };
function response(id: string, page = 1, totalHits = 50) {
    return Response.json({ page, totalPages: 2, totalHits,
        hits: [{ id, name: id, author: "owner", created: 1700000000, trails: 0, shares: [] }] });
}

describe("native list search", () => {
    it("fetches only the requested viewport cards and preserves map order", async () => {
        const request = vi.fn().mockResolvedValue(Response.json({
            hits: ["last", "third"].map(id => ({ id, created: 1700000000, trails: 0 })),
        }));
        const page = await lists_search_page(filter, 2, 2, request, ["a", "b", "third", "last"]);
        expect(JSON.parse(request.mock.calls[0][1].body).options.filter).toContain('id IN ["third","last"]');
        expect(page.items.map(item => item.id)).toEqual(["third", "last"]);
        expect(page.totalPages).toBe(2);
        expect((await lists_search_page(filter, 1, 2, request, [])).items).toEqual([]);
        expect(request).toHaveBeenCalledOnce();
    });
    it("preserves explicit filters and sorting on independent result pages", async () => {
        const request = vi.fn()
            .mockResolvedValueOnce(response("first"))
            .mockResolvedValueOnce(response("second", 2));
        const selected = { ...filter, q: "Bern", author: "other", public: false, shared: false };
        await lists_search_page(selected, 1, 30, request);
        const body = JSON.parse(request.mock.calls[0][1].body);
        expect(body.q).toBe("Bern");
        expect(body.options).toMatchObject({ page: 1, hitsPerPage: 30, sort: ["created:asc"] });
        expect(body.options.filter).toContain("author = other");
        expect(body.options.filter).toContain("public = false");
        expect(body.options.filter).toContain("AND NOT shares = owner");
        expect((await lists_search_page(selected, 2, 30, request)).items.map(item => item.id)).toEqual(["second"]);
        expect(request).toHaveBeenCalledTimes(2);
        expect(JSON.parse(request.mock.calls[1][1].body).options).toMatchObject({ page: 2, hitsPerPage: 30, filter: body.options.filter });
    });

    it("detects a card that disappeared since the map search", async () => {
        const request = vi.fn().mockResolvedValue(response("first"));
        expect((await lists_search_page(filter, 1, 30, request, ["first", "deleted"])).incomplete).toBe(true);
    });

    it("reports failed searches instead of returning empty results", async () => {
        const request = vi.fn().mockResolvedValue(Response.json({ message: "Unavailable" }, { status: 503 }));
        await expect(lists_search_page(filter, 1, 30, request)).rejects.toMatchObject({ status: 503 });
    });
});
