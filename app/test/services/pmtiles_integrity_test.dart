import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pmtiles/pmtiles.dart';
import 'package:wanderer/services/pmtiles_integrity.dart';

void main() {
  final world = File('test/fixtures/pmtiles/world.pmtiles').readAsBytesSync();
  final large = File('test/fixtures/pmtiles/large.pmtiles').readAsBytesSync();
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('pmtiles_integrity_');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<bool> usable(List<int> bytes) async {
    final file = File('${directory.path}/candidate.pmtiles')
      ..writeAsBytesSync(bytes);
    return worldArchiveIsUsable(file.path);
  }

  Future<int> tileDataOffset() async {
    final archive = await PmTilesArchive.fromFile(
      File('test/fixtures/pmtiles/world.pmtiles'),
    );
    final offset = archive.header.tileDataOffset;
    await archive.close();
    return offset;
  }

  test('an intact archive is usable', () async {
    expect(await usable(world), isTrue);
  });

  test('trailing bytes after the last section are fine', () async {
    expect(await usable([...world, ...Uint8List(4096)]), isTrue);
  });

  test('a truncated file is not usable', () async {
    expect(
      await usable(world.sublist(0, (world.length * 0.7).toInt())),
      isFalse,
    );
    expect(await usable(world.sublist(0, 100)), isFalse);
    expect(await usable(world.sublist(0, world.length - 1)), isFalse);
  });

  test('a file whose tail is filled with zeros is not usable', () async {
    final damaged = Uint8List.fromList(world)
      ..fillRange((world.length * 0.8).toInt(), world.length, 0);
    expect(await usable(damaged), isFalse);
  });

  test('a file spliced from two archives is not usable', () async {
    final half = world.length ~/ 2;
    final spliced = Uint8List.fromList(world)
      ..setRange(half, world.length, large, half);
    expect(await usable(spliced), isFalse);
  });

  test('a file with one flipped byte in the tile data is not usable', () async {
    final offset = await tileDataOffset();
    final damaged = Uint8List.fromList(world)..[offset + 30] ^= 0xff;
    expect(await usable(damaged), isFalse);
  });

  test('an empty file is not usable', () async {
    expect(await usable(const []), isFalse);
  });

  test('random bytes are not usable', () async {
    final noise = Uint8List.fromList(
      List.generate(world.length, (i) => (i * 7919 + 13) % 251),
    );
    expect(await usable(noise), isFalse);
  });

  test('a path that does not exist is not usable', () async {
    expect(await worldArchiveIsUsable('${directory.path}/missing'), isFalse);
  });

  group('sectionsFitInFile', () {
    test('holds from the exact length up, fails below it', () async {
      final archive = await PmTilesArchive.fromFile(
        File('test/fixtures/pmtiles/world.pmtiles'),
      );
      addTearDown(archive.close);
      expect(sectionsFitInFile(archive, world.length), isTrue);
      expect(sectionsFitInFile(archive, world.length + 10), isTrue);
      expect(sectionsFitInFile(archive, world.length - 1), isFalse);
    });
  });
}
