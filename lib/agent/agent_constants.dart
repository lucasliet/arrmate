/// Runtime sentinel embedded in `lib/main_agent.dart` and returned in the
/// `X-Arrmate-Agent` HTTP header.
///
/// Release builds reject any binary containing this literal so the dev-only
/// agent API can never ship by accident.
const String agentSentinel = 'arrmate-agent-v1';

/// Response header added to every HTTP response from the local agent server.
const String agentHeaderName = 'X-Arrmate-Agent';

/// Compile-time flag required alongside `kDebugMode` to start the agent API.
const bool agentApiEnabled = bool.fromEnvironment('ARRMATE_AGENT_API');

/// Environment variable overriding where `{port, token}` connection info is
/// written. Defaults to `agent_info.json` inside the app support directory.
const String agentInfoFileEnv = 'ARRMATE_AGENT_INFO_FILE';

/// Optional environment variable to pin the UI locale for automated runs
/// (for example `en`).
const String agentLocaleEnv = 'ARRMATE_AGENT_LOCALE';

/// Default page size for `history.list`, shared by its catalog schema and
/// executor so the advertised contract matches runtime behavior.
const int agentHistoryDefaultPageSize = 25;

/// Maximum accepted JSON request body size for `POST /v1/actions/*`.
const int agentMaxBodyBytes = 1024 * 1024;

/// Maximum time an action waits for `SchedulerBinding.endOfFrame`.
const Duration agentFrameTimeout = Duration(seconds: 2);

/// Default lifetime of a single-use destructive confirmation token.
const Duration agentConfirmTokenTtl = Duration(seconds: 60);

/// Default TTL for cached `autoDispose` provider subscriptions.
const Duration agentProviderSubscriptionTtl = Duration(seconds: 30);
