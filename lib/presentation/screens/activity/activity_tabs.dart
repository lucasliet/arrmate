/// Named subtabs displayed on the Activity screen.
enum ActivitySubtab {
  queue,
  history,
  torrents,
  watching;

  /// Parses [name] into an [ActivitySubtab], or returns `null` when unknown.
  static ActivitySubtab? tryParse(String? name) {
    if (name == null) return null;
    for (final tab in values) {
      if (tab.name == name) return tab;
    }
    return null;
  }
}

/// Returns the ordered list of Activity subtabs currently built by
/// `ActivityScreen`.
///
/// Queue and History are always shown; Torrents and Watching appear only when
/// their backing conditions hold.
List<ActivitySubtab> visibleActivitySubtabs({
  required bool showsTorrents,
  required bool showsWatching,
}) {
  return [
    ActivitySubtab.queue,
    ActivitySubtab.history,
    if (showsTorrents) ActivitySubtab.torrents,
    if (showsWatching) ActivitySubtab.watching,
  ];
}

/// Resolves the tab index of [subtab] in the Activity tab bar, or returns
/// `null` when [subtab] is not currently visible.
int? activitySubtabIndex(
  ActivitySubtab subtab, {
  required bool showsTorrents,
  required bool showsWatching,
}) {
  final visible = visibleActivitySubtabs(
    showsTorrents: showsTorrents,
    showsWatching: showsWatching,
  );
  final index = visible.indexOf(subtab);
  return index == -1 ? null : index;
}
