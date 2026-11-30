import { profileTickValue } from "#lib/vendor/maplibre-elevation-profile/profile-data.ts";

export const printProfileLabelSize = 12;
const labelGap = 2;

// Advances in the bundled IBMPlexSans-Regular.ttf (1000 units per em).
// Distances use ASCII digits and punctuation plus "km"/"mi". Using the same
// font metrics before and after font load avoids measuring a fallback font.
const plexAdvances: Record<string, number> = { " ": 236, ".": 272, "-": 399, i: 250, k: 527, m: 873 };

function labelWidth(label: string) {
    let advance = 0;
    for (const char of label) {
        advance += char >= "0" && char <= "9" ? 600 : plexAdvances[char] ?? 1000;
    }
    return advance * printProfileLabelSize / 1000;
}

type DistanceTick = { x: number; anchor: "start" | "middle" | "end"; label?: string };

/** Reserve the zero and actual total labels, then label regular ticks with room. */
export function printDistanceTicks(
    ticks: readonly number[],
    total: number,
    project: (distance: number) => number,
    unit: "km" | "mi",
): DistanceTick[] {
    const format = (value: number) => `${profileTickValue(value)} ${unit}`;
    const start = { x: project(0), anchor: "start", label: format(0) } as const;
    const end = { x: project(total), anchor: "end", label: format(total) } as const;
    const result: DistanceTick[] = [start];
    let leftLimit = start.x + labelWidth(start.label) + labelGap;
    const rightLimit = end.x - labelWidth(end.label) - labelGap;
    for (const value of ticks) {
        if (value <= 0 || value >= total) continue;
        const x = project(value);
        const label = format(value);
        const halfWidth = labelWidth(label) / 2;
        if (x - halfWidth >= leftLimit && x + halfWidth <= rightLimit) {
            result.push({ x, anchor: "middle", label });
            leftLimit = x + halfWidth + labelGap;
        } else {
            result.push({ x, anchor: "middle" });
        }
    }
    result.push(end);
    return result;
}
