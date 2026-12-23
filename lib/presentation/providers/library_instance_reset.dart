import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/movies/providers/movie_lookup_provider.dart';
import '../screens/movies/providers/movies_provider.dart';
import '../screens/series/providers/series_lookup_provider.dart';
import '../screens/series/providers/series_provider.dart';
import 'instances_provider.dart';

/// Clears library search and discovery results when the active instance changes.
///
/// Watched from the app shell so the reset happens even when the library
/// screen that owns the text field is not the current route.
final libraryInstanceResetProvider = Provider<void>((ref) {
  ref.listen(currentRadarrInstanceProvider.select((instance) => instance?.id), (
    previous,
    next,
  ) {
    if (previous == null || previous == next) return;
    ref.read(movieSearchProvider.notifier).update('');
    ref.read(movieLookupProvider.notifier).reset();
  });
  ref.listen(currentSonarrInstanceProvider.select((instance) => instance?.id), (
    previous,
    next,
  ) {
    if (previous == null || previous == next) return;
    ref.read(seriesSearchProvider.notifier).update('');
    ref.read(seriesLookupProvider.notifier).reset();
  });
});
