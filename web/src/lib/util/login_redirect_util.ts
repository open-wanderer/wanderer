/**
 * Where to go after a login: `target` if it is a page of this instance,
 * otherwise the home page. The value comes from the query string, so anyone
 * can put a foreign or `javascript:` URL there.
 */
export function loginRedirectTarget(target: string | null, origin: string): string {
    if (!target || !URL.canParse(target, origin)) {
        return "/";
    }
    const url = new URL(target, origin);
    // A blob: URL carries the origin that created it, so the origin alone is not enough.
    const isWebPage = url.protocol === "http:" || url.protocol === "https:";
    return isWebPage && url.origin === origin ? url.href : "/";
}
