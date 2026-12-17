import type { RequestEvent } from "@sveltejs/kit";
import { describe, expect, it, vi } from "vitest";

vi.mock("$app/env/private", () => ({ ORIGIN: "https://wanderer.test" }));

import { GET } from "./+server";

const activeActor = {
    id: "actor0000000001",
    username: "Demo Name",
    preferred_username: "demo",
    domain: "wanderer.test",
    summary: "I walk a lot",
    icon: "https://wanderer.test/face.jpg",
    published: "2025-05-05T15:07:59.943Z",
    follower_count: 3,
    following_count: 4,
    iri: "https://wanderer.test/api/v1/activitypub/user/demo",
    inbox: "https://wanderer.test/api/v1/activitypub/user/demo/inbox",
    is_local: true,
    actor_type: "person",
    public_key: "PEM",
    last_fetched: "2026-12-01 10:00:00.000Z",
    user: "user0000000001",
    expand: { user: { id: "user0000000001", bio: "I walk a lot", avatar: "face.jpg" } },
};

// What the backend serves for a suspended account.
const suspendedActor = {
    ...activeActor,
    username: "demo",
    summary: "",
    icon: "",
    suspended: true,
    expand: { user: { id: "user0000000001", bio: "", avatar: "" } },
};

async function profileOf(actor: Record<string, unknown>) {
    const event = {
        params: { handle: "@demo@wanderer.test" },
        locals: { user: null, pb: { send: vi.fn(async () => ({ actor })) } },
        fetch,
    } as unknown as RequestEvent;
    const response = await GET(event);
    expect(response.status).toBe(200);
    return response.json();
}

describe("profile of a suspended account", () => {
    it("carries the marker, no bio or icon, and zero counts", async () => {
        const body = await profileOf(suspendedActor);

        expect(body.profile).toEqual({
            id: activeActor.id,
            username: "demo",
            preferredUsername: "demo",
            acct: "@demo@wanderer.test",
            createdAt: "",
            bio: "",
            uri: activeActor.iri,
            followers: 0,
            following: 0,
            icon: "",
            suspended: true,
        });
    });

    it("keeps nothing of the stored account in the actor", async () => {
        const body = await profileOf({ ...suspendedActor, username: "Real Name", summary: "secret bio" });

        expect(body.actor).toMatchObject({ id: activeActor.id, preferred_username: "demo", username: "demo", suspended: true });
        for (const key of ["summary", "icon", "published", "follower_count", "following_count", "user", "expand", "public_key"]) {
            expect(body.actor[key] ?? "", key).toBeFalsy();
        }
        expect(JSON.stringify(body)).not.toContain("Real Name");
        expect(JSON.stringify(body)).not.toContain("secret bio");
    });
});

describe("profile of an active account", () => {
    it("has no suspended key and keeps what it had", async () => {
        const body = await profileOf(activeActor);

        expect(body.profile).toEqual({
            id: activeActor.id,
            username: "Demo Name",
            preferredUsername: "demo",
            acct: "@demo@wanderer.test",
            createdAt: activeActor.published,
            bio: "I walk a lot",
            uri: activeActor.iri,
            followers: 3,
            following: 4,
            icon: activeActor.icon,
        });
        expect("suspended" in body.profile).toBe(false);
        expect(body.actor).toEqual(activeActor);
    });
});
