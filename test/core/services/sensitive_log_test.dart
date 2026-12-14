import 'dart:io';

import 'package:arrmate/core/services/google_token_file_store.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const token = 'super-secret-refresh';

  test('redacts a refresh token from persisted and copied logs', () {
    logger.clearLogs();
    logger.error(
      '[FileGoogleTokenStore] Token file is not a JSON object',
      Exception('refresh_token=$token'),
      StackTrace.empty,
    );

    final entry = logger.logs.first;
    final persisted = entry.toLogString();
    final copied = formatLogForClipboard(
      time: entry.time,
      level: entry.level.name,
      logger: 'Internal',
      message: entry.message,
      exception: '${entry.error}',
    );

    expect(persisted, isNot(contains(token)));
    expect(copied, isNot(contains(token)));
    expect(persisted, contains('[token]'));
    expect(copied, contains('[token]'));
  });

  test('does not log the contents of a broken token file', () async {
    logger.clearLogs();
    final directory = await Directory.systemTemp.createTemp('google-tokens');
    addTearDown(() => directory.delete(recursive: true));
    await File(
      '${directory.path}/google_tokens.json',
    ).writeAsString('["refresh_token=$token"]');
    final store = FileGoogleTokenStore(resolveDirectory: () async => directory);

    final values = await store.readAll();

    expect(values, isEmpty);
    final persisted = logger.logs
        .map((entry) => entry.toLogString())
        .join('\n');
    expect(persisted, isNot(contains(token)));
    expect(persisted, contains('FormatException'));
  });

  test('aborts the token write when chmod fails', () async {
    final directory = await Directory.systemTemp.createTemp('google-tokens');
    addTearDown(() => directory.delete(recursive: true));
    final store = FileGoogleTokenStore(
      resolveDirectory: () async => directory,
      restrictToOwner: (_) async {
        throw const FileSystemException('chmod 600 failed');
      },
    );

    await expectLater(
      store.save({'refresh_token': token}),
      throwsA(isA<FileSystemException>()),
    );

    final files = directory.listSync();
    expect(files, isEmpty);
  });
}
