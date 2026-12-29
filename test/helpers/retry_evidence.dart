import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const retryEvidenceDirectory = String.fromEnvironment('QA_RETRY_SCREENSHOTS');
final retryEvidenceCapture = GlobalKey();

Future<void> captureRetryEvidence(WidgetTester tester, String name) async {
  if (retryEvidenceDirectory.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        retryEvidenceCapture.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$retryEvidenceDirectory/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> loadRetryEvidenceFonts() async {
  if (retryEvidenceDirectory.isNotEmpty) {
    final sdk = Platform.environment['FLUTTER_ROOT'];
    if (sdk != null) {
      final fonts = [
        (
          'Roboto',
          '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
        ),
        (
          'MaterialIcons',
          '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ),
      ];
      for (final (family, path) in fonts) {
        final file = File(path);
        if (file.existsSync()) {
          final font = FontLoader(family)
            ..addFont(
              Future.value(ByteData.sublistView(file.readAsBytesSync())),
            );
          await font.load();
        }
      }
    }
  }
}
