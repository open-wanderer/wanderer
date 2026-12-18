<script lang="ts">
    import { page } from "$app/state";
    import Button from "#lib/components/base/button.svelte";
    import Modal from "#lib/components/base/modal.svelte";
    import Textarea from "#lib/components/base/textarea.svelte";
    import BlockEffects from "#lib/components/block/block_effects.svelte";
    import { MAX_BLOCKS } from "#lib/models/block.ts";
    import { MAX_REPORT_COMMENT, type ReportCategory, type ReportKind } from "#lib/models/report.ts";
    import { runBlock } from "#lib/stores/block_dialog_store.svelte.ts";
    import type { ReportTarget } from "#lib/stores/report_dialog_store.svelte.ts";
    import { ReportError, report_forward_host, reports_create, type ReportErrorCode } from "#lib/stores/report_store.ts";
    import { finishBlock, showBlockError } from "#lib/util/block_util.ts";
    import { onDestroy, onMount, tick, untrack } from "svelte";
    import { _ } from "svelte-i18n";
    import ReportCategoryGroup from "./report_category_group.svelte";
    import ReportImageField from "./report_image_field.svelte";
    import ReportRecipient from "./report_recipient.svelte";

    interface Props {
        target: ReportTarget;
        onclose?: (options?: { restoreFocus?: boolean }) => void;
    }

    let { target, onclose }: Props = $props();

    const uid = $props.id();
    const formId = `${uid}-form`;
    const sendId = `${uid}-send`;
    const targetId = `${uid}-target`;
    const leadId = `${uid}-lead`;
    const commentId = `${uid}-comment`;
    const commentHintId = `${uid}-comment-hint`;
    const commentErrorId = `${uid}-comment-error`;
    const counterId = `${uid}-counter`;
    const blockId = `${uid}-block`;
    const doneId = `${uid}-done`;
    const alertId = `${uid}-alert`;
    const forwardId = `${uid}-forward`;
    const forwardHintId = `${uid}-forward-hint`;
    const COUNTER_FROM = 100;

    const titles: Record<ReportKind, string> = {
        trail: "report-trail",
        list: "report-list",
        summit_log: "report-summit-log",
        comment: "report-comment",
        actor: "report-profile",
    };

    // Where each refusal is shown and what receives focus afterwards. The send
    // button is disabled while the request runs, so focus is set once it is enabled again.
    const refusals: Record<
        ReportErrorCode,
        { key: string; place: "footer" | "comment" | "image"; focus: "send" | "category" | "comment" | "image" }
    > = {
        duplicate: { key: "report-error-duplicate", place: "footer", focus: "category" },
        rate_limited: { key: "report-error-rate-limited", place: "footer", focus: "send" },
        unavailable: { key: "report-error-unavailable", place: "footer", focus: "send" },
        own_content: { key: "report-error-own", place: "footer", focus: "send" },
        generic: { key: "report-error-generic", place: "footer", focus: "send" },
        comment_long: { key: "report-error-comment-long", place: "comment", focus: "comment" },
        comment_required: { key: "report-error-comment-required", place: "comment", focus: "comment" },
        image_type: { key: "report-error-image-type", place: "image", focus: "image" },
        image_size: { key: "report-error-image-size", place: "image", focus: "image" },
    };

    let modal: Modal | undefined = $state();
    let categoryGroup: ReportCategoryGroup | undefined = $state();
    let imageField: ReportImageField | undefined = $state();

    let stage: "form" | "sent" = $state("form");
    let category: ReportCategory | "" = $state("");
    let comment = $state("");
    let image: File | null = $state(null);
    let converting = $state(false);
    let categoryError = $state("");
    let commentError = $state("");
    let imageError = $state("");
    let failure = $state("");
    let failureCode: ReportErrorCode | "" = $state("");
    let sending = $state(false);
    let blocking = $state(false);
    let blockLimitReached = $state(false);
    let forward = $state(false);
    let forwardHost = $state("");
    let request: AbortController | undefined;
    let forwardRequest: AbortController | undefined;
    let closed = false;
    // Set when a block ends the dialog, since the surface that shows the block takes focus itself.
    let restoreFocus = true;

    let remaining = $derived(MAX_REPORT_COMMENT - comment.length);
    let describedBy = $derived(
        [commentHintId, counterId, commentError ? commentErrorId : ""].filter(Boolean).join(" "),
    );

    onMount(() => {
        modal?.openModal();
        tick().then(() => categoryGroup?.focusFirst());
    });

    onDestroy(() => {
        closed = true;
        request?.abort();
        forwardRequest?.abort();
    });

    /** The server part of an account name, or "" when it is on this host or names none. */
    function remoteHost(acct: string): string {
        const at = acct.lastIndexOf("@");
        if (at <= 0) return "";
        const host = acct.slice(at + 1);
        return host.toLowerCase() === page.url.hostname.toLowerCase() ? "" : host;
    }

    // Only the server knows whether everything a forwarded report would name is public.
    $effect(() => {
        const { kind, id, acct } = target;
        forward = false;
        forwardHost = "";
        if (!untrack(() => remoteHost(acct))) return;

        const controller = (forwardRequest = new AbortController());
        report_forward_host(kind, id, (url, init) => fetch(url, { ...init, signal: controller.signal })).then((host) => {
            if (!controller.signal.aborted) forwardHost = host;
        });
        return () => controller.abort();
    });

    // An error line goes away once its field changes.
    $effect(() => {
        category;
        categoryError = "";
    });
    $effect(() => {
        comment;
        commentError = "";
    });
    $effect(() => {
        image;
        imageError = "";
    });
    // A duplicate stays until another category is chosen or the next send.
    $effect(() => {
        category;
        untrack(() => {
            if (failureCode === "duplicate") clearFailure();
        });
    });

    function clearFailure() {
        failure = "";
        failureCode = "";
    }

    async function refuse(cause: unknown) {
        const code = cause instanceof ReportError && Object.hasOwn(refusals, cause.code) ? cause.code : "generic";
        const { key, place, focus } = refusals[code];
        const message = $_(key, { values: { limit: MAX_REPORT_COMMENT } });

        if (place === "comment") commentError = message;
        else if (place === "image") imageError = message;
        else {
            failure = message;
            failureCode = code;
        }
        sending = false;
        await tick();
        if (closed) return;

        if (focus === "category") categoryGroup?.focusFirst();
        else if (focus === "comment") document.getElementById(commentId)?.focus();
        else if (focus === "image") imageField?.focus();
        else document.getElementById(sendId)?.focus();
    }

    async function submit(event: SubmitEvent) {
        event.preventDefault();
        if (sending || converting) return;

        const chosen = category;
        categoryError = chosen ? "" : $_("report-error-category-required");
        commentError = comment.trim() ? "" : $_("report-error-comment-required");
        if (!chosen) {
            categoryGroup?.focusFirst();
            return;
        }
        if (commentError) {
            document.getElementById(commentId)?.focus();
            return;
        }

        clearFailure();
        imageError = "";
        sending = true;
        const current = (request = new AbortController());
        try {
            await reports_create(
                { kind: target.kind, id: target.id, category: chosen, comment, image, forward: !!forwardHost && forward },
                { share: page.url.searchParams.get("share") ?? undefined, signal: current.signal },
            );
        } catch (cause) {
            if (current.signal.aborted || closed) return;
            await refuse(cause);
            return;
        }
        if (current.signal.aborted || closed) return;
        sending = false;
        stage = "sent";
        await tick();
        modal?.focusTitle();
    }

    async function blockAuthor() {
        if (blocking) return;
        const current = target;
        clearFailure();
        blocking = true;
        const result = await runBlock(current.authorId);
        blocking = false;

        if (result.outcome === "busy") return;
        if (result.outcome === "blocked") {
            if (!closed) {
                restoreFocus = false;
                modal?.closeModal();
            }
            await tick();
            await finishBlock(result.block, current.acct, current.onblocked);
            return;
        }

        // A dialog that was dismissed meanwhile has no place left for the message.
        if (closed) {
            showBlockError(result.outcome);
            return;
        }
        blockLimitReached = result.outcome === "limit";
        failure = $_(result.outcome === "limit" ? "error-blocking-user-limit" : "error-blocking-user", {
            values: { limit: MAX_BLOCKS },
        });
        await tick();
        if (!closed) document.getElementById(blockLimitReached ? doneId : blockId)?.focus();
    }

    function handleClose() {
        closed = true;
        request?.abort();
        forwardRequest?.abort();
        onclose?.({ restoreFocus });
    }
</script>

<Modal
    bind:this={modal}
    id="{uid}-report-dialog"
    title={stage === "sent" ? $_("report-sent-title") : $_(titles[target.kind])}
    describedby={stage === "sent" ? leadId : targetId}
    locked={blocking}
    size="w-[calc(100%-2rem)] max-w-xl"
    onclose={handleClose}
>
    {#snippet content()}
        <div id={leadId} role="status" class="empty:-mb-4">
            {#if stage === "sent"}
                <p>{$_("report-sent-lead")}</p>
            {/if}
        </div>
        {#if stage === "sent"}
            {#if !target.authorBlocked}
                <div
                    class="{failure
                        ? 'max-h-[max(12rem,calc(100dvh-24rem))]'
                        : 'max-h-[max(12rem,calc(100dvh-14rem))]'} overflow-y-auto space-y-4"
                >
                    <p class="wrap-anywhere">
                        {$_("report-sent-block-lead", { values: { acct: target.acct } })}
                    </p>
                    <BlockEffects />
                </div>
            {/if}
        {:else}
            <form id={formId} novalidate aria-busy={sending} onsubmit={submit}>
                <fieldset disabled={sending} class="min-w-0">
                    <!-- A footer message makes the dialog taller; the body gives that room back so
                         header and buttons stay inside the window. -->
                    <div
                        class="{failure
                            ? 'max-h-[max(12rem,calc(100dvh-24rem))]'
                            : 'max-h-[max(12rem,calc(100dvh-14rem))]'} overflow-y-auto px-1 -mx-1 py-1 -my-1 space-y-4"
                    >
                        <div
                            id={targetId}
                            class="border border-input-border bg-input-background rounded-lg px-4 py-2"
                        >
                            <p class="text-base font-semibold line-clamp-2 wrap-anywhere">
                                {target.title}
                            </p>
                            {#if target.acct}
                                <p class="text-sm text-gray-500 dark:text-gray-400 break-all">
                                    {target.kind === "actor"
                                        ? target.acct
                                        : $_("report-target-by", { values: { acct: target.acct } })}
                                </p>
                            {/if}
                        </div>
                        <ReportCategoryGroup
                            bind:this={categoryGroup}
                            bind:value={category}
                            error={categoryError}
                            disabled={sending}
                            describedby={failureCode === "duplicate" ? alertId : undefined}
                        />
                        <div>
                            <label for={commentId} class="block text-base font-semibold">
                                {$_("report-comment-label")}<span aria-hidden="true"> *</span>
                            </label>
                            <p id={commentHintId} class="mt-1 text-sm text-gray-500 dark:text-gray-400">
                                {$_("report-comment-hint")}
                            </p>
                            <div class="mt-2">
                                <Textarea
                                    id={commentId}
                                    name="comment"
                                    rows={5}
                                    maxlength={MAX_REPORT_COMMENT}
                                    required
                                    disabled={sending}
                                    invalid={!!commentError}
                                    describedby={describedBy}
                                    bind:value={comment}
                                    extraClasses="focus:ring-4! ring-input-ring"
                                />
                            </div>
                            <div class="mt-1 flex justify-between gap-4 text-sm">
                                <p id={commentErrorId} class="text-red-600 dark:text-red-400">
                                    {#if commentError}
                                        <span class="flex items-start gap-1">
                                            <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
                                            <span>{commentError}</span>
                                        </span>
                                    {/if}
                                </p>
                                <p
                                    id={counterId}
                                    class="ml-auto shrink-0 text-right {remaining <= 0
                                        ? 'text-red-600 dark:text-red-400'
                                        : 'text-gray-500 dark:text-gray-400'}"
                                >
                                    {#if remaining <= COUNTER_FROM}
                                        {#if remaining <= 0}
                                            <i class="fa fa-circle-exclamation" aria-hidden="true"></i>
                                        {/if}
                                        {$_("report-comment-remaining", { values: { n: remaining } })}
                                    {/if}
                                </p>
                            </div>
                        </div>
                        <ReportImageField
                            bind:this={imageField}
                            bind:file={image}
                            bind:converting
                            error={imageError}
                            disabled={sending}
                        />
                        {#if forwardHost}
                            <div>
                                <label
                                    for={forwardId}
                                    class="flex items-start gap-2 cursor-pointer has-focus-visible:ring-4 ring-input-ring rounded"
                                >
                                    <input
                                        id={forwardId}
                                        type="checkbox"
                                        bind:checked={forward}
                                        aria-describedby={forwardHintId}
                                        class="mt-1.5 w-4 h-4 shrink-0 accent-primary dark:accent-white border-input-border"
                                    />
                                    <span class="min-w-0 text-base wrap-anywhere">
                                        {$_("report-forward-label", { values: { host: forwardHost } })}
                                    </span>
                                </label>
                                <p
                                    id={forwardHintId}
                                    class="mt-1 ps-6 text-sm text-gray-500 dark:text-gray-400 wrap-anywhere"
                                >
                                    {$_("report-forward-hint", { values: { host: forwardHost } })}
                                </p>
                            </div>
                        {/if}
                        <ReportRecipient />
                    </div>
                </fieldset>
            </form>
        {/if}
    {/snippet}
    {#snippet footer({ closeModal })}
        <div id={alertId} role="alert" class="text-sm text-red-600 dark:text-red-400" class:mb-4={failure}>
            {#if failure}
                <p class="flex items-start gap-1">
                    <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
                    <span>{failure}</span>
                </p>
            {/if}
        </div>
        <div role="status" class="sr-only">
            {sending ? $_("report-sending") : blocking ? $_("report-blocking") : ""}
        </div>
        <div class="flex flex-wrap items-center gap-4" aria-busy={blocking}>
            {#if stage === "form"}
                <button type="button" class="btn-secondary min-h-10" onclick={closeModal}>
                    {$_("cancel")}
                </button>
                <Button id={sendId} type="submit" form={formId} primary loading={sending} disabled={converting}>
                    {$_("report-send")}
                </Button>
            {:else}
                <button
                    id={doneId}
                    type="button"
                    class="btn-primary min-h-10"
                    disabled={blocking}
                    onclick={closeModal}
                >
                    {$_("done")}
                </button>
                {#if !target.authorBlocked}
                    <Button
                        id={blockId}
                        type="button"
                        secondary
                        extraClasses="min-h-10"
                        loading={blocking}
                        disabled={blockLimitReached}
                        onclick={blockAuthor}
                    >
                        {$_("block-user")}
                    </Button>
                {/if}
            {/if}
        </div>
    {/snippet}
</Modal>
