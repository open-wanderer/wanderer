# Derivation: 20-empty-trk-route-fallback

The file has three `<rte>` elements followed by two `<trk>` elements. The first track is childless; the second has a name and one empty `<trkseg>`. No track has a usable point, so the file is measured from its routes, one segment per route.

The first route, `Empty Leading Route`, has a name and no point. It adds no point, no distance, no elevation and no time. The other two routes carry exactly the six usable points of fixture 17, with the same elevations and times, and the same positionless first point (`lat="47.1000"`, no `lon`, 23:59 the day before), which is dropped before anything is measured.

## Metrics

The measured points, their order, elevations and times are those of fixture 17, so every metric is the value derived there:

- distance: `558.314502163481` (five hops, the hop from the end of the second route into the third counted).
- elevationGain `20`, elevationLoss `24` (the same defer-then-publish trace).
- durationMs: 120 s for each point-carrying route, `240000`. The empty route contributes 0, and the gap between routes is not counted.
- pointCount: `6`.
- Bounding box: minLat 47.1, maxLat 47.102, minLon 11.2, maxLon 11.2015. Centroid: 47.101, 11.20075.

## Name, start point and date

- trail.name: no `<metadata><name>`, and no track has a usable point, so the name comes from the first route with a usable point, `Route Lends Its Name`. Neither `Empty Leading Route` nor `Empty Named Track` is used.
- trail.lat/lon: the first usable point of the measured routes: 47.1, 11.2.
- trail.date: `2024-05-01`, from the first and last time of the first route with a usable point (08:00 and 08:02). The positionless point's 23:59 time was dropped with it.
- trail.description: null. No waypoints.

No expected value came from executing the implementation under test.
