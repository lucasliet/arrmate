import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/extensions/context_extensions.dart';
import '../../../core/l10n/app_locale.dart';
import '../../../core/platform/platform_capabilities.dart';
import '../../../core/utils/formatters.dart';
import '../../../domain/models/models.dart';
import '../../adaptive/content_layout.dart';
import '../../providers/instances_provider.dart';
import '../../providers/instance_storage_provider.dart';
import '../../providers/jellyfin_session_state_provider.dart';
import '../../providers/notifications_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/update_provider.dart';
import '../../router/app_router.dart';
import '../../theme/app_theme.dart';
import '../../tour/app_tour_keys.dart';
import '../../tour/app_tour_service.dart';
import '../../widgets/notification_icon_button.dart';
import '../../l10n/labels.dart';

/// Main settings screen for configuring instances, appearance, notifications, and about info.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AdaptiveLayout(
      builder: (context) {
        final isWide = ContentLayout.of(context).hasWideSections;
        return Scaffold(
          appBar: AppBar(
            title: Text(context.l10n.labelTabSettings),
            toolbarHeight: isWide ? 88 : null,
            titleSpacing: isWide ? 32 : null,
            actions: const [NotificationIconButton()],
          ),
          body: _buildContent(context, ref),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context, WidgetRef ref) {
    final layout = ContentLayout.of(context);
    final isWide = layout.hasWideSections;
    final availableWidth = layout.width - (isWide ? 64 : 0);
    final twoColumns = isWide && availableWidth >= 960;
    final panelWidth = twoColumns ? (availableWidth - 24) / 2 : availableWidth;
    final sections = [
      _buildInstancesSection(context, ref),
      _buildAppearanceSection(context, ref),
      _buildSystemSection(context, ref),
      _buildNotificationsSection(context, ref),
      _buildAboutSection(context, ref),
    ];

    return SingleChildScrollView(
      key: const PageStorageKey('settings-content'),
      padding: isWide
          ? const EdgeInsets.fromLTRB(32, 8, 32, 32)
          : EdgeInsets.zero,
      child: isWide
          ? Wrap(
              spacing: 24,
              runSpacing: 24,
              children: [
                for (final section in sections)
                  SizedBox(
                    width: panelWidth,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: section,
                      ),
                    ),
                  ),
              ],
            )
          : Column(
              children: [
                for (var index = 0; index < sections.length; index++) ...[
                  if (index > 0) const Divider(),
                  sections[index],
                ],
              ],
            ),
    );
  }

  Widget _buildInstancesSection(BuildContext context, WidgetRef ref) {
    final instancesState = ref.watch(instancesProvider);
    final expiredSessionIds = ref.watch(jellyfinSessionExpiredProvider);
    ref.watch(jellyfinSessionStatusProvider);
    final tourKeys = ref.watch(appTourKeysProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          key: tourKeys.settingsInstancesHeaderKey,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.settingsInstances,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (instancesState.instances.isEmpty)
          _PasteMessage(message: context.l10n.settingsNoInstances),
        ...instancesState.instances.map((instance) {
          final versionInfo = instance.version != null
              ? ' · ${formatInstanceVersion(instance.version)}'
              : '';
          final tagsInfo = instance.tags.isNotEmpty
              ? ' · ${context.l10n.settingsInstanceTagCount(instance.tags.length)}'
              : '';

          final sessionExpired =
              instance.type == InstanceType.jellyfin &&
              expiredSessionIds.contains(instance.id);
          final errorColor = Theme.of(context).colorScheme.error;

          return ListTile(
            leading: Icon(
              instance.type == InstanceType.radarr
                  ? Icons.movie
                  : (instance.type == InstanceType.sonarr
                        ? Icons.tv
                        : instance.type == InstanceType.jellyfin
                        ? Icons.dns
                        : Icons.download),
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(instance.label),
            subtitle: sessionExpired
                ? Text(
                    context.l10n.settingsSessionExpiredSignIn,
                    style: TextStyle(color: errorColor),
                  )
                : instance.credentialsUnreadable
                ? Text(
                    context.l10n.settingsCredentialsUnreadable,
                    style: TextStyle(color: errorColor),
                  )
                : Text(instance.url + versionInfo + tagsInfo),
            trailing: sessionExpired || instance.credentialsUnreadable
                ? Icon(Icons.error_outline, color: errorColor)
                : const Icon(Icons.chevron_right),
            onTap: () {
              context.push('/settings/instance/${instance.id}');
            },
          );
        }),
        ListTile(
          key: tourKeys.settingsAddInstanceKey,
          leading: const Icon(Icons.add),
          title: Text(context.l10n.settingsAddInstance),
          onTap: () {
            context.push('/settings/instance/new');
          },
        ),
      ],
    );
  }

  Widget _buildAppearanceSection(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.settingsAppearance,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.brightness_6),
          title: Text(context.l10n.settingsThemeMode),
          subtitle: Text(settings.appearance.localizedLabel(context.l10n)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            _showAppearanceDialog(context, ref, settings.appearance);
          },
        ),
        ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: Text(context.l10n.settingsColorScheme),
          subtitle: Text(settings.colorScheme.localizedLabel(context.l10n)),
          trailing: Icon(Icons.circle, color: settings.colorScheme.color),
          onTap: () {
            _showColorSchemeDialog(context, ref, settings.colorScheme);
          },
        ),
        ListTile(
          key: const ValueKey('settings_language_tile'),
          leading: const Icon(Icons.language),
          title: Text(context.l10n.settingsLanguage),
          subtitle: Text(
            settings.language.nativeName ?? context.l10n.languageSystemDefault,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            _showLanguageDialog(context, ref, settings.language);
          },
        ),
        ListTile(
          leading: const Icon(Icons.home_outlined),
          title: Text(context.l10n.settingsHomeTab),
          subtitle: Text(settings.homeTab.localizedLabel(context.l10n)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            _showHomeTabDialog(context, ref, settings.homeTab);
          },
        ),
      ],
    );
  }

  void _showAppearanceDialog(
    BuildContext context,
    WidgetRef ref,
    AppAppearance current,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.l10n.settingsSelectMode),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: AppAppearance.values.map((mode) {
                final isSelected = mode == current;
                return ListTile(
                  title: Text(mode.localizedLabel(context.l10n)),
                  leading: Icon(
                    mode == AppAppearance.light
                        ? Icons.light_mode
                        : mode == AppAppearance.dark
                        ? Icons.dark_mode
                        : Icons.brightness_auto,
                  ),
                  trailing: isSelected
                      ? const Icon(Icons.check, color: Colors.blue)
                      : null,
                  onTap: () {
                    ref.read(settingsProvider.notifier).setAppearance(mode);
                    context.pop();
                  },
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showColorSchemeDialog(
    BuildContext context,
    WidgetRef ref,
    AppColorScheme current,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.l10n.settingsSelectColor),
          content: SingleChildScrollView(
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: AppColorScheme.values.map((scheme) {
                return InkWell(
                  onTap: () {
                    ref.read(settingsProvider.notifier).setColorScheme(scheme);
                    context.pop();
                  },
                  borderRadius: BorderRadius.circular(32),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: scheme.color,
                      shape: BoxShape.circle,
                      border: current == scheme
                          ? Border.all(
                              color: Theme.of(context).colorScheme.onSurface,
                              width: 3,
                            )
                          : null,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showLanguageDialog(
    BuildContext context,
    WidgetRef ref,
    AppLanguage current,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.l10n.settingsSelectLanguage),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: AppLanguage.values.map((language) {
                final isSelected = language == current;
                return ListTile(
                  key: ValueKey('settings_language_${language.name}'),
                  title: Text(
                    language.nativeName ?? context.l10n.languageSystemDefault,
                  ),
                  leading: Icon(
                    language == AppLanguage.system
                        ? Icons.phone_android
                        : Icons.translate,
                  ),
                  trailing: isSelected
                      ? const Icon(Icons.check, color: Colors.blue)
                      : null,
                  onTap: () {
                    ref.read(settingsProvider.notifier).setLanguage(language);
                    context.pop();
                  },
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showHomeTabDialog(BuildContext context, WidgetRef ref, AppTab current) {
    final selectableTabs = AppTab.values
        .where((t) => t != AppTab.settings)
        .toList();
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.l10n.settingsSelectHomeTab),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: selectableTabs.map((tab) {
                final isSelected = tab == current;
                return ListTile(
                  title: Text(tab.localizedLabel(context.l10n)),
                  leading: Icon(tab.icon),
                  trailing: isSelected
                      ? const Icon(Icons.check, color: Colors.blue)
                      : null,
                  onTap: () {
                    ref.read(settingsProvider.notifier).setHomeTab(tab);
                    context.pop();
                  },
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  Widget _buildNotificationsSection(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifications = settings.notifications;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.settingsNotifications,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ListTile(
          leading: Icon(
            notifications.enabled
                ? Icons.notifications_active
                : Icons.notifications_none,
            color: notifications.enabled
                ? Theme.of(context).colorScheme.primary
                : null,
          ),
          title: Text(context.l10n.settingsNotificationSettings),
          subtitle: Text(
            notifications.enabled
                ? context.l10n.settingsNotificationsEnabledSubtitle
                : context.l10n.settingsNotificationsSetupSubtitle,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings/notifications'),
        ),
        ListTile(
          leading: const Icon(Icons.inbox),
          title: Text(context.l10n.settingsNotificationCenter),
          subtitle: Consumer(
            builder: (context, ref, _) {
              final unreadCount = ref.watch(unreadNotificationCountProvider);
              return Text(
                unreadCount > 0
                    ? context.l10n.settingsUnreadNotifications(unreadCount)
                    : context.l10n.settingsViewAllNotifications,
              );
            },
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/notifications'),
        ),
      ],
    );
  }

  Widget _buildSystemSection(BuildContext context, WidgetRef ref) {
    final capabilities = ref.watch(platformCapabilitiesProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.settingsSystem,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.settings_suggest_outlined),
          title: Text(context.l10n.systemManagementTitle),
          subtitle: Text(context.l10n.settingsSystemManagementSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings/system-management'),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_sync_outlined),
          title: Text(context.l10n.backupTitle),
          subtitle: Text(
            capabilities.isWeb
                ? context.l10n.settingsBackupLocalFileSubtitle
                : 'Google Drive',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings/backup'),
        ),
        ListTile(
          leading: const Icon(Icons.smart_toy_outlined),
          title: Text(context.l10n.settingsAssistant),
          subtitle: Text(context.l10n.settingsAssistantSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings/assistant'),
        ),
      ],
    );
  }

  Widget _buildAboutSection(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(updateProvider);
    final capabilities = ref.watch(platformCapabilitiesProvider);
    final updatesViaAltStore =
        !capabilities.isWeb && defaultTargetPlatform == TargetPlatform.iOS;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.settingsAbout,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.school_outlined),
          title: Text(context.l10n.settingsGettingStarted),
          subtitle: Text(context.l10n.settingsGettingStartedSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => ref.read(appTourServiceProvider).startFull(),
        ),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) {
            final version = snapshot.data?.version ?? '...';
            return ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(context.l10n.settingsVersion),
              subtitle: Text(
                updatesViaAltStore
                    ? context.l10n.settingsVersionViaAltStore(version)
                    : version,
              ),
              trailing: !capabilities.supportsAppUpdates
                  ? null
                  : updateState.status == UpdateStatus.checking
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : (updateState.status == UpdateStatus.upToDate
                        ? const Icon(
                            Icons.check_circle,
                            color: Colors.green,
                            size: 20,
                          )
                        : const Icon(Icons.refresh, size: 20)),
              onTap:
                  !capabilities.supportsAppUpdates ||
                      updateState.status == UpdateStatus.checking
                  ? null
                  : () async {
                      await ref
                          .read(updateProvider.notifier)
                          .checkForUpdate(force: true);
                      if (context.mounted &&
                          ref.read(updateProvider).status ==
                              UpdateStatus.upToDate) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(context.l10n.settingsAppUpToDate),
                          ),
                        );
                      }
                      if (context.mounted &&
                          ref.read(updateProvider).status ==
                              UpdateStatus.error) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ref
                                      .read(updateProvider)
                                      .localizedErrorMessage(context.l10n) ??
                                  context.l10n.settingsCouldNotCheckUpdates,
                            ),
                          ),
                        );
                      }
                    },
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.code),
          title: Text(context.l10n.settingsSourceCode),
          subtitle: const Text('GitHub'),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () {
            launchUrl(Uri.parse('https://github.com/lucasliet/arrmate'));
          },
        ),
      ],
    );
  }
}

class _PasteMessage extends StatelessWidget {
  final String message;
  const _PasteMessage({required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }
}
