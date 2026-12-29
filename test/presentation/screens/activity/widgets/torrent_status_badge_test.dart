import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_details_sheet.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_list_item.dart';
import 'package:arrmate/presentation/screens/activity/widgets/torrent_status_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../helpers/contrast.dart';
import '../../../../helpers/localized_app.dart';

void main() {
  test('keeps a hue that is already readable', () {
    const surface = Color(0xFF111318);

    final colors = torrentStatusColors(Colors.orange, surface);

    expect(colors.foreground, Colors.orange);
  });

  for (final status in TorrentStatus.values) {
    test('keeps the hue of ${status.name} on light and dark surfaces', () {
      for (final surface in [Colors.white, Colors.black]) {
        final original = HSLColor.fromColor(status.color);

        final colors = torrentStatusColors(status.color, surface);

        final adjusted = HSLColor.fromColor(colors.foreground);
        expect(adjusted.hue, closeTo(original.hue, 1));
        expect(adjusted.saturation, closeTo(original.saturation, 0.01));
      }
    });
  }

  testWidgets('paused torrent stays orange in the details of every theme', (
    tester,
  ) async {
    for (final theme in appThemes) {
      await _pump(
        tester,
        TorrentDetailsSheet(torrent: _torrent(TorrentStatus.pausedDL)),
        theme,
      );

      final label = tester.widget<Text>(find.text('PAUSED (DL)'));
      expect(
        HSLColor.fromColor(label.style!.color!).hue,
        closeTo(HSLColor.fromColor(Colors.orange).hue, 1),
      );
    }
  });

  final hosts = <String, Widget Function(Torrent)>{
    'torrent card': (torrent) => TorrentListItem(torrent: torrent),
    'torrent details': (torrent) => TorrentDetailsSheet(torrent: torrent),
  };

  for (final MapEntry(key: host, value: build) in hosts.entries) {
    testWidgets('$host shows a readable badge for every status and theme', (
      tester,
    ) async {
      for (final theme in appThemes) {
        for (final status in TorrentStatus.values) {
          await _pump(tester, build(_torrent(status)), theme);

          expect(
            _badgeContrast(tester),
            greaterThanOrEqualTo(minimumTextContrast),
            reason: '$status / ${theme.colorScheme.primary}',
          );
        }
      }
    });
  }
}

Future<void> _pump(WidgetTester tester, Widget child, ThemeData theme) {
  return tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: theme,
        themeAnimationDuration: Duration.zero,
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        locale: testLocale,
        home: Scaffold(body: child),
      ),
    ),
  );
}

double _badgeContrast(WidgetTester tester) {
  final badge = find.byType(TorrentStatusBadge);
  final container = tester.widget<Container>(
    find.descendant(of: badge, matching: find.byType(Container)),
  );
  final label = tester.widget<Text>(
    find.descendant(of: badge, matching: find.byType(Text)),
  );
  return contrastRatio(
    label.style!.color!,
    (container.decoration! as BoxDecoration).color!,
  );
}

Torrent _torrent(TorrentStatus status) => Torrent(
  hash: 'hash',
  name: 'Test Torrent',
  size: 1000,
  progress: 0.5,
  dlspeed: 0,
  upspeed: 0,
  eta: 0,
  ratio: 1.0,
  status: status,
  state: status.name,
  tags: [],
  savePath: '/path',
  numSeeds: 1,
  numLeechs: 1,
  downloaded: 500,
  uploaded: 500,
  amountLeft: 500,
  addedOn: 1234567890,
  priority: 0,
);
