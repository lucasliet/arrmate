import 'package:flutter/material.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../domain/models/models.dart';
import '../../../adaptive/adaptive.dart';

/// Form with the settings applied to every imported item.
class ImportOptionsCard extends StatelessWidget {
  /// Name of the service that receives the items.
  final String serviceName;

  /// Quality profiles of the service.
  final List<QualityProfile> qualityProfiles;

  /// Root folders of the service.
  final List<RootFolder> rootFolders;

  /// Selected quality profile.
  final int? qualityProfileId;

  /// Selected root folder.
  final String? rootFolderPath;

  /// Whether imported items are monitored.
  final bool monitored;

  /// Called with the quality profile chosen by the user.
  final ValueChanged<int?> onQualityProfileChanged;

  /// Called with the root folder chosen by the user.
  final ValueChanged<String?> onRootFolderChanged;

  /// Called when the user turns monitoring on or off.
  final ValueChanged<bool> onMonitoredChanged;

  /// Explicit source root, if one has been configured for this run.
  final String sourceRootPath;

  /// Opens the source path mapping dialog.
  final VoidCallback onEditSourceRoot;

  /// Creates the options form.
  const ImportOptionsCard({
    super.key,
    required this.serviceName,
    required this.qualityProfiles,
    required this.rootFolders,
    required this.qualityProfileId,
    required this.rootFolderPath,
    required this.monitored,
    required this.onQualityProfileChanged,
    required this.onRootFolderChanged,
    required this.onMonitoredChanged,
    required this.sourceRootPath,
    required this.onEditSourceRoot,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: _buildSelectors(context),
          ),
          SwitchListTile(
            title: Text(context.l10n.jellyfinImportMonitorItems),
            subtitle: _buildMonitorHint(context),
            value: monitored,
            onChanged: onMonitoredChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildSelectors(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final quality = _buildQualitySelector(context);
        final folder = _buildFolderSelector(context);
        if (constraints.maxWidth < WindowClass.mediumMinWidth) {
          return Column(
            children: [quality, const SizedBox(height: 16), folder],
          );
        }
        return Row(
          children: [
            Expanded(child: quality),
            const SizedBox(width: 16),
            Expanded(child: folder),
          ],
        );
      },
    );
  }

  Widget _buildQualitySelector(BuildContext context) {
    return DropdownButtonFormField<int>(
      key: ValueKey('quality-$qualityProfileId'),
      initialValue: qualityProfileId,
      isExpanded: true,
      decoration: InputDecoration(labelText: context.l10n.commonQualityProfile),
      items: [
        for (final profile in qualityProfiles)
          DropdownMenuItem(
            value: profile.id,
            child: _optionLabel(profile.name),
          ),
      ],
      onChanged: qualityProfiles.isEmpty ? null : onQualityProfileChanged,
    );
  }

  Widget _buildFolderSelector(BuildContext context) {
    return DropdownButtonFormField<String>(
      key: ValueKey('folder-$rootFolderPath'),
      initialValue: rootFolderPath,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: context.l10n.commonRootFolder,
        suffixIcon: Tooltip(
          message: context.l10n.jellyfinImportSourceRoot,
          child: TextButton(
            onPressed: onEditSourceRoot,
            child: Text(context.l10n.jellyfinImportMapPath),
          ),
        ),
      ),
      items: [
        for (final folder in rootFolders)
          DropdownMenuItem(
            value: folder.path,
            child: _optionLabel(folder.path),
          ),
      ],
      onChanged: rootFolders.isEmpty ? null : onRootFolderChanged,
    );
  }

  Widget _optionLabel(String label) =>
      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _buildMonitorHint(BuildContext context) {
    if (!monitored) return Text(context.l10n.jellyfinImportMonitorOffHint);
    return Text(
      context.l10n.jellyfinImportMonitorWarning(serviceName),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
}
