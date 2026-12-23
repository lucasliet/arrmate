import 'package:equatable/equatable.dart';

import 'media_credits.dart';

/// Represents an alternative title for a media item.
class MediaAlternateTitle extends Equatable {
  final String title;
  final int? seasonNumber;

  /// Radarr's id of the movie metadata row, the key its credits are stored by.
  final int? movieMetadataId;

  const MediaAlternateTitle({
    required this.title,
    this.seasonNumber,
    this.movieMetadataId,
  });

  factory MediaAlternateTitle.fromJson(Map<String, dynamic> json) {
    return MediaAlternateTitle(
      title: json['title'] as String,
      seasonNumber: json['seasonNumber'] as int?,
      movieMetadataId: positiveId(json['movieMetadataId']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      if (seasonNumber != null) 'seasonNumber': seasonNumber,
    };
  }

  @override
  List<Object?> get props => [title, seasonNumber, movieMetadataId];
}
