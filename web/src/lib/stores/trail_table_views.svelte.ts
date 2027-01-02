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
    private retryLoad?: () => Promise<boolean>;
    dirty = $derived(!!this.active && JSON.stringify(this.layout) !== JSON.stringify(normalizeLayout(this.active.layout)));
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

    start() {
        if (this.started || !this.user) return;
        this.started = true;
        return this.load();
    }

    change(layout: TableLayout) {
        this.layout = layout;
        if (!this.active) {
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
        this.active = view;
        this.layout = view ? normalizeLayout(view.layout) : this.local;
        this.problem = undefined;
        this.remember(view?.id ?? "");
    }

    private async request<T>(path = "", method = "GET", data?: unknown): Promise<T> {
        const { signal } = this.controller;
        const response = await this.send(endpoint + path, {
            method, signal, headers: { "Content-Type": "application/json" },
            body: JSON.stringify(data),
        });
        if (!response.ok) throw response.status;
        const value = response.status === 204 ? undefined : await response.json();
        signal.throwIfAborted();
        return value;
    }

    private async run(action: () => Promise<void>, fallback: Problem) {
        if (this.busy || !this.user || this.controller.signal.aborted) return false;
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
        return views;
    }

    // Load on first use, retry or explicit discard. Edits made while the
    // request is in flight always take precedence over a late response.
    load(discard = false) {
        const before = this.layout;
        this.retryLoad = () => this.load(discard && this.layout === before);
        return this.run(async () => {
            const views = await this.list();
            this.views = views;
            this.problem = undefined;
            if (this.layout !== before || (this.dirty && !discard)) return;
            const selected = this.remembered === null
                ? views.find(view => view.is_default)
                : views.find(view => view.id === this.remembered);
            this.activate(selected);
        }, "load");
    }

    // The caller confirms discarding any unsaved edits before switching.
    select(id: string) {
        const before = this.layout;
        this.retryLoad = () => this.layout === before ? this.select(id) : this.load();
        return this.run(async () => {
            if (!id) {
                this.activate();
                return;
            }
            const views = await this.list();
            this.views = views;
            if (this.layout === before) this.activate(views.find(view => view.id === id));
        }, "load");
    }

    retry() {
        return this.retryLoad?.() ?? this.load();
    }

    create(name: string) {
        return this.write(name, false);
    }

    save() {
        if (!this.active) return false;
        return this.write(this.active.name, this.active.is_default, this.active);
    }

    // Renaming and default changes must not save a pending layout edit.
    metadata(name: string, isDefault: boolean) {
        if (!this.active) return false;
        return this.write(name, isDefault, this.active, true);
    }

    private write(name: string, isDefault: boolean, existing?: TrailTableView, metadataOnly = false) {
        const before = this.layout;
        return this.run(async () => {
            const saved = await this.request<TrailTableView>(existing ? `/${existing.id}` : "", existing ? "PUT" : "POST", {
                name, is_default: isDefault, revision: existing?.revision,
                layout: metadataOnly ? existing?.layout : { version: 1, columns: before },
            });
            if (saved.user !== this.user) throw Error();
            const pending = this.layout;
            this.views = [...this.views.filter(view => view.id !== saved.id), saved]
                .sort((a, b) => a.name.localeCompare(b.name));
            this.activate(saved);
            if (metadataOnly || before !== pending) this.layout = pending;
            if (isDefault && !existing?.is_default) {
                // The old default has also received a new revision.
                try {
                    this.views = await this.list();
                } catch {
                    this.retryLoad = () => this.load();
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
