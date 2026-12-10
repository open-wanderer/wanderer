import type { RequestEvent } from '@sveltejs/kit';
import PocketBase from 'pocketbase';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { PUT } from './+server';

const VIEWER = 'viewer00000000a';
const TARGET = 'trail0000000001';

type Handler = (url: URL, init: RequestInit) => Response | Promise<Response>;

function requestEvent(options: { fields?: Record<string, string>; query?: string; user?: unknown; handler?: Handler }) {
    const pb = new PocketBase('https://pocketbase.test');
    pb.authStore.save('synthetic-viewer-token');
    const fetch = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) =>
        (options.handler ?? (() => Response.json({ id: 'report000000001' })))(new URL(String(input)), init ?? {}),
    );
    // The SDK calls the global fetch for collection requests.
    vi.stubGlobal('fetch', fetch);
    const form = new FormData();
    for (const [name, value] of Object.entries(options.fields ?? {})) form.append(name, value);
    const user = 'user' in options ? options.user : { id: VIEWER };
    return {
        event: {
            url: new URL(`https://wanderer.test/api/v1/report/form${options.query ?? ''}`),
            request: new Request('https://wanderer.test/api/v1/report/form', { method: 'PUT', body: form }),
            locals: { pb, user },
        } as unknown as RequestEvent,
        fetch,
    };
}

afterEach(() => vi.unstubAllGlobals());

const report = { target_kind: 'trail', target_id: TARGET, category: 'spam', comment: 'This is spam' };

function forwarded(fetch: ReturnType<typeof requestEvent>['fetch']) {
    const create = fetch.mock.calls.find(([, init]) => init?.method === 'POST');
    return { url: new URL(String(create?.[0])), body: create?.[1]?.body as FormData };
}

describe('report API', () => {
    it('forwards exactly the four report fields and answers with the id only', async () => {
        const { event, fetch } = requestEvent({
            fields: {
                ...report,
                status: 'resolved',
                snapshot: '{"name":"forged"}',
                reporter: 'someoneelse0001',
                'status+': 'resolved',
                target_actor: 'someoneelse0001',
            },
            handler: () => Response.json({ id: 'report000000001', collectionId: 'c', comment: 'must not leak' }),
        });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ id: 'report000000001' });
        const { url, body } = forwarded(fetch);
        expect(url.pathname).toBe('/api/collections/reports/records');
        expect([...body.keys()].sort()).toEqual(['category', 'comment', 'target_id', 'target_kind']);
        expect(Object.fromEntries(body)).toEqual(report);
    });

    it('forwards the share token as a query parameter', async () => {
        const { event, fetch } = requestEvent({ fields: report, query: '?share=abc123' });

        await PUT(event);

        expect(forwarded(fetch).url.searchParams.get('share')).toBe('abc123');
    });

    it('sends no share parameter without one', async () => {
        const { event, fetch } = requestEvent({ fields: report });

        await PUT(event);

        expect(forwarded(fetch).url.searchParams.has('share')).toBe(false);
    });

    it('trims the comment and turns CRLF into LF', async () => {
        const { event, fetch } = requestEvent({ fields: { ...report, comment: '  one\r\ntwo  ' } });

        await PUT(event);

        expect(forwarded(fetch).body.get('comment')).toBe('one\ntwo');
    });

    it('refuses a request without a user', async () => {
        const { event, fetch } = requestEvent({ fields: report, user: undefined });

        const response = await PUT(event);

        expect(response.status).toBe(401);
        expect(fetch).not.toHaveBeenCalled();
    });

    it.each([
        ['an unknown kind', { target_kind: 'waypoint' }],
        ['a category outside the five', { category: 'rude' }],
        ['a target id of the wrong length', { target_id: 'short' }],
        ['an empty comment', { comment: '   ' }],
        ['a comment over the limit', { comment: 'x'.repeat(1001) }],
    ])('refuses %s without calling the server', async (_name, override) => {
        const { event, fetch } = requestEvent({ fields: { ...report, ...override } });

        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect(fetch).not.toHaveBeenCalled();
    });

    it('refuses a request without a category', async () => {
        const { target_kind, target_id, comment } = report;
        const { event, fetch } = requestEvent({ fields: { target_kind, target_id, comment } });

        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect(fetch).not.toHaveBeenCalled();
    });

    it('passes the coded refusal of the server on', async () => {
        const { event } = requestEvent({
            fields: report,
            handler: () => Response.json(
                { message: 'Failed to create record.', data: { report: { code: 'own_content', message: 'x' } } },
                { status: 400 },
            ),
        });

        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect((await response.json()).data.report.code).toBe('own_content');
    });
});
