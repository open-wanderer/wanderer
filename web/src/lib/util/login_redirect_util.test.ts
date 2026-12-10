import { describe, expect, it } from "vitest";
import { loginRedirectTarget } from "./login_redirect_util";

const origin = "https://wanderer.example";

describe("loginRedirectTarget", () => {
    it.each([
        ["/trail/view/@user/abc", `${origin}/trail/view/@user/abc`],
        ["/map?q=lake#top", `${origin}/map?q=lake#top`],
        [`${origin}/settings`, `${origin}/settings`],
    ])("follows the local page %s", (target, expected) => {
        expect(loginRedirectTarget(target, origin)).toBe(expected);
    });

    it.each([
        null,
        "",
        "javascript:alert(document.cookie)",
        "JavaScript:alert(1)",
        " javascript:alert(1)",
        "java\tscript:alert(1)",
        "data:text/html,<script>alert(1)</script>",
        `blob:${origin}/5f1c`,
        "https://evil.example/",
        "//evil.example",
        "/\\evil.example",
        `${origin}.evil.example/`,
        `${origin}@evil.example/`,
        "http://wanderer.example/",
        "http://",
    ])("falls back to the home page for %j", (target) => {
        expect(loginRedirectTarget(target, origin)).toBe("/");
    });
});
