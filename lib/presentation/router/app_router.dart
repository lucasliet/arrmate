import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/extensions/context_extensions.dart';

import '../../domain/models/models.dart';
import '../screens/assistant/assistant_screen.dart';
import '../screens/jellyfin_import/jellyfin_import_screen.dart';
import '../screens/movies/movies_screen.dart';
import '../screens/movies/movie_details_screen.dart';
import '../screens/player/media_player_screen.dart';
import '../screens/player/playback_request.dart';
import '../screens/series/series_screen.dart';
import '../screens/series/season_route_screen.dart';
import '../screens/series/episode_route_screen.dart';
import '../screens/series/series_details_screen.dart';
import '../screens/calendar/calendar_screen.dart';
import '../screens/activity/activity_screen.dart';
import '../screens/discovery/discovery_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/settings/instance_edit_screen.dart';
import '../screens/settings/system_management_screen.dart';
import '../screens/settings/backup_screen.dart';
import '../screens/settings/logs_screen.dart';
import '../screens/settings/health_screen.dart';
import '../screens/settings/system_overview_screen.dart';
import '../screens/settings/version_history_screen.dart';
import '../screens/settings/diagnostics_screen.dart';
import '../screens/settings/quality_profiles_screen.dart';
import '../screens/settings/notification_settings_screen.dart';
import '../screens/notifications/notifications_screen.dart';
import '../widgets/app_shell.dart';
import '../widgets/log_access_banner.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();
final _shellNavigatorKey = GlobalKey<NavigatorState>();

late GoRouter appRouter;
bool _isRouterInitialized = false;

/// Whether [initializeRouter] has constructed [appRouter].
bool get isRouterInitialized => _isRouterInitialized;

/// Returns [appRouter] once initialized, or `null` before [initializeRouter].
GoRouter? get maybeAppRouter => _isRouterInitialized ? appRouter : null;

void initializeRouter(String initialLocation) {
  _isRouterInitialized = true;
  appRouter = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/notifications',
        builder: (context, state) =>
            const LogAccessBanner(child: NotificationsScreen()),
      ),
      GoRoute(
        path: '/player',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final request = state.extra;
          if (request is PlaybackRequest) {
            return LogAccessBanner(child: MediaPlayerScreen(request: request));
          }
          return Scaffold(
            appBar: AppBar(title: Text(context.l10n.playerTitle)),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(context.l10n.playerNoMediaRequested),
              ),
            ),
          );
        },
      ),
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
            path: '/movies',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: MoviesScreen()),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) {
                  final id =
                      int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                  return MovieDetailsScreen(movieId: id);
                },
              ),
            ],
          ),
          GoRoute(
            path: '/series',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SeriesScreen()),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) {
                  final id =
                      int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                  return SeriesDetailsScreen(seriesId: id);
                },
                routes: [
                  GoRoute(
                    path: 'season/:season',
                    builder: (context, state) {
                      final id =
                          int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                      final season =
                          int.tryParse(state.pathParameters['season'] ?? '') ??
                          0;
                      return SeasonRouteScreen(
                        seriesId: id,
                        seasonNumber: season,
                      );
                    },
                    routes: [
                      GoRoute(
                        path: 'episode/:episode',
                        builder: (context, state) {
                          final id =
                              int.tryParse(state.pathParameters['id'] ?? '') ??
                              0;
                          final season =
                              int.tryParse(
                                state.pathParameters['season'] ?? '',
                              ) ??
                              0;
                          final episode =
                              int.tryParse(
                                state.pathParameters['episode'] ?? '',
                              ) ??
                              0;
                          return EpisodeRouteScreen(
                            seriesId: id,
                            seasonNumber: season,
                            episodeId: episode,
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/calendar',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: CalendarScreen()),
          ),
          GoRoute(
            path: '/activity',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: ActivityScreen()),
          ),
          GoRoute(
            path: '/discover',
            builder: (context, state) => DiscoveryScreen(
              initialType: state.uri.queryParameters['type'] ?? 'movie',
            ),
          ),
          GoRoute(
            path: '/search',
            builder: (context, state) => DiscoveryScreen(
              initialType: state.uri.queryParameters['type'] ?? 'movie',
              initialQuery: state.uri.queryParameters['q'],
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SettingsScreen()),
            routes: [
              GoRoute(
                path: 'assistant',
                builder: (context, state) => const AssistantScreen(),
              ),
              GoRoute(
                path: 'system-management',
                builder: (context, state) => const SystemManagementScreen(),
              ),
              GoRoute(
                path: 'backup',
                builder: (context, state) => const BackupScreen(),
              ),
              GoRoute(
                path: 'instance/:id',
                builder: (context, state) {
                  final id = state.pathParameters['id'];
                  final extra = state.extra;
                  return InstanceEditScreen(
                    instanceId: id == 'new' ? null : id,
                    initialType: extra is InstanceType ? extra : null,
                  );
                },
              ),
              GoRoute(
                path: 'logs',
                builder: (context, state) => const LogsScreen(),
              ),
              GoRoute(
                path: 'health',
                builder: (context, state) => const HealthScreen(),
              ),
              GoRoute(
                path: 'system-overview',
                builder: (context, state) => const SystemOverviewScreen(),
              ),
              GoRoute(
                path: 'version-history',
                builder: (context, state) => const VersionHistoryScreen(),
              ),
              GoRoute(
                path: 'diagnostics',
                builder: (context, state) => const DiagnosticsScreen(),
              ),
              GoRoute(
                path: 'quality-profiles',
                builder: (context, state) => const QualityProfilesScreen(),
              ),
              GoRoute(
                path: 'jellyfin-import',
                builder: (context, state) => JellyfinImportScreen(
                  initialType:
                      JellyfinImportType.values
                          .asNameMap()[state.uri.queryParameters['type']] ??
                      JellyfinImportType.movie,
                ),
              ),
              GoRoute(
                path: 'notifications',
                builder: (context, state) => const NotificationSettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

enum AppTab {
  movies('/movies', 'Movies', Icons.movie_outlined, Icons.movie),
  series('/series', 'Series', Icons.tv_outlined, Icons.tv),
  calendar(
    '/calendar',
    'Calendar',
    Icons.calendar_today_outlined,
    Icons.calendar_today,
  ),
  activity('/activity', 'Activity', Icons.download_outlined, Icons.download),
  settings('/settings', 'Settings', Icons.settings_outlined, Icons.settings);

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const AppTab(this.path, this.label, this.icon, this.selectedIcon);

  static AppTab fromPath(String path) {
    return AppTab.values.firstWhere(
      (tab) => path.startsWith(tab.path),
      orElse: () => AppTab.movies,
    );
  }
}
