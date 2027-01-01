const colors = [
    "#3549bb", // blue
    "#ff7f0e", // orange
    "#2ca02c", // green
    "#d62728", // red
    "#9467bd", // purple
    "#8c564b", // brown
    "#e377c2", // pink
    "#373642", // gray
    "#fae455", // yellow
    "#17becf", // teal
];

function colorIndex(key: string) {
    let hash = 0;
    for (let i = 0; i < key.length; i++) {
        hash = ((hash << 5) - hash + key.charCodeAt(i)) | 0;
    }
    return Math.abs(hash) % colors.length;
}

export function mapColor(key: string | number) {
    return colors[typeof key === "number" ? key % colors.length : colorIndex(key)];
}

/** Prefer each ID's usual color, cycling through the full palette before reuse. */
export function assignMapColors(ids: string[]) {
    const assigned = new Map<string, string>();
    const used = new Set<string>();
    for (const id of ids) {
        if (assigned.has(id)) continue;
        if (used.size === colors.length) used.clear();
        let index = colorIndex(id);
        while (used.has(colors[index])) index = (index + 1) % colors.length;
        assigned.set(id, colors[index]);
        used.add(colors[index]);
    }
    return assigned;
}
