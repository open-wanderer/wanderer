import { describe, expect, it, vi } from "vitest";
import { ReportError, report_forward_host, reports_create, type ReportErrorCode, type ReportInput } from "./report_store";

const input: ReportInput = { kind: "trail", id: "aaaaaaaaaaaaaaa", category: "spam", comment: "line one\nline two" };

function fetchReturning(response: Response | (() => Response | Promise<Response>)) {
    return vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) =>
        typeof response === "function" ? response() : response,
    );
}

function refused(body: unknown, status = 400) {
    return Response.json(body, { status });
}

async function codeOf(response: Response) {
    const error = await reports_create(input, {}, fetchReturning(response)).catch((e) => e);
    expect(error).toBeInstanceOf(ReportError);
    return (error as ReportError).code;
}

describe("reports_create request", () => {
    it("sends the fields as a multipart body without a hand-set Content-Type", async () => {
        const request = fetchReturning(Response.json({ id: "rrrrrrrrrrrrrrr" }));

        const result = await reports_create(input, {}, request);

        expect(result).toEqual({ id: "rrrrrrrrrrrrrrr" });
        const [url, init] = request.mock.calls[0];
        expect(url).toBe("/api/v1/report/form");
        expect(init?.method).toBe("PUT");
        expect(init?.headers).toBeUndefined();
        const body = init?.body as FormData;
        expect(body).toBeInstanceOf(FormData);
        expect(Object.fromEntries(body)).toEqual({
            target_kind: "trail",
            target_id: "aaaaaaaaaaaaaaa",
            category: "spam",
            comment: "line one\nline two",
        });
    });

    it("carries the image under attachment with its name", async () => {
        const request = fetchReturning(Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const image = new File([new Uint8Array([1, 2, 3])], "ridge.webp", { type: "image/webp" });

        await reports_create({ ...input, image }, {}, request);

        const sent = (request.mock.calls[0][1]?.body as FormData).get("attachment") as File;
        expect(sent.name).toBe("ridge.webp");
        expect(sent.type).toBe("image/webp");
        expect(sent.size).toBe(3);
    });

    it.each([undefined, null])("sends no attachment for image %s", async (image) => {
        const request = fetchReturning(Response.json({ id: "rrrrrrrrrrrrrrr" }));

        await reports_create({ ...input, image }, {}, request);

        expect((request.mock.calls[0][1]?.body as FormData).has("attachment")).toBe(false);
    });

    it("appends the share token only when given", async () => {
        const without = fetchReturning(Response.json({ id: "r" }));
        const withShare = fetchReturning(Response.json({ id: "r" }));

        await reports_create(input, {}, without);
        await reports_create(input, { share: "abc 123" }, withShare);

        expect(without.mock.calls[0][0]).toBe("/api/v1/report/form");
        expect(withShare.mock.calls[0][0]).toBe("/api/v1/report/form?share=abc+123");
    });

    it("sends forward=true only for a ticked forward", async () => {
        const ticked = fetchReturning(Response.json({ id: "r" }));
        const unticked = fetchReturning(Response.json({ id: "r" }));
        const absent = fetchReturning(Response.json({ id: "r" }));

        await reports_create({ ...input, forward: true }, {}, ticked);
        await reports_create({ ...input, forward: false }, {}, unticked);
        await reports_create(input, {}, absent);

        expect((ticked.mock.calls[0][1]?.body as FormData).getAll("forward")).toEqual(["true"]);
        expect((unticked.mock.calls[0][1]?.body as FormData).has("forward")).toBe(false);
        expect((absent.mock.calls[0][1]?.body as FormData).has("forward")).toBe(false);
    });

    it("passes the abort signal on", async () => {
        const request = fetchReturning(Response.json({ id: "r" }));
        const controller = new AbortController();

        await reports_create(input, { signal: controller.signal }, request);

        expect(request.mock.calls[0][1]?.signal).toBe(controller.signal);
    });
});

describe("reports_create refusals", () => {
    it.each<[string, ReportErrorCode]>([
        ["report_duplicate", "duplicate"],
        ["report_rate_limited", "rate_limited"],
        ["target_unavailable", "unavailable"],
        ["own_content", "own_content"],
    ])("maps data.report.code %s to %s", async (code, expected) => {
        expect(await codeOf(refused({ message: "Failed to create record.", data: { report: { code, message: "x" } } }))).toBe(expected);
    });

    it.each<[string, ReportErrorCode]>([
        ["validation_invalid_mime_type", "image_type"],
        ["validation_file_size_limit", "image_size"],
    ])("maps data.attachment.code %s to %s", async (code, expected) => {
        expect(await codeOf(refused({ data: { attachment: { code, message: "x" } } }))).toBe(expected);
    });

    it.each<[string, ReportErrorCode]>([
        ["validation_max_text_constraint", "comment_long"],
        ["validation_required", "comment_required"],
    ])("maps data.comment.code %s to %s", async (code, expected) => {
        expect(await codeOf(refused({ data: { comment: { code, message: "x" } } }))).toBe(expected);
    });

    it.each<[string, ReportErrorCode]>([
        ["too_big", "comment_long"],
        ["too_small", "comment_required"],
        ["invalid_type", "comment_required"],
    ])("maps the proxy's %s issue on the comment to %s", async (code, expected) => {
        const issues = [{ code, path: ["comment"], message: "x" }];
        expect(await codeOf(refused({ message: "invalid_params", detail: issues }))).toBe(expected);
    });

    it("ignores proxy issues on other fields", async () => {
        const issues = [{ code: "too_big", path: ["category"], message: "x" }];
        expect(await codeOf(refused({ message: "invalid_params", detail: issues }))).toBe("generic");
    });

    it("prefers the report code over the field codes", async () => {
        const body = { data: { report: { code: "report_duplicate" }, comment: { code: "validation_required" } } };
        expect(await codeOf(refused(body))).toBe("duplicate");
    });

    it("maps 413 to image_size", async () => {
        expect(await codeOf(refused({ message: "request_body_too_large" }, 413))).toBe("image_size");
    });

    it.each([401, 404, 500])("maps status %s to generic even with a known code", async (status) => {
        expect(await codeOf(refused({ data: { report: { code: "report_duplicate" } } }, status))).toBe("generic");
    });

    it("maps an unknown code and an inherited property name to generic", async () => {
        expect(await codeOf(refused({ data: { report: { code: "something_new" } } }))).toBe("generic");
        expect(await codeOf(refused({ data: { report: { code: "constructor" } } }))).toBe("generic");
    });

    it("maps a body that is not JSON to generic", async () => {
        expect(await codeOf(new Response("<html>bad gateway</html>", { status: 400 }))).toBe("generic");
    });

    it("maps a rejected fetch to generic", async () => {
        const error = await reports_create(input, {}, async () => {
            throw new TypeError("Failed to fetch");
        }).catch((e) => e);

        expect(error).toBeInstanceOf(ReportError);
        expect(error.code).toBe("generic");
    });

    it("rejects an aborted request with the AbortError, not with a ReportError", async () => {
        const controller = new AbortController();
        const request = vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) => {
            controller.abort();
            throw init?.signal?.reason;
        });

        const error = await reports_create(input, { signal: controller.signal }, request).catch((e) => e);

        expect(error).not.toBeInstanceOf(ReportError);
        expect(error.name).toBe("AbortError");
    });

    it("carries the code as the error message and name", async () => {
        const error = await reports_create(input, {}, fetchReturning(refused({}, 500))).catch((e) => e);

        expect(error.name).toBe("ReportError");
        expect(error.message).toBe("generic");
    });
});

describe("report_forward_host", () => {
    it("asks the forward route for the kind and id and returns the host", async () => {
        const request = fetchReturning(Response.json({ host: "remote.example" }));

        const host = await report_forward_host("trail", "aaaaaaaaaaaaaaa", request);

        expect(host).toBe("remote.example");
        expect(request.mock.calls[0][0]).toBe("/api/v1/report/forward?kind=trail&id=aaaaaaaaaaaaaaa");
    });

    it("returns an empty host as it is", async () => {
        expect(await report_forward_host("actor", "aaaaaaaaaaaaaaa", fetchReturning(Response.json({ host: "" })))).toBe("");
    });

    it.each([
        ["401", () => Response.json({ message: "Unauthorized" }, { status: 401 })],
        ["500", () => Response.json({ host: "remote.example" }, { status: 500 })],
        ["a body that is no JSON", () => new Response("<html></html>")],
        ["a host that is no string", () => Response.json({ host: 5 })],
        ["a missing host", () => Response.json({})],
        ["a null body", () => Response.json(null)],
    ])("returns an empty host for %s", async (_name, response) => {
        expect(await report_forward_host("trail", "aaaaaaaaaaaaaaa", fetchReturning(response))).toBe("");
    });

    it("returns an empty host when the request fails", async () => {
        const host = await report_forward_host("trail", "aaaaaaaaaaaaaaa", async () => {
            throw new TypeError("Failed to fetch");
        });

        expect(host).toBe("");
    });
});
