import 'dart:async';

import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/providers/instances_provider.dart';
import 'package:arrmate/presentation/screens/series/providers/episode_providers.dart';
import 'package:arrmate/presentation/screens/series/providers/series_metadata_provider.dart';
import 'package:arrmate/presentation/screens/series/widgets/episode_details_sheet.dart';
import 'package:arrmate/presentation/shared/providers/media_torrents_provider.dart';
import 'package:arrmate/presentation/widgets/common_widgets.dart';
import 'package:arrmate/presentation/widgets/media/extra_file_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../helpers/localized_app.dart';

void main() {
  testWidgets(
    'shows extras that match the episode file through ExtraFileCard',
    (tester) async {
      await _pumpSheet(
        tester,
        episode: _episodeWithFile(),
        extraFiles: [
          _extra(id: 1, episodeFileId: 100, path: 'Show.S01E01.en.srt'),
          _extra(id: 2, episodeFileId: 100, path: 'Show.S01E01.nfo'),
          _extra(id: 3, episodeFileId: 200, path: 'Show.S01E02.en.srt'),
        ],
      );

      expect(find.text('Extras'), findsOneWidget);
      expect(find.byType(ExtraFileCard), findsNWidgets(2));
      expect(find.text('Show.S01E01.en.srt'), findsOneWidget);
      expect(find.text('Show.S01E01.nfo'), findsOneWidget);
      expect(find.text('Show.S01E02.en.srt'), findsNothing);
    },
  );

  testWidgets('hides extras that belong to another episode file', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      episode: _episodeWithFile(),
      extraFiles: [
        _extra(id: 3, episodeFileId: 200, path: 'Show.S01E02.en.srt'),
      ],
    );

    expect(find.text('Extras'), findsOneWidget);
    expect(find.byType(ExtraFileCard), findsNothing);
    expect(find.text('No extra files'), findsOneWidget);
    expect(find.text('Show.S01E02.en.srt'), findsNothing);
  });

  testWidgets('shows the empty extras state when the episode has no file', (
    tester,
  ) async {
    var extrasRequested = false;

    await _pumpSheet(
      tester,
      episode: _episodeWithoutFile(),
      extraFiles: [
        _extra(id: 1, episodeFileId: 100, path: 'Show.S01E01.en.srt'),
      ],
      onExtrasRequested: () => extrasRequested = true,
    );

    expect(find.text('No file available'), findsOneWidget);
    expect(find.text('Extras'), findsOneWidget);
    expect(find.text('No extra files'), findsOneWidget);
    expect(find.byType(ExtraFileCard), findsNothing);
    expect(find.text('Show.S01E01.en.srt'), findsNothing);
    expect(extrasRequested, isFalse);
  });

  testWidgets('shows a loading indicator while extras are loading', (
    tester,
  ) async {
    final extras = Completer<List<SeriesExtraFile>>();

    await _pumpSheet(
      tester,
      episode: _episodeWithFile(),
      extrasFuture: extras.future,
      settle: false,
    );
    await tester.pump();

    expect(find.text('Extras'), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsWidgets);
    expect(find.byType(ExtraFileCard), findsNothing);

    extras.complete(const []);
    await tester.pumpAndSettle();
  });

  testWidgets('shows the empty extras state when the episode has no extras', (
    tester,
  ) async {
    await _pumpSheet(tester, episode: _episodeWithFile(), extraFiles: const []);

    expect(find.text('Extras'), findsOneWidget);
    expect(find.text('No extra files'), findsOneWidget);
    expect(find.byType(ExtraFileCard), findsNothing);
  });

  testWidgets('shows an error and retries when extras fail to load', (
    tester,
  ) async {
    var attempts = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentJellyfinInstanceProvider.overrideWithValue(null),
          episodeHistoryProvider(10).overrideWith((ref) async => []),
          seriesTorrentsProvider(
            1,
          ).overrideWith((ref) async => MediaTorrents.skipped),
          seriesExtraFilesProvider(1).overrideWith((ref) async {
            attempts++;
            if (attempts == 1) {
              throw Exception('extras unavailable');
            }
            return [
              _extra(id: 1, episodeFileId: 100, path: 'Show.S01E01.en.srt'),
            ];
          }),
        ],
        child: MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: EpisodeDetailsSheet(episode: _episodeWithFile()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed to load extra files'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Failed to load extra files'), findsNothing);
    expect(find.text('Show.S01E01.en.srt'), findsOneWidget);
    expect(find.byType(ExtraFileCard), findsOneWidget);
    expect(attempts, 2);
  });
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  required Episode episode,
  List<SeriesExtraFile> extraFiles = const [],
  Future<List<SeriesExtraFile>>? extrasFuture,
  VoidCallback? onExtrasRequested,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentJellyfinInstanceProvider.overrideWithValue(null),
        episodeHistoryProvider(episode.id).overrideWith((ref) async => []),
        seriesTorrentsProvider(
          episode.seriesId,
        ).overrideWith((ref) async => MediaTorrents.skipped),
        seriesExtraFilesProvider(episode.seriesId).overrideWith((ref) {
          onExtrasRequested?.call();
          return extrasFuture ?? Future.value(extraFiles);
        }),
      ],
      child: MaterialApp(
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        home: Scaffold(body: EpisodeDetailsSheet(episode: episode)),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  }
}

Episode _episodeWithFile() {
  return Episode(
    id: 10,
    seriesId: 1,
    seasonNumber: 1,
    episodeNumber: 1,
    title: 'Pilot',
    hasFile: true,
    episodeFileId: 100,
    episodeFile: MediaFile(
      id: 100,
      relativePath: 'Show.S01E01.mkv',
      size: 1024,
      dateAdded: DateTime(2024),
    ),
  );
}

Episode _episodeWithoutFile() {
  return const Episode(
    id: 11,
    seriesId: 1,
    seasonNumber: 1,
    episodeNumber: 2,
    title: 'Missing',
    hasFile: false,
  );
}

SeriesExtraFile _extra({
  required int id,
  required int? episodeFileId,
  required String path,
}) {
  return SeriesExtraFile(
    id: id,
    seriesId: 1,
    seasonNumber: 1,
    episodeFileId: episodeFileId,
    relativePath: path,
    extension: path.split('.').last,
    type: path.endsWith('.nfo')
        ? ExtraFileType.metadata
        : ExtraFileType.subtitle,
  );
}
