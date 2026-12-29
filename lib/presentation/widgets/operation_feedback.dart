import 'package:flutter/material.dart';

/// Honest progress for one asynchronous server operation without byte counts.
class OperationFeedback extends StatelessWidget {
  /// Describes the operation currently awaited by the app.
  final String message;

  /// Optional contextual information such as source and destination.
  final List<String> details;

  /// Shrink-wrap the progress contents inside a compact modal sheet.
  final bool compact;

  /// Creates a progress view; the operation does not expose cancellation.
  const OperationFeedback({
    super.key,
    required this.message,
    this.details = const [],
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Center(
      heightFactor: compact ? 1 : null,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Semantics(
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                for (final detail in details)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(detail),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
