---
title: Customize the map
description: How to customize the map with user defined tile sets
---

<span class="-tracking-[0.075em]">wanderer</span> is compatible with any provider of vector tile maps (e.g. CARTO, mapbox, maptiler, or self-hosted OpenMapTiles). Out of the box it comes with 4 different map styles:
1. OpenFreeMap
2. OpenTopoMap
3. CARTO Light
4. CARTO Dark

You can switch between these styles by opening the style switcher menu with the button on the right side of every map.

## Custom map styles

![Custom tilesets](../../../assets/guides/custom_tilesets.png)

To further personalize your map, you can add custom map styles by providing a URL to a `style.json` file. This allows you to fully control the map’s appearance using your own vector tile styles. Follow these steps to add and use your custom styles:

1. Navigate to `Settings -> Map`.
2. Under the `Tilesets` section, you can add your custom map styles:
    - Enter an arbitrary name for your style (this is how it will appear in the style switcher menu).
    - Paste the URL pointing to your `style.json` file. This file should define the vector tile style you want to use.
3. Click the + button to save your style.

Once added, your custom style will be available in the style switcher menu, allowing you to quickly apply it to the map.

The sources in your `style.json` can also point to a [PMTiles](https://docs.protomaps.com/pmtiles/) archive, for example `"url": "pmtiles://https://example.com/map.pmtiles"`. The archive is a single file on any web server that supports range requests. If it is on another domain, that server must also allow cross-origin requests.


## Terrain & Hillshading

![Custom tilesets](../../../assets/guides/wanderer_terrain.png)

To enhance <span class="-tracking-[0.075em]">wanderer</span>'s map visualization, you can add two types of data sources to display 3D Terrain and Hillshading. This is achieved by providing URLs pointing to the required `tiles.json` files. Both the terrain and hillshading data must be in Mapbox TileJSON format and accessible through the provided URLs.

The `tiles` in a TileJSON file can also come from a PMTiles archive, for example `"tiles": ["pmtiles://https://example.com/terrain.pmtiles/{z}/{x}/{y}"]`. If the archive stores heights in the Terrarium format, add `"encoding": "terrarium"` to the file. Also set `minzoom` and `maxzoom` to the zoom levels the archive contains, for example `"minzoom": 0, "maxzoom": 12`. Without the right `maxzoom`, the terrain turns flat when you zoom in further than the archive goes.

To add the respective URLs navigate to `Settings -> Map` and add them in the `Terrain` section. After adding the terrain & hillshading source, you can explore the 3D map view by interacting with the compass control on the map.

1. Enable 3D terrain with the control on the bottom-right.
2. Locate the compass control in the top-right corner of the map.
3. Click and drag the compass control to tilt the map into 3D mode.
4. Adjust the tilt and rotation as desired to view the terrain in 3D.

## Route drawing behavior

You can configure how new route drawing starts in `Settings -> Map`.

- Enable `Begin drawing a new trail from your current location` to automatically center route drawing on your current GPS location.
- Disable it to start drawing at the current map view instead.

This option only affects creating a **new** trail in the route editor.

## Trail previews on the map

You can configure how trail previews are displayed on the main map in `Settings -> Map`.

- `Show trail previews from zoom level` controls from which zoom level individual trail lines are shown instead of clustered points.
- `Show marker at start of trail` adds a small marker to the beginning of visible trail previews.

The number of trail preview lines shown at the same time can also be limited by the `PUBLIC_MAP_MAX_POLYLINES` environment variable.
