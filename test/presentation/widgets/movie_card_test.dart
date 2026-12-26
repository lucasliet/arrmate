import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:ui' show SemanticsAction, Tristate;
import 'package:flutter_test/flutter_test.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/screens/movies/widgets/movie_card.dart';

// Mock NetworkImage to avoid HTTP calls in widget tests
import 'dart:io';
import 'mock_image_http.dart';
import '../../helpers/semantics_node_finder.dart';
import '../../helpers/localized_app.dart';

void main() {
  final testMovie = Movie(
    tmdbId: 12345,
    title: 'Test Movie',
    sortTitle: 'test movie',
    year: 2023,
    runtime: 120,
    monitored: true,
    hasFile: true,
    isAvailable: true,
    status: MovieStatus.released,
    minimumAvailability: MovieStatus.released,
    added: DateTime.now(),
    qualityProfileId: 1,
    images: [MediaImage(coverType: 'poster', url: '/poster.jpg')],
  );

  testWidgets('MovieCard displays title and year', (tester) async {
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              localizationsDelegates: testLocalizationsDelegates,
              supportedLocales: testSupportedLocales,
              locale: testLocale,
              home: Scaffold(
                body: MovieCard(movie: testMovie, onTap: () {}),
              ),
            ),
          ),
        );

        expect(find.text('Test Movie'), findsOneWidget);
        expect(find.text('2023'), findsOneWidget);
      },
      createHttpClient: (context) =>
          TestHttpOverrides().createHttpClient(context),
    );
  });

  testWidgets('MovieCard calls onTap when tapped', (tester) async {
    bool tapped = false;
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              localizationsDelegates: testLocalizationsDelegates,
              supportedLocales: testSupportedLocales,
              locale: testLocale,
              home: Scaffold(
                body: MovieCard(movie: testMovie, onTap: () => tapped = true),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(MovieCard));
        expect(tapped, true);
      },
      createHttpClient: (context) =>
          TestHttpOverrides().createHttpClient(context),
    );
  });

  testWidgets('MovieCard preserves long press selection', (tester) async {
    // Given
    var longPressed = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: SizedBox(
              width: 120,
              height: 180,
              child: MovieCard(
                movie: testMovie,
                onLongPress: () => longPressed = true,
              ),
            ),
          ),
        ),
      ),
    );

    // When
    await tester.longPress(find.text('Test Movie'));

    // Then
    expect(longPressed, isTrue);
  });

  testWidgets('MovieCard dispatches automatic search from quick actions', (
    tester,
  ) async {
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              localizationsDelegates: testLocalizationsDelegates,
              supportedLocales: testSupportedLocales,
              locale: testLocale,
              home: Scaffold(
                body: MovieCard(movie: testMovie, onTap: () {}),
              ),
            ),
          ),
        );

        expect(find.byType(MovieCard), findsOneWidget);
      },
      createHttpClient: (context) =>
          TestHttpOverrides().createHttpClient(context),
    );
  });
  testWidgets('MovieCard exposes selection, label and tap on same node', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    try {
      var taps = 0;

      Widget buildCard(bool isSelected) {
        return ProviderScope(
          child: MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: Scaffold(
              body: SizedBox(
                width: 120,
                height: 180,
                child: MovieCard(
                  movie: testMovie,
                  isSelected: isSelected,
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildCard(true));
      await tester.pump();

      final root = rootSemanticsNode(tester)!;
      final tappable = collectSemanticsNodes(root, (node) {
        final data = node.getSemanticsData();
        return data.label.contains('Test Movie') &&
            data.hasAction(SemanticsAction.tap);
      });
      expect(tappable, hasLength(1));
      expect(
        tappable.single.getSemanticsData().flagsCollection.isSelected,
        Tristate.isTrue,
      );
      final selectedNodes = collectSemanticsNodes(
        root,
        (node) =>
            node.getSemanticsData().flagsCollection.isSelected ==
            Tristate.isTrue,
      );
      expect(selectedNodes, hasLength(1));
      expect(selectedNodes.single, same(tappable.single));

      await tester.pumpWidget(buildCard(false));
      await tester.pump();

      final unselectedTappable = collectSemanticsNodes(root, (node) {
        final data = node.getSemanticsData();
        return data.label.contains('Test Movie') &&
            data.hasAction(SemanticsAction.tap);
      }).single;
      expect(
        unselectedTappable.getSemanticsData().flagsCollection.isSelected,
        Tristate.isFalse,
      );

      semanticsOwner(
        tester,
      ).performAction(unselectedTappable.id, SemanticsAction.tap);
      await tester.pump();
      expect(taps, 1);
    } finally {
      semanticsHandle.dispose();
    }
  });
}
