import 'dart:convert';
import 'dart:typed_data';

import 'package:arrmate/core/network/api_client.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/core/services/logger_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ApiClient failover', () {
    test('should retry a connection failure on the alternative URL', () async {
      final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
      final client = _client(adapter);

      final response = await client.get<Map<String, dynamic>>('/status');

      expect(response['host'], 'alternative.test');
      expect(adapter.requests.map((uri) => uri.host), [
        'primary.test',
        'alternative.test',
      ]);
      expect(adapter.requests.last.path, '/api/v3/status');
    });

    test('should keep using the successful alternative URL', () async {
      final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
      final client = _client(adapter);

      await client.get<Map<String, dynamic>>('/status');
      await client.get<Map<String, dynamic>>('/health');

      expect(adapter.requests.map((uri) => uri.host), [
        'primary.test',
        'alternative.test',
        'alternative.test',
      ]);
    });

    test('should not retry an HTTP authentication failure', () async {
      final adapter = _RecordingAdapter(statusCodes: {'primary.test': 401});
      final client = _client(adapter);

      await expectLater(
        client.get<Map<String, dynamic>>('/status'),
        throwsA(isA<UnauthorizedError>()),
      );

      expect(adapter.requests.map((uri) => uri.host), ['primary.test']);
    });

    test(
      'should not retry a mutating request after a connection error',
      () async {
        final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
        final client = _client(adapter);

        await expectLater(
          client.post<Map<String, dynamic>>(
            '/command',
            data: {'name': 'Search'},
          ),
          throwsA(isA<ConnectionError>()),
        );

        expect(adapter.requests.map((uri) => uri.host), ['primary.test']);
      },
    );

    test(
      'should not promote a fallback that returns a non-connection error',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          statusCodes: {'alternative.test': 500},
        );
        final client = _client(adapter);

        await expectLater(
          client.get<Map<String, dynamic>>('/status'),
          throwsA(isA<ServerError>()),
        );

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);
      },
    );

    test('should persist only sanitized connection errors', () async {
      // Given
      logger.clearLogs();
      final adapter = _RecordingAdapter(
        unavailableHosts: {'primary.test', 'alternative.test'},
        failureReason: "Failed host lookup: 'private.home.arpa'",
      );
      final client = _client(adapter);

      // When
      await expectLater(
        client.get<Map<String, dynamic>>('/status'),
        throwsA(isA<ConnectionError>()),
      );

      // Then
      final errorEntries = logger.logs.where(
        (entry) => entry.message.startsWith('[API] Error:'),
      );
      expect(errorEntries, isNotEmpty);
      for (final entry in errorEntries) {
        expect(entry.error, isA<String>());
        expect(entry.toLogString(), isNot(contains('private.home.arpa')));
      }
    });

    test(
      'should reject an HTML body on an untyped request before promoting a fallback',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          htmlHosts: {'alternative.test'},
        );
        final client = _client(adapter);

        await expectLater(
          client.get('/status'),
          throwsA(isA<UnexpectedResponseError>()),
        );

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);

        adapter.unavailableHosts.clear();
        adapter.htmlHosts.clear();
        final response = await client.get<Map<String, dynamic>>('/status');
        expect(response['host'], 'primary.test');
      },
    );

    test(
      'should reject a partial HTML body declared as text/html before promoting a fallback',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          htmlHosts: {'alternative.test'},
          htmlBodies: {
            'alternative.test': '<form action="/login"><p>Sign in</p></form>',
          },
        );
        final client = _client(adapter);

        await expectLater(
          client.get('/status'),
          throwsA(isA<UnexpectedResponseError>()),
        );

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);

        adapter.unavailableHosts.clear();
        adapter.htmlHosts.clear();
        final response = await client.get<Map<String, dynamic>>('/status');
        expect(response['host'], 'primary.test');
      },
    );

    test(
      'should accept an empty body and a plain-text body on an untyped request',
      () async {
        final adapter = _RecordingAdapter(
          rawBodies: {'primary.test': (body: '', contentType: 'text/plain')},
        );
        final client = _client(adapter);

        expect(await client.get('/command'), '');

        adapter.rawBodies['primary.test'] = (
          body: 'queued',
          contentType: 'text/plain',
        );
        expect(await client.get('/command'), 'queued');
      },
    );

    test('should mask values from arbitrary custom headers', () async {
      // Given
      logger.clearLogs();
      final client = _client(
        _RecordingAdapter(),
        headers: const {
          'X-Auth': 'private-auth-value',
          'CF-Access-Client-Id': 'private-client-id',
        },
      );

      // When
      await client.get<Map<String, dynamic>>('/status');

      // Then
      final requestLog = logger.logs
          .firstWhere((entry) => entry.message.startsWith('[API] Request:'))
          .toLogString();
      expect(requestLog, contains('X-Auth'));
      expect(requestLog, contains('CF-Access-Client-Id'));
      expect(requestLog, isNot(contains('private-auth-value')));
      expect(requestLog, isNot(contains('private-client-id')));
    });
  });
}

ApiClient _client(
  _RecordingAdapter adapter, {
  Map<String, String> headers = const {'X-Api-Key': 'key'},
}) {
  final dio = Dio()..httpClientAdapter = adapter;
  return ApiClient(
    baseUrl: 'https://primary.test/api/v3',
    fallbackBaseUrls: const ['https://alternative.test/api/v3'],
    headers: headers,
    dio: dio,
  );
}

class _RecordingAdapter implements HttpClientAdapter {
  final Set<String> unavailableHosts;
  final Set<String> htmlHosts;
  final Map<String, String> htmlBodies;
  final Map<String, ({String body, String contentType})> rawBodies;
  final Map<String, int> statusCodes;
  final String failureReason;
  final List<Uri> requests = [];

  _RecordingAdapter({
    Set<String>? unavailableHosts,
    Set<String>? htmlHosts,
    Map<String, String>? htmlBodies,
    Map<String, ({String body, String contentType})>? rawBodies,
    this.statusCodes = const {},
    this.failureReason = 'unreachable',
  }) : unavailableHosts = unavailableHosts ?? <String>{},
       htmlHosts = htmlHosts ?? <String>{},
       htmlBodies = htmlBodies ?? <String, String>{},
       rawBodies = rawBodies ?? <String, ({String body, String contentType})>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    if (unavailableHosts.contains(uri.host)) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: failureReason,
      );
    }

    if (htmlHosts.contains(uri.host)) {
      return ResponseBody.fromString(
        htmlBodies[uri.host] ??
            '<!DOCTYPE html><html><body>Sign in</body></html>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }

    final raw = rawBodies[uri.host];
    if (raw != null) {
      return ResponseBody.fromString(
        raw.body,
        200,
        headers: {
          Headers.contentTypeHeader: [raw.contentType],
        },
      );
    }

    return ResponseBody.fromString(
      jsonEncode({'host': uri.host}),
      statusCodes[uri.host] ?? 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
