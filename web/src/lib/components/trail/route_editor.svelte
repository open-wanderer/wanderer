<script lang="ts">
    import type {
        RoutingOptions,
        ValhallaBicycleCostingOptions,
    } from "#lib/models/valhalla.ts";
    import { valhallaStore } from "#lib/stores/valhalla_store.svelte.ts";
    import type { EditorElevationButton } from "#lib/util/editor_elevation.ts";
    import {
        formatDistance,
        formatElevation,
        formatSpeed,
        formatTimeHHMM,
    } from "#lib/util/format_util.ts";
    import { _ } from "svelte-i18n";
    import { slide } from "svelte/transition";
    import Button from "../base/button.svelte";
    import DoubleSlider from "../base/double_slider.svelte";
    import Select, { type SelectItem } from "../base/select.svelte";
    import Slider from "../base/slider.svelte";
    import Toggle from "../base/toggle.svelte";
    interface Props {
        options: RoutingOptions;
        onReverse: () => void;
        onReset: () => void;
        onCropToggle: (active: boolean) => void;
        onUpdateCropRange: (data: [number, number]) => void;
        onCrop: () => void;
        /**
         * Totals for the pending, uncommitted crop, shown in the crop panel.
         * `null` while no valid preview has resolved. These deliberately live
         * here rather than in the trail form: until the user confirms, the form
         * must keep showing the committed route's numbers.
         */
        cropPreviewTotals?: {
            distance?: number;
            duration?: number;
            elevationGain?: number;
            elevationLoss?: number;
        } | null;
        /** "hidden" hides the elevation panel. */
        elevationButton: EditorElevationButton;
        elevationBusy?: boolean;
        onElevationButton: () => void;
        onUndo: () => void;
        onRedo: () => void;
        showWaypoints?: boolean;
        resetLabel?: string;
        resetAriaLabel?: string;
    }

    let {
        options = $bindable(),
        onReverse,
        onReset,
        onCropToggle,
        onUpdateCropRange,
        onCrop,
        cropPreviewTotals = null,
        elevationButton,
        elevationBusy = false,
        onElevationButton,
        onUndo,
        onRedo,
        showWaypoints = $bindable(true),
        resetLabel = "reset",
        resetAriaLabel = "reset-route",
    }: Props = $props();

    const modesOfTransport: SelectItem[] = [
        { text: $_("hiking"), value: "pedestrian" },
        { text: $_("cycling"), value: "bicycle" },
        { text: $_("driving"), value: "auto" },
    ];

    const bikeTypes: SelectItem[] = [
        { text: $_("hybrid"), value: "Hybrid" },
        { text: $_("road"), value: "Road" },
        { text: $_("cross"), value: "Cross" },
        { text: $_("mountain"), value: "Mountain" },
    ];

    if (!options.pedestrianOptions) {
        options.pedestrianOptions = {
            max_hiking_difficulty: 6,
            walking_speed: 5.1,
            use_hills: 1,
            shortest: false,
        };
    }

    if (!options.bicycleOptions) {
        options.bicycleOptions = {
            bicycle_type: "Hybrid",
            cycling_speed: 20,
            use_roads: 0.5,
            use_hills: 0.5,
            avoid_bad_surfaces: 0.25,
            shortest: false,
        };
    }

    if (!options.autoOptions) {
        options.autoOptions = {
            width: 1.6,
            height: 1.9,
            top_speed: 140,
            fixed_speed: 0,
            shortest: false,
        };
    }

    $effect(() => {
        if (!options.autoRouting) {
            showSettings = false;
        }
    });

    let showSettings = $state(false);
    let editRoute = $state(false);
    let crop = $state(false);
    let recalculateElevationData = $state(false);

    // svelte-ignore non_reactive_update
    let cycleSpeedSlider: Slider;

    function adjustSpeeddependingOnBikeType(
        type: ValhallaBicycleCostingOptions["bicycle_type"],
    ) {
        switch (type) {
            case "City":
            case "Hybrid":
                cycleSpeedSlider?.set(18);
                break;
            case "Road":
                cycleSpeedSlider?.set(25);
                break;
            case "Cross":
                cycleSpeedSlider?.set(20);
                break;
            case "Mountain":
                cycleSpeedSlider?.set(16);
                break;
            default:
                break;
        }
    }

    function togglePanels(_edit: boolean, _crop: boolean, _recalc: boolean) {
        recalculateElevationData = _recalc;
        crop = _crop;
        editRoute = _edit;
        // Reported synchronously, before the panel renders. It used to be
        // deferred behind `await tick()`, which meant DoubleSlider's
        // mount-time update event reached the parent FIRST and this call
        // then clobbered the visibility the parent had just derived from it.
        // The parent now treats this purely as panel state and derives marker
        // visibility itself, so ordering no longer matters — but reporting it
        // synchronously keeps the two in step regardless.
        onCropToggle(_crop);
    }
</script>

<div class="flex gap-x-2 items-start">
    <div class="flex flex-col gap-y-1 p-1 bg-background rounded-md my-2">
        <button
            class="btn-icon"
            class:bg-secondary-hover={editRoute}
            aria-label="edit route"
            onclick={() => togglePanels(!editRoute, false, false)}><i class="fa fa-route text-sm"></i></button
        >
        <button
            class="btn-icon"
            class:bg-secondary-hover={crop}
            aria-label="crop route"
            onclick={() => togglePanels(false, !crop, false)}><i class="fa fa-scissors text-sm"></i></button
        >
        {#if elevationButton.kind !== "hidden"}
            <button
                class="btn-icon"
                class:bg-secondary-hover={recalculateElevationData}
                aria-label="recalculate elevation data"
                onclick={() => togglePanels(false, false, !recalculateElevationData)}><i class="fa fa-mountain text-sm"></i></button
            >
        {/if}
        <button
            class="btn-icon tooltip"
            class:bg-secondary-hover={showWaypoints}
            type="button"
            aria-label={$_("waypoints", { values: { n: 2 } })}
            data-title={$_("waypoints", { values: { n: 2 } })}
            onclick={() => (showWaypoints = !showWaypoints)}
            ><i class="fa fa-location-dot text-sm"></i></button
        >
        <button
            class="btn-icon tooltip hover:text-red-500"
            type="button"
            onclick={() => onReset()}
            aria-label={$_(resetAriaLabel)}
            data-title={$_(resetLabel)}><i class="fa fa-trash text-sm"></i></button
        >
        <button
            class="btn-icon"
            class:text-gray-500={valhallaStore.undoStack.length == 0}
            disabled={valhallaStore.undoStack.length == 0}
            aria-label="undo route action"
            onclick={onUndo}><i class="fa fa-undo text-sm"></i></button
        >
        <button
            class="btn-icon"
            class:text-gray-500={valhallaStore.redoStack.length == 0}
            disabled={valhallaStore.redoStack.length == 0}
            aria-label="redo route action"
            onclick={onRedo}><i class="fa fa-redo text-sm"></i></button
        >
    </div>

    {#if editRoute}
        <div class=" pt-2 pb-3 px-4 my-2 rounded-xl bg-background shadow-xl">
            <Toggle
                bind:value={options.autoRouting}
                label={$_("enable-auto-routing")}
            ></Toggle>
            <Select
                items={modesOfTransport}
                bind:value={options.modeOfTransport}
                disabled={!options.autoRouting}
                label={$_("activity", { values: { n: 1 } })}
            ></Select>
            <div class="flex items-center gap-4 mt-4">
                <button
                    class="btn-icon tooltip"
                    type="button"
                    onclick={() => onReverse()}
                    aria-label="Reverse trail direction"
                    data-title={$_("reverse-direction")}
                    ><i class="fa fa-arrow-right-arrow-left"></i></button
                >
                <button
                    class="btn-icon tooltip"
                    type="button"
                    disabled={!options.autoRouting}
                    onclick={() => (showSettings = !showSettings)}
                    data-title={$_("more-route-settings")}
                    aria-label="Toggle routing settings"
                    ><i
                        class="fa fa-cogs"
                        class:text-gray-500={!options.autoRouting}
                    ></i></button
                >
            </div>
            {#if showSettings}
                <div in:slide out:slide>
                    {#if options.modeOfTransport === "pedestrian" && options.pedestrianOptions}
                        <p class="text-sm font-medium pb-1">
                            {$_("walking-speed")}
                        </p>
                        <Slider
                            minValue={0.5}
                            maxValue={25}
                            bind:currentValue={
                                options.pedestrianOptions.walking_speed
                            }
                        ></Slider>
                        <p class="text-sm text-end">
                            {formatSpeed(
                                options.pedestrianOptions.walking_speed! / 3.6,
                            )}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">{$_("use-hills")}</p>
                        <Slider
                            minValue={0}
                            maxValue={1}
                            step={0.1}
                            bind:currentValue={
                                options.pedestrianOptions!.use_hills
                            }
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.pedestrianOptions.use_hills?.toFixed(2)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">
                            {$_("max-hiking-difficulty")}
                        </p>
                        <Slider
                            minValue={0}
                            maxValue={6}
                            step={1}
                            bind:currentValue={
                                options.pedestrianOptions!.max_hiking_difficulty
                            }
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.pedestrianOptions.max_hiking_difficulty?.toFixed(
                                0,
                            )}
                        </p>
                        <hr class="border-input-border my-3" />
                        <Toggle
                            label={$_("shortest")}
                            bind:value={options.pedestrianOptions.shortest}
                        ></Toggle>
                    {:else if options.modeOfTransport === "bicycle" && options.bicycleOptions}
                        <Select
                            items={bikeTypes}
                            label={$_("bike-type")}
                            onchange={(v) => adjustSpeeddependingOnBikeType(v)}
                            bind:value={options.bicycleOptions.bicycle_type}
                        ></Select>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium pb-1">
                            {$_("cycling-speed")}
                        </p>
                        <Slider
                            minValue={5}
                            maxValue={50}
                            bind:currentValue={
                                options.bicycleOptions.cycling_speed
                            }
                            bind:this={cycleSpeedSlider}
                        ></Slider>
                        <p class="text-sm text-end">
                            {formatSpeed(
                                options.bicycleOptions.cycling_speed! / 3.6,
                            )}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">{$_("use-hills")}</p>
                        <Slider
                            minValue={0}
                            maxValue={1}
                            step={0.05}
                            bind:currentValue={options.bicycleOptions.use_hills}
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.bicycleOptions.use_hills?.toFixed(2)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">{$_("use-roads")}</p>
                        <Slider
                            minValue={0}
                            maxValue={1}
                            step={0.05}
                            bind:currentValue={options.bicycleOptions.use_roads}
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.bicycleOptions.use_roads?.toFixed(2)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">
                            {$_("avoid-bad-surfaces")}
                        </p>
                        <Slider
                            minValue={0}
                            maxValue={1}
                            step={0.05}
                            bind:currentValue={
                                options.bicycleOptions.avoid_bad_surfaces
                            }
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.bicycleOptions.avoid_bad_surfaces?.toFixed(
                                2,
                            )}
                        </p>
                        <hr class="border-input-border my-3" />
                        <Toggle
                            label={$_("shortest")}
                            bind:value={options.bicycleOptions.shortest}
                        ></Toggle>
                    {:else if options.modeOfTransport === "auto" && options.autoOptions}
                        <p class="text-sm font-medium pb-1">
                            {$_("fixed-speed")}
                        </p>
                        <Slider
                            minValue={0}
                            maxValue={252}
                            step={1}
                            bind:currentValue={options.autoOptions.fixed_speed}
                        ></Slider>
                        <p class="text-sm text-end">
                            {formatSpeed(
                                options.autoOptions.fixed_speed! / 3.6,
                            )}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">{$_("top-speed")}</p>
                        <Slider
                            minValue={10}
                            maxValue={252}
                            step={1}
                            bind:currentValue={options.autoOptions.top_speed}
                        ></Slider>
                        <p class="text-sm text-end">
                            {formatSpeed(options.autoOptions.top_speed! / 3.6)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">
                            {$_("car")}
                            {$_("width")}
                        </p>
                        <Slider
                            minValue={1}
                            maxValue={10}
                            step={0.1}
                            bind:currentValue={options.autoOptions.width}
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.autoOptions.width?.toFixed(1)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <p class="text-sm font-medium">
                            {$_("car")}
                            {$_("height")}
                        </p>
                        <Slider
                            minValue={1}
                            maxValue={10}
                            step={0.1}
                            bind:currentValue={options.autoOptions.height}
                        ></Slider>
                        <p class="text-sm text-end">
                            {options.autoOptions.height?.toFixed(1)}
                        </p>
                        <hr class="border-input-border my-3" />
                        <Toggle
                            label={$_("shortest")}
                            bind:value={options.autoOptions.shortest}
                        ></Toggle>
                    {/if}
                </div>
            {/if}
        </div>
    {/if}

    {#if crop}
        <div
            class="p-4 my-2 rounded-xl bg-background shadow-xl min-w-72 flex flex-col"
        >
            <DoubleSlider onupdate={onUpdateCropRange}></DoubleSlider>
            {#if cropPreviewTotals}
                <dl
                    class="grid grid-cols-2 gap-x-4 gap-y-1 my-3 text-sm"
                    aria-label={$_("crop")}
                >
                    <dt class="text-gray-500">{$_("distance")}</dt>
                    <dd class="font-medium text-right">
                        {formatDistance(cropPreviewTotals.distance)}
                    </dd>
                    <dt class="text-gray-500">{$_("duration")}</dt>
                    <dd class="font-medium text-right">
                        {formatTimeHHMM(cropPreviewTotals.duration)}
                    </dd>
                    <dt class="text-gray-500">{$_("elevation-gain")}</dt>
                    <dd class="font-medium text-right">
                        {formatElevation(cropPreviewTotals.elevationGain)}
                    </dd>
                    <dt class="text-gray-500">{$_("elevation-loss")}</dt>
                    <dd class="font-medium text-right">
                        {formatElevation(cropPreviewTotals.elevationLoss)}
                    </dd>
                </dl>
            {/if}
            <button
                class="btn-secondary mb-2"
                disabled={!cropPreviewTotals}
                onclick={() => {
                    // onCrop() commits the crop through the parent's normal
                    // route-mutation path, which clears the preview. The
                    // onCropToggle(false) then reports the panel as closed so
                    // the parent's panel state matches this component's.
                    // Neither call touches marker visibility directly.
                    crop = false;
                    onCrop();
                    onCropToggle(false);
                }}>{$_("crop")}</button
            >
        </div>
    {/if}

    {#if recalculateElevationData && elevationButton.kind !== "hidden"}
        <div
            class="p-4 my-2 rounded-xl bg-background shadow-xl flex flex-col max-w-70"
        >
            <Button
                secondary
                disabled={elevationButton.disabled}
                loading={elevationBusy}
                onclick={onElevationButton}
                >{$_(
                    elevationButton.kind === "reset"
                        ? "reset-elevation-data"
                        : "recalculate-elevation-data",
                )}</Button
            >
            <p class="bg-background/50 rounded-xl text-sm text-gray-500 mt-3">
                {$_(
                    elevationButton.kind === "reset"
                        ? "reset-elevation-data-hint"
                        : "recalculate-elevation-terrain-hint",
                )}
            </p>
        </div>
    {/if}
</div>
