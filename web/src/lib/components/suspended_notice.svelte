<script lang="ts">
    import { _ } from "svelte-i18n";

    interface Props {
        // The handle the visitor opened. It is never read from the profile's data.
        handle: string;
    }

    let { handle }: Props = $props();

    const uid = $props.id();
</script>

<section
    class="border border-input-border bg-input-background dark:bg-background rounded-xl p-8 max-w-xl mx-auto text-center"
    aria-labelledby="{uid}-title"
    data-suspended-notice
>
    <i
        class="fa fa-user-slash text-2xl text-gray-500 dark:text-gray-400"
        aria-hidden="true"
    ></i>
    <h2
        id="{uid}-title"
        class="mt-6 text-base font-semibold leading-tight text-balance"
        tabindex="-1"
    >
        {$_("account-suspended")}
    </h2>
    <p class="mt-2 text-base text-gray-500 dark:text-gray-400">
        {$_("account-suspended-profile-hint")}
    </p>
    <p class="mt-1 text-sm text-gray-500 dark:text-gray-400 break-all">
        {handle}
    </p>
</section>
