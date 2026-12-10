import type { RequestEvent } from '@sveltejs/kit';
import PocketBase from 'pocketbase';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { DELETE } from './+server';

function requestEvent(id: string, response: Response = new Response(null, { status: 204 })) {
    const pb = new PocketBase('https://pocketbase.test');
    pb.authStore.save('synthetic-viewer-token');
    const fetch = vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) => response);
    // The SDK calls the global fetch for collection requests.
    vi.stubGlobal('fetch', fetch);
    return {
        event: {
            url: new URL(`https://wanderer.test/api/v1/block/${id}`),
            params: { id },
            locals: { pb, user: { id: 'viewer00000000a' } },
        } as unknown as RequestEvent,
        fetch,
    };
}

afterEach(() => vi.unstubAllGlobals());

describe('block delete API', () => {
    it('removes the block from the blocks collection', async () => {
        const { event, fetch } = requestEvent('block0000000001');

        const response = await DELETE(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ acknowledged: true });
        expect(fetch).toHaveBeenCalledOnce();
        expect(String(fetch.mock.calls[0][0])).toBe('https://pocketbase.test/api/collections/blocks/records/block0000000001');
        expect(fetch.mock.calls[0][1]?.method).toBe('DELETE');
    });

    it.each(['short', 'x'.repeat(16), ''])('answers 400 for the malformed id "%s" without contacting the backend', async (id) => {
        const { event, fetch } = requestEvent(id);

        const response = await DELETE(event);

        expect(response.status).toBe(400);
        expect(fetch).not.toHaveBeenCalled();
    });

    it("keeps the backend's refusal status", async () => {
        const { event } = requestEvent('block0000000001', Response.json({ message: 'Not found.' }, { status: 404 }));

        const response = await DELETE(event);

        expect(response.status).toBe(404);
    });
});
