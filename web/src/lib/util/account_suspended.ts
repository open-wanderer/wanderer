export const ACCOUNT_SUSPENDED_HEADER = "x-account-suspended";
export const SUSPENDED_LOGIN_PATH = "/login?suspended=1";

type Kind = "account" | "content";

type Fields = Record<string, unknown>;

function isFields(value: unknown): value is Fields {
    return typeof value === "object" && value !== null;
}

// The backend refuses with 403 and { data: { account | content: { code } } }.
// The code sits one level deeper in a ClientResponseError (response.data), in the
// APIError the stores throw (detail is the backend's body or only its data) and in
// the JSON that a route builds with handleError (data and detail).
function refusalCode(value: unknown, kind: Kind): unknown {
    if (!isFields(value) || value.status !== 403) return undefined;
    for (const holder of [value.data, value.detail, value.response]) {
        if (!isFields(holder)) continue;
        const direct = holder[kind];
        const nested = isFields(holder.data) ? holder.data[kind] : undefined;
        for (const refusal of [direct, nested]) {
            if (isFields(refusal) && typeof refusal.code === "string") return refusal.code;
        }
    }
    return undefined;
}

/** True for the 403 that a suspended user gets for correct credentials or an open session. */
export function isAccountSuspended(value: unknown): boolean {
    return refusalCode(value, "account") === "account_suspended";
}

/** True for the 403 that public content of a suspended account gets. */
export function isContentSuspended(value: unknown): boolean {
    return refusalCode(value, "content") === "suspended";
}

type FetchHost = {
    fetch: typeof fetch;
    location: Pick<Location, "assign" | "origin" | "pathname" | "href">;
};

/**
 * Wraps fetch of the browser. The first answer from this origin that ends the
 * session of a suspended user loads the login page, which says why; pages that
 * load their data in the browser would otherwise show an error page. All other
 * answers pass untouched.
 */
export function endSessionOnSuspension(host: FetchHost, onEnd: () => void): void {
    const nativeFetch = host.fetch.bind(host);
    let ended = false;
    host.fetch = async (input, init) => {
        const response = await nativeFetch(input, init);
        if (ended || response.status !== 403 || !response.headers.get(ACCOUNT_SUSPENDED_HEADER)) return response;
        let sameOrigin = false;
        try {
            sameOrigin = new URL(response.url, host.location.href).origin === host.location.origin;
        } catch {
            // An answer without a usable address is not from this origin.
        }
        // The login page tells by itself, and a second load would only restart it.
        if (!sameOrigin || host.location.pathname === "/login") return response;
        ended = true;
        onEnd();
        host.location.assign(SUSPENDED_LOGIN_PATH);
        return response;
    };
}
