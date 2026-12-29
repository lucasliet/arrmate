import 'package:arrmate/core/platform/platform_capabilities.dart';
import 'package:arrmate/core/utils/discovery_results.dart';
import 'package:arrmate/data/api/media_metadata_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/movies/movie_add_sheet.dart';
import 'package:arrmate/presentation/screens/series/series_add_sheet.dart';
import 'package:arrmate/presentation/shared/providers/media_preview_details_provider.dart';
import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/localized_app.dart';

class _FakeMetadataService extends MediaMetadataService {
  _FakeMetadataService({this.details, this.fails = false});

  final MediaPreviewDetails? details;
  final bool fails;
  final requested = <int>[];

  Future<MediaPreviewDetails> _answer(int id) async {
    requested.add(id);
    if (fails) throw Exception('offline');
    return details!;
  }

  @override
  Future<MediaPreviewDetails> getMovieDetails(int tmdbId) => _answer(tmdbId);

  @override
  Future<MediaPreviewDetails> getSeriesDetails(int tvdbId) => _answer(tvdbId);
}

Movie _movie({String? originalTitle}) => Movie(
  tmdbId: 1419406,
  title: 'Operação Sombra',
  originalTitle: originalTitle,
  sortTitle: 'operacao sombra',
  year: 2025,
  runtime: 142,
  status: MovieStatus.released,
  isAvailable: true,
  minimumAvailability: MovieStatus.released,
  monitored: false,
  qualityProfileId: 0,
  added: DateTime(2025),
);

Future<void> _pump(
  WidgetTester tester,
  Widget sheet,
  MediaMetadataService service, {
  bool isWeb = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaMetadataServiceProvider.overrideWithValue(service),
        platformCapabilitiesProvider.overrideWithValue(
          PlatformCapabilities.forPlatform(
            isWeb: isWeb,
            targetPlatform: TargetPlatform.android,
          ),
        ),
        currentRadarrInstanceProvider.overrideWithValue(null),
        currentSonarrInstanceProvider.overrideWithValue(null),
        currentJellyfinInstanceProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        theme: AppTheme.light(AppColorScheme.blue),
        home: Scaffold(body: sheet),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Add media discovery filters', () {
    for (final sheet in [
      const MovieAddSheet(embedded: true),
      const SeriesAddSheet(embedded: true),
    ]) {
      for (final width in [320.0, 390.0, 1200.0]) {
        testWidgets(
          '${sheet.runtimeType} keeps the sort label clear at width $width',
          (tester) async {
            // Given a discovery sheet using the production input theme.
            await tester.binding.setSurfaceSize(Size(width, 800));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await _pump(tester, sheet, _FakeMetadataService());

            // When the controls are displayed.
            final search = tester.getRect(find.byType(TextField));
            final label = tester.getRect(find.text('Sort'));
            final dropdown = find.byType(
              DropdownButtonFormField<DiscoverySortOption>,
            );
            final sort = tester.getRect(dropdown);
            final chip = tester.getRect(find.byType(FilterChip));

            // Then the label is outside both input borders, with a visible gap.
            expect(label.top - search.bottom, greaterThanOrEqualTo(16));
            expect(sort.top - label.bottom, greaterThanOrEqualTo(8));
            expect(
              tester
                  .widget<DropdownButtonFormField<DiscoverySortOption>>(
                    dropdown,
                  )
                  .initialValue,
              DiscoverySortOption.relevance,
            );
            if (width < 480) {
              expect(chip.top - sort.bottom, greaterThanOrEqualTo(8));
            } else {
              expect(chip.left - sort.right, closeTo(12, 0.01));
              expect(chip.right, closeTo(search.right, 0.01));
            }
            expect(tester.takeException(), isNull);

            // Sorting and filtering remain interactive.
            await tester.tap(dropdown);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Latest').last);
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<DropdownButtonFormField<DiscoverySortOption>>(
                    dropdown,
                  )
                  .initialValue,
              DiscoverySortOption.latest,
            );
            await tester.tap(find.byType(FilterChip));
            await tester.pumpAndSettle();
            expect(
              tester.widget<FilterChip>(find.byType(FilterChip)).selected,
              isFalse,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('MovieAddSheet preview', () {
    testWidgets('should show the original title, the cast and the crew', (
      tester,
    ) async {
      // Given
      final service = _FakeMetadataService(
        details: const MediaPreviewDetails(
          originalTitle: '捕风追影',
          englishTitle: "The Shadow's Edge",
          cast: [MediaCredit(name: 'Jackie Chan', role: 'Wong Tak-Chung')],
          crew: [MediaCredit(name: 'Larry Yang', role: 'Director')],
        ),
      );

      // When
      await _pump(
        tester,
        MovieAddSheet(initialMovie: _movie(), embedded: true),
        service,
      );

      // Then
      expect(service.requested, [1419406]);
      expect(find.text('Operação Sombra (2025)'), findsOneWidget);
      expect(find.text('Original title: 捕风追影'), findsOneWidget);
      expect(find.text("English title: The Shadow's Edge"), findsOneWidget);
      expect(find.text('Jackie Chan'), findsOneWidget);
      expect(find.text('Larry Yang'), findsOneWidget);
    });

    testWidgets(
      'should keep the original title Radarr sent when the details fail',
      (tester) async {
        // When
        await _pump(
          tester,
          MovieAddSheet(
            initialMovie: _movie(originalTitle: '捕风追影'),
            embedded: true,
          ),
          _FakeMetadataService(fails: true),
        );

        // Then
        expect(find.text('Original title: 捕风追影'), findsOneWidget);
        expect(find.text('Cast'), findsNothing);
        expect(find.text('Configure Addition'), findsOneWidget);
      },
    );

    testWidgets('should omit the original title when it does not differ', (
      tester,
    ) async {
      // When
      await _pump(
        tester,
        MovieAddSheet(
          initialMovie: _movie(originalTitle: 'Operação Sombra'),
          embedded: true,
        ),
        _FakeMetadataService(details: const MediaPreviewDetails()),
      );

      // Then
      expect(find.textContaining('Original title'), findsNothing);
      expect(find.textContaining('English title'), findsNothing);
    });
  });

  group('web build', () {
    testWidgets('should not ask the metadata servers, which send no CORS', (
      tester,
    ) async {
      // Given
      final service = _FakeMetadataService(
        details: const MediaPreviewDetails(
          cast: [MediaCredit(name: 'Jackie Chan')],
        ),
      );

      // When
      await _pump(
        tester,
        MovieAddSheet(
          initialMovie: _movie(originalTitle: '捕风追影'),
          embedded: true,
        ),
        service,
        isWeb: true,
      );

      // Then
      expect(service.requested, isEmpty);
      expect(find.text('Cast'), findsNothing);
      expect(find.text('Original title: 捕风追影'), findsOneWidget);
    });
  });

  group('SeriesAddSheet preview', () {
    testWidgets('should show the cast of the series', (tester) async {
      // Given
      final service = _FakeMetadataService(
        details: const MediaPreviewDetails(
          cast: [MediaCredit(name: 'Bryan Cranston', role: 'Walter White')],
        ),
      );
      final series = Series.fromJson(const {
        'tvdbId': 81189,
        'title': 'Breaking Bad',
        'sortTitle': 'breaking bad',
        'year': 2008,
        'status': 'ended',
        'added': '2008-01-20T00:00:00Z',
        'seasons': <dynamic>[],
      });

      // When
      await _pump(
        tester,
        SeriesAddSheet(initialSeries: series, embedded: true),
        service,
      );

      // Then
      expect(service.requested, [81189]);
      expect(find.text('Cast'), findsOneWidget);
      expect(find.text('Bryan Cranston'), findsOneWidget);
      expect(find.text('Walter White'), findsOneWidget);
    });
  });
}
