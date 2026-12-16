<script lang="ts">
    import { onMount, type Snippet } from "svelte";

    interface Props {
        /** Names the section's heading and remembers its open state. */
        id: string;
        title: string;
        busy?: boolean;
        children: Snippet;
    }

    let { id, title, busy = false, children }: Props = $props();

    let open = $state(true);
    let storageKey = $derived(`home-section-${id}`);

    onMount(() => {
        try {
            open = localStorage.getItem(storageKey) !== "closed";
        } catch {
            // Storage can be unavailable, e.g. in private browsing.
        }
    });

    function persist(event: Event) {
        open = (event.currentTarget as HTMLDetailsElement).open;
        try {
            if (open) {
                localStorage.removeItem(storageKey);
            } else {
                localStorage.setItem(storageKey, "closed");
            }
        } catch {
            // Storage can be unavailable, e.g. in private browsing.
        }
    }
</script>

<details class="side-section" {open} ontoggle={persist} aria-busy={busy}>
    <summary class="side-summary">
        <h2 class="side-heading" id="home-{id}-heading">{title}</h2>
        <i class="fa fa-chevron-down side-chevron" aria-hidden="true"></i>
    </summary>
    <div class="side-body">
        {@render children()}
    </div>
</details>

<style>
    .side-summary {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 0.5rem;
        margin-bottom: 0.75rem;
        list-style: none;
        cursor: pointer;
        color: var(--home-fog);
    }

    .side-summary::-webkit-details-marker {
        display: none;
    }

    .side-summary:hover {
        color: var(--home-text);
    }

    .side-summary:hover :global(.side-heading) {
        color: var(--home-text);
    }

    .side-summary:focus-visible {
        outline: 2px solid var(--home-fog);
        outline-offset: 2px;
        border-radius: 0.25rem;
    }

    .side-chevron {
        font-size: 0.6875rem;
        transition: transform 0.15s ease;
    }

    details:not([open]) .side-chevron {
        transform: rotate(-90deg);
    }

    details:not([open]) .side-summary {
        margin-bottom: 0;
    }

    @media (prefers-reduced-motion: reduce) {
        .side-chevron {
            transition: none;
        }
    }
</style>
