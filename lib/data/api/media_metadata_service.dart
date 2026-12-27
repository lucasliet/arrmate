import 'package:dio/dio.dart';

import '../../core/services/logger_service.dart';
import '../../domain/models/shared/media_credits.dart';

/// Reads credits and titles from the public metadata servers behind Radarr
/// and Sonarr.
///
/// The lookup endpoints of Radarr and Sonarr return no cast or crew for a
/// title that is not in the library yet, so the preview shown before adding
/// asks the same servers they use. No API key is involved.
class MediaMetadataService {
  /// Base URL of the Radarr metadata server.
  static const radarrMetadataUrl = 'https://api.radarr.video/v1';

  /// Base URL of the Sonarr metadata server.
  static const sonarrMetadataUrl = 'https://skyhook.sonarr.tv/v1';

  final Dio _dio;

  /// Creates a [MediaMetadataService], optionally over an existing [dio].
  MediaMetadataService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ),
          );

  /// Fetches titles, cast and crew of the movie identified by [tmdbId].
  Future<MediaPreviewDetails> getMovieDetails(int tmdbId) async {
    logger.debug('[MediaMetadataService] Fetching movie details: $tmdbId');
    final response = await _dio.get<dynamic>(
      '$radarrMetadataUrl/movie/$tmdbId',
    );
    return parseMovieDetails(_asMap(response.data));
  }

  /// Fetches the cast of the series identified by [tvdbId].
  ///
  /// The Sonarr metadata server reports neither crew nor an original title.
  Future<MediaPreviewDetails> getSeriesDetails(int tvdbId) async {
    logger.debug('[MediaMetadataService] Fetching series details: $tvdbId');
    final response = await _dio.get<dynamic>(
      '$sonarrMetadataUrl/tvdb/shows/en/$tvdbId',
    );
    return parseSeriesDetails(_asMap(response.data));
  }

  /// Fetches the names of the whole cast of the series identified by [tvdbId].
  ///
  /// Unlike [getSeriesDetails] the list is not capped. A series the server
  /// does not know has no cast. [receiveTimeout] replaces the default one: the
  /// answer carries every episode, so a long series can be slow to arrive.
  Future<List<String>> getSeriesCastNames(
    int tvdbId, {
    Duration? receiveTimeout,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '$sonarrMetadataUrl/tvdb/shows/en/$tvdbId',
        options: Options(receiveTimeout: receiveTimeout),
      );
      return _maps(
        _asMap(response.data)['actors'],
      ).map((entry) => creditText(entry['name'])).nonNulls.toList();
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// Builds the details from a Radarr metadata server movie payload.
  static MediaPreviewDetails parseMovieDetails(Map<String, dynamic> json) {
    final credits = _asMap(json['Credits']);
    return MediaPreviewDetails.fromCredits(
      [
        for (final entry in _maps(credits['Cast']))
          ?_creditEntry(entry, isCast: true),
        for (final entry in _maps(credits['Crew']))
          ?_creditEntry(entry, isCast: false),
      ],
      originalTitle: creditText(json['OriginalTitle']),
      englishTitle: creditText(json['Title']),
    );
  }

  /// Builds the details from a Sonarr metadata server show payload.
  static MediaPreviewDetails parseSeriesDetails(Map<String, dynamic> json) {
    return MediaPreviewDetails.fromCredits([
      for (final entry in _maps(json['actors']))
        if (creditText(entry['name']) case final name?)
          CreditEntry(
            name: name,
            isCast: true,
            character: creditText(entry['character']),
            imageUrl: creditText(entry['image']),
          ),
    ]);
  }

  static CreditEntry? _creditEntry(
    Map<String, dynamic> entry, {
    required bool isCast,
  }) {
    final name = creditText(entry['Name']);
    if (name == null) return null;
    return CreditEntry(
      name: name,
      isCast: isCast,
      personTmdbId: positiveId(entry['TmdbId']),
      character: creditText(entry['Character']),
      department: creditText(entry['Department']),
      job: creditText(entry['Job']),
      order: (entry['Order'] as num?)?.toInt(),
      imageUrl: _headshot(entry['Images']),
    );
  }

  static String? _headshot(Object? images) {
    for (final image in _maps(images)) {
      final url = creditText(image['Url']);
      if (url != null) return tmdbThumbnail(url);
    }
    return null;
  }

  static Iterable<Map<String, dynamic>> _maps(Object? raw) => raw is List
      ? raw.whereType<Map<dynamic, dynamic>>().map(Map<String, dynamic>.from)
      : const [];

  static Map<String, dynamic> _asMap(Object? raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
}
