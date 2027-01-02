<script lang="ts">
    import type { List } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { placeDropdownMenu } from "#lib/util/dropdown_position.ts";
    import { _ } from "svelte-i18n";
    import { fly } from "svelte/transition";

    interface Props {
        subject: Trail | List;
        large?: boolean;
        floating?: boolean;
        type: "trail" | "list";
    }

    let { subject, large = false, type, floating = false }: Props = $props();

    let shareData = $derived.by(() =>
        type == "trail"
            ? (subject as Trail).expand?.trail_share_via_trail
            : (subject as List).expand?.list_share_via_list,
    );

    let showInfo: boolean = $state(false);
    let loading: boolean = $state(false);
    let subjectIsOwned: boolean = $derived(subject.author == $currentUser?.actor);
    let trigger: HTMLButtonElement | undefined = $state();
    const menuId = $props.id();

    // The pinned table cells establish stacking contexts and clip descendants.
    // A native popover can escape both while remaining part of the same DOM tree.
    function place(menu: HTMLUListElement) {
        menu.showPopover();
        function position() {
            if (!trigger) return;
            const toggle = trigger.getBoundingClientRect();
            const { left, top, maxHeight } = placeDropdownMenu({
                toggle,
                menu: { width: menu.offsetWidth, height: menu.scrollHeight + 2 },
                viewport: { width: document.documentElement.clientWidth, height: window.innerHeight },
                origin: { x: 0, y: 0 },
                gap: 0,
            });
            menu.style.left = `${left}px`;
            menu.style.top = `${top}px`;
            menu.style.maxHeight = maxHeight === null ? "" : `${maxHeight}px`;
        }
        position();
        const dismiss = () => { showInfo = false; };
        const escape = (event: KeyboardEvent) => { if (event.key === "Escape") dismiss(); };
        let frame: number | undefined;
        function checkVisibility() {
            frame = undefined;
            if (!trigger) return;
            position();
            const rect = trigger.getBoundingClientRect();
            const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
            if (!trigger.contains(hit)) dismiss();
        }
        function followTrigger() {
            if (!trigger || (document.activeElement !== trigger && !trigger.matches(":hover"))) return dismiss();
            // Give focus scrolling one frame to move the fallback header. Keep
            // the scheduled check even if more scroll events arrive meanwhile.
            if (frame !== undefined) return;
            frame = requestAnimationFrame(() => {
                position();
                frame = requestAnimationFrame(checkVisibility);
            });
        }
        const viewport = menu.closest(".viewport");
        viewport?.addEventListener("scroll", followTrigger);
        window.addEventListener("scroll", followTrigger);
        window.addEventListener("resize", followTrigger);
        window.addEventListener("keydown", escape);
        return () => {
            if (frame !== undefined) cancelAnimationFrame(frame);
            viewport?.removeEventListener("scroll", followTrigger);
            window.removeEventListener("scroll", followTrigger);
            window.removeEventListener("resize", followTrigger);
            window.removeEventListener("keydown", escape);
        };
    }
</script>

{#if floating}
    <div class="trail-share-info" role="group" onmouseenter={() => showInfo = true}
        onmouseleave={() => { if (document.activeElement !== trigger) showInfo = false; }}>
        <button type="button" bind:this={trigger} aria-label={$_("shared")}
            aria-expanded={showInfo} aria-controls={showInfo ? menuId : undefined}
            onfocus={() => showInfo = true} onblur={() => showInfo = false}
            onclick={event => { event.stopPropagation(); showInfo = true; }}>
            <i class="fa fa-share-nodes" aria-hidden="true"></i>
        </button>
        {#if showInfo}
            <ul id={menuId} popover="manual" {@attach place}
                class="fixed inset-auto m-0 max-w-[calc(100vw-1rem)] overflow-auto wrap-anywhere bg-menu-background border border-input-border rounded-xl shadow-md p-3 space-y-3 text-content">
                {@render contents()}
            </ul>
        {/if}
    </div>
{:else}
<div class="relative trail-share-info">
    <i
        class="fa fa-share-nodes"
        class:text-xl={large}
        role="button"
        tabindex="0"
        onmouseenter={() => (showInfo = true)}
        onmouseleave={() => (showInfo = false)}
    ></i>
    {#if showInfo}
        <ul
            class="menu absolute z-10 top-8 bg-menu-background border border-input-border rounded-xl shadow-md overflow-hidden p-3 space-y-3 text-content"
            in:fly={{ y: -10, duration: 150 }}
            out:fly={{ y: -10, duration: 150 }}
        >
            {@render contents()}
        </ul>
    {/if}
</div>
{/if}

{#snippet contents()}
            {#if loading}
                <div class="spinner spinner-dark"></div>
            {:else if shareData}
                {#if subjectIsOwned}
                    {#each shareData as share}
                        {#if share.expand}
                            <li>
                                <div class="flex items-center mr-8">
                                    <img
                                        class="rounded-full w-8 aspect-square mr-2"
                                        src={share.expand.actor.icon ||
                                            `https://api.dicebear.com/7.x/initials/svg?seed=${share.expand.actor.preferred_username}&backgroundType=gradientLinear`}
                                        alt="avatar"
                                    />
                                    <p class="font-semibold text-base">
                                        {`@${share.expand.actor.username}${share.expand.actor.is_local ? "" : "@" + share.expand.actor.domain}`}
                                    </p>
                                    <span class="mx-2 text-sm text-gray-500"
                                        >{$_("can")}</span
                                    >
                                    <p class="whitespace-nowrap text-base">
                                        {#if share.permission == "view"}
                                            <i class="fa fa-eye"></i>
                                        {:else}
                                            <i class="fa fa-pen"></i>
                                        {/if}
                                    </p>
                                </div>
                            </li>
                        {/if}
                    {/each}
                {:else if subject.expand?.author}
                    <li>
                        <p class="text-xs text-gray-500 mb-2">
                            {$_("shared-by")}
                        </p>
                        <div class="flex items-center mr-8">
                            <img
                                class="rounded-full w-8 aspect-square mr-2"
                                src={subject.expand.author.icon ||
                                    `https://api.dicebear.com/7.x/initials/svg?seed=${subject.expand.author.preferred_username}&backgroundType=gradientLinear`}
                                alt="avatar"
                            />
                            <p class="font-semibold">
                                {handleFromRecordWithIRI(subject)}
                            </p>
                        </div>
                        <p class="text-xs text-gray-500 mt-2">
                            {$_("you-can")}
                        </p>
                        <p class="whitespace-nowrap">
                            {#if shareData[0].permission == "view"}
                                <i class="fa fa-eye mr-1"></i>
                                {$_("view")}
                            {:else}
                                <i class="fa fa-pen mr-1"></i>
                                {$_("edit")}
                            {/if}
                        </p>
                    </li>
                {/if}
            {/if}
{/snippet}
