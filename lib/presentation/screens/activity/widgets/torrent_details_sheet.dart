import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/semantics_identifiers.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/torrent_deletion_rules.dart';
import '../../../../domain/models/models.dart';
import '../../../providers/data_providers.dart';
import '../../../providers/instances_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../shared/widgets/seeding_warning_dialog.dart';
import '../providers/qbittorrent_provider.dart';
import '../providers/torrent_file_providers.dart';
import '../qbittorrent/change_location_sheet.dart';
import '../qbittorrent/torrent_files_sheet.dart';
import '../qbittorrent/torrent_peers_sheet.dart';
import '../qbittorrent/torrent_trackers_sheet.dart';
import 'torrent_import_target_sheet.dart';
import '../../../l10n/labels.dart';

class TorrentDetailsSheet extends ConsumerWidget {
  /// Torrent shown when the live list does not yet contain this hash.
  final Torrent torrent;

  /// Relation between this torrent and the media library, when known.
  final TorrentLink? link;

  /// Whether the shortcut to the linked movie/series is offered.
  ///
  /// Set to `false` when the sheet is opened from a library details screen: the
  /// user is already on the media the button would navigate to.
  final bool showOpenInLibrary;

  /// Called after the server accepted a pause (`true`) or a resume (`false`).
  ///
  /// The torrents tab follows the change through
  /// [qbittorrentTorrentsProvider]; a caller listing torrents from another
  /// source uses this to reload it.
  final ValueChanged<bool>? onPausedChanged;

  const TorrentDetailsSheet({
    super.key,
    required this.torrent,
    this.link,
    this.showOpenInLibrary = true,
    this.onPausedChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listed = ref.watch(qbittorrentTorrentsProvider).asData?.value;
    final current =
        listed
            ?.where(
              (item) => item.hash.toLowerCase() == torrent.hash.toLowerCase(),
            )
            .firstOrNull ??
        torrent;
    return Semantics(
      identifier: SemanticsIdentifiers.torrentDetailsSheet,
      container: true,
      child: _TorrentDetailsBody(
        torrent: current,
        link: link,
        showOpenInLibrary: showOpenInLibrary,
        onPausedChanged: onPausedChanged,
      ),
    );
  }
}

class _TorrentDetailsBody extends ConsumerWidget {
  final Torrent torrent;
  final TorrentLink? link;
  final bool showOpenInLibrary;
  final ValueChanged<bool>? onPausedChanged;

  const _TorrentDetailsBody({
    required this.torrent,
    this.link,
    this.showOpenInLibrary = true,
    this.onPausedChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: context.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              // Drag handle
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.4,
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Header
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _buildStatusBadge(context),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      softWrapReleaseName(torrent.name),
                      style: context.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),

              const Divider(),

              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.only(
                    bottom: 24,
                    left: 16,
                    right: 16,
                    top: 8,
                  ),
                  children: [
                    // Progress Section
                    _buildSectionTitle(
                      context,
                      context.l10n.torrentSectionProgress,
                    ),
                    const SizedBox(height: 8),

                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: torrent.progress,
                        minHeight: 8,
                        backgroundColor: context.colorScheme.surfaceDim,
                        valueColor: AlwaysStoppedAnimation(
                          _getStatusColor(context),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          context.l10n.torrentPercentCompleted(
                            formatPercentage(torrent.progress * 100),
                          ),
                          style: context.textTheme.bodyMedium,
                        ),
                        Text(
                          torrent.eta > 0 && torrent.eta < 8640000
                              ? context.l10n.torrentEta(
                                  formatRuntime(torrent.eta ~/ 60),
                                )
                              : context.l10n.torrentEta('∞'),
                          style: context.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Stats Grid
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth / 2 - 8;
                        return Wrap(
                          spacing: 16,
                          runSpacing: 16,
                          children: [
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatTotalSize,
                              formatBytes(torrent.size),
                              width: width,
                            ),
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatDownloaded,
                              formatBytes(torrent.downloaded),
                              width: width,
                            ),
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatUploaded,
                              formatBytes(torrent.uploaded),
                              width: width,
                            ),
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatRatio,
                              torrent.ratio.toStringAsFixed(2),
                              width: width,
                            ),
                            if (torrent.status.isActive) ...[
                              _buildStatItem(
                                context,
                                context.l10n.torrentStatDlSpeed,
                                '${formatBytes(torrent.dlspeed)}/s',
                                width: width,
                                color: Colors.blue,
                              ),
                              _buildStatItem(
                                context,
                                context.l10n.torrentStatUlSpeed,
                                '${formatBytes(torrent.upspeed)}/s',
                                width: width,
                                color: Colors.green,
                              ),
                            ],
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatSeeds,
                              context.l10n.torrentConnectedCount(
                                torrent.numSeeds,
                              ),
                              width: width,
                              onTap: () => _showPeersSheet(context),
                            ),
                            _buildStatItem(
                              context,
                              context.l10n.torrentStatLeechers,
                              context.l10n.torrentConnectedCount(
                                torrent.numLeechs,
                              ),
                              width: width,
                              onTap: () => _showPeersSheet(context),
                            ),
                            if (torrent.hasSeedingTime)
                              _buildStatItem(
                                context,
                                context.l10n.torrentStatSeedTime,
                                formatDurationSeconds(torrent.seedingTime),
                                width: width,
                                key: const ValueKey('torrent-seed-time-stat'),
                              ),
                          ],
                        );
                      },
                    ),

                    const SizedBox(height: 24),

                    // Info Section
                    _buildSectionTitle(
                      context,
                      context.l10n.torrentSectionInformation,
                    ),
                    const SizedBox(height: 8),
                    _buildInfoRow(
                      context,
                      context.l10n.torrentInfoAddedOn,
                      _formatDate(torrent.addedOn),
                    ),
                    _buildInfoRow(
                      context,
                      context.l10n.torrentInfoCategory,
                      torrent.category?.isNotEmpty == true
                          ? torrent.category!
                          : context.l10n.labelNone,
                    ),
                    _buildInfoRow(
                      context,
                      context.l10n.torrentInfoSavePath,
                      torrent.savePath,
                    ),
                    _buildTagsRow(context),
                    _buildInfoRow(
                      context,
                      context.l10n.torrentInfoHash,
                      torrent.hash,
                    ),

                    if (link != null &&
                        link!.status != TorrentLinkStatus.unknown) ...[
                      const SizedBox(height: 24),
                      _buildSectionTitle(
                        context,
                        context.l10n.torrentSectionMediaLibrary,
                      ),
                      const SizedBox(height: 8),
                      _buildLibrarySection(context, ref),
                    ],

                    const SizedBox(height: 32),

                    // Actions
                    _buildSectionTitle(
                      context,
                      context.l10n.torrentSectionActions,
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        Expanded(
                          child: torrent.status.isPaused
                              ? FilledButton.icon(
                                  onPressed: () => _runTorrentAction(
                                    context,
                                    () => _setPaused(ref, paused: false),
                                  ),
                                  icon: const Icon(Icons.play_arrow),
                                  label: Text(context.l10n.torrentResume),
                                )
                              : FilledButton.icon(
                                  onPressed: () => _runTorrentAction(
                                    context,
                                    () => _setPaused(ref, paused: true),
                                  ),
                                  icon: const Icon(Icons.pause),
                                  label: Text(context.l10n.torrentPause),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.orange,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _runTorrentAction(
                              context,
                              () => ref
                                  .read(qbittorrentTorrentsProvider.notifier)
                                  .recheckTorrents([torrent.hash]),
                            ),
                            icon: const Icon(Icons.sync),
                            label: Text(context.l10n.torrentRecheck),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (_) =>
                                    TorrentFilesSheet(torrent: torrent),
                              );
                            },
                            icon: const Icon(Icons.folder_open),
                            label: Text(context.l10n.torrentFiles),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (_) =>
                                    ChangeLocationSheet(torrent: torrent),
                              );
                            },
                            icon: const Icon(Icons.drive_file_move_outline),
                            label: Text(context.l10n.torrentMove),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const ValueKey('torrent-trackers-button'),
                        onPressed: () => _showTrackersSheet(context),
                        icon: const Icon(Icons.podcasts_outlined),
                        label: Text(context.l10n.torrentTrackers),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('torrent-copy-magnet-button'),
                            onPressed: torrent.magnetUri.isEmpty
                                ? null
                                : () => _copyMagnetLink(context),
                            icon: const Icon(Icons.link),
                            label: Text(context.l10n.torrentCopyMagnet),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('torrent-export-file-button'),
                            // The client has no .torrent file to hand over
                            // until it holds the metadata.
                            onPressed: torrent.lacksMetadata
                                ? null
                                : () => _exportTorrentFile(context, ref),
                            icon: const Icon(Icons.file_download_outlined),
                            label: Text(context.l10n.torrentExportFile),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (torrent.isComplete)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.tonalIcon(
                            onPressed: () => _showImportTargetSheet(context),
                            icon: const Icon(Icons.download_done),
                            label: Text(context.l10n.torrentImportToLibrary),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton.icon(
                        onPressed: () => _confirmDelete(context, ref),
                        icon: const Icon(Icons.delete),
                        label: Text(context.l10n.torrentRemoveTorrent),
                        style: TextButton.styleFrom(
                          foregroundColor: context.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showImportTargetSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TorrentImportTargetSheet(torrent: torrent),
    );
  }

  void _showTrackersSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TorrentTrackersSheet(torrent: torrent),
    );
  }

  void _showPeersSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TorrentPeersSheet(torrent: torrent),
    );
  }

  /// Copies the magnet link to the clipboard and closes the sheet, so the
  /// confirmation is not hidden behind it.
  Future<void> _copyMagnetLink(BuildContext context) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: torrent.magnetUri));
    // A sheet dismissed meanwhile must not pop the route underneath it.
    if (context.mounted && navigator.canPop()) navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(l10n.torrentMagnetCopied)));
  }

  /// Downloads the `.torrent` file from the client and saves it through the
  /// platform save dialog.
  ///
  /// The sheet stays open when the dialog is dismissed or the export fails.
  Future<void> _exportTorrentFile(BuildContext context, WidgetRef ref) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final service = ref.read(qbittorrentServiceProvider);
    final exporter = ref.read(torrentFileExportServiceProvider);
    if (service == null) return;
    try {
      final bytes = await service.exportTorrent(torrent.hash);
      // Dismissing the sheet while the server answers cancels the export.
      if (!context.mounted) return;
      final fileName = await exporter.saveTorrentFile(torrent.name, bytes);
      if (fileName == null) return;
      // A sheet dismissed meanwhile must not pop the route underneath it.
      if (context.mounted && navigator.canPop()) navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.torrentFileExported)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.torrentActionFailed(describeError(e, l10n))),
        ),
      );
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final minimumSeedingDays = ref.read(settingsProvider).minimumSeedingDays;
    final needsWarning = singleTorrentNeedsSeedingWarning(
      torrent,
      minimumSeedingDays: minimumSeedingDays,
    );

    if (needsWarning) {
      final confirmed = await showSingleTorrentSeedingWarning(
        context: context,
        torrent: torrent,
        minimumSeedingDays: minimumSeedingDays,
      );
      if (confirmed != true) return;
    }

    if (!context.mounted) return;
    _showRemoveDialog(context, ref);
  }

  void _showRemoveDialog(BuildContext context, WidgetRef ref) {
    bool deleteFiles = false;
    final outerContext = context;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return Semantics(
            identifier: SemanticsIdentifiers.torrentRemoveDialog,
            container: true,
            child: AlertDialog(
              title: Text(context.l10n.torrentRemoveTitle),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.torrentRemoveConfirm(torrent.name)),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    title: Text(context.l10n.torrentAlsoDeleteFiles),
                    contentPadding: EdgeInsets.zero,
                    value: deleteFiles,
                    onChanged: (val) =>
                        setState(() => deleteFiles = val ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.l10n.commonCancel),
                ),
                FilledButton(
                  onPressed: () async {
                    final dialogNavigator = Navigator.of(context);
                    final sheetNavigator = Navigator.of(outerContext);

                    try {
                      await ref
                          .read(qbittorrentTorrentsProvider.notifier)
                          .deleteTorrents([
                            torrent.hash,
                          ], deleteFiles: deleteFiles);

                      if (dialogNavigator.canPop()) {
                        dialogNavigator.pop();
                      }
                      if (sheetNavigator.canPop()) {
                        sheetNavigator.pop();
                      }
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              context.l10n.torrentRemoveFailed(
                                describeError(e, context.l10n),
                              ),
                            ),
                            backgroundColor: context.colorScheme.error,
                          ),
                        );
                        Navigator.pop(context);
                      }
                    }
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: context.colorScheme.error,
                  ),
                  child: Text(context.l10n.torrentRemove),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Describes how the torrent relates to the Radarr/Sonarr library and, when
  /// the media is still in the catalog, offers a shortcut to it.
  Widget _buildLibrarySection(BuildContext context, WidgetRef ref) {
    final status = link!.status;
    final color = status.color(context.colorScheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: status.isCritical
                ? context.colorScheme.errorContainer
                : color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(status.icon, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status.localizedLabel(context.l10n),
                      style: context.textTheme.titleSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      status.localizedDescription(context.l10n),
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (link!.isCrossSeed) ...[
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.content_copy,
                            size: 14,
                            color: context.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              context.l10n.torrentCrossSeedExplanation,
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (link!.mediaTitle != null)
          _buildInfoRow(
            context,
            context.l10n.torrentInfoMedia,
            link!.localizedDisplayLabel(context.l10n),
          ),
        if (link!.instanceLabel != null)
          _buildInfoRow(
            context,
            context.l10n.torrentInfoInstance,
            link!.instanceLabel!,
          ),
        if (link!.hasMedia && showOpenInLibrary) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openInLibrary(context, ref),
              icon: const Icon(Icons.open_in_new),
              label: Text(context.l10n.commonOpenInLibrary),
            ),
          ),
        ],
      ],
    );
  }

  /// Navigates to the movie/series backed by this torrent, switching to the
  /// originating instance first so the details screen queries the right server.
  Future<void> _openInLibrary(BuildContext context, WidgetRef ref) async {
    final movieId = link?.movieId;
    final seriesId = link?.seriesId;
    if (movieId == null && seriesId == null) return;

    final instanceId = link?.instanceId;
    final instanceType = link?.instanceType;
    if (instanceId != null && instanceType != null) {
      try {
        await ref
            .read(instancesProvider.notifier)
            .selectInstance(instanceType, instanceId);
      } catch (_) {
        // Instance selection is best-effort; navigation should still proceed.
      }
    }
    if (!context.mounted) return;

    // Resolve the router before popping: afterwards this context belongs to a
    // route that no longer exists.
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    if (movieId != null) {
      router.go('/movies/$movieId');
      return;
    }

    final episodeId = link?.episodeId;
    final seasonNumber = link?.seasonNumber;
    if (episodeId != null &&
        episodeId > 0 &&
        seasonNumber != null &&
        seasonNumber >= 0) {
      router.go('/series/$seriesId/season/$seasonNumber/episode/$episodeId');
    } else {
      router.go('/series/$seriesId');
    }
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Text(
      title.toUpperCase(),
      style: context.textTheme.labelLarge?.copyWith(
        color: context.colorScheme.primary,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Widget _buildStatItem(
    BuildContext context,
    String label,
    String value, {
    required double width,
    Color? color,
    VoidCallback? onTap,
    Key? key,
  }) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.textTheme.labelMedium?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: context.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: color != null ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ],
    );

    if (onTap == null) {
      return SizedBox(key: key, width: width, child: content);
    }

    return SizedBox(
      key: key,
      width: width,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: content),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: context.textTheme.bodyMedium)),
        ],
      ),
    );
  }

  /// The tags info row, rendered as chips to mirror the torrent card.
  Widget _buildTagsRow(BuildContext context) {
    if (torrent.tags.isEmpty) {
      return _buildInfoRow(
        context,
        context.l10n.commonTags,
        context.l10n.labelNone,
      );
    }

    final color = context.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              context.l10n.commonTags,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final tag in torrent.tags)
                  Container(
                    key: ValueKey('torrent-details-tag-$tag'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: color.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.label_outline, size: 12, color: color),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.labelSmall?.copyWith(
                              color: color,
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(BuildContext context) {
    Color color = _getStatusColor(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        torrent.status.localizedLabel(context.l10n).toUpperCase(),
        style: context.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Color _getStatusColor(BuildContext context) {
    if (torrent.status.hasError) return context.colorScheme.error;
    if (torrent.status == TorrentStatus.downloading) return Colors.blue;
    if (torrent.status == TorrentStatus.uploading) return Colors.green;
    if (torrent.status.isPaused) return Colors.orange;
    if (torrent.status == TorrentStatus.queuedDL ||
        torrent.status == TorrentStatus.queuedUP) {
      return context.colorScheme.secondary;
    }
    return context.colorScheme.primary;
  }

  /// Pauses or resumes this torrent and reports it through
  /// [onPausedChanged] once the server accepted the request.
  Future<void> _setPaused(WidgetRef ref, {required bool paused}) async {
    final notifier = ref.read(qbittorrentTorrentsProvider.notifier);
    if (paused) {
      await notifier.pauseTorrents([torrent.hash]);
    } else {
      await notifier.resumeTorrents([torrent.hash]);
    }
    onPausedChanged?.call(paused);
  }

  String _formatDate(int timestamp) {
    // qBittorrent returns timestamp in seconds
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    return formatDate(date);
  }
}

/// Runs a pause, resume or recheck and closes the sheet once the server took
/// it.
///
/// An action the server refuses keeps the sheet open and says why through
/// [describeError], instead of closing as if it had worked.
Future<void> _runTorrentAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  try {
    await action();
    if (navigator.canPop()) navigator.pop();
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.torrentActionFailed(describeError(e, l10n)))),
    );
  }
}
