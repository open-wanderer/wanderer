const message = "This content is not available.";

/**
 * The answer for content that only a suspension hides. It has the body of the
 * backend's own refusal, and it is a 403: other servers delete what answers 404
 * or 410 and keep what answers 403.
 */
export function suspendedAnswer(): Response {
    return Response.json(
        { status: 403, message, data: { content: { code: "suspended", message } } },
        { status: 403 },
    );
}
