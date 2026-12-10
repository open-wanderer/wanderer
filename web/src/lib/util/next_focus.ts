/**
 * Picks the item that takes focus after the item the user acted on may have
 * left a list: the opener itself while it is still there, otherwise the first
 * remaining item after it in the order shown before, otherwise the last
 * remaining one before it, otherwise nothing.
 */
export function nextFocusId(before: string[], remaining: string[], opener: string): string | null {
    const kept = new Set(remaining);
    if (kept.has(opener)) return opener;

    const position = before.indexOf(opener);
    if (position < 0) return null;

    for (let i = position + 1; i < before.length; i++) {
        if (kept.has(before[i])) return before[i];
    }
    for (let i = position - 1; i >= 0; i--) {
        if (kept.has(before[i])) return before[i];
    }
    return null;
}
