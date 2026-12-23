import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

import '../utils/sensitive_data_redactor.dart';
import 'log_persistence.dart';

/// Represents a single log entry in the application.
class AppLogEntry {
  final DateTime time;
  final Level level;
  final String message;
  final dynamic error;
  final StackTrace? stackTrace;

  AppLogEntry({
    required this.time,
    required this.level,
    required this.message,
    this.error,
    this.stackTrace,
  });

  /// Formats the log entry into a string suitable for file storage.
  ///
  /// Secrets in the message, the error and the stack trace are redacted, so
  /// the persisted file and anything copied from it stay safe to share.
  String toLogString() {
    final messageText = SensitiveDataRedactor.redact(message);
    final errStr = error != null
        ? '\nError: ${SensitiveDataRedactor.redact('$error')}'
        : '';
    final stackStr = stackTrace != null
        ? '\nStackTrace: ${SensitiveDataRedactor.redact('$stackTrace')}'
        : '';
    return '[${time.toIso8601String()}] ${level.name}: $messageText$errStr$stackStr';
  }
}

/// Renders a log entry the way the clipboard should carry it.
///
/// The message and the exception are redacted with [SensitiveDataRedactor]
/// before they leave the device.
String formatLogForClipboard({
  required DateTime time,
  required String level,
  required String logger,
  required String message,
  String? exception,
}) {
  final entry = StringBuffer(
    '[${time.toLocal()}] $level ($logger): '
    '${SensitiveDataRedactor.redact(message)}',
  );
  if (exception != null && exception.isNotEmpty) {
    entry.write('\n${SensitiveDataRedactor.redact(exception)}');
  }
  return entry.toString();
}

/// A service to handle application logging with support for console output,
/// in-memory buffering, and file storage.
class LoggerService {
  late final Logger _logger;
  final List<AppLogEntry> _buffer = [];
  final _logController = StreamController<List<AppLogEntry>>.broadcast();
  final LogPersistence _persistence = createLogPersistence();

  static const int _maxBufferSize = 100;

  /// Initializes the logger service, setting up console output and file logging.
  LoggerService() {
    _logger = Logger(
      printer: PrettyPrinter(
        methodCount: 0, // Simplified for brevity in file
        errorMethodCount: 8,
        lineLength: 120,
        colors: true,
        printEmojis: true,
        dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
      ),
      level: kDebugMode ? Level.debug : Level.info,
    );
    _initPersistence();
  }

  /// Initializes the log persistence available on the current platform.
  Future<void> _initPersistence() async {
    try {
      await _persistence.initialize();
    } catch (e, stackTrace) {
      _logger.e(
        '[LoggerService] Error initializing log persistence',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  /// A stream of buffered log entries, useful for displaying logs in the UI.
  Stream<List<AppLogEntry>> get logStream => _logController.stream;

  /// The current list of buffered logs.
  List<AppLogEntry> get logs => List.unmodifiable(_buffer);

  void _addToBuffer(
    Level level,
    String message, [
    dynamic error,
    StackTrace? stackTrace,
  ]) {
    final entry = AppLogEntry(
      time: DateTime.now(),
      level: level,
      message: SensitiveDataRedactor.redact(message),
      error: error == null ? null : SensitiveDataRedactor.redact('$error'),
      stackTrace: stackTrace == null
          ? null
          : StackTrace.fromString(SensitiveDataRedactor.redact('$stackTrace')),
    );

    _buffer.insert(0, entry);
    if (_buffer.length > _maxBufferSize) {
      _buffer.removeLast();
    }
    _logController.add(List.unmodifiable(_buffer));

    unawaited(
      _persistence.append(entry.toLogString()).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        _logger.e(
          '[LoggerService] Error writing to log persistence',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  /// Logs a debug message.
  void debug(String message) {
    _logger.d(SensitiveDataRedactor.redact(message));
    _addToBuffer(Level.debug, message);
  }

  /// Logs an informational message.
  void info(String message) {
    _logger.i(SensitiveDataRedactor.redact(message));
    _addToBuffer(Level.info, message);
  }

  /// Logs a warning message, optionally with an error and stack trace.
  void warning(String message, [dynamic error, StackTrace? stackTrace]) {
    _logger.w(
      SensitiveDataRedactor.redact(message),
      error: error == null ? null : SensitiveDataRedactor.redact('$error'),
      stackTrace: stackTrace == null
          ? null
          : StackTrace.fromString(SensitiveDataRedactor.redact('$stackTrace')),
    );
    _addToBuffer(Level.warning, message, error, stackTrace);
  }

  /// Logs an error message, optionally with an exception and stack trace.
  void error(String message, [dynamic error, StackTrace? stackTrace]) {
    _logger.e(
      SensitiveDataRedactor.redact(message),
      error: error == null ? null : SensitiveDataRedactor.redact('$error'),
      stackTrace: stackTrace == null
          ? null
          : StackTrace.fromString(SensitiveDataRedactor.redact('$stackTrace')),
    );
    _addToBuffer(Level.error, message, error, stackTrace);
  }

  /// Clears the in-memory log buffer.
  void clearLogs() {
    _buffer.clear();
    _logController.add(List.unmodifiable(_buffer));
  }
}

final logger = LoggerService();
