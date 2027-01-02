import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { defaultLayout, layoutKey, readLayout, saveLayout } from "../models/trail_table";
import { TableViews } from "./trail_table_views.svelte";

const layout = (width: number) => [{ id: "name" as const, visible: true, width }, ...defaultLayout().slice(1)];
const first = {
    user: "a", id: "first", name: "Alps", revision: 1,
    layout: { version: 1, columns: layout(310) },
};
const second = { ...first, name: "B", id: "second" };
const send = vi.fn<typeof fetch>();
beforeEach(() => {
    const storage = new Map<string, string>();
    vi.stubGlobal("localStorage", { getItem: (key: string) => storage.get(key) ?? null, setItem: storage.set.bind(storage) });
    send.mockReset();
    saveLayout(layoutKey("a"), layout(202));
    localStorage.setItem("trailTableView:a", first.id);
});
afterEach(() => vi.unstubAllGlobals());

async function open() {
    const state = new TableViews("a", send);
    send.mockResolvedValueOnce(Response.json([first, second]));
    await state.start();
    return state;
}

it("offers save as for local customizations or changes to a named view", async () => {
    const state = await open();
    expect(state.canSaveAs).toBe(false);
    state.change(layout(320));
    expect(state.canSaveAs).toBe(true);
    state.change(layout(310));
    expect(state.canSaveAs).toBe(false);
    await state.select("");
    expect(state.canSaveAs).toBe(true);
    expect(state.dirty).toBe(false);
    state.change(defaultLayout());
    expect(state.canSaveAs).toBe(false);
});

it("keeps drafts in memory and remembers an explicit unnamed selection", async () => {
    const state = await open();
    expect(state.layout).toEqual(layout(310));
    state.change(layout(350));
    expect(state.dirty).toBe(true);
    expect(readLayout(layoutKey("a"))).toEqual(layout(202));
    const reload = await open();
    expect(reload.layout).toEqual(layout(310));
    await reload.select("");
    expect(reload.layout).toEqual(layout(202));
    reload.change(layout(220));
    expect((await open()).layout).toEqual(layout(220));
});

it("retains a draft on conflict and can save a new copy", async () => {
    const state = await open();
    state.change(layout(400));
    send.mockResolvedValueOnce(new Response(null, { status: 409 }));
    expect(await state.save()).toBe(false);
    expect(state.problem).toBe("conflict");
    expect(state.dirty).toBe(true);
    send.mockResolvedValueOnce(Response.json({ ...second, layout: { version: 1, columns: layout(400) } }));
    await state.create("B");
    expect(JSON.parse(String(send.mock.calls.at(-1)?.[1]?.body))).toEqual({
        name: "B", layout: { version: 1, columns: layout(400) },
    });
    expect(state.dirty).toBe(false);
});

it("keeps layout edits separate from renaming, retries reads and handles deletion", async () => {
    const state = await open();
    state.change(layout(420));
    send.mockResolvedValueOnce(Response.json({ ...first, revision: 2, name: "New" }));
    await state.rename("New");
    expect(JSON.parse(String(send.mock.calls.at(-1)?.[1]?.body)).layout).toEqual(first.layout);
    expect(state.dirty).toBe(true);
    send.mockRejectedValueOnce(Error());
    await state.select(second.id);
    expect(state.problem).toBe("load");
    expect(state.layout).toEqual(layout(420));
    send.mockResolvedValueOnce(new Response(null, { status: 404 }));
    await state.save();
    expect(state.problem).toBe("missing");
    expect(state.layout).toEqual(layout(420));
    send.mockResolvedValueOnce(Response.json([second]));
    await state.load(true);
    expect(state.layout).toEqual(layout(202));
});

it("recovers the full list after creating a view following an initial load failure", async () => {
    const state = new TableViews("a", send);
    const third = { ...second, id: "third", name: "C" };
    send.mockResolvedValueOnce(new Response(null, { status: 503 }));
    await state.start();
    expect(state.problem).toBe("load");
    send.mockResolvedValueOnce(Response.json(third))
        .mockResolvedValueOnce(Response.json([first, second, third]));
    await state.create("C");
    expect(state.views).toEqual([first, second, third]);
    expect(state.active?.id).toBe(third.id);
    expect(state.problem).toBeUndefined();
});

it("uses the local layout until a view is selected for this account", async () => {
    saveLayout(layoutKey("b"), layout(245));
    const state = new TableViews("b", send);
    send.mockResolvedValueOnce(Response.json([{ ...first, user: "b" }]));
    await state.start();
    expect(state.views).toHaveLength(1);
    expect(state.active).toBeUndefined();
    expect(state.layout).toEqual(layout(245));
});

it("reports an interrupted switch when edits arrive during the request", async () => {
    const state = await open();
    send.mockResolvedValueOnce(Response.json([first, second]));
    const pending = state.select(second.id);
    state.change(layout(385));
    await pending;
    expect(state.switchInterrupted).toBe(true);
    expect(state.active).toEqual(first);
    expect(state.layout).toEqual(layout(385));
    await state.select("");
    expect(state.switchInterrupted).toBe(false);
});

it("explicit conflict reload adopts the latest width and revision", async () => {
    const state = await open();
    state.change(layout(370));
    send.mockResolvedValueOnce(new Response(null, { status: 409 }));
    await state.save();
    send.mockResolvedValueOnce(Response.json([{ ...first, revision: 3, layout: { version: 1, columns: layout(410) } }]));
    await state.load(true);
    expect(state.active?.revision).toBe(3);
    expect(state.layout).toEqual(layout(410));
    expect(state.dirty).toBe(false);
});

it("ignores late responses after account changes and never fetches for guests", async () => {
    const old = new TableViews("a", send);
    send.mockResolvedValueOnce(Response.json([first]));
    const pending = old.start();
    old.dispose();
    const guest = new TableViews(undefined, send);
    await guest.start();
    await pending;
    expect(old.views).toEqual([]);
    expect(guest.active).toBeUndefined();
    expect(send).toHaveBeenCalledTimes(1);
    expect(send.mock.calls[0][1]?.signal?.aborted).toBe(true);
});

it("retries failed switches and saves without losing the pending layout", async () => {
    const state = await open();
    send.mockRejectedValueOnce(Error());
    await state.select(second.id);
    expect(state.active?.id).toBe(first.id);
    send.mockResolvedValueOnce(Response.json([first, second]));
    await state.retry();
    expect(state.active?.id).toBe(second.id);
    state.change(layout(420));
    send.mockRejectedValueOnce(Error());
    await state.save();
    expect(state.problem).toBe("save");
    expect(state.layout).toEqual(layout(420));
    send.mockResolvedValueOnce(Response.json({ ...second, revision: 2, layout: { version: 1, columns: layout(420) } }));
    await state.save();
    expect(state.problem).toBeUndefined();
    expect(state.dirty).toBe(false);
    send.mockResolvedValueOnce(new Response(null, { status: 204 }));
    await state.remove();
    expect(state.layout).toEqual(layout(202));
    expect(state.views).toEqual([first]);
});

it("does not overwrite edits made during initial loading or a save", async () => {
    const state = new TableViews("a", send);
    send.mockResolvedValueOnce(Response.json([first]));
    const pending = state.start();
    state.change(layout(340));
    await pending;
    expect(state.layout).toEqual(layout(340));
    send.mockResolvedValueOnce(Response.json(first));
    const save = state.create("Alps");
    state.change(layout(405));
    await save;
    expect(new Headers(send.mock.calls.at(-1)?.[1]?.headers).get("X-Expected-User")).toBe("a");
    expect(readLayout(layoutKey("a"))).toEqual(layout(340));
    expect(state.layout).toEqual(layout(405));
    expect(state.dirty).toBe(true);
});

it("keeps the active draft when the requested view disappeared", async () => {
    const state = await open();
    state.change(layout(385));
    send.mockResolvedValueOnce(Response.json([first]));
    expect(await state.select(second.id)).toBe(false);
    expect(state.problem).toBe("target");
    expect(state.active).toEqual(first);
    expect(state.layout).toEqual(layout(385));
    expect(state.views).toEqual([first]);
});

it("keeps in-memory changes when browser storage and then view creation fail", async () => {
    const state = await open();
    await state.select("");
    localStorage.setItem = () => { throw new DOMException("full", "QuotaExceededError"); };
    state.change(layout(350));
    send.mockRejectedValueOnce(Error());
    expect(await state.create("Alps")).toBe(false);
    expect(readLayout(layoutKey("a"))).toEqual(layout(202));
    expect(state.layout).toEqual(layout(350));
    send.mockResolvedValueOnce(Response.json(second));
    await state.create("Winter");
    expect(JSON.parse(String(send.mock.calls.at(-1)?.[1]?.body)).layout.columns).toEqual(layout(350));
});

it.each(["before", "during", "queued"])("protects a quota-blocked edit from another tab (%s POST)", async timing => {
    const state = await open();
    await state.select("");
    const key = layoutKey("a");
    const write = localStorage.setItem;
    localStorage.setItem = () => { throw new DOMException("full", "QuotaExceededError"); };
    state.change(layout(350));
    localStorage.setItem = write;
    const sync = () => state.syncLocal({ key, storageArea: localStorage } as StorageEvent);
    if (timing === "before") {
        saveLayout(key, layout(440));
        sync();
    }
    send.mockRejectedValueOnce(Error());
    const pending = state.create("Alps");
    if (timing !== "before") saveLayout(key, layout(440));
    if (timing === "during") sync();
    expect(await pending).toBe(false);
    if (timing === "queued") sync();
    expect(state.layout).toEqual(layout(350));
    expect(state.detached).toBe(true);
    expect(readLayout(key)).toEqual(layout(440));
    await state.select("");
    expect(state.layout).toEqual(layout(440));
});

it.each([401, 412])("stops persisting changes after an account error (%s)", async status => {
    const state = new TableViews("a", send);
    send.mockResolvedValueOnce(new Response(null, { status }));
    await state.start();
    state.change(layout(385));
    expect(state.problem).toBe(status === 401 ? "session" : "account");
    expect(state.layout).toEqual(layout(385));
    expect(readLayout(layoutKey("a"))).toEqual(layout(202));
    expect(localStorage.getItem("trailTableView:a")).toBe(first.id);
    expect(await state.create("Alps")).toBe(false);
    expect(send).toHaveBeenCalledTimes(1);
});

it("does not replace another tab's selection during passive restore or failed creation", async () => {
    const state = new TableViews("a", send);
    send.mockResolvedValueOnce(Response.json([]));
    const pending = state.start();
    localStorage.setItem("trailTableView:a", second.id);
    await pending;
    expect(localStorage.getItem("trailTableView:a")).toBe(second.id);
    send.mockRejectedValueOnce(Error());
    const create = state.create("Winter");
    state.change(layout(390));
    await create;
    expect(localStorage.getItem("trailTableView:a")).toBe(second.id);
    expect(readLayout(layoutKey("a"))).toEqual(layout(390));
});

it.each([true, false])("preserves newer local changes when creation fails (edited: %s)", async edited => {
    const state = await open();
    await state.select("");
    send.mockRejectedValueOnce(Error());
    const pending = state.create("Winter");
    if (edited) state.change(layout(399));
    const key = layoutKey("a");
    saveLayout(key, layout(440));
    localStorage.setItem("trailTableView:a", second.id);
    state.syncLocal({ key, storageArea: localStorage } as StorageEvent);
    expect(await pending).toBe(false);
    expect(readLayout(key)).toEqual(layout(440));
    expect(localStorage.getItem("trailTableView:a")).toBe(second.id);
    expect(state.layout).toEqual(layout(edited ? 399 : 440));
    expect(state.detached).toBe(edited);
    if (edited) {
        state.change(layout(390));
        expect(readLayout(key)).toEqual(layout(440));
        await state.select("");
        expect(state.layout).toEqual(layout(440));
    }
});

it("keeps an explicit or remembered selection when another tab edits the local layout", async () => {
    const state = new TableViews("a", send);
    const key = layoutKey("a");
    for (const id of [first.id, second.id]) {
        send.mockResolvedValueOnce(Response.json([first, second]));
        const pending = id === first.id ? state.start() : state.select(id);
        saveLayout(key, layout(440));
        state.syncLocal({ key, storageArea: localStorage } as StorageEvent);
        await pending;
        expect(state.active?.id).toBe(id);
        await state.select("");
        expect(state.layout).toEqual(layout(440));
    }
});

it.each([true, false])("retries a confirmed switch only for the original draft (edited: %s)", async edited => {
    const state = await open();
    state.change(layout(390));
    send.mockRejectedValueOnce(Error());
    await state.select(second.id);
    if (edited) state.change(layout(410));
    send.mockResolvedValueOnce(Response.json([first, second]));
    await state.retry();
    expect(state.active?.id).toBe(edited ? first.id : second.id);
    expect(state.switchInterrupted).toBe(edited);
    expect(state.layout).toEqual(layout(edited ? 410 : 310));
});

it("keeps the selected ID and draft when the list request belongs to a stale account", async () => {
    const state = await open();
    state.change(layout(380));
    send.mockResolvedValueOnce(new Response(null, { status: 412 }));
    await state.load(true);
    expect(new Headers(send.mock.calls.at(-1)?.[1]?.headers).get("X-Expected-User")).toBe("a");
    expect(state.problem).toBe("account");
    expect(state.layout).toEqual(layout(380));
    expect(localStorage.getItem("trailTableView:a")).toBe(first.id);
});

it.each([true, false])("retries explicit reload only for the confirmed draft (edited: %s)", async edited => {
    const state = await open();
    state.change(layout(360));
    send.mockRejectedValueOnce(Error());
    await state.load(true);
    if (edited) state.change(layout(370));
    send.mockResolvedValueOnce(Response.json([{ ...first, revision: 2 }]));
    await state.retry();
    expect(state.active?.revision).toBe(edited ? 1 : 2);
    expect(state.layout).toEqual(layout(edited ? 370 : 310));
});

it("synchronizes local changes across tabs without replacing a named draft", async () => {
    const state = await open();
    state.change(layout(355));
    const key = layoutKey("a");
    const sync = () => state.syncLocal({ key, storageArea: localStorage } as StorageEvent);
    saveLayout(key, layout(275));
    sync();
    expect(state.layout).toEqual(layout(355));
    await state.select("");
    expect(state.layout).toEqual(layout(275));
    saveLayout(key, layout(295));
    sync();
    expect(state.layout).toEqual(layout(295));
});
