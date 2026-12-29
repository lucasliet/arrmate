import 'package:arrmate/core/services/log_access_reader.dart';
import 'package:arrmate/core/services/log_access_server.dart';

/// In-memory [LogAccessServer] recording how the app drives it.
class FakeLogAccessServer implements LogAccessServer {
  static final address = Uri.parse('http://192.168.100.200:54321/k7m2qx4d');

  Exception? openFailure;
  Exception? restoreFailure;
  bool isOnNetwork = true;
  int restoreCount = 0;
  LogAccessReader? reader;

  @override
  Uri? endpoint;

  @override
  Future<Uri> open({required DateTime expiresAt}) async {
    if (openFailure case final failure?) throw failure;
    return endpoint = address;
  }

  @override
  Future<bool> hasNetworkAddress() async => isOnNetwork;

  @override
  Future<void> restoreIfUnreachable() async {
    restoreCount++;
    if (restoreFailure case final failure?) throw failure;
  }

  @override
  Future<void> close() async => endpoint = null;
}
