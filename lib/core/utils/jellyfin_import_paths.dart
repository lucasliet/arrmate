import '../../domain/models/models.dart';
import '../services/logger_service.dart';

/// Leading scheme of a URL, such as the content of a `.strm` file.
final _urlScheme = RegExp(r'^[a-z][a-z0-9+.-]*(?=://)', caseSensitive: false);

/// Text of a Jellyfin path that is safe to log.
///
/// Streaming URLs often carry the user name, password or token in their path,
/// where the log redaction cannot tell them from folder names, so only the
/// scheme is kept.
String _loggablePath(String? value) {
  if (value == null) return '<invalid>';
  final scheme = _urlScheme.stringMatch(value.trimLeft());
  return scheme == null ? value : '<$scheme URL>';
}

String _samplePaths(Iterable<String?> values, {int limit = 5}) {
  final list = values.map(_loggablePath).toList();
  if (list.length <= limit) return list.join(', ');
  return '${list.take(limit).join(', ')} (+${list.length - limit} more)';
}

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

/// Lists the library paths Jellyfin reports for a movie or episode.
///
/// The source that shares the id of [item] is the item itself. Its path is the
/// URL inside a `.strm` file or the target of a symbolic link, neither of which
/// Radarr or Sonarr lists, so the path of the item takes its place.
List<String> _libraryPaths(JellyfinItem item) => [
  ?item.path,
  for (final source in item.mediaSources)
    if (item.path == null || source.id != item.id) ?source.path,
];

/// Returns the sole distinct physical path of a movie or episode.
///
/// A repeated path is normal in Jellyfin's item and media-source metadata.
/// Multiple different files cannot be verified as one Radarr movie file or
/// one Sonarr episode file, so reject them before adding anything.
String singleImportMediaPath(JellyfinItem item) {
  final rawPaths = _libraryPaths(item);
  final paths = rawPaths.map(normalizedImportPath).toSet();
  if (paths.isEmpty || paths.contains(null)) {
    logger.warning(
      '[JellyfinImportPaths] Invalid media path for item "${item.name ?? item.id}" '
      '(id=${item.id}): ${_samplePaths(rawPaths)}',
    );
    throw JellyfinLinkFailure.invalidPath;
  }
  if (paths.length != 1) {
    logger.warning(
      '[JellyfinImportPaths] Multiple versions for item "${item.name ?? item.id}" '
      '(id=${item.id}): ${_samplePaths(paths)}',
    );
    throw JellyfinLinkFailure.multipleVersions;
  }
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

/// An API-declared library location is safe to suggest only when every
/// candidate belongs to one unambiguous configured location. No prefix is
/// inferred from an individual title's path.
String? knownJellyfinImportRoot(
  Iterable<JellyfinImportCandidate> candidates,
  Iterable<String> locations,
) {
  final roots = locations.map(normalizedImportPath).toSet();
  if (roots.isEmpty || roots.contains(null)) return null;
  final found = <String>{};
  for (final candidate in candidates) {
    final paths = _libraryPaths(
      candidate.item,
    ).map(normalizedImportPath).toSet();
    if (paths.isEmpty || paths.contains(null)) return null;
    for (final path in paths.cast<String>()) {
      final matches = roots
          .cast<String>()
          .where(
            (root) =>
                root == path ||
                (root == '/'
                    ? path.startsWith('/')
                    : path.startsWith('$root/')),
          )
          .toList();
      if (matches.length != 1 ||
          matches.single == path ||
          matches.single == '/' ||
          matches.single.endsWith(':')) {
        return null;
      }
      found.add(matches.single);
      if (found.length > 1) return null;
    }
  }
  return found.singleOrNull;
}

/// Explicit destination folder and exact file paths expected in it.
class JellyfinImportPaths {
  final String folder;
  final String normalizedFolder;
  final Set<String> files;
  const JellyfinImportPaths._(this.folder, this.normalizedFolder, this.files);

  /// Enumerates destination folders from the actual Jellyfin media paths.
  /// Only the leading mount prefix may differ. The title folder and each
  /// file's relative path remain intact; the caller must verify every
  /// candidate against the target's inventory before choosing one.
  static List<JellyfinImportPaths> candidates(
    JellyfinImportCandidate candidate,
    JellyfinImportOptions options,
    JellyfinImportType type, {
    bool explicit = false,
  }) {
    final item = candidate.item;
    Never invalid(String reason) {
      logger.warning(
        '[JellyfinImportPaths] Invalid path for ${type.name} '
        '"${item.name ?? item.id}" (id=${item.id}): $reason',
      );
      throw JellyfinLinkFailure.invalidPath;
    }

    final root =
        normalizedImportPath(options.rootFolderPath) ??
        invalid('invalid root folder "${options.rootFolderPath}"');
    if (root == '/' || root.endsWith(':')) {
      invalid('root folder "$root" cannot be a filesystem root');
    }
    final String sourceFolder;
    final Set<String> sourceFiles;
    if (type == JellyfinImportType.movie) {
      final file = singleImportMediaPath(item);
      sourceFolder = file.substring(0, file.lastIndexOf('/'));
      sourceFiles = {file};
    } else {
      sourceFolder =
          normalizedImportPath(item.path) ??
          invalid('invalid series folder "${_loggablePath(item.path)}"');
      sourceFiles = candidate.episodePaths
          .map(
            (raw) =>
                normalizedImportPath(raw) ??
                invalid('invalid episode path "${_loggablePath(raw)}"'),
          )
          .toSet();
      if (sourceFiles.isEmpty) {
        logger.warning(
          '[JellyfinImportPaths] No episode media files for series '
          '"${item.name ?? item.id}" (id=${item.id}) at "$sourceFolder"',
        );
        throw JellyfinLinkFailure.noMediaFiles;
      }
    }
    if (sourceFolder.isEmpty ||
        sourceFolder == '/' ||
        sourceFolder.endsWith(':')) {
      invalid('source folder "$sourceFolder" cannot be a filesystem root');
    }
    final outsideFiles = sourceFiles
        .where((file) => !file.startsWith('$sourceFolder/'))
        .toList();
    if (outsideFiles.isNotEmpty) {
      invalid(
        'media file(s) outside "$sourceFolder": ${_samplePaths(outsideFiles)}',
      );
    }
    final parts = sourceFolder.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.first.endsWith(':')) parts.removeAt(0);
    if (parts.isEmpty || parts.length > 32) {
      invalid('unsupported path depth (${parts.length}) for "$sourceFolder"');
    }
    final mapping = options.rootMapping;
    final String? mappedFolder;
    if (explicit) {
      final source = normalizedImportPath(mapping?.sourceRoot);
      final target = normalizedImportPath(mapping?.targetRoot);
      if (source == null ||
          source == '/' ||
          source.endsWith(':') ||
          target == null ||
          (target != root && !target.startsWith('$root/')) ||
          !sourceFolder.startsWith('$source/')) {
        return [];
      }
      mappedFolder = '$target/${sourceFolder.substring(source.length + 1)}';
    } else {
      mappedFolder = null;
    }
    final folders = explicit
        ? {mappedFolder!}
        : <String>{
            if (sourceFolder.startsWith('$root/')) sourceFolder,
            for (var i = parts.length - 1; i >= 0; i--)
              '$root/${parts.skip(i).join('/')}',
          };
    return [
      for (final folder in folders)
        JellyfinImportPaths._(
          options.rootFolderPath.contains('\\')
              ? folder.replaceAll('/', '\\')
              : folder,
          folder,
          sourceFiles
              .map(
                (file) => '$folder/${file.substring(sourceFolder.length + 1)}',
              )
              .toSet(),
        ),
    ];
  }
}
