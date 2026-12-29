import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/extensions/context_extensions.dart';
import '../../../domain/models/models.dart';

enum _AddAction { search, import }

/// Opens the library's add flow, offering import only when Jellyfin exists.
Future<void> showMediaAddMenu(
  BuildContext context, {
  required JellyfinImportType type,
  required bool hasJellyfin,
}) async {
  final searchRoute = '/discover?type=${type.name}';
  if (!hasJellyfin) {
    context.push(searchRoute);
    return;
  }

  final action = await showModalBottomSheet<_AddAction>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final l10n = sheetContext.l10n;
      final isMovie = type == JellyfinImportType.movie;
      return SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                isMovie ? l10n.moviesAddMovieButton : l10n.seriesAddSeries,
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.search),
              title: Text(
                isMovie ? l10n.mediaAddSearchMovie : l10n.mediaAddSearchSeries,
              ),
              subtitle: Text(l10n.discoverySearchPrompt),
              onTap: () => Navigator.pop(sheetContext, _AddAction.search),
            ),
            ListTile(
              leading: const Icon(Icons.library_add_outlined),
              title: Text(l10n.jellyfinImportTitle),
              subtitle: Text(
                isMovie ? l10n.mediaAddImportMovies : l10n.mediaAddImportSeries,
              ),
              onTap: () => Navigator.pop(sheetContext, _AddAction.import),
            ),
          ],
        ),
      );
    },
  );
  if (!context.mounted || action == null) return;
  context.push(
    action == _AddAction.search
        ? searchRoute
        : '/settings/jellyfin-import?type=${type.name}',
  );
}
