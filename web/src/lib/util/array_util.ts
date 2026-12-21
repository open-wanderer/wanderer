export function range(to: number, from: number = 0): ReadonlyArray<number> {
    return [...Array(to - from).keys()].map(i => i + from);
}

/** A copy of items in random order (Fisher-Yates). */
export function shuffled<T>(items: ReadonlyArray<T>, random: () => number = Math.random): T[] {
    const result = [...items];
    for (let i = result.length - 1; i > 0; i--) {
        const j = Math.floor(random() * (i + 1));
        [result[i], result[j]] = [result[j], result[i]];
    }
    return result;
}
