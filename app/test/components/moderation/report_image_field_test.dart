// Mounts the real image field with a picker the test controls and real small
// files on disk. Only the system picker is replaced, except in the one test
// that checks what the default picker asks the plugin for.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/components/moderation/report_image_field.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/util/moderation/report_image.dart';

const _jpegHead = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('report_image_field');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  String write(String name, List<int> bytes) {
    final file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return file.path;
  }

  String writeJpeg(String name) =>
      write(name, [..._jpegHead, ...List.filled(64, 0)]);

  late List<ImageSource> asked;
  late List<ReportImage?> changes;
  late List<bool> busy;
  late FocusNode addFocus;
  late FocusNode removeFocus;

  Future<void> pump(
    WidgetTester tester, {
    required ReportImagePicker picker,
    bool enabled = true,
    ReportFailure? error,
    Size size = const Size(800, 1200),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    asked = [];
    changes = [];
    busy = [];
    addFocus = FocusNode();
    removeFocus = FocusNode();
    addTearDown(addFocus.dispose);
    addTearDown(removeFocus.dispose);

    ReportImage? current;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ReportImageField(
                image: current,
                enabled: enabled,
                error: error,
                addFocusNode: addFocus,
                removeFocusNode: removeFocus,
                picker: (source) {
                  asked.add(source);
                  return picker(source);
                },
                onBusyChanged: busy.add,
                onChanged: (image) {
                  changes.add(image);
                  setState(() => current = image);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Lets real file reads finish. Every step of a read completes in the real
  /// event loop and its continuation runs on the next pump of the fake clock.
  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> choose(WidgetTester tester, String row) async {
    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(row));
    await tester.pump();
    await settleIo(tester);
  }

  testWidgets('offers the gallery and the camera', (tester) async {
    await pump(tester, picker: (_) async => null);

    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();

    expect(find.text('Choose from gallery'), findsOneWidget);
    expect(find.text('Take photo'), findsOneWidget);
  });

  for (final entry in {
    'Choose from gallery': ImageSource.gallery,
    'Take photo': ImageSource.camera,
  }.entries) {
    testWidgets('${entry.key} asks the picker for ${entry.value.name}', (
      tester,
    ) async {
      await pump(tester, picker: (_) async => null);

      await choose(tester, entry.key);

      expect(asked, [entry.value]);
    });
  }

  for (final source in ImageSource.values) {
    testWidgets('the system picker is asked for 2048 x 2048 at 85 from '
        'the ${source.name}', (tester) async {
      const channel = MethodChannel('plugins.flutter.io/image_picker');
      final calls = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.arguments as Map<Object?, Object?>);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await pickReportImage(source);

      expect(calls, hasLength(1));
      expect(calls.single['maxWidth'], 2048.0);
      expect(calls.single['maxHeight'], 2048.0);
      expect(calls.single['imageQuality'], 85);
      expect(calls.single['source'], source.index);
    });
  }

  testWidgets('closing the sheet changes nothing and returns focus', (
    tester,
  ) async {
    await pump(tester, picker: (_) async => null);
    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Choose from gallery'), findsNothing);
    expect(asked, isEmpty);
    expect(changes, isEmpty);
    expect(find.textContaining('could not'), findsNothing);
    expect(addFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('a cancelled picker changes nothing and shows no error', (
    tester,
  ) async {
    await pump(tester, picker: (_) async => null);
    addFocus.requestFocus();
    await tester.pump();

    await choose(tester, 'Choose from gallery');

    expect(changes, isEmpty);
    expect(busy, [true, false]);
    expect(find.byType(InlineErrorLine), findsNothing);
    expect(find.text('Add image'), findsOneWidget);
    expect(find.text('Preparing image'), findsNothing);
    expect(addFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('a second tap before the sheet shows opens one sheet', (
    tester,
  ) async {
    await pump(tester, picker: (_) async => null);

    await tester.tap(find.text('Add image'));
    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();

    expect(find.text('Choose from gallery'), findsOneWidget);
  });

  testWidgets('shows that the image is prepared and blocks a second pick', (
    tester,
  ) async {
    final answer = Completer<XFile?>();
    await pump(tester, picker: (_) => answer.future);
    final handle = tester.ensureSemantics();

    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from gallery'));
    await tester.pump();

    expect(find.text('Preparing image'), findsOneWidget);
    expect(find.bySemanticsLabel('Preparing image'), findsOneWidget);
    expect(busy, [true]);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Add image'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Add image'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Choose from gallery'), findsNothing);
    expect(asked, hasLength(1));

    answer.complete(null);
    await tester.pump();
    handle.dispose();
  });

  testWidgets('accepts a JPEG whatever its name says', (tester) async {
    final path = writeJpeg('photo.heic');
    await pump(tester, picker: (_) async => XFile(path));
    final handle = tester.ensureSemantics();

    await choose(tester, 'Choose from gallery');

    expect(changes, hasLength(1));
    expect(changes.single!.name, 'photo.heic');
    expect(changes.single!.mediaType.mimeType, 'image/jpeg');
    expect(find.text('photo.heic'), findsOneWidget);
    expect(find.text('Remove image'), findsOneWidget);
    expect(find.bySemanticsLabel('Remove image photo.heic'), findsOneWidget);
    expect(find.text('Add image'), findsNothing);
    handle.dispose();
  });

  testWidgets('removing the image brings the button back with focus', (
    tester,
  ) async {
    final path = writeJpeg('photo.jpg');
    await pump(tester, picker: (_) async => XFile(path));
    await choose(tester, 'Choose from gallery');

    await tester.tap(find.text('Remove image'));
    await tester.pump();
    await tester.pump();

    expect(changes.last, isNull);
    expect(find.text('Add image'), findsOneWidget);
    expect(addFocus.hasPrimaryFocus, isTrue);
  });

  group('refuses', () {
    testWidgets('a text file named like a photo', (tester) async {
      final path = write('photo.jpg', 'not an image at all'.codeUnits);
      await pump(tester, picker: (_) async => XFile(path));

      await choose(tester, 'Choose from gallery');

      expect(
        find.text('This image format is not supported. Use JPEG, PNG or WebP.'),
        findsOneWidget,
      );
      expect(changes, isEmpty);
      expect(find.text('Add image'), findsOneWidget);
    });

    testWidgets('a GIF', (tester) async {
      final path = write('anim.gif', 'GIF89a'.codeUnits + List.filled(32, 0));
      await pump(tester, picker: (_) async => XFile(path));

      await choose(tester, 'Choose from gallery');

      expect(
        find.text('This image format is not supported. Use JPEG, PNG or WebP.'),
        findsOneWidget,
      );
      expect(changes, isEmpty);
    });

    testWidgets('a file one byte over the limit', (tester) async {
      final path = write(
        'big.jpg',
        Uint8List(kMaxReportImageBytes + 1)..setRange(0, 3, _jpegHead),
      );
      await pump(tester, picker: (_) async => XFile(path));

      await choose(tester, 'Choose from gallery');

      expect(
        find.text('The image is larger than 10 MB. Choose a smaller one.'),
        findsOneWidget,
      );
      expect(changes, isEmpty);
    });

    testWidgets('a file that is gone', (tester) async {
      final path = '${dir.path}/gone.jpg';
      await pump(tester, picker: (_) async => XFile(path));

      await choose(tester, 'Choose from gallery');

      expect(
        find.text('The image could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(changes, isEmpty);
      expect(busy, [true, false]);
    });

    testWidgets('and the line goes away with the next try', (tester) async {
      final bad = write('photo.jpg', 'text'.codeUnits);
      final good = writeJpeg('good.jpg');
      var next = bad;
      await pump(tester, picker: (_) async => XFile(next));
      await choose(tester, 'Choose from gallery');
      expect(find.textContaining('not supported'), findsOneWidget);

      next = good;
      await choose(tester, 'Choose from gallery');

      expect(find.textContaining('not supported'), findsNothing);
      expect(changes, hasLength(1));
    });
  });

  group('shows picker errors', () {
    for (final entry in {
      'no_available_camera': 'No camera is available on this device.',
      'camera_access_denied':
          'Camera access is turned off for wanderer. Turn it on in the '
          'system settings, or choose an image from the gallery.',
      'photo_access_denied': 'The image could not be loaded. Please try again.',
    }.entries) {
      testWidgets(entry.key, (tester) async {
        await pump(
          tester,
          picker: (_) async => throw PlatformException(code: entry.key),
        );

        await choose(tester, 'Take photo');

        expect(find.text(entry.value), findsOneWidget);
        expect(changes, isEmpty);
        expect(find.text('Add image'), findsOneWidget);
        expect(busy, [true, false]);
      });
    }
  });

  testWidgets('shows the failed line for any other picker error', (
    tester,
  ) async {
    await pump(
      tester,
      picker: (_) async => throw MissingPluginException('no image picker'),
    );

    await choose(tester, 'Take photo');

    expect(
      find.text('The image could not be loaded. Please try again.'),
      findsOneWidget,
    );
    expect(changes, isEmpty);
    expect(busy, [true, false]);
  });

  testWidgets('ignores an answer that arrives after the screen is gone', (
    tester,
  ) async {
    final path = writeJpeg('late.jpg');
    final answer = Completer<XFile?>();
    await pump(tester, picker: (_) => answer.future);
    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo'));
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    answer.complete(XFile(path));
    await settleIo(tester);

    expect(changes, isEmpty);
    expect(busy, [true]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a glyph for a file that cannot be decoded', (
    tester,
  ) async {
    final path = writeJpeg('broken.jpg');
    await pump(tester, picker: (_) async => XFile(path));

    await choose(tester, 'Choose from gallery');
    await settleIo(tester);
    await settleIo(tester);

    expect(
      find.byWidgetPredicate(
        (w) =>
            w is FaIcon &&
            w.icon?.codePoint == FontAwesomeIcons.image.codePoint,
      ),
      findsOneWidget,
    );
  });

  for (final entry in {
    ReportFailure.imageSize:
        'The image is larger than 10 MB. Choose a smaller one.',
    ReportFailure.imageType:
        'This image format is not supported. Use JPEG, PNG or WebP.',
  }.entries) {
    testWidgets('names a refusal of the server (${entry.key.name}) under '
        'the chosen image', (tester) async {
      final path = writeJpeg('photo.jpg');
      await pump(tester, picker: (_) async => XFile(path), error: entry.key);
      expect(find.text(entry.value), findsNothing);

      await choose(tester, 'Choose from gallery');

      expect(find.text(entry.value), findsOneWidget);
      expect(find.text('photo.jpg'), findsOneWidget);
    });
  }

  testWidgets('wraps a long file name at 320 dp and 200 percent text', (
    tester,
  ) async {
    final name = '${'n' * 86}.jpg';
    final path = writeJpeg(name);
    await pump(
      tester,
      picker: (_) async => XFile(path),
      size: const Size(320, 800),
      textScale: 2.0,
    );

    await choose(tester, 'Choose from gallery');

    expect(find.textContaining('nnnn'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cannot be used while disabled', (tester) async {
    final path = writeJpeg('photo.jpg');
    await pump(tester, picker: (_) async => XFile(path), enabled: false);

    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Add image'),
          )
          .onPressed,
      isNull,
    );
  });
}
