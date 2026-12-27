# Derivation: 21-leading-empty-trk

The file has a named `<rte>` on another continent, then an unnamed `<trk>` whose only `<trkseg>` is empty, then `Track After Empty` with one segment of six points. A track has usable points, so the file is measured from its tracks and the route contributes nothing.

## Metrics

The six track points are the six usable points of fixture 17 in the same order, with the same elevations, as one segment instead of two routes:

- distance: `558.314502163481`. Fixture 17 already counts the hop from its first route into its second, so one segment over the same points gives the same five hops.
- elevationGain `20`, elevationLoss `24`. The elevation filter runs over the same sequence (1000, 1010, 1020, 1012, 1004, 996) with the same hop distances, so the trace in fixture 17 applies unchanged; the 113.5 m hop still prevents the cancel at point 3.
- durationMs: one segment from 08:00:00 to 08:05:00, `300000`. The points are one minute apart, so there is no gap.
- pointCount: `6`.
- Bounding box: minLat 47.1, maxLat 47.102, minLon 11.2, maxLon 11.2015. Centroid: 47.101, 11.20075, the mean of the same six points.

## Name, start point and date

- trail.name: no `<metadata><name>`. The first track has no usable point, so the name comes from the first track with one, `Track After Empty`, not from the route.
- trail.lat/lon: the first usable point of the measured tracks, 47.1, 11.2. The route's -33.85, 151.2 plays no part.
- trail.date: `2024-05-01`, from the first and last time of the first segment of `Track After Empty` (08:00 and 08:05).
- trail.description: null. No waypoints.

No expected value came from executing the implementation under test.
