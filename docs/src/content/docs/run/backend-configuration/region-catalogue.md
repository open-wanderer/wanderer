---
title: Region catalogue
description: How to offer downloadable offline map regions to mobile app users
---

The region catalogue lets users of the <span class="-tracking-[0.075em]">wanderer</span> mobile app download entire map regions, for example a country or a state, for fully offline use: browsing, recording, and navigating trails without any network connection.

As an instance administrator you decide which regions your server offers. For every *enabled* region, the backend pre-builds two [PMTiles](https://docs.protomaps.com/pmtiles/) archives and serves them to logged-in app users:

- a **vector archive** with the base map (streets, terrain features, labels), extracted from the [Protomaps daily build](https://build.protomaps.com) and clipped to the region's boundary polygon
- a **DEM archive** with elevation data for hillshading and elevation profiles, extracted from [Mapterhorn](https://mapterhorn.com)

:::note
The region catalogue is only useful in combination with the mobile app and requires the `-app` images described in [Mobile app support](/run/backend-configuration/mobile-app). If none of your users use the app, you can ignore this page apart from one thing: your instance builds a small [world map archive](#world-map-archive) once, even when no region is enabled, unless you switch it off.
:::

## The regions collection

Available regions come from a curated hierarchy (based on the [CoMaps](https://codeberg.org/comaps/comaps) region definitions) that ships with the backend and is seeded automatically into the `regions` collection on first start. The hierarchy covers the whole world, split into pieces of manageable size: larger countries are subdivided (e.g. `germany.bavaria`), smaller ones are a single region.

All regions start out **disabled**. A region is only built and offered to users once you explicitly enable it. The one exception is the [world map archive](#world-map-archive), which every instance builds once by default.

## Managing regions

Open the region catalogue admin page at:

```
https://<your-instance>/region-catalog/
```

The page requires you to be logged in to the PocketBase dashboard (`https://<your-instance>/_/`) as a superuser. The dashboard's header also carries a **Region Catalog** link that takes you there.

From here you can:

- **Enable / disable regions**: browse the hierarchy and toggle the regions your instance should offer. Enabling a region immediately caches its boundary geometry; the archives themselves are built by the next sync.
- **Sync now**: trigger an immediate build pass instead of waiting for the nightly schedule. The page shows whether a sync is currently running and when the next scheduled one will start.
- **Delete archives**: remove a region's built archives from disk, e.g. after disabling it.

## World map archive

Independent of the regions, every instance by default builds one vector map of the whole world: a [PMTiles](https://docs.protomaps.com/pmtiles/) archive of about 45 MB with zoom levels 0 to 6, extracted from the same [Protomaps daily build](https://build.protomaps.com) as the region archives. It contains vector data only, no elevation data. It is meant for the offline map of the mobile app: the app downloads it once per device, over Wi-Fi that is not metered, and shows it wherever no region was downloaded.

- **When it is built**: once, in the background, right after the server starts, even when no region is enabled. The build does not delay the start. If the file is missing, every start and every build pass (the nightly one and **Sync now**) tries again, so a failed build is repeated without any action on your side.
- **No refresh**: the archive is never rebuilt once it exists. `REGION_ARCHIVE_REBUILD_DAYS` does not apply to it.
- **Where it is stored**: `region_archives/_world/world.pmtiles` in the PocketBase data directory.
- **Forcing a rebuild**: delete that file, then restart the `db` service or run **Sync now**.
- **Switching it off**: set `REGION_ARCHIVE_WORLD=false` on the `db` service to skip the build. This does not remove an existing file and does not stop serving it. Delete the file as well if you want to get rid of it.
- **Who can download it**: signed-in users, at `/api/v1/regions/world-archive`. The route answers 404 until the file is complete, and 401 without a login.
- **Where you see its state**: the admin page shows nothing about it. The `db` log has `[regions]` lines for the start of the build, for its size when it is finished, and for an error.

## Builds & scheduling

A build pass runs automatically every night at 03:00 UTC. It first builds the world map archive when its file is missing, then builds newly enabled regions, restores archives whose files are missing, and rebuilds archives that are outdated: a vector archive once it is `REGION_ARCHIVE_REBUILD_DAYS` (default 7) days older than the current Protomaps daily build, and both archives when the region definition changed. The DEM archive is otherwise built once. While a region is being rebuilt, the previous archive keeps being served; the new file replaces it atomically only on success. If a rebuild fails, the region stays available with its previous archive and the next pass tries again.

Four environment variables on the `db` service control the process (also listed in the [environment configuration](/run/environment-configuration)):

| Environment Variable           | Description                                                                                  | Default    |
| ------------------------------ | -------------------------------------------------------------------------------------------- | ---------- |
| REGION_ARCHIVE_CRON_SCHEDULE   | Cron expression (UTC) for the nightly build pass                                             | 0 3 * * *  |
| REGION_ARCHIVE_EXTRACT_TIMEOUT | Maximum duration for a single archive extraction (Go duration string)                        | 30m        |
| REGION_ARCHIVE_REBUILD_DAYS    | Age in days at which a vector archive is rebuilt                                             | 7          |
| REGION_ARCHIVE_WORLD           | Set to `false` to skip building the world map archive. An existing file is still served      | true       |

Archives are stored in the `region_archives/` folder of the PocketBase data directory (`pb_data`, or the directory passed with `--dir`), one folder per region containing `vector.pmtiles` and `dem.pmtiles`. The world map archive lies next to them in `_world/world.pmtiles`. If you delete files there manually, the next build pass rebuilds them for enabled regions. At every start the backend also removes records with no files left on disk, and leftovers of builds that were interrupted.

:::caution
Region archives can be large, from tens of megabytes for a small region to several gigabytes for large, densely mapped ones. Make sure the volume backing `pb_data` has enough free space before enabling many regions.
:::

[Backups](/run/backend-configuration/backup-server) made in the PocketBase dashboard leave the archives out, because they can always be rebuilt. Restoring such a backup removes the archives on disk. The restart that belongs to the restore builds the world map archive again, and the next build pass rebuilds the archives of every enabled region. If you back up `pb_data` manually, consider excluding `pb_data/region_archives` as well.

Each build downloads only the enabled region's clipped extract (not the full planet file) from the upstream sources, and the world map archive is a zoom 0 to 6 extract of about 45 MB that is built once. A region covering a whole country can still take a while; increase `REGION_ARCHIVE_EXTRACT_TIMEOUT` if builds of very large regions fail with a timeout. Regions are built **one after another** within a pass, so enabling many regions at once lengthens the pass rather than the load. Extraction runs as a `pmtiles extract` subprocess inside the `db` container (the [go-pmtiles](https://github.com/protomaps/go-pmtiles) binary ships in the image); if you run the backend from source, `pmtiles` must be on the `PATH` of the `db` process. The backend logs a warning at startup when it cannot find it.

### Outbound connections

Builds and the admin page need the `db` service to reach these hosts. If your instance sits behind an egress firewall or proxy, allow them:

| Host | Used for |
| ---- | -------- |
| `build.protomaps.com` | Vector base map daily builds (staleness check and extraction). Also contacted when no region is enabled, to build the world map archive |
| `download.mapterhorn.com` | Elevation (DEM) data extraction |
| `raw.githubusercontent.com`, `codeberg.org` | Region boundary polygons, fetched once when a region is enabled |

### Sizing

Archive sizes vary widely and the two archives don't scale together: the **vector** archive grows with map density (streets, buildings, labels), the **DEM** archive with terrain relief. A mountain range in Canada produces a small vector file and a large DEM; a flat city like Amsterdam the opposite. The admin page shows the size of each built archive, and the app shows it to users before they download. Enable one region, run **Sync now**, and look at the result before enabling a whole continent.

## Troubleshooting

- **A region shows an error status**: its first build failed. Check the `db` service logs for `[regions]` entries. Typical causes are an upstream download failure or a timeout; the next sync (or "Sync now") retries automatically. A failed *rebuild* of a region that already has an archive does not change its status: app users keep the previous archive, and the error is recorded in the `error_message` and `dem_error_message` fields of its `region_archives` record.
- **The world map archive is missing**: its download answers 404 while the file is not complete. Look for `[regions]` lines about the world archive in the `db` log. They show whether the build started, how large the finished file is, or why it failed. Check that the `db` service can reach `build.protomaps.com`, that `pmtiles` is installed (see above) and that `REGION_ARCHIVE_WORLD` is not set to `false`. The next start, build pass or **Sync now** tries again.
- **Downloads require login**: region listing and archive downloads, including the world map archive, are only available to authenticated users. Anonymous visitors cannot download archives.
- **How this looks to app users**: a region that is enabled but not yet built appears greyed out as *Not yet available*; a failed build appears as *Build failed*. Users cannot see the error itself; they will come to you.
- **Custom reverse proxy or from-source setups**: the app reaches the catalogue through the web frontend at `/api/v1/regions/*`, which proxies to the `db` service. Make sure that path reaches the frontend (not the backend directly) and that your proxy allows responses of several gigabytes for the archive downloads.
- **Re-seeding the catalogue**: the `seed-regions` CLI command of the `db` binary regenerates the seeded hierarchy from a pinned upstream commit. You normally never need to run it; it exists for maintainers updating the shipped catalogue.
