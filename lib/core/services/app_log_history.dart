import 'dart:async';

import '../../domain/models/shared/system_log.dart';
import 'logger_service.dart';

/// Keeps the app logs written while the log access server is open.
///
/// [LoggerService] holds a short buffer that a debugging session, whose own
/// server requests are logged too, would quickly push out. The history starts
/// with that buffer and follows it, dropping everything when the user clears
/// the app logs.
class AppLogHistory {
  /// Starts following [logger].
  AppLogHistory(LoggerService logger) : _entries = [...logger.logs] {
    _subscription = logger.logStream.listen(_onLogsChanged);
  }

  static const _maxEntries = 2000;

  final List<AppLogEntry> _entries;
  late final StreamSubscription<List<AppLogEntry>> _subscription;

  /// Returns one [page] of the history, newest entries first.
  Future<LogPage> load({int page = 1, int pageSize = 50}) async {
    final records = _entries
        .skip((page - 1) * pageSize)
        .take(pageSize)
        .map(_toLogEntry)
        .toList();
    return LogPage(
      page: page,
      pageSize: pageSize,
      totalRecords: _entries.length,
      records: records,
    );
  }

  /// Stops following the logger.
  void dispose() => unawaited(_subscription.cancel());

  void _onLogsChanged(List<AppLogEntry> logs) {
    if (logs.isEmpty) {
      _entries.clear();
      return;
    }
    if (_entries.isNotEmpty && identical(_entries.first, logs.first)) return;
    _entries.insert(0, logs.first);
    if (_entries.length > _maxEntries) _entries.removeLast();
  }

  static LogEntry _toLogEntry(AppLogEntry entry) {
    final details = [entry.error, entry.stackTrace].nonNulls.join('\n');
    return LogEntry(
      time: entry.time,
      level: entry.level.name,
      logger: 'Internal',
      message: entry.message,
      exception: details.isEmpty ? null : details,
    );
  }
}
