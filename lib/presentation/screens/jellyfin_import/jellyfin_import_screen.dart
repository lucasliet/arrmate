import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/extensions/context_extensions.dart';
import '../../../domain/models/models.dart';
import '../../adaptive/adaptive.dart';
import '../../adaptive/content_layout.dart';
import '../../providers/instances_provider.dart';
import '../../widgets/common_widgets.dart';
import 'providers/jellyfin_import_provider.dart';
import 'widgets/import_run_view.dart';
import 'widgets/import_selection_view.dart';

/// Adds the movies and series that Jellyfin has and Radarr or Sonarr lack.
class JellyfinImportScreen extends StatelessWidget {
  /// Kind of item shown first.
  final JellyfinImportType initialType;

  /// Creates the import screen.
  const JellyfinImportScreen({
    super.key,
    this.initialType = JellyfinImportType.movie,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return DefaultTabController(
      length: JellyfinImportType.values.length,
      initialIndex: initialType.index,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.jellyfinImportTitle),
          bottom: TabBar(
            tabs: [
              Tab(text: l10n.commonMovies),
              Tab(text: l10n.commonSeries),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final type in JellyfinImportType.values) _ImportTab(type),
          ],
        ),
      ),
    );
  }
}

class _ImportTab extends ConsumerStatefulWidget {
  final JellyfinImportType type;

  const _ImportTab(this.type);

  @override
  ConsumerState<_ImportTab> createState() => _ImportTabState();
}

class _ImportTabState extends ConsumerState<_ImportTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ContentConstraint(
      maxWidth: ContentLayout.maximumActivityWidth,
      padding: EdgeInsets.zero,
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final type = widget.type;
    if (ref.watch(instancesProvider.select((state) => state.isLoading))) {
      return const LoadingIndicator();
    }
    if (ref.watch(currentJellyfinInstanceProvider) == null) {
      return EmptyState(
        icon: Icons.dns_outlined,
        title: context.l10n.playbackNoJellyfin,
      );
    }
    if (ref.watch(currentInstanceProvider(type.target)) == null) {
      return EmptyState(
        icon: Icons.dns_outlined,
        title: context.l10n.jellyfinImportNoTarget(type.target.label),
      );
    }
    final run = ref.watch(
      jellyfinImportProvider(type).select((state) => state.run),
    );
    return run == null
        ? ImportSelectionView(type: type)
        : ImportRunView(type: type, run: run);
  }
}
