<script lang="ts">
    import {
        printPlotHeight as plotHeight,
        printProfileHeight as height,
        printProfileLinearScale,
        printProfilePadding as padding,
        type PrintProfileLayout,
    } from "#lib/util/print-profile/print_profile_layout.ts";
    import { printDistanceTicks, printProfileLabelSize } from "#lib/util/print-profile/print_profile_ticks.ts";
    import { profileTickValue, type ProfileUnit } from "#lib/vendor/maplibre-elevation-profile/profile-data.ts";
    import { curveMonotoneX } from "d3-shape";
    import { Area, ChartCore, Layer, LinearGradient, Spline } from "layerchart/svg";
    import { autoTickVals } from "layerchart/utils/ticks";

    let {
        profile,
        unit = "metric",
        svg = $bindable(),
    }: {
        profile: PrintProfileLayout;
        unit?: ProfileUnit;
        svg?: SVGSVGElement;
    } = $props();

    let { width, plotWidth, xDomain, yDomain, stops, printPoints } = $derived(profile);
    let xMax = $derived(xDomain[1]);
    const printFillAlpha = 0x22 / 255;
    const uid = $props.id();
    const clipId = `${uid}-profile-plot`;
    const strokeId = `${uid}-profile-stroke`;
    const fillId = `${uid}-profile-fill`;

    let distanceUnit = $derived<"mi" | "km">(unit === "imperial" ? "mi" : "km");
    let elevationUnit = $derived(unit === "imperial" ? "ft" : "m");
</script>

<ChartCore
    data={printPoints}
    x="distance"
    y="elevation"
    xScale={printProfileLinearScale}
    yScale={printProfileLinearScale}
    {xDomain}
    {yDomain}
    yBaseline={Math.max(yDomain[0], Math.min(0, yDomain[1]))}
    {width}
    {height}
    {padding}
    pointerEvents={false}
>
    {#snippet children({ context })}
        {@const xTicks = printDistanceTicks(
            autoTickVals(context.xScale, Math.max(2, Math.min(11, Math.floor(plotWidth / 65)))),
            xMax,
            context.xScale,
            distanceUnit,
        )}
        {@const yTicks = autoTickVals(context.yScale, 4).filter((value) => {
            const y = context.yScale(value);
            return y > 6 && y < plotHeight - 6;
        })}
        <Layer
            bind:ref={svg}
            id="print-elevation-svg"
            title="Elevation profile"
            viewBox="0 0 {width} {height}"
            font-family="IBMPlexSans, 'IBM Plex Sans'"
            font-size={printProfileLabelSize}
            font-weight="400"
            clip
        >
            <defs>
                <clipPath id={clipId}>
                    <rect width={plotWidth} height={plotHeight} />
                </clipPath>
            </defs>
            <LinearGradient id={strokeId} units="userSpaceOnUse" x2={String(plotWidth)} {stops} />
            <LinearGradient id={fillId} units="userSpaceOnUse" x2={String(plotWidth)}>
                {#snippet stopsContent()}
                    {#each stops as [offset, color]}
                        <stop {offset} stop-color={color} stop-opacity={printFillAlpha} />
                    {/each}
                {/snippet}
            </LinearGradient>

            <!-- Explicit presentation attributes keep the saved SVG independent of app CSS. -->
            <g class="profile-axis" fill="#000" fill-opacity="0.8">
                <line y2={plotHeight} stroke="#000" stroke-opacity={printFillAlpha} />
                <line y1={plotHeight} x2={plotWidth} y2={plotHeight} stroke="#000" stroke-opacity={0x11 / 255} />
                {#each yTicks as tick}
                    {@const y = context.yScale(tick)}
                    <line y1={y} x2={plotWidth} y2={y} stroke="#000" stroke-opacity={printFillAlpha} stroke-dasharray="5 5" />
                    <text x="3" {y}>{profileTickValue(tick)} {elevationUnit}</text>
                {/each}
                {#each xTicks as { x, label, anchor }}
                    <line x1={x} y1={plotHeight} x2={x} y2={plotHeight + 5} stroke="#000" stroke-opacity={printFillAlpha} />
                    {#if label}
                        <text {x} y={plotHeight + 14} text-anchor={anchor}>{label}</text>
                    {/if}
                {/each}
            </g>

            <g clip-path="url(#{clipId})">
                <Area id="print-profile-fill" curve={curveMonotoneX} fill="url(#{fillId})" stroke="none" />
                <Spline id="print-profile-stroke" curve={curveMonotoneX} fill="none" stroke="url(#{strokeId})"
                    strokeWidth={3} stroke-linecap="round" stroke-linejoin="round" />
            </g>
        </Layer>
    {/snippet}
</ChartCore>
