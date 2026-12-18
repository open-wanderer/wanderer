import type { RequestEvent } from '@sveltejs/kit';
import { ClientResponseError } from 'pocketbase';
import { describe, expect, it, vi } from 'vitest';
import { GET } from './+server';

const TARGET = 'trail0000000001';

function requestEvent(options: { query?: string; user?: unknown; send?: ReturnType<typeof vi.fn> }) {
    const send = options.send ?? vi.fn(async () => ({ host: 'remote.example' }));
    const user = 'user' in options ? options.user : { id: 'viewer00000000a' };
    return {
        event: {
            url: new URL(`https://wanderer.test/api/v1/report/forward${options.query ?? `?kind=trail&id=${TARGET}`}`),
            locals: { pb: { send }, user },
        } as unknown as RequestEvent,
        send,
    };
}

describe('report forward API', () => {
    it('refuses a request without a user', async () => {
        const { event, send } = requestEvent({ user: undefined });

        const response = await GET(event);

        expect(response.status).toBe(401);
        expect(await response.json()).toEqual({ message: 'Unauthorized' });
        expect(send).not.toHaveBeenCalled();
    });

    it.each([
        ['an unknown kind', `?kind=waypoint&id=${TARGET}`],
        ['a missing kind', `?id=${TARGET}`],
        ['an id of the wrong length', '?kind=trail&id=short'],
        ['a missing id', '?kind=trail'],
    ])('refuses %s without asking the server', async (_name, query) => {
        const { event, send } = requestEvent({ query });

        const response = await GET(event);

        expect(response.status).toBe(400);
        expect(send).not.toHaveBeenCalled();
    });

    it('asks the server for the target and answers with the host', async () => {
        const { event, send } = requestEvent({ query: `?kind=summit_log&id=${TARGET}` });

        const response = await GET(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ host: 'remote.example' });
        expect(send).toHaveBeenCalledWith('/report/forward-host', { query: { kind: 'summit_log', id: TARGET } });
    });

    it.each([
        ['an empty host', { host: '' }],
        ['no host', {}],
        ['a host that is not a string', { host: 4 }],
        ['no body', null],
    ])('answers an empty host for %s', async (_name, body) => {
        const { event } = requestEvent({ send: vi.fn(async () => body) });

        const response = await GET(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ host: '' });
    });

    it('passes an error of the server on', async () => {
        const send = vi.fn(async () => {
            throw new ClientResponseError({ status: 401, response: { message: 'The request requires valid record authorization token.' } });
        });
        const { event } = requestEvent({ send });

        const response = await GET(event);

        expect(response.status).toBe(401);
    });
});
