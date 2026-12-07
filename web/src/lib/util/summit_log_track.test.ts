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

    const trail = summitLogMapTrail(log, track);

    expect(trail.id).toBe('abcdefghijklmno');
    expect(trail.expand?.track).toBe(track);
    expect(trail.lat).toBe(47.1);
    expect(trail.lon).toBe(8.1);
  });

  it('has no track and no start position without a track', () => {
    const log = new SummitLog('2026-11-01', { id: 'abcdefghijklmno' });
    const trail = summitLogMapTrail(log, undefined);

    expect(trail.id).toBe('abcdefghijklmno');
    expect(trail.expand?.track).toBeUndefined();
    expect(trail.lat).toBeUndefined();
    expect(trail.lon).toBeUndefined();
  });
});
