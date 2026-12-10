import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { focusUnblockedRecord, unblockUser } from "#lib/util/block_util.ts";
import Harness, { type TrailBlockGateHarnessApi } from "./trail_block_gate_harness.svelte";

vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_show: vi.fn() }));
vi.mock("#lib/util/block_util.ts", () => ({
    unblockUser: vi.fn(() => Promise.resolve()),
    focusUnblockedRecord: vi.fn(() => Promise.resolve()),
}));

const AUTHOR = "aaaaaaaaaaaaaaa";
const mounted: ReturnType<typeof mount>[] = [];

const filtered = { id: "ttttttttttttttt", name: "filtered", author: AUTHOR } as Trail;
const revealed = { id: "ttttttttttttttt", name: "revealed", author: AUTHOR } as Trail;
const other = { id: "uuuuuuuuuuuuuuu", name: "other", author: AUTHOR } as Trail;
const block = { id: "bbbbbbbbbbbbbbb", blocker: "ccccccccccccccc", blocked: AUTHOR } as Block;

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
});

function mountGate(blockForTrail: Block | null) {
    const target = document.createElement("div");
    document.body.append(target);
    const api = {} as TrailBlockGateHarnessApi;
    mounted.push(mount(Harness, { target, props: { api, trail: filtered, block: blockForTrail } }));
    flushSync();
    return { target, api };
}

const record = (target: HTMLElement) => target.querySelector<HTMLElement>('[data-testid="record"]');

function button(target: HTMLElement, name: string) {
    const found = [...target.querySelectorAll<HTMLButtonElement>("button")].find(
        (candidate) => candidate.textContent?.trim() === name,
    );
    if (!found) throw new Error(`no button named ${name}`);
    return found;
}

async function settle() {
    await tick();
    await tick();
}

describe("TrailBlockGate", () => {
    it("mounts the content straight away when the author is not blocked", () => {
        const { target } = mountGate(null);

        expect(record(target)?.dataset.trail).toBe("filtered");
        expect(record(target)?.dataset.showBlocked).toBe("");
        expect(target.querySelector("[data-blocked-notice]")).toBeNull();
        expect(trails_show).not.toHaveBeenCalled();
    });

    it("shows the notice for a blocked author and mounts nothing of the trail", () => {
        const { target } = mountGate(block);

        expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
        expect(target.textContent).toContain("author@remote.example");
        expect(record(target)).toBeNull();
        expect(trails_show).not.toHaveBeenCalled();
    });

    it("reveals the trail fetched for the blocked author and passes that author on", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const { target } = mountGate(block);

        button(target, "Show anyway").click();
        await settle();

        expect(trails_show).toHaveBeenCalledExactlyOnceWith(
            filtered.id,
            "author@remote.example",
            "token",
            true,
            expect.any(Function),
            { showBlocked: AUTHOR },
        );
        expect(record(target)?.dataset.trail).toBe("revealed");
        expect(record(target)?.dataset.showBlocked).toBe(AUTHOR);
    });

    it("hides the trail again and drops the reveal", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const { target } = mountGate(block);
        button(target, "Show anyway").click();
        await settle();

        button(target, "Hide content again").click();
        await settle();

        expect(record(target)).toBeNull();
        expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
    });

    it("starts from the notice after a navigation to another trail", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const { target, api } = mountGate(block);
        button(target, "Show anyway").click();
        await settle();
        expect(record(target)).not.toBeNull();

        api.set(other, block);
        await settle();

        expect(record(target)).toBeNull();
        expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
    });

    it("starts from the notice after a reload of the page data", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const first = mountGate(block);
        button(first.target, "Show anyway").click();
        await settle();
        expect(record(first.target)).not.toBeNull();

        // A refresh remounts the page, and the reveal lives only in the component.
        await unmount(mounted.pop()!);
        const second = mountGate(block);

        expect(record(second.target)).toBeNull();
        expect(second.target.querySelector("[data-blocked-notice]")).not.toBeNull();
    });

    it("shows the unfiltered trail and no notice after an unblock, and a new block starts from the notice", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const { target, api } = mountGate(block);
        button(target, "Show anyway").click();
        await settle();

        api.set(filtered, null);
        await settle();
        expect(target.querySelector("[data-blocked-notice]")).toBeNull();
        expect(record(target)?.dataset.trail).toBe("filtered");
        expect(record(target)?.dataset.showBlocked).toBe("");

        api.set(filtered, block);
        await settle();
        expect(record(target)).toBeNull();
        expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
    });

    it("unblocks through the shared helper", async () => {
        const { target } = mountGate(block);

        button(target, "Unblock user").click();
        await settle();

        expect(unblockUser).toHaveBeenCalledExactlyOnceWith(block, "author@remote.example");
        expect(focusUnblockedRecord).toHaveBeenCalledOnce();
    });

    it("leaves the focus alone when the unblock fails", async () => {
        vi.mocked(unblockUser).mockRejectedValueOnce(new Error("boom"));
        const { target } = mountGate(block);

        button(target, "Unblock user").click();
        await settle();

        expect(focusUnblockedRecord).not.toHaveBeenCalled();
    });
});
