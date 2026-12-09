# Derivation: 20-empty-trk-route-fallback

The file has two `<rte>` elements (the first with a positionless leading point, the second on another continent) followed by a childless `<trk></trk>`. Any `<trk>` element, even an empty one, means the file is measured from its tracks only.

## Metrics

The empty track holds no segment and no point, so there is nothing to measure:

- distance, elevationGain, elevationLoss: `0`. The route heights (1990 to 2020) and positions play no part.
- durationMs: `0`. The route times play no part.
- pointCount: `0`.
- Bounding box and centroid: no point exists, so no finite value exists. They are written as `null`, because JSON cannot carry the infinite and NaN sentinels the measurers use for "no points".

## Name, start point and date

- trail.name: nothing carries a `<metadata><name>` and the first track is unnamed, so the name falls through to the first route, `Route Lends Its Name`. The second route plays no part.
- trail.lat/lon: the first track has no segment, so the start is the first usable point of the first route. The leading point `lat="46.4990"` has no `lon`, so it is skipped. The start is 46.5, 10.5.
- trail.date: `null`, because no track point carries a time.
- trail.description: null. No waypoints.

## Trail block

distance, elevationGain, elevationLoss and duration are the metrics above, all `0`. The trail bounds are `null`, because the bounding box is not finite.

No expected value came from executing the implementation under test.
