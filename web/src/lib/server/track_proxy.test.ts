import type { RequestEvent } from '@sveltejs/kit';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { proxyTrack, TrackParamsSchema, TrackQuerySchema, trackBackendPath } from './track_proxy';

const id = 'abcde12345fghij';

function buildEvent(upstream: (url: string, init: RequestInit) => Promise<Response>, headers: Record<string, string> = {}) {
  return {
    request: new Request(`http://localhost/api/v1/trail/${id}/track`, { headers }),
    locals: { pb: { baseURL: 'http://internal', authStore: { token: 't' } } },
    fetch: vi.fn(upstream),
    getClientAddress: () => '192.0.2.1',
  } as unknown as RequestEvent;
}

function upstreamOf(event: RequestEvent) {
  return event.fetch as unknown as ReturnType<typeof vi.fn>;
}

describe('proxyTrack', () => {
  afterEach(() => vi.useRealTimers());

  it('copies only the four allowed backend headers and adds revalidation', async () => {
    const event = buildEvent(async () => new Response('gzip-bytes', {
      status: 200,
      headers: {
        'Content-Type': 'application/gzip',
        'Content-Length': '10',
        ETag: '"track_x1.gz"',
        'Last-Modified': 'Thu, 08 Oct 2026 03:00:00 GMT',
        'Set-Cookie': 'a=b',
        'Content-Encoding': 'gzip',
        'Content-Disposition': 'attachment; filename="x"',
        'X-Frame-Options': 'DENY',
        Link: '<http://elsewhere>; rel="preload"',
      },
    }));

    const response = await proxyTrack(event, `/trail/${id}/track`);

    expect(response.status).toBe(200);
    expect(response.headers.get('Content-Type')).toBe('application/gzip');
    expect(response.headers.get('Content-Length')).toBe('10');
    expect(response.headers.get('ETag')).toBe('"track_x1.gz"');
    expect(response.headers.get('Last-Modified')).toBe('Thu, 08 Oct 2026 03:00:00 GMT');
    expect(response.headers.get('Cache-Control')).toBe('private, no-cache');
    for (const name of ['content-encoding', 'set-cookie', 'content-disposition', 'x-frame-options', 'link']) {
      expect(response.headers.get(name)).toBeNull();
    }
    expect(await response.text()).toBe('gzip-bytes');
  });

  it('forwards the conditional headers and the token, not cookies, ranges or content codings', async () => {
    const event = buildEvent(async () => new Response('x'), {
      'If-None-Match': '"a"',
      'If-Modified-Since': 'Thu, 08 Oct 2026 03:00:00 GMT',
      Cookie: 'pb_auth=secret',
      Range: 'bytes=0-9',
      'Accept-Encoding': 'br',
      'X-Forwarded-For': '198.51.100.1',
    });

    await proxyTrack(event, `/trail/${id}/track`);

    const [url, init] = upstreamOf(event).mock.calls[0] as [string, { method: string; headers: Record<string, string> }];
    expect(url).toBe(`http://internal/trail/${id}/track`);
    expect(init.method).toBe('GET');
    expect(init.headers).toEqual({
      Authorization: 'Bearer t',
      'If-None-Match': '"a"',
      'If-Modified-Since': 'Thu, 08 Oct 2026 03:00:00 GMT',
      'X-Forwarded-For': '192.0.2.1',
    });
  });

  it('passes a 304 through with its ETag, no body and revalidation caching', async () => {
    const event = buildEvent(async () => new Response(null, { status: 304, headers: { ETag: '"track_x1.gz"' } }));

    const response = await proxyTrack(event, `/trail/${id}/track`);

    expect(response.status).toBe(304);
    expect(response.headers.get('ETag')).toBe('"track_x1.gz"');
    expect(response.headers.get('Cache-Control')).toBe('private, no-cache');
    expect(await response.text()).toBe('');
  });

  it('passes a 404 through with revalidation caching', async () => {
    const event = buildEvent(async () => new Response(JSON.stringify({ message: 'not found' }), {
      status: 404,
      headers: { 'Content-Type': 'application/json' },
    }));

    const response = await proxyTrack(event, `/trail/${id}/track`);

    expect(response.status).toBe(404);
    expect(response.headers.get('Cache-Control')).toBe('private, no-cache');
    expect(response.headers.get('Content-Type')).toBe('application/json');
  });

  it('answers a JSON 503 without the raw error when the backend cannot be reached', async () => {
    const event = buildEvent(async () => {
      throw new TypeError('fetch failed', { cause: new Error('connect ECONNREFUSED 10.0.0.1:8090') });
    });

    const response = await proxyTrack(event, `/trail/${id}/track`);

    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ message: 'backend_unavailable' });
  });

  it('answers 504 when the backend sends no headers within 30 s', async () => {
    vi.useFakeTimers();
    const event = buildEvent(() => new Promise(() => {}));

    const pending = proxyTrack(event, `/trail/${id}/track`);
    await vi.advanceTimersByTimeAsync(30_000);
    const response = await pending;

    expect(response.status).toBe(504);
    expect(await response.json()).toEqual({ message: 'track_backend_timeout' });
  });
});

describe('trackBackendPath', () => {
  it('builds both routes and url-encodes the share token', () => {
    expect(trackBackendPath('trail', id)).toBe(`/trail/${id}/track`);
    expect(trackBackendPath('summit-log', id)).toBe(`/summit-log/${id}/track`);
    expect(trackBackendPath('trail', id, 'abc def')).toBe(`/trail/${id}/track?share=abc%20def`);
    expect(trackBackendPath('trail', id, 'a&b=c/d')).toBe(`/trail/${id}/track?share=a%26b%3Dc%2Fd`);
  });
});

describe('TrackParamsSchema and TrackQuerySchema', () => {
  it.each([
    [id, true],
    ['0123456789abcde', true],
    ['../users00000', false],
    ['ABCDEFGHIJKLMNO', false],
    ['abcde12345fgh', false],
    ['abcde12345fghi', false],
    ['abcde12345fghijk', false],
    ['abcde12345fghi/', false],
    ['abcde12345fghi\n', false],
  ])('id %j is accepted: %s', (value, accepted) => {
    expect(TrackParamsSchema.safeParse({ id: value }).success).toBe(accepted);
  });

  it('bounds the share token', () => {
    expect(TrackQuerySchema.safeParse({}).success).toBe(true);
    expect(TrackQuerySchema.safeParse({ share: 'a'.repeat(256) }).success).toBe(true);
    expect(TrackQuerySchema.safeParse({ share: 'a'.repeat(257) }).success).toBe(false);
    expect(TrackQuerySchema.safeParse({ share: '' }).success).toBe(false);
  });
});
