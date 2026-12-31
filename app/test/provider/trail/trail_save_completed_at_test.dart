import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/trail/trail_save_provider.dart';

void main() {
  Trail recording({required bool completed}) => Trail(
    id: 'trail0000000001',
    name: 'Sample Trail',
    date: DateTime.utc(2020, 6, 1),
    completed: completed,
    movingDuration: 3600,
    created: DateTime(2026),
    updated: DateTime(2026),
  );

  Future<Map<String, String>> fieldsOfUpdate({
    required bool wasCompleted,
  }) async {
    late FormData sent;
    final dio = Dio(BaseOptions(baseUrl: 'https://example.org'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          sent = options.data as FormData;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'id': 'trail0000000001',
                'name': 'Sample Trail',
                'created': '2026-01-01 00:00:00.000Z',
                'updated': '2026-01-01 00:00:00.000Z',
              },
            ),
          );
        },
      ),
    );
    final container = ProviderContainer(
      overrides: [apiProvider.overrideWithValue(dio)],
    );
    addTearDown(container.dispose);

    await container
        .read(trailSaveProvider.notifier)
        .updateTrail(
          recording(completed: wasCompleted),
          recording(completed: true),
          authorId: 'actor0000000001',
          newPhotos: const [],
          removedPhotoFilenames: const [],
        );
    return Map.fromEntries(sent.fields);
  }

  test('editing a completed trail leaves its completion date alone', () async {
    final fields = await fieldsOfUpdate(wasCompleted: true);
    expect(fields['completed'], 'true');
    expect(fields, isNot(contains('completed_at')));
  });

  test('marking a recording as completed sends its day', () async {
    final fields = await fieldsOfUpdate(wasCompleted: false);
    expect(fields['completed_at'], '2020-06-01');
  });
}
