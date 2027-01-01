---
title: Mobile app support
description: What your instance needs so users can connect the wanderer mobile app to it
---

The <span class="-tracking-[0.075em]">wanderer</span> [mobile app](/app) is in public beta. It talks to your instance through the same API the web interface uses. An instance supports the app if it runs **v0.22.0 or newer**; there is nothing extra to install.

## Run v0.22.0 or newer

Use the regular images and give `db` and `web` the same tag. The `web` image passes the app's requests on to `db`, so mixing versions does not work.

```yaml
services:
  db:
    image: flomp/wanderer-db:v0.22.0
    # ...
  web:
    image: flomp/wanderer-web:v0.22.0
    # ...
```

Then pull and restart:

```sh
docker compose pull
docker compose up -d
```

:::caution[Coming from an `-app` image]
Before v0.22.0 the app needed separate images such as `v0.21.2-app`. They are no longer published, and new app versions do not accept them. Change both services to `v0.22.0` or newer. Your data and the map regions you have built are kept. Take a [backup](/run/backend-configuration/backup-server) first, and read the breaking changes in the [changelog](/changelog), as for any other upgrade.
:::

If you run from source, check out `v0.22.0` or newer; see [From source](/run/installation/from-source).

## Reachable over HTTPS

The app refuses plain `http://` connections to anything but `127.0.0.1`. Your instance must be reachable over HTTPS with a certificate the phone trusts; self-signed certificates do not work unless they are installed on the device.

## A map tile source

The app's online map loads tiles from wherever your instance tells it to. By default that is the Protomaps API, which needs an API key: set `PROTOMAPS_API_KEY` on the `web` service, or point `TILE_SERVER_URL` at your own tile server. Without either, the app's online map stays blank. See [Custom map tiles & assets](/run/backend-configuration/map-tiles).

## Optional: offline map regions

The app can download map regions for offline use, but only the ones you enable. Nothing is built or served until you do; see [Region catalogue](/run/backend-configuration/region-catalogue). Without any enabled region, users can still download trails and navigate them offline, just without a base map.

## What users see when an instance isn't ready

As soon as users pick an instance, the app reads its NodeInfo document at `/.well-known/nodeinfo/2.1` and compares the reported version against the minimum it supports. If the instance runs an older version, the app shows **Server not supported** with a link to this page, and keeps login and registration disabled until the instance is updated. The [Getting started](/app/getting-started#choose-your-instance) page tells them to ask their administrator, which is you.

To check what the app sees, open `https://<your-instance>/.well-known/nodeinfo/2.1`: `software.version` must be `0.22.0` or newer. A 404 means the instance runs a version that is too old to publish this document.

Older app versions do not perform this check. On an unsupported instance, their login fails with `type 'List<dynamic>' is not a subtype of type 'Map<String, dynamic>' in type cast` instead.

If everything else works but the map is blank, the instance has no [map tile source](#a-map-tile-source) configured.

Users pick your instance from the public server list on wanderer.to or type its address; there is nothing to register on your side.
