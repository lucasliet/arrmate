import 'package:flutter/material.dart';

import '../../../core/extensions/context_extensions.dart';
import '../../../core/utils/discovery_results.dart';
import '../../l10n/labels.dart';

/// Shared sorting and filtering controls for movie and series discovery.
class DiscoveryFilterControls extends StatelessWidget {
  const DiscoveryFilterControls({
    super.key,
    required this.sort,
    required this.onSortChanged,
    required this.hideExisting,
    required this.hideExistingLabel,
    required this.onHideExistingChanged,
  });

  final DiscoverySortOption sort;
  final ValueChanged<DiscoverySortOption> onSortChanged;
  final bool hideExisting;
  final String hideExistingLabel;
  final ValueChanged<bool> onHideExistingChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sortLabel = context.l10n.commonSort;
        final sortSelector = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: Text(
                sortLabel,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: sortLabel,
              child: DropdownButtonFormField<DiscoverySortOption>(
                initialValue: sort,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: DiscoverySortOption.values
                    .map(
                      (option) => DropdownMenuItem(
                        value: option,
                        child: Text(
                          option.localizedLabel(context.l10n),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) onSortChanged(value);
                },
              ),
            ),
          ],
        );
        final hideExistingFilter = FilterChip(
          selected: hideExisting,
          label: Text(hideExistingLabel),
          onSelected: onHideExistingChanged,
        );
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (constraints.maxWidth < 480 * textScale.clamp(1, double.infinity)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sortSelector,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: hideExistingFilter),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: sortSelector),
            const SizedBox(width: 12),
            Flexible(child: hideExistingFilter),
          ],
        );
      },
    );
  }
}
