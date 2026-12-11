#!/usr/bin/env bash
# Regenerates the three tiny test archives next to this script. Needs the
# `tippecanoe` and `pmtiles` command line tools.
#
# Every point carries the archive's own name as a property, so a test can tell
# from a decoded tile which archive it came from.
set -euo pipefail

cd "$(dirname "$0")"

build() {
  local name=$1 zoom=$2
  shift 2
  for point in "$@"; do
    printf '{"type":"Feature","properties":{"archive":"%s"},"geometry":{"type":"Point","coordinates":[%s]}}\n' "$name" "$point"
  done | tippecanoe -q -f -o "$name.mbtiles" -l map -Z0 -z"$zoom" -r1
  rm -f "$name.pmtiles"
  pmtiles convert "$name.mbtiles" "$name.pmtiles"
  rm "$name.mbtiles"
}

build world 7 2,44 8,44 15,44.1
build small 8 2,44 2.1,44.1
build large 8 2,44 8,44 8.1,44.1
