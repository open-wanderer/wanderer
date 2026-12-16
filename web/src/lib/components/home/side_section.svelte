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

    function toggle() {
        open = !open;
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

<section class="side-section" class:closed={!open} aria-labelledby="home-{id}-heading" aria-busy={busy}>
    <h2 class="side-title">
        <button
            class="side-summary"
            type="button"
            aria-expanded={open}
            aria-controls="home-{id}-body"
            onclick={toggle}
        >
            <span class="side-heading" id="home-{id}-heading">{title}</span>
            <i class="fa fa-chevron-down side-chevron" aria-hidden="true"></i>
        </button>
    </h2>
    <div class="side-body" id="home-{id}-body" hidden={!open}>
        {@render children()}
    </div>
</section>

<style>
    .side-summary {
        display: flex;
        width: 100%;
        align-items: center;
        justify-content: space-between;
        gap: 0.5rem;
        margin-bottom: 0.75rem;
        text-align: left;
        cursor: pointer;
        color: var(--home-fog);
    }

    .side-heading {
        font-size: 0.8125rem;
        font-weight: 600;
        color: var(--home-fog);
    }

    .side-summary:hover,
    .side-summary:hover .side-heading {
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

    .closed .side-chevron {
        transform: rotate(-90deg);
    }

    .closed .side-summary {
        margin-bottom: 0;
    }

    @media (prefers-reduced-motion: reduce) {
        .side-chevron {
            transition: none;
        }
    }
</style>
