import type { TrailTableView } from "../models/api/trail_table_view_schema";
import { defaultLayout, layoutKey, normalizeLayout, readLayout, saveLayout, type TableLayout } from "../models/trail_table";

const endpoint = "/api/v1/trail-table-views";
type Problem = "load" | "save" | "conflict" | "missing" | "invalid";

// One instance per mounted results page and account. Only the unnamed
// layout and the selected ID survive navigation.
export class TableViews {
    layout = $state.raw<TableLayout>(defaultLayout());
    views = $state.raw<TrailTableView[]>([]);
    active = $state.raw<TrailTableView>();
    busy = $state(false);
    problem = $state<Problem>();
    switchInterrupted = $state(false);
    private retrySelection?: { id: string; before: TableLayout };
    private retryDiscard?: TableLayout;
    private creating = false;
    private listComplete = false;
    canSaveAs = $derived(JSON.stringify(this.layout) !== JSON.stringify(
        this.active ? normalizeLayout(this.active.layout) : defaultLayout(),
    ));
    dirty = $derived(!!this.active && this.canSaveAs);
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
        if (!this.active && !this.creating) this.layout = this.local;
    }

    start() {
        if (this.started || !this.user) return;
        this.started = true;
        return this.load();
    }

    change(layout: TableLayout) {
        this.switchInterrupted = false;
        this.layout = layout;
        if (!this.active && !this.creating) {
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
        this.retrySelection = undefined;
        this.retryDiscard = undefined;
        this.switchInterrupted = false;
        this.active = view;
        this.layout = view ? normalizeLayout(view.layout) : this.local;
        this.problem = this.listComplete ? undefined : "load";
        this.remember(view?.id ?? "");
    }

    private async request<T>(path = "", method = "GET", data?: unknown): Promise<T> {
        const { signal } = this.controller;
        const headers = new Headers({ "Content-Type": "application/json" });
        // A new record has no owner yet. Reject a stale tab before creating it.
        if (method === "POST" && this.user) headers.set("X-Expected-User", this.user);
        const response = await this.send(endpoint + path, {
            method, signal, headers,
            body: JSON.stringify(data),
        });
        if (!response.ok) throw response.status;
        const value = response.status === 204 ? undefined : await response.json();
        signal.throwIfAborted();
        return value;
    }

    private async run(action: () => Promise<void>, fallback: Problem) {
        if (this.busy || !this.user || this.controller.signal.aborted) return false;
        // A different operation ends the previous retry's discard permission.
        this.retryDiscard = undefined;
        this.busy = true;
        try {
            await action();
            return true;
        } catch (status) {
            if (!this.controller.signal.aborted) {
                this.problem = status === 409 ? "conflict" : status === 404 ? "missing" :
                    status === 400 ? "invalid" : fallback;
            }
            return false;
        } finally {
            this.busy = false;
        }
    }

    private async list() {
        const views = await this.request<TrailTableView[]>();
        if (!Array.isArray(views) || views.some(view => view.user !== this.user)) throw Error();
        this.listComplete = true;
        return views;
    }

    // Load on first use, retry or explicit discard. Edits made while the
    // request is in flight always take precedence over a late response.
    load(discard = false) {
        const before = this.layout;
        return this.run(async () => {
            this.retrySelection = undefined;
            this.retryDiscard = discard ? before : undefined;
            const views = await this.list();
            this.retryDiscard = undefined;
            this.views = views;
            this.problem = undefined;
            if (this.layout !== before || (this.dirty && !discard)) return;
            this.activate(views.find(view => view.id === this.remembered));
        }, "load");
    }

    // The caller confirms discarding any unsaved edits before switching.
    select(id: string) {
        const before = this.layout;
        return this.run(async () => {
            // Permission to discard a draft is valid for this attempt only.
            this.retrySelection = this.dirty ? undefined : { id, before };
            this.switchInterrupted = false;
            if (!id) {
                this.activate();
                return;
            }
            const views = await this.list();
            this.views = views;
            const target = views.find(view => view.id === id);
            if (!target) throw 404;
            if (this.layout === before) this.activate(target);
            else {
                this.problem = undefined;
                this.switchInterrupted = true;
            }
        }, "load");
    }

    retry() {
        const retry = this.retrySelection;
        return retry && retry.before === this.layout && !this.dirty
            ? this.select(retry.id) : this.load(this.retryDiscard === this.layout);
    }

    cancelSwitch() {
        this.retrySelection = undefined;
    }

    async create(name: string) {
        if (this.busy) return false;
        // Edits during creation belong to the new draft, unless creation fails.
        this.creating = true;
        const before = this.layout;
        try {
            return await this.write(name);
        } finally {
            this.creating = false;
            if (!this.active && this.layout !== before && !this.controller.signal.aborted) this.change(this.layout);
        }
    }

    save() {
        if (!this.active) return false;
        return this.write(this.active.name, this.active);
    }

    // Renaming must not save a pending layout edit.
    rename(name: string) {
        if (!this.active) return false;
        return this.write(name, this.active, true);
    }

    private write(name: string, existing?: TrailTableView, renameOnly = false) {
        const before = this.layout;
        return this.run(async () => {
            const saved = await this.request<TrailTableView>(existing ? `/${existing.id}` : "", existing ? "PUT" : "POST", {
                name, revision: existing?.revision,
                layout: renameOnly ? existing?.layout : { version: 1, columns: before },
            });
            if (saved.user !== this.user) throw Error();
            const pending = this.layout;
            this.views = [...this.views.filter(view => view.id !== saved.id), saved]
                .sort((a, b) => a.name.localeCompare(b.name));
            this.activate(saved);
            if (renameOnly || before !== pending) this.layout = pending;
            if (!this.listComplete) {
                // Recover a failed initial read.
                try {
                    this.views = await this.list();
                    this.problem = undefined;
                } catch {
                    this.problem = "load";
                }
            }
        }, "save");
    }

    remove() {
        const current = this.active;
        const before = this.layout;
        if (!current) return false;
        return this.run(async () => {
            await this.request(`/${current.id}?revision=${current.revision}`, "DELETE");
            this.views = this.views.filter(view => view.id !== current.id);
            if (this.layout === before) this.activate();
            else this.problem = "missing";
        }, "save");
    }
}
