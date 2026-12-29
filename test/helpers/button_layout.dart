import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the real Roboto font, since the default test font is much wider than
/// any phone font and would wrap labels that fit on a device.
Future<void> loadRobotoFont() async {
  final cache = Platform.resolvedExecutable.split('artifacts').first;
  final font = File('${cache}artifacts/material_fonts/Roboto-Regular.ttf');
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
  await loader.load();
}

/// Expects every button label on screen to stay on a single line.
void expectIntactButtonLabels() {
  final labels = find.descendant(
    of: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    matching: find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText().length > 1,
    ),
  );
  expect(labels, findsWidgets);
  final wrapped = [
    for (final element in labels.evaluate())
      if (_isWrapped(element.renderObject! as RenderParagraph))
        (element.widget as RichText).text.toPlainText(),
  ];
  expect(wrapped, isEmpty, reason: 'Button labels must fit on one line');
}

bool _isWrapped(RenderParagraph paragraph) =>
    paragraph.size.width + 0.5 <
    paragraph.getMaxIntrinsicWidth(double.infinity);
