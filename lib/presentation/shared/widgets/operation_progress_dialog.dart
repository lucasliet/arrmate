import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/extensions/context_extensions.dart';

/// Status of an item attempted by an operation.
enum OperationItemState { pending, verifying, running, succeeded, failed }

/// Cumulative, in-memory outcomes for one logical operation across explicit retries.
class OperationProgressLedger {
  /// Original labels in selection order; they never shrink on retry.
  final List<String> labels;
  List<OperationItemState> _states;
  bool _hasPresentedResult = false;

  /// Positions of original items that were never attempted.
  Iterable<int> get unattemptedIndices sync* {
    for (var i = 0; i < _states.length; i++) {
      if (_states[i] == OperationItemState.pending) yield i;
    }
  }

  /// Creates the ledger for the original selection.
  OperationProgressLedger(List<String> labels)
    : labels = List.unmodifiable(labels),
      _states = List.filled(labels.length, OperationItemState.pending);
}

/// A modal progress presentation for work whose completion can be observed.
///
/// Each completed item advances the bar exactly once. A single server-side
/// batch, whose internal progress is unavailable, uses an indeterminate bar.
/// Closing removes only this dialog's route, not whichever route is on top.
class OperationProgressDialog {
  final NavigatorState _navigator;
  final String title;
  final OperationProgressLedger _ledger;

  /// Original labels of the operation.
  List<String> get labels => _ledger.labels;
  final ValueNotifier<List<OperationItemState>> _states;
  late final DialogRoute<bool> _route;
  bool _closed = false;
  String? _result;
  bool _retryAvailable = false;
  bool _manualVerification = false;

  OperationProgressDialog._(this._navigator, this.title, this._ledger)
    : _states = ValueNotifier(List.of(_ledger._states));

  /// Opens a progress dialog; provide labels only for individually observed
  /// operations (not for a batch processed internally by a remote server).
  /// Supply a ledger instead of labels to resume an explicit retry.
  static OperationProgressDialog show(
    NavigatorState navigator, {
    required String title,
    List<String> labels = const [],
    OperationProgressLedger? ledger,
  }) {
    assert(ledger == null || labels.isEmpty);
    final progress = OperationProgressDialog._(
      navigator,
      title,
      ledger ?? OperationProgressLedger(labels),
    );
    progress._route = DialogRoute<bool>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => progress._build(),
    );
    navigator.push(progress._route);
    progress._route.completed.whenComplete(progress._states.dispose);
    return progress;
  }

  /// Reports a live server-state check before an attempted write.
  void verify(int index) => _update(index, OperationItemState.verifying);

  /// Marks a specific item as active.
  void start(int index) => _update(index, OperationItemState.running);

  /// Records completion of one observable item.
  void finish(int index, {bool succeeded = true}) => _update(
    index,
    succeeded ? OperationItemState.succeeded : OperationItemState.failed,
  );

  void _update(int index, OperationItemState state) {
    if (_closed || !_route.isActive) return;
    final states = [..._states.value];
    states[index] = state;
    _ledger._states = states;
    _states.value = states;
  }

  /// Keeps the final per-item outcome visible until the user closes it.
  /// Items never attempted remain distinct from those that failed.
  Future<bool> showResult(
    String message, {
    bool retryFailed = false,
    bool manualVerification = false,
  }) async {
    if (_closed || !_route.isActive) return false;
    if (labels.isEmpty) {
      close();
      return false;
    }
    _result = message;
    _ledger._hasPresentedResult = true;
    _retryAvailable = retryFailed;
    _manualVerification = manualVerification;
    _ledger._states = [
      for (final state in _states.value)
        if (state == OperationItemState.running ||
            state == OperationItemState.verifying)
          OperationItemState.failed
        else
          state,
    ];
    _states.value = _ledger._states;
    return await _route.popped ?? false;
  }

  /// Dismisses only the operation dialog, even after external navigation.
  void close() {
    if (_closed) return;
    _closed = true;
    if (_navigator.mounted && _route.isActive) {
      _navigator.removeRoute(_route);
    }
  }

  Widget _build() => ValueListenableBuilder<List<OperationItemState>>(
    valueListenable: _states,
    builder: (context, states, _) {
      final l10n = context.l10n;
      final colors = Theme.of(context).colorScheme;
      final succeeded = states
          .where((s) => s == OperationItemState.succeeded)
          .length;
      final failed = states.where((s) => s == OperationItemState.failed).length;
      final completed = succeeded + failed;
      return PopScope(
        canPop: _result != null,
        child: AlertDialog(
          title: Text(title),
          scrollable: true,
          actionsOverflowAlignment: OverflowBarAlignment.center,
          actionsOverflowDirection: VerticalDirection.up,
          actionsOverflowButtonSpacing: paddingSm,
          actions: [
            if (_result != null && _retryAvailable && failed > 0) ...[
              TextButton(onPressed: close, child: Text(l10n.commonClose)),
              FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: paddingMd,
                    vertical: paddingSm,
                  ),
                ),
                onPressed: () {
                  if (_route.isCurrent) _navigator.pop(true);
                },
                child: Text(l10n.commonRetry, textAlign: TextAlign.center),
              ),
            ] else if (_result != null)
              FilledButton(onPressed: close, child: Text(l10n.commonClose)),
          ],
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  labels.isEmpty
                      ? l10n.operationWaitingForServer
                      : l10n.operationProgressCount(completed, labels.length),
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: labels.isEmpty ? null : completed / labels.length,
                ),
                if (labels.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(l10n.operationProgressSummary(succeeded, failed)),
                  if (_result case final result?) ...[
                    const SizedBox(height: 8),
                    Text(result),
                    if (_manualVerification &&
                        (completed != labels.length || failed > 0)) ...[
                      const SizedBox(height: 8),
                      Text(l10n.operationVerifyBeforeRetry),
                    ],
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: (MediaQuery.sizeOf(context).height * 0.35)
                        .clamp(70.0, labels.length * 58.0 + 20)
                        .toDouble(),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: labels.length,
                      itemBuilder: (context, i) {
                        final state = states[i];
                        final (icon, label, color) = switch (state) {
                          OperationItemState.pending => (
                            Icons.schedule,
                            _ledger._hasPresentedResult
                                ? l10n.operationNotAttempted
                                : l10n.operationPending,
                            colors.onSurfaceVariant,
                          ),
                          OperationItemState.verifying => (
                            Icons.fact_check_outlined,
                            l10n.operationVerifying,
                            colors.primary,
                          ),
                          OperationItemState.running => (
                            Icons.sync,
                            l10n.operationRunning,
                            colors.primary,
                          ),
                          OperationItemState.succeeded => (
                            Icons.check_circle_outline,
                            l10n.operationSucceeded,
                            colors.primary,
                          ),
                          OperationItemState.failed => (
                            Icons.error_outline,
                            l10n.operationFailed,
                            colors.error,
                          ),
                        };
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(icon, color: color),
                          title: Text(labels[i]),
                          subtitle: Text(label),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
