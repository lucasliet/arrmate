import 'package:arrmate/core/services/log_access_reader.dart';
import 'package:arrmate/core/services/log_access_redactor.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1, 12);

  LogEntry entry(int minutesAgo, String message, {String level = 'info'}) =>
      LogEntry(
        time: start.subtract(Duration(minutes: minutesAgo)),
        level: level,
        logger: 'DownloadService',
        message: message,
      );

  LogSource source(String id, List<LogEntry> entries) => LogSource(
    id: id,
    name: id.toUpperCase(),
    service: 'Radarr',
    load: ({int page = 1, int pageSize = 50}) async => LogPage(
      page: page,
      pageSize: pageSize,
      totalRecords: entries.length,
      records: entries.skip((page - 1) * pageSize).take(pageSize).toList(),
    ),
  );

  LogAccessReader reader(List<LogSource> sources) => LogAccessReader(
    sources: () => sources,
    redactor: () => LogAccessRedactor(const ['top-secret']),
  );

  group('LogAccessReader', () {
    test('should list the sources without configured secrets', () {
      expect(
        reader([source('a', []), source('top-secret', [])]).describeSources(),
        startsWith('a: A (Radarr)\n'),
      );
    });

    test('should read one page of a source', () async {
      final text = await reader([
        source('a', [for (var i = 0; i < 5; i++) entry(i, 'line $i')]),
      ]).read('a', page: 2, pageSize: 2);

      expect(text, startsWith('A: page 2, 2 of 5 entries\n'));
      expect(text, contains('[2026-01-01T11:58:00.000Z] INFO'));
      expect(text, contains('line 2'));
      expect(text, isNot(contains('line 1')));
    });

    test('should explain an unknown source', () async {
      await expectLater(
        reader([source('a', [])]).read('b', page: 1, pageSize: 2),
        throwsA(
          isA<LogAccessException>().having(
            (error) => error.message,
            'message',
            contains('a: A (Radarr)'),
          ),
        ),
      );
    });

    test('should merge the matches of every source by time', () async {
      final text = await reader([
        source('a', [entry(1, 'Import FAILED one'), entry(2, 'ok')]),
        source('b', [entry(0, 'import failed two')]),
      ]).search(const LogSearch(query: 'import failed'));

      expect(text, startsWith('2 matching entries\nB ['));
      expect(text.indexOf('two'), lessThan(text.indexOf('one')));
      expect(text, isNot(contains('ok')));
    });

    test('should filter by severity and time', () async {
      final text =
          await reader([
            source('a', [
              entry(0, 'recent info'),
              entry(1, 'recent warning', level: 'warning'),
              entry(2, 'recent error', level: 'Error'),
              entry(60, 'old error', level: 'error'),
            ]),
          ]).search(
            LogSearch(
              minimumLevel: 'warn',
              since: start.subtract(const Duration(minutes: 30)),
            ),
          );

      expect(text, startsWith('2 matching entries'));
      expect(text, isNot(contains('recent info')));
      expect(text, isNot(contains('old error')));
    });

    test('should not confirm a masked secret through a query', () async {
      final text = await reader([
        source('a', [entry(0, 'sent top-secret')]),
      ]).search(const LogSearch(query: 'top-secret'));

      expect(text, '0 matching entries');
    });

    test('should report an unreadable source next to the others', () async {
      final broken = LogSource(
        id: 'b',
        name: 'B',
        service: 'Sonarr',
        load: ({int page = 1, int pageSize = 50}) async =>
            throw Exception('http://192.168.0.9:8989 refused top-secret'),
      );

      final text = await reader([
        source('a', [entry(0, 'found')]),
        broken,
      ]).search(const LogSearch(query: 'found'));

      expect(text, contains('B could not be read'));
      expect(text, contains('found'));
      expect(text, isNot(contains('192.168.0.9')));
      expect(text, isNot(contains('top-secret')));
    });

    test('should stop at the search cap and say so', () async {
      final text = await reader([
        source('a', [for (var i = 0; i < 2600; i++) entry(i, 'line')]),
      ]).search(const LogSearch(query: 'missing'));

      expect(text, contains('A: searched the newest 2000 of 2600 entries'));
    });

    test('should truncate huge entries', () async {
      final text = await reader([
        source('a', [entry(0, 'word ' * 5000)]),
      ]).read('a', page: 1, pageSize: 1);

      expect(text, endsWith('(entry truncated)'));
      expect(text.length, lessThan(4200));
    });
  });
}
