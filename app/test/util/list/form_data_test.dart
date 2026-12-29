import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/list/form_data.dart';

void main() {
  Future<List<String>> fields({
    List<String>? trails,
    bool removeImage = false,
  }) async {
    final data = await listFormData(
      id: 'l1',
      name: 'Name',
      description: '',
      public: true,
      trails: trails,
      removeImage: removeImage,
    );
    return [for (final field in data.fields) '${field.key}=${field.value}'];
  }

  test('leaves out trails and image that did not change', () async {
    expect(await fields(), [
      'id=l1',
      'name=Name',
      'description=',
      'public=true',
    ]);
  });

  test('repeats the trails in order', () async {
    expect(
      await fields(trails: ['b', 'a']),
      containsAllInOrder(['trails=b', 'trails=a']),
    );
  });

  test('clears trails and image with an empty value', () async {
    expect(
      await fields(trails: [], removeImage: true),
      containsAll(['trails=', 'avatar=']),
    );
  });
}
