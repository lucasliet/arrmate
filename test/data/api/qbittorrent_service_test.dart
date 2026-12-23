import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/data/api/qbittorrent_service.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('QBittorrentService failover', () {
    test(
      'should retry a GET on the alternative URL when the primary fails',
      () async {
        final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
        final service = _service(adapter);

        final torrents = await service.getTorrents();

        expect(torrents, hasLength(1));
        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);
      },
    );

    test(
      'should keep using the alternative URL after a successful failover',
      () async {
        final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
        final service = _service(adapter);

        await service.getTorrents();
        await service.getTorrents();

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
          'alternative.test',
        ]);
      },
    );

    test('should not fail over a mutating request', () async {
      final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
      final service = _service(adapter);

      await expectLater(
        service.pauseTorrents(['hash']),
        throwsA(isA<DioException>()),
      );

      expect(adapter.requests.map((uri) => uri.host), ['primary.test']);
    });

    test(
      'should not promote a fallback that returns a non-connection error',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          statusCodes: {'alternative.test': 500},
        );
        final service = _service(adapter);

        await expectLater(service.getTorrents(), throwsA(isA<DioException>()));

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);
      },
    );

    test(
      'should authenticate against the failover candidate when the primary is '
      'unreachable (cookie mode)',
      () async {
        final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
        final service = _serviceCookie(adapter);

        final torrents = await service.getTorrents();

        expect(torrents, hasLength(1));
        // Cookie mode triggers POST login before each GET. The primary is
        // unreachable so the login POST fails over to the alternative, which
        // responds with a session cookie, then the GET runs against it.
        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test', // POST /api/v2/auth/login → connectionError
          'alternative.test', // POST /api/v2/auth/login → 200 + Set-Cookie
          'alternative.test', // GET /api/v2/torrents/info → 200
        ]);
        expect(adapter.methods, ['POST', 'POST', 'GET']);
      },
    );

    test('should use the active candidate URL for getSystemStatus after a '
        'failover (cookie mode)', () async {
      final adapter = _RecordingAdapter(unavailableHosts: {'primary.test'});
      final service = _serviceCookie(adapter);

      // Force a failover so _activeUrl is promoted to the alternative and a
      // session cookie is acquired against it.
      await service.getTorrents();
      adapter.requests.clear();
      adapter.methods.clear();

      final status = await service.getSystemStatus();

      expect(status.version, isNotNull);
      // After failover, getSystemStatus must read against the active
      // alternative only — never falling back to the dead primary. The
      // session cookie is reused, so no re-auth is needed.
      expect(
        adapter.requests.map((uri) => uri.host),
        everyElement('alternative.test'),
      );
      expect(adapter.requests.map((uri) => uri.path), ['/api/v2/app/version']);
    });

    test('should not promote a fallback that returns 401', () async {
      final adapter = _RecordingAdapter(
        unavailableHosts: {'primary.test'},
        statusCodes: {'alternative.test': 401},
      );
      final service = _service(adapter);

      // A rejected credential is an error, not an empty list.
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      expect(adapter.requests.map((uri) => uri.host), [
        'primary.test',
        'alternative.test',
      ]);
      // After a 401 the active URL stays on the primary, so a second call
      // should try primary first again.
      adapter.unavailableHosts.remove('primary.test');
      adapter.statusCodes['primary.test'] = 200;
      final torrents2 = await service.getTorrents();
      expect(torrents2, hasLength(1));

      expect(adapter.requests.map((uri) => uri.host), [
        'primary.test',
        'alternative.test',
        'primary.test', // primary first again → not stuck on alternative
      ]);
    });

    test('should reject a partial HTML body on a list request', () async {
      final adapter = _RecordingAdapter(htmlHosts: {'primary.test'});
      final service = _service(adapter);

      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnexpectedResponseError>()),
      );
    });

    test(
      'should not promote a fallback that returns a partial HTML body',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          htmlHosts: {'alternative.test'},
        );
        final service = _service(adapter);

        await expectLater(
          service.getTorrents(),
          throwsA(isA<UnexpectedResponseError>()),
        );

        expect(adapter.requests.map((uri) => uri.host), [
          'primary.test',
          'alternative.test',
        ]);

        adapter.unavailableHosts.clear();
        adapter.htmlHosts.clear();
        final torrents = await service.getTorrents();
        expect(torrents, hasLength(1));
        expect(adapter.requests.last.host, 'primary.test');
      },
    );

    test(
      'should reject a partial HTML body on a string request before promoting a fallback',
      () async {
        final adapter = _RecordingAdapter(
          unavailableHosts: {'primary.test'},
          htmlHosts: {'alternative.test'},
        );
        final service = _service(adapter);

        await expectLater(
          service.testConnection(),
          throwsA(isA<UnexpectedResponseError>()),
        );

        adapter.unavailableHosts.clear();
        adapter.htmlHosts.clear();
        adapter.requests.clear();
        final torrents = await service.getTorrents();
        expect(torrents, hasLength(1));
        expect(adapter.requests.map((uri) => uri.host), ['primary.test']);
      },
    );
  });

  group('QBittorrentService start and stop', () {
    test('should stop a torrent through the endpoint qBittorrent 5 '
        'serves', () async {
      // Given
      final adapter = _RecordingAdapter();
      final service = _service(adapter);

      // When
      await service.pauseTorrents(['hash']);

      // Then
      expect(adapter.requests.map((uri) => uri.path), [
        '/api/v2/torrents/stop',
      ]);
    });

    test('should start a torrent through the endpoint qBittorrent 5 '
        'serves', () async {
      // Given
      final adapter = _RecordingAdapter();
      final service = _service(adapter);

      // When
      await service.resumeTorrents(['hash']);

      // Then
      expect(adapter.requests.map((uri) => uri.path), [
        '/api/v2/torrents/start',
      ]);
    });

    test('should fall back to the pre-5.0 endpoint when the new one is '
        'not served', () async {
      // Given
      // The server answers 404 to a name it does not know.
      final adapter = _RecordingAdapter(
        pathStatusCodes: {'/api/v2/torrents/start': 404},
      );
      final service = _service(adapter);

      // When
      await service.resumeTorrents(['hash']);

      // Then
      expect(adapter.requests.map((uri) => uri.path), [
        '/api/v2/torrents/start',
        '/api/v2/torrents/resume',
      ]);
    });

    test('should stop probing the new endpoint once it answered 404', () async {
      // Given
      final adapter = _RecordingAdapter(
        pathStatusCodes: {'/api/v2/torrents/stop': 404},
      );
      final service = _service(adapter);

      // When
      await service.pauseTorrents(['hash']);
      await service.pauseTorrents(['other']);

      // Then
      expect(adapter.requests.map((uri) => uri.path), [
        '/api/v2/torrents/stop',
        '/api/v2/torrents/pause',
        '/api/v2/torrents/pause',
      ]);
    });
  });

  group('QBittorrentService rejected requests', () {
    int infoRequests(_RecordingAdapter adapter) => adapter.requests
        .where((uri) => uri.path == '/api/v2/torrents/info')
        .length;

    test('should fail a listing the server keeps rejecting after one new '
        'login', () async {
      // Given a session the server never accepts
      final adapter = _RecordingAdapter()..respond = (_) => 403;
      final service = _serviceCookie(adapter);

      // When / Then the call fails instead of returning an empty list
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      // And it logged in once to start and once to renew, asking twice at most
      expect(adapter.loginCount, 2);
      expect(infoRequests(adapter), 2);
    });

    test('should fail an action the server keeps rejecting after one new '
        'login', () async {
      final adapter = _RecordingAdapter()..respond = (_) => 403;
      final service = _serviceCookie(adapter);

      await expectLater(
        service.pauseTorrents(['hash']),
        throwsA(isA<UnauthorizedError>()),
      );

      expect(adapter.loginCount, 2);
      expect(
        adapter.requests.where((uri) => uri.path == '/api/v2/torrents/stop'),
        hasLength(2),
      );
    });

    test('should fail a delete the server answers with 404 or 409', () async {
      for (final status in [404, 409]) {
        final adapter = _RecordingAdapter(
          pathStatusCodes: {'/api/v2/torrents/delete': status},
        );
        final service = _serviceCookie(adapter);

        await expectLater(
          service.deleteTorrents(['hash'], deleteFiles: true),
          throwsA(
            isA<DioException>().having(
              (error) => error.response?.statusCode,
              'status',
              status,
            ),
          ),
        );

        // A refusal that is not about credentials is not retried
        expect(adapter.loginCount, 1);
        expect(
          adapter.requests.where(
            (uri) => uri.path == '/api/v2/torrents/delete',
          ),
          hasLength(1),
        );
      }
    });

    test('should fail a listing answered with another 4xx', () async {
      final adapter = _RecordingAdapter(
        pathStatusCodes: {'/api/v2/torrents/info': 400},
      );
      final service = _serviceCookie(adapter);

      await expectLater(service.getTorrents(), throwsA(isA<DioException>()));
    });

    test('should read a plain-text Forbidden as a rejection, not as a bad '
        'body', () async {
      // Given a server that answers 403 with `Forbidden`, like qBittorrent
      final adapter = _RecordingAdapter();
      final service = _serviceCookie(adapter);
      await service.getTorrents();
      adapter.respond = (options) =>
          options.headers['Cookie'] == 'SID=session-1' ? 403 : null;

      // When a typed list request meets it
      final torrents = await service.getTorrents();

      // Then the session is renewed and the request is repeated
      expect(adapter.loginCount, 2);
      expect(torrents, hasLength(1));
    });

    test('should log in once for requests that expire together', () async {
      // Given an established session the server then expires
      final adapter = _RecordingAdapter();
      final service = _serviceCookie(adapter);
      await service.getTorrents();
      expect(adapter.loginCount, 1);
      adapter.respond = (options) =>
          options.headers['Cookie'] == 'SID=session-1' ? 403 : null;

      // When three requests are rejected at the same time
      final results = await Future.wait([
        service.getTorrents(),
        service.getTorrents(),
        service.getTorrents(),
      ]);

      // Then they share one new login and all succeed with it
      expect(adapter.loginCount, 2);
      expect(results.map((torrents) => torrents.length), [1, 1, 1]);
    });

    test(
      'should log in once for requests that start without a session',
      () async {
        final adapter = _RecordingAdapter();
        final service = _serviceCookie(adapter);

        await Future.wait([
          service.getTorrents(),
          service.getTorrents(),
          service.getTorrents(),
        ]);

        expect(adapter.loginCount, 1);
      },
    );

    test('should not log in again when the new login is refused', () async {
      // Given a session that expires and a server that now refuses the login
      final adapter = _RecordingAdapter();
      final service = _serviceCookie(adapter);
      await service.getTorrents();
      adapter.respond = (options) =>
          options.headers['Cookie'] == 'SID=session-1' ? 403 : null;
      adapter.failLoginsFrom = 2;
      final infoBefore = infoRequests(adapter);

      // When
      await expectLater(
        service.getTorrents(),
        throwsA(
          isA<UnauthorizedError>().having(
            (error) => error.message.toLowerCase(),
            'message',
            isNot(contains('api key')),
          ),
        ),
      );

      // Then it asked for exactly one new login and never retried the request
      expect(adapter.loginCount, 2);
      expect(infoRequests(adapter) - infoBefore, 1);
    });

    test('should not retry with a login when using an API key', () async {
      final adapter = _RecordingAdapter()..respond = (_) => 401;
      final service = _service(adapter);

      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      expect(adapter.loginCount, 0);
      expect(infoRequests(adapter), 1);
    });

    test('should not log in again on later requests after the credentials '
        'were refused', () async {
      // Given a server that refuses the credentials
      final adapter = _RecordingAdapter()..failLoginsFrom = 1;
      final service = _serviceCookie(adapter);
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );
      expect(adapter.loginCount, 1);
      final requestsAfterFirstFailure = adapter.requests.length;

      // When something keeps polling, as the list does after an error
      for (var cycle = 0; cycle < 6; cycle++) {
        await expectLater(
          service.getTorrents(),
          throwsA(isA<UnauthorizedError>()),
        );
      }
      await expectLater(
        service.pauseTorrents(['hash']),
        throwsA(isA<UnauthorizedError>()),
      );

      // Then the server never hears from the client again
      expect(adapter.loginCount, 1);
      expect(adapter.requests.length, requestsAfterFirstFailure);
    });

    test('should log in exactly once more when the user retries', () async {
      final adapter = _RecordingAdapter()..failLoginsFrom = 1;
      final service = _serviceCookie(adapter);
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      service.allowAuthenticationRetry();
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      // One login for the first try and one for the retry, still refused
      expect(adapter.loginCount, 2);
    });

    test('should work again once a retry finds working credentials', () async {
      final adapter = _RecordingAdapter()..failLoginsFrom = 1;
      final service = _serviceCookie(adapter);
      await expectLater(
        service.getTorrents(),
        throwsA(isA<UnauthorizedError>()),
      );

      adapter.failLoginsFrom = null;
      service.allowAuthenticationRetry();

      expect(await service.getTorrents(), hasLength(1));
      expect(await service.getTorrents(), hasLength(1));
      expect(adapter.loginCount, 2);
    });

    test('should let parallel requests share the refused login', () async {
      final adapter = _RecordingAdapter()..failLoginsFrom = 1;
      final service = _serviceCookie(adapter);

      final results = await Future.wait([
        for (var i = 0; i < 3; i++)
          service.getTorrents().then<Object>(
            (_) => 'ok',
            onError: (Object error) => error,
          ),
      ]);

      expect(results, everyElement(isA<UnauthorizedError>()));
      expect(adapter.loginCount, 1);
    });

    test('should keep the username, the password and the URL out of the '
        'error', () async {
      final adapter = _RecordingAdapter()..respond = (_) => 403;
      final service = _serviceCookie(adapter);

      final error = await service.getTorrents().then<Object>(
        (_) => 'no error',
        onError: (Object error) => error,
      );

      expect(error, isA<UnauthorizedError>());
      final message = error.toString();
      expect(message, isNot(contains('user')));
      expect(message, isNot(contains('pass')));
      expect(message, isNot(contains('primary.test')));
    });
  });

  group('QBittorrentService browser session', () {
    int infoRequests(_RecordingAdapter adapter) => adapter.requests
        .where((uri) => uri.path == '/api/v2/torrents/info')
        .length;

    _RecordingAdapter browserAdapter() =>
        _RecordingAdapter()..hideSessionCookie = true;

    test(
      'should not treat a partial HTML body as a proven browser session',
      () async {
        final adapter = browserAdapter()..htmlHosts.add('primary.test');
        final service = _serviceCookie(adapter, browserManagedSession: true);

        await expectLater(
          service.getTorrents(),
          throwsA(isA<UnexpectedResponseError>()),
        );

        adapter.htmlHosts.clear();
        adapter.respond = (_) => 403;
        await expectLater(
          service.getTorrents(),
          throwsA(isA<BrowserSessionUnavailableError>()),
        );
      },
    );

    test('should explain that the browser did not keep the session when '
        'requests are rejected after an accepted login', () async {
      // Given a login the server accepts and requests it keeps rejecting
      final adapter = browserAdapter()..respond = (_) => 403;
      final service = _serviceCookie(adapter, browserManagedSession: true);

      // When / Then
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserSessionUnavailableError>()),
      );

      // And it logged in once to start and once to renew, without looping
      expect(adapter.loginCount, 2);
      expect(infoRequests(adapter), 2);
    });

    test('should stop asking the server once the browser session is known '
        'to be unavailable, until a retry is allowed', () async {
      // Given a session the browser did not keep
      final adapter = browserAdapter()..respond = (_) => 403;
      final service = _serviceCookie(adapter, browserManagedSession: true);
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserSessionUnavailableError>()),
      );
      final requestsAfterFailure = adapter.requests.length;

      // When something keeps polling
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserSessionUnavailableError>()),
      );

      // Then the server never hears from the client again
      expect(adapter.loginCount, 2);
      expect(adapter.requests.length, requestsAfterFailure);

      // And a retry the user asked for logs in exactly once more
      adapter.respond = null;
      service.allowAuthenticationRetry();
      expect(await service.getTorrents(), hasLength(1));
      expect(adapter.loginCount, 3);
    });

    test(
      'should send the browser credentials and never a Cookie header',
      () async {
        // Given a server that exposes the cookie, which a browser would hide
        final adapter = _RecordingAdapter();
        final service = _serviceCookie(adapter, browserManagedSession: true);

        // When
        await service.getTorrents();

        // Then
        expect(adapter.options, hasLength(2));
        for (final options in adapter.options) {
          expect(options.extra['withCredentials'], isTrue);
          expect(
            options.headers.keys.map((name) => name.toLowerCase()),
            isNot(contains('cookie')),
          );
        }
      },
    );

    test('should log in once when the server accepts the session the browser '
        'keeps', () async {
      // Given
      final adapter = browserAdapter();
      final service = _serviceCookie(adapter, browserManagedSession: true);

      // When
      final first = await service.getTorrents();
      final second = await service.getTorrents();

      // Then
      expect(first, hasLength(1));
      expect(second, hasLength(1));
      expect(adapter.loginCount, 1);
    });

    test('should log in once for requests that expire together', () async {
      // Given a session that expires once
      final adapter = browserAdapter();
      final service = _serviceCookie(adapter, browserManagedSession: true);
      await service.getTorrents();
      var rejections = 3;
      adapter.respond = (_) => rejections-- > 0 ? 403 : null;

      // When
      final results = await Future.wait([
        service.getTorrents(),
        service.getTorrents(),
        service.getTorrents(),
      ]);

      // Then
      expect(results.every((torrents) => torrents.length == 1), isTrue);
      expect(adapter.loginCount, 2);
    });

    test('should fail only the call when an endpoint keeps answering 403 on a '
        'session the browser kept', () async {
      // Given a working browser session and one endpoint that refuses
      final adapter = browserAdapter();
      final service = _serviceCookie(adapter, browserManagedSession: true);
      await service.getTorrents();
      adapter.respond = (options) =>
          options.uri.path == '/api/v2/torrents/setLocation' ? 403 : null;

      // When
      await expectLater(
        service.setTorrentLocation(['hash'], '/read-only'),
        throwsA(
          isA<UnauthorizedError>().having(
            (error) => error,
            'error',
            isNot(isA<BrowserSessionUnavailableError>()),
          ),
        ),
      );

      // Then the session is still good for every other request
      expect(await service.getTorrents(), hasLength(1));
      expect(adapter.loginCount, 2);
    });

    test('should explain a login the browser could not read from another '
        'origin and stop logging in', () async {
      // Given a qBittorrent on another origin whose answers the browser blocks
      final adapter = browserAdapter()
        ..unavailableHosts.addAll({'primary.test', 'alternative.test'});
      final service = _serviceCookie(adapter, browserManagedSession: true);

      // When / Then
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserCrossOriginBlockedError>()),
      );
      final requestsAfterFailure = adapter.requests.length;
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserCrossOriginBlockedError>()),
      );
      expect(adapter.requests.length, requestsAfterFailure);

      // And a retry the user asked for reaches the server again
      adapter.unavailableHosts.clear();
      service.allowAuthenticationRetry();
      expect(await service.getTorrents(), hasLength(1));
    });

    test('should explain a blocked cross-origin login to the connection '
        'test', () async {
      // Given
      final adapter = browserAdapter()..unavailableHosts.add('primary.test');
      final service = _serviceCookie(adapter, browserManagedSession: true);

      // When / Then
      await expectLater(
        service.authenticate(),
        throwsA(isA<BrowserCrossOriginBlockedError>()),
      );
    });

    test('should keep a plain connection error when a cross-origin '
        'qBittorrent that already answered becomes unreachable', () async {
      // Given a cross-origin session the browser already proved it can read
      final adapter = browserAdapter();
      final service = _serviceCookie(adapter, browserManagedSession: true);
      await service.getTorrents();
      adapter.unavailableHosts.addAll({'primary.test', 'alternative.test'});

      // When
      await expectLater(
        service.getTorrents(),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.connectionError,
          ),
        ),
      );

      // Then the next request reaches the server without a user retry
      adapter.unavailableHosts.clear();
      expect(await service.getTorrents(), hasLength(1));
    });

    test('should keep a plain connection error when a cross-origin '
        'qBittorrent that never answered is down', () async {
      // Given a cross-origin qBittorrent the browser cannot reach at all
      final adapter = browserAdapter()
        ..unavailableHosts.addAll({'primary.test', 'alternative.test'});
      final probedUrls = <String>[];
      final service = _serviceCookie(
        adapter,
        browserManagedSession: true,
        browserReachability: (url) async {
          probedUrls.add(url);
          return false;
        },
      );

      // When
      await expectLater(
        service.getTorrents(),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.connectionError,
          ),
        ),
      );

      // Then the next request reaches the server without a user retry
      expect(
        probedUrls,
        unorderedEquals(['https://primary.test', 'https://alternative.test']),
      );
      adapter.unavailableHosts.clear();
      expect(await service.getTorrents(), hasLength(1));
    });

    test('should report the browser block when the primary answers the '
        'browser and only the alternative is down', () async {
      // Given a primary the browser refuses to read and a dead alternative
      final adapter = browserAdapter()
        ..unavailableHosts.addAll({'primary.test', 'alternative.test'});
      final service = _serviceCookie(
        adapter,
        browserManagedSession: true,
        browserReachability: (url) async => url == 'https://primary.test',
      );

      // When
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserCrossOriginBlockedError>()),
      );

      // Then no further login is sent until the user retries
      adapter.requests.clear();
      await expectLater(
        service.getTorrents(),
        throwsA(isA<BrowserCrossOriginBlockedError>()),
      );
      expect(adapter.requests, isEmpty);
    });

    test('should keep a plain connection error when another request is '
        'accepted while the server is being probed', () async {
      // Given a failed cross-origin request still waiting for its probe
      final adapter = browserAdapter()
        ..unavailableHosts.addAll({'primary.test', 'alternative.test'});
      final probe = Completer<bool>();
      final probeStarted = Completer<void>();
      final service = _serviceCookie(
        adapter,
        browserManagedSession: true,
        browserReachability: (_) {
          if (!probeStarted.isCompleted) probeStarted.complete();
          return probe.future;
        },
      );
      final failed = expectLater(
        service.getTorrents(),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.connectionError,
          ),
        ),
      );
      await probeStarted.future;

      // When another request proves the browser reads the answers
      adapter.unavailableHosts.clear();
      expect(await service.getTorrents(), hasLength(1));
      probe.complete(true);
      await failed;

      // Then nothing was refused for good
      expect(await service.getTorrents(), hasLength(1));
    });

    test('should still fail over when the first cross-origin candidate is '
        'unreachable', () async {
      // Given
      final adapter = browserAdapter()..unavailableHosts.add('primary.test');
      final service = _serviceCookie(adapter, browserManagedSession: true);

      // When
      final torrents = await service.getTorrents();

      // Then
      expect(torrents, hasLength(1));
      expect(adapter.requests.last.host, 'alternative.test');
    });

    test('should keep a plain connection error for a same-origin '
        'qBittorrent', () async {
      // Given the app served from the same origin as qBittorrent
      final adapter = browserAdapter()
        ..unavailableHosts.addAll({'primary.test', 'alternative.test'});
      final service = _serviceCookie(
        adapter,
        browserManagedSession: true,
        pageUri: Uri.parse('https://primary.test/arrmate/'),
        alternativeUrl: null,
      );

      // When / Then
      await expectLater(
        service.getTorrents(),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.connectionError,
          ),
        ),
      );
    });

    test('should keep a plain connection error outside a browser', () async {
      // Given
      final adapter = _RecordingAdapter(
        unavailableHosts: {'primary.test', 'alternative.test'},
      );
      final service = _serviceCookie(adapter);

      // When / Then
      await expectLater(service.getTorrents(), throwsA(isA<DioException>()));
    });

    test('should not send browser credentials with an API key', () async {
      // Given
      final adapter = _RecordingAdapter();
      final service = _service(adapter, browserManagedSession: true);

      // When
      await service.getTorrents();

      // Then
      final options = adapter.options.single;
      expect(options.extra.containsKey('withCredentials'), isFalse);
      expect(options.headers['Authorization'], 'Bearer bearer-token');
    });

    test('should keep sending the Cookie header outside a browser', () async {
      // Given
      final adapter = _RecordingAdapter();
      final service = _serviceCookie(adapter);

      // When
      await service.getTorrents();

      // Then
      final options = adapter.options.last;
      expect(options.headers['Cookie'], 'SID=session-1');
      expect(
        adapter.options.any((o) => o.extra.containsKey('withCredentials')),
        isFalse,
      );
    });
  });

  group('QBittorrentService torrent sharing', () {
    test('should read the magnet link of a listed torrent', () async {
      // Given
      final adapter = _RecordingAdapter(
        pathBodies: {
          '/api/v2/torrents/info': jsonEncode([
            {
              'hash': 'abc',
              'name': 'Movie 2024',
              'magnet_uri': 'magnet:?xt=urn:btih:abc&dn=Movie%202024',
            },
            {'hash': 'def', 'name': 'No Magnet'},
          ]),
        },
      );
      final service = _service(adapter);

      // When
      final torrents = await service.getTorrents();

      // Then
      expect(torrents.map((torrent) => torrent.magnetUri), [
        'magnet:?xt=urn:btih:abc&dn=Movie%202024',
        '',
      ]);
    });

    test('should tell a magnet without metadata from the rest', () async {
      // Given
      final adapter = _RecordingAdapter(
        pathBodies: {
          '/api/v2/torrents/info': jsonEncode([
            {
              'hash': 'abc',
              'name': 'Paused magnet',
              'state': 'stoppedDL',
              'has_metadata': false,
            },
            {'hash': 'def', 'name': 'Fetching', 'state': 'forcedMetaDL'},
            {'hash': 'ghi', 'name': 'Old client', 'state': 'downloading'},
          ]),
        },
      );
      final service = _service(adapter);

      // When
      final torrents = await service.getTorrents();

      // Then
      expect(torrents.map((torrent) => torrent.lacksMetadata), [
        true,
        true,
        false,
      ]);
    });

    test(
      'should upload a torrent file from its bytes, without a path',
      () async {
        // Given a file picked on the web, where no path exists
        final adapter = _RecordingAdapter();
        final service = _service(adapter);

        // When
        await service.addTorrentFile(
          AddTorrentRequest(
            torrentFileBytes: Uint8List.fromList([100, 101]),
            torrentFileName: 'Movie 2024.torrent',
            paused: true,
          ),
        );

        // Then
        final form = adapter.options.last.data as FormData;
        expect(adapter.requests.last.path, '/api/v2/torrents/add');
        expect(form.files.single.key, 'torrents');
        expect(form.files.single.value.filename, 'Movie 2024.torrent');
        expect(form.files.single.value.length, 2);
        expect(
          form.fields.map((field) => field.key),
          containsAll(['paused', 'stopped']),
        );
      },
    );

    test('should download the torrent file from the export endpoint', () async {
      // Given
      final adapter = _RecordingAdapter(
        pathBodies: {'/api/v2/torrents/export': 'd4:infod4:name5:Movieee'},
      );
      final service = _service(adapter);

      // When
      final bytes = await service.exportTorrent('abc');

      // Then
      expect(utf8.decode(bytes), 'd4:infod4:name5:Movieee');
      expect(adapter.requests.last.path, '/api/v2/torrents/export');
      expect(adapter.requests.last.queryParameters, {'hash': 'abc'});
    });

    test('should fail when the server has no export endpoint', () async {
      // Given a qBittorrent older than 4.5.0
      final adapter = _RecordingAdapter(
        pathStatusCodes: {'/api/v2/torrents/export': 404},
      );
      final service = _service(adapter);

      // When
      final export = service.exportTorrent('abc');

      // Then
      await expectLater(
        export,
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status',
            404,
          ),
        ),
      );
    });
  });

  group('QBittorrentService trackers', () {
    test('should parse torrent trackers from the trackers endpoint', () async {
      final adapter = _RecordingAdapter(
        pathBodies: {
          '/api/v2/torrents/trackers': jsonEncode([
            {
              'url': 'https://tracker.example/announce/secret',
              'status': 2,
              'tier': 0,
              'num_peers': 4,
              'num_seeds': 3,
              'num_leeches': 1,
              'num_downloaded': 9,
              'msg': '',
            },
            {'url': '** [DHT] **', 'status': 2},
          ]),
        },
      );
      final service = _service(adapter);

      final trackers = await service.getTorrentTrackers('abc');

      expect(trackers.map((tracker) => tracker.displayName), [
        'tracker.example',
        'DHT',
      ]);
      expect(trackers.first.status, TorrentTrackerStatus.working);
      expect(trackers.first.numSeeds, 3);
      expect(adapter.requests.last.path, '/api/v2/torrents/trackers');
      expect(adapter.requests.last.queryParameters['hash'], 'abc');
    });
  });
}

QBittorrentService _service(
  _RecordingAdapter adapter, {
  bool browserManagedSession = false,
}) {
  final instance = Instance(
    id: 'qbit',
    type: InstanceType.qbittorrent,
    label: 'qBittorrent',
    url: 'https://primary.test',
    alternativeUrl: 'https://alternative.test',
    apiKey: 'bearer-token',
  );
  final dio = Dio()
    ..httpClientAdapter = adapter
    ..options.baseUrl = instance.effectiveUrl
    ..options.validateStatus = (status) => status != null && status < 500;
  return QBittorrentService(
    instance,
    dio: dio,
    browserManagedSession: browserManagedSession,
  );
}

QBittorrentService _serviceCookie(
  _RecordingAdapter adapter, {
  bool browserManagedSession = false,
  Uri? pageUri,
  String? alternativeUrl = 'https://alternative.test',
  Future<bool> Function(String url)? browserReachability,
}) {
  final instance = Instance(
    id: 'qbit',
    type: InstanceType.qbittorrent,
    label: 'qBittorrent',
    url: 'https://primary.test',
    alternativeUrl: alternativeUrl,
    apiKey: 'user:pass',
  );
  final dio = Dio()
    ..httpClientAdapter = adapter
    ..options.baseUrl = instance.effectiveUrl
    ..options.validateStatus = (status) => status != null && status < 500;
  return QBittorrentService(
    instance,
    dio: dio,
    browserManagedSession: browserManagedSession,
    pageUri: pageUri,
    browserReachability: browserReachability ?? (_) async => true,
  );
}

class _RecordingAdapter implements HttpClientAdapter {
  final Set<String> unavailableHosts;
  final Set<String> htmlHosts;
  final Map<String, int> statusCodes;

  /// Status codes keyed by request path, for servers that serve only part of
  /// the API surface.
  final Map<String, int> pathStatusCodes;

  /// Response bodies keyed by request path.
  final Map<String, String> pathBodies;

  final List<Uri> requests = [];
  final List<String> methods = [];

  /// Options of every request received, to inspect headers and extras.
  final List<RequestOptions> options = [];

  /// Whether the login answers without a readable `set-cookie`, the way a
  /// browser exposes it.
  bool hideSessionCookie = false;

  /// Answers a non-login request with this status; `null` answers normally.
  int? Function(RequestOptions options)? respond;

  /// Number of login requests received.
  int loginCount = 0;

  /// From this login on (1-based), the server rejects the credentials the way
  /// qBittorrent does: `200` with the body `Fails.` and no cookie.
  int? failLoginsFrom;

  _RecordingAdapter({
    Set<String>? unavailableHosts,
    Set<String>? htmlHosts,
    Map<String, int>? statusCodes,
    Map<String, int>? pathStatusCodes,
    Map<String, String>? pathBodies,
  }) : unavailableHosts = unavailableHosts ?? {},
       htmlHosts = htmlHosts ?? {},
       statusCodes = statusCodes ?? {},
       pathStatusCodes = pathStatusCodes ?? {},
       pathBodies = pathBodies ?? {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    methods.add(options.method);
    this.options.add(options);
    // Lets requests started together interleave, like they do on a network.
    await Future<void>.delayed(Duration.zero);

    if (unavailableHosts.contains(uri.host)) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'unreachable',
      );
    }

    final isLogin =
        options.method == 'POST' && uri.path.endsWith('/api/v2/auth/login');
    final statusCode =
        (isLogin ? null : respond?.call(options)) ??
        pathStatusCodes[uri.path] ??
        statusCodes[uri.host] ??
        200;

    // Login endpoint — return 200 with Set-Cookie for reachable hosts.
    if (isLogin) {
      loginCount++;
      if (failLoginsFrom != null && loginCount >= failLoginsFrom!) {
        return ResponseBody.fromString(
          'Fails.',
          statusCode,
          headers: {
            Headers.contentTypeHeader: [Headers.textPlainContentType],
          },
        );
      }
      return ResponseBody.fromString(
        'Ok.',
        statusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.textPlainContentType],
          if (!hideSessionCookie)
            'set-cookie': ['SID=session-$loginCount; Path=/'],
        },
      );
    }

    if (statusCode == 401 || statusCode == 403) {
      return ResponseBody.fromString(
        'Forbidden',
        statusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.textPlainContentType],
        },
      );
    }

    if (htmlHosts.contains(uri.host)) {
      return ResponseBody.fromString(
        '<form action="/login"><p>Sign in</p></form>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }

    final body =
        pathBodies[uri.path] ??
        (uri.path.endsWith('/api/v2/torrents/info')
            ? jsonEncode([
                {'hash': 'abc', 'name': 'Movie 2024', 'size': 1000},
              ])
            : jsonEncode({'ok': uri.host}));

    return ResponseBody.fromString(
      body,
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
