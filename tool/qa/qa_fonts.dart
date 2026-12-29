// Flutter widget tests normally use Ahem. Load the pinned SDK's actual text
// and icon fonts so screenshot evidence is legible and can be OCR-checked.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Loads the Flutter SDK fonts inside the isolated QA runner.
Future<void> loadQaFonts() async {
  const fontRoot = '/opt/flutter/bin/cache/artifacts/material_fonts';
  final text = FontLoader('Roboto');
  text.addFont(
    File(
      '$fontRoot/Roboto-Regular.ttf',
    ).readAsBytes().then(ByteData.sublistView),
  );
  final icons = FontLoader('MaterialIcons');
  icons.addFont(
    File(
      '$fontRoot/MaterialIcons-Regular.otf',
    ).readAsBytes().then(ByteData.sublistView),
  );
  await Future.wait([text.load(), icons.load()]);
}
