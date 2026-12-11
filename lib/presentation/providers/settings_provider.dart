import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../router/app_router.dart';
import '../../domain/models/settings/notification_settings.dart';
import '../../domain/models/movie/movie_sort.dart';
import '../../domain/models/series/series_sort.dart';
import '../../core/services/ntfy_service.dart';
import '../../core/services/logger_service.dart';
import '../../core/l10n/app_locale.dart';
import 'notifications_provider.dart';

/// SharedPreferences key holding the interface language chosen by the user.
const String appLocalePreferenceKey = 'app_locale';

/// The interface language persisted before the app started.
///
/// Overridden in `main.dart` with the value read synchronously from
/// SharedPreferences so the first frame already uses the right language.
final initialLanguageProvider = Provider<AppLanguage>(
  (ref) => AppLanguage.system,
);

/// Provider for managing application settings (theme, layout, notifications).
final settingsProvider = NotifierProvider<SettingsNotifier, SettingsState>(() {
  return SettingsNotifier();
});

/// Defines the layout mode for lists (Grid or List).
enum ViewMode {
  grid,
  list;

  /// Returns the display label for the view mode.
  String get label {
    switch (this) {
      case ViewMode.grid:
        return 'Grid';
      case ViewMode.list:
        return 'List';
    }
  }
}

/// State for [SettingsNotifier].
class SettingsState {
  /// The current color scheme.
  final AppColorScheme colorScheme;

  /// The current appearance setting (light/dark/system).
  final AppAppearance appearance;

  /// The preference for item display in lists (Grid/List).
  final ViewMode viewMode;

  /// The current notification settings.
  final NotificationSettings notifications;

  /// The persisted movie sort/filter options.
  final MovieSort movieSort;

  /// The persisted series sort/filter options.
  final SeriesSort seriesSort;

  /// The tab to show when the app starts.
  final AppTab homeTab;

  /// Minimum number of days a torrent must have seeded before Purge deletes it
  /// without a confirmation prompt. Defaults to 20.
  final int minimumSeedingDays;

  /// The interface language; [AppLanguage.system] follows the device.
  final AppLanguage language;

  const SettingsState({
    this.colorScheme = AppColorScheme.blue,
    this.appearance = AppAppearance.system,
    this.viewMode = ViewMode.grid,
    this.notifications = const NotificationSettings(),
    this.movieSort = const MovieSort(),
    this.seriesSort = const SeriesSort(),
    this.homeTab = AppTab.movies,
    this.minimumSeedingDays = 20,
    this.language = AppLanguage.system,
  });

  SettingsState copyWith({
    AppColorScheme? colorScheme,
    AppAppearance? appearance,
    ViewMode? viewMode,
    NotificationSettings? notifications,
    MovieSort? movieSort,
    SeriesSort? seriesSort,
    AppTab? homeTab,
    int? minimumSeedingDays,
    AppLanguage? language,
  }) {
    return SettingsState(
      colorScheme: colorScheme ?? this.colorScheme,
      appearance: appearance ?? this.appearance,
      viewMode: viewMode ?? this.viewMode,
      notifications: notifications ?? this.notifications,
      movieSort: movieSort ?? this.movieSort,
      seriesSort: seriesSort ?? this.seriesSort,
      homeTab: homeTab ?? this.homeTab,
      minimumSeedingDays: minimumSeedingDays ?? this.minimumSeedingDays,
      language: language ?? this.language,
    );
  }
}

/// Manages user settings and persists them to SharedPreferences.
class SettingsNotifier extends Notifier<SettingsState> {
  static const _colorSchemeKey = 'color_scheme';
  static const _appearanceKey = 'appearance';
  static const viewModeKey = 'view_mode';
  static const _notificationsKey = 'notification_settings';
  static const _homeTabKey = 'home_tab';
  static const _movieSortKey = 'movie_sort';
  static const _seriesSortKey = 'series_sort';
  static const _minimumSeedingDaysKey = 'minimum_seeding_days';

  /// Highest value accepted for the minimum seeding days threshold.
  static const maxMinimumSeedingDays = 60;

  @override
  SettingsState build() {
    _loadSettings();
    return SettingsState(language: ref.read(initialLanguageProvider));
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();

    final colorSchemeName = prefs.getString(_colorSchemeKey);
    final appearanceName = prefs.getString(_appearanceKey);
    final viewModeName = prefs.getString(viewModeKey);
    final notificationsJson = prefs.getString(_notificationsKey);
    final homeTabName = prefs.getString(_homeTabKey);
    final movieSortJson = prefs.getString(_movieSortKey);
    final seriesSortJson = prefs.getString(_seriesSortKey);
    final minimumSeedingDays = prefs.getInt(_minimumSeedingDaysKey);
    final language = AppLanguage.fromStorage(
      prefs.getString(appLocalePreferenceKey),
    );

    final notifications = _parseNotificationSettings(notificationsJson);
    final movieSort = _parseMovieSort(movieSortJson);
    final seriesSort = _parseSeriesSort(seriesSortJson);

    state = state.copyWith(
      colorScheme: colorSchemeName != null
          ? AppColorScheme.values.firstWhere(
              (e) => e.name == colorSchemeName,
              orElse: () => AppColorScheme.blue,
            )
          : null,
      appearance: appearanceName != null
          ? AppAppearance.values.firstWhere(
              (e) => e.name == appearanceName,
              orElse: () => AppAppearance.system,
            )
          : null,
      viewMode: viewModeName != null
          ? ViewMode.values.firstWhere(
              (e) => e.name == viewModeName,
              orElse: () => ViewMode.grid,
            )
          : ViewMode.grid,
      notifications: notifications,
      homeTab: homeTabName != null
          ? AppTab.values.firstWhere(
              (e) => e.name == homeTabName,
              orElse: () => AppTab.movies,
            )
          : AppTab.movies,
      movieSort: movieSort,
      seriesSort: seriesSort,
      minimumSeedingDays: minimumSeedingDays,
      language: language,
    );

    if (notifications.enabled && notifications.ntfyTopic != null) {
      final ntfyService = ref.read(ntfyServiceProvider);
      final topic = notifications.ntfyTopic!;
      try {
        logger.info('[SettingsNotifier] Fetching missed notifications');
        await ntfyService.fetchMissedNotifications(topic);
      } catch (e, stack) {
        logger.error(
          '[SettingsNotifier] Failed to fetch missed notifications',
          e,
          stack,
        );
      }
      try {
        logger.info('[SettingsNotifier] Connecting to ntfy on startup');
        await ntfyService.connect(topic);
      } catch (e, stack) {
        logger.error(
          '[SettingsNotifier] Failed to connect to ntfy on startup',
          e,
          stack,
        );
      }
    }
  }

  NotificationSettings _parseNotificationSettings(String? jsonString) {
    if (jsonString == null) return const NotificationSettings();
    try {
      final Map<String, dynamic> data = jsonDecode(jsonString);
      return NotificationSettings.fromJson(data);
    } catch (e, stack) {
      logger.error(
        '[SettingsNotifier] Error parsing notification settings',
        e,
        stack,
      );
      return const NotificationSettings();
    }
  }

  MovieSort _parseMovieSort(String? jsonString) {
    if (jsonString == null) return const MovieSort();
    try {
      final Map<String, dynamic> data = jsonDecode(jsonString);
      return MovieSort.fromJson(data);
    } catch (e, stack) {
      logger.error('[SettingsNotifier] Error parsing movie sort', e, stack);
      return const MovieSort();
    }
  }

  SeriesSort _parseSeriesSort(String? jsonString) {
    if (jsonString == null) return const SeriesSort();
    try {
      final Map<String, dynamic> data = jsonDecode(jsonString);
      return SeriesSort.fromJson(data);
    } catch (e, stack) {
      logger.error('[SettingsNotifier] Error parsing series sort', e, stack);
      return const SeriesSort();
    }
  }

  /// Sets and persists the app color scheme.
  Future<void> setColorScheme(AppColorScheme scheme) async {
    state = state.copyWith(colorScheme: scheme);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_colorSchemeKey, scheme.name);
  }

  /// Sets and persists the app appearance (Light, Dark, System).
  Future<void> setAppearance(AppAppearance appearance) async {
    state = state.copyWith(appearance: appearance);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_appearanceKey, appearance.name);
  }

  /// Sets and persists the list view mode (Grid, List).
  Future<void> setViewMode(ViewMode mode) async {
    state = state.copyWith(viewMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(viewModeKey, mode.name);
  }

  /// Sets and persists the home tab preference.
  Future<void> setHomeTab(AppTab tab) async {
    state = state.copyWith(homeTab: tab);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_homeTabKey, tab.name);
  }

  /// Sets and persists movie sort options.
  Future<void> setMovieSort(MovieSort sort) async {
    state = state.copyWith(movieSort: sort);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_movieSortKey, jsonEncode(sort.toJson()));
  }

  /// Sets and persists series sort options.
  Future<void> setSeriesSort(SeriesSort sort) async {
    state = state.copyWith(seriesSort: sort);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seriesSortKey, jsonEncode(sort.toJson()));
  }

  /// Sets and persists the minimum seeding days threshold used by Purge to
  /// decide whether to warn before deleting still-seeding torrents.
  ///
  /// [days] is clamped to 0..[maxMinimumSeedingDays]; 0 turns the warning off.
  Future<void> setMinimumSeedingDays(int days) async {
    final clamped = days.clamp(0, maxMinimumSeedingDays);
    state = state.copyWith(minimumSeedingDays: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_minimumSeedingDaysKey, clamped);
  }

  /// Sets and persists the interface language.
  Future<void> setLanguage(AppLanguage language) async {
    logger.info('[SettingsNotifier] Setting language: ${language.name}');
    state = state.copyWith(language: language);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(appLocalePreferenceKey, language.storageValue);
  }

  /// Clears every persisted application preference and restores the defaults.
  ///
  /// Only resets app-level settings; configured instances are preserved and
  /// must be removed individually from the instance manager.
  Future<void> resetSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_colorSchemeKey);
    await prefs.remove(_appearanceKey);
    await prefs.remove(viewModeKey);
    await prefs.remove(_notificationsKey);
    await prefs.remove(_homeTabKey);
    await prefs.remove(_movieSortKey);
    await prefs.remove(_seriesSortKey);
    await prefs.remove(_minimumSeedingDaysKey);
    await prefs.remove(appLocalePreferenceKey);
    state = const SettingsState();
  }

  /// Updates notification settings and manages the ntfy connection.
  ///
  /// With in-app notifications, there's no background polling.
  /// Notifications are received via SSE when the app is open.
  Future<void> updateNotifications(NotificationSettings notifications) async {
    state = state.copyWith(notifications: notifications);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _notificationsKey,
      jsonEncode(notifications.toJson()),
    );

    final ntfyService = ref.read(ntfyServiceProvider);

    if (notifications.enabled && notifications.ntfyTopic != null) {
      logger.info('[SettingsNotifier] Enabling ntfy notifications');
      final topic = notifications.ntfyTopic!;
      try {
        await ntfyService.fetchMissedNotifications(topic);
      } catch (e, stack) {
        logger.error(
          '[SettingsNotifier] Failed to fetch missed notifications',
          e,
          stack,
        );
      }
      await ntfyService.connect(topic);
    } else {
      logger.info('[SettingsNotifier] Disabling ntfy notifications');
      await ntfyService.disconnect();
    }
  }

  /// Generates a random topic for ntfy and enables notifications.
  Future<void> generateNtfyTopic() async {
    final topic = NtfyService.generateTopic();
    final updated = state.notifications.copyWith(
      ntfyTopic: topic,
      enabled: true,
    );
    await updateNotifications(updated);
  }
}
