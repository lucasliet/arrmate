import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';

import '../core/constants/semantics_identifiers.dart';
import 'agent_redaction.dart';

/// Route prefixes whose semantic text may be read by the agent snapshot.
///
/// Settings, instances, logs, backup, diagnostics, notifications, assistant,
/// player, and any unknown route are deliberately excluded (fail-closed).
const List<String> semanticsAllowedRoutePrefixes = [
  '/movies',
  '/series',
  '/calendar',
  '/activity',
  '/discover',
];

/// Returns `true` only when [routePath] matches one of
/// [semanticsAllowedRoutePrefixes] or a child path beneath it.
bool isSemanticsRouteAllowed(String? routePath) {
  if (routePath == null || routePath.isEmpty) return false;
  final normalized = routePath.endsWith('/') && routePath.length > 1
      ? routePath.substring(0, routePath.length - 1)
      : routePath;
  for (final prefix in semanticsAllowedRoutePrefixes) {
    if (normalized == prefix || normalized.startsWith('$prefix/')) {
      return true;
    }
  }
  return false;
}

/// Resolves the top-of-stack URI from [router], unwrapping any
/// [ImperativeRouteMatch] pushed on top of a shell or branch route.
///
/// Unlike `router.routerDelegate.currentConfiguration.uri`, this accurately
/// reports pushed routes such as `/notifications` pushed over `/activity`.
/// Returns `null` when the configuration is empty or in an error state.
Uri? resolveTopRouteUri(GoRouter router) {
  return resolveTopRouteUriFromMatches(
    router.routerDelegate.currentConfiguration,
  );
}

/// Unwraps [ImperativeRouteMatch] entries recursively from [matchList].
Uri? resolveTopRouteUriFromMatches(RouteMatchList matchList) {
  var current = matchList;
  while (current.matches.isNotEmpty) {
    if (current.isError) return null;
    final leaf = current.lastOrNull;
    if (leaf is ImperativeRouteMatch) {
      current = leaf.matches;
    } else {
      break;
    }
  }
  if (current.isError || current.matches.isEmpty) return null;
  final uri = current.uri;
  return uri.path.isEmpty ? null : uri;
}

/// Structural modal information detected from the semantics tree.
class AgentModalSnapshot {
  final bool open;

  /// One of `none`, `dialog`, `sheet`, or `route`.
  final String type;

  /// Stable semantic identifier when one was attached to the modal.
  final String? identifier;

  const AgentModalSnapshot({
    required this.open,
    required this.type,
    this.identifier,
  });

  static const none = AgentModalSnapshot(open: false, type: 'none');

  Map<String, dynamic> toJson() {
    return {'open': open, 'type': type, 'identifier': identifier};
  }
}

/// Read-only semantic snapshot returned inside `GET /v1/state`.
class AgentSemanticsSnapshot {
  final bool textAllowed;
  final AgentModalSnapshot modal;
  final bool snackbarVisible;
  final String? snackbar;
  final bool selectionActive;
  final int selectedCount;
  final List<String> selectedLabels;
  final List<Map<String, dynamic>> nodes;

  const AgentSemanticsSnapshot({
    required this.textAllowed,
    required this.modal,
    required this.snackbarVisible,
    required this.snackbar,
    required this.selectionActive,
    required this.selectedCount,
    required this.selectedLabels,
    required this.nodes,
  });

  Map<String, dynamic> toJson() {
    return {
      'textAllowed': textAllowed,
      'nodes': nodes,
      'limitations': const [
        'modalBarrierBlocksUnderlyingSemantics',
        'nodeIdsChangeAcrossRebuilds',
        'lazyListsExposeBuiltChildrenOnly',
      ],
    };
  }
}

/// Captures a read-only semantic snapshot from [rootNode] (or the first
/// attached [RenderView]'s [SemanticsOwner] when omitted).
///
/// Enforces:
/// - route allowlist via [isSemanticsRouteAllowed];
/// - omission of `obscureText` nodes' text;
/// - omission of all text inside [SemanticsIdentifiers.redactedSubtreeIdentifiers];
/// - sanitization of `scheme://...` -> `scheme://[redacted]` and removal of
///   `magnet:` URIs via [sanitizeAgentText].
AgentSemanticsSnapshot captureSemanticsSnapshot({
  required String? routePath,
  SemanticsNode? rootNode,
}) {
  final textAllowed = isSemanticsRouteAllowed(routePath);
  final root = rootNode ?? _currentRootSemanticsNode();
  if (root == null) {
    return AgentSemanticsSnapshot(
      textAllowed: textAllowed,
      modal: AgentModalSnapshot.none,
      snackbarVisible: false,
      snackbar: null,
      selectionActive: false,
      selectedCount: 0,
      selectedLabels: const [],
      nodes: const [],
    );
  }

  var modal = AgentModalSnapshot.none;
  var snackbarVisible = false;
  String? snackbarText;
  var selectionBarPresent = false;
  var selectedCount = 0;
  final selectedLabels = <String>[];
  final nodes = <Map<String, dynamic>>[];

  void visit(
    SemanticsNode node, {
    required bool insideRedactedSubtree,
    required int depth,
  }) {
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    if (flags.isHidden) return;

    final identifier = data.identifier;
    final hasIdentifier = identifier.isNotEmpty;
    final isRedactedSubtree =
        insideRedactedSubtree ||
        (hasIdentifier &&
            SemanticsIdentifiers.redactedSubtreeIdentifiers.contains(
              identifier,
            ));

    if (hasIdentifier &&
        (identifier == SemanticsIdentifiers.batchActionBar ||
            identifier == SemanticsIdentifiers.torrentSelectionHeader)) {
      selectionBarPresent = true;
    }

    // Modal detection works structurally even when text is disallowed.
    final detectedModal = _classifyModal(identifier, flags, depth);
    if (detectedModal != null &&
        _modalPriority(detectedModal) > _modalPriority(modal)) {
      modal = detectedModal;
    }

    if (flags.isLiveRegion) {
      snackbarVisible = true;
      if (textAllowed && !isRedactedSubtree && !flags.isObscured) {
        final raw = data.label.isNotEmpty ? data.label : data.value;
        if (raw.isNotEmpty) {
          snackbarText = sanitizeAgentText(raw);
        }
      }
    }

    final isSelected = flags.isSelected == Tristate.isTrue;
    if (isSelected && _isContentSelection(data)) {
      selectedCount++;
      if (textAllowed && !isRedactedSubtree && !flags.isObscured) {
        final label = _extractSelectedLabel(node);
        if (label != null && label.isNotEmpty) {
          selectedLabels.add(sanitizeAgentText(label));
        }
      }
    }

    if (textAllowed) {
      if (hasIdentifier &&
          SemanticsIdentifiers.redactedSubtreeIdentifiers.contains(
            identifier,
          )) {
        nodes.add({
          'identifier': identifier,
          'textOmitted': true,
          'reason': 'redactedSubtree',
        });
        // Do not recurse into tracker/peer sheet children so no passkey or
        // peer IP can ever enter the snapshot.
        return;
      }

      if (!isRedactedSubtree) {
        final entry = _serializeNode(data, flags);
        if (entry != null) {
          nodes.add(entry);
        }
      }
    }

    node.visitChildren((child) {
      visit(child, insideRedactedSubtree: isRedactedSubtree, depth: depth + 1);
      return true;
    });
  }

  visit(root, insideRedactedSubtree: false, depth: 0);

  return AgentSemanticsSnapshot(
    textAllowed: textAllowed,
    modal: modal,
    snackbarVisible: snackbarVisible,
    snackbar: textAllowed ? snackbarText : null,
    selectionActive: selectionBarPresent || selectedCount > 0,
    selectedCount: selectedCount,
    selectedLabels: textAllowed
        ? List<String>.unmodifiable(selectedLabels)
        : const [],
    nodes: textAllowed
        ? List<Map<String, dynamic>>.unmodifiable(nodes)
        : const [],
  );
}

bool _isContentSelection(SemanticsData data) {
  final role = data.role;
  return role != SemanticsRole.tab && role != SemanticsRole.tabBar;
}

SemanticsNode? _currentRootSemanticsNode() {
  try {
    final binding = RendererBinding.instance;
    if (binding.renderViews.isEmpty) return null;
    return binding.renderViews.first.owner?.semanticsOwner?.rootSemanticsNode;
  } catch (_) {
    return null;
  }
}

String? _extractSelectedLabel(SemanticsNode node) {
  final data = node.getSemanticsData();
  if (data.flagsCollection.isObscured) return null;
  if (data.label.isNotEmpty) return data.label;

  String? found;
  void search(SemanticsNode current) {
    if (found != null) return;
    final currentData = current.getSemanticsData();
    if (currentData.flagsCollection.isHidden ||
        currentData.flagsCollection.isObscured) {
      return;
    }
    if (currentData.label.isNotEmpty) {
      found = currentData.label;
      return;
    }
    current.visitChildren((child) {
      search(child);
      return found == null;
    });
  }

  node.visitChildren((child) {
    search(child);
    return found == null;
  });
  return found;
}

AgentModalSnapshot? _classifyModal(
  String identifier,
  SemanticsFlags flags,
  int depth,
) {
  if (identifier.startsWith('arrmate.dialog.')) {
    return AgentModalSnapshot(
      open: true,
      type: 'dialog',
      identifier: identifier,
    );
  }
  if (identifier.startsWith('arrmate.sheet.')) {
    return AgentModalSnapshot(
      open: true,
      type: 'sheet',
      identifier: identifier,
    );
  }
  // A nested scopesRoute + namesRoute node beneath the root page indicates an
  // open Flutter modal route (Dialog or ModalBottomSheet).
  if (depth > 2 && flags.scopesRoute && flags.namesRoute) {
    return AgentModalSnapshot(
      open: true,
      type: 'dialog',
      identifier: identifier.isEmpty ? null : identifier,
    );
  }
  return null;
}

int _modalPriority(AgentModalSnapshot snapshot) {
  if (!snapshot.open) return 0;
  if (snapshot.identifier != null) return 3;
  if (snapshot.type == 'sheet' || snapshot.type == 'dialog') return 2;
  return 1;
}

Map<String, dynamic>? _serializeNode(SemanticsData data, SemanticsFlags flags) {
  final isObscured = flags.isObscured;
  final label = isObscured ? '' : sanitizeAgentText(data.label);
  final value = isObscured ? '' : sanitizeAgentText(data.value);
  final hint = isObscured ? '' : sanitizeAgentText(data.hint);
  final tooltip = isObscured ? '' : sanitizeAgentText(data.tooltip);
  final identifier = data.identifier;
  final isSelected = flags.isSelected == Tristate.isTrue;
  final isChecked = flags.isChecked == CheckedState.isTrue;
  final isToggled = flags.isToggled == Tristate.isTrue;

  final hasContent =
      label.isNotEmpty ||
      value.isNotEmpty ||
      hint.isNotEmpty ||
      tooltip.isNotEmpty ||
      identifier.isNotEmpty ||
      isSelected ||
      flags.isLiveRegion ||
      flags.scopesRoute ||
      flags.namesRoute ||
      isObscured;

  if (!hasContent) return null;

  return {
    if (identifier.isNotEmpty) 'identifier': identifier,
    if (label.isNotEmpty) 'label': label,
    if (value.isNotEmpty) 'value': value,
    if (hint.isNotEmpty) 'hint': hint,
    if (tooltip.isNotEmpty) 'tooltip': tooltip,
    if (isObscured) 'obscured': true,
    if (isSelected) 'selected': true,
    if (isChecked) 'checked': true,
    if (isToggled) 'toggled': true,
    if (flags.isButton) 'button': true,
    if (flags.isTextField) 'textField': true,
    if (flags.isLiveRegion) 'liveRegion': true,
    if (flags.scopesRoute) 'scopesRoute': true,
    if (flags.namesRoute) 'namesRoute': true,
  };
}
