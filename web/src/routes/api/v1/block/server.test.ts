import type { RequestEvent } from '@sveltejs/kit';
import PocketBase from 'pocketbase';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { GET, PUT } from './+server';

const VIEWER = 'viewer00000000a';
const VIEWER_ACTOR = 'vieweractor0001';
const TARGET = 'target000000000';

type Handler = (url: URL, init: RequestInit) => Response | Promise<Response>;

function requestEvent(options: { body?: unknown; query?: string; user?: unknown; handler: Handler }) {
    const pb = new PocketBase('https://pocketbase.test');
    pb.authStore.save('synthetic-viewer-token');
    const fetch = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) =>
        options.handler(new URL(String(input)), init ?? {}),
    );
    // The SDK calls the global fetch for collection requests.
    vi.stubGlobal('fetch', fetch);
    const user = 'user' in options ? options.user : { id: VIEWER };
    return {
        event: {
            url: new URL(`https://wanderer.test/api/v1/block${options.query ?? ''}`),
            request: new Request('https://wanderer.test/api/v1/block', {
                method: options.body === undefined ? 'GET' : 'PUT',
                headers: { 'Content-Type': 'application/json' },
                body: options.body === undefined ? undefined : JSON.stringify(options.body),
            }),
            locals: { pb, user },
        } as unknown as RequestEvent,
        fetch,
    };
}

afterEach(() => vi.unstubAllGlobals());

const actorLookup = () => Response.json({ items: [{ id: VIEWER_ACTOR }], totalItems: 1 });

describe('block API', () => {
    it('creates a block owned by the signed-in viewer actor', async () => {
        const created = { id: 'block0000000001', blocker: VIEWER_ACTOR, blocked: TARGET };
        const { event, fetch } = requestEvent({
            body: { blocked: TARGET },
            handler: (url, init) => {
                if (url.pathname === '/api/collections/activitypub_actors/records') return actorLookup();
                if (url.pathname === '/api/collections/blocks/records' && init.method === 'POST') {
                    return Response.json(created);
                }
                return Response.json({ items: [] });
            },
        });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual(created);

        const lookups = fetch.mock.calls.map(([input]) => new URL(String(input)));
        expect(lookups[0].searchParams.get('filter')).toBe(`user = "${VIEWER}"`);
        expect(lookups[1].pathname).toBe('/api/collections/blocks/records');
        expect(lookups[1].searchParams.get('filter')).toBe(`blocker = "${VIEWER_ACTOR}" && blocked = "${TARGET}"`);

        const create = fetch.mock.calls.find(([, init]) => init?.method === 'POST');
        expect(JSON.parse(String(create?.[1]?.body))).toEqual({ blocker: VIEWER_ACTOR, blocked: TARGET });
    });

    it('returns the existing block without creating another one', async () => {
        const existing = { id: 'block0000000002', blocker: VIEWER_ACTOR, blocked: TARGET };
        const { event, fetch } = requestEvent({
            body: { blocked: TARGET },
            handler: (url) => {
                if (url.pathname === '/api/collections/activitypub_actors/records') return actorLookup();
                return Response.json({ items: [existing], totalItems: 1 });
            },
        });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual(existing);
        expect(fetch.mock.calls.some(([, init]) => init?.method === 'POST')).toBe(false);
    });

    it('keeps a quote in a client value out of the filter structure', async () => {
        const hostile = 'abc"||id!=""xyz';
        const { event, fetch } = requestEvent({
            body: { blocked: hostile },
            handler: (url, init) => {
                if (url.pathname === '/api/collections/activitypub_actors/records') return actorLookup();
                if (init.method === 'POST') return Response.json({ id: 'block0000000004' });
                return Response.json({ items: [] });
            },
        });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        const filter = new URL(String(fetch.mock.calls[1][0])).searchParams.get('filter');
        expect(filter).toBe('blocker = "' + VIEWER_ACTOR + '" && blocked = "abc\\"||id!=\\"\\"xyz"');
    });

    it.each([{ blocked: 'short' }, { blocked: 'x'.repeat(16) }, {}, { blocked: 5 }])(
        'rejects %j before contacting the backend',
        async (body) => {
            const { event, fetch } = requestEvent({ body, handler: () => Response.json({}) });

            const response = await PUT(event);

            expect(response.status).toBe(400);
            expect((await response.json()).message).toBe('invalid_params');
            expect(fetch).not.toHaveBeenCalled();
        },
    );

    it('refuses a request without a signed-in user', async () => {
        const { event, fetch } = requestEvent({
            body: { blocked: TARGET },
            user: null,
            handler: () => Response.json({}),
        });

        const response = await PUT(event);

        expect(response.status).toBe(401);
        expect(fetch).not.toHaveBeenCalled();
    });

    it('passes the cap marker through with its status', async () => {
        const body = {
            status: 400,
            message: 'Failed to create record.',
            data: { blocked: { code: 'block_limit', message: 'Block limit reached.' } },
        };
        const { event } = requestEvent({
            body: { blocked: TARGET },
            handler: (url, init) => {
                if (url.pathname === '/api/collections/activitypub_actors/records') return actorLookup();
                if (init.method === 'POST') return Response.json(body, { status: 400 });
                return Response.json({ items: [] });
            },
        });

        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect((await response.json()).data.blocked.code).toBe('block_limit');
    });

    it('answers 404 when the viewer has no actor record', async () => {
        const { event } = requestEvent({
            body: { blocked: TARGET },
            handler: () => Response.json({ items: [], totalItems: 0 }),
        });

        const response = await PUT(event);

        expect(response.status).toBe(404);
    });

    it('lists blocks with the list options forwarded', async () => {
        const page = { items: [{ id: 'block0000000003' }], page: 2, perPage: 20, totalItems: 41, totalPages: 3 };
        const { event, fetch } = requestEvent({
            query: '?page=2&perPage=20&sort=-created%2C-id&expand=blocked&filter=' + encodeURIComponent(`blocked = "${TARGET}"`),
            handler: () => Response.json(page),
        });

        const response = await GET(event);

        expect(await response.json()).toEqual(page);
        const url = new URL(String(fetch.mock.calls[0][0]));
        expect(url.pathname).toBe('/api/collections/blocks/records');
        expect(url.searchParams.get('page')).toBe('2');
        expect(url.searchParams.get('perPage')).toBe('20');
        expect(url.searchParams.get('sort')).toBe('-created,-id');
        expect(url.searchParams.get('expand')).toBe('blocked');
        expect(url.searchParams.get('filter')).toBe(`blocked = "${TARGET}"`);
    });
});
