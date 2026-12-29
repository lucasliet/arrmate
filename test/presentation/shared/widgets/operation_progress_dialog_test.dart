import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:arrmate/domain/repositories/movie_repository.dart';
import 'package:arrmate/presentation/providers/data_providers.dart';
import 'package:arrmate/presentation/shared/widgets/batch_actions_handler.dart';
import 'package:arrmate/presentation/shared/widgets/operation_progress_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/localized_app.dart';

class MockMovieRepository extends Mock implements MovieRepository {}

void main() {
  testWidgets('batch delete shows observed item progress and partial failure', (
    tester,
  ) async {
    final repository = MockMovieRepository();
    final first = Completer<void>();
    final second = Completer<void>();
    when(
      () => repository.deleteMovie(1, deleteFiles: false, addExclusion: false),
    ).thenAnswer((_) => first.future);
    when(
      () => repository.deleteMovie(2, deleteFiles: false, addExclusion: false),
    ).thenAnswer((_) => second.future);
    BatchActionResult? result;
    final capture = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: ProviderScope(
          overrides: [movieRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  child: const Text('Remove selected'),
                  onPressed: () async {
                    result = await BatchActionsHandler(
                      ref,
                      itemTitles: const {
                        1: 'Example movie A',
                        2: 'Example movie B',
                      },
                    ).deleteMovies(context, [1, 2], deleteFiles: false);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Remove selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 2 processed'), findsOneWidget);
    expect(find.text('Example movie A'), findsOneWidget);
    expect(find.text('Processing'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0,
    );

    first.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 processed'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Processing'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );
    final output = Platform.environment['QA_PROGRESS_SCREENSHOT'];
    if (output != null) {
      await tester.runAsync(() async {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(output).writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
    second.completeError(StateError('mock failure'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2 processed'), findsOneWidget);
    expect(find.text('1 succeeded · 1 failed'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(result!.refreshCatalog, isTrue);
    expect(result!.message, contains('1'));
    verify(
      () => repository.deleteMovie(1, deleteFiles: false, addExclusion: false),
    ).called(1);
    verify(
      () => repository.deleteMovie(2, deleteFiles: false, addExclusion: false),
    ).called(1);
    verifyNoMoreInteractions(repository);
  });

  testWidgets('opaque batch uses waiting state and removes only its route', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        home: const Scaffold(body: Text('Library')),
      ),
    );
    final progress = OperationProgressDialog.show(
      navigator.currentState!,
      title: 'Server request',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Waiting for server response…'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    progress.close();
    await tester.pumpAndSettle();
    expect(find.text('Other page'), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
  });

  Future<void> openPartialResult(
    WidgetTester tester, {
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        home: const Scaffold(),
      ),
    );
    final progress = OperationProgressDialog.show(
      navigator.currentState!,
      title: 'Delete 1 movie',
      labels: const ['Example movie'],
    );
    addTearDown(progress.close);
    progress.finish(0, succeeded: false);
    unawaited(progress.showResult('Failed', retryFailed: true));
    await tester.pumpAndSettle();
  }

  testWidgets('result actions sit side by side when they fit', (tester) async {
    await openPartialResult(tester);
    final close = tester.getRect(find.widgetWithText(TextButton, 'Close'));
    final retry = tester.getRect(find.widgetWithText(FilledButton, 'Retry'));
    expect(close.center.dy, retry.center.dy);
    expect(retry.left - close.right, greaterThanOrEqualTo(8));
  });

  testWidgets('result actions stack centered and apart with large text', (
    tester,
  ) async {
    await openPartialResult(tester, textScale: 2);
    final close = tester.getRect(find.widgetWithText(TextButton, 'Close'));
    final retry = tester.getRect(find.widgetWithText(FilledButton, 'Retry'));
    expect(close.top - retry.bottom, greaterThanOrEqualTo(8));
    expect(close.center.dx, moreOrLessEquals(retry.center.dx));
    expect(tester.takeException(), isNull);
  });
}
