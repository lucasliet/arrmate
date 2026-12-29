import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uses readable fonts and a 1x viewport when exporting optional QA frames.
Future<void> prepareProgressEvidence(WidgetTester tester) async {
  const directory = String.fromEnvironment('ARRMATE_PROGRESS_EVIDENCE');
  if (directory.isEmpty) return;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 600);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.runAsync(() async {
    const fontPath = String.fromEnvironment('ARRMATE_EVIDENCE_FONT');
    if (fontPath.isNotEmpty) {
      final bytes = ByteData.sublistView(await File(fontPath).readAsBytes());
      for (final family in ['Roboto', 'Ahem']) {
        final loader = FontLoader(family)..addFont(Future.value(bytes));
        await loader.load();
      }
    }
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
}

/// Optionally writes a rendered widget-test frame for mocked QA evidence.
Future<void> captureProgress(WidgetTester tester, String name) async {
  const directory = String.fromEnvironment('ARRMATE_PROGRESS_EVIDENCE');
  if (directory.isEmpty) return;
  await tester.runAsync(() async {
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & view.size);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
