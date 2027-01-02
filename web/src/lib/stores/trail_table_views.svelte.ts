import type { TrailTableView } from "../models/api/trail_table_view_schema";
import { defaultLayout, layoutKey, normalizeLayout, readLayout, saveLayout, type TableLayout } from "../models/trail_table";

const endpoint = "/api/v1/trail-table-views";
type ReadIntent = { target?: string; discard: boolean; edits: number };
type Problem = "load" | "save" | "conflict" | "missing" | "invalid" | "account" | "session" | "target" | "local";

function storedValue(key: string) {
    try { return localStorage.getItem(key); } catch { return undefined; }
}

// One instance per mounted results page and account. Only the unnamed
// layout and the selected ID survive navigation.
export class TableViews {
    layout = $state.raw<TableLayout>(defaultLayout());
    views = $state.raw<TrailTableView[]>([]);
    active = $state.raw<TrailTableView>();
    busy = $state(false);
    problem = $state<Problem>();
    stale = $derived(this.problem === "account" || this.problem === "session");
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
    private localWriteFailed = false;
    private started = false;
    private controller = new AbortController();
    private readonly key: string;
    private readonly selection: string;
    private remembered: string | null = null;

    constructor(readonly user?: string, private readonly send: typeof fetch = (url, init) => fetch(url, init)) {
        this.key = layoutKey(user);
        this.selection = `trailTableView:${user}`;
        this.local = this.layout = readLayout(this.key);
        if (user) this.remembered = storedValue(this.selection) ?? null;
    }

    dispose() {
        this.controller.abort();
    }

    syncLocal(event: StorageEvent) {
        if (this.stale || event.key !== this.key || event.storageArea !== localStorage) return;
        this.receiveLocal(this.localWriteFailed);
    }

    private receiveLocal(keepDraft: boolean) {
        this.local = readLayout(this.key);
        this.localWriteFailed = false;
        if (this.creating || this.active || this.localDraft) return;
        if (keepDraft && this.user) {
            this.localDraft = true;
            this.problem = "local";
        } else this.layout = this.local;
    }

    private persistLocal() {
        this.local = this.layout;
        this.localWriteFailed = !saveLayout(this.key, this.layout);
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
        if (!this.active && !this.creating && !this.localDraft && !this.stale) {
            this.persistLocal();
            this.remember("");
        }
    }

    private remember(id: string) {
        if (!this.user) return;
        this.remembered = id;
        try { localStorage.setItem(this.selection, id); } catch { /* keep using memory */ }
    }

    private activate(view?: TrailTableView, passive = false) {
        this.pendingRead = undefined;
        this.localDraft = false;
        this.switchInterrupted = false;
        this.active = view;
        this.layout = view ? normalizeLayout(view.layout) : this.local;
        this.problem = this.listComplete ? undefined : "load";
        // Restoring this tab must not overwrite a newer choice in another tab.
        if (!passive || storedValue(this.selection) === this.remembered) this.remember(view?.id ?? "");
        else this.remembered = view?.id ?? "";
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
        if (this.busy || this.stale || !this.user || this.controller.signal.aborted) return false;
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
                    this.problem = status === 401 ? "session" : status === 412 ? "account" : status === 409 ? "conflict" :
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
            const views = await this.list();
            if (this.pendingRead !== intent) return false;
            this.views = views;
            this.pendingRead = undefined;
            this.problem = this.detached ? (this.active ? "missing" : "local") : undefined;
            const target = this.views.find(view => view.id === (intent.target ?? this.remembered));
            if (intent.target && !target) {
                this.problem = this.detached && this.active ? "missing" : "target";
                return false;
            }
            if (intent.edits !== this.edits) {
                this.switchInterrupted = intent.discard;
                return;
            }
            if (!this.dirty || intent.discard) this.activate(target, intent.target === undefined);
        }, "load");
    }

    retry() {
        return this.pendingRead ? this.read(this.pendingRead) : this.load();
    }

    cancelSwitch() {
        if (!this.pendingRead?.discard) return;
        this.pendingRead = undefined;
        if (this.problem === "load" && this.listComplete) this.problem = undefined;
    }

    async create(name: string) {
        if (this.busy || this.stale) return false;
        // Edits during creation belong to the new draft, unless creation fails.
        this.creating = true;
        const before = this.edits;
        const unsavedBefore = this.localWriteFailed;
        // A previous quota failure can leave memory ahead of localStorage.
        // Compare persisted snapshots only, never persisted vs. displayed state.
        const storedBefore = storedValue(this.key);
        try {
            return await this.write(name);
        } finally {
            this.creating = false;
            if (!this.active && !this.localDraft && !this.stale && !this.controller.signal.aborted) {
                // The storage event may still be queued when the POST settles.
                const storedAfter = storedValue(this.key);
                if (storedAfter !== undefined && storedAfter !== storedBefore) {
                    this.receiveLocal(unsavedBefore || this.edits !== before);
                } else if (this.edits !== before) {
                    this.persistLocal();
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
                    this.problem = status === 401 ? "session" : status === 412 ? "account" : "load";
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
