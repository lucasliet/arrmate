import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'logger_service.dart';

/// Cast of one series as kept on the device.
class StoredSeriesCast {
  /// When the cast was fetched.
  final DateTime fetchedAt;

  /// Name keys of the cast.
  final Set<String> names;

  /// Creates a [StoredSeriesCast].
  const StoredSeriesCast({required this.fetchedAt, required this.names});
}

/// Keeps the cast of the library series on the device.
///
/// Sonarr does not expose who acts in a series and the metadata server only
/// answers one series at a time, so asking again for every lookup would mean
/// one request per series in the library.
class SeriesCastStore {
  static const _key = 'series_cast_cache';

  /// How long a fetched cast is trusted.
  static const maxAge = Duration(days: 30);

  final Future<SharedPreferences> Function() _preferencesLoader;

  /// Creates a store backed by shared preferences.
  SeriesCastStore({Future<SharedPreferences> Function()? preferencesLoader})
    : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  /// Loads the casts that are still fresh, by TVDB id.
  Future<Map<int, StoredSeriesCast>> load() async {
    try {
      final encoded = (await _preferencesLoader()).getString(_key);
      if (encoded == null) return {};
      final oldest = DateTime.now().subtract(maxAge);
      final casts = <int, StoredSeriesCast>{};
      for (final MapEntry(:key, :value)
          in (jsonDecode(encoded) as Map<String, dynamic>).entries) {
        final entry = value as Map<String, dynamic>;
        final fetchedAt = DateTime.fromMillisecondsSinceEpoch(
          entry['t'] as int,
        );
        if (fetchedAt.isBefore(oldest)) continue;
        casts[int.parse(key)] = StoredSeriesCast(
          fetchedAt: fetchedAt,
          names: (entry['n'] as List).cast<String>().toSet(),
        );
      }
      return casts;
    } catch (error, stackTrace) {
      logger.warning(
        '[SeriesCastStore] Stored casts are unavailable, starting over',
        error,
        stackTrace,
      );
      return {};
    }
  }

  /// Replaces the stored casts with [casts].
  Future<void> save(Map<int, StoredSeriesCast> casts) async {
    try {
      final encoded = jsonEncode({
        for (final MapEntry(:key, :value) in casts.entries)
          '$key': {
            't': value.fetchedAt.millisecondsSinceEpoch,
            'n': value.names.toList(),
          },
      });
      await (await _preferencesLoader()).setString(_key, encoded);
    } catch (error, stackTrace) {
      logger.warning(
        '[SeriesCastStore] Failed to save the casts',
        error,
        stackTrace,
      );
    }
  }
}
