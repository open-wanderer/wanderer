import { afterEach, describe, expect, it, vi } from "vitest";
import { focusUnblockedRecord } from "./block_util";

vi.mock("$app/navigation", () => ({ refreshAll: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_delete: vi.fn() }));

afterEach(() => document.body.replaceChildren());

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
