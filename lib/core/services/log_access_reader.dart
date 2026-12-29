import 'package:equatable/equatable.dart';

import '../../domain/models/shared/system_log.dart';
import 'log_access_redactor.dart';

/// Loads one page of logs, newest entries first.
typedef LogSourceLoader = Future<LogPage> Function({int page, int pageSize});

/// One log readable through the log access server.
class LogSource {
  /// Creates a log source.
  const LogSource({
    required this.id,
    required this.name,
    required this.service,
    required this.load,
  });

  /// Identifier used to select this source.
  final String id;

  /// Name shown to the client.
  final String name;

  /// Application that writes the log.
  final String service;

  /// Loads the entries of this source.
  final LogSourceLoader load;
}

/// Filters of a log search.
class LogSearch extends Equatable {
  /// Creates a search; every omitted filter matches all entries.
  const LogSearch({
    this.query = '',
    this.sourceId,
    this.minimumLevel,
    this.since,
    this.limit = 50,
  });

  /// Text to find in the message, the logger or the exception.
  final String query;

  /// Source to search, or `null` for all of them.
  final String? sourceId;

  /// Lowest severity to return.
  final String? minimumLevel;

  /// Oldest time to return.
  final DateTime? since;

  /// Maximum number of entries to return.
  final int limit;

  @override
  List<Object?> get props => [query, sourceId, minimumLevel, since, limit];
}

/// Reports a request the log access client can correct.
class LogAccessException implements Exception {
  /// Creates the exception with a [message] safe to send to the client.
  const LogAccessException(this.message);

  /// Explanation of the rejected request.
  final String message;

  @override
  String toString() => message;
}

/// Reads and searches the app, Radarr and Sonarr logs with secrets masked.
///
/// Searches match the masked text, so a query can never confirm a secret that
/// the results hide.
class LogAccessReader {
  /// Creates a reader over the sources and redactor resolved on each call, so
  /// instances changed while the server is open are honored.
  const LogAccessReader({
    required List<LogSource> Function() sources,
    required LogAccessRedactor Function() redactor,
  }) : _sources = sources,
       _redactor = redactor;

  /// Severities accepted by a search, from the lowest to the highest.
  static const levels = ['trace', 'debug', 'info', 'warn', 'error', 'fatal'];

  static const _searchPageSize = 250;
  static const _maxSearchedEntries = 2000;
  static const _maxEntryLength = 4000;

  final List<LogSource> Function() _sources;
  final LogAccessRedactor Function() _redactor;

  /// Describes the available sources, one per line.
  String describeSources() {
    final redactor = _redactor();
    return _sources()
        .map(
          (source) =>
              '${source.id}: ${redactor.maskKnownSecrets(source.name)} '
              '(${source.service})',
        )
        .join('\n');
  }

  /// Returns one page of [sourceId], newest entries first.
  Future<String> read(
    String sourceId, {
    required int page,
    required int pageSize,
  }) async {
    final source = _findSource(sourceId);
    final redactor = _redactor();
    final logPage = await _loadPage(source, page, pageSize);
    final records = logPage.records.map((entry) => _redact(entry, redactor));
    return [
      '${redactor.maskKnownSecrets(source.name)}: page $page, '
          '${logPage.records.length} of ${logPage.totalRecords} entries',
      for (final entry in records) _format(entry),
    ].join('\n');
  }

  /// Returns the newest entries matching [search] across its sources.
  ///
  /// A source that cannot be read is reported next to the results of the
  /// others.
  Future<String> search(LogSearch search) async {
    final sourceId = search.sourceId;
    final sources = sourceId == null ? _sources() : [_findSource(sourceId)];
    final redactor = _redactor();
    final results = await Future.wait(
      sources.map((source) => _searchSource(source, search, redactor)),
    );
    final matches = [
      for (final result in results)
        for (final entry in result.entries) (result.name, entry),
    ]..sort((a, b) => b.$2.time.compareTo(a.$2.time));
    final shown = matches.take(search.limit).toList();
    return [
      '${shown.length} matching entries',
      for (final result in results) ?result.note,
      for (final (name, entry) in shown) '$name ${_format(entry)}',
    ].join('\n');
  }

  LogSource _findSource(String id) => _sources().firstWhere(
    (source) => source.id == id,
    orElse: () => throw LogAccessException(
      'Unknown source "$id". Available sources:\n${describeSources()}',
    ),
  );

  Future<LogPage> _loadPage(LogSource source, int page, int pageSize) async {
    try {
      return await source.load(page: page, pageSize: pageSize);
    } catch (error) {
      final redactor = _redactor();
      throw LogAccessException(
        '${redactor.maskKnownSecrets(source.name)} could not be read: '
        '${redactor.redact('$error')}',
      );
    }
  }

  Future<_SourceMatches> _searchSource(
    LogSource source,
    LogSearch search,
    LogAccessRedactor redactor,
  ) async {
    final name = redactor.maskKnownSecrets(source.name);
    final matches = <LogEntry>[];
    var searched = 0;
    try {
      for (var page = 1; ; page++) {
        final logPage = await _loadPage(source, page, _searchPageSize);
        final records = logPage.records;
        searched += records.length;
        matches.addAll(_matches(records, search, redactor));
        final isLastPage = records.isEmpty || searched >= logPage.totalRecords;
        if (isLastPage ||
            matches.length >= search.limit ||
            _isBefore(records.last, search.since)) {
          return (name: name, entries: matches, note: null);
        }
        if (searched >= _maxSearchedEntries) {
          return (
            name: name,
            entries: matches,
            note:
                '$name: searched the newest $searched of '
                '${logPage.totalRecords} entries',
          );
        }
      }
    } on LogAccessException catch (error) {
      return (name: name, entries: matches, note: error.message);
    }
  }

  Iterable<LogEntry> _matches(
    List<LogEntry> records,
    LogSearch search,
    LogAccessRedactor redactor,
  ) {
    final query = search.query.toLowerCase();
    return records
        .where((entry) => !_isBefore(entry, search.since))
        .where((entry) => _hasSeverity(entry, search.minimumLevel))
        .map((entry) => _redact(entry, redactor))
        .where((entry) => _searchableText(entry).contains(query));
  }

  static bool _isBefore(LogEntry entry, DateTime? since) =>
      since != null && entry.time.isBefore(since);

  static bool _hasSeverity(LogEntry entry, String? minimumLevel) =>
      minimumLevel == null || _severity(entry.level) >= _severity(minimumLevel);

  static int _severity(String level) {
    final normalized = level.toLowerCase();
    return levels.indexOf(normalized == 'warning' ? 'warn' : normalized);
  }

  static String _searchableText(LogEntry entry) =>
      '${entry.logger}\n${entry.message}\n${entry.exception ?? ''}'
          .toLowerCase();

  static LogEntry _redact(LogEntry entry, LogAccessRedactor redactor) {
    final exception = entry.exception;
    return LogEntry(
      time: entry.time,
      level: entry.level,
      logger: redactor.maskKnownSecrets(entry.logger),
      message: redactor.redact(entry.message),
      exception: exception == null ? null : redactor.redact(exception),
    );
  }

  static String _format(LogEntry entry) {
    final exception = entry.exception;
    final text = [
      '[${entry.time.toUtc().toIso8601String()}] ${entry.level.toUpperCase()} '
          '${entry.logger}: ${entry.message}',
      if (exception != null && exception.isNotEmpty) exception,
    ].join('\n');
    if (text.length <= _maxEntryLength) return text;
    return '${text.substring(0, _maxEntryLength)}'
        '\n(entry truncated)';
  }
}

typedef _SourceMatches = ({String name, List<LogEntry> entries, String? note});
