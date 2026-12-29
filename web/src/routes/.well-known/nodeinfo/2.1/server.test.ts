import { beforeEach, describe, expect, it, vi } from "vitest";

const publicEnv = vi.hoisted(() => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_DISABLE_SIGNUP: undefined as string | undefined,
}));

vi.mock("$app/env/public", () => publicEnv);
vi.mock("$app/env", () => ({ version: "1.2.3" }));

import { GET } from "./+server";

async function nodeInfo() {
    const fetch = vi.fn(async () =>
        Response.json({
            software: { name: "wanderer", version: "dev" },
            openRegistrations: false,
        }),
    );
    const response = await GET({ fetch } as any);
    return response.json();
}

describe("GET /.well-known/nodeinfo/2.1", () => {
    beforeEach(() => {
        publicEnv.PUBLIC_DISABLE_SIGNUP = undefined;
    });

    it("reports the web version", async () => {
        expect((await nodeInfo()).software.version).toBe("1.2.3");
    });

    it.each([
        [undefined, true],
        ["false", true],
        ["true", false],
    ])("with PUBLIC_DISABLE_SIGNUP=%s reports openRegistrations %s", async (value, expected) => {
        publicEnv.PUBLIC_DISABLE_SIGNUP = value;
        expect((await nodeInfo()).openRegistrations).toBe(expected);
    });
});
