import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../domain/models/models.dart';
import '../../../adaptive/content_layout.dart';
import '../../../widgets/queue_status_indicator.dart';
import 'movie_poster.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../l10n/labels.dart';

/// A card widget displaying a movie poster and status, utilized in grid view.
class MovieCard extends ConsumerWidget {
  final Movie movie;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool isSelected;

  const MovieCard({
    super.key,
    required this.movie,
    this.onTap,
    this.onLongPress,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final isLargePoster = ContentLayout(
          constraints.maxWidth,
        ).hasLargePoster;
        return Semantics(
          selected: isSelected,
          container: true,
          child: Card(
            clipBehavior: Clip.antiAlias,
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
              side: isSelected
                  ? BorderSide(color: theme.colorScheme.primary, width: 3)
                  : BorderSide.none,
            ),
            color: isSelected
                ? theme.colorScheme.primaryContainer.withValues(alpha: 0.3)
                : null,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Stack(
                children: [
                  Positioned.fill(child: MoviePoster(movie: movie)),
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.5),
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.8),
                          ],
                          stops: const [0.0, 0.2, 0.6, 1.0],
                        ),
                      ),
                    ),
                  ),
                  _buildStatusIcons(context),
                  Positioned(
                    left: isLargePoster ? 12 : 8,
                    right: isLargePoster ? 12 : 8,
                    bottom: isLargePoster ? 12 : 8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          movie.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: isLargePoster ? 15 : 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          movie.localizedYearLabel(context.l10n),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: isLargePoster ? 12 : 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusIcons(BuildContext context) {
    return Positioned(
      top: 6,
      left: 6,
      right: 6,
      child: Row(
        children: [
          if (movie.monitored)
            const Icon(Icons.bookmark, size: 20, color: Colors.white)
          else
            Icon(
              Icons.bookmark_border,
              size: 20,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          const Spacer(),
          if (movie.isDownloaded)
            const Icon(Icons.check_circle, size: 20, color: Colors.white)
          else if (movie.monitored)
            if (movie.isWaiting)
              const Icon(Icons.access_time, size: 20, color: Colors.white)
            else
              const Icon(Icons.cancel_outlined, size: 20, color: Colors.white)
          else
            const SizedBox(),
          const SizedBox(width: 4),
          QueueStatusIndicator(movieId: movie.guid),
        ],
      ),
    );
  }
}
