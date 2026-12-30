import type { RequestEvent } from '@sveltejs/kit';
import { gzipSync } from 'node:zlib';
import { describe, expect, it, vi } from 'vitest';
import { fetchTrack } from '#lib/stores/trail_store.ts';
import { GET } from './+server';

const id = 'abcde12345fghij';

const fixture = {
  type: 'FeatureCollection',
  features: [
    {
      type: 'Feature',
      geometry: {
        type: 'LineString',
        coordinates: [
          [8.1, 47.1, 512.5],
          [8.2, 47.2],
        ],
      },
      properties: { featureId: 0, segmentId: 0, coordinateProperties: { times: [null, null] }, anchors: [] },
    },
  ],
  bbox: [8.1, 47.1, 8.2, 47.2],
  wanderer: { v: 1, elevation: 'dem' },
};

function buildEvent(url: string, upstream: ReturnType<typeof vi.fn>): RequestEvent {
  return {
    request: new Request(url),
    url: new URL(url),
    params: { id },
    locals: { pb: { baseURL: 'http://internal', authStore: { token: 't' } } },
    fetch: upstream,
    getClientAddress: () => '192.0.2.1',
  } as unknown as RequestEvent;
}

describe('GET /api/v1/trail/[id]/track', () => {
  it('fetchTrack reads a trail track through the route', async () => {
    const body = gzipSync(JSON.stringify(fixture));
    const upstream = vi.fn(
      async () =>
        new Response(body, {
          status: 200,
          headers: { 'Content-Type': 'application/gzip', ETag: '"track_x1.gz"', 'Content-Length': String(body.length) },
        })
    );
    const f = vi.fn(async (input: RequestInfo | URL) => GET(buildEvent(new URL(String(input), 'http://localhost').href, upstream)));

    const track = await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f);

    expect(f.mock.calls[0][0]).toBe(`/api/v1/trail/${id}/track`);
    expect(upstream).toHaveBeenCalledOnce();
    const call = upstream.mock.calls[0] as unknown as [string, { headers: Record<string, string> }];
    expect(call[0]).toBe(`http://internal/trail/${id}/track`);
    expect(call[1].headers.Authorization).toBe('Bearer t');
    expect(track).toEqual(fixture);
  });
});
