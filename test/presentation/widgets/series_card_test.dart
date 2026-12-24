import 'dart:ui' show SemanticsAction, Tristate;
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/screens/series/widgets/series_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../helpers/localized_app.dart';
import '../../helpers/semantics_node_finder.dart';

void main() {
  final series = Series(
    guid: 9,
    title: 'Test Series',
    sortTitle: 'Test Series',
    tvdbId: 371980,
    imdbId: 'tt11280740',
    status: SeriesStatus.continuing,
    seriesType: SeriesType.standard,
    year: 2024,
    added: DateTime(2024),
  );

  testWidgets('SeriesCard should preserve long press selection', (
    tester,
  ) async {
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
              child: SeriesCard(
                series: series,
                onLongPress: () => longPressed = true,
              ),
            ),
          ),
        ),
      ),
    );

    // When
    await tester.longPress(find.text('Test Series'));

    // Then
    expect(longPressed, isTrue);
  });

  testWidgets('SeriesCard should render title and season metadata', (
    tester,
  ) async {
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
              child: SeriesCard(series: series),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Test Series'), findsOneWidget);
    expect(find.text('2024 • 0 Seasons'), findsOneWidget);
  });
  testWidgets('SeriesCard exposes selection, label and tap on same node', (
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
                child: SeriesCard(
                  series: series,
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
        return data.label.contains('Test Series') &&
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
        return data.label.contains('Test Series') &&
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
