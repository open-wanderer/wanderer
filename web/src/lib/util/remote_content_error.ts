import { isContentSuspended } from "#lib/util/account_suspended.ts";
import { APIError } from "#lib/util/api_util.ts";

type RemoteContentError = App.Error & { status: number };

/**
 * The error page for a failed load of a trail or list. Content that only a
 * suspension hides answers 403 with a code; visitors get the same "not found"
 * as for deleted content.
 */
export function remoteContentError(error: APIError): RemoteContentError {
    if (isContentSuspended(error)) return { status: 404, message: "Not found" };
    const result: RemoteContentError = { status: error.status, message: error.status === 404 ? "Not found" : error.message };
    if (error.status !== 422) return result;
    const detail = error.detail?.code === "remote_document_limit" ? error.detail : error.detail?.data;
    if (detail?.code !== "remote_document_limit") return result;
    try {
        const origin = new URL(detail.origin_url);
        if ((origin.protocol === "https:" || origin.protocol === "http:") && !origin.username && !origin.password
            && (/^\/trail\/view\/[^/]+\/[^/]+$/.test(origin.pathname) || /^\/lists\/[^/]+\/[^/]+$/.test(origin.pathname))) {
            result.originURL = origin.href;
        }
    } catch {
        // Other errors keep the ordinary error page.
    }
    return result;
}
