import 'package:flutter/material.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/services/jellyfin_root_mapping_store.dart';
import '../../../../core/utils/jellyfin_import_paths.dart';
import '../../../../domain/models/models.dart';

/// Opens the persistent fallback editor. The IDs and selected root are captured
/// before showing the dialog, so changing another tab cannot affect its scope.
Future<void> editJellyfinRootMapping(
  BuildContext context,
  Instance source,
  Instance target,
  String root, {
  String? sourceExample,
}) async {
  const store = JellyfinRootMappingStore();
  JellyfinRootMapping? current;
  var malformed = false;
  try {
    current = await store.load(source.id, target.id, root);
  } on JellyfinRootMappingMalformed {
    malformed = true;
  } catch (_) {
    if (context.mounted) {
      context.showSnackBar(
        context.l10n.jellyfinImportMappingError,
        isError: true,
      );
    }
    return;
  }
  if (!context.mounted) return;
  final example = normalizedImportPath(sourceExample);
  var sourceRoot = current?.sourceRoot ?? '';
  var targetRoot = current?.targetRoot ?? root;
  var saving = false;
  var failed = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final l10n = context.l10n;
        final mapping = (
          sourceRoot: sourceRoot.trim(),
          targetRoot: targetRoot.trim(),
        );
        final valid = store.isValid(mapping, root);
        Future<void> persist(JellyfinRootMapping? value) async {
          if (saving) return;
          setState(() {
            saving = true;
            failed = false;
          });
          try {
            await store.save(source.id, target.id, root, value);
            if (context.mounted) Navigator.of(context).pop();
          } catch (_) {
            if (context.mounted) {
              setState(() {
                saving = false;
                failed = true;
              });
            }
          }
        }

        return PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: Text(l10n.jellyfinImportMapping),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(l10n.jellyfinImportRoute(source.label, target.label)),
                  Text(l10n.jellyfinImportMappingHint),
                  if (malformed)
                    Text(
                      l10n.jellyfinImportMappingCorrupt,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (example != null) ...[
                    Text(l10n.jellyfinImportMappingExample),
                    SelectableText(example),
                  ],
                  Text(l10n.commonRootFolder),
                  SelectableText(root),
                  TextFormField(
                    key: const ValueKey('jellyfin-source-root'),
                    initialValue: sourceRoot,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: l10n.jellyfinImportMappingSource,
                    ),
                    onChanged: (value) => setState(() => sourceRoot = value),
                  ),
                  TextFormField(
                    key: const ValueKey('jellyfin-target-root'),
                    initialValue: targetRoot,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: l10n.jellyfinImportMappingTarget,
                    ),
                    onChanged: (value) => setState(() => targetRoot = value),
                  ),
                  if (failed)
                    Text(
                      l10n.jellyfinImportMappingError,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              if (current != null || malformed)
                TextButton(
                  onPressed: saving ? null : () => persist(null),
                  child: Text(l10n.commonDelete),
                ),
              TextButton(
                onPressed: saving ? null : () => Navigator.of(context).pop(),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                onPressed: valid && !saving ? () => persist(mapping) : null,
                child: Text(l10n.commonSave),
              ),
            ],
          ),
        );
      },
    ),
  );
}
