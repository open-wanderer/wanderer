import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/util/region/map_cache_check.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

import 'map_cache_test_files.dart';

void main() {
  group('isCompleteGlyphFile', () {
    test('a whole file is complete', () {
      expect(
        isCompleteGlyphFile(glyphFile('Noto Sans Regular', '0-255')),
        isTrue,
      );
      expect(
        isCompleteGlyphFile(
          glyphFile('Noto Sans Regular', '256-511', glyphs: 400),
        ),
        isTrue,
      );
    });

    test('a file for a range without characters is complete', () {
      final file = emptyGlyphFile();
      expect(file.length, lessThan(64));
      expect(isCompleteGlyphFile(file), isTrue);
    });

    test('a tiny hand-made message is complete', () {
      expect(
        isCompleteGlyphFile(Uint8List.fromList([0x0A, 0x02, 0x61, 0x62])),
        isTrue,
      );
    });

    test('top-level fields of every wire type are walked', () {
      final bytes = Uint8List.fromList([
        0x08, 0x96, 0x01, // field 1, varint 150
        0x11, 1, 2, 3, 4, 5, 6, 7, 8, // field 2, 8 bytes
        0x1A, 0x03, 0x61, 0x62, 0x63, // field 3, length-prefixed
        0x25, 1, 2, 3, 4, // field 4, 4 bytes
      ]);
      expect(isCompleteGlyphFile(bytes), isTrue);
      for (var cut = 1; cut < bytes.length; cut++) {
        if (const [3, 12, 17].contains(cut)) continue; // field boundaries
        expect(
          isCompleteGlyphFile(Uint8List.sublistView(bytes, 0, cut)),
          isFalse,
          reason: 'cut at $cut',
        );
      }
    });

    test('every cut variant of a whole file is incomplete', () {
      final file = glyphFile('Noto Sans Regular', '0-255', glyphs: 300);
      for (var cut = 0; cut < file.length; cut++) {
        expect(
          isCompleteGlyphFile(Uint8List.sublistView(file, 0, cut)),
          isFalse,
          reason: 'cut at $cut of ${file.length}',
        );
      }
    });

    test('an empty file is incomplete', () {
      expect(isCompleteGlyphFile(Uint8List(0)), isFalse);
    });

    test(
      'an HTML page, text and a file with trailing bytes are incomplete',
      () {
        expect(isCompleteGlyphFile(htmlPage()), isFalse);
        expect(
          isCompleteGlyphFile(Uint8List.fromList(utf8.encode('404 not found'))),
          isFalse,
        );
        final file = glyphFile('Noto Sans Regular', '0-255');
        expect(
          isCompleteGlyphFile(Uint8List.fromList([...file, 0xFF])),
          isFalse,
        );
      },
    );

    test('a length that runs past the end and a field number 0 are '
        'incomplete', () {
      expect(
        isCompleteGlyphFile(Uint8List.fromList([0x0A, 0xFF, 0xFF, 0x7F, 1])),
        isFalse,
      );
      expect(isCompleteGlyphFile(Uint8List.fromList([0x00, 0x01])), isFalse);
    });

    test('a length that wraps around to a negative number is incomplete and '
        'does not loop', () {
      // The length varint holds -11, which would send the walk back to the
      // start of the field.
      final bytes = Uint8List.fromList([
        0x0A,
        0xF5,
        ...List.filled(8, 0xFF),
        0x01,
      ]);
      expect(isCompleteGlyphFile(bytes), isFalse);
    });
  });

  group('isCompleteSpriteFile', () {
    test('a whole PNG and a JSON object are complete', () {
      expect(isCompleteSpriteFile('light.png', pngFile()), isTrue);
      expect(isCompleteSpriteFile('dark@2x.png', pngFile()), isTrue);
      expect(isCompleteSpriteFile('light.json', spriteJsonFile()), isTrue);
      expect(isCompleteSpriteFile('dark@2x.json', spriteJsonFile()), isTrue);
    });

    test('a PNG without its end chunk or cut anywhere is incomplete', () {
      final png = pngFile();
      for (var cut = 0; cut < png.length; cut++) {
        expect(
          isCompleteSpriteFile('light.png', Uint8List.sublistView(png, 0, cut)),
          isFalse,
          reason: 'cut at $cut of ${png.length}',
        );
      }
    });

    test(
      'a PNG with trailing bytes, an HTML page and a text are incomplete',
      () {
        expect(
          isCompleteSpriteFile(
            'light.png',
            Uint8List.fromList([...pngFile(), 0]),
          ),
          isFalse,
        );
        expect(isCompleteSpriteFile('light.png', htmlPage()), isFalse);
        expect(isCompleteSpriteFile('light.json', htmlPage()), isFalse);
      },
    );

    test('JSON that is cut off or no object is incomplete', () {
      final json = spriteJsonFile();
      expect(
        isCompleteSpriteFile(
          'light.json',
          Uint8List.sublistView(json, 0, json.length - 1),
        ),
        isFalse,
      );
      expect(
        isCompleteSpriteFile(
          'light.json',
          Uint8List.fromList(utf8.encode('[1,2]')),
        ),
        isFalse,
      );
      expect(isCompleteSpriteFile('light.json', Uint8List(0)), isFalse);
    });

    test('another file name is incomplete', () {
      expect(isCompleteSpriteFile('light.txt', spriteJsonFile()), isFalse);
    });
  });

  group('removeIncompleteMapCacheFiles', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('map_cache_check_'));
    tearDown(() => root.deleteSync(recursive: true));

    File put(String relative, List<int> bytes) {
      final file = File(p.join(root.path, relative))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return file;
    }

    test('deletes cut files and temporary files, keeps whole ones', () {
      final whole = glyphFile('Noto Sans Regular', '0-255');
      final good = put(
        p.join('glyphs', 'Noto Sans Regular', '0-255.pbf'),
        whole,
      );
      final cut = put(
        p.join('glyphs', 'Noto Sans Medium', '0-255.pbf'),
        whole.sublist(0, whole.length - 3),
      );
      final empty = put(
        p.join('glyphs', 'Noto Sans Italic', '0-255.pbf'),
        const [],
      );
      final temp = put(
        p.join('glyphs', 'Noto Sans Regular', '256-511.pbf$mapCacheTempSuffix'),
        whole,
      );
      final goodSprite = put(p.join('sprite', 'light.png'), pngFile());
      final cutSprite = put(p.join('sprite', 'dark.json'), htmlPage());
      final tempSprite = put(
        p.join('sprite', 'dark.png$mapCacheTempSuffix'),
        pngFile(),
      );
      final foreign = put(p.join('glyphs', 'Noto Sans Regular', 'notes.txt'), [
        1,
      ]);

      final removed = removeIncompleteMapCacheFiles(root.path);

      expect(removed, 5);
      expect(good.existsSync(), isTrue);
      expect(goodSprite.existsSync(), isTrue);
      expect(foreign.existsSync(), isTrue);
      for (final file in [cut, empty, temp, cutSprite, tempSprite]) {
        expect(file.existsSync(), isFalse, reason: file.path);
      }
    });

    test('a root without a cache and an unreadable layout do not throw', () {
      expect(removeIncompleteMapCacheFiles(p.join(root.path, 'missing')), 0);
      put(p.join('glyphs', allowedFontstacks.first), [1]);
      expect(removeIncompleteMapCacheFiles(root.path), 0);
    });
  });
}
