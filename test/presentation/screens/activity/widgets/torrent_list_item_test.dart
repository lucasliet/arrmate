import 'dart:ui' show SemanticsAction, Tristate;
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_list_item.dart';
import 'package:arrmate/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../../helpers/localized_app.dart';
import '../../../../helpers/semantics_node_finder.dart';

void main() {
  group('TorrentListItem', () {
    testWidgets('should display progress percentage correctly', (tester) async {
      // Given
      final torrent = Torrent(
        hash: 'hash',
        name: 'Test Torrent',
        size: 1000,
        progress: 0.45, // 45%
        dlspeed: 100,
        upspeed: 100,
        eta: 60,
        ratio: 1.0,
        status: TorrentStatus.downloading,
        state: 'downloading',
        tags: [],
        savePath: '/path',
        numSeeds: 10,
        numLeechs: 5,
        downloaded: 450,
        uploaded: 100,
        amountLeft: 550,
        addedOn: 1234567890,
        priority: 1,
      );

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.text('45% done'), findsOneWidget);
    });

    testWidgets('should display 100% progress correctly', (tester) async {
      // Given
      final torrent = Torrent(
        hash: 'hash',
        name: 'Completed Torrent',
        size: 1000,
        progress: 1.0, // 100%
        dlspeed: 0,
        upspeed: 0,
        eta: 0,
        ratio: 2.0,
        status: TorrentStatus.uploading,
        state: 'seeding',
        tags: [],
        savePath: '/path',
        numSeeds: 0,
        numLeechs: 0,
        downloaded: 1000,
        uploaded: 2000,
        amountLeft: 0,
        addedOn: 1234567890,
        priority: 0,
      );

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.text('100% done'), findsOneWidget);
    });

    testWidgets('should display 0% progress correctly', (tester) async {
      // Given
      final torrent = Torrent(
        hash: 'hash',
        name: 'New Torrent',
        size: 1000,
        progress: 0.0, // 0%
        dlspeed: 0,
        upspeed: 0,
        eta: -1,
        ratio: 0.0,
        status: TorrentStatus.downloading,
        state: 'downloading',
        tags: [],
        savePath: '/path',
        numSeeds: 0,
        numLeechs: 0,
        downloaded: 0,
        uploaded: 0,
        amountLeft: 1000,
        addedOn: 1234567890,
        priority: 1,
      );

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.text('0% done'), findsOneWidget);
    });

    testWidgets('should show the linked media on the library badge', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: TorrentListItem(
              torrent: torrent,
              link: const TorrentLink(
                status: TorrentLinkStatus.linked,
                seriesId: 3,
                seasonNumber: 1,
                episodeNumber: 5,
                mediaTitle: 'Severance',
              ),
            ),
          ),
        ),
      );

      // Then
      expect(find.text('Severance · S01E05'), findsOneWidget);
    });

    testWidgets('should highlight an orphan torrent with an error border', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: TorrentListItem(
              torrent: torrent,
              link: const TorrentLink(status: TorrentLinkStatus.orphan),
            ),
          ),
        ),
      );

      // Then
      expect(find.text('Orphan'), findsOneWidget);
      final card = tester.widget<Card>(find.byType(Card));
      final shape = card.shape as RoundedRectangleBorder;
      expect(shape.side.style, BorderStyle.solid);
    });

    testWidgets('should not render a badge when the relation is unknown', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: TorrentListItem(torrent: torrent, link: TorrentLink.unknown),
          ),
        ),
      );

      // Then
      expect(find.byKey(const ValueKey('torrent-link-badge')), findsNothing);
    });

    testWidgets('should badge a link inherited from a cross-seed sibling', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: TorrentListItem(
              torrent: torrent,
              link: const TorrentLink(
                status: TorrentLinkStatus.linked,
                movieId: 7,
                mediaTitle: 'Arrival',
              ).asCrossSeed(),
            ),
          ),
        ),
      );

      // Then
      expect(find.byKey(const ValueKey('torrent-link-badge')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('torrent-cross-seed-badge')),
        findsOneWidget,
      );
      expect(find.text('Cross-seed'), findsOneWidget);
      expect(find.text('Arrival'), findsOneWidget);
    });

    testWidgets('should show how long a seeding torrent has been seeding', (
      tester,
    ) async {
      // Given a torrent seeding for 1 day and 2 hours
      final torrent = _torrent(seedingTime: 93600);

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.byKey(const ValueKey('torrent-seed-time')), findsOneWidget);
      expect(find.text('1d 2h'), findsOneWidget);
    });

    testWidgets('should omit the seed time when the torrent never seeded', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.byKey(const ValueKey('torrent-seed-time')), findsNothing);
    });

    testWidgets('should fit progress, seed time, speed and ETA in one row', (
      tester,
    ) async {
      // Given a torrent seeding before it went back to downloading: the details
      // row carries all four entries at once, on a narrow screen
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final torrent = _torrent(
        status: TorrentStatus.downloading,
        state: 'downloading',
        progress: 0.45,
        dlspeed: 2621440,
        eta: 5400,
        seedingTime: 93600,
      );

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then all four are rendered and the row absorbs them without overflowing
      expect(find.text('45% done'), findsOneWidget);
      expect(find.text('1d 2h'), findsOneWidget);
      expect(find.text('↓ 2.5 MB/s'), findsOneWidget);
      expect(find.text('1h 30m'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses two columns only when the card has desktop width', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final torrent = _torrent(
        status: TorrentStatus.downloading,
        state: 'downloading',
        progress: 0.45,
        dlspeed: 2621440,
        eta: 5400,
        seedingTime: 93600,
      );
      Future<void> showCard(double width) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: TorrentListItem(torrent: torrent),
                ),
              ),
            ),
          ),
        );
      }

      // Desktop layout uses the available width rather than making the full
      // transfer bar span a second row.
      await showCard(1000);
      final title = tester.getRect(find.text('Test Torrent'));
      final progress = tester.getRect(find.byType(LinearProgressIndicator));
      expect(progress.left, greaterThan(title.right));
      expect(
        progress.top,
        lessThan(tester.getRect(find.text('DOWNLOADING')).bottom),
      );
      expect(find.text('45% done'), findsOneWidget);
      expect(find.text('1d 2h'), findsOneWidget);
      expect(find.text('↓ 2.5 MB/s'), findsOneWidget);
      expect(find.text('1h 30m'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // The same desktop viewport can host a narrow card in a detail pane.
      await showCard(320);
      final compactProgress = tester.getRect(
        find.byType(LinearProgressIndicator),
      );
      expect(
        compactProgress.top,
        greaterThan(tester.getRect(find.text('DOWNLOADING')).bottom),
      );
      expect(
        compactProgress.left,
        lessThan(tester.getRect(find.text('Test Torrent')).left),
      );
      expect(find.text('45% done'), findsOneWidget);
      expect(find.text('1d 2h'), findsOneWidget);
      expect(find.text('↓ 2.5 MB/s'), findsOneWidget);
      expect(find.text('1h 30m'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('paused badge meets 4.5:1 contrast in every app theme', (
      tester,
    ) async {
      for (final scheme in AppColorScheme.values) {
        for (final theme in [AppTheme.light(scheme), AppTheme.dark(scheme)]) {
          for (final status in [
            TorrentStatus.pausedDL,
            TorrentStatus.pausedUP,
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                locale: testLocale,
                home: Scaffold(
                  body: TorrentListItem(torrent: _torrent(status: status)),
                ),
              ),
            );

            final label = status == TorrentStatus.pausedDL
                ? 'PAUSED (DL)'
                : 'PAUSED (UP)';
            final finder = find.text(label);
            final badge = tester.widget<Container>(
              find.ancestor(of: finder, matching: find.byType(Container)).first,
            );
            final foreground = tester.widget<Text>(finder).style!.color!;
            final background = (badge.decoration! as BoxDecoration).color!;
            // Composite any translucent background over the actual card.
            final cardColor = tester.widget<Card>(find.byType(Card)).color!;
            final luminances = [
              foreground.computeLuminance(),
              Color.alphaBlend(background, cardColor).computeLuminance(),
            ]..sort();
            final contrast =
                (luminances.last + 0.05) / (luminances.first + 0.05);
            expect(
              contrast,
              greaterThanOrEqualTo(4.5),
              reason: '$label / $scheme / ${theme.brightness}',
            );
          }
        }
      }
    });

    testWidgets('should omit a sub-minute seed time instead of showing 0m', (
      tester,
    ) async {
      // Given a torrent that started seeding 30 seconds ago
      final torrent = _torrent(seedingTime: 30);

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then
      expect(find.byKey(const ValueKey('torrent-seed-time')), findsNothing);
      expect(find.text('0m'), findsNothing);
    });

    testWidgets('should keep every detail at full width at large text scales', (
      tester,
    ) async {
      // Given the four-entry row on a narrow screen with scaled-up text
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final torrent = _torrent(
        status: TorrentStatus.downloading,
        state: 'downloading',
        progress: 0.45,
        dlspeed: 2621440,
        eta: 5400,
        seedingTime: 93600,
      );

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Scaffold(body: TorrentListItem(torrent: torrent)),
          ),
        ),
      );

      // Then every entry keeps its natural width: the line reflows rather than
      // capping each entry at its share and ellipsizing the longest
      for (final label in ['45% done', '1d 2h', '↓ 2.5 MB/s', '1h 30m']) {
        final finder = find.text(label);
        expect(finder, findsOneWidget, reason: label);
        expect(
          tester.getSize(finder).width,
          _naturalWidth(tester, finder, 1.3),
          reason: '$label was clipped',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('should spread the details line edge to edge', (tester) async {
      // Given a card wide enough to hold every detail on a single line
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final torrent = _torrent(upspeed: 1048576, seedingTime: 93600);

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(body: TorrentListItem(torrent: torrent)),
        ),
      );

      // Then the line fills the card instead of shrink-wrapping its content,
      // so the entries are distributed rather than clustered on the left
      final line = tester.getRect(find.byType(Wrap));
      final content = tester.getRect(find.byType(LinearProgressIndicator));
      expect(line.left, content.left);
      expect(line.right, content.right);
      expect(tester.getRect(find.text('100% done')).left, line.left);
      expect(tester.getRect(find.text('↑ 1.0 MB/s')).right, line.right);
    });

    testWidgets('should not badge a cross-seed on a direct link', (
      tester,
    ) async {
      // Given
      final torrent = _torrent();

      // When
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: testLocale,
          home: Scaffold(
            body: TorrentListItem(
              torrent: torrent,
              link: const TorrentLink(
                status: TorrentLinkStatus.linked,
                movieId: 7,
                mediaTitle: 'Arrival',
              ),
            ),
          ),
        ),
      );

      // Then
      expect(
        find.byKey(const ValueKey('torrent-cross-seed-badge')),
        findsNothing,
      );
    });

    testWidgets('exposes selection, label and tap on the same semantics node', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        final torrent = _torrent();
        var taps = 0;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: Scaffold(
              body: TorrentListItem(
                torrent: torrent,
                isSelected: true,
                onTap: () => taps++,
              ),
            ),
          ),
        );
        await tester.pump();

        final root = rootSemanticsNode(tester)!;
        List<SemanticsNode> findTappable() {
          return collectSemanticsNodes(root, (node) {
            final data = node.getSemanticsData();
            return data.label.contains('Test Torrent') &&
                data.hasAction(SemanticsAction.tap);
          });
        }

        final tappable = findTappable();
        expect(tappable, hasLength(1));
        final tappableData = tappable.single.getSemanticsData();
        expect(tappableData.flagsCollection.isSelected, Tristate.isTrue);
        expect(tappableData.label, isNotEmpty);
        expect(
          collectSemanticsNodes(
            root,
            (node) =>
                node.getSemanticsData().flagsCollection.isSelected ==
                Tristate.isTrue,
          ),
          hasLength(1),
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: testLocale,
            home: Scaffold(
              body: TorrentListItem(
                torrent: torrent,
                isSelected: false,
                onTap: () => taps++,
              ),
            ),
          ),
        );
        await tester.pump();

        final unselected = findTappable().single;
        expect(
          unselected.getSemanticsData().flagsCollection.isSelected,
          Tristate.isFalse,
        );

        semanticsOwner(
          tester,
        ).performAction(unselected.id, SemanticsAction.tap);
        await tester.pump();
        expect(taps, 1);
      } finally {
        semanticsHandle.dispose();
      }
    });
  });
}

/// Width [finder]'s text would take unconstrained, to detect clipping.
double _naturalWidth(WidgetTester tester, Finder finder, double scale) {
  final text = tester.widget<Text>(finder);
  final style = DefaultTextStyle.of(
    tester.element(finder),
  ).style.merge(text.style);
  final painter = TextPainter(
    text: TextSpan(text: text.data, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.linear(scale),
  )..layout();
  return painter.width;
}

Torrent _torrent({
  int seedingTime = 0,
  TorrentStatus status = TorrentStatus.uploading,
  String state = 'seeding',
  double progress = 1.0,
  int dlspeed = 0,
  int upspeed = 0,
  int eta = 0,
}) {
  return Torrent(
    hash: 'hash',
    name: 'Test Torrent',
    size: 1000,
    progress: progress,
    dlspeed: dlspeed,
    upspeed: upspeed,
    eta: eta,
    ratio: 1.0,
    status: status,
    state: state,
    tags: [],
    savePath: '/path',
    numSeeds: 1,
    numLeechs: 1,
    downloaded: 1000,
    uploaded: 1000,
    amountLeft: 0,
    addedOn: 1234567890,
    priority: 0,
    seedingTime: seedingTime,
  );
}
