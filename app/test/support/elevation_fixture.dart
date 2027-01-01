/// Made-up elevation data: terrarium pixels and images, a tiny region archive
/// and the data the tile proxy reads from the store.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pmtiles/pmtiles.dart' show ZXY;
import 'package:wanderer/entities/downloaded_tile_package_entity.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/models/region_status.dart';
import 'package:wanderer/services/tile_proxy_server.dart';
import 'package:wanderer/util/geo/xyz_tile_bounds.dart';
import 'package:wanderer/util/map/contour_tile.dart';

/// Height in metres of the elevation pixel ([gx], [gy]), counted across the
/// whole world at zoom 12.
typedef HeightAt = double Function(int gx, int gy);

/// Terrarium RGBA pixels of a square of [side] starting at ([left], [top]).
Uint8List terrariumPixels(
  HeightAt height, {
  required int left,
  required int top,
  required int side,
}) {
  final pixels = Uint8List(side * side * 4);
  var i = 0;
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final value = height(left + x, top + y) + 32768;
      final whole = value.floor();
      pixels[i++] = whole >> 8;
      pixels[i++] = whole & 0xff;
      pixels[i++] = ((value - whole) * 256).floor();
      pixels[i++] = 255;
    }
  }
  return pixels;
}

/// The window `contourTile` wants for the tile [z]/[x]/[y].
Uint8List contourWindow(HeightAt height, int z, int x, int y) {
  final cells = 512 >> (z - 12);
  return terrariumPixels(
    height,
    left: x * cells - contourMargin,
    top: y * cells - contourMargin,
    side: cells + 2 * contourMargin,
  );
}

/// The zoom 12 elevation tile [x]/[y] as a PNG.
Future<Uint8List> elevationPng(
  HeightAt height,
  int x,
  int y, {
  int size = 512,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    terrariumPixels(height, left: x * size, top: y * size, side: size),
  );
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: size,
    height: size,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return png!.buffer.asUint8List();
}

/// Writes a PMTiles version 3 archive with an uncompressed root directory.
File writePmtiles(String path, Map<(int, int, int), Uint8List> tiles) {
  final entries = [
    for (final MapEntry(key: (z, x, y), value: bytes) in tiles.entries)
      (id: ZXY(z, x, y).toTileId(), bytes: bytes),
  ]..sort((a, b) => a.id.compareTo(b.id));

  final directory = BytesBuilder();
  void varint(int value) {
    while (value >= 0x80) {
      directory.addByte(value & 0x7f | 0x80);
      value >>= 7;
    }
    directory.addByte(value);
  }

  varint(entries.length);
  var lastId = 0;
  for (final entry in entries) {
    varint(entry.id - lastId);
    lastId = entry.id;
  }
  for (var i = 0; i < entries.length; i++) {
    varint(1);
  }
  for (final entry in entries) {
    varint(entry.bytes.length);
  }
  var offset = 0;
  for (final entry in entries) {
    varint(offset + 1);
    offset += entry.bytes.length;
  }

  final root = directory.takeBytes();
  final header = ByteData(127);
  header.buffer.asUint8List().setAll(0, 'PMTiles'.codeUnits);
  header.setUint8(7, 3);
  void u64(int at, int value) => header.setUint64(at, value, Endian.little);
  u64(8, 127);
  u64(16, root.length);
  u64(24, 127 + root.length);
  u64(40, 127 + root.length);
  u64(56, 127 + root.length);
  u64(64, offset);
  u64(72, entries.length);
  u64(80, entries.length);
  u64(88, entries.length);
  header.setUint8(96, 1); // clustered
  header.setUint8(97, 1); // directory not compressed
  header.setUint8(98, 1); // tiles not compressed
  header.setUint8(99, 2); // PNG
  header.setUint8(100, 0);
  header.setUint8(101, 12);

  return File(path)..writeAsBytesSync([
    ...header.buffer.asUint8List(),
    ...root,
    for (final entry in entries) ...entry.bytes,
  ]);
}

/// A region whose elevation archive is at [archivePath] and whose bounds
/// reach into the zoom 12 tiles from ([x0], [y0]) to ([x1], [y1]).
RegionEntity elevationRegion(
  String archivePath, {
  required int x0,
  required int y0,
  required int x1,
  required int y1,
}) {
  final northWest = tileToBounds(12, x0, y0);
  final southEast = tileToBounds(12, x1, y1);
  const inset = 1e-6;
  final region = RegionEntity(
    path: 'test.region',
    name: 'Test region',
    minLon: northWest.west + inset,
    maxLat: northWest.north - inset,
    maxLon: southEast.east - inset,
    minLat: southEast.south + inset,
  );
  region.demPackage.target = DownloadedTilePackageEntity(
    status: PackageStatus.downloaded,
    localFilePath: archivePath,
  );
  return region;
}

class FakeTileProxyData implements TileProxyData {
  FakeTileProxyData({List<RegionEntity>? regions, this.template})
    : regionList = regions ?? [];

  final List<RegionEntity> regionList;
  String? template;
  MapStyleSources? sources;

  /// Completes with the first template the proxy saves.
  final saved = Completer<String>();

  @override
  List<RegionEntity> regions() => regionList;

  @override
  MapStyleSources? styleSources() => sources;

  @override
  String? demTemplate() => template;

  @override
  void saveDemTemplate(String value) {
    template = value;
    if (!saved.isCompleted) saved.complete(value);
  }
}
