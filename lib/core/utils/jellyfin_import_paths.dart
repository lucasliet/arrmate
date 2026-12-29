import '../../domain/models/models.dart';

/// Normalizes absolute server paths without guessing a mount or accepting traversal.
String? normalizedImportPath(String? value) {
  if (value == null || value.contains(RegExp(r'[\x00-\x1f]'))) return null;
  if (value.startsWith('/') && value.contains('\\')) return null;
  var path = value.replaceAll('\\', '/');
  if (!path.startsWith('/') && !RegExp(r'^[A-Za-z]:/').hasMatch(path)) {
    return null;
  }
  if (path.split('/').any((s) => s == '..' || s == '.')) return null;
  if (path.contains('//')) return null;
  while (path.endsWith('/') && path.length > 1) {
    path = path.substring(0, path.length - 1);
  }
  return path;
}

/// Returns the sole distinct physical path of a movie or episode.
///
/// A repeated path is normal in Jellyfin's item and media-source metadata.
/// Multiple different files cannot be verified as one Radarr movie file or
/// one Sonarr episode file, so reject them before adding anything.
String singleImportMediaPath(JellyfinItem item) {
  final rawPaths = [
    if (item.path != null) item.path!,
    ...item.mediaSources.map((source) => source.path).nonNulls,
  ];
  final paths = rawPaths.map(normalizedImportPath).toSet();
  if (paths.isEmpty || paths.contains(null)) {
    throw JellyfinLinkFailure.invalidPath;
  }
  if (paths.length != 1) throw JellyfinLinkFailure.multipleVersions;
  return paths.single!;
}

/// True if two folders are equal or either contains the other.
bool importPathsOverlap(String a, String b) {
  // Windows paths are case-insensitive even when the app runs on a POSIX host.
  if (RegExp(r'^[A-Za-z]:/').hasMatch(a) &&
      RegExp(r'^[A-Za-z]:/').hasMatch(b)) {
    a = a.toLowerCase();
    b = b.toLowerCase();
  }
  return a == b || a.startsWith('$b/') || b.startsWith('$a/');
}

/// Explicit destination folder and exact file paths expected in it.
class JellyfinImportPaths {
  final String folder;
  final String normalizedFolder;
  final Set<String> files;
  const JellyfinImportPaths._(this.folder, this.normalizedFolder, this.files);

  /// Maps an explicit Jellyfin root onto the selected destination root.
  static JellyfinImportPaths resolve(
    JellyfinImportCandidate candidate,
    JellyfinImportOptions options,
    JellyfinImportType type,
  ) {
    Never invalid() => throw JellyfinLinkFailure.invalidPath;
    final root = normalizedImportPath(options.rootFolderPath) ?? invalid();
    final source =
        normalizedImportPath(options.sourceRootPath ?? root) ?? invalid();
    // Do not import directly from a filesystem root; require a media root.
    if (root == '/' ||
        source == '/' ||
        root.endsWith(':') ||
        source.endsWith(':')) {
      invalid();
    }
    String map(String? raw) {
      final p = normalizedImportPath(raw) ?? invalid();
      if (!p.startsWith('$source/')) invalid();
      return '$root/${p.substring(source.length + 1)}';
    }

    final item = candidate.item;
    final mapped = <String>{};
    final String folder;
    if (type == JellyfinImportType.movie) {
      mapped.add(map(singleImportMediaPath(item)));
      folder = mapped.single.substring(0, mapped.single.lastIndexOf('/'));
    } else {
      folder = map(item.path);
      mapped.addAll(candidate.episodePaths.map(map));
      if (mapped.isEmpty || mapped.any((f) => !f.startsWith('$folder/'))) {
        invalid();
      }
    }
    if (!folder.startsWith('$root/')) invalid();
    final destination = options.rootFolderPath.contains('\\')
        ? folder.replaceAll('/', '\\')
        : folder;
    return JellyfinImportPaths._(destination, folder, mapped);
  }
}
