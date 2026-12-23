import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block, ViewerBlock } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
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
const block: ViewerBlock = { id: "bbbbbbbbbbbbbbb", created: "2026-12-01 10:00:00.000Z" };
// What the block action answers with.
const made = { ...block, blocker: "ccccccccccccccc", blocked: AUTHOR } as Block;

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
});

function mountGate(blockForTrail: ViewerBlock | null) {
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
            "track",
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

    describe("a block made on the page", () => {
        it("shows the notice at once, without a request, and focuses its heading", async () => {
            const { target, api } = mountGate(null);

            await expect(api.onblocked!(made)).resolves.toBe(true);
            await settle();

            expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
            expect(record(target)).toBeNull();
            expect(trails_show).not.toHaveBeenCalled();
            expect(document.activeElement).toBe(target.querySelector("[data-blocked-notice] h2"));
        });

        it("ignores a block on somebody else", async () => {
            const { target, api } = mountGate(null);
            const unrelated = { ...made, blocked: "zzzzzzzzzzzzzzz" } as Block;

            await expect(api.onblocked!(unrelated)).resolves.toBe(false);
            await settle();

            expect(target.querySelector("[data-blocked-notice]")).toBeNull();
            expect(record(target)?.dataset.trail).toBe("filtered");
        });

        it("unblocks exactly that block and shows the trail again", async () => {
            const { target, api } = mountGate(null);
            await api.onblocked!(made);
            await settle();

            button(target, "Unblock user").click();
            await settle();

            expect(unblockUser).toHaveBeenCalledExactlyOnceWith(block, "author@remote.example");
            expect(focusUnblockedRecord).toHaveBeenCalledOnce();
            expect(target.querySelector("[data-blocked-notice]")).toBeNull();
            expect(record(target)?.dataset.trail).toBe("filtered");
        });

        it("keeps the notice when the unblock fails", async () => {
            vi.mocked(unblockUser).mockRejectedValueOnce(new Error("boom"));
            const { target, api } = mountGate(null);
            await api.onblocked!(made);
            await settle();

            button(target, "Unblock user").click();
            await settle();

            expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
            expect(show_toast).toHaveBeenCalledOnce();
            expect(focusUnblockedRecord).not.toHaveBeenCalled();
        });

        it("reveals the trail with the author's id", async () => {
            vi.mocked(trails_show).mockResolvedValue(revealed);
            const { target, api } = mountGate(null);
            await api.onblocked!(made);
            await settle();

            button(target, "Show anyway").click();
            await settle();

            expect(trails_show).toHaveBeenCalledExactlyOnceWith(
                filtered.id,
                "author@remote.example",
                "token",
                "track",
                expect.any(Function),
                { showBlocked: AUTHOR },
            );
            expect(record(target)?.dataset.trail).toBe("revealed");
            expect(record(target)?.dataset.showBlocked).toBe(AUTHOR);
        });

        it("keeps the notice and shows the error when the reveal fails", async () => {
            vi.mocked(trails_show).mockRejectedValue(new Error("not found"));
            const { target, api } = mountGate(null);
            await api.onblocked!(made);
            await settle();

            button(target, "Show anyway").click();
            await settle();

            expect(record(target)).toBeNull();
            expect(target.querySelector("[data-blocked-notice]")).not.toBeNull();
            expect(show_toast).toHaveBeenCalledOnce();
            expect(vi.mocked(show_toast).mock.calls[0][0]).toMatchObject({ type: "error" });
        });

        it("is dropped by a change to another trail", async () => {
            const { target, api } = mountGate(null);
            await api.onblocked!(made);
            await settle();

            api.set(other, null);
            await settle();
            expect(target.querySelector("[data-blocked-notice]")).toBeNull();
            expect(record(target)?.dataset.trail).toBe("other");

            api.set(filtered, null);
            await settle();
            expect(target.querySelector("[data-blocked-notice]")).toBeNull();
            expect(record(target)?.dataset.trail).toBe("filtered");
        });
    });

    it("hands the children the unblock of the bar above revealed content", async () => {
        vi.mocked(trails_show).mockResolvedValue(revealed);
        const { target, api } = mountGate(block);
        button(target, "Show anyway").click();
        await settle();

        await api.onunblock!();

        expect(unblockUser).toHaveBeenCalledExactlyOnceWith(block, "author@remote.example");
        expect(focusUnblockedRecord).toHaveBeenCalledOnce();
    });
});
