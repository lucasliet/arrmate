import 'package:flutter/material.dart';

import '../../core/constants/app_constants.dart';

/// [AlertDialog] whose actions stay readable on narrow screens, with large
/// text and in every language.
///
/// The actions sit side by side when they fit. Otherwise they stack centered
/// and spaced, with the main action (the last of [actions]) on top. Use it for
/// every dialog with more than one action.
class AppAlertDialog extends StatelessWidget {
  /// Forwarded to [AlertDialog.icon].
  final Widget? icon;

  /// Forwarded to [AlertDialog.title].
  final Widget? title;

  /// Forwarded to [AlertDialog.content].
  final Widget? content;

  /// Buttons from the least to the most important.
  final List<Widget> actions;

  /// Forwarded to [AlertDialog.insetPadding].
  final EdgeInsets? insetPadding;

  /// Forwarded to [AlertDialog.scrollable].
  final bool scrollable;

  /// Creates a dialog whose [actions] adapt to the available width.
  const AppAlertDialog({
    super.key,
    this.icon,
    this.title,
    this.content,
    this.actions = const [],
    this.insetPadding,
    this.scrollable = false,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButtonTheme(
      data: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(
            horizontal: paddingMd,
            vertical: paddingSm,
          ),
        ),
      ),
      child: AlertDialog(
        icon: icon,
        title: title,
        content: content,
        actions: actions,
        insetPadding: insetPadding,
        scrollable: scrollable,
        actionsOverflowAlignment: OverflowBarAlignment.center,
        actionsOverflowDirection: VerticalDirection.up,
        actionsOverflowButtonSpacing: paddingSm,
      ),
    );
  }
}
