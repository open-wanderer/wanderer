<script lang="ts">
    import { page } from "$app/state";
    import Button from "#lib/components/base/button.svelte";
    import Modal from "#lib/components/base/modal.svelte";
    import Textarea from "#lib/components/base/textarea.svelte";
    import type { ReportCategory } from "#lib/models/report.ts";
    import type { ReportTarget } from "#lib/stores/report_dialog_store.svelte.ts";
    import { reports_create } from "#lib/stores/report_store.ts";
    import { onMount, tick } from "svelte";
    import { _ } from "svelte-i18n";
    import ReportCategoryGroup from "./report_category_group.svelte";

    interface Props {
        target: ReportTarget;
        onclose?: () => void;
    }

    let { target, onclose }: Props = $props();

    const uid = $props.id();
    const formId = `${uid}-form`;
    const sendId = `${uid}-send`;

    let modal: Modal | undefined = $state();
    let categoryGroup: ReportCategoryGroup | undefined = $state();
    let confirmation: HTMLDivElement | undefined = $state();

    let stage: "form" | "sent" = $state("form");
    let category: ReportCategory | "" = $state("");
    let comment = $state("");
    let categoryError = $state("");
    let commentError = $state("");
    let failure = $state("");
    let sending = $state(false);
    let request: AbortController | undefined;

    onMount(() => modal?.openModal());

    // An error line goes away once its field changes.
    $effect(() => {
        category;
        categoryError = "";
    });
    $effect(() => {
        comment;
        commentError = "";
    });

    function focusSend() {
        document.getElementById(sendId)?.focus();
    }

    async function submit(event: SubmitEvent) {
        event.preventDefault();
        if (sending) return;

        const chosen = category;
        categoryError = chosen ? "" : $_("report-error-category-required");
        commentError = comment.trim() ? "" : $_("report-error-comment-required");
        if (!chosen) {
            categoryGroup?.focusFirst();
            return;
        }
        if (commentError) {
            document.getElementById(`${uid}-comment`)?.querySelector("textarea")?.focus();
            return;
        }

        failure = "";
        sending = true;
        const current = (request = new AbortController());
        try {
            await reports_create(
                { kind: target.kind, id: target.id, category: chosen, comment },
                { share: page.url.searchParams.get("share") ?? undefined, signal: current.signal },
            );
        } catch {
            if (current.signal.aborted) return;
            failure = $_("report-error-generic");
            sending = false;
            await tick();
            focusSend();
            return;
        }
        sending = false;
        stage = "sent";
        await tick();
        confirmation?.focus();
    }

    function handleClose() {
        request?.abort();
        onclose?.();
    }
</script>

<Modal
    bind:this={modal}
    id="{uid}-report-dialog"
    title={stage === "sent" ? $_("report-sent-title") : $_(`report-${target.kind}`)}
    size="w-[calc(100%-2rem)] max-w-xl"
    onclose={handleClose}
>
    {#snippet content()}
        <div bind:this={confirmation} role="status" tabindex="-1" class="outline-none empty:-mb-4">
            {#if stage === "sent"}
                <p>{$_("report-sent-lead")}</p>
            {/if}
        </div>
        {#if stage === "form"}
            <form id={formId} novalidate aria-busy={sending} onsubmit={submit}>
                <fieldset disabled={sending} class="min-w-0">
                    <div class="max-h-[calc(100dvh-14rem)] overflow-y-auto px-1 -mx-1 py-1 -my-1 space-y-4">
                        <div
                            class="border border-input-border bg-input-background rounded-lg px-4 py-2"
                        >
                            <p class="text-base font-semibold line-clamp-2 wrap-anywhere">
                                {target.title}
                            </p>
                            {#if target.acct}
                                <p class="text-sm text-gray-500 dark:text-gray-400 break-all">
                                    {$_("report-target-by", { values: { acct: target.acct } })}
                                </p>
                            {/if}
                        </div>
                        <ReportCategoryGroup
                            bind:this={categoryGroup}
                            bind:value={category}
                            error={categoryError}
                        />
                        <div id="{uid}-comment">
                            <label class="block">
                                <span class="block text-base font-semibold mb-2">
                                    {$_("report-comment-label")}<span aria-hidden="true"> *</span>
                                </span>
                                <Textarea
                                    name="comment"
                                    rows={5}
                                    bind:value={comment}
                                    extraClasses="focus:ring-4! ring-input-ring {commentError
                                        ? 'border-red-400'
                                        : ''}"
                                />
                            </label>
                            {#if commentError}
                                <p
                                    class="mt-1 flex items-start gap-1 text-sm text-red-600 dark:text-red-400"
                                >
                                    <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
                                    <span>{commentError}</span>
                                </p>
                            {/if}
                        </div>
                    </div>
                </fieldset>
            </form>
        {/if}
    {/snippet}
    {#snippet footer({ closeModal })}
        <div role="alert" class="text-sm text-red-600 dark:text-red-400" class:mb-4={failure}>
            {#if failure}
                <p class="flex items-start gap-1">
                    <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
                    <span>{failure}</span>
                </p>
            {/if}
        </div>
        <div class="flex flex-wrap items-center gap-4">
            {#if stage === "form"}
                <button type="button" class="btn-secondary min-h-10" onclick={closeModal}>
                    {$_("cancel")}
                </button>
                <Button id={sendId} type="submit" form={formId} primary loading={sending}>
                    {$_("report-send")}
                </Button>
            {:else}
                <button type="button" class="btn-primary min-h-10" onclick={closeModal}>
                    {$_("done")}
                </button>
            {/if}
        </div>
    {/snippet}
</Modal>
