<script lang="ts">
    import type { Server } from "../models/server";

    interface Props {
        servers: Server[];
    }
    let { servers }: Props = $props();

    const isForEveryone = (server: Server) => server.region.includes("World");

    function stats(server: Server): string {
        const parts: string[] = [];
        const add = (count: number | null, one: string, many: string) => {
            if (count !== null) parts.push(`${count.toLocaleString("en")} ${count === 1 ? one : many}`);
        };
        add(server.publicTrails, "public trail", "public trails");
        add(server.users, "user", "users");
        return parts.join(" · ");
    }
</script>

<ul class="server-grid" aria-label="Server list">
    {#each servers as server}
        <li class="server-card">
            <div class="card-image-wrap">
                <img
                    src={server.image}
                    alt=""
                    class="card-image"
                    loading="lazy"
                />
            </div>

            <div class="card-body">
                <h2 class="card-name">{server.name}</h2>
                <p class="card-description">{server.description}</p>
                <dl class="card-facts">
                    <div>
                        <dt>For</dt>
                        <dd>{isForEveryone(server) ? "Everyone" : server.region.join(", ")}</dd>
                    </div>
                    <div>
                        <dt>Languages</dt>
                        <dd>{server.language.join(", ")}</dd>
                    </div>
                    {#if server.category.length}
                        <div>
                            <dt>Mostly</dt>
                            <dd>{server.category.join(", ")}</dd>
                        </div>
                    {/if}
                </dl>
                {#if stats(server)}
                    <p class="card-stats">{stats(server)}</p>
                {/if}
                {#if server.demo}
                    <p class="card-notice">For testing. Data is reset regularly.</p>
                {/if}
                {#if server.online === false}
                    <p class="card-notice">Currently offline</p>
                {/if}
                {#if server.signupOpen === false}
                    <p class="card-notice">Signup closed</p>
                {/if}
            </div>

            <div class="card-footer">
                <a
                    href={server.signupOpen ? `${server.url}/register` : server.url}
                    class="card-cta"
                    target="_blank"
                    rel="noopener noreferrer"
                >
                    {server.signupOpen ? "Create account" : "Visit server"}
                    <span class="visually-hidden">: {server.name}</span>
                    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>
                </a>
            </div>
        </li>
    {/each}
</ul>

<style>
    /* ── Design tokens (mirrors servers.astro :root) ── */
    :global(:root) {
        --deep-void: #12141c;
        --surface-dark: #1e2028;
        --carbon: #262831;
        --dusk-divide: #374151;
        --summit-fog: #94a3b8;
        --polar-night: #242734;
        --polar-night-lifted: #373c50;
        --white: #ffffff;
    }

    /* ── Server grid ──────────────────────────────────────────────────────── */
    .server-grid {
        list-style: none;
        padding: 0;
        display: grid;
        grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
        gap: 1.25rem;
    }

    /* ── Server card ──────────────────────────────────────────────────────── */
    .server-card {
        position: relative;
        display: flex;
        flex-direction: column;
        background: var(--surface-dark);
        border: 1px solid var(--dusk-divide);
        border-radius: 8px;
        overflow: hidden;
        transition: border-color 0.2s ease;
    }
    .server-card:hover {
        border-color: rgba(255, 255, 255, 0.2);
    }

    .card-image-wrap {
        height: 160px;
        overflow: hidden;
        background: var(--carbon);
        flex-shrink: 0;
    }

    .card-image {
        width: 100%;
        height: 100%;
        object-fit: cover;
        display: block;
        transition: transform 0.35s cubic-bezier(0.33, 1, 0.68, 1);
    }
    .server-card:hover .card-image {
        transform: scale(1.03);
    }

    .card-body {
        padding: 1rem 1rem 0;
        flex: 1;
    }

    .card-name {
        font-size: 1rem;
        font-weight: 600;
        line-height: 1.35;
        color: var(--white);
        margin-bottom: 0.4rem;
    }

    .card-description {
        font-size: 0.875rem;
        line-height: 1.6;
        color: var(--summit-fog);
    }

    .card-facts {
        margin: 0.875rem 0 0;
        font-size: 0.875rem;
        line-height: 1.6;
    }
    .card-facts div {
        display: flex;
        gap: 0.75rem;
    }
    .card-facts dt {
        flex: 0 0 5rem;
        color: var(--summit-fog);
    }
    .card-facts dd {
        margin: 0;
        color: var(--white);
    }

    .card-stats,
    .card-notice {
        margin-top: 0.5rem;
        font-size: 0.8125rem;
        color: var(--summit-fog);
    }
    .card-notice {
        font-weight: 600;
        color: var(--white);
    }

    .visually-hidden {
        position: absolute;
        width: 1px;
        height: 1px;
        overflow: hidden;
        clip-path: inset(50%);
        white-space: nowrap;
    }

    .card-footer {
        padding: 1rem;
        margin-top: 0.5rem;
        display: flex;
    }

    .card-cta {
        display: flex;
        align-items: center;
        justify-content: center;
        gap: 0.5rem;
        flex: 1;
        padding: 0.625rem 1rem;
        font-family: inherit;
        font-size: 0.9375rem;
        font-weight: 600;
        color: var(--white);
        background: var(--polar-night);
        border: 1px solid transparent;
        border-radius: 6px;
        text-decoration: none;
        cursor: pointer;
        transition: background 0.15s ease;
    }
    .card-cta:hover {
        background: var(--polar-night-lifted);
    }
    .card-cta:focus-visible {
        outline: 2px solid var(--summit-fog);
        outline-offset: 3px;
    }
</style>
