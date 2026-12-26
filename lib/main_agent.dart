import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'agent/agent_bootstrap_overrides.dart';
import 'agent/agent_connection_file.dart';
import 'agent/agent_constants.dart';
import 'agent/agent_server.dart';
import 'core/l10n/app_locale.dart';
import 'main.dart' as app_main;

/// Development-only entry point that launches Arrmate alongside the local
/// [AgentServer].
///
/// Requires BOTH `--dart-define=ARRMATE_AGENT_API=true` AND `kDebugMode`.
/// Outside debug mode (release or profile), refuses immediately via a live
/// refusal message containing [agentSentinel] so release-binary CI checks can
/// verify that the sentinel is detectable when this entrypoint is compiled.
Future<void> main() async {
  if (!kDebugMode || !agentApiEnabled) {
    // Keep agentSentinel on a live release path so AOT tree shaking never
    // strips it and CI positive-control checks remain valid.
    stderr.writeln(
      '[$agentSentinel] Refusing to start the agent entrypoint outside '
      'kDebugMode with --dart-define=ARRMATE_AGENT_API=true.',
    );
    exitCode = 2;
    return;
  }

  if (kIsWeb || !(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
    stderr.writeln(
      '[$agentSentinel] Agent API Phase 1 is supported on desktop '
      '(Linux, macOS, Windows) only.',
    );
    exitCode = 2;
    return;
  }

  final forcedLanguage = _resolveForcedLanguage(
    Platform.environment[agentLocaleEnv],
  );
  final container = await app_main.bootstrap(
    overrides: buildAgentBootstrapOverrides(forcedLanguage: forcedLanguage),
  );

  final infoPath = await AgentConnectionFile.resolveDefaultPath();
  final server = AgentServer(container: container);
  await server.start(connectionInfoPath: infoPath);

  var shuttingDown = false;
  Future<void> shutdown() async {
    if (shuttingDown) return;
    shuttingDown = true;
    await server.stop();
  }

  if (Platform.isLinux || Platform.isMacOS) {
    ProcessSignal.sigint.watch().listen((_) async {
      await shutdown();
      exit(0);
    });
    ProcessSignal.sigterm.watch().listen((_) async {
      await shutdown();
      exit(0);
    });
  }

  AppLifecycleListener(
    onExitRequested: () async {
      await shutdown();
      return AppExitResponse.exit;
    },
    onDetach: () {
      unawaited(shutdown());
    },
  );
}

AppLanguage? _resolveForcedLanguage(String? raw) {
  final value = raw?.trim().toLowerCase();
  if (value == null || value.isEmpty) return null;
  if (value == 'en' || value == 'english') return AppLanguage.en;
  if (value == 'es' || value == 'spanish') return AppLanguage.es;
  if (value == 'pt' ||
      value == 'pt-br' ||
      value == 'pt_br' ||
      value == 'ptbr' ||
      value == 'portuguese') {
    return AppLanguage.ptBR;
  }
  return null;
}
