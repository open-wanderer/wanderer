import 'dart:io';
import 'dart:math';

import 'package:pmtiles/pmtiles.dart';

/// Highest zoom level in the world archive. Matches `worldMaxZoom` in
/// `db/services/regions/worldarchive.go`.
const int worldArchiveMaxZoom = 6;

/// Whether the four sections named in [archive]'s header all end inside a file
/// of [fileLength] bytes. A truncated file fails; trailing bytes are fine.
bool sectionsFitInFile(PmTilesArchive archive, int fileLength) {
  final header = archive.header;
  final ends = [
    header.rootDirectoryOffset + header.rootDirectoryLength,
    header.metadataOffset + header.metadataLength,
    header.leafDirectoriesOffset + header.leafDirectoriesLength,
    header.tileDataOffset + header.tileDataLength,
  ];
  return ends.reduce(max) <= fileLength;
}

/// Reads every tile of the world archive at [path] up to zoom
/// [worldArchiveMaxZoom] and reports whether the file can be served.
///
/// The header and the directories alone do not show a file that is zero
/// filled, spliced or has a flipped byte, so each tile is read in full and
/// decoded. Meant to run through `compute()`.
Future<bool> worldArchiveIsUsable(String path) async {
  PmTilesArchive? archive;
  try {
    final file = File(path);
    final length = await file.length();
    archive = await PmTilesArchive.fromFile(file);
    if (archive.tileType != TileType.mvt) return false;
    if (!sectionsFitInFile(archive, length)) return false;

    final lastZoom = max(0, min(archive.maxZoom, worldArchiveMaxZoom));
    final tileCount = ((1 << (2 * (lastZoom + 1))) - 1) ~/ 3;
    for (var id = 0; id < tileCount; id++) {
      final entry = await archive.lookup(id);
      if (entry == null) {
        if (id == 0) return false;
        continue;
      }
      final tile = await archive.tile(id);
      if (tile.compressedBytes().length != entry.length) return false;
      tile.bytes();
    }
    return true;
  } catch (_) {
    return false;
  } finally {
    try {
      await archive?.close();
    } catch (_) {}
  }
}
