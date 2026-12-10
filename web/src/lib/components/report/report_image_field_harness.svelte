<script module lang="ts">
    export interface ImageFieldProbe {
        file: File | null;
        converting: boolean;
        focus: () => void;
    }
</script>

<script lang="ts">
    import { untrack } from "svelte";
    import ReportImageField from "./report_image_field.svelte";

    interface Props {
        probe: ImageFieldProbe;
        error?: string;
        disabled?: boolean;
    }

    const props: Props = $props();

    let field: ReportImageField | undefined = $state();
    let file: File | null = $state(null);
    let converting = $state(false);

    // The test reads the bound values through the probe it handed in.
    const probe = untrack(() => props.probe);
    Object.defineProperties(probe, {
        file: { get: () => file, configurable: true },
        converting: { get: () => converting, configurable: true },
    });
    probe.focus = () => field?.focus();
</script>

<ReportImageField bind:this={field} bind:file bind:converting error={props.error} disabled={props.disabled} />
