import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../../domain/models/models.dart';
import '../../providers/advanced_providers.dart';

/// Displays system health checks and warnings from connected instances.
class HealthScreen extends ConsumerWidget {
  const HealthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final healthAsync = ref.watch(healthProvider);
    final progress = ref.watch(healthProgressProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.healthTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.health_and_safety),
            tooltip: context.l10n.healthRunCheck,
            onPressed: healthAsync.isLoading
                ? null
                : () {
                    ref.read(healthProvider.notifier).runHealthChecks();
                  },
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          if (healthAsync.isLoading) ...[
            SliverToBoxAdapter(
              child: Semantics(
                liveRegion: true,
                child: LinearProgressIndicator(
                  semanticsLabel: context.l10n.healthProgressChecking,
                ),
              ),
            ),
            SliverList.list(
              children: [
                for (final entry in progress.entries)
                  ListTile(
                    dense: true,
                    title: Text(entry.key),
                    leading: Icon(
                      entry.value.contains(HealthProgressStage.failed)
                          ? Icons.error_outline
                          : entry.value.contains(HealthProgressStage.completed)
                          ? Icons.check_circle_outline
                          : Icons.sync,
                    ),
                    subtitle: Text(
                      entry.value
                          .map(
                            (stage) => switch (stage) {
                              HealthProgressStage.indexers =>
                                context.l10n.healthProgressIndexers,
                              HealthProgressStage.clients =>
                                context.l10n.healthProgressClients,
                              HealthProgressStage.starting =>
                                context.l10n.healthProgressStarting,
                              HealthProgressStage.waiting =>
                                context.l10n.healthProgressWaiting,
                              HealthProgressStage.loading =>
                                context.l10n.healthProgressLoading,
                              HealthProgressStage.completed =>
                                context.l10n.healthProgressCompleted,
                              HealthProgressStage.failed =>
                                context.l10n.healthProgressFailed,
                            },
                          )
                          .join(' · '),
                    ),
                  ),
              ],
            ),
          ],
          if (healthAsync.isLoading && healthAsync.hasValue)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  context.l10n.healthPreviousResults,
                  style: Theme.of(context).textTheme.titleSmall,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          healthAsync.when<Widget>(
            skipLoadingOnRefresh: true,
            data: (overview) {
              if (overview.configuredSourceCount == 0) {
                return _HealthMessage(
                  icon: Icons.dns_outlined,
                  title: context.l10n.settingsNoArrInstancesConfigured,
                  subtitle: context.l10n.healthNoInstancesSubtitle,
                );
              }

              if (overview.serverChecks.isEmpty &&
                  overview.connectionFailures.isEmpty) {
                return _HealthMessage(
                  icon: Icons.check_circle_outline,
                  color: Colors.green,
                  title: context.l10n.healthNoIssuesTitle,
                  subtitle: context.l10n.healthNoIssuesSubtitle,
                );
              }

              return SliverList.list(
                children: [
                  if (overview.connectionFailures.isNotEmpty) ...[
                    _SectionHeader(title: context.l10n.healthConnectionIssues),
                    for (final failure in overview.connectionFailures)
                      _ConnectionFailureTile(
                        failure: failure,
                        onRetry:
                            !healthAsync.isLoading &&
                                failure.operation ==
                                    HealthConnectionOperation.loadStatus
                            ? () => ref
                                  .read(healthProvider.notifier)
                                  .retryHealthStatus(failure.service)
                            : null,
                      ),
                  ],
                  if (overview.serverChecks.isNotEmpty) ...[
                    _SectionHeader(title: context.l10n.healthServerWarnings),
                    for (final check in overview.serverChecks)
                      _ServerHealthCheckTile(check: check),
                  ],
                ],
              );
            },
            loading: () => const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (err, stack) => _HealthMessage(
              icon: Icons.error_outline,
              color: Colors.red,
              title: context.l10n.healthLoadFailed,
              action: ElevatedButton.icon(
                onPressed: () => ref.invalidate(healthProvider),
                icon: const Icon(Icons.refresh),
                label: Text(context.l10n.commonRetry),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Empty and error states fill unused space but scroll when their contents do
// not fit (for example, landscape with enlarged accessibility text).
class _HealthMessage extends StatelessWidget {
  const _HealthMessage({
    required this.icon,
    required this.title,
    this.color,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final Color? color;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SliverFillRemaining(
    hasScrollBody: false,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: color),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontSize: 18),
              textAlign: TextAlign.center,
            ),
            if (subtitle case final text?) ...[
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center),
            ],
            if (action case final button?) ...[
              const SizedBox(height: 16),
              button,
            ],
          ],
        ),
      ),
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    );
  }
}

class _ConnectionFailureTile extends StatelessWidget {
  const _ConnectionFailureTile({required this.failure, this.onRetry});

  final HealthConnectionFailure failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final isLoadFailure =
        failure.operation == HealthConnectionOperation.loadStatus;
    return ListTile(
      leading: Icon(
        isLoadFailure ? Icons.wifi_off_rounded : Icons.sync_problem_rounded,
        color: isLoadFailure ? Colors.red : Colors.orange,
      ),
      title: Text(
        isLoadFailure
            ? context.l10n.healthConnectionFailed(failure.service)
            : context.l10n.healthCheckCouldNotStart(failure.service),
      ),
      trailing: isLoadFailure
          ? IconButton(
              tooltip: context.l10n.healthRetryStatus(failure.service),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
            )
          : null,
      subtitle: Text(
        isLoadFailure
            ? context.l10n.healthLoadFailureSubtitle
            : context.l10n.healthRunFailureSubtitle,
      ),
    );
  }
}

class _ServerHealthCheckTile extends StatelessWidget {
  const _ServerHealthCheckTile({required this.check});

  final HealthCheck check;

  @override
  Widget build(BuildContext context) {
    final isError = check.type.toLowerCase() == 'error';
    return ListTile(
      leading: Icon(
        isError ? Icons.error_outline : Icons.warning_amber_rounded,
        color: isError ? Colors.red : Colors.orange,
      ),
      title: Text(check.source),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(check.message),
          if (check.wikiUrl.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.l10n.healthWiki(check.wikiUrl),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
      isThreeLine: check.wikiUrl.isNotEmpty,
    );
  }
}
