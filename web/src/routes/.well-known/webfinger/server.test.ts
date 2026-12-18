import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("$app/env/private", () => ({ ORIGIN: "https://trails.example.com" }));

import { GET } from "./+server";

const ORIGIN = "https://trails.example.com";
const INSTANCE_IRI = `${ORIGIN}/api/v1/activitypub/instance`;

function notFound(): never {
    throw new ClientResponseError({
        status: 404,
        response: { status: 404, message: "not found", data: {} },
    });
}

function makeEvent(resource: string | null, getFirstListItem: ReturnType<typeof vi.fn>) {
    const collection = vi.fn(() => ({ getFirstListItem }));
    const url = new URL(`${ORIGIN}/.well-known/webfinger`);
    if (resource !== null) url.searchParams.set("resource", resource);
    const event = { url, locals: { pb: { collection } } } as unknown as RequestEvent;
    return { event, collection };
}

describe("webfinger endpoint", () => {
    beforeEach(() => {
        vi.clearAllMocks();
    });

    describe("the instance actor", () => {
        const instanceActor = vi.fn(async () => ({ iri: INSTANCE_IRI }));

        it("answers with the instance actor", async () => {
            const { event, collection } = makeEvent("acct:trails.example.com@trails.example.com", instanceActor);

            const response = await GET(event);

            expect(response.status).toBe(200);
            expect(collection).toHaveBeenCalledWith("activitypub_actors");
            expect(instanceActor).toHaveBeenCalledWith("actor_type='instance'&&is_local=true", { sort: "@rowid" });
            expect(await response.json()).toEqual({
                subject: "acct:trails.example.com@trails.example.com",
                aliases: [INSTANCE_IRI],
                links: [
                    { rel: "self", type: "application/activity+json", href: INSTANCE_IRI },
                    { rel: "http://webfinger.net/rel/profile-page", type: "text/html", href: `${ORIGIN}/` },
                ],
            });
        });

        it("ignores the case of the resource", async () => {
            const { event } = makeEvent("acct:Trails.Example.COM@TRAILS.example.com", instanceActor);

            const response = await GET(event);

            expect(response.status).toBe(200);
            const body = await response.json();
            expect(body.subject).toBe("acct:trails.example.com@trails.example.com");
            expect(body.aliases).toEqual([INSTANCE_IRI]);
        });

        it("answers 404 for the host name on another domain", async () => {
            const { event } = makeEvent("acct:trails.example.com@other.example", instanceActor);

            const response = await GET(event);

            expect(response.status).toBe(404);
        });

        it("answers 404 without an instance actor row", async () => {
            const { event } = makeEvent("acct:trails.example.com@trails.example.com", vi.fn(async () => notFound()));

            const response = await GET(event);

            expect(response.status).toBe(404);
        });
    });

    describe("users", () => {
        it("answers an acct resource with the user", async () => {
            const getFirstListItem = vi.fn(async () => ({}));
            const { event } = makeEvent("acct:Alice@trails.example.com", getFirstListItem);

            const response = await GET(event);

            expect(response.status).toBe(200);
            expect(getFirstListItem).toHaveBeenCalledWith(`iri='${ORIGIN}/api/v1/activitypub/user/alice'`);
            const body = await response.json();
            expect(body.subject).toBe("acct:Alice@trails.example.com");
            expect(body.links[0]).toEqual({
                rel: "self",
                type: "application/activity+json",
                href: `${ORIGIN}/api/v1/activitypub/user/alice`,
            });
            expect(body.links[1].href).toBe(`${ORIGIN}/profile/@alice`);
        });

        it("answers the profile page resource with the user", async () => {
            const getFirstListItem = vi.fn(async () => ({}));
            const { event } = makeEvent(`${ORIGIN}/profile/@alice`, getFirstListItem);

            const response = await GET(event);

            expect(response.status).toBe(200);
            expect(getFirstListItem).toHaveBeenCalledWith(`iri='${ORIGIN}/api/v1/activitypub/user/alice'`);
            const body = await response.json();
            expect(body.subject).toBe("@alice@trails.example.com");
            expect(body.links[1].href).toBe(`${ORIGIN}/profile/@alice`);
        });

        it("answers 404 for a user on another domain", async () => {
            const { event } = makeEvent("acct:alice@other.example", vi.fn());

            const response = await GET(event);

            expect(response.status).toBe(404);
        });
    });

    it("answers 400 without a resource", async () => {
        const { event } = makeEvent(null, vi.fn());

        await expect(GET(event)).rejects.toMatchObject({ status: 400 });
    });
});
