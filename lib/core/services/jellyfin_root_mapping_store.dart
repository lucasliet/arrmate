import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/models.dart';
import '../utils/jellyfin_import_paths.dart';
import 'logger_service.dart';

/// A present but malformed value can be explicitly replaced or removed.
class JellyfinRootMappingMalformed implements Exception {
  const JellyfinRootMappingMalformed();
}

/// Stores one explicit fallback per source, target and selected target root.
class JellyfinRootMappingStore {
  const JellyfinRootMappingStore();

  String _key(String source, String target, String root) =>
      'jellyfin_import_root_mapping_${base64Url.encode(utf8.encode(jsonEncode([source, target, root])))}';

  /// Only absolute roots below or equal to the selected target are accepted.
  bool isValid(JellyfinRootMapping mapping, String selectedRoot) {
    final source = normalizedImportPath(mapping.sourceRoot);
    final target = normalizedImportPath(mapping.targetRoot);
    final selected = normalizedImportPath(selectedRoot);
    return source != null &&
        source != '/' &&
        !source.endsWith(':') &&
        target != null &&
        selected != null &&
        (target == selected || target.startsWith('$selected/'));
  }

  Future<JellyfinRootMapping?> load(
    String source,
    String target,
    String root,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.get(_key(source, target, root));
    if (value == null) return null;
    try {
      final data = jsonDecode(value as String) as Map<String, dynamic>;
      final mapping = (
        sourceRoot: data['source'] as String,
        targetRoot: data['target'] as String,
      );
      if (!isValid(mapping, root)) {
        logger.warning(
          '[JellyfinRootMappingStore] Stored mapping is invalid for '
          'source=$source target=$target root="$root": '
          'sourceRoot="${mapping.sourceRoot}" targetRoot="${mapping.targetRoot}"',
        );
        throw const FormatException('Invalid root mapping');
      }
      return mapping;
    } catch (error, stackTrace) {
      logger.warning(
        '[JellyfinRootMappingStore] Could not parse stored mapping for '
        'source=$source target=$target root="$root"',
        error,
        stackTrace,
      );
      throw const JellyfinRootMappingMalformed();
    }
  }

  Future<void> save(
    String source,
    String target,
    String root,
    JellyfinRootMapping? mapping,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _key(source, target, root);
    if (mapping != null && !isValid(mapping, root)) {
      throw ArgumentError('Invalid root mapping');
    }
    final saved = mapping == null
        ? await prefs.remove(key)
        : await prefs.setString(
            key,
            jsonEncode({
              'source': mapping.sourceRoot,
              'target': mapping.targetRoot,
            }),
          );
    if (!saved) throw StateError('Unable to save root mapping');
  }
}
