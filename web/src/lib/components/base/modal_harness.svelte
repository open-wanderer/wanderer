<script module lang="ts">
    export interface ModalHarnessApi {
        openModal: () => void;
        focusTitle: () => void;
        setTitle: (title: string) => void;
        setLocked: (locked: boolean) => void;
    }
</script>

<script lang="ts">
    import { untrack } from "svelte";
    import Modal from "./modal.svelte";

    interface Props {
        api: ModalHarnessApi;
        id?: string;
        title?: string;
        describedby?: string;
        locked?: boolean;
        onclose?: () => void;
    }

    const props: Props = $props();

    let modal: Modal | undefined = $state();
    let title = $state(untrack(() => props.title ?? "Title"));
    let locked = $state(untrack(() => props.locked ?? false));

    const api = untrack(() => props.api);
    api.openModal = () => modal?.openModal();
    api.focusTitle = () => modal?.focusTitle();
    api.setTitle = (value) => (title = value);
    api.setLocked = (value) => (locked = value);
</script>

<Modal
    bind:this={modal}
    id={props.id ?? "harness"}
    {title}
    describedby={props.describedby}
    {locked}
    onclose={props.onclose}
>
    {#snippet content()}
        <p id="harness-description">Description</p>
    {/snippet}
    {#snippet footer()}
        <button type="button">Action</button>
    {/snippet}
</Modal>
