import { refreshAll } from "$app/navigation";
import { afterEach, describe, expect, it, vi } from "vitest";
import { focusUnblockedRecord, showBlockedNotice } from "./block_util";

vi.mock("$app/navigation", () => ({ refreshAll: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_delete: vi.fn(), blocks_for: vi.fn() }));

afterEach(() => {
    document.body.replaceChildren();
    vi.clearAllMocks();
});

describe("focusUnblockedRecord", () => {
    it("focuses the title of the record", async () => {
        document.body.innerHTML = '<main tabindex="-1"><h4 data-record-title tabindex="-1">Trail</h4></main>';

        await focusUnblockedRecord();

        expect(document.activeElement).toBe(document.querySelector("h4"));
    });

    it("falls back to the main region when the title cannot take focus", async () => {
        document.body.innerHTML = '<main tabindex="-1"><h4 data-record-title>Trail</h4></main>';

        await focusUnblockedRecord();

        expect(document.activeElement).toBe(document.querySelector("main"));
    });
});

describe("showBlockedNotice", () => {
    it("refreshes first and focuses the heading of the notice that the refresh brought", async () => {
        vi.mocked(refreshAll).mockImplementationOnce(async () => {
            document.body.innerHTML = '<section data-blocked-notice><h2 tabindex="-1">You blocked this user</h2></section>';
        });

        await showBlockedNotice();

        expect(refreshAll).toHaveBeenCalledTimes(1);
        expect(document.activeElement).toBe(document.querySelector("[data-blocked-notice] h2"));
    });

    it("leaves focus alone when the page shows no notice", async () => {
        document.body.innerHTML = "<button>Stay</button>";
        document.querySelector("button")!.focus();

        await showBlockedNotice();

        expect(document.activeElement).toBe(document.querySelector("button"));
    });
});
