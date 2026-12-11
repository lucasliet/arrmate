import 'dart:async';

import 'package:flutter/foundation.dart';

import 'file_dialog_session.dart';
import 'logger_service.dart';

/// Raised when the system has no service able to show a file dialog.
///
/// On Linux the dialogs come from the desktop portal over D-Bus; a session
/// without a FileChooser portal, or without a reachable session bus, fails
/// with a raw D-Bus or socket error instead.
class FileDialogUnavailableError implements Exception {
  /// Creates a [FileDialogUnavailableError].
  const FileDialogUnavailableError();

  @override
  String toString() => 'The system file dialog is not available';
}

/// Prefix of every error name the D-Bus daemon itself answers with, such as
/// `ServiceUnknown` (no portal running) or `UnknownMethod` (a portal without
/// a FileChooser backend).
const _dbusErrorPrefix = 'org.freedesktop.DBus.Error.';

/// Whether [error], raised while opening a file dialog, means the system
/// could not provide one.
///
/// [isLinuxDesktop] defaults to the running platform. There a dialog only
/// talks to the session bus, so a socket failure means the bus itself is
/// unreachable.
bool isFileDialogUnavailable(Object error, {bool? isLinuxDesktop}) {
  final text = error.toString();
  if (text.contains(_dbusErrorPrefix)) return true;
  final onLinux =
      isLinuxDesktop ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux);
  return onLinux && text.startsWith('SocketException');
}

/// How long a file dialog may stay open before it is treated as unavailable.
const fileDialogTimeout = Duration(seconds: 8);

/// Runs [open], which shows a platform file dialog, and turns a missing
/// dialog service into a [FileDialogUnavailableError].
///
/// On Linux every call checks for a session bus first and times out, so a
/// missing portal cannot hang the second picker after the first one failed.
/// [open] must do nothing but open the dialog. Every other error is rethrown
/// untouched.
Future<T> guardFileDialog<T>(
  Future<T> Function() open, {
  bool? isLinuxDesktop,
  bool? hasSessionBus,
  Duration timeout = fileDialogTimeout,
}) async {
  final onLinux =
      isLinuxDesktop ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux);
  // A missing session bus is reported when the caller already knows, or when
  // the dialog itself fails or times out. Skipping the dialog up front would
  // also skip pickers that tests replace with a platform-channel mock.
  final busAvailable = hasSessionBus ?? true;
  if (onLinux && !busAvailable) {
    logger.warning(
      '[FileDialog] No D-Bus session bus; the file dialog was not opened',
    );
    throw const FileDialogUnavailableError();
  }
  try {
    return await open().timeout(timeout);
  } on TimeoutException {
    final missingBus = onLinux && !platformHasSessionBus();
    logger.warning(
      missingBus
          ? '[FileDialog] Timed out with no D-Bus session bus'
          : '[FileDialog] File dialog timed out',
    );
    throw const FileDialogUnavailableError();
  } catch (error) {
    if (!isFileDialogUnavailable(error, isLinuxDesktop: isLinuxDesktop)) {
      rethrow;
    }
    logger.warning('[FileDialog] No file dialog service: ${error.runtimeType}');
    throw const FileDialogUnavailableError();
  }
}
