import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { POST } from "./+server";

const id = "settings0000001";

function updateEvent(body: unknown) {
    const url = new URL(`https://a.example/api/v1/settings/${id}`);
    const event = {
        url, params: { id },
        request: new Request(url, { method: "POST", body: JSON.stringify(body) }),
        locals: { pb: new PocketBase("https://b.example") },
    } as unknown as RequestEvent;
    const service = event.locals.pb.collection("settings");
    const update = vi.spyOn(service, "update").mockImplementation(async (_id, data) => ({ id, ...(data as object) }) as never);
    const getOne = vi.spyOn(service, "getOne");
    return { event, update, getOne };
}

const privacy = { account: "public", trails: "public", lists: "private" };

describe("POST /api/v1/settings/[id]", () => {
    it("keeps the stored nearby option when privacy arrives without it", async () => {
        const { event, update, getOne } = updateEvent({ privacy });
        getOne.mockResolvedValue({ privacy: { ...privacy, nearby: "device" } } as never);
        const response = await POST(event);
        expect(response.status).toBe(200);
        expect(getOne).toHaveBeenCalledWith(id, { fields: "privacy" });
        expect(update.mock.calls[0][1]).toEqual({ privacy: { ...privacy, nearby: "device" } });
    });

    it("leaves nearby unset when nothing is stored", async () => {
        const { event, update, getOne } = updateEvent({ privacy });
        getOne.mockResolvedValue({ privacy: null } as never);
        await POST(event);
        expect(update.mock.calls[0][1]).toEqual({ privacy });
    });

    it("takes an explicit nearby option as sent", async () => {
        const { event, update, getOne } = updateEvent({ privacy: { ...privacy, nearby: "off" } });
        await POST(event);
        expect(getOne).not.toHaveBeenCalled();
        expect(update.mock.calls[0][1]).toEqual({ privacy: { ...privacy, nearby: "off" } });
    });

    it("does not read the stored record for updates without privacy", async () => {
        const { event, update, getOne } = updateEvent({ unit: "metric" });
        await POST(event);
        expect(getOne).not.toHaveBeenCalled();
        expect(update.mock.calls[0][1]).toEqual({ unit: "metric" });
    });
});
