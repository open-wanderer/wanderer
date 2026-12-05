import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { PATCH } from "./+server.ts";

const trail = "trail0000000001";
const actor = "actor0000000001";
const photo = "photo0000000001";

function thumbnailEvent(body: string, id = trail, user: { actor?: string } | null = { actor }) {
    const send = vi.fn().mockResolvedValue({ acknowledged: true });
    const fetch = vi.fn();
    const request = new Request(`https://a.example/api/v1/trail/${id}/thumbnail`, { method: "PATCH", body });
    const event = { params: { id }, request, fetch, locals: { user, pb: { send } } } as unknown as RequestEvent;
    return { event, send, fetch };
}

describe("trail thumbnail selection", () => {
    it.each([
        [{ asset: photo, ignored: true }, { asset: photo }],
        [{ asset: null }, { asset: null }],
        [{}, {}],
    ])("forwards %j as one atomic request", async (body, expected) => {
        const { event, send, fetch } = thumbnailEvent(JSON.stringify(body));
        const response = await PATCH(event);
        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ acknowledged: true });
        expect(send).toHaveBeenCalledExactlyOnceWith(`/trail/${trail}/thumbnail`, {
            method: "PATCH",
            body: expected,
            fetch,
            requestKey: null,
        });
    });

    it.each([null, {}])("rejects unauthenticated requests before processing the body", async (user) => {
        const { event, send } = thumbnailEvent("invalid JSON", trail, user);
        expect((await PATCH(event)).status).toBe(401);
        expect(send).not.toHaveBeenCalled();
    });

    it.each([
        ["malformed", trail],
        ["null", trail],
        [JSON.stringify({ asset: "invalid" }), trail],
        [JSON.stringify({ asset: 123 }), trail],
        [JSON.stringify({ asset: photo }), "invalid"],
    ])("validates body %s and id %s before proxying", async (body, id) => {
        const { event, send } = thumbnailEvent(body, id);
        expect((await PATCH(event)).status).toBe(400);
        expect(send).not.toHaveBeenCalled();
    });

    it.each([
        [400, "Asset is not linked to trail"],
        [401, "Unauthorized"],
        [403, "Insufficient permissions for trail"],
        [404, "The requested resource wasn't found."],
    ])("preserves backend status %d", async (status, message) => {
        const { event, send } = thumbnailEvent(JSON.stringify({ asset: photo }));
        send.mockRejectedValue(new ClientResponseError({ status, response: { message }, originalError: {} }));
        const response = await PATCH(event);
        expect(response.status).toBe(status);
        expect(await response.json()).toMatchObject({ message });
        expect(send).toHaveBeenCalledTimes(1);
    });
});
