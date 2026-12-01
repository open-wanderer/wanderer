<script lang="ts">
    import { page } from "$app/state";
    import "#lib/assets/fonts/IBMPlexSans-Regular-normal.js";
    import "#lib/assets/fonts/IBMPlexSans-SemiBold-bold.js";
    import "#lib/assets/fonts/fa-solid-900-normal.js";
    import Select from "#lib/components/base/select.svelte";
    import LogoText from "#lib/components/logo/logo_text.svelte";
    import MapWithElevationMaplibre from "#lib/components/trail/map_with_elevation_maplibre.svelte";
    import { haversineDistance } from "#lib/models/gpx/utils.ts";
    import type { Settings } from "#lib/models/settings.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { trail } from "#lib/stores/trail_store.ts";
    import {
        formatDistance,
        formatElevation,
        formatHTMLAsText,
        formatTimeHHMM,
    } from "#lib/util/format_util.ts";
    import { fitPdfElevationProfile } from "#lib/util/print_elevation_layout.ts";
    import { observePrintMap } from "#lib/util/print_map_capture.ts";
    import { createRect, createText } from "#lib/util/svg_util.ts";
    import QrCodeWithLogo from "#lib/vendor/qr-code-with-logos/index.js";
    import { Chart } from "chart.js";
    import { jsPDF } from "jspdf";
    import * as M from "maplibre-gl";
    import { onMount, tick } from "svelte";
    import { _ } from "svelte-i18n";

    let map: M.Map | undefined = $state();
    let printMap: ReturnType<typeof observePrintMap> | undefined;
    let mapWithElevation: MapWithElevationMaplibre | undefined = $state();
    let pendingMapLayout: Promise<void> | undefined;
    let showGrid: boolean = $state(true);

    const settings: Settings = page.data.settings;

    const paperSizes: { text: string; value: keyof typeof paperDimensions }[] =
        [
            { text: "A4", value: "a4" },
            { text: "Letter", value: "letter" },
        ];
    const paperDimensions = {
        a4: {
            css: {
                width: "21cm",
                height: "29.7cm",
            },
            pdf: {
                width: 210,
                height: 297,
            },
        },
        letter: {
            css: {
                width: "21.59cm",
                height: "27.94cm",
            },
            pdf: {
                width: 215.9,
                height: 279.4,
            },
        },
    };
    let selectedPaperSize = $state(paperSizes[0].value);

    const orientations: { text: string; value: "portrait" | "landscape" }[] = [
        { text: "Portrait", value: "portrait" },
        { text: "Landscape", value: "landscape" },
    ];
    let selectedOrientation: "portrait" | "landscape" = $state(
        orientations[0].value,
    );

    const printResolutionPresets = {
        "print-quality": { ppi: 300, label: "print-resolution-quality" },
        compact: { ppi: 150, label: "print-resolution-compact" },
    } as const;
    let selectedPrintResolution = $state<keyof typeof printResolutionPresets>("print-quality");
    const printResolutionOptions = $derived(
        Object.entries(printResolutionPresets).map(([value, { label, ppi }]) => ({
            text: $_(label, { values: { ppi } }),
            value,
        })),
    );

    const gridOptions = [
        { text: $_("degrees"), value: "degree" },
        { text: $_("no-grid"), value: "off" },
    ];
    let selectedGrid = $state(gridOptions[0].value);

    let scale: number = $state(1);

    let printLoading: boolean = $state(false);

    let includeDescription: boolean = $state(false);
    let includeWaypoints: boolean = $state(false);

    onMount(() => {
        let qrcode = new QrCodeWithLogo({
            content: page.url.href.replace("/print", ""),
            image: document.getElementById("qrcode") as HTMLImageElement,
            logo: {
                src: "/favicon.png",
            },
        });
    });

    function faUnicode(name: string) {
        var testI = document.createElement("i");
        var char;

        testI.className = "fa fa-" + name;
        document.body.appendChild(testI);

        char = window
            .getComputedStyle(testI, ":before")
            .content.replace(/'|"/g, "");

        testI.remove();

        return char.charCodeAt(0);
    }

    function getTextHeight(text: string, doc: jsPDF, width: number) {
        // Split text by newlines first to preserve blank lines
        const paragraphs = text.split('\n');
        let numLines = 0;

        for (const paragraph of paragraphs) {
            if (paragraph === '') {
                // Empty line (blank line between paragraphs)
                numLines += 1;
            } else {
                // Non-empty paragraph - count wrapped lines
                numLines += doc.splitTextToSize(paragraph, width).length;
            }
        }

        return (
            (numLines * doc.getFontSize() * doc.getLineHeightFactor() -
                doc.getFontSize() * (doc.getLineHeightFactor() - 1)) /
            doc.internal.scaleFactor
        );
    }

    function waitForMapToSettle(map: M.Map) {
        return new Promise<void>((resolve) => {
            let quietTimeout: ReturnType<typeof setTimeout> | undefined;
            const activityEvents = [
                "sourcedata",
                "sourcedataloading",
                "movestart",
                "move",
                "resize",
            ] as const;

            function cancelQuietPeriod() {
                clearTimeout(quietTimeout);
                quietTimeout = undefined;
            }

            function startQuietPeriod() {
                // An idle frame can precede the replacement tiles for the grid.
                quietTimeout ??= setTimeout(finish, 150);
            }

            function finish() {
                clearTimeout(deadline);
                cancelQuietPeriod();
                map.off("idle", startQuietPeriod);
                for (const event of activityEvents) {
                    map.off(event, cancelQuietPeriod);
                }
                map.off("remove", finish);
                resolve();
            }

            // A slow map source should not block PDF export indefinitely.
            const deadline = setTimeout(finish, 2000);
            map.on("idle", startQuietPeriod);
            for (const event of activityEvents) {
                map.on(event, cancelQuietPeriod);
            }
            map.on("remove", finish);
            map.triggerRepaint();
        });
    }

    function captureElevationProfile(
        canvas: HTMLCanvasElement,
        profile: { width: number; height: number },
        targetPpi: number,
    ) {
        const chart = Chart.getChart(canvas);
        if (!chart || !chart.width || !chart.height) {
            throw new Error("Elevation profile is not ready to print");
        }
        const { width, height } = chart;
        const originalDpr = chart.config.options?.devicePixelRatio;
        const style = canvas.style.cssText;
        const printPixels = (mm: number) => Math.ceil(mm / 25.4 * targetPpi);
        const pixelWidth = printPixels(profile.width);
        const pixelHeight = printPixels(profile.height);
        // One scalar DPR covers both axes without changing the chart layout.
        const dpr = Math.max(pixelWidth / width, pixelHeight / height);

        try {
            chart.options.devicePixelRatio = dpr;
            // This chart has no animations or resize delay. At the same DPR,
            // resize would skip the redraw, so draw the existing layout.
            if (dpr === chart.currentDevicePixelRatio) chart.draw();
            else chart.resize(width, height);
            if (canvas.width < pixelWidth || canvas.height < pixelHeight) {
                throw new Error("Unable to render elevation profile at print resolution");
            }
            const image = canvas.toDataURL("image/png");
            if (image === "data:,") throw new Error("Unable to encode print elevation profile");
            return image;
        } finally {
            // Deleting an unset option keeps Chart.js responsive to browser DPR changes.
            if (originalDpr === undefined) delete chart.options.devicePixelRatio;
            else chart.options.devicePixelRatio = originalDpr;
            try {
                chart.resize(width, height);
            } finally {
                canvas.style.cssText = style;
            }
        }
    }

    function bindPrintMap(next: M.Map | null | undefined) {
        if ((next ?? undefined) === map) return;
        printMap?.dispose();
        // The binding setter runs at the child map assignment, before layout
        // can change or MapLibre can paint its first frame.
        printMap = next ? observePrintMap(next) : undefined;
        map = next ?? undefined;
    }

    async function print() {
        const mapToPrint = map;
        const captureMap = printMap;
        if (!mapToPrint || !captureMap || printLoading) {
            return;
        }
        const targetPpi = printResolutionPresets[selectedPrintResolution].ppi;
        printLoading = true;
        try {
            await pendingMapLayout;
            const mapCanvas = mapToPrint.getCanvas();
            if (mapToPrint !== map || !mapCanvas.isConnected) return;
            await waitForMapToSettle(mapToPrint);
            if (mapToPrint !== map || !mapCanvas.isConnected) return;
            // Use the refitted/current camera; the capture helper waits for
            // live frames and restores preview DPR after its temporary resize.
            mapToPrint.stop();

            const doc = new jsPDF(selectedOrientation, "mm", [
                paperDimensions[selectedPaperSize].pdf[
                    selectedOrientation == "portrait" ? "width" : "height"
                ],
                paperDimensions[selectedPaperSize].pdf[
                    selectedOrientation == "portrait" ? "height" : "width"
                ],
            ]);
            doc.setFont("IBMPlexSans-Regular", "normal");
            const width = doc.internal.pageSize.getWidth();
            const height = doc.internal.pageSize.getHeight();
            const rulerElement = document.getElementById("ruler") as HTMLElement;
            const rulerSegments = rulerElement.getElementsByTagName("rect");
            const rulerLabels = rulerElement.getElementsByTagName("text");

            const pageWidth = document
                .getElementById("paper")
                ?.getBoundingClientRect().width;
            if (!pageWidth || !Number.isFinite(pageWidth)) {
                throw new Error("Invalid print preview width");
            }
            const mmPerCssPixel = width / pageWidth;

            const mapDimensions = mapCanvas.getBoundingClientRect();
            const docImgWidth = mapDimensions.width * mmPerCssPixel;
            const docImgHeight = mapDimensions.height * mmPerCssPixel;
            const mapLeft = (width - docImgWidth) / 2;
            const mapTop = 8;
            const capture = await captureMap.capture(
                docImgWidth,
                targetPpi,
                ($trail.expand?.gpx || $trail.expand?.gpx_data) ? $trail.id : undefined,
            );
            if (mapToPrint !== map || !mapCanvas.isConnected) return;
            updateScale(mapToPrint);
            doc.addImage(
                capture.image,
                "png",
                mapLeft,
                mapTop,
                docImgWidth,
                docImgHeight,
                undefined,
                "FAST",
            );
            let currentHeight = docImgHeight + 11;

            // Waypoints
            const canvasContainer = mapToPrint.getCanvasContainer();
            const marker =
                canvasContainer.getElementsByClassName("maplibregl-marker");
            for (const m of marker) {
                if (m.id === "elevation-marker") {
                    continue;
                }
                const markerStyle = window.getComputedStyle(m);
                const matrix = new DOMMatrixReadOnly(markerStyle.transform);
                const percentX = matrix.m41 / mapDimensions.width;
                const percentY = matrix.m42 / mapDimensions.height;

                const markerIcon = m.querySelector("i") as HTMLElement;
                const iconContent = window
                    .getComputedStyle(markerIcon, ":before")
                    .getPropertyValue("content");
                const iconText = iconContent.replaceAll('"', "");

                const iconPositionX = docImgWidth * percentX + mapLeft;
                const iconPositionY = docImgHeight * percentY + mapTop;
                const circleRadius = 3;

                doc.setFillColor(107, 114, 128);
                doc.circle(
                    iconPositionX + circleRadius,
                    iconPositionY + circleRadius,
                    circleRadius,
                    "F",
                );
                doc.setTextColor("#ffffff");
                doc.setFontSize(7);
                doc.setFont("fa-solid-900", "normal");

                const { w: letterWidth, h: letterHeight } =
                    doc.getTextDimensions(iconText);

                doc.text(
                    iconText,
                    iconPositionX + 2 * circleRadius - letterWidth / 2 - 0.3,
                    iconPositionY + circleRadius + letterHeight / 2 - 0.33,
                );
            }

            // QR Code
            doc.addImage(
                document.getElementById("qrcode") as HTMLImageElement,
                "png",
                8,
                currentHeight,
                24,
                24,
            );

            // Distance
            currentHeight += 5;
            const detailsLeft = 8 + 24 + 4;
            let currentWidth = detailsLeft;
            doc.setFontSize(9);
            doc.setTextColor(107, 114, 128);
            doc.setFont("fa-solid-900", "normal");
            doc.text("\uf337", currentWidth, currentHeight);
            currentWidth += doc.getTextWidth("\uf337") + 2;
            doc.setFont("IBMPlexSans-Regular", "normal");
            doc.text(
                formatDistance($trail.distance),
                currentWidth,
                currentHeight,
            );
            currentWidth +=
                doc.getTextWidth(formatDistance($trail.distance)) + 4;

            // Duration
            doc.setFont("fa-solid-900", "normal");
            doc.text("\uf017", currentWidth, currentHeight);
            currentWidth += doc.getTextWidth("\uf337") + 2;
            doc.setFont("IBMPlexSans-Regular", "normal");
            doc.text(
                formatTimeHHMM($trail.duration),
                currentWidth,
                currentHeight,
            );
            currentWidth +=
                doc.getTextWidth(formatTimeHHMM($trail.duration)) + 4;

            // Elevation gain
            doc.setFont("fa-solid-900", "normal");
            doc.text("\ue098", currentWidth, currentHeight);
            currentWidth += doc.getTextWidth("\ue098") + 2;
            doc.setFont("IBMPlexSans-Regular", "normal");
            doc.text(
                formatElevation($trail.elevation_gain),
                currentWidth,
                currentHeight,
            );
            currentWidth +=
                doc.getTextWidth(formatDistance($trail.elevation_gain)) + 4;

            // Elevation loss
            doc.setFont("fa-solid-900", "normal");
            doc.text("\ue097", currentWidth, currentHeight);
            currentWidth += doc.getTextWidth("\ue098") + 2;
            doc.setFont("IBMPlexSans-Regular", "normal");
            const elevationLoss = formatElevation($trail.elevation_loss);
            doc.text(elevationLoss, currentWidth, currentHeight);
            let detailsRight = currentWidth + doc.getTextWidth(elevationLoss);

            // Ruler
            currentHeight += 6;
            currentWidth = detailsLeft;
            doc.setTextColor(0, 0, 0);
            for (let i = 0; i < rulerSegments.length; i++) {
                const segment = rulerSegments[i];
                const label = rulerLabels[i].textContent ?? "";
                const segmentWidth = segment.getBoundingClientRect().width;
                const segmentPDFWidth = segmentWidth * mmPerCssPixel;
                let textWidth = doc.getTextWidth(label);

                if (i % 2 == 0) {
                    doc.setFillColor(255, 255, 255);
                } else {
                    doc.setFillColor(93, 93, 93);
                }

                doc.rect(currentWidth, currentHeight, segmentPDFWidth, 2, "FD");
                doc.text(
                    label,
                    currentWidth - textWidth / 2,
                    currentHeight + 6,
                );
                currentWidth += segmentPDFWidth;
                if (i == rulerSegments.length - 1) {
                    const endLabel = rulerLabels[i + 1].textContent ?? "";
                    textWidth = doc.getTextWidth(endLabel);
                    detailsRight = Math.max(detailsRight, currentWidth + textWidth / 2);
                    doc.text(
                        endLabel,
                        currentWidth - textWidth / 2,
                        currentHeight + 6,
                    );
                    const unitLabel = rulerLabels[rulerLabels.length - 1].textContent ?? "";
                    textWidth = doc.getTextWidth(unitLabel);
                    doc.text(unitLabel, currentWidth - textWidth, currentHeight - 2);
                }
            }

            // Scale
            currentHeight += 12;
            doc.setFillColor(255, 255, 255);
            const scaleLabel = `Scale:  1 : ${Math.round(scale)}`;
            doc.text(scaleLabel, detailsLeft, currentHeight);
            detailsRight = Math.max(detailsRight, detailsLeft + doc.getTextWidth(scaleLabel));

            const title = { text: $trail.name, x: 8, offset: 6 };
            const location = {
                text: $trail.location || "-",
                x: 12,
                offset: title.offset + 5,
            };
            const logoWidth = 32;
            const logoHeight = logoWidth * (64 / 212);
            const logoLeft = width - 8 - logoWidth;
            const footerBottom = height - 4;
            const logoTop = footerBottom - logoHeight;

            // Elevation profile
            let separatorY = currentHeight + 5;
            const profileContainer = document.getElementById("elevation-profile");
            // The control hides the container, but leaves its chart mounted.
            if (profileContainer && window.getComputedStyle(profileContainer).display !== "none") {
                const elevationChartCanvas = profileContainer.querySelector<HTMLCanvasElement>(
                    "#elevation-profile-chart",
                );
                if (!elevationChartCanvas) {
                    throw new Error("Elevation profile is not ready to print");
                }
                const dimensions = elevationChartCanvas.getBoundingClientRect();
                // Use the complete image box, not just the plotted area.
                const profileWidth = dimensions.width * mmPerCssPixel;
                const profileHeight = dimensions.height * mmPerCssPixel;
                if (
                    !Number.isFinite(profileWidth) || profileWidth <= 0 ||
                    !Number.isFinite(profileHeight) || profileHeight <= 0
                ) {
                    throw new Error("Unable to render elevation profile at print resolution");
                }
                const previewGap = dimensions.top - mapCanvas.getBoundingClientRect().bottom;
                const profileTop = mapTop + docImgHeight + Math.max(0, previewGap * mmPerCssPixel);
                const profileRight = width - 8;
                // Leave 1 mm beside the PDF details; ruler labels can extend past the preview column.
                const availableWidth = profileRight - detailsRight - 1;
                if (availableWidth > 0) {
                    const horizontalFit = Math.min(1, availableWidth / profileWidth);
                    const clearance = 2;
                    const linePitch = doc.getLineHeight() / doc.internal.scaleFactor;
                    const footerLimit = ({ text, x, offset }: typeof title) =>
                        text.split(/\r\n|\r|\n/).reduce((limit, line, index) => {
                            // Text can sit beside the logo, but has to clear it if
                            // their horizontal bounds meet. Allow for descenders.
                            const right = x + doc.getTextWidth(line);
                            const bottom = right + clearance > logoLeft ? logoTop : footerBottom;
                            return Math.min(
                                limit,
                                bottom - clearance - offset - index * linePitch,
                            );
                        }, footerBottom);
                    const locationLimit = footerLimit(location);
                    doc.setFont("IBMPlexSans-SemiBold", "bold");
                    const titleLimit = footerLimit(title);
                    doc.setFont("IBMPlexSans-Regular", "normal");

                    const profile = fitPdfElevationProfile(
                        {
                            top: profileTop,
                            width: profileWidth * horizontalFit,
                            height: profileHeight * horizontalFit,
                        },
                        separatorY,
                        Math.min(titleLimit, locationLimit),
                    );
                    separatorY = profile.separatorY;
                    if (profile.width > 0) {
                        doc.addImage(
                            captureElevationProfile(elevationChartCanvas, profile, targetPpi),
                            "PNG",
                            profileRight - profile.width,
                            profileTop,
                            profile.width,
                            profile.height,
                            undefined,
                            "FAST",
                        );
                    }
                }
            }

            // Separator
            doc.setDrawColor(232, 234, 237);
            doc.line(8, separatorY, width - 8, separatorY);

            // Trail name & location
            doc.setTextColor(0, 0, 0);
            doc.setFont("IBMPlexSans-SemiBold", "bold");
            doc.text(title.text, title.x, separatorY + title.offset);
            doc.setFont("fa-solid-900", "normal");
            doc.text("\uf3c5", title.x, separatorY + location.offset);
            doc.setFont("IBMPlexSans-Regular", "normal");
            doc.text(location.text, location.x, separatorY + location.offset);

            // End of page
            currentHeight = height;

            // Logo
            const logo = new Image();
            logo.src = "/imgs/logo_text_dark.png";

            function addLogo() {
                doc.addImage(
                    logo,
                    logoLeft,
                    logoTop,
                    logoWidth,
                    logoHeight,
                );
            }

            function newPage() {
                addLogo();
                doc.addPage();
                currentHeight = 16;
            }

            if (includeDescription && $trail.description) {
                const descriptionText = formatHTMLAsText($trail.description);
                let textHeight = getTextHeight(
                    descriptionText,
                    doc,
                    width - 32,
                );
                if (currentHeight + textHeight + 8 > height) {
                    newPage();
                }
                doc.text(
                    descriptionText,
                    16,
                    currentHeight,
                    {
                        maxWidth: width - 32,
                    },
                );
                currentHeight += textHeight + 8;
            }

            if (includeWaypoints && $trail.expand?.waypoints_via_trail) {
                const header = $_("waypoints", { values: { n: 2 } });
                let textHeight = getTextHeight(header, doc, width - 32);
                if (currentHeight + textHeight + 8 > height) {
                    newPage();
                }
                doc.setFont("IBMPlexSans-SemiBold", "bold");
                doc.text(header, 16, currentHeight);
                currentHeight += textHeight + 8;

                ($trail.expand.waypoints_via_trail || []).forEach(
                    (waypoint) => {
                        let description = waypoint.description || "";
                        let name = waypoint.name || "";

                        let textHeight =
                            getTextHeight(
                                `${name ? name + "\n" : ""}${description}`,
                                doc,
                                width - 32 - 8,
                            ) + (name ? 2 : 0);
                        if (currentHeight + textHeight + 16 > height) {
                            newPage();
                        }

                        doc.setFont("fa-solid-900", "normal");
                        doc.text(
                            String.fromCharCode(
                                faUnicode(waypoint.icon || "circle"),
                            ),
                            16,
                            currentHeight,
                        );

                        if (name) {
                            doc.setFont("IBMPlexSans-SemiBold", "bold");
                            doc.text(formatHTMLAsText(name), 24, currentHeight);
                            currentHeight +=
                                getTextHeight(
                                    formatHTMLAsText(name),
                                    doc,
                                    width - 32,
                                ) + 2;
                        }

                        doc.setFont("IBMPlexSans-Regular", "normal");
                        doc.text(
                            formatHTMLAsText(description),
                            24,
                            currentHeight,
                            {
                                maxWidth: width - 32 - 8,
                            },
                        );
                        currentHeight +=
                            getTextHeight(
                                formatHTMLAsText(description),
                                doc,
                                width - 32 - 8,
                            ) + 8;
                    },
                );
            }

            addLogo();

            doc.save($trail.name + ".pdf");
        } catch (e) {
            if (mapToPrint !== map || !mapToPrint.getCanvas().isConnected) return;
            console.error(e);
            show_toast({
                icon: "close",
                type: "error",
                text: $_("error-printing-map"),
            });
        } finally {
            printLoading = false;
        }
    }

    function updateMapSize() {
        pendingMapLayout = tick()
            .then(() => {
                if (!map) {
                    return;
                }
                try {
                    map.resize();
                    if ($trail.expand?.gpx_data || $trail.expand?.gpx) {
                        // The bounds fit assumes a flat map. A retained pitch
                        // can push trail points outside the new paper size.
                        if (map.getPitch() !== 0) {
                            map.setPitch(0);
                        }
                        mapWithElevation?.fitToBounds();
                    }
                } finally {
                    updateScale(map);
                }
            })
            .catch((error) => {
                console.warn("Unable to update the print map", error);
            });
    }

    function updateScale(map: M.Map) {
        const svg = document.getElementById("ruler") as HTMLElement;
        if (!svg) {
            return;
        }

        // Use the same canvas-local distance for the ruler and the numeric scale.
        const { clientWidth, clientHeight } = map.getCanvas();
        const centerX = clientWidth / 2;
        const centerY = clientHeight / 2;
        const halfSample = Math.min(50, centerX);
        if (!halfSample || !centerY) {
            return;
        }
        const left = map.unproject([centerX - halfSample, centerY]);
        const right = map.unproject([centerX + halfSample, centerY]);
        const metersPerPixel =
            haversineDistance(left.lat, left.lng, right.lat, right.lng) /
            (2 * halfSample);
        if (!Number.isFinite(metersPerPixel) || metersPerPixel <= 0) {
            return;
        }

        const svgRect = svg.getBoundingClientRect();
        const height = svgRect.height;
        const width = svgRect.width;

        svg.replaceChildren();

        const imperial = settings?.unit === "imperial";
        const oneUnitInPixels = (imperial ? 1609.34 : 1000) / metersPerPixel;
        const unitsInRuler = width / oneUnitInPixels;

        function createRulerSegment(
            x: number,
            width: number,
            label: string,
            fill: string,
        ) {
            const bar = createRect(x, height / 2, width, 6, fill, "#000");
            const text = createText(
                label,
                x + width - 5 * label.length,
                height / 2 + 20,
                "0.75rem",
            );
            svg.appendChild(bar);
            svg.append(text);
        }
        let multiplier = 1;

        if (unitsInRuler > 500) {
            multiplier = 250;
        } else if (unitsInRuler > 150) {
            multiplier = 50;
        } else if (unitsInRuler > 25) {
            multiplier = 10;
        } else if (unitsInRuler > 15) {
            multiplier = 5;
        } else if (unitsInRuler > 5) {
            multiplier = 2;
        } else if (unitsInRuler > 1.5) {
            multiplier = 1;
        } else if (unitsInRuler > 1) {
            multiplier = 0.5;
        } else if (unitsInRuler > 0.2) {
            multiplier = 0.1;
        } else if (unitsInRuler > 0) {
            multiplier = 0.05;
        }
        const segmentCount = Math.floor(unitsInRuler / multiplier);

        svg.appendChild(createText("0", 0, height / 2 + 20, "0.75rem"));
        for (let i = 0; i < segmentCount; i++) {
            createRulerSegment(
                oneUnitInPixels * i * multiplier,
                oneUnitInPixels * multiplier,
                `${multiplier < 1 ? ((i + 1) * multiplier).toFixed(1) : (i + 1) * multiplier}`,
                i % 2 == 0 ? "#fff" : "#5d5d5d",
            );
        }

        svg.appendChild(
            createText(
                imperial ? "MI" : "KM",
                segmentCount * multiplier * oneUnitInPixels - 20,
                height / 2 - 7,
            ),
        );

        // CSS defines 96 pixels per inch.
        scale = metersPerPixel / (0.0254 / 96);
    }

    function toggleGrid() {
        if (selectedGrid == "off") {
            showGrid = false;
        } else {
            showGrid = true;
        }
    }
</script>

<svelte:head>
    <title>{$_("print")} | wanderer</title>
</svelte:head>

<main
    class="grid grid-cols-1 md:grid-cols-[400px_1fr] gap-x-1 gap-y-4 items-start"
>
    <div
        class="print-details md:sticky w-80 md:top-8 mx-auto md:ml-8 p-6 flex flex-col gap-y-4 border border-input-border rounded-3xl"
    >
        <h1 class="text-4xl font-bold">Print Trail</h1>
        <Select
            id="print-paper-size"
            bind:value={selectedPaperSize}
            items={paperSizes}
            label={$_("paper-size")}
            disabled={printLoading}
            onchange={updateMapSize}
        ></Select>
        <Select
            id="print-orientation"
            bind:value={selectedOrientation}
            items={orientations}
            label={$_("orientation")}
            disabled={printLoading}
            onchange={updateMapSize}
        ></Select>
        <div>
            <Select
                id="print-map-resolution"
                name="print-map-resolution"
                bind:value={selectedPrintResolution}
                items={printResolutionOptions}
                label={$_("print-resolution")}
                disabled={printLoading}
            ></Select>
        </div>
        <Select
            id="print-grid"
            bind:value={selectedGrid}
            items={gridOptions}
            label={$_("grid")}
            onchange={toggleGrid}
            disabled={printLoading}
        ></Select>
        <div>
            <input
                id="description-checkbox"
                type="checkbox"
                bind:checked={includeDescription}
                disabled={printLoading}
                class="w-4 h-4 bg-input-background accent-primary border-input-border focus:ring-input-ring focus:ring-2"
            />
            <label for="description-checkbox" class="ms-2 text-sm"
                >{$_("include-description")}</label
            >
        </div>
        <div>
            <input
                id="waypoints-checkbox"
                type="checkbox"
                bind:checked={includeWaypoints}
                disabled={printLoading}
                class="w-4 h-4 bg-input-background accent-primary border-input-border focus:ring-input-ring focus:ring-2"
            />
            <label for="waypoints-checkbox" class="ms-2 text-sm"
                >{$_("include-waypoints")}</label
            >
        </div>

        <!-- Keep focus and the accessible label while print() guards re-entry. -->
        <button
            type="button"
            class="relative mt-2 flex items-center justify-center btn-primary"
            class:btn-disabled={printLoading}
            disabled={!map}
            aria-disabled={printLoading}
            aria-busy={printLoading}
            onclick={print}
        >
            <span class:opacity-0={printLoading}>{$_("print")}!</span>
            {#if printLoading}
                <span class="absolute aspect-square spinner" aria-hidden="true"></span>
            {/if}
        </button>
    </div>

    <div class="paper-container overflow-scroll">
        <div
            id="paper"
            class="flex flex-col mx-auto shadow-xl mb-8 p-8 bg-white"
            inert={printLoading}
            style="width: {paperDimensions[selectedPaperSize].css[
                selectedOrientation == 'portrait' ? 'width' : 'height'
            ]}; height: {paperDimensions[selectedPaperSize].css[
                selectedOrientation == 'portrait' ? 'height' : 'width'
            ]}"
        >
            <div class="basis-full">
                <MapWithElevationMaplibre
                    trails={[$trail]}
                    waypoints={$trail.expand?.waypoints_via_trail}
                    activeTrail={0}
                    shortcutsPaused={printLoading}
                    onzoom={updateScale}
                    onmoveend={updateScale}
                    bind:map={() => map, bindPrintMap}
                    bind:this={mapWithElevation}
                    {showGrid}
                    elevationProfileContainer="elevation-profile"
                    printElevationProfile
                    showElevationWaypointMarkers={false}
                    mapOptions={{ canvasContextAttributes: { preserveDrawingBuffer: true } }}
                ></MapWithElevationMaplibre>
            </div>
            <div class="flex items-center min-w-0">
                <img class="w-[100px] h-[100px]" id="qrcode" alt="QR Code" />
                <div>
                    <div
                        class="flex mt-1 gap-x-4 gap-y-2 text-sm text-gray-500 whitespace-nowrap"
                    >
                        <span
                            ><i class="fa fa-left-right mr-2"
                            ></i>{formatDistance($trail.distance)}</span
                        >
                        <span
                            ><i class="fa fa-clock mr-2"></i>{formatTimeHHMM(
                                $trail.duration,
                            )}</span
                        >
                        <span
                            ><i class="fa fa-arrow-trend-up mr-2"
                            ></i>{formatElevation($trail.elevation_gain)}</span
                        >
                        <span
                            ><i class="fa fa-arrow-trend-down mr-2"
                            ></i>{formatElevation($trail.elevation_loss)}</span
                        >
                    </div>
                    <svg
                        width="100%"
                        height="50"
                        id="ruler"
                        xmlns="http://www.w3.org/2000/svg"
                        version="1.1"
                    >
                    </svg>
                    <span class="text-sm text-black"
                        >Scale: &nbsp 1 : {Math.round(scale)}</span
                    >
                </div>
                <div
                    class="min-w-0 basis-full relative text-xs"
                    id="elevation-profile"
                ></div>
            </div>
            <div class="pt-4 border-t border-t-input-border z-10">
                <div class="float-right"><LogoText height={48}></LogoText></div>

                <h4 class="text-sm font-semibold text-black">{$trail.name}</h4>
                <h5 class="text-sm text-black">
                    <i class="fa fa-location-dot mr-2"></i>{$trail.location ||
                        "-"}
                </h5>
            </div>
        </div>
    </div>
</main>
