import type { RequestEvent } from '@sveltejs/kit';
import { describe, expect, it, vi } from 'vitest';
import { GET } from './+server';

const id = 'abcde12345fghij';

function buildEvent(url: string, upstream: ReturnType<typeof vi.fn>, params: { id: string } = { id }): RequestEvent {
  return {
    request: new Request(url),
    url: new URL(url),
    params,
    locals: { pb: { baseURL: 'http://internal', authStore: { token: 't' } } },
    fetch: upstream,
    getClientAddress: () => '192.0.2.1',
  } as unknown as RequestEvent;
}

describe('GET /api/v1/summit-log/[id]/track', () => {
  it('requests the summit-log track from the backend', async () => {
    const upstream = vi.fn(async (_url: string) => new Response('gzip', { status: 200, headers: { 'Content-Type': 'application/gzip' } }));

    const response = await GET(buildEvent(`http://localhost/api/v1/summit-log/${id}/track?share=abc%20def`, upstream));

    expect(response.status).toBe(200);
    expect(upstream.mock.calls[0][0]).toBe(`http://internal/summit-log/${id}/track?share=abc%20def`);
  });

  it('answers 400 for an invalid id without contacting the backend', async () => {
    const upstream = vi.fn();

    const response = await GET(buildEvent('http://localhost/api/v1/summit-log/x/track', upstream, { id: '../users00000' }));

    expect(response.status).toBe(400);
    expect(upstream).not.toHaveBeenCalled();
  });

  it('answers 400 for an overlong share without contacting the backend', async () => {
    const upstream = vi.fn();

    const response = await GET(buildEvent(`http://localhost/api/v1/summit-log/${id}/track?share=${'a'.repeat(257)}`, upstream));

    expect(response.status).toBe(400);
    expect(upstream).not.toHaveBeenCalled();
  });
});
