import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/search/search_result_tiles.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';

class _EmptyCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

// The search API's Meilisearch hit (not the trail detail's string grade).
Map<String, dynamic> _hit(int? difficulty) => {
  'id': 'trail-1',
  'author': 'actor-1',
  'author_name': '',
  'author_avatar': '',
  'name': 'Ridge walk',
  'description': '',
  'location': 'Ridge',
  'distance': 1500,
  'elevation_gain': 200,
  'elevation_loss': 100,
  'duration': 3600,
  'difficulty': difficulty,
  'category_id': null,
  'completed': false,
  'date': 1767225600,
  'created': 1767225600,
  'public': true,
  'thumbnail': '',
  'like_count': 0,
  'gpx': 'ridge.gpx',
  '_geo': {'lat': 47, 'lng': 11},
};

void main() {
  for (final (difficulty, label) in [
    (null, null),
    (0, 'Easy'),
    (1, 'Moderate'),
    (2, 'Difficult'),
  ]) {
    testWidgets('renders a search hit with difficulty $difficulty', (
      tester,
    ) async {
      final trail = TrailSearchResult.fromJson(_hit(difficulty));
      expect(trail.summaryDifficulty, difficulty);
      expect(trail.toJson(), containsPair('difficulty', difficulty));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            categoryProvider.overrideWith(_EmptyCategories.new),
            subcategoryProvider.overrideWithValue(const []),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SearchTrailTile(trail: trail, unit: 'metric', onTap: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ridge walk'), findsOneWidget);
      expect(
        find.text(label == null ? '1.50 km' : '$label · 1.50 km'),
        findsOneWidget,
      );
    });
  }
}
