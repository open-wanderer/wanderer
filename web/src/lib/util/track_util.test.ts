import type { FeatureCollection } from 'geojson';
import { gzipSync } from 'node:zlib';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { MAX_TRACK_BYTES, readTrack, startTimeForDate, trackShowsElevation, trackStart, trackStartTime, withDisplayRoute, type TrackCollection } from './track_util';

function track(elevation: string = 'file', positions: number[][] = [[8.1, 47.1, 512.5], [8.2, 47.2, 530]]) {
  return {
    type: 'FeatureCollection',
    features: [
      {
        type: 'Feature',
        geometry: { type: 'LineString', coordinates: positions },
        properties: { featureId: 0, segmentId: 0, coordinateProperties: { times: positions.map(() => null) }, anchors: [] },
      },
    ],
    bbox: [8.1, 47.1, 8.2, 47.2],
    wanderer: { v: 1, elevation },
  };
}

function gzipped(value: unknown, status = 200): Response {
  return new Response(gzipSync(JSON.stringify(value)), { status, headers: { 'Content-Type': 'application/gzip' } });
}

describe('readTrack', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('decodes a valid track', async () => {
    const fixture = track('dem');

    expect(await readTrack(gzipped(fixture))).toEqual(fixture);
  });

  it('rejects a gzip of 65 MiB of zero bytes at the default cap', async () => {
    const bomb = new Response(gzipSync(Buffer.alloc(65 * 1024 * 1024)));

    await expect(readTrack(bomb)).rejects.toThrow();
  });

  it('rejects an otherwise valid track that is larger than the cap once decompressed', async () => {
    // Valid JSON and a valid track, so only the size cap can reject it.
    const padded = JSON.stringify({ ...track(), pad: 'a'.repeat(65 * 1024 * 1024) });

    await expect(readTrack(new Response(gzipSync(padded)))).rejects.toThrow(/cap/);
  });

  it('applies the cap it is given to a valid track', async () => {
    const big = track('file', Array.from({ length: 100 }, (_, i) => [8 + i / 1000, 47, 500 + i]));
    expect(JSON.stringify(big).length).toBeGreaterThan(1024);

    await expect(readTrack(gzipped(big), 1024)).rejects.toThrow();
    expect(await readTrack(gzipped(big), MAX_TRACK_BYTES)).toEqual(big);
  });

  it('rejects a compressed body that is itself larger than the cap', async () => {
    const noise = Uint8Array.from({ length: 2048 }, (_, i) => (i * 7919) % 251);

    await expect(readTrack(new Response(noise), 1024)).rejects.toThrow();
  });

  it('rejects a response that is not ok', async () => {
    await expect(readTrack(gzipped(track(), 500))).rejects.toThrow();
    await expect(readTrack(gzipped(track(), 404))).rejects.toThrow();
  });

  it('rejects a truncated gzip body', async () => {
    const whole = gzipSync(JSON.stringify(track()));

    await expect(readTrack(new Response(whole.subarray(0, Math.floor(whole.length / 2))))).rejects.toThrow();
  });

  it('rejects a plain JSON body', async () => {
    await expect(readTrack(new Response(JSON.stringify(track())))).rejects.toThrow();
  });

  it('rejects a body that is not a FeatureCollection', async () => {
    await expect(readTrack(gzipped({ type: 'Feature' }))).rejects.toThrow();
  });

  it('rejects a track without a wanderer member or with an unknown elevation marker', async () => {
    await expect(readTrack(gzipped(track('maybe')))).rejects.toThrow();
    const { wanderer: _wanderer, ...bare } = track();
    await expect(readTrack(gzipped(bare))).rejects.toThrow();
  });

  it('rejects when the browser has no DecompressionStream, with no inflate fallback', async () => {
    vi.stubGlobal('DecompressionStream', undefined);

    await expect(readTrack(gzipped(track()))).rejects.toThrow();
  });

  it('accepts a track marked none with only 2D positions', async () => {
    const flat = track('none', [[8.1, 47.1], [8.2, 47.2]]);

    expect(await readTrack(gzipped(flat))).toEqual(flat);
  });
});

describe('trackShowsElevation', () => {
  it('is false only for the none marker', () => {
    expect(trackShowsElevation(track('none') as unknown as FeatureCollection)).toBe(false);
    expect(trackShowsElevation(track('file') as unknown as FeatureCollection)).toBe(true);
    expect(trackShowsElevation(track('dem') as unknown as FeatureCollection)).toBe(true);
  });

  it('is true for a collection without a wanderer member', () => {
    const { wanderer: _wanderer, ...bare } = track();

    expect(trackShowsElevation(bare as unknown as FeatureCollection)).toBe(true);
  });
});

describe('trackStart', () => {
  it('returns the first position of the first feature', () => {
    expect(trackStart(track() as unknown as FeatureCollection)).toEqual({ lat: 47.1, lon: 8.1 });
  });

  it('returns undefined for an empty features array', () => {
    expect(trackStart({ type: 'FeatureCollection', features: [] })).toBeUndefined();
  });
});

function timedTrack(times: (string | null)[]): TrackCollection {
  const fixture = track('file', times.map((_, i) => [8.1 + i / 10, 47.1, 500])) as unknown as TrackCollection;
  fixture.features[0].properties.coordinateProperties.times = times;
  return fixture;
}

describe('trackStartTime', () => {
  it('returns the time of the first point', () => {
    expect(trackStartTime(timedTrack(['2025-07-05T06:14:03.000Z', '2025-07-05T06:20:00.000Z']))?.toISOString())
      .toBe('2025-07-05T06:14:03.000Z');
  });

  it('returns undefined when the first point has no time', () => {
    expect(trackStartTime(timedTrack([null, '2025-07-05T06:20:00.000Z']))).toBeUndefined();
  });

  it('returns undefined for an unparseable time', () => {
    expect(trackStartTime(timedTrack(['not a time', null]))).toBeUndefined();
  });

  it('returns undefined for a track without features', () => {
    expect(trackStartTime({ ...timedTrack([]), features: [] })).toBeUndefined();
  });
});

describe('startTimeForDate', () => {
  const recorded = timedTrack(['2025-07-05T23:40:00.000Z', null]);

  it('returns the start while the date is the day the track started on', () => {
    expect(startTimeForDate('2025-07-05 00:00:00.000Z', recorded)?.toISOString()).toBe('2025-07-05T23:40:00.000Z');
  });

  it('returns undefined once the date was changed to another day', () => {
    expect(startTimeForDate('2025-07-06 00:00:00.000Z', recorded)).toBeUndefined();
  });

  it('returns the start of a recording that ended before the trail was created', () => {
    const track = timedTrack(['2025-07-05T06:00:00.000Z', '2025-07-05T09:00:00.000Z']);
    expect(startTimeForDate('2025-07-05', track, '2025-07-05 09:00:10.000Z')?.toISOString()).toBe('2025-07-05T06:00:00.000Z');
  });

  it('returns undefined for a saved planned route, whose times run past its creation', () => {
    const planned = timedTrack(['2025-07-05T06:00:00.000Z', '2025-07-05T09:00:00.000Z']);
    expect(startTimeForDate('2025-07-05', planned, '2025-07-05 06:02:00.000Z')).toBeUndefined();
  });

  it('returns undefined for a planned route that was reversed', () => {
    const reversed = timedTrack(['2025-07-05T09:00:00.000Z', '2025-07-05T06:00:00.000Z']);
    expect(startTimeForDate('2025-07-05', reversed, '2025-07-05 06:02:00.000Z')).toBeUndefined();
  });

  it('returns undefined for a route of straight lines, whose points all have the same time', () => {
    const straight = timedTrack(['2025-07-05T06:00:00.000Z', '2025-07-05T06:00:00.000Z']);
    expect(startTimeForDate('2025-07-05', straight, '2025-07-05 06:02:00.000Z')).toBeUndefined();
  });

  it('returns undefined without a date or a track', () => {
    expect(startTimeForDate(undefined, recorded)).toBeUndefined();
    expect(startTimeForDate('2025-07-05', undefined)).toBeUndefined();
  });
});

describe('withDisplayRoute', () => {
  const oldTrack = track('file') as unknown as TrackCollection;
  const newTrack = track('dem') as unknown as TrackCollection;
  const gpx = { parsed: true };

  it('replaces the old track and clears gpx_data and gpx', () => {
    const expand = { track: oldTrack, gpx_data: '<gpx/>', gpx };
    expect(withDisplayRoute(expand, { track: newTrack })).toEqual({
      track: newTrack,
      gpx_data: undefined,
      gpx: undefined,
    });
  });

  it('clears the old track and gpx and sets gpx_data', () => {
    const expand = { track: oldTrack, gpx };
    expect(withDisplayRoute(expand, { gpx_data: '<gpx>new</gpx>' })).toEqual({
      track: undefined,
      gpx_data: '<gpx>new</gpx>',
      gpx: undefined,
    });
  });

  it('returns the expand unchanged for an empty route', () => {
    const expand = { track: oldTrack, gpx };
    expect(withDisplayRoute(expand, {})).toBe(expand);
  });

  it('keeps the other expand entries', () => {
    const waypoints = [{ id: 'w' }];
    const author = { id: 'a' };
    const result = withDisplayRoute(
      { track: oldTrack, waypoints_via_trail: waypoints, author },
      { track: newTrack },
    );
    expect(result?.waypoints_via_trail).toBe(waypoints);
    expect(result?.author).toBe(author);
    expect(result?.track).toBe(newTrack);
  });

  it('builds an expand from the route when there was none', () => {
    expect(withDisplayRoute(undefined, { gpx_data: '<gpx/>' })).toEqual({
      track: undefined,
      gpx_data: '<gpx/>',
      gpx: undefined,
    });
  });
});
