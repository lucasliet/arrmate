/// Stable semantic identifiers attached to modal sheets, confirmation dialogs,
/// and selection controls so screen readers and debug tooling can recognize
/// them reliably without depending on localized copy.
class SemanticsIdentifiers {
  SemanticsIdentifiers._();

  // Modal sheets
  static const String torrentTrackersSheet = 'arrmate.sheet.torrent_trackers';
  static const String torrentPeersSheet = 'arrmate.sheet.torrent_peers';
  static const String torrentDetailsSheet = 'arrmate.sheet.torrent_details';
  static const String queueItemSheet = 'arrmate.sheet.queue_item';
  static const String addTorrentSheet = 'arrmate.sheet.add_torrent';
  static const String torrentFiltersSheet = 'arrmate.sheet.torrent_filters';
  static const String queueOptionsSheet = 'arrmate.sheet.queue_options';

  // Confirmation dialogs
  static const String seedingWarningDialog = 'arrmate.dialog.seeding_warning';
  static const String singleTorrentSeedingWarningDialog =
      'arrmate.dialog.single_torrent_seeding_warning';
  static const String torrentRemoveDialog = 'arrmate.dialog.torrent_remove';
  static const String batchConfirmDialog = 'arrmate.dialog.batch_confirm';
  static const String batchDeleteDialog = 'arrmate.dialog.batch_delete';

  // Selection controls
  static const String batchActionBar = 'arrmate.selection.batch_action_bar';
  static const String torrentSelectionHeader =
      'arrmate.selection.torrent_header';

  /// Identifiers whose subtree text must never appear in read-only semantic
  /// snapshots (e.g. private tracker passkeys and peer IP addresses).
  static const Set<String> redactedSubtreeIdentifiers = {
    torrentTrackersSheet,
    torrentPeersSheet,
  };
}
