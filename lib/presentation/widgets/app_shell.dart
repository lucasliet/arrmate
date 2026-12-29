import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../adaptive/content_layout.dart';
import '../adaptive/window_class.dart';
import '../providers/library_instance_reset.dart';
import '../router/app_router.dart';
import '../tour/app_tour_keys.dart';
import 'log_access_banner.dart';
import 'notification_icon_button.dart';
import 'offline_status_banner.dart';
import '../../core/extensions/context_extensions.dart';
import '../l10n/labels.dart';

/// Main shell widget containing the app scaffold and navigation bar.
class AppShell extends ConsumerWidget {
  final Widget child;

  const AppShell({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tourKeys = ref.watch(appTourKeysProvider);
    ref.watch(libraryInstanceResetProvider);
    // The shell fills the window, so the window width is the rail/bar
    // breakpoint. Measuring it with a LayoutBuilder would rebuild this
    // navigator during performLayout. Route changes then reactivate page
    // tooltips in that phase, and the tooltip overlay mutates a layout
    // builder that is not a descendant of the shell.
    final windowClass = WindowClass.fromWidth(MediaQuery.sizeOf(context).width);
    // The displayed location, not `matchedLocation`: a page pushed over a
    // tab keeps the shell matched to that tab.
    final displayedLocation = GoRouterState.of(context).uri.path;
    final selectedIndex = _calculateSelectedIndex(context);
    final showRailNotifications = !AppTab.values.any(
      (tab) => tab.path == displayedLocation,
    );
    final content = LogAccessBanner(
      child: Column(
        children: [
          const OfflineStatusBanner(),
          Expanded(child: child),
        ],
      ),
    );

    return Scaffold(
      // Keep the page at the same child position across navigation changes.
      body: Row(
        children: [
          if (windowClass.hasNavigationRail)
            NavigationRail(
              key: tourKeys.navBarKey,
              backgroundColor: Theme.of(
                context,
              ).colorScheme.surfaceContainerLow,
              extended: windowClass.hasExtendedNavigation,
              scrollable: true,
              leading: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/images/icon_mark.png',
                      width: 24,
                      height: 24,
                    ),
                    if (windowClass.hasExtendedNavigation) ...[
                      const SizedBox(width: 12),
                      Text(
                        'ARRMATE',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              selectedIndex: selectedIndex,
              trailing: showRailNotifications
                  ? const NotificationIconButton(showTooltip: false)
                  : null,
              trailingAtBottom: true,
              onDestinationSelected: (index) => _onItemTapped(context, index),
              destinations: AppTab.values
                  .map(
                    (tab) => NavigationRailDestination(
                      icon: Icon(tab.icon),
                      selectedIcon: Icon(tab.selectedIcon),
                      label: Text(tab.localizedLabel(context.l10n)),
                    ),
                  )
                  .toList(),
            )
          else
            const SizedBox.shrink(),
          if (windowClass.hasNavigationRail)
            const VerticalDivider(width: 1)
          else
            const SizedBox.shrink(),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: ContentLayout.maximumContentWidth,
                ),
                child: content,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: windowClass == WindowClass.compact
          ? _CompactNavigationBar(
              key: tourKeys.navBarKey,
              selectedIndex: selectedIndex,
              onSelected: (index) => _onItemTapped(context, index),
            )
          : null,
    );
  }

  int _calculateSelectedIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    return AppTab.fromPath(location).index;
  }

  void _onItemTapped(BuildContext context, int index) {
    final tab = AppTab.values[index];
    context.go(tab.path);
  }
}

/// Material 3 bar whose labels stay on one line on a 360px-wide phone.
class _CompactNavigationBar extends StatelessWidget {
  const _CompactNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width <= 400;
    final colorScheme = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(
      fontSize: compact ? 10 : 12,
      height: 1.1,
      overflow: TextOverflow.ellipsis,
    );
    return NavigationBarTheme(
      data: NavigationBarTheme.of(context).copyWith(
        labelTextStyle: WidgetStatePropertyAll(labelStyle),
        labelPadding: compact ? EdgeInsets.zero : null,
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        labelPadding: compact ? EdgeInsets.zero : null,
        onDestinationSelected: onSelected,
        destinations: [
          for (final tab in AppTab.values)
            NavigationDestination(
              icon: Icon(tab.icon),
              selectedIcon: Icon(tab.selectedIcon, color: colorScheme.primary),
              label: tab.localizedLabel(context.l10n),
            ),
        ],
      ),
    );
  }
}
