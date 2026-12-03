import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/trail/trail_quick_filter_bar.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/routes/trail_filter_screen.dart';

const _filterId = 'map';
const _ratedLabels = {'Easy', 'Moderate', 'Difficult'};
const _unratedLabel = 'Not specified';
const _allLabels = {..._ratedLabels, _unratedLabel};

class _DefaultFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async => defaultFilter;
}

class _EmptyCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

final _quickDifficulty = find.widgetWithText(ActionChip, 'Difficulty');
final _reset = find.widgetWithText(TextButton, 'Reset');

Finder _option(String grade) => find.widgetWithText(FilterChip, grade);

Finder _iconButton(FaIconData icon) =>
    find.widgetWithIcon(IconButton, icon.data);

Future<ProviderContainer> _pumpFilters(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        trailFilterProvider(_filterId).overrideWith(_DefaultFilter.new),
        categoryProvider.overrideWith(_EmptyCategories.new),
        subcategoryProvider.overrideWithValue(const []),
        authProvider.overrideWith(_SignedOut.new),
        unitProvider.overrideWithValue('metric'),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              const TrailQuickFilterBar(filterId: _filterId),
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          const TrailFilterScreen(filterId: _filterId),
                    ),
                  ),
                  child: const Text('Open full filter'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(_quickDifficulty));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _expectSelected(WidgetTester tester, Set<String> selected) {
  for (final label in _allLabels) {
    expect(
      tester.widget<FilterChip>(_option(label)).selected,
      selected.contains(label),
      reason: label,
    );
  }
}

void _expectQuickActive(WidgetTester tester, bool active) {
  final colorScheme = Theme.of(tester.element(_quickDifficulty)).colorScheme;
  expect(
    tester.widget<ActionChip>(_quickDifficulty).backgroundColor,
    active ? colorScheme.primaryContainer : colorScheme.secondaryContainer,
  );
  expect(_reset, active ? findsOneWidget : findsNothing);
}

void main() {
  testWidgets(
    'quick sheet preserves selection and only highlights a restriction',
    (tester) async {
      final container = await _pumpFilters(tester);
      TrailFilter filter() =>
          container.read(trailFilterProvider(_filterId)).requireValue;
      final close = _iconButton(FontAwesomeIcons.xmark);

      _expectQuickActive(tester, false);
      await _tap(tester, _quickDifficulty);
      _expectSelected(tester, _allLabels);

      await _tap(tester, _option(_unratedLabel));
      await _tap(tester, close);
      expect(filter().toFilterText(), contains('difficulty IN [0,1,2]'));
      _expectQuickActive(tester, true);

      await _tap(tester, _quickDifficulty);
      _expectSelected(tester, _ratedLabels);
      for (final label in _ratedLabels) {
        await _tap(tester, _option(label));
      }
      await _tap(tester, close);
      expect(filter().difficulty, isEmpty);
      _expectQuickActive(tester, false);

      await _tap(tester, _quickDifficulty);
      _expectSelected(tester, {});
      await _tap(tester, _option(_unratedLabel));
      expect(filter().difficulty, [null]);
      await _tap(tester, _option('Easy'));
      await _tap(tester, close);
      expect(filter().difficulty, [null, TrailDifficulty.easy]);
      _expectQuickActive(tester, true);

      await _tap(tester, _reset);
      _expectQuickActive(tester, false);
      await _tap(tester, _quickDifficulty);
      _expectSelected(tester, _allLabels);
    },
  );

  testWidgets('full filter applies immediately, persists on back and resets', (
    tester,
  ) async {
    final container = await _pumpFilters(tester);
    final provider = trailFilterProvider(_filterId);
    final openFull = find.text('Open full filter');

    await _tap(tester, openFull);
    _expectSelected(tester, _allLabels);
    for (final label in _ratedLabels) {
      await _tap(tester, _option(label));
    }
    expect(container.read(provider).requireValue.difficulty, [null]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    _expectQuickActive(tester, true);

    await _tap(tester, _quickDifficulty);
    _expectSelected(tester, {_unratedLabel});
    await _tap(tester, _iconButton(FontAwesomeIcons.xmark));
    await _tap(tester, openFull);
    _expectSelected(tester, {_unratedLabel});
    await _tap(tester, _iconButton(FontAwesomeIcons.filterCircleXmark));
    _expectSelected(tester, _allLabels);
    await tester.pageBack();
    await tester.pumpAndSettle();
    _expectQuickActive(tester, false);
  });
}
