import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_locale.dart';
import '../core/services/update_service.dart';
import '../presentation/providers/locale_provider.dart';
import '../presentation/providers/onboarding_provider.dart';
import '../presentation/providers/settings_provider.dart';

/// Onboarding notifier override that reports onboarding as already complete
/// before the first frame so the guided tour never launches during agent runs.
class AgentCompletedOnboardingNotifier extends OnboardingNotifier {
  @override
  OnboardingState build() {
    return const OnboardingState(isLoaded: true, isComplete: true);
  }

  @override
  Future<void> markComplete() async {
    state = const OnboardingState(isLoaded: true, isComplete: true);
  }
}

/// Update service override that suppresses GitHub release checks and What's
/// New dialogs during agent runs.
class AgentDisabledUpdateService extends UpdateService {
  AgentDisabledUpdateService() : super(Dio());

  @override
  Future<AppUpdateInfo?> checkForUpdate({bool force = false}) async => null;

  @override
  Future<List<AppReleaseInfo>> fetchReleases() async => const [];

  @override
  Future<AppReleaseInfo?> whatsNewForCurrentVersion() async => null;

  @override
  Future<void> markVersionSeen(String version) async {}
}

/// Builds the Riverpod overrides applied in `bootstrap(overrides: ...)` before
/// the first frame of `lib/main_agent.dart`.
List<Override> buildAgentBootstrapOverrides({AppLanguage? forcedLanguage}) {
  return [
    languagePromptPendingProvider.overrideWith((ref) => false),
    onboardingProvider.overrideWith(AgentCompletedOnboardingNotifier.new),
    updateServiceProvider.overrideWithValue(AgentDisabledUpdateService()),
    if (forcedLanguage != null) ...[
      initialLanguageProvider.overrideWithValue(forcedLanguage),
      if (forcedLanguage.locale != null)
        deviceLocalesProvider.overrideWithValue([forcedLanguage.locale!]),
    ],
  ];
}
