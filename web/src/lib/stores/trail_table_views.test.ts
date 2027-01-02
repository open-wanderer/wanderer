import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { defaultLayout, layoutKey, readLayout, saveLayout } from "../models/trail_table";
import { TableViews } from "./trail_table_views.svelte";

const layout = (width: number) => [{ id: "name" as const, visible: true, width }, ...defaultLayout().slice(1)];
const first = {
    user: "a", id: "first", name: "Alps", is_default: true, revision: 1,
    layout: { version: 1, columns: layout(310) },
};
const second = { ...first, name: "B", id: "second", is_default: false };
const send = vi.fn<typeof fetch>();
beforeEach(() => {
    const storage = new Map<string, string>();
    vi.stubGlobal("localStorage", { getItem: (key: string) => storage.get(key) ?? null, setItem: storage.set.bind(storage) });
    send.mockReset();
    saveLayout(layoutKey("a"), layout(202));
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

it("keeps drafts in memory and remembers an explicit unnamed selection over the default", async () => {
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

it("retains a draft on conflict and can save a new non-default copy", async () => {
    const state = await open();
    state.change(layout(400));
    send.mockResolvedValueOnce(new Response(null, { status: 409 }));
    expect(await state.save()).toBe(false);
    expect(state.problem).toBe("conflict");
    expect(state.dirty).toBe(true);
    send.mockResolvedValueOnce(Response.json({ ...second, layout: { version: 1, columns: layout(400) } }));
    await state.create("B");
    expect(JSON.parse(String(send.mock.calls.at(-1)?.[1]?.body))).toEqual({
        name: "B", is_default: false, layout: { version: 1, columns: layout(400) },
    });
    expect(state.dirty).toBe(false);
});

it("keeps layout edits separate from renaming, retries reads and handles deletion", async () => {
    const state = await open();
    state.change(layout(420));
    send.mockResolvedValueOnce(Response.json({ ...first, revision: 2, name: "New" }));
    await state.metadata("New", true);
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

it("shows only the new default when refreshing revisions fails, then retries", async () => {
    const state = await open();
    const saved = { ...second, is_default: true, revision: 2 };
    send.mockResolvedValueOnce(Response.json([first, second]));
    await state.select(second.id);
    send.mockResolvedValueOnce(Response.json(saved)).mockRejectedValueOnce(Error());
    await state.metadata(second.name, true);
    expect(state.views.filter(view => view.is_default)).toEqual([saved]);
    expect(state.problem).toBe("load");
    const previous = { ...first, is_default: false, revision: 2 };
    send.mockResolvedValueOnce(Response.json([previous, saved]));
    await state.retry();
    expect(state.views).toEqual([previous, saved]);
    expect(state.active).toEqual(saved);
    expect(state.problem).toBeUndefined();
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
    expect(state.layout).toEqual(layout(405));
    expect(state.dirty).toBe(true);
});
