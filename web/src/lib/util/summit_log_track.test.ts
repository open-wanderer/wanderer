import { describe, expect, it } from 'vitest';
import { SummitLog } from '#lib/models/summit_log.ts';
import type { TrackCollection } from './track_util';
import { summitLogMapTrail } from './summit_log_track';

function feature(positions: number[][], featureId: number) {
  return {
    type: 'Feature' as const,
    geometry: { type: 'LineString' as const, coordinates: positions },
    properties: { featureId, segmentId: 0, coordinateProperties: { times: positions.map(() => null) }, anchors: [] },
  };
}

function twoFeatureTrack(): TrackCollection {
  return {
    type: 'FeatureCollection',
    features: [feature([[8.1, 47.1, 512], [8.2, 47.2, 530]], 0), feature([[9.1, 48.1, 600], [9.2, 48.2, 610]], 1)],
    bbox: [8.1, 47.1, 9.2, 48.2],
    wanderer: { v: 1, elevation: 'file' },
  };
}

describe('summitLogMapTrail', () => {
  it('carries the summit log id, the same track object and the first position of the first feature', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const track = twoFeatureTrack();

    const trail = summitLogMapTrail(log, { track });

    expect(trail.id).toBe('abcdefghijklmno');
    expect(trail.expand?.track).toBe(track);
    expect(trail.lat).toBe(47.1);
    expect(trail.lon).toBe(8.1);
  });

  it('has no track and no start position without a track', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const trail = summitLogMapTrail(log, {});

    expect(trail.id).toBe('abcdefghijklmno');
    expect(trail.expand?.track).toBeUndefined();
    expect(trail.lat).toBeUndefined();
    expect(trail.lon).toBeUndefined();
  });

  const gpx = `<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><trkseg><trkpt lat="47.5" lon="8.5"><ele>500</ele></trkpt><trkpt lat="47.6" lon="8.6"><ele>510</ele></trkpt></trkseg></trk></gpx>`;

  it('draws the GPX text and starts at its first point when there is no track', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const trail = summitLogMapTrail(log, { gpx_data: gpx });

    expect(trail.expand?.gpx_data).toBe(gpx);
    expect(trail.expand?.track).toBeUndefined();
    expect(trail.lat).toBe(47.5);
    expect(trail.lon).toBe(8.5);
  });

  it('starts at the first usable point of the first track that has one', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const leadingEmpty = `<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><trkseg></trkseg></trk><trk><trkseg><trkpt lat="47.5"></trkpt><trkpt lat="47.6" lon="8.6"></trkpt></trkseg></trk></gpx>`;
    const trail = summitLogMapTrail(log, { gpx_data: leadingEmpty });

    expect(trail.lat).toBe(47.6);
    expect(trail.lon).toBe(8.6);
  });

  it('sets neither a line nor a start for GPX text that does not parse', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const trail = summitLogMapTrail(log, { gpx_data: 'not gpx' });

    expect(trail.expand?.gpx_data).toBeUndefined();
    expect(trail.expand?.track).toBeUndefined();
    expect(trail.lat).toBeUndefined();
    expect(trail.lon).toBeUndefined();
  });
});
