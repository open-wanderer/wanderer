import { aID, assetsPath, bID, closeEvents, deferred, formPath, mounted, panel, savedEntry, unavailable } from "./save_test_fixture.ts";
import { createRawSnippet, flushSync, mount, tick } from "svelte";
import { expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { SummitLog } from "#lib/models/summit_log.ts";
import { summitLog } from "#lib/stores/summit_log_store.ts";
import { asset_photo_url } from "#lib/stores/asset_store.ts";
import SummitLogModal from "./summit_log_modal.svelte";

const success = messages["summit-log-saved-after-close"];
const error = messages["error-saving-summit-log"];
const partial = messages["summit-log-save-partial"];

it.each(["create", "update"] as const)("keeps its accessible %s admission lock after a repeated native submit", async mode => {
    const a = savedEntry(aID, "Entry A");
    const held = deferred<Response>();
    const ui = await panel({ entries: mode === "update" ? [a] : [], wire: () => held.result });
    if (mode === "update") await ui.edit("Entry A");
    else await ui.add();
    ui.save().click();
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledOnce());
    expect(ui.save().getAttribute("aria-label")).toBe(messages.save);
    expect(ui.save().getAttribute("aria-busy")).toBe("true");
    expect(ui.save().disabled).toBe(true);
    ui.form.requestSubmit();
    await tick();
    expect(ui.requests).toHaveBeenCalledOnce();
    expect(ui.save().disabled).toBe(true);
    expect(ui.modal.open).toBe(true);
    held.finish(Response.json(a));
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    expect(ui.save().getAttribute("aria-busy")).toBe("false");
    expect(ui.promptCount()).toBe(mode === "create" ? 1 : 0);
});

it.each(["success", "partial", "error"] as const)(
    "admits a different entry after close, not the in-flight ID; old %s cannot change the new draft",
    async outcome => {
        const a = savedEntry(aID, "Entry A");
        const b = savedEntry(bID, "Entry B", ["/api/v1/files/assets/fixture/photo-B.jpg"]);
        const old = deferred<Response>(), next = deferred<Response>();
        const ui = await panel({ entries: [a, b], wire: (path, init) => {
            if (path === `${formPath}/${aID}`) return old.result;
            if (path === `${formPath}/${bID}`) return next.result;
            if (path === assetsPath && outcome === "partial") {
                expect((init.body as FormData).get("summit_log")).toBe(aID);
                return unavailable();
            }
            throw new Error(`Unexpected ${init.method} ${path}`);
        } });
        await ui.edit("Entry A");
        if (outcome === "partial") {
            ui.pick(new File(["earlier photo"], "old.jpg", { type: "image/jpeg" }));
            await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(1));
        }
        ui.save().click();
        await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledOnce());
        ui.dismiss();
        expect(ui.modal.open).toBe(false);
        await ui.edit("Entry A");
        expect(ui.modal.open).toBe(false);
        expect(ui.requests).toHaveBeenCalledOnce();
        expect(ui.notify).toHaveBeenCalledWith(expect.objectContaining({ text: messages["summit-log-save-busy"] }));

        await ui.edit("Entry B");
        expect(ui.modal.open).toBe(true);
        expect(ui.save().disabled).toBe(false);
        expect(ui.draftText()).toBe("Entry B");
        expect(ui.photoCards()).toHaveLength(1);
        ui.save().click();
        await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledTimes(2));
        // Deliver A's queued native close with B already open and writing.
        closeEvents.shift()!();
        old.finish(outcome === "error" ? unavailable() : Response.json(a));
        const word = outcome === "success" ? success : outcome === "partial" ? partial : error;
        await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledWith(expect.objectContaining({ text: word })));
        expect(ui.promptCount()).toBe(0);
        expect(ui.modal.open).toBe(true);
        expect(ui.save().getAttribute("aria-busy")).toBe("true");
        expect(ui.draftText()).toBe("Entry B");
        expect(ui.photoCards()).toHaveLength(1);
        next.finish(Response.json(b));
        await vi.waitFor(() => expect(ui.modal.open).toBe(false));
        expect(ui.requests.mock.calls.map(([path]) => path)).toEqual([
            `${formPath}/${aID}`, `${formPath}/${bID}`, ...(outcome === "partial" ? [assetsPath] : []),
        ]);
    },
);

it.each(["owner's first entry", "already completed", "non-owner", "not first", "dismissed partial"] as const)(
    "only prompts after the current session's acknowledged first save (%s), without losing the retry key",
    async scenario => {
        const a = savedEntry(aID, "Saved entry");
        const asset = { id: "asset0000000001", collectionId: "assetcollect001", type: "photo", file: "outing.jpg" };
        const keys: string[] = [];
        const files: File[] = [];
        let updates = 0;
        const ui = await panel({
            completed: scenario === "already completed",
            owner: scenario !== "non-owner",
            entries: scenario === "not first" ? [savedEntry(bID, "Earlier entry")] : [],
            wire: (path, init) => {
                if (path === formPath && init.method === "PUT") return Response.json(a);
                if (path === `${formPath}/${aID}` && ++updates === 1) return unavailable();
                if (path === `${formPath}/${aID}`) return Response.json({
                    ...a, photos: keys.length > 1 ? [asset_photo_url(asset as never)] : [],
                });
                if (path === assetsPath) {
                    const form = init.body as FormData;
                    expect(form.get("summit_log")).toBe(aID);
                    keys.push(form.get("uploadKeys") as string);
                    files.push(form.get("files") as File);
                    if (keys.length === 1) throw new TypeError("Upload reply lost");
                    return Response.json([asset]);
                }
                throw new Error(`Unexpected ${init.method} ${path}`);
            },
        });
        await ui.add();
        const selected = new File(["photo"], asset.file, { type: "image/jpeg" });
        ui.pick(selected);
        await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(1));
        ui.save().click();
        await vi.waitFor(() => expect(ui.modal.querySelector("h3")?.textContent).toBe(messages["edit-entry"]));
        expect(ui.modal.open).toBe(true);
        expect(ui.promptCount()).toBe(0);
        expect(ui.photoCards()).toHaveLength(1);

        if (scenario === "dismissed partial") {
            ui.dismiss();
            await ui.edit("Saved entry");
            expect(ui.photoCards()).toHaveLength(0);
        }
        await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
        ui.save().click();
        await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledTimes(2));
        await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
        expect(ui.modal.open).toBe(true);
        expect(ui.promptCount()).toBe(0);
        ui.save().click();
        await vi.waitFor(() => expect(ui.modal.open).toBe(false));
        expect(ui.promptCount()).toBe(scenario === "owner's first entry" ? 1 : 0);
        expect(keys[0]).toMatch(/^[0-9a-f]{32}$/);
        expect(keys).toEqual(scenario === "dismissed partial" ? [keys[0]] : [keys[0], keys[0]]);
        expect(files.every(file => file === selected)).toBe(true);
        expect(ui.requests.mock.calls.filter(([path]) => path === formPath)).toHaveLength(1);
        if (scenario === "owner's first entry") {
            ui.declineCompletion();
            await ui.edit("Saved entry");
            ui.save().click();
            await vi.waitFor(() => expect(ui.modal.open).toBe(false));
            expect(ui.promptCount()).toBe(1);
            expect(keys).toHaveLength(2);
        }
    },
);

it.each([false, true])("does not touch the form or prompt after unmount (failed=%s)", async failed => {
    const held = deferred<Response>();
    const ui = await panel({ wire: () => held.result });
    await ui.add();
    ui.save().click();
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledOnce());
    await ui.destroy();
    held.finish(failed ? unavailable() : Response.json(savedEntry(aID, "Saved after unmount")));
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledWith(expect.objectContaining({
        text: failed ? error : success,
    })));
    expect(ui.promptCount()).toBe(0);
    expect(document.querySelector("#summit-log-modal")).toBeNull();
});

it("does not admit deletion of a known ID at either entry point while its save is pending", async () => {
    const a = savedEntry(aID, "Entry A");
    const b = savedEntry(bID, "Entry B");
    const held = deferred<Response>();
    const ui = await panel({ entries: [a, b], wire: (path, init) => {
        if (path === `${formPath}/${aID}`) return held.result;
        expect(`${init.method} ${path}`).toBe(`DELETE /api/v1/summit-log/${aID}`);
        return Response.json({});
    } });
    // Hold a confirmation across write admission; jsdom permits activating a
    // second dialog while the first is open, so exercise the confirm check too.
    await ui.remove("Entry A");
    expect(ui.confirm.open).toBe(true);
    await ui.edit("Entry A");
    ui.save().click();
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledOnce());
    ui.dismiss();
    const confirm = ui.confirm.querySelector<HTMLButtonElement>('button[name="delete"]')!;
    confirm.click();
    await tick();
    expect(ui.confirm.open).toBe(false);
    await ui.remove("Entry A");
    expect(ui.confirm.open).toBe(false);
    expect(ui.requests).toHaveBeenCalledOnce();
    expect(ui.notify).toHaveBeenCalledTimes(2);
    expect(ui.notify).toHaveBeenLastCalledWith(expect.objectContaining({ text: messages["summit-log-save-busy"] }));

    held.finish(Response.json(a));
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledWith(expect.objectContaining({ text: success })));
    await ui.remove("Entry A");
    expect(ui.confirm.open).toBe(true);
    confirm.click();
    await vi.waitFor(() => expect(ui.rows()).toHaveLength(1));
    expect(ui.rows()[0].textContent).toContain("Entry B");
    expect(ui.requests).toHaveBeenCalledTimes(2);
});

it("the child opener starts a new draft even when the base dialog is already open", async () => {
    const initial = savedEntry(aID, "Old draft");
    const next = savedEntry(bID, "Replacement draft");
    summitLog.set(initial);
    const old = deferred<boolean>();
    const onsave = vi.fn(async (log: SummitLog) => {
        if (log.id !== aID) return true;
        const result = await old.result;
        Object.assign(log, { text: "Late receipt", photos: ["/api/v1/files/assets/fixture/stale.jpg"] });
        return result;
    });
    const opener = createRawSnippet<[{ openModal: () => void }]>(getProps => ({
        render: () => '<button type="button" id="open-summit-fixture">Open draft</button>',
        setup(element) {
            const open = () => getProps().openModal();
            element.addEventListener("click", open);
            return () => element.removeEventListener("click", open);
        },
    }));
    mounted.push(mount(SummitLogModal, { target: document.body, props: { onsave, children: opener } }));
    flushSync();
    const launch = document.querySelector<HTMLButtonElement>("#open-summit-fixture")!;
    const modal = document.querySelector<HTMLDialogElement>("#summit-log-modal")!;
    const submit = modal.querySelector<HTMLButtonElement>('button[form="summit-log-form"]')!;
    launch.click();
    flushSync();
    submit.click();
    await vi.waitFor(() => expect(onsave).toHaveBeenCalledOnce());
    expect(modal.open).toBe(true);

    summitLog.set(next);
    launch.click();
    flushSync();
    old.finish(false);
    await vi.waitFor(() => expect(modal.querySelector(".tiptap")?.textContent).toBe("Replacement draft"));
    expect(modal.open).toBe(true);
    expect(modal.querySelector('[aria-label="Delete photo"]')).toBeNull();
    submit.click();
    await vi.waitFor(() => expect(modal.open).toBe(false));
    expect(onsave.mock.calls.map(([log]) => log.id)).toEqual([aID, bID]);
});
