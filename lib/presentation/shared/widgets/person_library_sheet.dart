import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../../domain/models/models.dart';
import '../../l10n/labels.dart';
import '../../screens/movies/providers/movies_provider.dart';
import '../../screens/movies/widgets/movie_card.dart';
import '../../screens/series/providers/series_provider.dart';
import '../../screens/series/widgets/series_card.dart';
import '../../widgets/common_widgets.dart';
import '../providers/person_library_provider.dart';
import 'media_preview_details.dart';

/// Opens the library filtered by the person of [credit].
///
/// [movieTmdbId] or [seriesTvdbId] identify the title the person was picked
/// from, which is left out of the results.
Future<void> showPersonLibrarySheet(
  BuildContext context,
  MediaCredit credit, {
  int? movieTmdbId,
  int? seriesTvdbId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PersonLibrarySheet(
      credit: credit,
      person: PersonQuery(
        name: credit.name,
        tmdbId: credit.tmdbId,
        excludedMovieTmdbId: movieTmdbId,
        excludedSeriesTvdbId: seriesTvdbId,
      ),
    ),
  );
}

/// Lists the movies and series in the library a person is credited in.
class PersonLibrarySheet extends ConsumerWidget {
  static const _gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 120,
    childAspectRatio: posterAspectRatio,
    crossAxisSpacing: gridSpacing,
    mainAxisSpacing: gridSpacing,
  );

  /// Credit the person was picked from, shown in the header.
  final MediaCredit credit;

  /// Person to look for.
  final PersonQuery person;

  /// Creates a [PersonLibrarySheet].
  const PersonLibrarySheet({
    super.key,
    required this.credit,
    required this.person,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moviesState = ref.watch(personMoviesProvider(person));
    final castState = ref.watch(seriesCastIndexProvider);
    final movies = moviesState.valueOrNull?.movies ?? const <Movie>[];
    final series = ref.watch(personSeriesProvider(person));

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.5,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          _buildHandle(context),
          _buildHeader(context),
          Expanded(
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                if (movies.isNotEmpty) ...[
                  _buildTitle(context, context.l10n.commonMovies),
                  _buildGrid(movies.length, (context, index) {
                    final movie = movies[index];
                    return MovieCard(
                      movie: movie,
                      onTap: () => _open(context, '/movies/${movie.id}'),
                    );
                  }),
                ],
                if (series.isNotEmpty) ...[
                  _buildTitle(context, context.l10n.commonSeries),
                  _buildGrid(series.length, (context, index) {
                    final item = series[index];
                    return SeriesCard(
                      series: item,
                      onTap: () => _open(context, '/series/${item.id}'),
                    );
                  }),
                ],
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    child: _buildStatus(
                      context,
                      ref,
                      moviesState,
                      castState,
                      hasResults: movies.isNotEmpty || series.isNotEmpty,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Opens a title on top of the current screen, so going back returns to
  /// where the person was picked.
  void _open(BuildContext context, String location) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push(location);
  }

  Widget _buildHandle(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      width: 32,
      height: 4,
      decoration: BoxDecoration(
        color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          CreditHeadshot(imageUrl: credit.imageUrl, width: 48),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(credit.name, style: context.textTheme.titleLarge),
                Text(
                  context.l10n.sharedPersonInLibrary,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTitle(BuildContext context, String title) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      sliver: SliverToBoxAdapter(
        child: Text(
          title,
          style: context.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(int count, NullableIndexedWidgetBuilder builder) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: _gridDelegate,
        delegate: SliverChildBuilderDelegate(builder, childCount: count),
      ),
    );
  }

  /// Reports what is still loading, what failed and, once everything was
  /// checked, that nothing was found.
  Widget _buildStatus(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<PersonMovies> movies,
    AsyncValue<SeriesCastIndex> cast, {
    required bool hasResults,
  }) {
    final l10n = context.l10n;
    final index = cast.valueOrNull;
    final isChecking = index != null && !index.isComplete;
    final failedSeries = index != null && index.isComplete ? index.failed : 0;
    final isLoading = movies.isLoading || cast.isLoading || isChecking;
    final uncheckedMovies = movies.isLoading
        ? const <int>[]
        : movies.valueOrNull?.uncheckedIds ?? const <int>[];
    final hasFailure =
        movies.hasError ||
        cast.hasError ||
        failedSeries > 0 ||
        uncheckedMovies.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (isLoading)
          LinearProgressIndicator(
            minHeight: 2,
            value: isChecking && index.total > 0
                ? ((index.castByTvdbId.length + index.failed) / index.total)
                      .clamp(0.0, 1.0)
                : null,
          ),
        if (isChecking)
          _buildNote(
            context,
            l10n.sharedPersonCheckingSeries(
              index.castByTvdbId.length + index.failed,
              index.total,
            ),
          ),
        if (!movies.isLoading && movies.hasError)
          ErrorDisplay(
            message: describeError(movies.error!, l10n),
            onRetry: () {
              ref.invalidate(moviesProvider);
              ref.invalidate(movieCreditIndexProvider);
            },
          ),
        if (!cast.isLoading && cast.hasError)
          ErrorDisplay(
            message: describeError(cast.error!, l10n),
            onRetry: () => ref.invalidate(seriesProvider),
          ),
        if (uncheckedMovies.isNotEmpty)
          _buildPartialFailure(
            context,
            l10n.sharedPersonMoviesFailed(uncheckedMovies.length),
            onRetry: () {
              for (final id in uncheckedMovies) {
                ref.invalidate(movieMetadataIdProvider(id));
              }
            },
          ),
        if (failedSeries > 0)
          _buildPartialFailure(
            context,
            l10n.sharedPersonSeriesFailed(failedSeries),
            onRetry: () => ref.invalidate(seriesCastIndexProvider),
          ),
        if (!isLoading && !hasFailure && !hasResults)
          EmptyState(
            icon: Icons.person_search_outlined,
            title: l10n.discoveryNoResultsFound,
            subtitle: l10n.sharedPersonNoTitles(person.name),
          ),
        if (index != null && !index.isSupported && index.total > 0)
          _buildNote(context, l10n.sharedPersonSeriesUnsupported),
      ],
    );
  }

  Widget _buildPartialFailure(
    BuildContext context,
    String text, {
    required VoidCallback onRetry,
  }) {
    return Column(
      children: [
        _buildNote(context, text),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: Text(context.l10n.commonRetry),
        ),
      ],
    );
  }

  Widget _buildNote(BuildContext context, String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: context.textTheme.bodySmall?.copyWith(
        color: context.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
