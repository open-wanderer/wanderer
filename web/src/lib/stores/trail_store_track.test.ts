import { gzipSync } from 'node:zlib';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { fetchTrack, trails_show } from './trail_store';

const id = 'abcde12345fghij';

const fixture = {
  type: 'FeatureCollection',
  features: [
    {
      type: 'Feature',
      geometry: { type: 'LineString', coordinates: [[8.1, 47.1, 512.5], [8.2, 47.2, 530]] },
      properties: { featureId: 0, segmentId: 0, coordinateProperties: { times: [null, null] }, anchors: [] },
    },
  ],
  bbox: [8.1, 47.1, 8.2, 47.2],
  wanderer: { v: 1, elevation: 'file' },
};

function fetcher(response: () => Response) {
  return vi.fn(async (_url: RequestInfo | URL, _config?: RequestInit) => response());
}

describe('fetchTrack', () => {
  afterEach(() => vi.restoreAllMocks());

  it('makes no request for a record without gpx', async () => {
    const f = fetcher(() => new Response(null));

    expect(await fetchTrack({ id }, 'trails', f)).toBeUndefined();
    expect(await fetchTrack({ id, gpx: '' }, 'trails', f)).toBeUndefined();
    expect(f).not.toHaveBeenCalled();
  });

  it('requests the trail track and returns it', async () => {
    const f = fetcher(() => new Response(gzipSync(JSON.stringify(fixture))));

    expect(await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f)).toEqual(fixture);
    expect(f.mock.calls[0][0]).toBe(`/api/v1/trail/${id}/track`);
  });

  it('requests the summit-log route for summit logs', async () => {
    const f = fetcher(() => new Response(gzipSync(JSON.stringify(fixture))));

    await fetchTrack({ id, gpx: 'a.gpx' }, 'summit_logs', f);

    expect(f.mock.calls[0][0]).toBe(`/api/v1/summit-log/${id}/track`);
  });

  it('sends a share token as the share query parameter', async () => {
    const f = fetcher(() => new Response(gzipSync(JSON.stringify(fixture))));

    await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f, 'abc def');

    expect(f.mock.calls[0][0]).toBe(`/api/v1/trail/${id}/track?share=abc+def`);
  });

  it('returns undefined for a 404 without a console message', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const f = fetcher(() => new Response(null, { status: 404 }));

    expect(await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f)).toBeUndefined();
    expect(warn).toHaveBeenCalledTimes(0);
  });

  it('returns undefined for a 500 and warns once', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const f = fetcher(() => new Response('boom', { status: 500 }));

    expect(await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f)).toBeUndefined();
    expect(warn).toHaveBeenCalledTimes(1);
  });

  it('returns undefined for a gzip bomb and warns once', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const f = fetcher(() => new Response(gzipSync(JSON.stringify({ ...fixture, pad: 'a'.repeat(65 * 1024 * 1024) }))));

    expect(await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f)).toBeUndefined();
    expect(warn).toHaveBeenCalledTimes(1);
  });

  it('returns undefined when the request itself fails and warns once', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const f = vi.fn(async () => {
      throw new TypeError('fetch failed');
    });

    expect(await fetchTrack({ id, gpx: 'a.gpx' }, 'trails', f)).toBeUndefined();
    expect(warn).toHaveBeenCalledTimes(1);
  });
});

describe('trails_show load modes', () => {
  afterEach(() => vi.restoreAllMocks());

  const record = {
    id,
    collectionId: 'trails',
    collectionName: 'trails',
    gpx: 'trail.gpx',
    expand: {
      summit_logs_via_trail: [
        { id: 'log1234567890ab', collectionId: 'summit_logs', gpx: 'log.gpx', date: '2024-01-01' },
        { id: 'log2234567890ab', collectionId: 'summit_logs', gpx: 'log2.gpx', date: '2024-01-02' },
      ],
    },
  };

  function backend(trackStatus = 200) {
    return vi.fn(async (url: RequestInfo | URL, _config?: RequestInit) => {
      const u = String(url);
      if (u.startsWith(`/api/v1/trail/${id}/track`)) {
        return trackStatus === 200
          ? new Response(gzipSync(JSON.stringify(fixture)))
          : new Response(null, { status: trackStatus });
      }
      if (u.startsWith('/api/v1/files/')) {
        return new Response('<gpx></gpx>');
      }
      return new Response(JSON.stringify(structuredClone(record)));
    });
  }

  function urls(f: ReturnType<typeof backend>): string[] {
    return f.mock.calls.map((c) => String(c[0]));
  }

  it('track mode requests the track with the share token and no GPX file', async () => {
    const f = backend();

    const trail = await trails_show(id, undefined, 's', 'track', f);

    expect(trail.expand?.track).toEqual(fixture);
    expect(urls(f).some((u) => u === `/api/v1/trail/${id}/track?share=s`)).toBe(true);
    expect(urls(f).some((u) => u.startsWith('/api/v1/files/'))).toBe(false);
    expect(trail.expand?.gpx_data).toBeUndefined();
  });

  it('gpx mode requests the trail and every summit log GPX and no track', async () => {
    const f = backend();

    const trail = await trails_show(id, undefined, undefined, 'gpx', f);

    expect(urls(f)).toContain(`/api/v1/files/trails/${id}/trail.gpx`);
    expect(urls(f)).toContain('/api/v1/files/summit_logs/log1234567890ab/log.gpx');
    expect(urls(f)).toContain('/api/v1/files/summit_logs/log2234567890ab/log2.gpx');
    expect(urls(f).some((u) => u.includes('/track'))).toBe(false);
    expect(trail.expand?.gpx_data).toBe('<gpx></gpx>');
    expect(trail.expand?.track).toBeUndefined();
  });

  it('the default mode requests only the record', async () => {
    const f = backend();

    const trail = await trails_show(id, undefined, undefined, undefined, f);

    expect(f).toHaveBeenCalledTimes(1);
    expect(urls(f)[0].startsWith(`/api/v1/trail/${id}?`)).toBe(true);
    expect(trail.expand?.track).toBeUndefined();
    expect(trail.expand?.gpx_data).toBeUndefined();
  });

  it('a 404 track leaves expand.track undefined and still returns the trail', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const f = backend(404);

    const trail = await trails_show(id, undefined, undefined, 'track', f);

    expect(trail.id).toBe(id);
    expect(trail.expand?.track).toBeUndefined();
    expect(warn).not.toHaveBeenCalled();
  });
});
