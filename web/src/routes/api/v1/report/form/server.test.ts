import type { RequestEvent } from '@sveltejs/kit';
import PocketBase from 'pocketbase';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { PUT } from './+server';

const VIEWER = 'viewer00000000a';
const TARGET = 'trail0000000001';

type Handler = (url: URL, init: RequestInit) => Response | Promise<Response>;

function requestEvent(options: { fields?: Record<string, string>; parts?: [string, string | File][]; query?: string; user?: unknown; handler?: Handler }) {
    const pb = new PocketBase('https://pocketbase.test');
    pb.authStore.save('synthetic-viewer-token');
    const fetch = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) =>
        (options.handler ?? (() => Response.json({ id: 'report000000001' })))(new URL(String(input)), init ?? {}),
    );
    // The SDK calls the global fetch for collection requests.
    vi.stubGlobal('fetch', fetch);
    const form = new FormData();
    for (const [name, value] of Object.entries(options.fields ?? {})) form.append(name, value);
    for (const [name, value] of options.parts ?? []) form.append(name, value);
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

    it('passes forward=true on with the four report fields', async () => {
        const { event, fetch } = requestEvent({ fields: { ...report, forward: 'true' } });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        const { body } = forwarded(fetch);
        expect([...body.keys()].sort()).toEqual(['category', 'comment', 'forward', 'target_id', 'target_kind']);
        expect(body.get('forward')).toBe('true');
    });

    it.each(['false', '1', 'TRUE', '', 'yes'])('passes no forward part for the value %j', async (value) => {
        const { event, fetch } = requestEvent({ fields: { ...report, forward: value } });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(forwarded(fetch).body.has('forward')).toBe(false);
    });

    it('passes no forward part without one', async () => {
        const { event, fetch } = requestEvent({ fields: report });

        await PUT(event);

        expect(forwarded(fetch).body.has('forward')).toBe(false);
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

    describe('the image', () => {
        const png = () => new File([new Uint8Array([137, 80, 78, 71])], 'photo.png', { type: 'image/png' });

        it('forwards an image part named attachment as a file with its name', async () => {
            const { event, fetch } = requestEvent({ fields: report, parts: [['attachment', png()]] });

            const response = await PUT(event);

            expect(response.status).toBe(200);
            const { body } = forwarded(fetch);
            expect([...body.keys()].sort()).toEqual(['attachment', 'category', 'comment', 'target_id', 'target_kind']);
            const sent = body.get('attachment') as File;
            expect(sent).toBeInstanceOf(File);
            expect(sent.name).toBe('photo.png');
            expect(sent.type).toBe('image/png');
            expect([...new Uint8Array(await sent.arrayBuffer())]).toEqual([137, 80, 78, 71]);
        });

        it('does not forward a text part named attachment', async () => {
            const { event, fetch } = requestEvent({ fields: report, parts: [['attachment', 'not a file']] });

            await PUT(event);

            expect(forwarded(fetch).body.has('attachment')).toBe(false);
        });

        it('does not forward an empty file', async () => {
            const empty = new File([], 'empty.png', { type: 'image/png' });
            const { event, fetch } = requestEvent({ fields: report, parts: [['attachment', empty]] });

            await PUT(event);

            expect(forwarded(fetch).body.has('attachment')).toBe(false);
        });

        it('forwards only the first usable image', async () => {
            const second = new File([new Uint8Array([1, 2, 3])], 'second.png', { type: 'image/png' });
            const { event, fetch } = requestEvent({
                fields: report,
                parts: [['attachment', 'text'], ['attachment', png()], ['attachment', second]],
            });

            await PUT(event);

            const { body } = forwarded(fetch);
            expect(body.getAll('attachment')).toHaveLength(1);
            expect((body.get('attachment') as File).name).toBe('photo.png');
        });

        it('forwards no other file part', async () => {
            const { event, fetch } = requestEvent({ fields: report, parts: [['snapshot', png()], ['file', png()]] });

            await PUT(event);

            expect([...forwarded(fetch).body.keys()].sort()).toEqual(['category', 'comment', 'target_id', 'target_kind']);
        });
    });

    describe('the comment length', () => {
        // Multipart encoding turns every line break into CRLF, so a comment at the
        // limit is 50 characters longer on the wire.
        const withBreaks = (length: number) => 'x'.repeat(length - 50 - 50) + '\n'.repeat(50) + 'y'.repeat(50);

        it('accepts 1,000 characters that contain 50 line breaks and forwards them with LF', async () => {
            const comment = withBreaks(1000);
            expect(comment).toHaveLength(1000);
            const { event, fetch } = requestEvent({ fields: { ...report, comment } });

            const response = await PUT(event);

            expect(response.status).toBe(200);
            const sent = forwarded(fetch).body.get('comment') as string;
            expect(sent).toBe(comment);
            expect(sent).not.toContain('\r');
        });

        it('refuses 1,001 characters', async () => {
            const { event, fetch } = requestEvent({ fields: { ...report, comment: withBreaks(1001) } });

            const response = await PUT(event);

            expect(response.status).toBe(400);
            expect(fetch).not.toHaveBeenCalled();
        });
    });
});
