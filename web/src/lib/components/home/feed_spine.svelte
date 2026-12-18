<script lang="ts">
    import type { FeedItem } from "#lib/models/feed.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { dayKey, groupByDay, previousDay } from "#lib/util/feed_util.ts";
    import type { Snippet } from "svelte";
    import { _, locale } from "svelte-i18n";
    import FeedEntry from "./feed_entry.svelte";

    export type SpineInsert = { after: number; icon: string; content: Snippet };

    interface Props {
        entries: FeedItem[];
        /** Content shown on the spine after the entry at index `after`. */
        inserts?: SpineInsert[];
        /**
         * Days in UTC rather than the browser's time zone, so that the server
         * and the hydrating browser group entries the same way.
         */
        utc?: boolean;
        ontraildelete?: (trailId: string) => void;
        ontrailupdate?: (trail: Trail) => void;
    }

    let { entries, inserts = [], utc = false, ontraildelete, ontrailupdate }: Props = $props();

    let positions = $derived(new Map(entries.map((entry, i) => [entry.id, i])));

    const ICONS: Record<FeedItem["type"], string> = {
        trail: "fa-route",
        list: "fa-list-ul",
        summit_log: "fa-mountain",
    };

    let days = $derived(groupByDay(entries, utc));

    function dayLabel(date: Date) {
        const today = new Date();
        if (dayKey(date, utc) === dayKey(today, utc)) {
            return $_("today");
        }
        if (dayKey(date, utc) === dayKey(previousDay(today, utc), utc)) {
            return $_("yesterday");
        }
        const sameYear = utc
            ? date.getUTCFullYear() === today.getUTCFullYear()
            : date.getFullYear() === today.getFullYear();
        return date.toLocaleDateString($locale ?? undefined, {
            weekday: "long",
            day: "numeric",
            month: "long",
            year: sameYear ? undefined : "numeric",
            timeZone: utc ? "UTC" : undefined,
        });
    }
</script>

<ol class="spine">
    {#each days as day (day.key)}
        <li class="spine-day">
            <h3 class="spine-day-label">
                <time datetime={day.date.toISOString()}>{dayLabel(day.date)}</time>
            </h3>
            <ol class="spine-entries">
                {#each day.entries as entry (entry.id)}
                    <li class="spine-entry">
                        <span class="spine-node" aria-hidden="true">
                            <i class="fa fa-fw {ICONS[entry.type]}"></i>
                        </span>
                        <FeedEntry {entry} {ontraildelete} {ontrailupdate}></FeedEntry>
                    </li>
                    {#each inserts.filter((insert) => insert.after === positions.get(entry.id)) as insert}
                        <li class="spine-entry spine-insert">
                            <span class="spine-node" aria-hidden="true">
                                <i class="fa fa-fw {insert.icon}"></i>
                            </span>
                            <div class="spine-insert-card">
                                {@render insert.content()}
                            </div>
                        </li>
                    {/each}
                {/each}
            </ol>
        </li>
    {/each}
</ol>

<style>
    .spine {
        position: relative;
        display: flow-root;
        padding-left: 2.75rem;
    }

    .spine::before {
        content: "";
        position: absolute;
        left: 0.8125rem;
        top: 0.5rem;
        bottom: 0;
        width: 2px;
        background: var(--home-line);
    }

    .spine-day + .spine-day {
        margin-top: 0.75rem;
    }

    .spine-day-label {
        position: relative;
        margin-bottom: 0.875rem;
        font-size: 0.8125rem;
        font-weight: 600;
        color: var(--home-fog);
    }

    .spine-day-label::before {
        content: "";
        position: absolute;
        left: -2.3125rem;
        top: 0.1875rem;
        width: 0.875rem;
        height: 0.875rem;
        border-radius: 9999px;
        background: var(--home-ground);
        border: 2px solid var(--home-fog);
    }

    /* A section that turns out to have nothing to show takes no room. */
    .spine-insert:not(:has(.side-section)) {
        display: none;
    }

    .spine-insert-card {
        border: 1px solid var(--home-line);
        border-radius: 1rem;
        background: var(--home-surface);
        padding: 0.875rem 1rem 1rem;
    }

    .spine-insert-card :global(.side-list > li:last-child) {
        border-bottom: none;
    }

    .spine-entry {
        position: relative;
        margin-bottom: 1.5rem;
    }

    .spine-node {
        position: absolute;
        left: -2.75rem;
        top: 0.125rem;
        width: 1.75rem;
        height: 1.75rem;
        display: grid;
        place-items: center;
        border-radius: 9999px;
        background: var(--home-band);
        border: 1px solid var(--home-line);
        color: var(--home-fog);
        font-size: 0.6875rem;
    }


    @media (max-width: 640px) {
        .spine {
            padding-left: 2.25rem;
        }

        .spine::before {
            left: 0.625rem;
        }

        .spine-day-label::before {
            left: -2rem;
        }

        .spine-node {
            left: -2.25rem;
            width: 1.375rem;
            height: 1.375rem;
            font-size: 0.5625rem;
        }
    }
</style>
