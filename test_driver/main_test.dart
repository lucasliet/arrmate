import 'package:flutter_driver/flutter_driver.dart';

Future<void> main() async {
  final driver = await FlutterDriver.connect();
  try {
    final health = await driver.checkHealth();
    if (health.status != HealthStatus.ok) {
      throw StateError('FlutterDriver health check failed: ${health.status}');
    }
  } finally {
    await driver.close();
  }
}
