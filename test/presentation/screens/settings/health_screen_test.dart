import 'dart:async';

import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/domain/repositories/repositories.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:mocktail/mocktail.dart';
import 'package:arrmate/presentation/providers/advanced_providers.dart';
import 'package:arrmate/presentation/screens/settings/health_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../helpers/localized_app.dart';
import '../../../helpers/progress_evidence.dart';

class _StubHealthNotifier extends HealthNotifier {
  _StubHealthNotifier(this.overview);

  final HealthOverview overview;

  @override
  Future<HealthOverview> build() async => overview;

  @override
  Future<void> runHealthChecks() async {}
}

class _PendingHealthNotifier extends HealthNotifier {
  _PendingHealthNotifier(this.result);

  final Future<HealthOverview> result;

  @override
  Future<HealthOverview> build() => result;
}

class _MovieRepository extends Mock implements MovieRepository {}

class _SeriesRepository extends Mock implements SeriesRepository {}

void main() {
  testWidgets(
    'shield refresh shows independent stages, previous results and targeted retry',
    (tester) async {
      final movie = _MovieRepository();
      final series = _SeriesRepository();
      final delayedIndexer = Completer<void>();
      final delayedSonarr = Completer<void>();
      final retry = Completer<List<HealthCheck>>();
      const oldWarning = HealthCheck(
        source: 'IndexerStatusCheck',
        type: 'warning',
        message: 'Indexer previously unavailable',
        wikiUrl: '',
      );
      const currentWarning = HealthCheck(
        source: 'AllowedHostsCheck',
        type: 'warning',
        message: 'Radarr current warning',
        wikiUrl: '',
      );
      var movieLoads = 0;
      var seriesLoads = 0;
      when(movie.getHealth).thenAnswer((_) async {
        movieLoads++;
        return movieLoads == 1 ? [oldWarning] : [currentWarning];
      });
      when(series.getHealth).thenAnswer((_) {
        seriesLoads++;
        if (seriesLoads == 2) return Future.error(StateError('offline'));
        if (seriesLoads == 3) return retry.future;
        return Future.value([]);
      });
      when(movie.testAllIndexers).thenAnswer((_) => delayedIndexer.future);
      when(movie.healthCheck).thenAnswer((_) async {});
      when(series.healthCheck).thenAnswer((_) => delayedSonarr.future);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            movieRepositoryProvider.overrideWithValue(movie),
            seriesRepositoryProvider.overrideWithValue(series),
          ],
          child: const MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: HealthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shield = find.widgetWithIcon(IconButton, Icons.health_and_safety);
      await tester.tap(shield);
      await tester.pump();
      expect(tester.widget<IconButton>(shield).onPressed, isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      expect(find.text('Previous health results'), findsOneWidget);
      expect(find.text('Indexer previously unavailable'), findsOneWidget);
      expect(find.text('Testing indexers'), findsOneWidget);
      expect(find.text('Starting health check…'), findsOneWidget);

      delayedIndexer.complete();
      await tester.pump();
      expect(find.text('Waiting for server checks…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('Status received'), findsOneWidget);
      expect(find.text('Starting health check…'), findsOneWidget);
      expect(tester.widget<IconButton>(shield).onPressed, isNull);
      expect(movieLoads, 2);
      expect(seriesLoads, 1);

      delayedSonarr.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Sonarr connection failed'), findsOneWidget);
      expect(find.text('Indexer previously unavailable'), findsNothing);
      expect(tester.widget<IconButton>(shield).onPressed, isNotNull);

      final retryButton = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Retry status for Sonarr',
      );
      await tester.tap(retryButton);
      await tester.pump();
      expect(tester.widget<IconButton>(shield).onPressed, isNull);
      expect(tester.widget<IconButton>(retryButton).onPressed, isNull);
      expect(find.text('Loading health status'), findsOneWidget);
      expect(find.text('Previous health results'), findsOneWidget);
      retry.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('Radarr current warning'), findsOneWidget);
      expect(find.text('Sonarr connection failed'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(movieLoads, 2);
      expect(seriesLoads, 3);
      verify(movie.healthCheck).called(1);
      verify(series.healthCheck).called(1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'landscape health progress scrolls with large text and retains previous results',
    (tester) async {
      await prepareProgressEvidence(tester);
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final movie = _MovieRepository();
      final series = _SeriesRepository();
      final indexer = Completer<void>();
      final sonarr = Completer<void>();
      const previous = HealthCheck(
        source: 'IndexerStatusCheck',
        type: 'warning',
        message: 'Previous indexer warning',
        wikiUrl: '',
      );
      when(movie.getHealth).thenAnswer((_) async => [previous]);
      when(series.getHealth).thenAnswer((_) async => []);
      when(movie.testAllIndexers).thenAnswer((_) => indexer.future);
      when(movie.healthCheck).thenAnswer((_) async {});
      when(series.healthCheck).thenAnswer((_) => sonarr.future);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            movieRepositoryProvider.overrideWithValue(movie),
            seriesRepositoryProvider.overrideWithValue(series),
          ],
          child: const MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: HealthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shield = find.widgetWithIcon(IconButton, Icons.health_and_safety);
      await tester.tap(shield);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Testing indexers'), findsOneWidget);
      expect(tester.widget<IconButton>(shield).onPressed, isNull);
      await captureProgress(tester, 'health-landscape-progress');
      final scrollable = find.byType(Scrollable);
      expect(scrollable, findsOneWidget);
      await tester.drag(scrollable, const Offset(0, -220));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.text('Previous indexer warning').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await captureProgress(tester, 'health-landscape-previous-results');

      indexer.complete();
      sonarr.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.widget<IconButton>(shield).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await captureProgress(tester, 'health-landscape-completed');
    },
  );

  testWidgets(
    'healthy previous results do not overflow a short landscape viewport',
    (tester) async {
      await prepareProgressEvidence(tester);
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final movie = _MovieRepository();
      final series = _SeriesRepository();
      final radarrCheck = Completer<void>();
      final sonarrCheck = Completer<void>();
      when(movie.getHealth).thenAnswer((_) async => []);
      when(series.getHealth).thenAnswer((_) async => []);
      when(movie.healthCheck).thenAnswer((_) => radarrCheck.future);
      when(series.healthCheck).thenAnswer((_) => sonarrCheck.future);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            movieRepositoryProvider.overrideWithValue(movie),
            seriesRepositoryProvider.overrideWithValue(series),
          ],
          child: const MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: HealthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithIcon(IconButton, Icons.health_and_safety),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await captureProgress(tester, 'health-landscape-healthy-progress');
      await tester.drag(find.byType(Scrollable), const Offset(0, -170));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('No server issues found').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureProgress(tester, 'health-landscape-healthy-previous');
      radarrCheck.complete();
      sonarrCheck.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('should not show a healthy state when every source fails', (
    tester,
  ) async {
    // Given
    const overview = HealthOverview(
      configuredSourceCount: 2,
      connectionFailures: [
        HealthConnectionFailure(
          service: 'Radarr',
          operation: HealthConnectionOperation.loadStatus,
        ),
        HealthConnectionFailure(
          service: 'Sonarr',
          operation: HealthConnectionOperation.loadStatus,
        ),
      ],
    );

    // When
    await _pumpScreen(tester, overview);

    // Then
    expect(find.text('Connection issues'), findsOneWidget);
    expect(find.text('Radarr connection failed'), findsOneWidget);
    expect(find.text('Sonarr connection failed'), findsOneWidget);
    expect(find.text('No server issues found'), findsNothing);
  });

  testWidgets('should show connection failures alongside server warnings', (
    tester,
  ) async {
    // Given
    const overview = HealthOverview(
      configuredSourceCount: 2,
      serverChecks: [
        HealthCheck(
          source: 'Indexer',
          type: 'warning',
          message: 'Indexer is unavailable',
          wikiUrl: '',
        ),
      ],
      connectionFailures: [
        HealthConnectionFailure(
          service: 'Sonarr',
          operation: HealthConnectionOperation.loadStatus,
        ),
      ],
    );

    // When
    await _pumpScreen(tester, overview);

    // Then
    expect(find.text('Connection issues'), findsOneWidget);
    expect(find.text('Sonarr connection failed'), findsOneWidget);
    expect(find.text('Server warnings'), findsOneWidget);
    expect(find.text('Indexer'), findsOneWidget);
    expect(find.text('Indexer is unavailable'), findsOneWidget);
  });

  testWidgets('should only show a healthy state after a successful response', (
    tester,
  ) async {
    // Given
    const overview = HealthOverview(configuredSourceCount: 1);

    // When
    await _pumpScreen(tester, overview);

    // Then
    expect(find.text('No server issues found'), findsOneWidget);
    expect(
      find.text('Connected servers reported no health warnings.'),
      findsOneWidget,
    );
  });

  testWidgets('should distinguish missing configuration from healthy servers', (
    tester,
  ) async {
    // Given
    const overview = HealthOverview(configuredSourceCount: 0);

    // When
    await _pumpScreen(tester, overview);

    // Then
    expect(find.text('No Arr instances configured'), findsOneWidget);
    expect(find.text('No server issues found'), findsNothing);
  });

  testWidgets('should disable new checks while health is loading', (
    tester,
  ) async {
    // Given
    final result = Completer<HealthOverview>();

    // When
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          healthProvider.overrideWith(
            () => _PendingHealthNotifier(result.future),
          ),
          healthProgressProvider.overrideWith(
            (_) => {
              'Radarr': {HealthProgressStage.completed},
              'Sonarr': {
                HealthProgressStage.indexers,
                HealthProgressStage.clients,
              },
            },
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: HealthScreen(),
        ),
      ),
    );
    await tester.pump();

    // Then
    final buttonFinder = find.widgetWithIcon(
      IconButton,
      Icons.health_and_safety,
    );
    IconButton button = tester.widget(buttonFinder);
    expect(button.onPressed, isNull);
    expect(find.text('Radarr'), findsOneWidget);
    expect(find.text('Status received'), findsOneWidget);
    expect(
      find.text('Testing indexers · Testing download clients'),
      findsOneWidget,
    );

    result.complete(const HealthOverview(configuredSourceCount: 1));
    await tester.pumpAndSettle();

    button = tester.widget(buttonFinder);
    expect(button.onPressed, isNotNull);
  });
}

Future<void> _pumpScreen(WidgetTester tester, HealthOverview overview) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        healthProvider.overrideWith(() => _StubHealthNotifier(overview)),
      ],
      child: const MaterialApp(
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        home: HealthScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
