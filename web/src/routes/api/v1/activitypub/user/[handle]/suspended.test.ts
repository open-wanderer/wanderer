import type { RequestEvent } from "@sveltejs/kit";
import PocketBase, { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("$app/env/private", () => ({ ORIGIN: "https://trails.example.com" }));

import { GET as getActivity } from "../../activity/[id]/+server";
import { GET as getUser } from "./+server";
import { GET as getFollowers } from "./followers/+server";
import { GET as getFollowing } from "./following/+server";
import { GET as getOutbox } from "./outbox/+server";

// The dot directory is outside the type-checked sources, so the route is loaded at run time.
const webfingerRoute = "../../../../../.well-known/webfinger/+server.ts";

const ORIGIN = "https://trails.example.com";
const ACTOR_IRI = `${ORIGIN}/api/v1/activitypub/user/demo`;

// A real client only to bind parameters; no request is ever made.
const realPb = new PocketBase("http://127.0.0.1:9");

const notFound = () =>
    new ClientResponseError({
        status: 404,
        response: { status: 404, message: "not found", data: {} },
    });

const storedActor = {
    id: "actor1",
    iri: ACTOR_IRI,
    user: "user1",
    username: "Demo Name",
    preferred_username: "demo",
    public_key: "PEM-1",
};

const storedUser = {
    id: "user1",
    bio: "I walk a lot",
    avatar: "face.jpg",
    created: "2025-05-05T15:07:59.943Z",
};

// What the backend serves for a suspended account: the handle in place of the
// name, no bio and no picture, and the marker.
const suspendedActor = { ...storedActor, username: "demo", summary: "", icon: "", suspended: true };
const suspendedUser = { ...storedUser, bio: "", avatar: "" };

type Stored = { actor?: Record<string, unknown>; user?: Record<string, unknown> };

function makeEvent(handle: string, suffix: string, stored: Stored) {
    const getList = vi.fn(async () => ({ items: [], totalItems: 0, page: 1, perPage: 10, totalPages: 0 }));
    const getFirstListItem = vi.fn(async () => {
        if (!stored.actor) throw notFound();
        return stored.actor;
    });
    const getOne = vi.fn(async () => {
        if (!stored.user) throw notFound();
        return stored.user;
    });
    const collection = vi.fn((name: string) => {
        switch (name) {
            case "activitypub_actors":
                return { getFirstListItem };
            case "users_anonymous":
                return { getOne };
            default:
                return { getList };
        }
    });
    const event = {
        params: { handle },
        url: new URL(`${ORIGIN}/api/v1/activitypub/user/${handle}${suffix}`),
        locals: {
            pb: {
                filter: (raw: string, params?: Record<string, unknown>) => realPb.filter(raw, params),
                collection,
            },
        },
    } as unknown as RequestEvent;
    return { event, collection, getList };
}

const coded403 = {
    status: 403,
    message: "This content is not available.",
    data: { content: { code: "suspended", message: "This content is not available." } },
};

const activeDocument = {
    "@context": ["https://www.w3.org/ns/activitystreams", "https://w3id.org/security/v1"],
    id: ACTOR_IRI,
    type: "Person",
    inbox: `${ACTOR_IRI}/inbox`,
    outbox: `${ACTOR_IRI}/outbox`,
    summary: "I walk a lot",
    name: "Demo Name",
    preferredUsername: "demo",
    followers: `${ACTOR_IRI}/followers`,
    following: `${ACTOR_IRI}/following`,
    manuallyApprovesFollowers: false,
    url: `${ORIGIN}/profile/@demo`,
    published: "2025-05-05T15:07:59.943Z",
    icon: { type: "Image", url: `${ORIGIN}/api/v1/files/users/user1/face.jpg` },
    publicKey: { id: `${ACTOR_IRI}#main-key`, owner: ACTOR_IRI, publicKeyPem: "PEM-1" },
};

const suspendedDocument = {
    "@context": [
        "https://www.w3.org/ns/activitystreams",
        "https://w3id.org/security/v1",
        { toot: "http://joinmastodon.org/ns#", suspended: "toot:suspended" },
    ],
    id: ACTOR_IRI,
    type: "Person",
    inbox: `${ACTOR_IRI}/inbox`,
    outbox: `${ACTOR_IRI}/outbox`,
    preferredUsername: "demo",
    followers: `${ACTOR_IRI}/followers`,
    following: `${ACTOR_IRI}/following`,
    manuallyApprovesFollowers: false,
    url: `${ORIGIN}/profile/@demo`,
    published: "2025-05-05T15:07:59.943Z",
    suspended: true,
    publicKey: { id: `${ACTOR_IRI}#main-key`, owner: ACTOR_IRI, publicKeyPem: "PEM-1" },
};

describe("document of a suspended account", () => {
    beforeEach(() => vi.clearAllMocks());

    it("is served as 200 with the marker and without name, bio and picture", async () => {
        const { event } = makeEvent("demo", "", { actor: suspendedActor, user: suspendedUser });

        const response = await getUser(event);

        expect(response.status).toBe(200);
        expect(response.headers.get("Content-Type")).toBe("application/activity+json");
        expect(await response.json()).toEqual(suspendedDocument);
    });

    it("keeps the public key, inbox and preferred username of the active document", async () => {
        const active = await (await getUser(makeEvent("demo", "", { actor: storedActor, user: storedUser }).event)).json();
        const suspended = await (await getUser(makeEvent("demo", "", { actor: suspendedActor, user: suspendedUser }).event)).json();

        for (const key of ["id", "type", "inbox", "outbox", "preferredUsername", "followers", "following", "manuallyApprovesFollowers", "url", "published", "publicKey"]) {
            expect(suspended[key], key).toEqual(active[key]);
        }
        expect(Object.keys(active).filter((key) => !(key in suspended)).sort()).toEqual(["icon", "name", "summary"]);
        expect(Object.keys(suspended).filter((key) => !(key in active)).sort()).toEqual(["suspended"]);
    });

    it("serves the document of an active account as it always did", async () => {
        const { event } = makeEvent("demo", "", { actor: storedActor, user: storedUser });

        const response = await getUser(event);

        expect(response.status).toBe(200);
        expect(await response.text()).toBe(JSON.stringify(activeDocument));
    });

    it("serves an active account without a picture with an icon that has no address", async () => {
        const { event } = makeEvent("demo", "", { actor: storedActor, user: { ...storedUser, avatar: "" } });

        const document = await (await getUser(event)).json();

        expect(document.icon).toEqual({ type: "Image" });
        expect(document.suspended).toBeUndefined();
    });

    it("does not mark an account whose marker is false", async () => {
        const { event } = makeEvent("demo", "", { actor: { ...storedActor, suspended: false }, user: storedUser });

        expect(await (await getUser(event)).json()).toEqual(activeDocument);
    });
});

describe.each([
    { name: "followers", suffix: "/followers", get: getFollowers },
    { name: "following", suffix: "/following", get: getFollowing },
    { name: "outbox", suffix: "/outbox", get: getOutbox },
])("$name of a suspended account", ({ suffix, get }) => {
    beforeEach(() => vi.clearAllMocks());

    it.each(["", "?page=1", "?page=3"])("answers 403 with the code for %j, never 404 or 410", async (query) => {
        const { event, getList } = makeEvent("demo", suffix + query, { actor: suspendedActor });

        const response = await get(event);

        expect(response.status).toBe(403);
        expect(response.status).not.toBe(404);
        expect(response.status).not.toBe(410);
        expect(await response.json()).toEqual(coded403);
        expect(getList).not.toHaveBeenCalled();
    });

    it("answers 404 for an unknown handle", async () => {
        const { event } = makeEvent("nobody", suffix, {});

        expect((await get(event)).status).toBe(404);
    });

    it("answers 200 for an active account", async () => {
        const { event, getList } = makeEvent("demo", suffix, { actor: storedActor });

        const response = await get(event);

        expect(response.status).toBe(200);
        expect(getList).toHaveBeenCalled();
    });
});

describe("activity of a suspended account", () => {
    function activityEvent(actor?: Record<string, unknown>) {
        const getOne = vi.fn(async () => ({
            id: "act1aaaaaaaaaaa",
            iri: `${ORIGIN}/api/v1/activitypub/activity/act1aaaaaaaaaaa`,
            type: "Update",
            actor: ACTOR_IRI,
            to: [],
            cc: [],
            published: "2026-12-16T10:00:00.000Z",
            object: ACTOR_IRI,
        }));
        const getFirstListItem = vi.fn(async (_filter: string) => {
            if (!actor) throw notFound();
            return actor;
        });
        const collection = vi.fn((name: string) => (name === "activitypub_actors" ? { getFirstListItem } : { getOne }));
        return {
            event: {
                params: { id: "act1aaaaaaaaaaa" },
                url: new URL(`${ORIGIN}/api/v1/activitypub/activity/act1aaaaaaaaaaa`),
                locals: {
                    pb: {
                        filter: (raw: string, params?: Record<string, unknown>) => realPb.filter(raw, params),
                        collection,
                    },
                },
            } as unknown as RequestEvent,
            getFirstListItem,
        };
    }

    beforeEach(() => vi.clearAllMocks());

    it("answers 403 with the code, never 404 or 410", async () => {
        const { event, getFirstListItem } = activityEvent(suspendedActor);

        const response = await getActivity(event);

        expect(response.status).toBe(403);
        expect(await response.json()).toEqual(coded403);
        expect(getFirstListItem).toHaveBeenCalledWith(`iri="${ACTOR_IRI}"`);
    });

    it("is served as before for an active actor", async () => {
        const { event } = activityEvent(storedActor);

        const response = await getActivity(event);

        expect(response.status).toBe(200);
        expect((await response.json()).id).toBe(`${ORIGIN}/api/v1/activitypub/activity/act1aaaaaaaaaaa`);
    });

    it("is served as before when no such actor is stored", async () => {
        const { event } = activityEvent(undefined);

        expect((await getActivity(event)).status).toBe(200);
    });
});

describe("webfinger of a suspended account", () => {
    it("answers 200 with the links of the account", async () => {
        const getFirstListItem = vi.fn(async () => suspendedActor);
        const event = {
            url: new URL(`${ORIGIN}/.well-known/webfinger?resource=acct:demo@trails.example.com`),
            locals: { pb: { collection: () => ({ getFirstListItem }) } },
        } as unknown as RequestEvent;

        const { GET: getWebfinger } = await import(/* @vite-ignore */ webfingerRoute);
        const response = await getWebfinger(event);

        expect(response.status).toBe(200);
        const body = await response.json();
        expect(body.links[0]).toEqual({ rel: "self", type: "application/activity+json", href: ACTOR_IRI });
    });
});
