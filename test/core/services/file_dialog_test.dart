import 'dart:async';

import 'package:arrmate/core/services/file_dialog.dart';
import 'package:arrmate/core/services/file_dialog_session.dart';
import 'package:flutter_test/flutter_test.dart';

class _DBusError implements Exception {
  _DBusError(this.text);

  final String text;

  @override
  String toString() => text;
}

void main() {
  group('guardFileDialog', () {
    test('should return what the dialog returns', () async {
      // When
      final result = await guardFileDialog(
        () async => '/tmp/file.torrent',
        hasSessionBus: true,
      );

      // Then
      expect(result, '/tmp/file.torrent');
    });

    test('should report a session without a desktop portal', () {
      // Given
      final error = _DBusError(
        'org.freedesktop.DBus.Error.ServiceUnknown: The name '
        'org.freedesktop.portal.Desktop was not provided by any .service files',
      );

      // When / Then
      expect(
        guardFileDialog<String?>(
          () => Future.error(error),
          hasSessionBus: true,
        ),
        throwsA(isA<FileDialogUnavailableError>()),
      );
    });

    test('should report a portal without a file chooser', () {
      // Given
      final error = _DBusError(
        'org.freedesktop.DBus.Error.UnknownMethod: No such interface '
        '"org.freedesktop.portal.FileChooser"',
      );

      // When / Then
      expect(
        guardFileDialog<String?>(
          () => Future.error(error),
          hasSessionBus: true,
        ),
        throwsA(isA<FileDialogUnavailableError>()),
      );
    });

    test('should report an unreachable session bus on Linux', () {
      // Given
      final error = _DBusError(
        'SocketException: Connection failed (OS Error: No such file or '
        'directory, errno = 2), address = /run/user/1000/bus, port = 0',
      );

      // When / Then
      expect(
        guardFileDialog<String?>(
          () => Future.error(error),
          isLinuxDesktop: true,
        ),
        throwsA(isA<FileDialogUnavailableError>()),
      );
    });

    test('should keep a socket failure outside Linux untouched', () {
      // Given
      final error = _DBusError('SocketException: Connection failed');

      // When / Then
      expect(
        guardFileDialog<String?>(
          () => Future.error(error),
          isLinuxDesktop: false,
        ),
        throwsA(same(error)),
      );
    });

    test('should fail fast when Linux has no session bus', () async {
      var opened = false;

      await expectLater(
        guardFileDialog<String?>(
          () async {
            opened = true;
            return '/tmp/file.torrent';
          },
          isLinuxDesktop: true,
          hasSessionBus: false,
        ),
        throwsA(isA<FileDialogUnavailableError>()),
      );

      expect(opened, isFalse);
    });

    test('waits for the user when a session bus is available', () async {
      final dialog = Completer<String?>();
      final pending = guardFileDialog<String?>(
        () => dialog.future,
        isLinuxDesktop: true,
        hasSessionBus: true,
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(dialog.isCompleted, isFalse);

      dialog.complete('/tmp/file.torrent');
      expect(await pending, '/tmp/file.torrent');
    });

    test('opens the dialog on other platforms without a session bus', () async {
      final result = await guardFileDialog(
        () async => '/tmp/file.torrent',
        isLinuxDesktop: false,
        hasSessionBus: false,
      );

      expect(result, '/tmp/file.torrent');
    });

    test('fails fast on Linux when this process has no session bus', () async {
      if (platformHasSessionBus()) return;
      var opened = false;

      await expectLater(
        guardFileDialog<String?>(() async {
          opened = true;
          return '/tmp/file.torrent';
        }, isLinuxDesktop: true),
        throwsA(isA<FileDialogUnavailableError>()),
      );

      expect(opened, isFalse);
    });

    test('should rethrow any other failure untouched', () {
      // Given
      final error = StateError('disk full');

      // When / Then
      expect(
        guardFileDialog<String?>(
          () => Future.error(error),
          hasSessionBus: true,
        ),
        throwsA(same(error)),
      );
    });
  });
}
