import type { RequestEvent } from '@sveltejs/kit';
import { describe, expect, it, vi } from 'vitest';
import { GET, HEAD } from './+server';

type TestEvent = Omit<RequestEvent, 'fetch'> & { fetch: RequestEvent['fetch'] };

function buildEvent(range?: string, token = 't'): TestEvent {
  const request = new Request('http://localhost/api/v1/regions/world-archive', {
    headers: range ? { Range: range } : undefined,
  });

  return {
    request,
    params: {},
    locals: {
      pb: {
        baseURL: 'http://internal',
        authStore: { token },
      },
    },
    fetch: vi.fn(),
  } as unknown as TestEvent;
}

function fetchMockOf(event: TestEvent) {
  return event.fetch as unknown as ReturnType<typeof vi.fn>;
}

describe('GET /api/v1/regions/world-archive', () => {
  it('requests the world archive from the backend with the caller token', async () => {
    const event = buildEvent();
    event.fetch = vi.fn(
      async () =>
        new Response('world', {
          status: 200,
          headers: { 'Content-Length': '5', ETag: '"5-1"' },
        })
    );

    const response = await GET(event);

    expect(response.status).toBe(200);
    expect(await response.text()).toBe('world');
    expect(response.headers.get('Content-Disposition')).toContain('world.pmtiles');
    expect(response.headers.get('ETag')).toBe('"5-1"');
    expect(fetchMockOf(event).mock.calls[0][0]).toBe('http://internal/regions/world-archive');
    expect(fetchMockOf(event).mock.calls[0][1].headers.Authorization).toBe('Bearer t');
  });

  it('forwards Range and If-Range and returns the upstream 206 with Content-Range', async () => {
    const event = buildEvent('bytes=100-');
    event.request.headers.set('If-Range', '"c8-1873"');
    event.fetch = vi.fn(
      async () =>
        new Response('partial', {
          status: 206,
          headers: {
            'Content-Range': 'bytes 100-199/200',
            'Accept-Ranges': 'bytes',
            'Content-Length': '100',
          },
        })
    );

    const response = await GET(event);

    expect(response.status).toBe(206);
    expect(response.headers.get('Content-Range')).toBe('bytes 100-199/200');
    expect(fetchMockOf(event).mock.calls[0][1].headers.Range).toBe('bytes=100-');
    expect(fetchMockOf(event).mock.calls[0][1].headers['If-Range']).toBe('"c8-1873"');
  });

  it('passes a 304 Not Modified through with its ETag', async () => {
    const event = buildEvent();
    event.request.headers.set('If-None-Match', '"c8-1873"');
    event.fetch = vi.fn(async () => new Response(null, { status: 304, headers: { ETag: '"c8-1873"' } }));

    const response = await GET(event);

    expect(fetchMockOf(event).mock.calls[0][1].headers['If-None-Match']).toBe('"c8-1873"');
    expect(response.status).toBe(304);
    expect(response.headers.get('ETag')).toBe('"c8-1873"');
  });

  it('passes a 404 through', async () => {
    const event = buildEvent();
    event.fetch = vi.fn(async () => Response.json({ message: 'World archive not ready yet' }, { status: 404 }));

    const response = await GET(event);

    expect(response.status).toBe(404);
  });

  it('passes a 401 through for a request without a token', async () => {
    const event = buildEvent(undefined, '');
    event.fetch = vi.fn(async () => Response.json({ message: 'unauthorized' }, { status: 401 }));

    const response = await GET(event);

    expect(response.status).toBe(401);
    expect(fetchMockOf(event).mock.calls[0][1].headers.Authorization).toBe('');
  });
});

describe('HEAD /api/v1/regions/world-archive', () => {
  it('sends HEAD to the backend and returns the size', async () => {
    const event = buildEvent();
    event.fetch = vi.fn(
      async () =>
        new Response(null, {
          status: 200,
          headers: { 'Content-Length': '47185920', ETag: '"2d00000-1"' },
        })
    );

    const response = await HEAD(event);

    expect(response.status).toBe(200);
    expect(response.headers.get('Content-Length')).toBe('47185920');
    expect(fetchMockOf(event).mock.calls[0][0]).toBe('http://internal/regions/world-archive');
    expect(fetchMockOf(event).mock.calls[0][1].method).toBe('HEAD');
  });
});
