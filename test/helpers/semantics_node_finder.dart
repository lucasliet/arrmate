import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Returns the [SemanticsOwner] of the first attached render view.
SemanticsOwner semanticsOwner(WidgetTester tester) {
  return RendererBinding.instance.renderViews.first.owner!.semanticsOwner!;
}

/// Returns the root [SemanticsNode] of the first attached render view.
SemanticsNode? rootSemanticsNode(WidgetTester tester) {
  return semanticsOwner(tester).rootSemanticsNode;
}

/// Collects [root] and its descendants that match [where].
List<SemanticsNode> collectSemanticsNodes(
  SemanticsNode root,
  bool Function(SemanticsNode node) where,
) {
  final matches = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    if (where(node)) matches.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return matches;
}
