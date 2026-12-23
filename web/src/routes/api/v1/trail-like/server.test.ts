import type { RequestEvent } from '@sveltejs/kit';
import PocketBase from 'pocketbase';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { GET } from './+server';

afterEach(() => vi.unstubAllGlobals());

describe('trail like API', () => {
    it('lists the likes of a trail from the trail_like collection', async () => {
        const likes = [{ id: 'like00000000001', trail: 'trail0000000001', actor: 'actor000000001' }];
        const pb = new PocketBase('https://pocketbase.test');
        pb.authStore.save('synthetic-viewer-token');
        const fetch = vi.fn(async (_input: RequestInfo | URL) => Response.json({ items: likes, page: 1, perPage: 30, totalItems: 1, totalPages: 1 }));
        vi.stubGlobal('fetch', fetch);

        const response = await GET({
            url: new URL("https://wanderer.test/api/v1/trail-like?filter=trail%3D'trail0000000001'&expand=actor"),
            locals: { pb },
        } as unknown as RequestEvent);

        expect(response.status).toBe(200);
        expect((await response.json()).items).toEqual(likes);
        const requested = new URL(String(fetch.mock.calls[0][0]));
        expect(requested.pathname).toBe('/api/collections/trail_like/records');
        expect(requested.searchParams.get('filter')).toBe("trail='trail0000000001'");
        expect(requested.searchParams.get('expand')).toBe('actor');
    });

    it('answers a failed read with the error of the read', async () => {
        const pb = new PocketBase('https://pocketbase.test');
        vi.stubGlobal('fetch', vi.fn(async () => Response.json({ message: 'bad filter', data: {} }, { status: 400 })));

        const response = await GET({
            url: new URL('https://wanderer.test/api/v1/trail-like?filter=%27'),
            locals: { pb },
        } as unknown as RequestEvent);

        expect(response.status).toBe(400);
    });
});
