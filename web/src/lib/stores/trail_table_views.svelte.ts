import type { TrailTableView } from "../models/api/trail_table_view_schema";
import { defaultLayout, layoutKey, normalizeLayout, readLayout, saveLayout, type TableLayout } from "../models/trail_table";

const endpoint = "/api/v1/trail-table-views";
type ReadIntent = { target?: string; discard: boolean; edits: number };
type Problem = "load" | "save" | "conflict" | "missing" | "invalid" | "account" | "target" | "local";

// One instance per mounted results page and account. Only the unnamed
// layout and the selected ID survive navigation.
export class TableViews {
    layout = $state.raw<TableLayout>(defaultLayout());
    views = $state.raw<TrailTableView[]>([]);
    active = $state.raw<TrailTableView>();
    busy = $state(false);
    problem = $state<Problem>();
    switchInterrupted = $state(false);
    // Storage events update the local layout but never count as edits in this tab.
    private edits = 0;
    private pendingRead?: ReadIntent;
    private creating = false;
    private localDraft = $state(false);
    detached = $derived(this.localDraft || (!!this.active && !this.views.some(view => view.id === this.active?.id)));
    private listComplete = false;
    canSaveAs = $derived(JSON.stringify(this.layout) !== JSON.stringify(
        this.active ? normalizeLayout(this.active.layout) : defaultLayout(),
    ));
    dirty = $derived(this.detached || (!!this.active && this.canSaveAs));
    private local = defaultLayout();
    private started = false;
    private controller = new AbortController();
    private readonly key: string;
    private readonly selection: string;
    private remembered: string | null = null;

    constructor(readonly user?: string, private readonly send: typeof fetch = (url, init) => fetch(url, init)) {
        this.key = layoutKey(user);
        this.selection = `trailTableView:${user}`;
        this.local = this.layout = readLayout(this.key);
        if (user) {
            try { this.remembered = localStorage.getItem(this.selection); } catch { /* storage unavailable */ }
        }
    }

    dispose() {
        this.controller.abort();
    }

    syncLocal(event: StorageEvent) {
        if (event.key !== this.key || event.storageArea !== localStorage) return;
        this.local = readLayout(this.key);
        if (!this.active && !this.creating && !this.localDraft) this.layout = this.local;
    }

    start() {
        if (this.started || !this.user) return;
        this.started = true;
        return this.load();
    }

    change(layout: TableLayout) {
        this.edits++;
        this.switchInterrupted = false;
        this.layout = layout;
        if (!this.active && !this.creating && !this.localDraft) {
            this.local = layout;
            saveLayout(this.key, layout);
            this.remember("");
        }
    }

    private remember(id: string) {
        if (!this.user) return;
        this.remembered = id;
        try { localStorage.setItem(this.selection, id); } catch { /* keep using memory */ }
    }

    private activate(view?: TrailTableView) {
        this.pendingRead = undefined;
        this.localDraft = false;
        this.switchInterrupted = false;
        this.active = view;
        this.layout = view ? normalizeLayout(view.layout) : this.local;
        this.problem = this.listComplete ? undefined : "load";
        this.remember(view?.id ?? "");
    }

    private async request<T>(path = "", method = "GET", data?: unknown): Promise<T> {
        const { signal } = this.controller;
        const headers = new Headers({ "Content-Type": "application/json" });
        if (this.user) headers.set("X-Expected-User", this.user);
        const response = await this.send(endpoint + path, {
            method, signal, headers,
            body: JSON.stringify(data),
        });
        if (!response.ok) throw response.status;
        const value = response.status === 204 ? undefined : await response.json();
        signal.throwIfAborted();
        return value;
    }

    private async run(action: () => Promise<void | false>, fallback: "load" | "save", existing?: TrailTableView) {
        if (this.busy || !this.user || this.controller.signal.aborted) return false;
        // A different operation ends the previous retry's discard permission.
        this.pendingRead = undefined;
        this.busy = true;
        try {
            return await action() !== false;
        } catch (status) {
            if (!this.controller.signal.aborted) {
                if (status === 404 && existing) {
                    this.views = this.views.filter(view => view.id !== existing.id);
                    this.problem = "missing";
                } else {
                    this.problem = status === 412 ? "account" : status === 409 ? "conflict" :
                        status === 400 ? "invalid" : fallback;
                }
            }
            return false;
        } finally {
            this.busy = false;
        }
    }

    private async list() {
        const views = await this.request<TrailTableView[]>();
        if (!Array.isArray(views)) throw Error();
        if (views.some(view => view.user !== this.user)) throw 412;
        this.listComplete = true;
        return views;
    }

    load(discard = false) {
        return this.read({ discard, edits: this.edits });
    }

    // The caller confirms discarding any unsaved edits before switching.
    select(id: string) {
        return this.read({ target: id, discard: true, edits: this.edits });
    }

    private read(intent: ReadIntent) {
        return this.run(async () => {
            this.switchInterrupted = false;
            if (intent.target === "") {
                this.activate();
                return;
            }
            this.pendingRead = intent;
            this.views = await this.list();
            this.pendingRead = undefined;
            this.problem = this.detached ? (this.active ? "missing" : "local") : undefined;
            const target = this.views.find(view => view.id === (intent.target ?? this.remembered));
            if (intent.target && !target) {
                this.problem = this.detached && this.active ? "missing" : "target";
                return false;
            }
            if (intent.edits !== this.edits) {
                this.switchInterrupted = true;
                return;
            }
            if (!this.dirty || intent.discard) this.activate(target);
        }, "load");
    }

    retry() {
        return this.pendingRead ? this.read(this.pendingRead) : this.load();
    }

    cancelSwitch() {
        this.pendingRead = undefined;
    }

    async create(name: string) {
        if (this.busy) return false;
        // Edits during creation belong to the new draft, unless creation fails.
        this.creating = true;
        const before = this.edits;
        const local = this.local;
        try {
            return await this.write(name);
        } finally {
            this.creating = false;
            if (!this.active && !this.localDraft && !this.controller.signal.aborted) {
                // The storage event may still be queued when the POST settles.
                const stored = readLayout(this.key);
                if (JSON.stringify(stored) !== JSON.stringify(local)) this.local = stored;
                if (this.edits === before) this.layout = this.local;
                else if (this.local === local && this.problem !== "account") this.change(this.layout);
                else {
                    // Preserve both versions until the user saves a copy or discards.
                    this.localDraft = true;
                    if (this.problem !== "account") this.problem = "local";
                }
            }
        }
    }

    save() {
        if (!this.active || this.detached) return false;
        return this.write(this.active.name, this.active);
    }

    // Renaming must not save a pending layout edit.
    rename(name: string) {
        if (!this.active || this.detached) return false;
        return this.write(name, this.active, true);
    }

    private write(name: string, existing?: TrailTableView, renameOnly = false) {
        const before = this.layout;
        return this.run(async () => {
            const saved = await this.request<TrailTableView>(existing ? `/${existing.id}` : "", existing ? "PUT" : "POST", {
                name, revision: existing?.revision,
                layout: renameOnly ? existing?.layout : { version: 1, columns: before },
            });
            if (saved.user !== this.user) throw 412;
            const pending = this.layout;
            this.views = [...this.views.filter(view => view.id !== saved.id), saved]
                .sort((a, b) => a.name.localeCompare(b.name));
            this.activate(saved);
            if (renameOnly || before !== pending) this.layout = pending;
            if (!this.listComplete) {
                // Recover a failed initial read.
                try {
                    this.views = await this.list();
                    this.problem = this.detached ? "missing" : undefined;
                } catch (status) {
                    this.problem = status === 412 ? "account" : "load";
                }
            }
        }, "save", existing);
    }

    remove() {
        const current = this.active;
        const before = this.layout;
        if (!current || this.detached) return false;
        return this.run(async () => {
            await this.request(`/${current.id}?revision=${current.revision}`, "DELETE");
            this.views = this.views.filter(view => view.id !== current.id);
            if (this.layout === before) this.activate();
            else this.problem = "missing";
        }, "save", current);
    }
}
