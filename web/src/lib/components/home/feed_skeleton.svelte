<script lang="ts">
    interface Props {
        count?: number;
    }

    let { count = 3 }: Props = $props();
</script>

<ol class="skel-spine" aria-hidden="true">
    {#each { length: count } as _}
        <li class="skel-entry">
            <span class="skel skel-node"></span>
            <div class="skel-head">
                <span class="skel skel-avatar"></span>
                <span class="skel skel-line" style:width="40%"></span>
            </div>
            <div class="skel-card">
                <span class="skel skel-media"></span>
                <div class="skel-body">
                    <span class="skel skel-line" style:width="55%" style:height="1rem"></span>
                    <span class="skel skel-line" style:width="70%"></span>
                    <span class="skel skel-line" style:width="35%"></span>
                </div>
            </div>
        </li>
    {/each}
</ol>

<style>
    .skel-spine {
        position: relative;
        display: flow-root;
        padding-left: 2.75rem;
    }

    .skel-spine::before {
        content: "";
        position: absolute;
        left: 0.8125rem;
        top: 0;
        bottom: 0;
        width: 2px;
        background: var(--home-line);
    }

    .skel-entry {
        position: relative;
        margin-bottom: 1.5rem;
    }

    .skel.skel-node {
        position: absolute;
        left: -2.75rem;
        top: 0.125rem;
        width: 1.75rem;
        height: 1.75rem;
        border-radius: 9999px;
    }

    .skel-head {
        display: flex;
        align-items: center;
        gap: 0.75rem;
        margin-bottom: 0.75rem;
    }

    .skel.skel-avatar {
        width: 2rem;
        height: 2rem;
        border-radius: 9999px;
        flex: none;
    }

    .skel-card {
        border: 1px solid var(--home-line);
        border-radius: 1rem;
        overflow: hidden;
    }

    .skel.skel-media {
        display: block;
        height: 12rem;
        border-radius: 0;
    }

    .skel-body {
        display: flex;
        flex-direction: column;
        gap: 0.5rem;
        padding: 0.875rem 1.125rem 1rem;
    }

    .skel-line {
        display: block;
        height: 0.75rem;
    }

    @media (max-width: 640px) {
        .skel-spine {
            padding-left: 2.25rem;
        }

        .skel-spine::before {
            left: 0.625rem;
        }

        .skel.skel-node {
            left: -2.25rem;
            width: 1.375rem;
            height: 1.375rem;
        }

        .skel.skel-media {
            height: 10rem;
        }
    }
</style>
