import 'package:arrmate/core/services/app_log_history.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<String>> messages(AppLogHistory history) async => [
    for (final entry in (await history.load(pageSize: 500)).records)
      entry.message,
  ];

  group('AppLogHistory', () {
    test('should start with the buffered logs, newest first', () async {
      final service = LoggerService()
        ..info('first')
        ..info('second');
      final history = AppLogHistory(service);
      addTearDown(history.dispose);

      expect(await messages(history), ['second', 'first']);
    });

    test('should keep entries the logger buffer already dropped', () async {
      final service = LoggerService()..info('kept');
      final history = AppLogHistory(service);
      addTearDown(history.dispose);

      for (var index = 0; index < 150; index++) {
        service.info('entry $index');
      }
      await pumpEventQueue();

      expect(service.logs.map((e) => e.message), isNot(contains('kept')));
      expect(await messages(history), hasLength(151));
      expect((await messages(history)).last, 'kept');
    });

    test('should forget everything when the user clears the logs', () async {
      final service = LoggerService()..info('old');
      final history = AppLogHistory(service);
      addTearDown(history.dispose);

      service
        ..clearLogs()
        ..info('new');
      await pumpEventQueue();

      expect(await messages(history), ['new']);
    });

    test('should page and carry the error with its stack trace', () async {
      final service = LoggerService()
        ..info('older')
        ..error('failed', 'boom', StackTrace.fromString('#0 main'));
      final history = AppLogHistory(service);
      addTearDown(history.dispose);

      final page = await history.load(pageSize: 1);

      expect(page.totalRecords, 2);
      expect(page.records.single.exception, 'boom\n#0 main');
    });
  });
}
